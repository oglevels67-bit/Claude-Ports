import express from 'express';
import type { NextFunction, Request, Response } from 'express';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import dotenv from 'dotenv';
import { clearEngineHash, evaluateFen, searchPosition, VALID_STYLES } from './server/engine.ts';

dotenv.config();

interface CfcSearchLine {
  uci: string;
  score: number;
  depth: number;
  pv: string[];
}

interface CfcSearchResult {
  lines: CfcSearchLine[];
  depth: number;
  seldepth?: number;
  nodes: number;
  elapsed: number;
  nps: number;
  timedOut?: boolean;
  inCheck?: boolean;
  badFen?: boolean;
  opening?: string | null;
}

interface CfcEngineApi {
  NAME: string;
  VERSION: string;
  STYLES: string[];
  search(opts: Record<string, unknown>): CfcSearchResult;
  evaluate(fen: string, style?: string): number | null;
  clearHash(): void;
}

const require = createRequire(import.meta.url);
require('./server/cfc/opening-book-data.cjs');
const CfcEngine = require('./server/cfc/claude-engine.cjs') as CfcEngineApi;
const BOOK_COUNT = Object.keys((globalThis as { CLAUDE_BOOK?: Record<string, unknown> }).CLAUDE_BOOK || {}).length;

const app = express();
const PORT = Number(process.env.PORT) || 3000;
const FEN_PATTERN = /^[rnbqkpRNBQKP1-8/]+\s+[wb]\s+[KQkq-]+\s+[a-h1-8-]+(?:\s+\d+\s+\d+)?$/;
const STYLE_SET = new Set<string>([...VALID_STYLES, ...(CfcEngine.STYLES || [])]);

app.disable('x-powered-by');
app.use(express.json({ limit: '16kb' }));

// Public stateless compute API CORS (no cookies or credentials accepted)
app.use((req: Request, res: Response, next: NextFunction) => {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type');
  if (req.method === 'OPTIONS') {
    res.status(204).end();
    return;
  }
  next();
});

function validateFen(raw: unknown): string | null {
  if (typeof raw !== 'string') return null;
  const fen = raw.trim();
  if (fen.length < 10 || fen.length > 160 || !FEN_PATTERN.test(fen)) return null;
  return fen;
}

function clampNumber(raw: unknown, fallback: number, min: number, max: number): number {
  const num = typeof raw === 'number' ? raw : Number(raw);
  if (!Number.isFinite(num)) return fallback;
  return Math.max(min, Math.min(max, num));
}

app.get('/health', (_req: Request, res: Response) => {
  res.json({
    ok: true,
    engine: `Claude-For-Chess.com (${CfcEngine.NAME} ${CfcEngine.VERSION})`,
    bookPositions: BOOK_COUNT,
    uptimeSec: Math.round(process.uptime()),
  });
});

app.get('/api/ping', (_req: Request, res: Response) => {
  res.json({
    ok: true,
    engine: `Claude-For-Chess.com (${CfcEngine.NAME} ${CfcEngine.VERSION})`,
    bookPositions: BOOK_COUNT,
    uptimeSec: Math.round(process.uptime()),
  });
});

app.post('/api/eval', (req: Request, res: Response) => {
  const body = req.body as Record<string, unknown> | undefined;
  if (!body || typeof body !== 'object') {
    res.status(400).json({ ok: false, error: 'Request body must be a JSON object.' });
    return;
  }
  const fen = validateFen(body.fen);
  if (!fen) {
    res.status(400).json({ ok: false, error: 'Invalid or missing FEN string.' });
    return;
  }
  const styleRaw = typeof body.style === 'string' ? body.style.trim() : 'Normal';
  const style = STYLE_SET.has(styleRaw) ? styleRaw : 'Normal';
  const engineBackend = body.engine === 'turbo' ? 'turbo' : 'chesscom';

  if (engineBackend === 'turbo') {
    const result = evaluateFen(fen);
    if (!result) {
      res.status(400).json({ ok: false, error: 'Unable to parse FEN board state.' });
      return;
    }
    res.json({ ok: true, score: result.score, inCheck: result.inCheck, engine: 'Turbo V8 Typed' });
    return;
  }

  const score = CfcEngine.evaluate(fen, style);
  if (score === null) {
    res.status(400).json({ ok: false, error: 'Unable to parse FEN board state.' });
    return;
  }
  const checkInfo = evaluateFen(fen);
  res.json({
    ok: true,
    score,
    inCheck: checkInfo ? checkInfo.inCheck : false,
    engine: `Claude-For-Chess.com (${CfcEngine.NAME} ${CfcEngine.VERSION})`,
  });
});

function parseBoolean(raw: unknown, fallback: boolean): boolean {
  if (typeof raw === 'boolean') return raw;
  if (typeof raw === 'string') {
    const normalized = raw.trim().toLowerCase();
    if (normalized === 'false' || normalized === '0' || normalized === 'no') return false;
    if (normalized === 'true' || normalized === '1' || normalized === 'yes') return true;
  }
  return fallback;
}

function runSearchRequest(params: Record<string, unknown> | undefined, res: Response): void {
  if (!params || typeof params !== 'object') {
    res.status(400).json({ ok: false, error: 'Search parameters must be provided.' });
    return;
  }
  const fen = validateFen(params.fen);
  if (!fen) {
    res.status(400).json({ ok: false, error: 'Invalid or missing FEN string.' });
    return;
  }

  const timeLimitMs = clampNumber(params.timeLimitMs, 380, 25, 8000);
  const softLimitMs = clampNumber(params.softLimitMs, Math.round(timeLimitMs * 0.55), 15, timeLimitMs);
  const maxDepth = Math.round(clampNumber(params.maxDepth, 24, 1, 30));
  const minDepth = Math.round(clampNumber(params.minDepth, 4, 1, maxDepth));
  const multiPV = Math.round(clampNumber(params.multiPV, 1, 1, 3));
  const styleRaw = typeof params.style === 'string' ? params.style.trim() : 'Normal';
  const style = STYLE_SET.has(styleRaw) ? styleRaw : 'Normal';
  const engineBackend = params.engine === 'turbo' ? 'turbo' : 'chesscom';

  if (engineBackend === 'turbo') {
    const result = searchPosition({
      fen,
      timeLimitMs,
      softLimitMs,
      maxDepth,
      minDepth,
      multiPV,
      style,
    });
    if (result.badFen) {
      res.status(400).json({ ok: false, error: 'Unable to parse FEN board state.' });
      return;
    }
    res.json({
      ok: true,
      ...result,
      opening: null,
      engine: 'Turbo V8 Typed',
    });
    return;
  }

  const cfcRes = CfcEngine.search({
    fen,
    timeLimit: timeLimitMs / 1000,
    softLimit: softLimitMs / 1000,
    maxDepth,
    minDepth,
    multiPV,
    style,
    useBook: parseBoolean(params.useBook, true),
    allowGambitsAnyStyle: parseBoolean(params.allowGambitsAnyStyle, false),
    qchecks: parseBoolean(params.qchecks, timeLimitMs > 550),
    singular: parseBoolean(params.singular, timeLimitMs > 550),
  });

  if (cfcRes.badFen) {
    res.status(400).json({ ok: false, error: 'Unable to parse FEN board state.' });
    return;
  }

  res.json({
    ok: true,
    lines: cfcRes.lines || [],
    depth: cfcRes.depth || 0,
    selDepth: cfcRes.seldepth ?? cfcRes.depth ?? 0,
    nodes: cfcRes.nodes || 0,
    elapsedMs: Math.round(((cfcRes.elapsed || 0) * 1000) * 10) / 10,
    nps: Math.round(cfcRes.nps || 0),
    timedOut: Boolean(cfcRes.timedOut),
    inCheck: Boolean(cfcRes.inCheck),
    opening: cfcRes.opening || null,
    engine: `Claude-For-Chess.com (${CfcEngine.NAME} ${CfcEngine.VERSION})`,
  });
}

app.get('/api/search', (req: Request, res: Response) => {
  runSearchRequest(req.query as Record<string, unknown>, res);
});

app.post('/api/search', (req: Request, res: Response) => {
  runSearchRequest(req.body as Record<string, unknown> | undefined, res);
});

app.post('/api/reset', (_req: Request, res: Response) => {
  CfcEngine.clearHash();
  clearEngineHash();
  res.json({ ok: true });
});

async function start(): Promise<void> {
  const distDir = path.resolve(process.cwd(), 'dist');
  const isProd =
    process.env.NODE_ENV === 'production' ||
    process.env.npm_lifecycle_event === 'start' ||
    !fs.existsSync(path.resolve(process.cwd(), 'node_modules/vite'));

  if (!isProd) {
    const viteMod = await import('vite');
    const vite = await viteMod.createServer({
      server: { middlewareMode: true },
      appType: 'spa',
    });
    app.use(vite.middlewares);
  } else if (fs.existsSync(distDir)) {
    app.use(express.static(distDir));
    app.get('*', (_req: Request, res: Response) => {
      res.sendFile(path.join(distDir, 'index.html'));
    });
  }

  app.listen(PORT, '0.0.0.0', () => {
    console.log(`Claude Chess Remote Engine listening on http://0.0.0.0:${PORT}`);
  });
}

start().catch((err) => {
  console.error('Failed to start server:', err);
  process.exit(1);
});
