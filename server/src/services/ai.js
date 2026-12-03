import { randomInt } from 'node:crypto';
import { PDFParse } from 'pdf-parse';

const GROQ_CHAT_COMPLETIONS_URL = 'https://api.groq.com/openai/v1/chat/completions';
const DEFAULT_TEXT_MODEL = 'openai/gpt-oss-20b';
const DEFAULT_VISION_MODEL = 'qwen/qwen3.8-27b';

const ALLOWED_IMAGE_MIMES = new Set([
  'image/jpeg',
  'image/jpg',
  'image/png',
  'image/webp',
  'image/gif',
]);

const MAX_IMAGES = 3;
const MAX_IMAGE_BASE64_BYTES = 4 * 1024 * 1024;
const MAX_PDF_TEXT_CHARS = 14000;

function httpError(status, message) {
  const err = new Error(message);
  err.status = status;
  return err;
}

export async function extractPdfText(buffer) {
  const parser = new PDFParse({ data: new Uint8Array(buffer) });
  try {
    const result = await parser.getText();
    return (result?.text || '').replace(/\r\n/g, '\n').trim();
  } finally {
    await parser.destroy();
  }
}

function normalizeMimeType(file) {
  const mime = String(file.mimetype || '').toLowerCase().trim();
  if (mime === 'image/jpg') return 'image/jpeg';
  if (mime) return mime;
  const name = String(file.originalname || '').toLowerCase();
  if (name.endsWith('.pdf')) return 'application/pdf';
  if (name.endsWith('.png')) return 'image/png';
  if (name.endsWith('.webp')) return 'image/webp';
  if (name.endsWith('.gif')) return 'image/gif';
  if (name.endsWith('.jpg') || name.endsWith('.jpeg')) return 'image/jpeg';
  return 'application/octet-stream';
}

function parseJsonFromContent(rawContent) {
  if (typeof rawContent !== 'string' || !rawContent.trim()) {
    throw httpError(502, 'A IA retornou uma resposta vazia.');
  }
  const cleaned = rawContent
    .replace(/<think>[\s\S]*?<\/think>/gi, '')
    .trim()
    .replace(/^```json\s*/i, '')
    .replace(/^```\s*/i, '')
    .replace(/\s*```$/i, '')
    .trim();
  try {
    return JSON.parse(cleaned);
  } catch {
    const start = cleaned.indexOf('{');
    const end = cleaned.lastIndexOf('}');
    if (start >= 0 && end > start) {
      return JSON.parse(cleaned.slice(start, end + 1));
    }
    throw httpError(502, 'Não foi possível interpretar os cartões gerados pela IA.');
  }
}

function sanitizeCards(parsed, fallbackCaption) {
  const list = Array.isArray(parsed)
    ? parsed
    : Array.isArray(parsed?.cards)
      ? parsed.cards
      : [];

  const cards = [];
  for (let i = 0; i < list.length; i += 1) {
    const item = list[i];
    if (!item || typeof item !== 'object') continue;
    const front = String(item.front ?? item.question ?? item.pergunta ?? '').trim();
    const back = String(item.back ?? item.answer ?? item.resposta ?? '').trim();
    if (!front || !back) continue;
    const rawTag = String(item.tag ?? item.category ?? `CONCEITO ${cards.length + 1}`).trim();
    const tag = (rawTag || `CONCEITO ${cards.length + 1}`).toUpperCase().slice(0, 32);
    const mediaCaption = typeof item.mediaCaption === 'string' && item.mediaCaption.trim()
      ? item.mediaCaption.trim()
      : fallbackCaption;
    cards.push({
      tag,
      front,
      back,
      ...(mediaCaption ? { mediaCaption } : {}),
    });
  }

  if (cards.length === 0) {
    throw httpError(502, 'A IA não conseguiu gerar cartões válidos a partir do material enviado.');
  }
  return cards;
}

export async function generateFlashcardsWithGroq({
  prompt = '',
  deckName = '',
  cardCount = 6,
  files = [],
  apiKey = process.env.GROQ_API_KEY,
  textModel = process.env.GROQ_TEXT_MODEL || DEFAULT_TEXT_MODEL,
  visionModel = process.env.GROQ_VISION_MODEL || DEFAULT_VISION_MODEL,
  fetchImpl = globalThis.fetch,
  pdfExtractor = extractPdfText,
} = {}) {
  const key = String(apiKey || '').trim();
  if (!key) {
    throw httpError(
      503,
      'Chave da Groq (GROQ_API_KEY) não configurada no servidor.',
    );
  }

  const trimmedPrompt = String(prompt || '').trim();
  const trimmedDeckName = String(deckName || '').trim();
  const parsedCount = Number.parseInt(String(cardCount ?? 6), 10);
  const safeCount = Number.isFinite(parsedCount)
    ? Math.min(Math.max(parsedCount, 1), 15)
    : 6;

  const imageParts = [];
  const pdfSections = [];
  const fileNames = [];

  for (const file of files || []) {
    if (!file || !file.buffer || file.buffer.length === 0) continue;
    const mime = normalizeMimeType(file);
    const name = String(file.originalname || 'anexo').trim();

    if (ALLOWED_IMAGE_MIMES.has(mime)) {
      if (imageParts.length >= MAX_IMAGES) {
        throw httpError(400, `Envie no máximo ${MAX_IMAGES} fotos por geração.`);
      }
      const base64 = file.buffer.toString('base64');
      const dataUrl = `data:${mime};base64,${base64}`;
      if (Buffer.byteLength(dataUrl, 'utf8') > MAX_IMAGE_BASE64_BYTES) {
        throw httpError(
          400,
          `A imagem "${name}" ficou muito grande para análise. Tente uma foto menor.`,
        );
      }
      imageParts.push({
        type: 'image_url',
        image_url: { url: dataUrl },
      });
      fileNames.push(name);
      continue;
    }

    if (mime === 'application/pdf') {
      let extracted = '';
      try {
        extracted = String((await pdfExtractor(file.buffer)) || '').trim();
      } catch {
        throw httpError(400, `Não foi possível ler o PDF "${name}". Verifique se o arquivo está válido e sem senha.`);
      }
      if (extracted) {
        pdfSections.push(`--- PDF: ${name} ---\n${extracted}`);
        fileNames.push(name);
      }
      continue;
    }

    throw httpError(
      400,
      `Tipo de arquivo não suportado ("${name}"). Envie fotos (JPG, PNG, WEBP) ou documentos PDF.`,
    );
  }

  if (!trimmedPrompt && imageParts.length === 0 && pdfSections.length === 0) {
    if ((files || []).length > 0) {
      throw httpError(
        400,
        'O PDF enviado não possui texto selecionável (parece escaneado). Envie uma foto/print das páginas ou descreva o assunto.',
      );
    }
    throw httpError(
      400,
      'Envie pelo menos uma foto, um PDF ou digite o tema/instrução para gerar cartões.',
    );
  }

  let combinedPdfText = pdfSections.join('\n\n');
  let pdfTruncated = false;
  if (combinedPdfText.length > MAX_PDF_TEXT_CHARS) {
    combinedPdfText = combinedPdfText.slice(0, MAX_PDF_TEXT_CHARS);
    pdfTruncated = true;
  }

  const systemPrompt = [
    'Você é um especialista em aprendizado ativo e repetição espaçada (flashcards) do aplicativo Lume.',
    'Crie flashcards claros, objetivos, didáticos e sem ambiguidades.',
    'Responda em português do Brasil, salvo se o usuário pedir explicitamente outro idioma ou o conteúdo for para estudo de idiomas.',
    'Cada cartão deve testar uma única ideia central: frente (front) com pergunta direta ou termo; verso (back) com resposta clara e concisa.',
    'Retorne EXCLUSIVAMENTE um objeto JSON válido neste formato:',
    '{"cards":[{"tag":"CONCEITO","front":"Pergunta...","back":"Resposta..."}]}',
    'Regras para "tag": 1 ou 2 palavras curtas em MAIÚSCULAS (ex.: "CONCEITO", "FÓRMULA", "APLICAÇÃO", "EXEMPLO", "VOCABULÁRIO").',
  ].join('\n');

  const textChunks = [];
  if (trimmedDeckName) {
    textChunks.push(`Baralho de destino: ${trimmedDeckName}`);
  }
  textChunks.push(`Quantidade desejada de flashcards: ${safeCount}`);
  if (trimmedPrompt) {
    textChunks.push(`Pedido / foco do usuário:\n${trimmedPrompt}`);
  } else {
    textChunks.push('Extraia os conceitos mais importantes do material anexado para revisão em flashcards.');
  }
  if (combinedPdfText) {
    textChunks.push(
      `Conteúdo extraído dos PDFs anexados${pdfTruncated ? ' (trecho inicial devido ao tamanho)' : ''}:\n${combinedPdfText}`,
    );
  }
  if (imageParts.length > 0) {
    textChunks.push(
      `Analise atentamente as ${imageParts.length} imagem(ns) anexada(s), incluindo textos manuscritos, slides, esquemas, fórmulas ou tabelas.`,
    );
  }

  const userText = textChunks.join('\n\n');
  const usedVision = imageParts.length > 0;
  const model = usedVision ? visionModel : textModel;

  const userContent = usedVision
    ? [{ type: 'text', text: userText }, ...imageParts]
    : userText;

  const parsed = await callGroqJson({
    apiKey: key,
    model,
    systemPrompt,
    userContent,
    fetchImpl,
  });

  const fallbackCaption = fileNames.length > 0 ? fileNames.join(', ').slice(0, 120) : null;
  const cards = sanitizeCards(parsed, fallbackCaption);

  return {
    cards,
    model,
    usedVision,
    imageCount: imageParts.length,
    pdfCount: pdfSections.length,
  };
}

async function callGroqJson({
  apiKey,
  model,
  systemPrompt,
  userContent,
  maxCompletionTokens = 2048,
  fetchImpl = globalThis.fetch,
}) {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 50000);

  const requestBody = {
    model,
    temperature: 0.4,
    max_completion_tokens: maxCompletionTokens,
    response_format: { type: 'json_object' },
    messages: [
      { role: 'system', content: systemPrompt },
      { role: 'user', content: userContent },
    ],
  };
  if (model.startsWith('qwen/')) {
    requestBody.reasoning_effort = 'none';
  } else if (model.startsWith('openai/gpt-oss')) {
    requestBody.reasoning_effort = 'low';
  }

  let response;
  try {
    response = await fetchImpl(GROQ_CHAT_COMPLETIONS_URL, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${apiKey}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(requestBody),
      signal: controller.signal,
    });
  } catch (err) {
    if (err?.name === 'AbortError') {
      throw httpError(504, 'Tempo esgotado ao aguardar resposta da IA. Tente novamente.');
    }
    throw httpError(502, 'Não foi possível conectar à API da Groq.');
  } finally {
    clearTimeout(timeout);
  }

  const rawText = await response.text();
  let payload = null;
  try {
    payload = rawText ? JSON.parse(rawText) : null;
  } catch {
    payload = null;
  }

  if (!response.ok) {
    const providerMessage = payload?.error?.message || rawText || `HTTP ${response.status}`;
    if (response.status === 401) {
      throw httpError(502, 'Chave GROQ_API_KEY inválida ou expirada no servidor.');
    }
    if (response.status === 429) {
      throw httpError(429, 'Limite temporário da IA atingido. Aguarde alguns segundos e tente novamente.');
    }
    if (response.status === 413) {
      throw httpError(400, 'O material enviado excede o limite de tamanho da IA. Envie menos texto ou fotos menores.');
    }
    throw httpError(502, `Erro ao gerar conteúdo com IA: ${providerMessage}`);
  }

  const messageContent = payload?.choices?.[0]?.message?.content;
  return parseJsonFromContent(messageContent);
}

function shuffleOptionsWithAnswer(options, correctIndex, randInt = randomInt) {
  const entries = options.map((text, idx) => ({
    text,
    isCorrect: idx === correctIndex,
  }));
  for (let i = entries.length - 1; i > 0; i -= 1) {
    const j = randInt(0, i + 1);
    [entries[i], entries[j]] = [entries[j], entries[i]];
  }
  const shuffled = entries.map(e => e.text);
  const nextCorrectIndex = entries.findIndex(e => e.isCorrect);
  return { options: shuffled, correctIndex: nextCorrectIndex };
}

function sanitizeQuizCards(rawList, randInt = randomInt) {
  const list = Array.isArray(rawList) ? rawList : [];
  const cards = [];
  for (const item of list) {
    if (!item || typeof item !== 'object') continue;
    const front = String(item.front ?? item.question ?? item.pergunta ?? '').trim();
    if (!front) continue;

    let options = Array.isArray(item.options)
      ? item.options.map(o => String(o ?? '').trim()).filter(Boolean)
      : null;
    let correctIndex = Number.isInteger(item.correctIndex)
      ? item.correctIndex
      : Number.parseInt(String(item.correctIndex ?? ''), 10);

    if (options && options.length >= 2) {
      options = options.slice(0, 4);
      if (!Number.isInteger(correctIndex) || correctIndex < 0 || correctIndex >= options.length) {
        correctIndex = 0;
      }
      const shuffled = shuffleOptionsWithAnswer(options, correctIndex, randInt);
      cards.push({
        front,
        back: shuffled.options[shuffled.correctIndex],
        options: shuffled.options,
        correctIndex: shuffled.correctIndex,
      });
      continue;
    }

    const back = String(item.back ?? item.answer ?? item.resposta ?? '').trim();
    if (!back) continue;
    cards.push({
      front,
      back,
      options: null,
      correctIndex: null,
    });
  }
  return cards;
}

export async function generateChallengePlanWithGroq({
  mode = 'decks',
  prompt = '',
  targetCount = 10,
  durationDays = 7,
  candidates = [],
  apiKey = process.env.GROQ_API_KEY,
  textModel = process.env.GROQ_TEXT_MODEL || DEFAULT_TEXT_MODEL,
  fetchImpl = globalThis.fetch,
  randInt = randomInt,
} = {}) {
  const key = String(apiKey || '').trim();
  if (!key) {
    throw httpError(
      503,
      'Chave da Groq (GROQ_API_KEY) não configurada no servidor.',
    );
  }

  const normalizedMode = mode === 'topic' ? 'topic' : 'decks';
  const trimmedPrompt = String(prompt || '').trim();
  const parsedCount = Number.parseInt(String(targetCount ?? 10), 10);
  const safeCount = Number.isFinite(parsedCount)
    ? Math.min(Math.max(parsedCount, 3), 20)
    : 10;
  const parsedDays = Number.parseInt(String(durationDays ?? 7), 10);
  const safeDays = Number.isFinite(parsedDays)
    ? Math.min(Math.max(parsedDays, 1), 60)
    : 7;

  if (normalizedMode === 'topic') {
    if (!trimmedPrompt) {
      throw httpError(
        400,
        'Digite o tema do desafio para a IA criar perguntas inéditas.',
      );
    }

    const systemPrompt = [
      'Você é um tutor especialista em desafios de estudo (quiz e repetição espaçada) do aplicativo Lume.',
      'Crie um desafio motivador com perguntas de múltipla escolha (4 alternativas curtas e plausíveis, apenas 1 correta).',
      'Responda em português do Brasil, salvo se o tema for estudo de outro idioma.',
      'Retorne EXCLUSIVAMENTE um objeto JSON válido neste formato:',
      '{"title":"Título curto do desafio","detail":"Descrição motivadora de 1 frase","deckName":"Nome curto do baralho","cards":[{"front":"Pergunta...","options":["Alt A","Alt B","Alt C","Alt D"],"correctIndex":0}]}',
      'Garanta que todas as 4 alternativas em "options" sejam distintas e que "correctIndex" seja um inteiro entre 0 e 3.',
      'Não use opções como "Todas as anteriores", "Nenhuma das anteriores" nem cite letras (A, B, C, D) dentro do texto das alternativas, pois a ordem será embaralhada.',
    ].join('\n');

    const userContent = [
      `Tema / objetivo pedido pelo usuário: ${trimmedPrompt}`,
      `Quantidade de perguntas desejadas: ${safeCount}`,
      `Prazo do desafio: ${safeDays} dias`,
    ].join('\n');

    const parsed = await callGroqJson({
      apiKey: key,
      model: textModel,
      systemPrompt,
      userContent,
      maxCompletionTokens: 3072,
      fetchImpl,
    });

    const cards = sanitizeQuizCards(parsed?.cards, randInt).slice(0, safeCount);
    if (cards.length === 0) {
      throw httpError(502, 'A IA não conseguiu gerar perguntas válidas para este desafio.');
    }

    const title = String(parsed?.title || `Desafio: ${trimmedPrompt}`).trim().slice(0, 70);
    const detail = String(
      parsed?.detail || `Responda ${cards.length} perguntas geradas por IA sobre ${trimmedPrompt}.`,
    ).trim().slice(0, 180);
    const deckName = String(parsed?.deckName || `Desafio IA · ${trimmedPrompt}`).trim().slice(0, 60);

    return {
      mode: 'topic',
      title,
      detail,
      deckName,
      targetCount: cards.length,
      durationDays: safeDays,
      weakOnly: false,
      cards,
      model: textModel,
    };
  }

  // Modo 'decks': analisa os cartões existentes + erros recentes do usuário
  if (!Array.isArray(candidates) || candidates.length === 0) {
    throw httpError(
      400,
      'Você ainda não possui cartões ativos nos baralhos. Crie cartões ou use o modo "Tema inédito".',
    );
  }

  // Ordena por prioridade (mais erros -> aRevisar -> novo -> dominado) e limita a 45 cartões para caber nos 8K TPM
  const statusWeight = status => (status === 'aRevisar' ? 0 : status === 'novo' ? 1 : 2);
  const ranked = [...candidates]
    .sort((a, b) => {
      const wrongDiff = (b.wrongCount || 0) - (a.wrongCount || 0);
      if (wrongDiff !== 0) return wrongDiff;
      return statusWeight(a.status) - statusWeight(b.status);
    })
    .slice(0, 45);

  const desiredCount = Math.min(safeCount, ranked.length);
  const compactCatalog = ranked.map(c => ({
    id: c.id,
    deck: c.deckName,
    front: String(c.front || '').slice(0, 90),
    status: c.status,
    erros: c.wrongCount || 0,
    acertos: c.correctCount || 0,
  }));

  const systemPrompt = [
    'Você é um coach de estudos com repetição espaçada do aplicativo Lume.',
    'Analise o catálogo de cartões do aluno (incluindo status e erros recentes) e monte um desafio personalizado.',
    'Priorize cartões com mais erros, status "aRevisar" ou que correspondam ao objetivo informado pelo aluno.',
    'Retorne EXCLUSIVAMENTE um objeto JSON válido neste formato:',
    '{"title":"Título curto e motivador","detail":"Estratégia em 1 frase explicando o foco escolhido","cardIds":["id1","id2"]}',
    'Use EXCLUSIVAMENTE IDs presentes na lista fornecida pelo usuário.',
  ].join('\n');

  const userContent = [
    `Quantidade de cartões para selecionar: ${desiredCount}`,
    `Prazo do desafio: ${safeDays} dias`,
    trimmedPrompt
      ? `Objetivo / foco do aluno: ${trimmedPrompt}`
      : 'Objetivo do aluno: reforçar os pontos mais fracos e consolidar a revisão.',
    `Catálogo de cartões:\n${JSON.stringify(compactCatalog)}`,
  ].join('\n\n');

  const parsed = await callGroqJson({
    apiKey: key,
    model: textModel,
    systemPrompt,
    userContent,
    maxCompletionTokens: 1024,
    fetchImpl,
  });

  const byId = new Map(ranked.map(c => [c.id, c]));
  const pickedIds = [];
  const seen = new Set();
  for (const rawId of Array.isArray(parsed?.cardIds) ? parsed.cardIds : []) {
    const id = String(rawId);
    if (byId.has(id) && !seen.has(id)) {
      seen.add(id);
      pickedIds.push(id);
    }
    if (pickedIds.length >= desiredCount) break;
  }
  // Complementa deterministicamente caso o modelo retorne menos IDs válidos
  for (const c of ranked) {
    if (pickedIds.length >= desiredCount) break;
    if (!seen.has(c.id)) {
      seen.add(c.id);
      pickedIds.push(c.id);
    }
  }

  const deckIds = [...new Set(pickedIds.map(id => byId.get(id).deckId))];
  const title = String(parsed?.title || 'Sprint inteligente com IA').trim().slice(0, 70);
  const detail = String(
    parsed?.detail || `Revise ${pickedIds.length} cartões priorizados pela IA para fortalecer seus estudos.`,
  ).trim().slice(0, 180);

  return {
    mode: 'decks',
    title,
    detail,
    deckIds,
    cardIds: pickedIds,
    targetCount: pickedIds.length,
    durationDays: safeDays,
    weakOnly: false,
    model: textModel,
  };
}
