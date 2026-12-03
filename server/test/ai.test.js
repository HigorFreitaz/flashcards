import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  generateChallengePlanWithGroq,
  generateFlashcardsWithGroq,
} from '../src/services/ai.js';

function mockFetch(responseBody, status = 200) {
  const calls = [];
  const fn = async (url, init) => {
    calls.push({ url, init, body: JSON.parse(init.body) });
    return {
      ok: status >= 200 && status < 300,
      status,
      text: async () => (typeof responseBody === 'string' ? responseBody : JSON.stringify(responseBody)),
    };
  };
  fn.calls = calls;
  return fn;
}

test('fails with 503 when GROQ_API_KEY is missing', async () => {
  await assert.rejects(
    () => generateFlashcardsWithGroq({ prompt: 'Fotossíntese', apiKey: '' }),
    err => err.status === 503,
  );
});

test('fails with 400 when no text or files are sent', async () => {
  await assert.rejects(
    () => generateFlashcardsWithGroq({ prompt: '   ', files: [], apiKey: 'gsk_test' }),
    err => err.status === 400,
  );
});

test('generates cards from user text using the text model', async () => {
  const fetchImpl = mockFetch({
    choices: [
      {
        message: {
          content: JSON.stringify({
            cards: [
              { tag: 'conceito', front: 'O que é mitose?', back: 'Divisão celular que gera duas células idênticas.' },
            ],
          }),
        },
      },
    ],
  });

  const result = await generateFlashcardsWithGroq({
    prompt: 'Explique mitose',
    deckName: 'Biologia',
    cardCount: 4,
    apiKey: 'gsk_test',
    fetchImpl,
  });

  assert.equal(result.usedVision, false);
  assert.equal(result.model, 'openai/gpt-oss-20b');
  assert.equal(result.cards.length, 1);
  assert.equal(result.cards[0].tag, 'CONCEITO');
  assert.equal(fetchImpl.calls.length, 1);
  assert.equal(fetchImpl.calls[0].body.response_format.type, 'json_object');
  assert.equal(fetchImpl.calls[0].body.reasoning_effort, 'low');
});

test('uses vision model and sends base64 image + extracted PDF text together', async () => {
  const fetchImpl = mockFetch({
    choices: [
      {
        message: {
          content: JSON.stringify({
            cards: [
              { tag: 'Fórmula', front: 'Qual é a 2ª Lei de Newton?', back: 'F = m · a' },
            ],
          }),
        },
      },
    ],
  });

  const fakeImage = {
    originalname: 'quadro.jpg',
    mimetype: 'image/jpeg',
    buffer: Buffer.from([0xff, 0xd8, 0xff, 0xd9]),
  };
  const fakePdf = {
    originalname: 'aula-fisica.pdf',
    mimetype: 'application/pdf',
    buffer: Buffer.from('%PDF-1.4 fake'),
  };

  const result = await generateFlashcardsWithGroq({
    prompt: 'Foque nas fórmulas',
    files: [fakeImage, fakePdf],
    apiKey: 'gsk_test',
    fetchImpl,
    pdfExtractor: async () => 'Segunda Lei de Newton: Força resultante igual a massa vezes aceleração.',
  });

  assert.equal(result.usedVision, true);
  assert.equal(result.model, 'qwen/qwen3.8-27b');
  assert.equal(fetchImpl.calls[0].body.reasoning_effort, 'none');
  assert.equal(result.imageCount, 1);
  assert.equal(result.pdfCount, 1);
  assert.equal(result.cards[0].mediaCaption, 'quadro.jpg, aula-fisica.pdf');

  const userContent = fetchImpl.calls[0].body.messages[1].content;
  assert.ok(Array.isArray(userContent));
  assert.equal(userContent[0].type, 'text');
  assert.match(userContent[0].text, /Segunda Lei de Newton/);
  assert.equal(userContent[1].type, 'image_url');
  assert.match(userContent[1].image_url.url, /^data:image\/jpeg;base64,/);
});

test('returns helpful 400 when PDF has no selectable text and no other inputs', async () => {
  const fakePdf = {
    originalname: 'scan.pdf',
    mimetype: 'application/pdf',
    buffer: Buffer.from('%PDF-1.4 empty'),
  };

  await assert.rejects(
    () =>
      generateFlashcardsWithGroq({
        files: [fakePdf],
        apiKey: 'gsk_test',
        pdfExtractor: async () => '   ',
      }),
    err => err.status === 400 && /escaneado/i.test(err.message),
  );
});

test('generateChallengePlanWithGroq (decks mode) prioritizes valid card IDs and supplements safely', async () => {
  const fetchImpl = mockFetch({
    choices: [
      {
        message: {
          content: JSON.stringify({
            title: 'Resgate de Biologia',
            detail: 'Foco nos cartões com mais erros recentes.',
            cardIds: ['c-2', 'inexistente-999'],
          }),
        },
      },
    ],
  });

  const plan = await generateChallengePlanWithGroq({
    mode: 'decks',
    prompt: 'Revisar para prova',
    targetCount: 3,
    durationDays: 7,
    candidates: [
      { id: 'c-1', deckId: 'd-1', deckName: 'Biologia', front: 'ATP?', status: 'dominado', wrongCount: 0, correctCount: 4 },
      { id: 'c-2', deckId: 'd-1', deckName: 'Biologia', front: 'Mitose?', status: 'aRevisar', wrongCount: 3, correctCount: 1 },
      { id: 'c-3', deckId: 'd-2', deckName: 'Química', front: 'pH?', status: 'aRevisar', wrongCount: 2, correctCount: 0 },
    ],
    apiKey: 'gsk_test',
    fetchImpl,
  });

  assert.equal(plan.mode, 'decks');
  assert.equal(plan.title, 'Resgate de Biologia');
  assert.equal(plan.cardIds.length, 3);
  assert.equal(plan.cardIds[0], 'c-2');
  assert.ok(!plan.cardIds.includes('inexistente-999'));
  assert.deepEqual(plan.deckIds.sort(), ['d-1', 'd-2']);
});

test('generateChallengePlanWithGroq (topic mode) shuffles quiz options and keeps correctIndex consistent', async () => {
  const fetchImpl = mockFetch({
    choices: [
      {
        message: {
          content: JSON.stringify({
            title: 'Sprint SQL',
            detail: 'Domine JOINs e agregações em 5 perguntas.',
            deckName: 'Desafio IA · SQL',
            cards: [
              {
                front: 'Qual cláusula filtra grupos após GROUP BY?',
                options: ['HAVING', 'WHERE', 'ORDER BY', 'LIMIT'],
                correctIndex: 0,
              },
            ],
          }),
        },
      },
    ],
  });

  // randInt determinístico que move o índice 0 para o final (índice 3)
  const plan = await generateChallengePlanWithGroq({
    mode: 'topic',
    prompt: 'SQL básico',
    targetCount: 5,
    durationDays: 3,
    apiKey: 'gsk_test',
    fetchImpl,
    randInt: () => 0,
  });

  assert.equal(plan.mode, 'topic');
  assert.equal(plan.deckName, 'Desafio IA · SQL');
  assert.equal(plan.cards.length, 1);
  assert.equal(plan.cards[0].options.length, 4);
  assert.notEqual(plan.cards[0].correctIndex, 0);
  assert.equal(plan.cards[0].back, 'HAVING');
  assert.equal(plan.cards[0].options[plan.cards[0].correctIndex], 'HAVING');
});

test('generateChallengePlanWithGroq (topic mode) requires a prompt', async () => {
  await assert.rejects(
    () => generateChallengePlanWithGroq({ mode: 'topic', prompt: '  ', apiKey: 'gsk_test' }),
    err => err.status === 400,
  );
});
