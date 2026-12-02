// High-speed V8 typed-array chess engine (Claude 7 Engine)
// Zero-allocation inner search loop using Int32Array state & transposition tables.

export interface EngineLine {
  uci: string;
  score: number;
  depth: number;
  pv: string[];
}

export interface SearchOptions {
  fen: string;
  timeLimitMs?: number;
  softLimitMs?: number;
  maxDepth?: number;
  minDepth?: number;
  multiPV?: number;
  style?: string;
}

export interface SearchResult {
  lines: EngineLine[];
  depth: number;
  selDepth: number;
  nodes: number;
  elapsedMs: number;
  nps: number;
  timedOut: boolean;
  inCheck: boolean;
  noMoves?: boolean;
  badFen?: boolean;
}

export const VALID_STYLES = [
  'Normal',
  'Aggressive',
  'Defensive',
  'Passive',
  'Tal',
  'Petrosian',
  'Fischer',
  'Kasparov',
  'Karpov',
  'Carlsen',
  'Capablanca',
  'Morphy',
  'Alien',
] as const;

interface StyleParam {
  draw: number;
  rootCapture: number;
  rootCheck: number;
  rootQuiet: number;
  rootCastle: number;
}

const STYLE_MAP: Record<string, StyleParam> = {
  Normal: { draw: 0, rootCapture: 0, rootCheck: 0, rootQuiet: 0, rootCastle: 4 },
  Aggressive: { draw: -14, rootCapture: 6, rootCheck: 8, rootQuiet: 0, rootCastle: 0 },
  Defensive: { draw: 6, rootCapture: 0, rootCheck: 0, rootQuiet: 2, rootCastle: 8 },
  Passive: { draw: 12, rootCapture: -2, rootCheck: -3, rootQuiet: 5, rootCastle: 6 },
  Tal: { draw: -20, rootCapture: 8, rootCheck: 10, rootQuiet: -1, rootCastle: 0 },
  Petrosian: { draw: 10, rootCapture: -2, rootCheck: -3, rootQuiet: 4, rootCastle: 8 },
  Fischer: { draw: -4, rootCapture: 2, rootCheck: 0, rootQuiet: 0, rootCastle: 4 },
  Kasparov: { draw: -12, rootCapture: 4, rootCheck: 5, rootQuiet: 0, rootCastle: 2 },
  Karpov: { draw: 4, rootCapture: 0, rootCheck: -2, rootQuiet: 3, rootCastle: 5 },
  Carlsen: { draw: -6, rootCapture: 0, rootCheck: 0, rootQuiet: 2, rootCastle: 4 },
  Capablanca: { draw: 0, rootCapture: 1, rootCheck: -2, rootQuiet: 3, rootCastle: 5 },
  Morphy: { draw: -12, rootCapture: 4, rootCheck: 7, rootQuiet: 0, rootCastle: 6 },
  Alien: { draw: -18, rootCapture: 7, rootCheck: 9, rootQuiet: -1, rootCastle: 0 },
};

const INF = 1000000;
const MATE = 30000;
const MATE_BOUND = 29000;
const MAXPLY = 64;
const TT_BITS = 20;
const TT_SIZE = 1 << TT_BITS; // 1,048,576 entries
const TT_MASK = TT_SIZE - 1;

// Piece encoding: 0 empty, -1 offboard
// White: 1=P, 2=N, 3=B, 4=R, 5=Q, 6=K
// Black: 9=p, 10=n, 11=b, 12=r, 13=q, 14=k
const PTYPE = new Int8Array(16);
const PCOLOR = new Int8Array(16);
for (let p = 1; p <= 6; p++) {
  PTYPE[p] = p;
  PCOLOR[p] = 1;
  PTYPE[p + 8] = p;
  PCOLOR[p + 8] = 2;
}

const PIECE_VAL = new Int32Array([0, 100, 320, 330, 500, 900, 20000]);
const MG_VAL = new Int32Array([0, 82, 337, 365, 477, 1025, 0]);
const EG_VAL = new Int32Array([0, 94, 281, 297, 512, 936, 0]);
const PHASE_W = new Int32Array([0, 0, 1, 1, 2, 4, 0]);
const MOB_W = new Int32Array([0, 0, 4, 4, 2, 1, 0]);
const PASSED_BONUS = new Int32Array([0, 8, 16, 30, 56, 95, 152, 0]);
const ATK_UNIT = new Int32Array([0, 0, 2, 2, 3, 5, 0]);

const KNIGHT_DIRS = new Int32Array([-21, -19, -12, -8, 8, 12, 19, 21]);
const BISHOP_DIRS = new Int32Array([-11, -9, 9, 11]);
const ROOK_DIRS = new Int32Array([-10, -1, 1, 10]);
const QUEEN_DIRS = new Int32Array([-11, -10, -9, -1, 1, 9, 10, 11]);

// PeSTO middlegame & endgame PSTs (a8..h1 index 0..63 from white perspective, rank 7 down to 0)
const PESTO_MG: number[][] = [
  [],
  [
    0, 0, 0, 0, 0, 0, 0, 0,
    98, 134, 61, 95, 68, 126, 34, -11,
    -6, 7, 26, 31, 65, 56, 25, -20,
    -14, 13, 6, 21, 23, 12, 17, -23,
    -27, -2, -5, 12, 17, 6, 10, -25,
    -26, -4, -4, -10, 3, 3, 33, -12,
    -35, -1, -20, -23, -15, 24, 38, -22,
    0, 0, 0, 0, 0, 0, 0, 0,
  ],
  [
    -167, -89, -34, -49, 61, -97, -15, -107,
    -73, -41, 72, 36, 23, 62, 7, -17,
    -47, 60, 37, 65, 84, 129, 73, 44,
    -9, 17, 19, 53, 37, 69, 18, 22,
    -13, 4, 16, 13, 28, 19, 21, -8,
    -23, -9, 12, 10, 19, 17, 25, -16,
    -29, -53, -12, -3, -1, 18, -14, -19,
    -105, -21, -58, -33, -17, -28, -19, -23,
  ],
  [
    -29, 4, -82, -37, -25, -42, 7, -8,
    -26, 16, -18, -13, 30, 59, 18, -47,
    -16, 37, 43, 40, 35, 50, 37, -2,
    -4, 5, 19, 50, 37, 37, 7, -2,
    -6, 13, 13, 26, 34, 12, 10, 4,
    0, 15, 15, 15, 14, 27, 18, 10,
    4, 15, 16, 0, 7, 21, 33, 1,
    -33, -3, -14, -21, -13, -12, -39, -21,
  ],
  [
    32, 42, 32, 51, 63, 9, 31, 43,
    27, 32, 58, 62, 80, 67, 26, 44,
    -5, 19, 26, 36, 17, 45, 61, 16,
    -24, -11, 7, 26, 24, 35, -8, -20,
    -36, -26, -12, -1, 9, -7, 6, -23,
    -45, -25, -16, -17, 3, 0, -5, -33,
    -44, -16, -20, -9, -1, 11, -6, -71,
    -19, -13, 1, 17, 16, 7, -37, -26,
  ],
  [
    -28, 0, 29, 12, 59, 44, 43, 45,
    -24, -39, -5, 1, -16, 57, 28, 54,
    -13, -17, 7, 8, 29, 56, 47, 57,
    -27, -27, -16, -16, -1, 17, -2, 1,
    -9, -26, -9, -10, -2, -4, 3, -3,
    -14, 2, -11, -2, -5, 2, 14, 5,
    -35, -8, 11, 2, 8, 15, -3, 1,
    -1, -18, -9, 10, -15, -25, -31, -50,
  ],
  [
    -65, 23, 16, -15, -56, -34, 2, 13,
    29, -1, -20, -7, -8, -4, -38, -29,
    -9, 24, 2, -16, -20, 6, 22, -22,
    -17, -20, -12, -27, -30, -25, -14, -36,
    -49, -1, -27, -39, -46, -44, -33, -51,
    -14, -14, -22, -46, -44, -30, -15, -27,
    1, 7, -8, -64, -43, -16, 9, 8,
    -15, 36, 12, -54, 8, -28, 24, 14,
  ],
];

const PESTO_EG: number[][] = [
  [],
  [
    0, 0, 0, 0, 0, 0, 0, 0,
    178, 173, 158, 134, 147, 132, 165, 187,
    94, 100, 85, 67, 56, 53, 82, 84,
    32, 24, 13, 5, -2, 4, 17, 17,
    13, 9, -3, -7, -7, -8, 3, -1,
    4, 7, -6, 1, 0, -5, -1, -8,
    13, 8, 8, 10, 13, 0, 2, -7,
    0, 0, 0, 0, 0, 0, 0, 0,
  ],
  [
    -58, -38, -13, -28, -31, -27, -63, -99,
    -25, -8, -25, -2, -9, -25, -24, -52,
    -24, -20, 10, 9, -1, -9, -19, -41,
    -17, 3, 22, 22, 22, 11, 8, -18,
    -18, -6, 16, 25, 16, 17, 4, -18,
    -23, -3, -1, 15, 10, -3, -20, -22,
    -42, -20, -10, -5, -2, -20, -23, -44,
    -29, -51, -23, -15, -22, -18, -50, -64,
  ],
  [
    -14, -21, -11, -8, -7, -9, -17, -24,
    -8, -4, 7, -12, -3, -13, -4, -14,
    2, -8, 0, -1, -2, 6, 0, 4,
    -3, 9, 12, 9, 14, 10, 3, 2,
    -6, 3, 13, 19, 7, 10, -3, -9,
    -12, -3, 8, 10, 13, 3, -7, -15,
    -14, -18, -7, -1, 4, -9, -15, -27,
    -23, -9, -23, -5, -9, -16, -5, -17,
  ],
  [
    13, 10, 18, 15, 12, 12, 8, 5,
    11, 13, 13, 11, -3, 3, 8, 3,
    7, 7, 7, 5, 4, -3, -5, -3,
    4, 3, 13, 1, 2, 1, -1, 2,
    3, 5, 8, 4, -5, -6, -8, -11,
    -4, 0, -5, -1, -7, -12, -8, -16,
    -6, -6, 0, 2, -9, -9, -11, -3,
    -9, 2, 3, -1, -5, -13, 4, -20,
  ],
  [
    -9, 22, 22, 27, 27, 19, 10, 20,
    -17, 20, 32, 41, 58, 25, 30, 0,
    -20, 6, 9, 49, 47, 35, 19, 9,
    3, 22, 24, 45, 57, 40, 57, 36,
    -18, 28, 19, 47, 31, 34, 39, 23,
    -16, -27, 15, 6, 9, 17, 10, 5,
    -22, -23, -30, -16, -16, -23, -36, -32,
    -33, -28, -22, -43, -5, -32, -20, -41,
  ],
  [
    -74, -35, -18, -18, -11, 15, 4, -17,
    -12, 17, 14, 17, 17, 38, 23, 11,
    10, 17, 23, 15, 20, 45, 44, 13,
    -8, 22, 24, 27, 26, 33, 26, 3,
    -18, -4, 21, 24, 27, 23, 9, -11,
    -19, -3, 11, 21, 23, 16, 7, -9,
    -27, -11, 4, 13, 14, 4, -5, -17,
    -53, -34, -21, -11, -28, -14, -24, -43,
  ],
];

// Precomputed 120-board coordinate lookups
const SQ64 = new Int8Array(120).fill(-1);
const SQ120 = new Int8Array(64);
const RANK120 = new Int8Array(120).fill(-1);
const FILE120 = new Int8Array(120).fill(-1);
const PST_MG = Array.from({ length: 16 }, () => new Int32Array(120));
const PST_EG = Array.from({ length: 16 }, () => new Int32Array(120));
const KDIST = Array.from({ length: 120 }, () => new Int8Array(120));
const RAYDIR = Array.from({ length: 120 }, () => new Int8Array(120));
const KNIGHT_DELTA = new Uint8Array(256); // index = (ek - to + 128)
const SQ_NAMES: string[] = new Array(120).fill('');

for (let r = 0; r < 8; r++) {
  for (let f = 0; f < 8; f++) {
    const sq = 21 + r * 10 + f;
    const idx64 = r * 8 + f;
    SQ64[sq] = idx64;
    SQ120[idx64] = sq;
    RANK120[sq] = r;
    FILE120[sq] = f;
    SQ_NAMES[sq] = String.fromCharCode(97 + f) + String(r + 1);

    const wIdx = (7 - r) * 8 + f;
    const bIdx = r * 8 + f;
    for (let pt = 1; pt <= 6; pt++) {
      PST_MG[pt][sq] = MG_VAL[pt] + PESTO_MG[pt][wIdx];
      PST_EG[pt][sq] = EG_VAL[pt] + PESTO_EG[pt][wIdx];
      PST_MG[pt + 8][sq] = -(MG_VAL[pt] + PESTO_MG[pt][bIdx]);
      PST_EG[pt + 8][sq] = -(EG_VAL[pt] + PESTO_EG[pt][bIdx]);
    }
  }
}

for (let i = 0; i < 64; i++) {
  const a = SQ120[i];
  for (let j = 0; j < 64; j++) {
    const b = SQ120[j];
    const dr = Math.abs(RANK120[a] - RANK120[b]);
    const df = Math.abs(FILE120[a] - FILE120[b]);
    KDIST[a][b] = dr > df ? dr : df;
  }
  for (let d = 0; d < 8; d++) {
    const step = QUEEN_DIRS[d];
    let cur = a + step;
    while (RANK120[cur] !== -1) {
      RAYDIR[a][cur] = step;
      cur += step;
    }
  }
}
for (let d = 0; d < 8; d++) {
  KNIGHT_DELTA[KNIGHT_DIRS[d] + 128] = 1;
}

// Deterministic Zobrist 32-bit x2 keys (zero BigInt allocation)
let rng = 0x9e3779b9;
function nextRand32(): number {
  rng ^= rng << 13;
  rng ^= rng >>> 17;
  rng ^= rng << 5;
  return rng | 0;
}

const ZP1 = Array.from({ length: 16 }, () => new Int32Array(120));
const ZP2 = Array.from({ length: 16 }, () => new Int32Array(120));
for (let p = 1; p <= 14; p++) {
  if (p === 7 || p === 8) continue;
  for (let i = 0; i < 64; i++) {
    const sq = SQ120[i];
    ZP1[p][sq] = nextRand32();
    ZP2[p][sq] = nextRand32();
  }
}
const ZC1 = new Int32Array(16);
const ZC2 = new Int32Array(16);
for (let i = 0; i < 16; i++) {
  ZC1[i] = nextRand32();
  ZC2[i] = nextRand32();
}
const ZEP1 = new Int32Array(120);
const ZEP2 = new Int32Array(120);
for (let i = 0; i < 64; i++) {
  const sq = SQ120[i];
  ZEP1[sq] = nextRand32();
  ZEP2[sq] = nextRand32();
}
const ZSIDE1 = nextRand32();
const ZSIDE2 = nextRand32();

// Castling mask cleared per square touch
const CASTLE_MASK = new Uint8Array(120).fill(15);
CASTLE_MASK[21] = 15 & ~2; // a1
CASTLE_MASK[25] = 15 & ~3; // e1
CASTLE_MASK[28] = 15 & ~1; // h1
CASTLE_MASK[91] = 15 & ~8; // a8
CASTLE_MASK[95] = 15 & ~12; // e8
CASTLE_MASK[98] = 15 & ~4; // h8

// LMR table
const LMR = Array.from({ length: 64 }, () => new Int8Array(64));
for (let d = 1; d < 64; d++) {
  for (let m = 1; m < 64; m++) {
    LMR[d][m] = Math.floor(0.6 + (Math.log(d) * Math.log(m)) / 2.4);
  }
}

// Persistent Engine State (single-threaded V8 worker/call)
const board = new Int8Array(120);
const ttKey = new Int32Array(TT_SIZE);
const ttMove = new Int32Array(TT_SIZE);
const ttScore = new Int32Array(TT_SIZE);
const ttDepth = new Int8Array(TT_SIZE);
const ttFlag = new Uint8Array(TT_SIZE);
const ttGen = new Uint8Array(TT_SIZE);
let ttGeneration = 1;

const KILLER1 = new Int32Array(MAXPLY + 4);
const KILLER2 = new Int32Array(MAXPLY + 4);
const HISTORY = new Int32Array(8192);
const COUNTER = new Int32Array(16 * 128);
const SEVAL = new Int32Array(MAXPLY + 4);
const MOVEAT = new Int32Array(MAXPLY + 4);
const PIECEAT = new Int8Array(MAXPLY + 4);

const MV = Array.from({ length: MAXPLY + 4 }, () => new Int32Array(256));
const MSC = Array.from({ length: MAXPLY + 4 }, () => new Int32Array(256));
const PV = Array.from({ length: MAXPLY + 4 }, () => new Int32Array(MAXPLY + 4));
const PVLEN = new Int32Array(MAXPLY + 4);
const QUIETS = Array.from({ length: MAXPLY + 4 }, () => new Int32Array(256));

// Undo stack (max 512 plies)
const MAX_HIST = 512;
const uCap = new Int8Array(MAX_HIST);
const uCas = new Uint8Array(MAX_HIST);
const uEp = new Int8Array(MAX_HIST);
const uHalf = new Int16Array(MAX_HIST);
const uH1 = new Int32Array(MAX_HIST);
const uH2 = new Int32Array(MAX_HIST);
const uMg = new Int32Array(MAX_HIST);
const uEg = new Int32Array(MAX_HIST);
const uPhase = new Int16Array(MAX_HIST);
const uNpm1 = new Int16Array(MAX_HIST);
const uNpm2 = new Int16Array(MAX_HIST);
const uK1 = new Int8Array(MAX_HIST);
const uK2 = new Int8Array(MAX_HIST);

// Attack/SEE scratch
const pawnAttW = new Int32Array(120);
const pawnAttB = new Int32Array(120);
let pawnAttStamp = 0;
const pawnMinFileW = new Int8Array(8);
const pawnMaxFileB = new Int8Array(8);
const pawnFileCntW = new Int8Array(8);
const pawnFileCntB = new Int8Array(8);
const seeGain = new Int32Array(32);
const seeRmSq = new Int32Array(64);
const seeRmPc = new Int8Array(64);

let side = 1; // 1 white, 2 black
let rootSide = 1;
let castle = 0;
let epSq = 0;
let half = 0;
let sp = 0;
let h1 = 0;
let h2 = 0;
let mg = 0;
let eg = 0;
let phase = 0;
let npm1 = 0;
let npm2 = 0;
let kingSq1 = 25;
let kingSq2 = 95;
let drawBase = 0;

let nodes = 0;
let selDepth = 0;
let stopFlag = false;
let deadlineMs = 0;

function encMove(from: number, to: number, promo: number, flag: number): number {
  return from | (to << 7) | (promo << 14) | (flag << 17);
}

function moveToUci(m: number): string {
  const from = m & 127;
  const to = (m >> 7) & 127;
  const promo = (m >> 14) & 7;
  const pChar = promo === 2 ? 'n' : promo === 3 ? 'b' : promo === 4 ? 'r' : promo === 5 ? 'q' : '';
  return SQ_NAMES[from] + SQ_NAMES[to] + pChar;
}

function setFen(fen: string): boolean {
  if (typeof fen !== 'string' || fen.length < 10 || fen.length > 160) return false;
  const parts = fen.trim().split(/\s+/);
  if (parts.length < 4) return false;

  board.fill(-1);
  for (let i = 0; i < 64; i++) board[SQ120[i]] = 0;

  const rows = parts[0].split('/');
  if (rows.length !== 8) return false;

  mg = 0;
  eg = 0;
  phase = 0;
  npm1 = 0;
  npm2 = 0;
  kingSq1 = 0;
  kingSq2 = 0;
  h1 = 0;
  h2 = 0;

  const map: Record<string, number> = {
    P: 1, N: 2, B: 3, R: 4, Q: 5, K: 6,
    p: 9, n: 10, b: 11, r: 12, q: 13, k: 14,
  };

  for (let rIdx = 0; rIdx < 8; rIdx++) {
    const r = 7 - rIdx;
    const row = rows[rIdx];
    let f = 0;
    for (let i = 0; i < row.length; i++) {
      const ch = row[i];
      const code = ch.charCodeAt(0);
      if (code >= 49 && code <= 56) {
        f += code - 48;
      } else {
        const p = map[ch];
        if (!p || f >= 8) return false;
        const sq = 21 + r * 10 + f;
        board[sq] = p;
        const pt = PTYPE[p];
        mg += PST_MG[p][sq];
        eg += PST_EG[p][sq];
        phase += PHASE_W[pt];
        if (pt >= 2 && pt <= 5) {
          if (PCOLOR[p] === 1) npm1++;
          else npm2++;
        }
        if (p === 6) kingSq1 = sq;
        else if (p === 14) kingSq2 = sq;
        h1 ^= ZP1[p][sq];
        h2 ^= ZP2[p][sq];
        f++;
      }
    }
    if (f !== 8) return false;
  }

  if (kingSq1 === 0 || kingSq2 === 0) return false;

  side = parts[1] === 'w' ? 1 : parts[1] === 'b' ? 2 : 0;
  if (side === 0) return false;
  if (side === 2) {
    h1 ^= ZSIDE1;
    h2 ^= ZSIDE2;
  }

  castle = 0;
  const casStr = parts[2];
  if (casStr !== '-') {
    if (casStr.includes('K')) castle |= 1;
    if (casStr.includes('Q')) castle |= 2;
    if (casStr.includes('k')) castle |= 4;
    if (casStr.includes('q')) castle |= 8;
  }
  h1 ^= ZC1[castle];
  h2 ^= ZC2[castle];

  epSq = 0;
  const epStr = parts[3];
  if (epStr !== '-' && epStr.length === 2) {
    const ef = epStr.charCodeAt(0) - 97;
    const er = epStr.charCodeAt(1) - 49;
    if (ef >= 0 && ef < 8 && er >= 0 && er < 8) {
      epSq = 21 + er * 10 + ef;
      h1 ^= ZEP1[epSq];
      h2 ^= ZEP2[epSq];
    }
  }

  half = parts[4] ? Math.max(0, Math.min(200, parseInt(parts[4], 10) || 0)) : 0;
  sp = 0;
  return true;
}

function isAttacked(sq: number, bySide: number): boolean {
  const base = bySide === 1 ? 0 : 8;
  // Pawns
  const pawn = base + 1;
  if (bySide === 1) {
    if (board[sq - 9] === pawn || board[sq - 11] === pawn) return true;
  } else {
    if (board[sq + 9] === pawn || board[sq + 11] === pawn) return true;
  }
  // Knights
  const knight = base + 2;
  for (let i = 0; i < 8; i++) {
    if (board[sq + KNIGHT_DIRS[i]] === knight) return true;
  }
  // Kings
  const king = base + 6;
  for (let i = 0; i < 8; i++) {
    if (board[sq + QUEEN_DIRS[i]] === king) return true;
  }
  // Bishops / Queens
  const bishop = base + 3;
  const queen = base + 5;
  for (let i = 0; i < 4; i++) {
    const d = BISHOP_DIRS[i];
    let cur = sq + d;
    let q = board[cur];
    while (q === 0) {
      cur += d;
      q = board[cur];
    }
    if (q === bishop || q === queen) return true;
  }
  // Rooks / Queens
  const rook = base + 4;
  for (let i = 0; i < 4; i++) {
    const d = ROOK_DIRS[i];
    let cur = sq + d;
    let q = board[cur];
    while (q === 0) {
      cur += d;
      q = board[cur];
    }
    if (q === rook || q === queen) return true;
  }
  return false;
}

function inCheck(): boolean {
  return isAttacked(side === 1 ? kingSq1 : kingSq2, 3 - side);
}

function givesCheckAfter(from: number, to: number, flag: number, us: number): boolean {
  const ek = us === 1 ? kingSq2 : kingSq1;
  if (flag >= 2) return isAttacked(ek, us);
  const pt = PTYPE[board[to]];
  if (pt === 1) {
    if (us === 1) {
      if (to + 9 === ek || to + 11 === ek) return true;
    } else {
      if (to - 9 === ek || to - 11 === ek) return true;
    }
  } else if (pt === 2) {
    const d = ek - to + 128;
    if (d >= 0 && d < 256 && KNIGHT_DELTA[d] === 1) return true;
  }
  const own = us === 1 ? 0 : 8;
  const bishop = own + 3;
  const rook = own + 4;
  const queen = own + 5;
  const row = RAYDIR[ek];
  let step = row[to];
  if (step !== 0) {
    let sq = ek + step;
    let q = board[sq];
    while (q === 0) {
      sq += step;
      q = board[sq];
    }
    if (step === 1 || step === -1 || step === 10 || step === -10) {
      if (q === rook || q === queen) return true;
    } else if (q === bishop || q === queen) {
      return true;
    }
  }
  step = row[from];
  if (step !== 0) {
    let sq = ek + step;
    let q = board[sq];
    while (q === 0) {
      sq += step;
      q = board[sq];
    }
    if (step === 1 || step === -1 || step === 10 || step === -10) {
      if (q === rook || q === queen) return true;
    } else if (q === bishop || q === queen) {
      return true;
    }
  }
  return false;
}

function makeMove(m: number, wasInCheck: boolean): boolean {
  const from = m & 127;
  const to = (m >> 7) & 127;
  const promo = (m >> 14) & 7;
  const flag = (m >> 17) & 7;

  const mover = board[from];
  const cap = board[to];
  const us = side;
  const pt = PTYPE[mover];

  uCap[sp] = cap;
  uCas[sp] = castle;
  uEp[sp] = epSq;
  uHalf[sp] = half;
  uH1[sp] = h1;
  uH2[sp] = h2;
  uMg[sp] = mg;
  uEg[sp] = eg;
  uPhase[sp] = phase;
  uNpm1[sp] = npm1;
  uNpm2[sp] = npm2;
  uK1[sp] = kingSq1;
  uK2[sp] = kingSq2;
  sp++;

  if (epSq !== 0) {
    h1 ^= ZEP1[epSq];
    h2 ^= ZEP2[epSq];
    epSq = 0;
  }
  h1 ^= ZC1[castle];
  h2 ^= ZC2[castle];

  // Clear mover from `from`
  board[from] = 0;
  h1 ^= ZP1[mover][from];
  h2 ^= ZP2[mover][from];
  mg -= PST_MG[mover][from];
  eg -= PST_EG[mover][from];

  // Remove captured piece
  if (cap !== 0) {
    const cpt = PTYPE[cap];
    h1 ^= ZP1[cap][to];
    h2 ^= ZP2[cap][to];
    mg -= PST_MG[cap][to];
    eg -= PST_EG[cap][to];
    phase -= PHASE_W[cpt];
    if (cpt >= 2 && cpt <= 5) {
      if (PCOLOR[cap] === 1) npm1--;
      else npm2--;
    }
  } else if (flag === 2) {
    const epCapSq = us === 1 ? to - 10 : to + 10;
    const epPiece = board[epCapSq];
    board[epCapSq] = 0;
    h1 ^= ZP1[epPiece][epCapSq];
    h2 ^= ZP2[epPiece][epCapSq];
    mg -= PST_MG[epPiece][epCapSq];
    eg -= PST_EG[epPiece][epCapSq];
  }

  // Place mover/promoted piece at `to`
  const placed = promo !== 0 ? (us === 1 ? promo : promo + 8) : mover;
  board[to] = placed;
  h1 ^= ZP1[placed][to];
  h2 ^= ZP2[placed][to];
  mg += PST_MG[placed][to];
  eg += PST_EG[placed][to];

  if (promo !== 0) {
    phase += PHASE_W[promo];
    if (us === 1) npm1++;
    else npm2++;
  }

  if (pt === 6) {
    if (us === 1) kingSq1 = to;
    else kingSq2 = to;
  }

  if (flag === 1) {
    epSq = us === 1 ? from + 10 : from - 10;
    h1 ^= ZEP1[epSq];
    h2 ^= ZEP2[epSq];
  } else if (flag === 3) {
    const rf = to + 1;
    const rt = to - 1;
    const rk = board[rf];
    board[rf] = 0;
    board[rt] = rk;
    h1 ^= ZP1[rk][rf] ^ ZP1[rk][rt];
    h2 ^= ZP2[rk][rf] ^ ZP2[rk][rt];
    mg += PST_MG[rk][rt] - PST_MG[rk][rf];
    eg += PST_EG[rk][rt] - PST_EG[rk][rf];
  } else if (flag === 4) {
    const rf = to - 2;
    const rt = to + 1;
    const rk = board[rf];
    board[rf] = 0;
    board[rt] = rk;
    h1 ^= ZP1[rk][rf] ^ ZP1[rk][rt];
    h2 ^= ZP2[rk][rf] ^ ZP2[rk][rt];
    mg += PST_MG[rk][rt] - PST_MG[rk][rf];
    eg += PST_EG[rk][rt] - PST_EG[rk][rf];
  }

  castle &= CASTLE_MASK[from] & CASTLE_MASK[to];
  h1 ^= ZC1[castle];
  h2 ^= ZC2[castle];

  half = pt === 1 || cap !== 0 || flag === 2 ? 0 : half + 1;
  side = 3 - us;
  h1 ^= ZSIDE1;
  h2 ^= ZSIDE2;

  // King safety check
  if (wasInCheck || pt === 6 || flag === 2 || RAYDIR[us === 1 ? kingSq1 : kingSq2][from] !== 0) {
    if (isAttacked(us === 1 ? kingSq1 : kingSq2, 3 - us)) {
      unmakeMove(m);
      return false;
    }
  }
  return true;
}

function unmakeMove(m: number): void {
  sp--;
  const from = m & 127;
  const to = (m >> 7) & 127;
  const promo = (m >> 14) & 7;
  const flag = (m >> 17) & 7;

  const us = 3 - side;
  side = us;

  const placed = board[to];
  board[from] = promo !== 0 ? (us === 1 ? 1 : 9) : placed;
  board[to] = uCap[sp];

  if (flag === 2) {
    const epCapSq = us === 1 ? to - 10 : to + 10;
    board[epCapSq] = us === 1 ? 9 : 1;
  } else if (flag === 3) {
    const rf = to + 1;
    const rt = to - 1;
    board[rf] = board[rt];
    board[rt] = 0;
  } else if (flag === 4) {
    const rf = to - 2;
    const rt = to + 1;
    board[rf] = board[rt];
    board[rt] = 0;
  }

  castle = uCas[sp];
  epSq = uEp[sp];
  half = uHalf[sp];
  h1 = uH1[sp];
  h2 = uH2[sp];
  mg = uMg[sp];
  eg = uEg[sp];
  phase = uPhase[sp];
  npm1 = uNpm1[sp];
  npm2 = uNpm2[sp];
  kingSq1 = uK1[sp];
  kingSq2 = uK2[sp];
}

function makeNull(): void {
  uCap[sp] = 0;
  uCas[sp] = castle;
  uEp[sp] = epSq;
  uHalf[sp] = half;
  uH1[sp] = h1;
  uH2[sp] = h2;
  uMg[sp] = mg;
  uEg[sp] = eg;
  uPhase[sp] = phase;
  uNpm1[sp] = npm1;
  uNpm2[sp] = npm2;
  uK1[sp] = kingSq1;
  uK2[sp] = kingSq2;
  sp++;

  if (epSq !== 0) {
    h1 ^= ZEP1[epSq];
    h2 ^= ZEP2[epSq];
    epSq = 0;
  }
  half++;
  side = 3 - side;
  h1 ^= ZSIDE1;
  h2 ^= ZSIDE2;
}

function unmakeNull(): void {
  sp--;
  side = 3 - side;
  castle = uCas[sp];
  epSq = uEp[sp];
  half = uHalf[sp];
  h1 = uH1[sp];
  h2 = uH2[sp];
}

function generate(list: Int32Array, capturesOnly: boolean): number {
  let n = 0;
  const us = side;
  const them = 3 - us;
  const ownMin = us === 1 ? 1 : 9;
  const ownMax = us === 1 ? 6 : 14;
  const pDir = us === 1 ? 10 : -10;
  const pStartR = us === 1 ? 1 : 6;
  const pPromoR = us === 1 ? 6 : 1;

  for (let i = 0; i < 64; i++) {
    const sq = SQ120[i];
    const p = board[sq];
    if (p < ownMin || p > ownMax) continue;
    const pt = PTYPE[p];

    if (pt === 1) {
      const r = RANK120[sq];
      const promo = r === pPromoR;
      // Captures
      let to = sq + pDir - 1;
      let target = board[to];
      if (target > 0 && PCOLOR[target] === them) {
        if (promo) {
          list[n++] = encMove(sq, to, 5, 0);
          list[n++] = encMove(sq, to, 2, 0);
          list[n++] = encMove(sq, to, 4, 0);
          list[n++] = encMove(sq, to, 3, 0);
        } else {
          list[n++] = encMove(sq, to, 0, 0);
        }
      } else if (to === epSq && epSq !== 0) {
        list[n++] = encMove(sq, to, 0, 2);
      }
      to = sq + pDir + 1;
      target = board[to];
      if (target > 0 && PCOLOR[target] === them) {
        if (promo) {
          list[n++] = encMove(sq, to, 5, 0);
          list[n++] = encMove(sq, to, 2, 0);
          list[n++] = encMove(sq, to, 4, 0);
          list[n++] = encMove(sq, to, 3, 0);
        } else {
          list[n++] = encMove(sq, to, 0, 0);
        }
      } else if (to === epSq && epSq !== 0) {
        list[n++] = encMove(sq, to, 0, 2);
      }
      // Forward pushes
      const one = sq + pDir;
      if (board[one] === 0) {
        if (promo) {
          list[n++] = encMove(sq, one, 5, 0);
          list[n++] = encMove(sq, one, 2, 0);
          list[n++] = encMove(sq, one, 4, 0);
          list[n++] = encMove(sq, one, 3, 0);
        } else if (!capturesOnly) {
          list[n++] = encMove(sq, one, 0, 0);
          if (r === pStartR) {
            const two = one + pDir;
            if (board[two] === 0) {
              list[n++] = encMove(sq, two, 0, 1);
            }
          }
        }
      }
    } else if (pt === 2) {
      for (let d = 0; d < 8; d++) {
        const to = sq + KNIGHT_DIRS[d];
        const target = board[to];
        if (target === -1) continue;
        if (target === 0) {
          if (!capturesOnly) list[n++] = encMove(sq, to, 0, 0);
        } else if (PCOLOR[target] === them) {
          list[n++] = encMove(sq, to, 0, 0);
        }
      }
    } else if (pt === 6) {
      for (let d = 0; d < 8; d++) {
        const to = sq + QUEEN_DIRS[d];
        const target = board[to];
        if (target === -1) continue;
        if (target === 0) {
          if (!capturesOnly) list[n++] = encMove(sq, to, 0, 0);
        } else if (PCOLOR[target] === them) {
          list[n++] = encMove(sq, to, 0, 0);
        }
      }
      if (!capturesOnly) {
        if (us === 1) {
          if ((castle & 1) !== 0 && board[26] === 0 && board[27] === 0 && board[28] === 4 && !isAttacked(25, 2) && !isAttacked(26, 2) && !isAttacked(27, 2)) {
            list[n++] = encMove(25, 27, 0, 3);
          }
          if ((castle & 2) !== 0 && board[24] === 0 && board[23] === 0 && board[22] === 0 && board[21] === 4 && !isAttacked(25, 2) && !isAttacked(24, 2) && !isAttacked(23, 2)) {
            list[n++] = encMove(25, 23, 0, 4);
          }
        } else {
          if ((castle & 4) !== 0 && board[96] === 0 && board[97] === 0 && board[98] === 12 && !isAttacked(95, 1) && !isAttacked(96, 1) && !isAttacked(97, 1)) {
            list[n++] = encMove(95, 97, 0, 3);
          }
          if ((castle & 8) !== 0 && board[94] === 0 && board[93] === 0 && board[92] === 0 && board[91] === 12 && !isAttacked(95, 1) && !isAttacked(94, 1) && !isAttacked(93, 1)) {
            list[n++] = encMove(95, 93, 0, 4);
          }
        }
      }
    } else {
      const dirs = pt === 3 ? BISHOP_DIRS : pt === 4 ? ROOK_DIRS : QUEEN_DIRS;
      const dLen = dirs.length;
      for (let d = 0; d < dLen; d++) {
        const step = dirs[d];
        let to = sq + step;
        let target = board[to];
        while (target === 0) {
          if (!capturesOnly) list[n++] = encMove(sq, to, 0, 0);
          to += step;
          target = board[to];
        }
        if (target > 0 && PCOLOR[target] === them) {
          list[n++] = encMove(sq, to, 0, 0);
        }
      }
    }
  }
  return n;
}

// Fast Static Exchange Evaluation
function see(m: number): number {
  const from = m & 127;
  const to = (m >> 7) & 127;
  const promo = (m >> 14) & 7;
  const flag = (m >> 17) & 7;

  const cap = board[to];
  let gain0 = cap !== 0 ? PIECE_VAL[PTYPE[cap]] : flag === 2 ? 100 : 0;
  if (promo !== 0) gain0 += PIECE_VAL[promo] - 100;

  let curVal = PIECE_VAL[promo !== 0 ? promo : PTYPE[board[from]]];
  if (gain0 >= curVal) return gain0 - curVal;

  const savedFrom = board[from];
  board[from] = 0;
  let rmCount = 0;

  seeGain[0] = gain0;
  let depth = 0;
  let curSide = 3 - PCOLOR[savedFrom];

  while (depth < 30) {
    let bestAtkSq = 0;
    let bestAtkPt = 99;
    const base = curSide === 1 ? 0 : 8;

    // Pawn
    const pawn = base + 1;
    if (curSide === 1) {
      if (board[to - 9] === pawn) { bestAtkSq = to - 9; bestAtkPt = 1; }
      else if (board[to - 11] === pawn) { bestAtkSq = to - 11; bestAtkPt = 1; }
    } else {
      if (board[to + 9] === pawn) { bestAtkSq = to + 9; bestAtkPt = 1; }
      else if (board[to + 11] === pawn) { bestAtkSq = to + 11; bestAtkPt = 1; }
    }
    // Knight
    if (bestAtkPt > 2) {
      const knight = base + 2;
      for (let d = 0; d < 8; d++) {
        const s = to + KNIGHT_DIRS[d];
        if (board[s] === knight) { bestAtkSq = s; bestAtkPt = 2; break; }
      }
    }
    // Bishop
    if (bestAtkPt > 3) {
      const bishop = base + 3;
      for (let d = 0; d < 4; d++) {
        const step = BISHOP_DIRS[d];
        let s = to + step;
        while (board[s] === 0) s += step;
        if (board[s] === bishop) { bestAtkSq = s; bestAtkPt = 3; break; }
      }
    }
    // Rook
    if (bestAtkPt > 4) {
      const rook = base + 4;
      for (let d = 0; d < 4; d++) {
        const step = ROOK_DIRS[d];
        let s = to + step;
        while (board[s] === 0) s += step;
        if (board[s] === rook) { bestAtkSq = s; bestAtkPt = 4; break; }
      }
    }
    // Queen
    if (bestAtkPt > 5) {
      const queen = base + 5;
      for (let d = 0; d < 8; d++) {
        const step = QUEEN_DIRS[d];
        let s = to + step;
        while (board[s] === 0) s += step;
        if (board[s] === queen) { bestAtkSq = s; bestAtkPt = 5; break; }
      }
    }
    // King
    if (bestAtkPt > 6) {
      const king = base + 6;
      for (let d = 0; d < 8; d++) {
        const s = to + QUEEN_DIRS[d];
        if (board[s] === king) { bestAtkSq = s; bestAtkPt = 6; break; }
      }
    }

    if (bestAtkSq === 0) break;

    depth++;
    seeGain[depth] = curVal - seeGain[depth - 1];
    if (Math.max(-seeGain[depth - 1], seeGain[depth]) < 0) break;

    curVal = PIECE_VAL[bestAtkPt];
    seeRmSq[rmCount] = bestAtkSq;
    seeRmPc[rmCount] = board[bestAtkSq];
    rmCount++;
    board[bestAtkSq] = 0;
    curSide = 3 - curSide;
  }

  for (let i = rmCount - 1; i >= 0; i--) {
    board[seeRmSq[i]] = seeRmPc[i];
  }
  board[from] = savedFrom;

  while (depth > 0) {
    seeGain[depth - 1] = -Math.max(-seeGain[depth - 1], seeGain[depth]);
    depth--;
  }
  return seeGain[0];
}

function evalFast(): number {
  let ph = phase;
  if (ph > 24) ph = 24;
  let sc = Math.trunc((mg * ph + eg * (24 - ph)) / 24);
  sc += side === 1 ? 12 : -12;
  return side === 1 ? sc : -sc;
}

function evaluate(alpha: number, beta: number): number {
  let ph = phase;
  if (ph > 24) ph = 24;
  let base = Math.trunc((mg * ph + eg * (24 - ph)) / 24);
  const sideScore = side === 1 ? base + 12 : -(base + 12);
  if (sideScore - 260 >= beta || sideScore + 260 <= alpha) {
    return sideScore;
  }

  pawnAttStamp++;
  const stamp = pawnAttStamp;
  pawnMinFileW.fill(9);
  pawnMaxFileB.fill(-1);
  pawnFileCntW.fill(0);
  pawnFileCntB.fill(0);

  let bW = 0;
  let bB = 0;

  for (let i = 0; i < 64; i++) {
    const sq = SQ120[i];
    const p = board[sq];
    if (p === 1) {
      const f = FILE120[sq];
      const r = RANK120[sq];
      pawnFileCntW[f]++;
      if (r < pawnMinFileW[f]) pawnMinFileW[f] = r;
      pawnAttW[sq + 9] = stamp;
      pawnAttW[sq + 11] = stamp;
    } else if (p === 9) {
      const f = FILE120[sq];
      const r = RANK120[sq];
      pawnFileCntB[f]++;
      if (r > pawnMaxFileB[f]) pawnMaxFileB[f] = r;
      pawnAttB[sq - 9] = stamp;
      pawnAttB[sq - 11] = stamp;
    } else if (p === 3) {
      bW++;
    } else if (p === 11) {
      bB++;
    }
  }

  let bonusMg = 0;
  let bonusEg = 0;
  if (bW >= 2) { bonusMg += 32; bonusEg += 48; }
  if (bB >= 2) { bonusMg -= 32; bonusEg -= 48; }

  // Pawn structure & passed pawns
  for (let i = 0; i < 64; i++) {
    const sq = SQ120[i];
    const p = board[sq];
    if (p === 1) {
      const f = FILE120[sq];
      const r = RANK120[sq];
      if (pawnFileCntW[f] > 1) { bonusMg -= 10; bonusEg -= 14; }
      const leftIso = f === 0 || pawnFileCntW[f - 1] === 0;
      const rightIso = f === 7 || pawnFileCntW[f + 1] === 0;
      if (leftIso && rightIso) { bonusMg -= 12; bonusEg -= 16; }
      const blkC = pawnMaxFileB[f] >= r;
      const blkL = f > 0 && pawnMaxFileB[f - 1] > r;
      const blkR = f < 7 && pawnMaxFileB[f + 1] > r;
      if (!blkC && !blkL && !blkR) {
        const pb = PASSED_BONUS[r];
        bonusMg += Math.trunc(pb * 0.7);
        bonusEg += pb;
      }
    } else if (p === 9) {
      const f = FILE120[sq];
      const r = RANK120[sq];
      if (pawnFileCntB[f] > 1) { bonusMg += 10; bonusEg += 14; }
      const leftIso = f === 0 || pawnFileCntB[f - 1] === 0;
      const rightIso = f === 7 || pawnFileCntB[f + 1] === 0;
      if (leftIso && rightIso) { bonusMg += 12; bonusEg += 16; }
      const blkC = pawnMinFileW[f] <= r;
      const blkL = f > 0 && pawnMinFileW[f - 1] < r;
      const blkR = f < 7 && pawnMinFileW[f + 1] < r;
      if (!blkC && !blkL && !blkR) {
        const pb = PASSED_BONUS[7 - r];
        bonusMg -= Math.trunc(pb * 0.7);
        bonusEg -= pb;
      }
    }
  }

  // Piece mobility, rook files & king danger
  let atkUnitsW = 0;
  let atkCntW = 0;
  let atkUnitsB = 0;
  let atkCntB = 0;

  for (let i = 0; i < 64; i++) {
    const sq = SQ120[i];
    const p = board[sq];
    if (p <= 1 || p === 6 || p === 9 || p === 14) continue;
    const col = PCOLOR[p];
    const pt = PTYPE[p];
    const ek = col === 1 ? kingSq2 : kingSq1;
    const enemyPawnAtt = col === 1 ? pawnAttB : pawnAttW;
    let mob = 0;
    let atk = false;

    if (pt === 2) {
      for (let d = 0; d < 8; d++) {
        const t = sq + KNIGHT_DIRS[d];
        const b = board[t];
        if (b !== -1 && (b === 0 || PCOLOR[b] !== col) && enemyPawnAtt[t] !== stamp) {
          mob++;
          if (KDIST[t][ek] <= 2) atk = true;
        }
      }
    } else if (pt === 3 || pt === 4 || pt === 5) {
      const dirs = pt === 3 ? BISHOP_DIRS : pt === 4 ? ROOK_DIRS : QUEEN_DIRS;
      for (let d = 0; d < dirs.length; d++) {
        const step = dirs[d];
        let t = sq + step;
        while (board[t] === 0) {
          if (enemyPawnAtt[t] !== stamp) mob++;
          if (KDIST[t][ek] <= 2) atk = true;
          t += step;
        }
        if (board[t] > 0 && PCOLOR[board[t]] !== col) {
          mob++;
          if (KDIST[t][ek] <= 2) atk = true;
        }
      }
      if (pt === 4) {
        const f = FILE120[sq];
        const r = RANK120[sq];
        if (col === 1) {
          if (pawnFileCntW[f] === 0) {
            bonusMg += pawnFileCntB[f] === 0 ? 22 : 12;
            bonusEg += pawnFileCntB[f] === 0 ? 18 : 10;
          }
          if (r === 6) { bonusMg += 16; bonusEg += 24; }
        } else {
          if (pawnFileCntB[f] === 0) {
            bonusMg -= pawnFileCntW[f] === 0 ? 22 : 12;
            bonusEg -= pawnFileCntW[f] === 0 ? 18 : 10;
          }
          if (r === 1) { bonusMg -= 16; bonusEg -= 24; }
        }
      }
    }

    const mobBonus = mob * MOB_W[pt];
    if (col === 1) {
      bonusMg += mobBonus;
      bonusEg += mobBonus;
      if (atk) { atkCntW++; atkUnitsW += ATK_UNIT[pt]; }
    } else {
      bonusMg -= mobBonus;
      bonusEg -= mobBonus;
      if (atk) { atkCntB++; atkUnitsB += ATK_UNIT[pt]; }
    }
  }

  // King safety
  if (atkCntW >= 2) bonusMg += Math.min(280, atkUnitsW * atkUnitsW * 2);
  if (atkCntB >= 2) bonusMg -= Math.min(280, atkUnitsB * atkUnitsB * 2);

  // Pawn shield in middlegame
  if (ph >= 8) {
    const kwR = RANK120[kingSq1];
    const kwF = FILE120[kingSq1];
    if (kwR <= 1) {
      for (let df = -1; df <= 1; df++) {
        const f = kwF + df;
        if (f >= 0 && f < 8) {
          const s1 = 21 + (kwR + 1) * 10 + f;
          const s2 = 21 + (kwR + 2) * 10 + f;
          if (board[s1] === 1) bonusMg += 12;
          else if (board[s2] === 1) bonusMg += 6;
        }
      }
    }
    const kbR = RANK120[kingSq2];
    const kbF = FILE120[kingSq2];
    if (kbR >= 6) {
      for (let df = -1; df <= 1; df++) {
        const f = kbF + df;
        if (f >= 0 && f < 8) {
          const s1 = 21 + (kbR - 1) * 10 + f;
          const s2 = 21 + (kbR - 2) * 10 + f;
          if (board[s1] === 9) bonusMg -= 12;
          else if (board[s2] === 9) bonusMg -= 6;
        }
      }
    }
  }

  const totalMg = mg + bonusMg;
  const totalEg = eg + bonusEg;
  let score = Math.trunc((totalMg * ph + totalEg * (24 - ph)) / 24);
  score += side === 1 ? 12 : -12;
  return side === 1 ? score : -score;
}

function drawValue(): number {
  return side === rootSide ? drawBase : -drawBase;
}

function isRepetition(): boolean {
  let limit = sp - half;
  if (limit < 0) limit = 0;
  for (let i = sp - 2; i >= limit; i -= 2) {
    if (uH1[i] === h1 && uH2[i] === h2) return true;
  }
  return false;
}

function ttLoadScore(sc: number, ply: number): number {
  if (sc > MATE_BOUND) return sc - ply;
  if (sc < -MATE_BOUND) return sc + ply;
  return sc;
}

function ttStoreScore(sc: number, ply: number): number {
  if (sc > MATE_BOUND) return sc + ply;
  if (sc < -MATE_BOUND) return sc - ply;
  return sc;
}

function scoreMoves(list: Int32Array, scores: Int32Array, n: number, ttm: number, ply: number, cm: number): void {
  const k1 = KILLER1[ply];
  const k2 = KILLER2[ply];
  const hOff = side === 1 ? 0 : 4096;
  for (let i = 0; i < n; i++) {
    const m = list[i];
    if (m === ttm) {
      scores[i] = 2000000;
      continue;
    }
    const from = m & 127;
    const to = (m >> 7) & 127;
    const promo = (m >> 14) & 7;
    const flag = (m >> 17) & 7;
    const vic = board[to];
    let sc = 0;
    if (vic !== 0 || flag === 2) {
      const vPt = vic !== 0 ? PTYPE[vic] : 1;
      const aPt = PTYPE[board[from]];
      if (vPt >= aPt) {
        sc = 1000000 + vPt * 16 - aPt;
      } else {
        const s = see(m);
        sc = (s >= 0 ? 1000000 : -1000000) + s;
      }
    } else if (m === k1) {
      sc = 900000;
    } else if (m === k2) {
      sc = 800000;
    } else if (m === cm) {
      sc = 700000;
    } else {
      sc = HISTORY[hOff + SQ64[from] * 64 + SQ64[to]];
    }
    if (promo === 5) sc += 950000;
    else if (promo !== 0) sc += 250000;
    scores[i] = sc;
  }
}

function pickMove(list: Int32Array, scores: Int32Array, n: number, i: number): number {
  let bestIdx = i;
  let bestSc = scores[i];
  for (let j = i + 1; j < n; j++) {
    if (scores[j] > bestSc) {
      bestSc = scores[j];
      bestIdx = j;
    }
  }
  if (bestIdx !== i) {
    const tm = list[i];
    list[i] = list[bestIdx];
    list[bestIdx] = tm;
    scores[bestIdx] = scores[i];
    scores[i] = bestSc;
  }
  return list[i];
}

function checkLimits(): void {
  if (performance.now() >= deadlineMs) {
    stopFlag = true;
  }
}

function qsearch(alpha: number, beta: number, ply: number, chk: boolean | null, qd: number): number {
  nodes++;
  if ((nodes & 1023) === 0) checkLimits();
  if (stopFlag) return 0;
  if (ply >= MAXPLY) return evaluate(alpha, beta);
  if (half >= 100 || isRepetition()) return drawValue();

  const idx = h1 & TT_MASK;
  let ttm = 0;
  if (ttKey[idx] === h2 && ttGen[idx] !== 0) {
    const fl = ttFlag[idx];
    const sc = ttLoadScore(ttScore[idx], ply);
    if (fl === 1 || (fl === 2 && sc >= beta) || (fl === 3 && sc <= alpha)) return sc;
    ttm = ttMove[idx];
  }

  const incheck = chk !== null ? chk : inCheck();
  const origAlpha = alpha;
  let stand = -INF;
  if (!incheck) {
    stand = evaluate(alpha, beta);
    if (stand >= beta) return stand;
    if (stand > alpha) alpha = stand;
  }

  const list = MV[ply];
  const scores = MSC[ply];
  const n = generate(list, !incheck);
  for (let i = 0; i < n; i++) {
    const m = list[i];
    const from = m & 127;
    const to = (m >> 7) & 127;
    const promo = (m >> 14) & 7;
    const flag = (m >> 17) & 7;
    const victim = board[to];
    let sc = 0;
    if (m === ttm) sc = 100000;
    else if (victim !== 0) sc = PTYPE[victim] * 16 - PTYPE[board[from]] + 1000;
    else if (flag === 2) sc = 1015;
    if (promo === 5) sc += 900;
    scores[i] = sc;
  }

  let legal = 0;
  let best = stand;
  let bestMove = 0;
  const eks = side === 1 ? kingSq2 : kingSq1;

  for (let i = 0; i < n; i++) {
    const m = pickMove(list, scores, n, i);
    const from = m & 127;
    const to = (m >> 7) & 127;
    const promo = (m >> 14) & 7;
    const flag = (m >> 17) & 7;
    let skip = false;

    if (!incheck) {
      const victim = board[to];
      let gain = victim !== 0 ? PIECE_VAL[PTYPE[victim]] : flag === 2 ? 100 : 0;
      if (promo === 5) gain += 800;
      const nearKing = qd <= 1 && KDIST[to][eks] <= 2;
      if (stand + gain + 200 <= alpha && promo === 0 && !nearKing) {
        skip = true;
      } else if (victim !== 0 && PTYPE[victim] < PTYPE[board[from]] && see(m) < 0 && !nearKing) {
        skip = true;
      }
    }

    if (!skip && makeMove(m, incheck)) {
      legal++;
      const score = -qsearch(-beta, -alpha, ply + 1, givesCheckAfter(from, to, flag, 3 - side), qd + 1);
      unmakeMove(m);
      if (stopFlag) return 0;
      if (score > best) {
        best = score;
        bestMove = m;
        if (score > alpha) {
          alpha = score;
          if (score >= beta) {
            if (ttGen[idx] === 0 || ttKey[idx] !== h2 || ttDepth[idx] <= 0) {
              ttKey[idx] = h2;
              ttMove[idx] = m;
              ttScore[idx] = ttStoreScore(score, ply);
              ttDepth[idx] = 0;
              ttFlag[idx] = 2;
              ttGen[idx] = ttGeneration;
            }
            return score;
          }
        }
      }
    }
  }

  if (incheck && legal === 0) return -(MATE - ply);

  // Quiet checks on first quiescence ply
  if (qd === 0 && !incheck && best < beta && stand + 240 >= alpha && ply < MAXPLY - 4 && (beta - alpha > 1 || ply <= 10)) {
    const ek = side === 1 ? kingSq2 : kingSq1;
    const ekRow = RAYDIR[ek];
    const p1 = side === 1 ? 9 : -9;
    const p2 = side === 1 ? 11 : -11;
    const n2 = generate(list, false);
    for (let i = 0; i < n2; i++) {
      const m = list[i];
      const from = m & 127;
      const to = (m >> 7) & 127;
      const promo = (m >> 14) & 7;
      const flag = (m >> 17) & 7;
      if (board[to] === 0 && promo === 0 && flag !== 2) {
        let canChk = flag >= 3 || ekRow[from] !== 0;
        if (!canChk) {
          const pt = PTYPE[board[from]];
          if (pt === 1) canChk = to + p1 === ek || to + p2 === ek;
          else if (pt === 2) {
            const kd = ek - to + 128;
            canChk = kd >= 0 && kd < 256 && KNIGHT_DELTA[kd] === 1;
          } else if (pt === 3) {
            const sd = ekRow[to];
            canChk = sd === 11 || sd === 9 || sd === -9 || sd === -11;
          } else if (pt === 4) {
            const sd = ekRow[to];
            canChk = sd === 10 || sd === 1 || sd === -10 || sd === -1;
          } else if (pt === 5) {
            canChk = ekRow[to] !== 0;
          }
        }
        if (canChk && see(m) >= 0 && makeMove(m, false)) {
          if (givesCheckAfter(from, to, flag, 3 - side)) {
            const score = -qsearch(-beta, -alpha, ply + 1, true, 1);
            unmakeMove(m);
            if (stopFlag) return 0;
            if (score > best) {
              best = score;
              if (score > alpha) {
                alpha = score;
                if (score >= beta) return score;
              }
            }
          } else {
            unmakeMove(m);
          }
        }
      }
    }
  }

  if (ttGen[idx] === 0 || ttKey[idx] !== h2 || ttDepth[idx] <= 0) {
    ttKey[idx] = h2;
    ttMove[idx] = bestMove;
    ttScore[idx] = ttStoreScore(best, ply);
    ttDepth[idx] = 0;
    ttFlag[idx] = best > origAlpha ? 1 : 3;
    ttGen[idx] = ttGeneration;
  }
  return best;
}

function search(depth: number, alpha: number, beta: number, ply: number, isPV: boolean, canNull: boolean, chk: boolean | null): number {
  PVLEN[ply] = 0;
  if (depth <= 0) return qsearch(alpha, beta, ply, chk, 0);

  nodes++;
  if ((nodes & 1023) === 0) checkLimits();
  if (stopFlag) return 0;
  if (ply > selDepth) selDepth = ply;

  const rootNode = ply === 0;
  if (!rootNode) {
    if (half >= 100 || isRepetition()) return drawValue();
    if (ply >= MAXPLY) return evaluate(alpha, beta);
    const mateAlpha = -(MATE - ply);
    if (mateAlpha > alpha) alpha = mateAlpha;
    const mateBeta = MATE - ply - 1;
    if (mateBeta < beta) beta = mateBeta;
    if (alpha >= beta) return alpha;
  }

  const incheck = chk !== null ? chk : inCheck();
  if (incheck && ply < 48) depth++;

  const idx = h1 & TT_MASK;
  let ttm = 0;
  let tthit = false;
  let ttscore = 0;
  let ttdepth = -1;
  let ttflag = 0;
  if (ttKey[idx] === h2 && ttGen[idx] !== 0) {
    tthit = true;
    ttm = ttMove[idx];
    ttscore = ttLoadScore(ttScore[idx], ply);
    ttdepth = ttDepth[idx];
    ttflag = ttFlag[idx];
    if (ttdepth >= depth && !isPV) {
      if (ttflag === 1) return ttscore;
      if (ttflag === 2 && ttscore >= beta) return ttscore;
      if (ttflag === 3 && ttscore <= alpha) return ttscore;
    }
  }

  let staticEval = -INF;
  if (!incheck) {
    staticEval = evalFast();
    if (tthit && ttdepth >= 0) {
      if (ttflag === 1 || (ttflag === 2 && ttscore > staticEval) || (ttflag === 3 && ttscore < staticEval)) {
        staticEval = ttscore;
      }
    }
  }
  SEVAL[ply] = staticEval;
  const improving = !incheck && ply >= 2 && SEVAL[ply - 2] !== -INF && staticEval > SEVAL[ply - 2];

  if (!isPV && !incheck) {
    // Reverse futility pruning
    const rfpMargin = (improving ? 78 : 90) * depth;
    if (depth <= 6 && staticEval - rfpMargin >= beta && staticEval < MATE_BOUND) {
      return staticEval - rfpMargin;
    }
    // Null move pruning
    if (canNull && depth >= 3 && staticEval >= beta && ((side === 1 ? npm1 : npm2) >= 2 || phase >= 4)) {
      const R = 3 + (depth >> 2) + (staticEval - beta > 200 ? 1 : 0);
      MOVEAT[ply] = 0;
      PIECEAT[ply] = 0;
      makeNull();
      const sc = -search(depth - 1 - R, -beta, -beta + 1, ply + 1, false, false, false);
      unmakeNull();
      if (stopFlag) return 0;
      if (sc >= beta) return sc > MATE_BOUND ? beta : sc;
      if (sc < -MATE_BOUND) depth++;
    }
  }

  if (depth >= 4 && ttm === 0 && !incheck) depth--;

  let cmIdx = 0;
  let cm = 0;
  if (ply >= 1 && PIECEAT[ply - 1] !== 0) {
    cmIdx = PIECEAT[ply - 1] * 128 + ((MOVEAT[ply - 1] >> 7) & 127);
    cm = COUNTER[cmIdx];
  }

  const list = MV[ply];
  const scores = MSC[ply];
  const n = generate(list, false);
  scoreMoves(list, scores, n, ttm, ply, cm);

  const origAlpha = alpha;
  let bestScore = -INF;
  let bestMove = 0;
  let legal = 0;
  let quietsTried = 0;
  const quiets = QUIETS[ply];
  const enemyKing = side === 1 ? kingSq2 : kingSq1;

  for (let i = 0; i < n; i++) {
    const m = pickMove(list, scores, n, i);
    const from = m & 127;
    const to = (m >> 7) & 127;
    const promo = (m >> 14) & 7;
    const flag = (m >> 17) & 7;
    const isCap = board[to] !== 0 || flag === 2;
    const isQuiet = !isCap && promo === 0;

    let pruneCapture = legal > 0 && !isPV && !incheck && depth <= 3 && scores[i] < -900000 && scores[i] + 1000000 < -80 * depth;
    if (pruneCapture && KDIST[to][enemyKing] <= 2) pruneCapture = false;

    if (!pruneCapture && makeMove(m, incheck)) {
      legal++;
      const moverUs = 3 - side;
      const givesCheck = givesCheckAfter(from, to, flag, moverUs);
      let newDepth = depth - 1;
      const advPawn = promo === 0 && PTYPE[board[to]] === 1 && (moverUs === 1 ? RANK120[to] >= 5 : RANK120[to] <= 2);
      if (advPawn && depth >= 2 && ply < 48) newDepth++;

      let skip = false;
      const atkMove = isQuiet && KDIST[to][moverUs === 1 ? kingSq2 : kingSq1] <= 2;
      if (!isPV && !incheck && isQuiet && !givesCheck && !atkMove && !advPawn && bestScore > -MATE_BOUND) {
        if (depth <= 4 && legal > 3 + depth * depth + (improving ? (depth * depth) >> 1 : 0)) {
          skip = true;
        } else if (depth <= 4 && staticEval + 100 + 90 * depth <= alpha) {
          skip = true;
        }
      }

      if (skip) {
        unmakeMove(m);
      } else {
        MOVEAT[ply] = m;
        PIECEAT[ply] = board[to];
        let score = 0;
        if (legal === 1) {
          score = -search(newDepth, -beta, -alpha, ply + 1, isPV, true, givesCheck);
        } else {
          let reduction = 0;
          if (depth >= 3 && legal > 3 && isQuiet && !incheck && !givesCheck && !advPawn) {
            const dd = depth > 63 ? 63 : depth;
            const mm = legal > 63 ? 63 : legal;
            reduction = LMR[dd][mm];
            if (isPV) reduction--;
            if (m === KILLER1[ply] || m === KILLER2[ply] || m === cm) reduction--;
            const hOff = moverUs === 1 ? 0 : 4096;
            const hv = HISTORY[hOff + SQ64[from] * 64 + SQ64[to]];
            if (hv > 5000) reduction--;
            else if (hv < -4500) reduction++;
            if (reduction < 0) reduction = 0;
            if (reduction > newDepth - 1) reduction = newDepth - 1;
            if (reduction < 0) reduction = 0;
          }
          score = -search(newDepth - reduction, -alpha - 1, -alpha, ply + 1, false, true, givesCheck);
          if (score > alpha && reduction > 0) {
            score = -search(newDepth, -alpha - 1, -alpha, ply + 1, false, true, givesCheck);
          }
          if (score > alpha && score < beta && isPV) {
            score = -search(newDepth, -beta, -alpha, ply + 1, true, true, givesCheck);
          }
        }
        unmakeMove(m);
        if (stopFlag) return 0;

        if (isQuiet && score <= alpha) {
          quiets[quietsTried++] = m;
        }

        if (score > bestScore) {
          bestScore = score;
          bestMove = m;
          if (score > alpha) {
            alpha = score;
            const pvn = PV[ply];
            pvn[0] = m;
            const child = PV[ply + 1];
            const cLen = PVLEN[ply + 1];
            for (let k = 0; k < cLen; k++) pvn[k + 1] = child[k];
            PVLEN[ply] = cLen + 1;

            if (score >= beta) {
              if (isQuiet) {
                if (KILLER1[ply] !== m) {
                  KILLER2[ply] = KILLER1[ply];
                  KILLER1[ply] = m;
                }
                if (cmIdx !== 0) COUNTER[cmIdx] = m;
                const bonus = depth * depth;
                const hOff = moverUs === 1 ? 0 : 4096;
                const hi = hOff + SQ64[from] * 64 + SQ64[to];
                let v = HISTORY[hi] + bonus - Math.trunc((HISTORY[hi] * bonus) / 16384);
                if (v > 16384) v = 16384;
                HISTORY[hi] = v;
                for (let qi = 0; qi < quietsTried; qi++) {
                  const qm = quiets[qi];
                  const qiIdx = hOff + SQ64[qm & 127] * 64 + SQ64[(qm >> 7) & 127];
                  let qv = HISTORY[qiIdx] - bonus - Math.trunc((HISTORY[qiIdx] * bonus) / 16384);
                  if (qv < -16384) qv = -16384;
                  HISTORY[qiIdx] = qv;
                }
              }
              ttKey[idx] = h2;
              ttMove[idx] = m;
              ttScore[idx] = ttStoreScore(score, ply);
              ttDepth[idx] = depth;
              ttFlag[idx] = 2;
              ttGen[idx] = ttGeneration;
              return score;
            }
          }
        }
      }
    }
  }

  if (legal === 0) return incheck ? -(MATE - ply) : drawValue();

  if (ttGen[idx] === 0 || ttKey[idx] !== h2 || ttDepth[idx] <= depth) {
    ttKey[idx] = h2;
    ttMove[idx] = bestMove;
    ttScore[idx] = ttStoreScore(bestScore, ply);
    ttDepth[idx] = depth;
    ttFlag[idx] = bestScore > origAlpha ? 1 : 3;
    ttGen[idx] = ttGeneration;
  }
  return bestScore;
}

interface RootEntry {
  move: number;
  score: number;
  pv: number[];
}

function legalRootMoves(): number[] {
  const pseudo = MV[0];
  const n = generate(pseudo, false);
  const chk = inCheck();
  const out: number[] = [];
  for (let i = 0; i < n; i++) {
    const m = pseudo[i];
    if (makeMove(m, chk)) {
      unmakeMove(m);
      out.push(m);
    }
  }
  return out;
}

function copyPV(m: number): number[] {
  const out = [m];
  const child = PV[1];
  const cLen = PVLEN[1];
  for (let i = 0; i < cLen; i++) out.push(child[i]);
  return out;
}

function rootWindow(entries: RootEntry[], depth: number, alpha: number, beta: number, rootChk: boolean): { best: RootEntry; score: number; pv: number[] } | null {
  let bestEntry: RootEntry | null = null;
  let bestScore = -INF;
  let bestPV: number[] = [];
  let a = alpha;
  for (let i = 0; i < entries.length; i++) {
    checkLimits();
    if (stopFlag) return null;
    const e = entries[i];
    const m = e.move;
    makeMove(m, rootChk);
    MOVEAT[0] = m;
    PIECEAT[0] = board[(m >> 7) & 127];
    let score: number;
    if (i === 0) {
      score = -search(depth - 1, -beta, -a, 1, true, true, null);
    } else {
      score = -search(depth - 1, -a - 1, -a, 1, false, true, null);
      if (score > a && score < beta && !stopFlag) {
        score = -search(depth - 1, -beta, -a, 1, true, true, null);
      }
    }
    unmakeMove(m);
    if (stopFlag) return null;
    e.score = score;
    if (score > bestScore) {
      bestScore = score;
      bestEntry = e;
      bestPV = copyPV(m);
      e.pv = bestPV;
      if (score > a) a = score;
      if (score >= beta) break;
    }
  }
  return bestEntry ? { best: bestEntry, score: bestScore, pv: bestPV } : null;
}

function rootMulti(entries: RootEntry[], depth: number, K: number, rootChk: boolean): RootEntry[] | null {
  const top: RootEntry[] = [];
  let alphaK = -INF;
  for (let i = 0; i < entries.length; i++) {
    checkLimits();
    if (stopFlag) return null;
    const e = entries[i];
    const m = e.move;
    makeMove(m, rootChk);
    MOVEAT[0] = m;
    PIECEAT[0] = board[(m >> 7) & 127];
    let score: number;
    if (top.length < K) {
      score = -search(depth - 1, -INF, INF, 1, true, true, null);
    } else {
      score = -search(depth - 1, -alphaK - 1, -alphaK, 1, false, true, null);
      if (score > alphaK && !stopFlag) {
        score = -search(depth - 1, -INF, -alphaK, 1, true, true, null);
      }
    }
    unmakeMove(m);
    if (stopFlag) return null;
    e.score = score;
    if (top.length < K || score > alphaK) {
      const entry: RootEntry = { move: m, score, pv: copyPV(m) };
      let pos = top.length;
      for (let j = 0; j < top.length; j++) {
        if (score > top[j].score) {
          pos = j;
          break;
        }
      }
      top.splice(pos, 0, entry);
      if (top.length > K) top.pop();
      if (top.length === K) alphaK = top[K - 1].score;
    }
  }
  return top;
}

function rootBonus(m: number, st: StyleParam, rootChk: boolean): number {
  const from = m & 127;
  const to = (m >> 7) & 127;
  const flag = (m >> 17) & 7;
  let bonus = 0;
  const pt = PTYPE[board[from]];
  const cap = board[to] !== 0 || flag === 2;
  if (cap) bonus += st.rootCapture;
  if (flag >= 3) bonus += st.rootCastle;
  if (!cap && pt !== 1 && flag < 3) bonus += st.rootQuiet;
  if (st.rootCheck !== 0) {
    if (makeMove(m, rootChk)) {
      if (inCheck()) bonus += st.rootCheck;
      unmakeMove(m);
    }
  }
  return bonus;
}

export function clearEngineHash(): void {
  ttKey.fill(0);
  ttMove.fill(0);
  ttScore.fill(0);
  ttDepth.fill(0);
  ttFlag.fill(0);
  ttGen.fill(0);
  HISTORY.fill(0);
  KILLER1.fill(0);
  KILLER2.fill(0);
  COUNTER.fill(0);
  ttGeneration = 1;
}

export function evaluateFen(fen: string): { score: number; inCheck: boolean } | null {
  if (!setFen(fen)) return null;
  return {
    score: evaluate(-INF, INF),
    inCheck: inCheck(),
  };
}

export function searchPosition(opts: SearchOptions): SearchResult {
  const tStart = performance.now();
  if (!setFen(opts.fen)) {
    return {
      lines: [],
      depth: 0,
      selDepth: 0,
      nodes: 0,
      elapsedMs: 0,
      nps: 0,
      timedOut: false,
      inCheck: false,
      badFen: true,
    };
  }

  const timeLimitMs = Math.max(25, Math.min(8000, opts.timeLimitMs ?? 380));
  const softLimitMs = Math.max(15, Math.min(timeLimitMs, opts.softLimitMs ?? timeLimitMs * 0.55));
  const maxDepth = Math.max(1, Math.min(30, opts.maxDepth ?? 24));
  const minDepth = Math.max(1, Math.min(maxDepth, opts.minDepth ?? 4));
  let K = Math.max(1, Math.min(3, opts.multiPV ?? 1));
  const styleName = opts.style && STYLE_MAP[opts.style] ? opts.style : 'Normal';
  const st = STYLE_MAP[styleName];

  rootSide = side;
  const rootChk = inCheck();
  const rootMoves = legalRootMoves();
  if (rootMoves.length === 0) {
    return {
      lines: [],
      depth: 0,
      selDepth: 0,
      nodes: 0,
      elapsedMs: 0,
      nps: 0,
      timedOut: false,
      inCheck: rootChk,
      noMoves: true,
    };
  }
  if (K > rootMoves.length) K = rootMoves.length;

  const stEval = evaluate(-INF, INF);
  let scaled = 0;
  if (stEval > 80) scaled = -Math.min(170, Math.trunc((stEval - 80) * 0.45));
  else if (stEval < -80) scaled = Math.min(170, Math.trunc((-stEval - 80) * 0.45));
  drawBase = styleName === 'Normal' ? scaled : st.draw + scaled;

  ttGeneration = (ttGeneration + 1) & 255;
  if (ttGeneration === 0) ttGeneration = 1;
  nodes = 0;
  selDepth = 0;
  stopFlag = false;
  deadlineMs = tStart + timeLimitMs;

  KILLER1.fill(0);
  KILLER2.fill(0);
  for (let i = 0; i < HISTORY.length; i++) HISTORY[i] >>= 2;

  const idx = h1 & TT_MASK;
  const ttm = ttKey[idx] === h2 && ttGen[idx] !== 0 ? ttMove[idx] : 0;
  const ordered: RootEntry[] = rootMoves.map((m) => {
    const from = m & 127;
    const to = (m >> 7) & 127;
    const flag = (m >> 17) & 7;
    let sc = 0;
    if (m === ttm) sc = 100000;
    else if (board[to] !== 0) sc = 1000 + PTYPE[board[to]] * 10 - PTYPE[board[from]];
    else {
      const p = board[from];
      sc = PST_MG[p][to] - PST_MG[p][from];
      if (side === 2) sc = -sc;
      if (flag >= 3) sc += 45;
    }
    return { move: m, score: sc - 1000000, pv: [m] };
  });
  ordered.sort((a, b) => b.score - a.score);

  let best: RootEntry = ordered[0];
  let prevScore: number | null = null;
  let lastBestMove = 0;
  let stable = 0;
  let finalDepth = 0;

  for (let depth = 1; depth <= maxDepth; depth++) {
    let res: { best: RootEntry; score: number; pv: number[] } | null = null;
    if (depth >= 4 && prevScore !== null && Math.abs(prevScore) < MATE_BOUND) {
      let delta = 22;
      let alpha = prevScore - delta;
      let beta = prevScore + delta;
      while (true) {
        res = rootWindow(ordered, depth, alpha, beta, rootChk);
        if (!res) break;
        if (res.score <= alpha || res.score >= beta) {
          const idxBest = ordered.indexOf(res.best);
          if (idxBest > 0) {
            ordered.splice(idxBest, 1);
            ordered.unshift(res.best);
          }
          if (res.score <= alpha) alpha = res.score - delta;
          else beta = res.score + delta;
          delta *= 2;
          if (delta > 300) {
            alpha = -INF;
            beta = INF;
          }
        } else {
          break;
        }
      }
    } else {
      res = rootWindow(ordered, depth, -INF, INF, rootChk);
    }

    if (!res) break;

    ordered.sort((a, b) => b.score - a.score);
    const leadIdx = ordered.indexOf(res.best);
    if (leadIdx > 0) {
      ordered.splice(leadIdx, 1);
      ordered.unshift(res.best);
    }

    best = { move: res.best.move, score: res.score, pv: res.pv };
    finalDepth = depth;
    const changed = depth > 1 && best.move !== lastBestMove;
    stable = best.move === lastBestMove ? stable + 1 : 0;
    lastBestMove = best.move;
    const scoreDrop = prevScore !== null ? prevScore - res.score : 0;
    prevScore = res.score;

    if (Math.abs(res.score) > MATE_BOUND && depth >= 2 && MATE - Math.abs(res.score) < depth) break;
    if (rootMoves.length === 1 && depth >= 2) break;

    const elapsed = performance.now() - tStart;
    if (depth >= minDepth) {
      let soft = softLimitMs;
      if (stable >= 5) soft *= 0.68;
      else if (stable >= 3) soft *= 0.82;
      if (scoreDrop >= 30) soft = Math.min(soft * 1.6, timeLimitMs * 0.85);
      if (changed) soft = Math.min(soft * 1.25, timeLimitMs * 0.85);
      if (elapsed >= soft) break;
    }
    if (performance.now() >= deadlineMs) break;
  }

  const lines: RootEntry[] = [best];
  if (K > 1 && ordered.length > 1) {
    const others = ordered.filter((e) => e.move !== best.move);
    const K2 = Math.min(K - 1, others.length);
    const now = performance.now();
    const remain = Math.max(15, Math.min(timeLimitMs * 0.3, deadlineMs - now + 30));
    stopFlag = false;
    deadlineMs = now + remain;
    let top2: RootEntry[] | null = null;
    const maxD2 = Math.max(2, finalDepth - 1);
    for (let d = 2; d <= maxD2; d++) {
      const t = rootMulti(others, d, K2, rootChk);
      if (!t) break;
      top2 = t;
      others.sort((a, b) => b.score - a.score);
      if (performance.now() >= deadlineMs) break;
    }
    if (top2) {
      for (const e of top2) {
        if (e.score > best.score && Math.abs(best.score) < MATE_BOUND) e.score = best.score - 1;
        lines.push(e);
      }
    }
    if (lines.length < K) {
      const have = new Set(lines.map((l) => l.move));
      for (const e of others) {
        if (lines.length >= K) break;
        if (!have.has(e.move)) {
          let sc = e.score;
          if (sc <= -INF + 1000 || sc < best.score - 2000) sc = best.score - 150;
          if (sc > best.score) sc = best.score - 1;
          lines.push({ move: e.move, score: sc, pv: [e.move] });
        }
      }
    }
  }

  if (lines.length > 1 && styleName !== 'Normal') {
    const topScore = lines[0].score;
    for (const entry of lines) {
      if (entry.score >= topScore - 12 && Math.abs(entry.score) < MATE_BOUND) {
        entry.score += rootBonus(entry.move, st, rootChk);
      }
    }
    lines.sort((a, b) => b.score - a.score);
  }

  const elapsedMs = Math.max(1, performance.now() - tStart);
  const nps = Math.round((nodes * 1000) / elapsedMs);

  return {
    lines: lines.map((e) => ({
      uci: moveToUci(e.move),
      score: e.score,
      depth: finalDepth,
      pv: e.pv.map(moveToUci),
    })),
    depth: finalDepth,
    selDepth,
    nodes,
    elapsedMs: Math.round(elapsedMs * 10) / 10,
    nps,
    timedOut: stopFlag,
    inCheck: rootChk,
  };
}
