import express from 'express';
import multer from 'multer';
import { generateFlashcardsWithGroq } from '../services/ai.js';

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

export default router;
