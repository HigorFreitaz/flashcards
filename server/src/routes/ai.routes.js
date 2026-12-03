import express from 'express';
import { randomUUID } from 'node:crypto';
import multer from 'multer';
import { pool } from '../db.js';
import { challengeJson } from '../services/challenges.js';
import {
  generateChallengePlanWithGroq,
  generateFlashcardsWithGroq,
} from '../services/ai.js';

const router = express.Router();

const upload = multer({
  storage: multer.memoryStorage(),
  limits: {
    fileSize: 10 * 1024 * 1024, // 10 MB por arquivo
    files: 6,
  },
});

function handleUpload(req, res, next) {
  if (!req.is('multipart/form-data')) {
    return next();
  }
  upload.array('files', 6)(req, res, err => {
    if (!err) return next();
    if (err instanceof multer.MulterError) {
      if (err.code === 'LIMIT_FILE_SIZE') {
        return res.status(400).json({ error: 'Cada arquivo deve ter no máximo 10 MB.' });
      }
      if (err.code === 'LIMIT_FILE_COUNT' || err.code === 'LIMIT_UNEXPECTED_FILE') {
        return res.status(400).json({ error: 'Envie no máximo 6 arquivos por vez.' });
      }
      return res.status(400).json({ error: `Erro no envio dos arquivos: ${err.message}` });
    }
    return next(err);
  });
}

router.post('/generate-cards', handleUpload, async (req, res, next) => {
  try {
    const { prompt, deckName, cardCount } = req.body || {};
    const result = await generateFlashcardsWithGroq({
      prompt,
      deckName,
      cardCount,
      files: req.files || [],
    });
    res.json(result);
  } catch (err) {
    next(err);
  }
});

router.post('/generate-challenge', async (req, res, next) => {
  try {
    const {
      mode = 'decks',
      prompt = '',
      targetCount = 10,
      durationDays = 7,
      deckIds: requestedDeckIds = [],
    } = req.body || {};

    if (mode === 'topic') {
      const plan = await generateChallengePlanWithGroq({
        mode: 'topic',
        prompt,
        targetCount,
        durationDays,
      });

      const client = await pool.connect();
      try {
        await client.query('BEGIN');
        const deckId = `deck-${randomUUID()}`;
        await client.query(
          `INSERT INTO decks (id, user_id, name, description, daily_goal, reminders_enabled, reminder_times)
           VALUES ($1, $2, $3, $4, $5, true, '["20:00"]'::jsonb)`,
          [deckId, req.userId, plan.deckName, plan.detail, Math.min(Math.max(plan.cards.length, 5), 20)],
        );

        const cardIds = [];
        for (const card of plan.cards) {
          const cardId = `card-${randomUUID()}`;
          cardIds.push(cardId);
          await client.query(
            `INSERT INTO flashcards (id, deck_id, front, back, type, status, options, correct_index, ai_generated)
             VALUES ($1, $2, $3, $4, 'text', 'novo', $5, $6, true)`,
            [
              cardId,
              deckId,
              card.front,
              card.back,
              card.options ? JSON.stringify(card.options) : null,
              card.correctIndex,
            ],
          );
        }

        const challengeId = randomUUID();
        const result = await client.query(
          `INSERT INTO challenges (id, user_id, week, title, detail, joined, kind, target_count, deck_ids, card_ids, weak_only, ends_at)
           VALUES ($1, $2, 'IA', $3, $4, true, 'ai', $5, $6, $7, false, CURRENT_TIMESTAMP + $8 * INTERVAL '1 day')
           RETURNING *`,
          [
            challengeId,
            req.userId,
            plan.title,
            plan.detail,
            cardIds.length,
            JSON.stringify([deckId]),
            JSON.stringify(cardIds),
            plan.durationDays,
          ],
        );

        await client.query('COMMIT');
        return res.status(201).json({
          challenge: challengeJson(result.rows[0]),
          createdDeckId: deckId,
          model: plan.model,
        });
      } catch (err) {
        await client.query('ROLLBACK');
        throw err;
      } finally {
        client.release();
      }
    }

    // Modo 'decks': consulta baralhos, cartões ativos e histórico de erros do usuário
    const filterDecks = Array.isArray(requestedDeckIds)
      ? requestedDeckIds.filter(id => typeof id === 'string' && id.trim())
      : [];

    const candidatesRes = await pool.query(
      `SELECT
         f.id,
         f.deck_id AS "deckId",
         d.name AS "deckName",
         f.front,
         f.status,
         COUNT(l.id) FILTER (WHERE l.correct = false)::int AS "wrongCount",
         COUNT(l.id) FILTER (WHERE l.correct = true)::int AS "correctCount"
       FROM flashcards f
       JOIN decks d ON d.id = f.deck_id
       LEFT JOIN study_logs l ON l.card_id = f.id AND l.user_id = $1
       WHERE d.user_id = $1
         AND COALESCE(f.suspended, false) = false
         AND ($2::text[] IS NULL OR d.id = ANY($2::text[]))
       GROUP BY f.id, f.deck_id, d.name, f.front, f.status`,
      [req.userId, filterDecks.length > 0 ? filterDecks : null],
    );

    const plan = await generateChallengePlanWithGroq({
      mode: 'decks',
      prompt,
      targetCount,
      durationDays,
      candidates: candidatesRes.rows,
    });

    const result = await pool.query(
      `INSERT INTO challenges (id, user_id, week, title, detail, joined, kind, target_count, deck_ids, card_ids, weak_only, ends_at)
       VALUES ($1, $2, 'IA', $3, $4, true, 'ai', $5, $6, $7, $8, CURRENT_TIMESTAMP + $9 * INTERVAL '1 day')
       RETURNING *`,
      [
        randomUUID(),
        req.userId,
        plan.title,
        plan.detail,
        plan.targetCount,
        JSON.stringify(plan.deckIds),
        JSON.stringify(plan.cardIds),
        plan.weakOnly,
        plan.durationDays,
      ],
    );

    res.status(201).json({
      challenge: challengeJson(result.rows[0]),
      createdDeckId: null,
      model: plan.model,
    });
  } catch (err) {
    next(err);
  }
});

export default router;
