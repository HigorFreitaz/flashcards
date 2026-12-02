import { PDFParse } from 'pdf-parse';

const GROQ_CHAT_COMPLETIONS_URL = 'https://api.groq.com/openai/v1/chat/completions';
const DEFAULT_TEXT_MODEL = 'openai/gpt-oss-120b';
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

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 50000);

  const requestBody = {
    model,
    temperature: 0.4,
    max_completion_tokens: 2048,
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
        Authorization: `Bearer ${key}`,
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
    throw httpError(502, `Erro ao gerar cartões com IA: ${providerMessage}`);
  }

  const messageContent = payload?.choices?.[0]?.message?.content;
  const parsed = parseJsonFromContent(messageContent);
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
