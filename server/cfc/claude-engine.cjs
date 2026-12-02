// Claude 6 Gemini Edition Engine (v6.0) — Faithful Port of Claude1
// Self-contained 10x12 mailbox chess engine:
// - 32-bit xorshift Zobrist hashing + 512K transposition table
// - 32K incremental pawn hash + 128K evaluation cache
// - Iterative deepening PVS, NMP, RFP, ProbCut, razoring, futility/LMP/history leaf pruning,
//   LMR, singular extensions, killers/countermove/history ordering, SEE, MultiPV
// - 13 playing styles (0.7 pull-back personality normalization) + 1,560-position opening book & 212 named lines
(function (root) {
  "use strict";

  const Claude1 = {};
  Claude1.NAME = "Claude 7";
  Claude1.VERSION = "7.0";
  Claude1.STYLES = [
    "Normal", "Aggressive", "Defensive", "Passive",
    "Tal", "Petrosian", "Fischer", "Kasparov",
    "Karpov", "Carlsen", "Capablanca", "Morphy", "Alien"
  ];
  Claude1.STYLE_INFO = {
    Normal: "Balanced play that adapts to the position.",
    Aggressive: "Attacks, tactics and checkmates first.",
    Defensive: "King safety, solid structure, counterplay.",
    Passive: "Low risk, positional stability.",
    Tal: "Mikhail Tal: sacrifices and wild attacks, loves gambits.",
    Petrosian: "Tigran Petrosian: prophylaxis and an iron-solid defence.",
    Fischer: "Bobby Fischer: clear plans, precise technique, 1.e4.",
    Kasparov: "Garry Kasparov: dynamic initiative and active pieces.",
    Karpov: "Anatoly Karpov: quiet positional squeeze.",
    Carlsen: "Magnus Carlsen: universal, grinds out small edges.",
    Capablanca: "Jose Capablanca: simple, clear, trades into winning endgames.",
    Morphy: "Paul Morphy: rapid development and open attacking play.",
    Alien: "Gambit hunter: Alien and Martian gambits, sharp attacks.",
  };

  function getClockSec() {
    if (typeof performance !== "undefined" && typeof performance.now === "function") {
      return performance.now() / 1000;
    }
    return Date.now() / 1000;
  }

  function getBookData() {
    const b = root.CLAUDE_BOOK || (typeof CLAUDE_BOOK !== "undefined" ? CLAUDE_BOOK : {});
    const bn = root.CLAUDE_BOOKNAMES || (typeof CLAUDE_BOOKNAMES !== "undefined" ? CLAUDE_BOOKNAMES : { list: [], at: {} });
    return { BOOK: b, BOOKNAMES: bn };
  }

  const INF = 32000;
  const MATE = 30000;
  const MATE_BOUND = MATE - 256;
  const MAXPLY = 96;

  // piece codes: 0 empty, 1..6 white P N B R Q K, 9..14 black, 16 off-board
  const PTYPE = new Int32Array(17);
  const PCOL = new Int32Array(17);
  for (let t = 1; t <= 6; t++) {
    PTYPE[t] = t;
    PCOL[t] = 1;
    PTYPE[t + 8] = t;
    PCOL[t + 8] = 2;
  }
  PTYPE[16] = 0;
  PCOL[16] = 3;

  const KN = [21, 19, 12, 8, -8, -12, -19, -21];
  const KG = [10, 11, 1, -9, -10, -11, -1, 9];
  const BDIR = [11, 9, -9, -11];
  const RDIR = [10, 1, -10, -1];

  const MAT_MG = [0, 100, 320, 330, 500, 900, 0];
  const MAT_EG = [0, 110, 310, 335, 520, 940, 0];
  const PHASEW = [0, 0, 1, 1, 2, 4, 0];
  const SEEV = [0, 100, 325, 335, 500, 975, 20000];

  // Piece-square tables (white's view, a8..h1 order, 0-based length 64)
  const PST = [
    null,
    [ // 1: pawn
      0, 0, 0, 0, 0, 0, 0, 0,
      50, 50, 50, 50, 50, 50, 50, 50,
      10, 10, 20, 30, 30, 20, 10, 10,
      5, 5, 10, 25, 25, 10, 5, 5,
      0, 0, 0, 20, 20, 0, 0, 0,
      5, -5, -10, 0, 0, -10, -5, 5,
      5, 10, 10, -20, -20, 10, 10, 5,
      0, 0, 0, 0, 0, 0, 0, 0,
    ],
    [ // 2: knight
      -50, -40, -30, -30, -30, -30, -40, -50,
      -40, -20, 0, 0, 0, 0, -20, -40,
      -30, 0, 10, 15, 15, 10, 0, -30,
      -30, 5, 15, 20, 20, 15, 5, -30,
      -30, 0, 15, 20, 20, 15, 0, -30,
      -30, 5, 10, 15, 15, 10, 5, -30,
      -40, -20, 0, 5, 5, 0, -20, -40,
      -50, -40, -30, -30, -30, -30, -40, -50,
    ],
    [ // 3: bishop
      -20, -10, -10, -10, -10, -10, -10, -20,
      -10, 0, 0, 0, 0, 0, 0, -10,
      -10, 0, 5, 10, 10, 5, 0, -10,
      -10, 5, 5, 10, 10, 5, 5, -10,
      -10, 0, 10, 10, 10, 10, 0, -10,
      -10, 10, 10, 10, 10, 10, 10, -10,
      -10, 5, 0, 0, 0, 0, 5, -10,
      -20, -10, -10, -10, -10, -10, -10, -20,
    ],
    [ // 4: rook
      0, 0, 0, 0, 0, 0, 0, 0,
      5, 10, 10, 10, 10, 10, 10, 5,
      -5, 0, 0, 0, 0, 0, 0, -5,
      -5, 0, 0, 0, 0, 0, 0, -5,
      -5, 0, 0, 0, 0, 0, 0, -5,
      -5, 0, 0, 0, 0, 0, 0, -5,
      -5, 0, 0, 0, 0, 0, 0, -5,
      0, 0, 0, 5, 5, 0, 0, 0,
    ],
    [ // 5: queen
      -20, -10, -10, -5, -5, -10, -10, -20,
      -10, 0, 0, 0, 0, 0, 0, -10,
      -10, 0, 5, 5, 5, 5, 0, -10,
      -5, 0, 5, 5, 5, 5, 0, -5,
      0, 0, 5, 5, 5, 5, 0, -5,
      -10, 5, 5, 5, 5, 5, 0, -10,
      -10, 0, 5, 0, 0, 0, 0, -10,
      -20, -10, -10, -5, -5, -10, -10, -20,
    ],
    [ // 6: king (middlegame)
      -30, -40, -40, -50, -50, -40, -40, -30,
      -30, -40, -40, -50, -50, -40, -40, -30,
      -30, -40, -40, -50, -50, -40, -40, -30,
      -30, -40, -40, -50, -50, -40, -40, -30,
      -20, -30, -30, -40, -40, -30, -30, -20,
      -10, -20, -20, -20, -20, -20, -20, -10,
      20, 20, 0, 0, 0, 0, 20, 20,
      20, 30, 10, 0, 0, 10, 30, 20,
    ],
  ];

  const PST_KING_EG = [
    -50, -40, -30, -20, -20, -30, -40, -50,
    -30, -20, -10, 0, 0, -10, -20, -30,
    -30, -10, 20, 30, 30, 20, -10, -30,
    -30, -10, 30, 40, 40, 30, -10, -30,
    -30, -10, 30, 40, 40, 30, -10, -30,
    -30, -10, 20, 30, 30, 20, -10, -30,
    -30, -30, 0, 0, 0, 0, -30, -30,
    -50, -30, -30, -30, -30, -30, -30, -50,
  ];

  const PST_PAWN_EG = [
    0, 0, 0, 0, 0, 0, 0, 0,
    90, 90, 90, 90, 90, 90, 90, 90,
    50, 50, 50, 50, 50, 50, 50, 50,
    30, 30, 30, 30, 30, 30, 30, 30,
    15, 15, 15, 15, 15, 15, 15, 15,
    5, 5, 5, 5, 5, 5, 5, 5,
    0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0,
  ];

  const PSTMG = Array.from({ length: 15 }, (_, p) => (p >= 1 && p <= 14 && p !== 7 && p !== 8 ? new Int32Array(121) : null));
  const PSTEG = Array.from({ length: 15 }, (_, p) => (p >= 1 && p <= 14 && p !== 7 && p !== 8 ? new Int32Array(121) : null));
  const SQ64 = new Int32Array(121);
  const PRE_R = new Int32Array(121);
  const PRE_F = new Int32Array(121);
  const PRE_ODD = new Int32Array(121);
  const PRE_CDIST = new Int32Array(121);

  function sqOf(r, f) {
    return 22 + r * 10 + f;
  }

  for (let r = 0; r <= 7; r++) {
    for (let f = 0; f <= 7; f++) {
      const sq = sqOf(r, f);
      SQ64[sq] = r * 8 + f + 1;
      PRE_R[sq] = r;
      PRE_F[sq] = f;
      PRE_ODD[sq] = (r + f) % 2;
      PRE_CDIST[sq] = (r <= 3 ? 3 - r : r - 4) + (f <= 3 ? 3 - f : f - 4);
      for (let t = 1; t <= 6; t++) {
        const whiteIdx = (7 - r) * 8 + f; // 0-based into 64-entry tables
        const blackIdx = r * 8 + f;
        const mgTable = PST[t];
        const egTable = t === 6 ? PST_KING_EG : (t === 1 ? PST_PAWN_EG : PST[t]);
        const mg0 = MAT_MG[t];
        const eg0 = MAT_EG[t];
        PSTMG[t][sq] = mg0 + mgTable[whiteIdx];
        PSTEG[t][sq] = eg0 + egTable[whiteIdx];
        PSTMG[t + 8][sq] = -(mg0 + mgTable[blackIdx]);
        PSTEG[t + 8][sq] = -(eg0 + egTable[blackIdx]);
      }
    }
  }

  // RAYDIR[a][b]: step (+-1, +-9, +-10, +-11) from a towards b when aligned, else 0
  const RAYDIR = new Array(121);
  for (let a = 22; a <= 99; a++) {
    const ar = Math.floor((a - 22) / 10);
    const af = (a - 22) % 10;
    if (af <= 7) {
      const row = new Int32Array(121);
      RAYDIR[a] = row;
      for (let b = 22; b <= 99; b++) {
        const br = Math.floor((b - 22) / 10);
        const bf = (b - 22) % 10;
        let step = 0;
        if (bf <= 7 && a !== b) {
          const dr = br - ar;
          const df = bf - af;
          if (dr === 0) {
            step = df > 0 ? 1 : -1;
          } else if (df === 0) {
            step = dr > 0 ? 10 : -10;
          } else if (dr === df || dr === -df) {
            step = (dr > 0 ? 10 : -10) + (df > 0 ? 1 : -1);
          }
        }
        row[b] = step;
      }
    }
  }

  // Zobrist keys (two independent unsigned 32-bit halves, bit-identical to Lua xorshift)
  let zseed = 0x2545F491;
  function rand32() {
    zseed = (zseed ^ ((zseed << 13) >>> 0)) >>> 0;
    zseed = (zseed ^ (zseed >>> 17)) >>> 0;
    zseed = (zseed ^ ((zseed << 5) >>> 0)) >>> 0;
    return zseed;
  }

  const Z1 = new Uint32Array(15 * 128);
  const Z2 = new Uint32Array(15 * 128);
  for (let p = 1; p <= 14; p++) {
    for (let sq = 0; sq <= 127; sq++) {
      Z1[p * 128 + sq] = rand32();
      Z2[p * 128 + sq] = rand32();
    }
  }
  const ZC1 = new Uint32Array(16);
  const ZC2 = new Uint32Array(16);
  for (let i = 0; i <= 15; i++) {
    ZC1[i] = rand32();
    ZC2[i] = rand32();
  }
  const ZE1 = new Uint32Array(128);
  const ZE2 = new Uint32Array(128);
  for (let i = 0; i <= 127; i++) {
    ZE1[i] = rand32();
    ZE2[i] = rand32();
  }
  const ZS1 = rand32();
  const ZS2 = rand32();

  // Castling mask
  const CMASK = new Int32Array(121).fill(15);
  CMASK[26] = 15 - 1 - 2; // e1
  CMASK[22] = 15 - 2;     // a1
  CMASK[29] = 15 - 1;     // h1
  CMASK[96] = 15 - 4 - 8; // e8
  CMASK[92] = 15 - 8;     // a8
  CMASK[99] = 15 - 4;     // h8

  // --------------------------------------------------------------------------
  // Position state (1-based indices preserved for PLS/undo stacks)
  // --------------------------------------------------------------------------
  const board = new Int32Array(121).fill(16);
  let side = 1; // 1 white, 2 black
  let castle = 0;
  let ep = 0;
  let half = 0;
  let fullmove = 1;
  let kingSq1 = 0, kingSq2 = 0;
  let qsq1 = 0, qsq2 = 0;
  const PLS = [null, new Int32Array(32), new Int32Array(32)];
  const PLNUM = [0, 0, 0];
  const PLIDX = new Int32Array(121);
  const PLUNDO = new Int32Array(1025);
  let h1 = 0, h2 = 0;
  let mgS = 0, egS = 0, phase = 0;
  let npm1 = 0, npm2 = 0;
  let sp = 1;

  const posH1 = new Uint32Array(1025);
  const posH2 = new Uint32Array(1025);
  const uCapt = new Int32Array(1025);
  const uCastle = new Int32Array(1025);
  const uEp = new Int32Array(1025);
  const uHalf = new Int32Array(1025);
  const uH1 = new Uint32Array(1025);
  const uH2 = new Uint32Array(1025);
  const uMg = new Int32Array(1025);
  const uEg = new Int32Array(1025);
  const uPh = new Int32Array(1025);
  const uK1 = new Int32Array(1025);
  const uK2 = new Int32Array(1025);
  const uN1 = new Int32Array(1025);
  const uN2 = new Int32Array(1025);
  const uQ1 = new Int32Array(1025);
  const uQ2 = new Int32Array(1025);

  const PH_SIZE = 32768;
  const PH = {
    SIZE: PH_SIZE,
    h1: 0,
    h2: 0,
    KEY: new Int32Array(PH_SIZE).fill(-1), // store signed/uint via keyHigh: use Float64Array or BigInt? Wait: h2 can be >= 2^31! Use Float64Array with -1 sentinel!
  };
  PH.KEY = new Float64Array(PH_SIZE).fill(-1);
  PH.WCNT = new Array(PH_SIZE);
  PH.BCNT = new Array(PH_SIZE);
  PH.WMIN = new Array(PH_SIZE);
  PH.BMAX = new Array(PH_SIZE);
  PH.PAWNS = new Int32Array(PH_SIZE);
  PH.PW = new Int32Array(PH_SIZE);
  PH.PB = new Int32Array(PH_SIZE);
  PH.WC0 = new Int32Array(PH_SIZE);
  PH.WC1 = new Int32Array(PH_SIZE);
  PH.BC0 = new Int32Array(PH_SIZE);
  PH.BC1 = new Int32Array(PH_SIZE);
  PH.SMG = new Float64Array(PH_SIZE);
  PH.SEG = new Float64Array(PH_SIZE);
  PH.ADV = new Float64Array(PH_SIZE);
  PH.U1 = new Uint32Array(1025);
  PH.U2 = new Uint32Array(1025);
  PH.TMPW = new Int32Array(16);
  PH.TMPB = new Int32Array(16);

  // --------------------------------------------------------------------------
  // Attack detection
  // --------------------------------------------------------------------------
  function isAttacked(sq, by) {
    if (by === 1) {
      if (board[sq - 9] === 1 || board[sq - 11] === 1) return true;
      for (let i = 0; i < 8; i++) {
        if (board[sq + KN[i]] === 2) return true;
      }
      for (let i = 0; i < 8; i++) {
        if (board[sq + KG[i]] === 6) return true;
      }
      for (let i = 0; i < 4; i++) {
        const d = BDIR[i];
        let s = sq + d;
        let p = board[s];
        while (p === 0) {
          s += d;
          p = board[s];
        }
        if (p === 3 || p === 5) return true;
      }
      for (let i = 0; i < 4; i++) {
        const d = RDIR[i];
        let s = sq + d;
        let p = board[s];
        while (p === 0) {
          s += d;
          p = board[s];
        }
        if (p === 4 || p === 5) return true;
      }
    } else {
      if (board[sq + 9] === 9 || board[sq + 11] === 9) return true;
      for (let i = 0; i < 8; i++) {
        if (board[sq + KN[i]] === 10) return true;
      }
      for (let i = 0; i < 8; i++) {
        if (board[sq + KG[i]] === 14) return true;
      }
      for (let i = 0; i < 4; i++) {
        const d = BDIR[i];
        let s = sq + d;
        let p = board[s];
        while (p === 0) {
          s += d;
          p = board[s];
        }
        if (p === 11 || p === 13) return true;
      }
      for (let i = 0; i < 4; i++) {
        const d = RDIR[i];
        let s = sq + d;
        let p = board[s];
        while (p === 0) {
          s += d;
          p = board[s];
        }
        if (p === 12 || p === 13) return true;
      }
    }
    return false;
  }

  function inCheck() {
    return side === 1 ? isAttacked(kingSq1, 2) : isAttacked(kingSq2, 1);
  }

  // --------------------------------------------------------------------------
  // Move generation (move = from + 128*to + 16384*promo + 131072*flag)
  // list is 1-indexed matching Lua loops
  // --------------------------------------------------------------------------
  function generate(list, caps) {
    let n = 0;
    const us = side;
    const them = 3 - us;
    const up = us === 1 ? 10 : -10;
    const startR = us === 1 ? 1 : 6;
    const promoR = us === 1 ? 6 : 1;
    const plist = PLS[us];
    const pnum = PLNUM[us];

    for (let li = 1; li <= pnum; li++) {
      const sq = plist[li];
      const r = PRE_R[sq];
      const p = board[sq];
      if (p !== 0 && PCOL[p] === us) {
        const t = PTYPE[p];
        if (t === 1) {
          const to = sq + up;
          if (board[to] === 0) {
            if (r === promoR) {
              n++;
              list[n] = sq + 128 * to + 16384 * 5;
              if (!caps) {
                list[n + 1] = sq + 128 * to + 16384 * 4;
                list[n + 2] = sq + 128 * to + 16384 * 3;
                list[n + 3] = sq + 128 * to + 16384 * 2;
                n += 3;
              }
            } else if (!caps) {
              n++;
              list[n] = sq + 128 * to;
              if (r === startR && board[to + up] === 0) {
                n++;
                list[n] = sq + 128 * (to + up) + 131072;
              }
            }
          }
          for (let k = -1; k <= 1; k += 2) {
            const cto = sq + up + k;
            const tp = board[cto];
            if (tp !== 0 && tp !== 16 && PCOL[tp] === them) {
              if (r === promoR) {
                n++;
                list[n] = sq + 128 * cto + 16384 * 5;
                if (!caps) {
                  list[n + 1] = sq + 128 * cto + 16384 * 4;
                  list[n + 2] = sq + 128 * cto + 16384 * 3;
                  list[n + 3] = sq + 128 * cto + 16384 * 2;
                  n += 3;
                }
              } else {
                n++;
                list[n] = sq + 128 * cto;
              }
            } else if (cto === ep && tp === 0) {
              n++;
              list[n] = sq + 128 * cto + 131072 * 2;
            }
          }
        } else if (t === 2) {
          for (let i = 0; i < 8; i++) {
            const to = sq + KN[i];
            const tp = board[to];
            if (tp === 0) {
              if (!caps) {
                n++;
                list[n] = sq + 128 * to;
              }
            } else if (tp !== 16 && PCOL[tp] === them) {
              n++;
              list[n] = sq + 128 * to;
            }
          }
        } else if (t === 6) {
          for (let i = 0; i < 8; i++) {
            const to = sq + KG[i];
            const tp = board[to];
            if (tp === 0) {
              if (!caps) {
                n++;
                list[n] = sq + 128 * to;
              }
            } else if (tp !== 16 && PCOL[tp] === them) {
              n++;
              list[n] = sq + 128 * to;
            }
          }
          if (!caps) {
            if (us === 1) {
              if (sq === 26) {
                if ((castle & 1) !== 0 && board[27] === 0 && board[28] === 0 && board[29] === 4 && !isAttacked(26, 2) && !isAttacked(27, 2)) {
                  n++;
                  list[n] = 26 + 128 * 28 + 131072 * 3;
                }
                if ((castle & 2) !== 0 && board[25] === 0 && board[24] === 0 && board[23] === 0 && board[22] === 4 && !isAttacked(26, 2) && !isAttacked(25, 2)) {
                  n++;
                  list[n] = 26 + 128 * 24 + 131072 * 4;
                }
              }
            } else {
              if (sq === 96) {
                if ((castle & 4) !== 0 && board[97] === 0 && board[98] === 0 && board[99] === 12 && !isAttacked(96, 1) && !isAttacked(97, 1)) {
                  n++;
                  list[n] = 96 + 128 * 98 + 131072 * 3;
                }
                if ((castle & 8) !== 0 && board[95] === 0 && board[94] === 0 && board[93] === 0 && board[92] === 12 && !isAttacked(96, 1) && !isAttacked(95, 1)) {
                  n++;
                  list[n] = 96 + 128 * 94 + 131072 * 4;
                }
              }
            }
          }
        } else {
          if (t === 5) {
            for (let pass = 0; pass < 2; pass++) {
              const dd = pass === 0 ? BDIR : RDIR;
              for (let i = 0; i < 4; i++) {
                const d = dd[i];
                let to = sq + d;
                let tp = board[to];
                while (tp === 0) {
                  if (!caps) {
                    n++;
                    list[n] = sq + 128 * to;
                  }
                  to += d;
                  tp = board[to];
                }
                if (tp !== 16 && PCOL[tp] === them) {
                  n++;
                  list[n] = sq + 128 * to;
                }
              }
            }
          } else {
            const dirs = t === 3 ? BDIR : RDIR;
            for (let i = 0; i < 4; i++) {
              const d = dirs[i];
              let to = sq + d;
              let tp = board[to];
              while (tp === 0) {
                if (!caps) {
                  n++;
                  list[n] = sq + 128 * to;
                }
                to += d;
                tp = board[to];
              }
              if (tp !== 16 && PCOL[tp] === them) {
                n++;
                list[n] = sq + 128 * to;
              }
            }
          }
        }
      }
    }
    return n;
  }

  // --------------------------------------------------------------------------
  // make / unmake
  // --------------------------------------------------------------------------
  function makeMove(m, inChk) {
    const from = m & 127;
    const to = (m >> 7) & 127;
    const promo = (m >> 14) & 7;
    const flag = m >>> 17;
    const us = side;
    const p = board[from];
    let captured = board[to];
    const s0 = sp;

    uCastle[s0] = castle;
    uEp[s0] = ep;
    uHalf[s0] = half;
    uH1[s0] = h1;
    uH2[s0] = h2;
    uMg[s0] = mgS;
    uEg[s0] = egS;
    uPh[s0] = phase;
    uK1[s0] = kingSq1;
    uK2[s0] = kingSq2;
    uN1[s0] = npm1;
    uN2[s0] = npm2;
    uQ1[s0] = qsq1;
    uQ2[s0] = qsq2;
    PH.U1[s0] = PH.h1;
    PH.U2[s0] = PH.h2;

    let nh1 = h1;
    let nh2 = h2;
    let nmg = mgS;
    let neg = egS;
    let nph = phase;

    nh1 = (nh1 ^ Z1[p * 128 + from]) >>> 0;
    nh2 = (nh2 ^ Z2[p * 128 + from]) >>> 0;
    if (p === 1 || p === 9) {
      PH.h1 = (PH.h1 ^ Z1[p * 128 + from]) >>> 0;
      PH.h2 = (PH.h2 ^ Z2[p * 128 + from]) >>> 0;
    }
    nmg -= PSTMG[p][from];
    neg -= PSTEG[p][from];
    board[from] = 0;

    if (flag === 2) {
      const capSq = us === 1 ? to - 10 : to + 10;
      captured = board[capSq];
      board[capSq] = 0;
      const them = 3 - us;
      const ci = PLIDX[capSq];
      const last = PLNUM[them];
      const lastSq = PLS[them][last];
      PLS[them][ci] = lastSq;
      PLIDX[lastSq] = ci;
      PLNUM[them] = last - 1;
      PLUNDO[s0] = ci;

      nh1 = (nh1 ^ Z1[captured * 128 + capSq]) >>> 0;
      nh2 = (nh2 ^ Z2[captured * 128 + capSq]) >>> 0;
      if (captured === 1 || captured === 9) {
        PH.h1 = (PH.h1 ^ Z1[captured * 128 + capSq]) >>> 0;
        PH.h2 = (PH.h2 ^ Z2[captured * 128 + capSq]) >>> 0;
      }
      nmg -= PSTMG[captured][capSq];
      neg -= PSTEG[captured][capSq];
    } else if (captured !== 0) {
      const them = 3 - us;
      const ci = PLIDX[to];
      const last = PLNUM[them];
      const lastSq = PLS[them][last];
      PLS[them][ci] = lastSq;
      PLIDX[lastSq] = ci;
      PLNUM[them] = last - 1;
      PLUNDO[s0] = ci;

      nh1 = (nh1 ^ Z1[captured * 128 + to]) >>> 0;
      nh2 = (nh2 ^ Z2[captured * 128 + to]) >>> 0;
      if (captured === 1 || captured === 9) {
        PH.h1 = (PH.h1 ^ Z1[captured * 128 + to]) >>> 0;
        PH.h2 = (PH.h2 ^ Z2[captured * 128 + to]) >>> 0;
      }
      nmg -= PSTMG[captured][to];
      neg -= PSTEG[captured][to];
      nph -= PHASEW[PTYPE[captured]];
      if (captured > 8) {
        if (captured !== 9) npm2--;
      } else if (captured !== 1) {
        npm1--;
      }
    }
    uCapt[s0] = captured;

    const mi = PLIDX[from];
    PLS[us][mi] = to;
    PLIDX[to] = mi;

    let np = p;
    if (promo !== 0) {
      np = promo + (us === 2 ? 8 : 0);
      nph += PHASEW[promo];
      if (us === 1) npm1++;
      else npm2++;
    }
    board[to] = np;
    nh1 = (nh1 ^ Z1[np * 128 + to]) >>> 0;
    nh2 = (nh2 ^ Z2[np * 128 + to]) >>> 0;
    if (np === 1 || np === 9) {
      PH.h1 = (PH.h1 ^ Z1[np * 128 + to]) >>> 0;
      PH.h2 = (PH.h2 ^ Z2[np * 128 + to]) >>> 0;
    }
    nmg += PSTMG[np][to];
    neg += PSTEG[np][to];

    if (flag === 3) {
      const rf = to + 1;
      const rt = to - 1;
      const rook = board[rf];
      board[rf] = 0;
      board[rt] = rook;
      const ri = PLIDX[rf];
      PLS[us][ri] = rt;
      PLIDX[rt] = ri;
      nh1 = (nh1 ^ Z1[rook * 128 + rf] ^ Z1[rook * 128 + rt]) >>> 0;
      nh2 = (nh2 ^ Z2[rook * 128 + rf] ^ Z2[rook * 128 + rt]) >>> 0;
      nmg = nmg - PSTMG[rook][rf] + PSTMG[rook][rt];
      neg = neg - PSTEG[rook][rf] + PSTEG[rook][rt];
    } else if (flag === 4) {
      const rf = to - 2;
      const rt = to + 1;
      const rook = board[rf];
      board[rf] = 0;
      board[rt] = rook;
      const ri = PLIDX[rf];
      PLS[us][ri] = rt;
      PLIDX[rt] = ri;
      nh1 = (nh1 ^ Z1[rook * 128 + rf] ^ Z1[rook * 128 + rt]) >>> 0;
      nh2 = (nh2 ^ Z2[rook * 128 + rf] ^ Z2[rook * 128 + rt]) >>> 0;
      nmg = nmg - PSTMG[rook][rf] + PSTMG[rook][rt];
      neg = neg - PSTEG[rook][rf] + PSTEG[rook][rt];
    }

    if (p === 6) kingSq1 = to;
    else if (p === 14) kingSq2 = to;
    if (np === 5) qsq1 = to;
    else if (np === 13) qsq2 = to;
    if (captured === 5) qsq1 = qsq1 === to ? 0 : qsq1;
    else if (captured === 13) qsq2 = qsq2 === to ? 0 : qsq2;

    const oldCastle = castle;
    castle = castle & CMASK[from] & CMASK[to];
    if (castle !== oldCastle) {
      nh1 = (nh1 ^ ZC1[oldCastle] ^ ZC1[castle]) >>> 0;
      nh2 = (nh2 ^ ZC2[oldCastle] ^ ZC2[castle]) >>> 0;
    }
    if (ep !== 0) {
      nh1 = (nh1 ^ ZE1[ep]) >>> 0;
      nh2 = (nh2 ^ ZE2[ep]) >>> 0;
    }
    if (flag === 1) {
      ep = (from + to) >> 1;
      nh1 = (nh1 ^ ZE1[ep]) >>> 0;
      nh2 = (nh2 ^ ZE2[ep]) >>> 0;
    } else {
      ep = 0;
    }
    if (PTYPE[p] === 1 || captured !== 0) half = 0;
    else half++;
    side = 3 - us;
    nh1 = (nh1 ^ ZS1) >>> 0;
    nh2 = (nh2 ^ ZS2) >>> 0;

    h1 = nh1;
    h2 = nh2;
    mgS = nmg;
    egS = neg;
    phase = nph;
    sp = s0 + 1;
    posH1[sp] = h1;
    posH2[sp] = h2;

    const ksq = us === 1 ? kingSq1 : kingSq2;
    let legalMove;
    if (p === 6 || p === 14 || flag === 2 || inChk !== false) {
      legalMove = !isAttacked(ksq, 3 - us);
    } else {
      const step = RAYDIR[ksq][from];
      legalMove = true;
      if (step !== 0) {
        let sq = ksq + step;
        let q = board[sq];
        while (q === 0) {
          sq += step;
          q = board[sq];
        }
        if (us === 1) {
          if (step === 1 || step === -1 || step === 10 || step === -10) {
            if (q === 12 || q === 13) legalMove = false;
          } else if (q === 11 || q === 13) {
            legalMove = false;
          }
        } else {
          if (step === 1 || step === -1 || step === 10 || step === -10) {
            if (q === 4 || q === 5) legalMove = false;
          } else if (q === 3 || q === 5) {
            legalMove = false;
          }
        }
      }
    }

    if (!legalMove) {
      sp = s0;
      side = us;
      let piece = board[to];
      if (promo !== 0) piece = us === 1 ? 1 : 9;
      board[from] = piece;
      if (flag === 2) {
        board[to] = 0;
        const capSq = us === 1 ? to - 10 : to + 10;
        board[capSq] = uCapt[s0];
      } else {
        board[to] = uCapt[s0];
      }
      if (flag === 3) {
        board[to + 1] = board[to - 1];
        board[to - 1] = 0;
        const ri = PLIDX[to - 1];
        PLS[us][ri] = to + 1;
        PLIDX[to + 1] = ri;
      } else if (flag === 4) {
        board[to - 2] = board[to + 1];
        board[to + 1] = 0;
        const ri = PLIDX[to + 1];
        PLS[us][ri] = to - 2;
        PLIDX[to - 2] = ri;
      }
      const miBack = PLIDX[to];
      PLS[us][miBack] = from;
      PLIDX[from] = miBack;
      if (uCapt[s0] !== 0) {
        const them = 3 - us;
        const cs = flag === 2 ? (us === 1 ? to - 10 : to + 10) : to;
        const ci = PLUNDO[s0];
        const last = PLNUM[them] + 1;
        const atCi = PLS[them][ci];
        PLS[them][last] = atCi;
        PLIDX[atCi] = last;
        PLS[them][ci] = cs;
        PLIDX[cs] = ci;
        PLNUM[them] = last;
      }
      castle = uCastle[s0];
      ep = uEp[s0];
      half = uHalf[s0];
      h1 = uH1[s0];
      h2 = uH2[s0];
      PH.h1 = PH.U1[s0];
      PH.h2 = PH.U2[s0];
      mgS = uMg[s0];
      egS = uEg[s0];
      phase = uPh[s0];
      kingSq1 = uK1[s0];
      kingSq2 = uK2[s0];
      npm1 = uN1[s0];
      npm2 = uN2[s0];
      qsq1 = uQ1[s0];
      qsq2 = uQ2[s0];
      return false;
    }
    return true;
  }

  function unmakeMove(m) {
    const from = m & 127;
    const to = (m >> 7) & 127;
    const promo = (m >> 14) & 7;
    const flag = m >>> 17;
    sp--;
    const s0 = sp;
    const us = 3 - side;
    side = us;
    let piece = board[to];
    if (promo !== 0) piece = us === 1 ? 1 : 9;
    board[from] = piece;
    if (flag === 2) {
      board[to] = 0;
      const capSq = us === 1 ? to - 10 : to + 10;
      board[capSq] = uCapt[s0];
    } else {
      board[to] = uCapt[s0];
    }
    if (flag === 3) {
      board[to + 1] = board[to - 1];
      board[to - 1] = 0;
      const ri = PLIDX[to - 1];
      PLS[us][ri] = to + 1;
      PLIDX[to + 1] = ri;
    } else if (flag === 4) {
      board[to - 2] = board[to + 1];
      board[to + 1] = 0;
      const ri = PLIDX[to + 1];
      PLS[us][ri] = to - 2;
      PLIDX[to - 2] = ri;
    }
    const mi = PLIDX[to];
    PLS[us][mi] = from;
    PLIDX[from] = mi;
    if (uCapt[s0] !== 0) {
      const them = 3 - us;
      const cs = flag === 2 ? (us === 1 ? to - 10 : to + 10) : to;
      const ci = PLUNDO[s0];
      const last = PLNUM[them] + 1;
      const atCi = PLS[them][ci];
      PLS[them][last] = atCi;
      PLIDX[atCi] = last;
      PLS[them][ci] = cs;
      PLIDX[cs] = ci;
      PLNUM[them] = last;
    }
    castle = uCastle[s0];
    ep = uEp[s0];
    half = uHalf[s0];
    h1 = uH1[s0];
    h2 = uH2[s0];
    PH.h1 = PH.U1[s0];
    PH.h2 = PH.U2[s0];
    mgS = uMg[s0];
    egS = uEg[s0];
    phase = uPh[s0];
    kingSq1 = uK1[s0];
    kingSq2 = uK2[s0];
    npm1 = uN1[s0];
    npm2 = uN2[s0];
    qsq1 = uQ1[s0];
    qsq2 = uQ2[s0];
  }

  function makeNull() {
    const s0 = sp;
    uEp[s0] = ep;
    uH1[s0] = h1;
    uH2[s0] = h2;
    uHalf[s0] = half;
    if (ep !== 0) {
      h1 = (h1 ^ ZE1[ep]) >>> 0;
      h2 = (h2 ^ ZE2[ep]) >>> 0;
    }
    ep = 0;
    half++;
    side = 3 - side;
    h1 = (h1 ^ ZS1) >>> 0;
    h2 = (h2 ^ ZS2) >>> 0;
    sp = s0 + 1;
    posH1[sp] = h1;
    posH2[sp] = h2;
  }

  function unmakeNull() {
    sp--;
    const s0 = sp;
    side = 3 - side;
    ep = uEp[s0];
    h1 = uH1[s0];
    h2 = uH2[s0];
    half = uHalf[s0];
  }

  // --------------------------------------------------------------------------
  // FEN
  // --------------------------------------------------------------------------
  const FEN_PIECE = { P: 1, N: 2, B: 3, R: 4, Q: 5, K: 6, p: 9, n: 10, b: 11, r: 12, q: 13, k: 14 };
  const PIECE_FEN = { 1: "P", 2: "N", 3: "B", 4: "R", 5: "Q", 6: "K", 9: "p", 10: "n", 11: "b", 12: "r", 13: "q", 14: "k" };

  function recompute() {
    h1 = 0; h2 = 0; mgS = 0; egS = 0; phase = 0;
    PH.h1 = 0; PH.h2 = 0;
    npm1 = 0; npm2 = 0;
    qsq1 = 0; qsq2 = 0;
    PLNUM[1] = 0; PLNUM[2] = 0;
    for (let r = 0; r <= 7; r++) {
      for (let f = 0; f <= 7; f++) {
        const sq = sqOf(r, f);
        const p = board[sq];
        if (p !== 0) {
          const pc = PCOL[p];
          const pn = PLNUM[pc] + 1;
          PLNUM[pc] = pn;
          PLS[pc][pn] = sq;
          PLIDX[sq] = pn;
          h1 = (h1 ^ Z1[p * 128 + sq]) >>> 0;
          h2 = (h2 ^ Z2[p * 128 + sq]) >>> 0;
          if (p === 1 || p === 9) {
            PH.h1 = (PH.h1 ^ Z1[p * 128 + sq]) >>> 0;
            PH.h2 = (PH.h2 ^ Z2[p * 128 + sq]) >>> 0;
          }
          mgS += PSTMG[p][sq];
          egS += PSTEG[p][sq];
          const pt = PTYPE[p];
          phase += PHASEW[pt];
          if (pt >= 2 && pt <= 5) {
            if (p < 9) npm1++;
            else npm2++;
          }
          if (p === 6) kingSq1 = sq;
          else if (p === 14) kingSq2 = sq;
          else if (p === 5) qsq1 = sq;
          else if (p === 13) qsq2 = sq;
        }
      }
    }
    h1 = (h1 ^ ZC1[castle]) >>> 0;
    h2 = (h2 ^ ZC2[castle]) >>> 0;
    if (ep !== 0) {
      h1 = (h1 ^ ZE1[ep]) >>> 0;
      h2 = (h2 ^ ZE2[ep]) >>> 0;
    }
    if (side === 2) {
      h1 = (h1 ^ ZS1) >>> 0;
      h2 = (h2 ^ ZS2) >>> 0;
    }
  }

  function setFen(fen) {
    if (typeof fen !== "string") return false;
    board.fill(16);
    for (let r = 0; r <= 7; r++) {
      for (let f = 0; f <= 7; f++) {
        board[sqOf(r, f)] = 0;
      }
    }
    const parts = fen.trim().split(/\s+/);
    const placement = parts[0];
    const stm = parts[1];
    if (!placement || !stm) return false;
    const cast = parts[2] || "";
    const eps = parts[3] || "";
    const hm = parts[4];
    const fm = parts[5];

    let r = 7, f = 0;
    for (let i = 0; i < placement.length; i++) {
      const ch = placement[i];
      if (ch === "/") {
        r--;
        f = 0;
      } else if (ch >= "1" && ch <= "8") {
        f += Number(ch);
      } else {
        const p = FEN_PIECE[ch];
        if (!p || r < 0 || f > 7) return false;
        board[sqOf(r, f)] = p;
        f++;
      }
    }
    side = stm === "b" ? 2 : 1;
    castle = 0;
    if (cast && cast !== "-") {
      if (cast.includes("K")) castle += 1;
      if (cast.includes("Q")) castle += 2;
      if (cast.includes("k")) castle += 4;
      if (cast.includes("q")) castle += 8;
    }
    ep = 0;
    if (eps && eps !== "-" && eps.length === 2) {
      const ef = eps.charCodeAt(0) - 97;
      const er = Number(eps[1]);
      if (ef >= 0 && ef <= 7 && er >= 1 && er <= 8) {
        ep = sqOf(er - 1, ef);
      }
    }
    half = Number(hm) || 0;
    fullmove = Number(fm) || 1;
    kingSq1 = 0;
    kingSq2 = 0;
    recompute();
    if (kingSq1 === 0 || kingSq2 === 0) return false;
    if (isAttacked(side === 1 ? kingSq2 : kingSq1, side)) return false;

    if (board[26] !== 6) castle &= 12;
    if (board[96] !== 14) castle &= 3;
    if (board[29] !== 4) castle &= 14;
    if (board[22] !== 4) castle &= 13;
    if (board[99] !== 12) castle &= 11;
    if (board[92] !== 12) castle &= 7;

    if (ep !== 0) {
      let ok = false;
      if (side === 1) ok = board[ep - 9] === 1 || board[ep - 11] === 1;
      else ok = board[ep + 9] === 9 || board[ep + 11] === 9;
      if (!ok) ep = 0;
    }
    recompute();
    sp = 1;
    posH1[1] = h1;
    posH2[1] = h2;
    return true;
  }

  function sqName(sq) {
    return String.fromCharCode(97 + PRE_F[sq]) + String(PRE_R[sq] + 1);
  }

  const PROMO_CHAR = { 2: "n", 3: "b", 4: "r", 5: "q" };
  function moveToUci(m) {
    const from = m & 127;
    const to = (m >> 7) & 127;
    const promo = (m >> 14) & 7;
    return sqName(from) + sqName(to) + (PROMO_CHAR[promo] || "");
  }

  // --------------------------------------------------------------------------
  // Static Exchange Evaluation (SEE)
  // --------------------------------------------------------------------------
  const seeGain = new Int32Array(32);
  const seeRemSq = new Int32Array(33);
  const seeRemPc = new Int32Array(33);

  function leastAttacker(sq, col) {
    if (col === 1) {
      if (board[sq - 9] === 1) return sq - 9;
      if (board[sq - 11] === 1) return sq - 11;
    } else {
      if (board[sq + 9] === 9) return sq + 9;
      if (board[sq + 11] === 9) return sq + 11;
    }
    const kn = col === 1 ? 2 : 10;
    for (let i = 0; i < 8; i++) {
      const s = sq + KN[i];
      if (board[s] === kn) return s;
    }
    const b = col === 1 ? 3 : 11;
    const r = col === 1 ? 4 : 12;
    const q = col === 1 ? 5 : 13;
    const k = col === 1 ? 6 : 14;
    let qsq = 0;
    for (let i = 0; i < 4; i++) {
      const d = BDIR[i];
      let s = sq + d;
      let p = board[s];
      while (p === 0) {
        s += d;
        p = board[s];
      }
      if (p === b) return s;
      if (p === q && qsq === 0) qsq = s;
    }
    for (let i = 0; i < 4; i++) {
      const d = RDIR[i];
      let s = sq + d;
      let p = board[s];
      while (p === 0) {
        s += d;
        p = board[s];
      }
      if (p === r) return s;
      if (p === q && qsq === 0) qsq = s;
    }
    if (qsq !== 0) return qsq;
    for (let i = 0; i < 8; i++) {
      const s = sq + KG[i];
      if (board[s] === k) return s;
    }
    return 0;
  }

  function see(m) {
    const from = m & 127;
    const to = (m >> 7) & 127;
    const flag = m >>> 17;
    const target = board[to];
    let value0 = 0;
    if (flag === 2) value0 = SEEV[1];
    else if (target !== 0) value0 = SEEV[PTYPE[target]];

    const piece = board[from];
    let col = PCOL[piece];
    let ptv = SEEV[PTYPE[piece]];
    seeGain[0] = value0;
    let d = 0;
    let nrem = 1;
    seeRemSq[1] = from;
    seeRemPc[1] = piece;
    board[from] = 0;

    while (true) {
      d++;
      seeGain[d] = ptv - seeGain[d - 1];
      if ((-seeGain[d - 1] > seeGain[d] ? -seeGain[d - 1] : seeGain[d]) < 0) break;
      col = 3 - col;
      const asq = leastAttacker(to, col);
      if (asq === 0) break;
      const ap = board[asq];
      ptv = SEEV[PTYPE[ap]];
      nrem++;
      seeRemSq[nrem] = asq;
      seeRemPc[nrem] = ap;
      board[asq] = 0;
    }
    for (let i = 1; i <= nrem; i++) {
      board[seeRemSq[i]] = seeRemPc[i];
    }
    d--;
    while (d > 0) {
      const a = -seeGain[d - 1];
      const b = seeGain[d];
      seeGain[d - 1] = -(a > b ? a : b);
      d--;
    }
    return seeGain[0];
  }

  // --------------------------------------------------------------------------
  // Styles & 0.7 pull-back personality normalization
  // --------------------------------------------------------------------------
  const STYLE_PARAMS = {
    Normal: { arch: "N", gambit: 40, dev: 1.0, simplify: 1.0, mob: 1.0, atkFor: 1.0, atkAgainst: 1.0, shield: 1.0, struct: 1.0, passed: 1.0, draw: 0, advance: 0, rootCapture: 0, rootCheck: 0, rootQuiet: 0, rootCastle: 4 },
    Aggressive: { arch: "A", gambit: 120, dev: 1.2, simplify: 0.5, mob: 1.25, atkFor: 1.7, atkAgainst: 0.8, shield: 0.7, struct: 0.9, passed: 1.1, draw: -35, advance: 1.0, rootCapture: 7, rootCheck: 10, rootQuiet: 0, rootCastle: 0 },
    Defensive: { arch: "D", gambit: 15, dev: 1.0, simplify: 1.2, mob: 0.95, atkFor: 0.8, atkAgainst: 1.4, shield: 1.7, struct: 1.2, passed: 1.0, draw: 15, advance: -0.5, rootCapture: 0, rootCheck: 0, rootQuiet: 2, rootCastle: 10 },
    Passive: { arch: "P", gambit: 10, dev: 0.9, simplify: 1.5, mob: 0.8, atkFor: 0.5, atkAgainst: 1.3, shield: 1.4, struct: 1.5, passed: 0.9, draw: 30, advance: -1.5, rootCapture: -3, rootCheck: -4, rootQuiet: 6, rootCastle: 8 },
    Tal: { arch: "A", gambit: 180, dev: 1.3, simplify: 0.3, mob: 1.3, atkFor: 2.0, atkAgainst: 0.7, shield: 0.6, struct: 0.8, passed: 1.1, draw: -50, advance: 1.5, rootCapture: 10, rootCheck: 12, rootQuiet: -2, rootCastle: 0 },
    Petrosian: { arch: "D", gambit: 10, dev: 0.9, simplify: 1.3, mob: 0.9, atkFor: 0.6, atkAgainst: 1.8, shield: 1.8, struct: 1.3, passed: 1.0, draw: 25, advance: -1.0, rootCapture: -2, rootCheck: -4, rootQuiet: 5, rootCastle: 10 },
    Fischer: { arch: "N", gambit: 50, dev: 1.1, simplify: 1.0, mob: 1.1, atkFor: 1.1, atkAgainst: 1.0, shield: 1.0, struct: 1.1, passed: 1.2, draw: -10, advance: 0.3, rootCapture: 2, rootCheck: 0, rootQuiet: 0, rootCastle: 4 },
    Kasparov: { arch: "A", gambit: 90, dev: 1.2, simplify: 0.7, mob: 1.4, atkFor: 1.5, atkAgainst: 0.9, shield: 0.9, struct: 1.0, passed: 1.2, draw: -30, advance: 0.8, rootCapture: 4, rootCheck: 6, rootQuiet: 0, rootCastle: 2 },
    Karpov: { arch: "P", gambit: 20, dev: 1.0, simplify: 1.2, mob: 1.2, atkFor: 0.7, atkAgainst: 1.2, shield: 1.2, struct: 1.5, passed: 1.1, draw: 10, advance: -0.5, rootCapture: 0, rootCheck: -2, rootQuiet: 4, rootCastle: 6 },
    Carlsen: { arch: "N", gambit: 40, dev: 1.0, simplify: 1.3, mob: 1.0, atkFor: 1.0, atkAgainst: 1.0, shield: 1.1, struct: 1.2, passed: 1.4, draw: -15, advance: 0.2, rootCapture: 0, rootCheck: 0, rootQuiet: 2, rootCastle: 4 },
    Capablanca: { arch: "P", gambit: 20, dev: 1.1, simplify: 1.6, mob: 1.0, atkFor: 0.8, atkAgainst: 1.0, shield: 1.1, struct: 1.2, passed: 1.3, draw: 0, advance: 0, rootCapture: 1, rootCheck: -2, rootQuiet: 3, rootCastle: 6 },
    Morphy: { arch: "A", gambit: 150, dev: 2.0, simplify: 0.6, mob: 1.3, atkFor: 1.6, atkAgainst: 0.8, shield: 0.8, struct: 0.9, passed: 1.0, draw: -30, advance: 0.6, rootCapture: 5, rootCheck: 8, rootQuiet: 0, rootCastle: 8 },
    Alien: { arch: "A", gambit: 280, dev: 1.2, simplify: 0.4, mob: 1.3, atkFor: 1.9, atkAgainst: 0.7, shield: 0.6, struct: 0.8, passed: 1.1, draw: -45, advance: 1.2, rootCapture: 9, rootCheck: 11, rootQuiet: -1, rootCastle: 0 },
  };

  for (const name of Object.keys(STYLE_PARAMS)) {
    if (name !== "Normal") {
      const p = STYLE_PARAMS[name];
      for (const k of ["mob", "atkFor", "atkAgainst", "shield", "struct", "passed", "simplify", "dev"]) {
        p[k] = 1 + (p[k] - 1) * 0.3;
      }
      p.draw = p.draw * 0.4;
      p.advance = p.advance * 0.3;
    }
  }

  let style = STYLE_PARAMS.Normal;
  let styleName = "Normal";
  let rootSide = 1;
  let drawBase = 0;

  // --------------------------------------------------------------------------
  // Evaluation
  // --------------------------------------------------------------------------
  const wPawnCnt = new Int32Array(13);
  const bPawnCnt = new Int32Array(13);
  const wMinR = new Int32Array(13);
  const bMaxR = new Int32Array(13);
  let zoneStamp = 0;
  const zoneW = new Int32Array(121);
  const zoneB = new Int32Array(121);
  const PASSED_BONUS = [0, 0, 6, 12, 24, 44, 76, 120, 0]; // 1-indexed matching PASSED_BONUS[r+1]
  const MOB_N = 4, MOB_B = 3, MOB_R = 2, MOB_Q = 1;
  const ATK_UNIT = [0, 0, 2, 2, 3, 5, 0];
  const attackBoost = 1.35;
  const THREAT = [0, 0, 18, 18, 30, 40];
  const LAZY = 260;

  function kdist(a, b) {
    let dr = PRE_R[a] - PRE_R[b];
    let df = PRE_F[a] - PRE_F[b];
    if (dr < 0) dr = -dr;
    if (df < 0) df = -df;
    return dr > df ? dr : df;
  }

  function centerDist(sq) {
    return PRE_CDIST[sq];
  }

  function dynamicTerms() {
    const pawnCntW = wPawnCnt, pawnCntB = bPawnCnt, minW = wMinR, maxB = bMaxR;
    zoneStamp++;
    const stamp = zoneStamp;

    let k = kingSq1;
    zoneW[k] = stamp;
    for (let i = 0; i < 8; i++) zoneW[k + KG[i]] = stamp;
    zoneW[k + 20] = stamp; zoneW[k + 19] = stamp; zoneW[k + 21] = stamp;
    k = kingSq2;
    zoneB[k] = stamp;
    for (let i = 0; i < 8; i++) zoneB[k + KG[i]] = stamp;
    zoneB[k - 20] = stamp; zoneB[k - 19] = stamp; zoneB[k - 21] = stamp;

    let dmg = 0, deg = 0;
    let wBishops = 0, bBishops = 0;
    let wMinor = 0, bMinor = 0, wHeavy = 0, bHeavy = 0, pawns = 0;
    let pawnsW = 0, pawnsB = 0;
    let wPC0 = 0, wPC1 = 0, bPC0 = 0, bPC1 = 0;
    let wBishopCol = -1, bBishopCol = -1;
    let atkUnitsW = 0, atkCntW = 0, atkUnitsB = 0, atkCntB = 0;
    const mobMul = style.mob;
    let wRookF1 = -1, bRookF1 = -1;

    // Pass 1: incremental 32K pawn hash probe & cache
    const pslot = PH.h1 & (PH_SIZE - 1);
    if (PH.KEY[pslot] === PH.h2) {
      const cw = PH.WCNT[pslot], cb = PH.BCNT[pslot], mw = PH.WMIN[pslot], mb = PH.BMAX[pslot];
      for (let i = 1; i <= 12; i++) {
        pawnCntW[i] = cw[i];
        pawnCntB[i] = cb[i];
        minW[i] = mw[i];
        maxB[i] = mb[i];
      }
      pawns = PH.PAWNS[pslot];
      pawnsW = PH.PW[pslot];
      pawnsB = PH.PB[pslot];
      wPC0 = PH.WC0[pslot];
      wPC1 = PH.WC1[pslot];
      bPC0 = PH.BC0[pslot];
      bPC1 = PH.BC1[pslot];
      dmg += PH.SMG[pslot] * style.struct + PH.ADV[pslot] * style.advance;
      deg += PH.SEG[pslot] * style.struct;
    } else {
      for (let i = 1; i <= 12; i++) {
        pawnCntW[i] = 0; pawnCntB[i] = 0; minW[i] = 8; maxB[i] = -1;
      }
      const tmpW = PH.TMPW, tmpB = PH.TMPB;
      for (let c = 1; c <= 2; c++) {
        const plist = PLS[c];
        const pnum = PLNUM[c];
        for (let li = 1; li <= pnum; li++) {
          const sq0 = plist[li];
          const p = board[sq0];
          if (p === 1) {
            const r = PRE_R[sq0], f = PRE_F[sq0];
            pawnCntW[f + 2]++;
            if (r < minW[f + 2]) minW[f + 2] = r;
            pawns++;
            pawnsW++;
            tmpW[pawnsW] = sq0;
            if (PRE_ODD[sq0] === 0) wPC0++; else wPC1++;
          } else if (p === 9) {
            const r = PRE_R[sq0], f = PRE_F[sq0];
            pawnCntB[f + 2]++;
            if (r > maxB[f + 2]) maxB[f + 2] = r;
            pawns++;
            pawnsB++;
            tmpB[pawnsB] = sq0;
            if (PRE_ODD[sq0] === 0) bPC0++; else bPC1++;
          }
        }
      }
      let smg = 0, seg = 0, adv = 0;
      for (let wi = 1; wi <= pawnsW; wi++) {
        const sq0 = tmpW[wi];
        const r = PRE_R[sq0], f = PRE_F[sq0];
        if (pawnCntW[f + 2] > 1) { smg -= 8; seg -= 14; }
        if (pawnCntW[f + 1] === 0 && pawnCntW[f + 3] === 0) { smg -= 10; seg -= 16; }
        if (board[sq0 - 1] === 1 || board[sq0 + 1] === 1 || board[sq0 - 9] === 1 || board[sq0 - 11] === 1) {
          const cb = 3 + r * 2;
          smg += cb; seg += cb;
        }
        adv += r;
      }
      for (let bi = 1; bi <= pawnsB; bi++) {
        const sq0 = tmpB[bi];
        const r = PRE_R[sq0], f = PRE_F[sq0];
        if (pawnCntB[f + 2] > 1) { smg += 8; seg += 14; }
        if (pawnCntB[f + 1] === 0 && pawnCntB[f + 3] === 0) { smg += 10; seg += 16; }
        if (board[sq0 - 1] === 9 || board[sq0 + 1] === 9 || board[sq0 + 9] === 9 || board[sq0 + 11] === 9) {
          const cb = 3 + (7 - r) * 2;
          smg -= cb; seg -= cb;
        }
        adv -= (7 - r);
      }
      let cw = PH.WCNT[pslot], cb = PH.BCNT[pslot], mw = PH.WMIN[pslot], mb = PH.BMAX[pslot];
      if (!cw) {
        cw = new Int32Array(13); cb = new Int32Array(13);
        mw = new Int32Array(13); mb = new Int32Array(13);
        PH.WCNT[pslot] = cw; PH.BCNT[pslot] = cb; PH.WMIN[pslot] = mw; PH.BMAX[pslot] = mb;
      }
      for (let i = 1; i <= 12; i++) {
        cw[i] = pawnCntW[i]; cb[i] = pawnCntB[i]; mw[i] = minW[i]; mb[i] = maxB[i];
      }
      PH.KEY[pslot] = PH.h2;
      PH.PAWNS[pslot] = pawns; PH.PW[pslot] = pawnsW; PH.PB[pslot] = pawnsB;
      PH.WC0[pslot] = wPC0; PH.WC1[pslot] = wPC1; PH.BC0[pslot] = bPC0; PH.BC1[pslot] = bPC1;
      PH.SMG[pslot] = smg; PH.SEG[pslot] = seg; PH.ADV[pslot] = adv;
      dmg += smg * style.struct + adv * style.advance;
      deg += seg * style.struct;
    }

    // Pass 2: pieces & dynamic passed pawns
    for (let c = 1; c <= 2; c++) {
      const plist = PLS[c];
      const pnum = PLNUM[c];
      for (let li = 1; li <= pnum; li++) {
        const sq = plist[li];
        const r = PRE_R[sq], f = PRE_F[sq];
        const p = board[sq];
        if (p !== 0) {
          const t = PTYPE[p];
          if (t >= 2 && t <= 5) {
            if (p < 9) {
              if (board[sq + 9] === 9 || board[sq + 11] === 9) {
                dmg -= THREAT[t]; deg -= THREAT[t];
              }
            } else if (board[sq - 9] === 1 || board[sq - 11] === 1) {
              dmg += THREAT[t]; deg += THREAT[t];
            }
          }
          if (p < 9) {
            if (t === 1) {
              const passed = maxB[f + 1] <= r && maxB[f + 2] <= r && maxB[f + 3] <= r;
              if (passed) {
                let b = PASSED_BONUS[r + 1] * style.passed;
                if (board[sq + 10] !== 0) b *= 0.5;
                dmg += Math.floor(b / 2);
                deg += b;
                if (r >= 2) {
                  const ps = 92 + f;
                  deg += (kdist(kingSq2, ps) - kdist(kingSq1, ps)) * (r - 1) * 2;
                }
              }
            } else if (t === 2) {
              wMinor++;
              let cnt = 0, zh = 0;
              for (let i = 0; i < 8; i++) {
                const s = sq + KN[i];
                const tp = board[s];
                if (tp === 0 || (tp !== 16 && PCOL[tp] === 2)) {
                  cnt++;
                  if (zoneB[s] === stamp) zh++;
                }
              }
              const b = (cnt - 4) * MOB_N * mobMul;
              dmg += b; deg += b;
              if (r >= 3 && r <= 5 && (board[sq - 9] === 1 || board[sq - 11] === 1) && maxB[f + 1] <= r && maxB[f + 3] <= r) {
                dmg += 20 * style.struct;
                deg += 10 * style.struct;
              }
              if (zh > 0) { atkUnitsW += ATK_UNIT[2]; atkCntW++; }
            } else if (t === 3 || t === 4 || t === 5) {
              let cnt = 0, zh = 0;
              if (t !== 4) {
                for (let i = 0; i < 4; i++) {
                  const d = BDIR[i];
                  let s = sq + d;
                  let tp = board[s];
                  while (tp === 0) {
                    cnt++;
                    if (zoneB[s] === stamp) zh++;
                    s += d; tp = board[s];
                  }
                  if (tp !== 16 && PCOL[tp] === 2) {
                    cnt++;
                    if (zoneB[s] === stamp) zh++;
                  }
                }
              }
              if (t !== 3) {
                for (let i = 0; i < 4; i++) {
                  const d = RDIR[i];
                  let s = sq + d;
                  let tp = board[s];
                  while (tp === 0) {
                    cnt++;
                    if (zoneB[s] === stamp) zh++;
                    s += d; tp = board[s];
                  }
                  if (tp !== 16 && PCOL[tp] === 2) {
                    cnt++;
                    if (zoneB[s] === stamp) zh++;
                  }
                }
              }
              if (t === 3) {
                wBishops++; wMinor++;
                wBishopCol = PRE_ODD[sq];
                const same = wBishopCol === 0 ? wPC0 : wPC1;
                let b = (cnt - 6) * MOB_B * mobMul;
                if (same > 3) b -= (same - 3) * 3 * style.struct;
                if (r >= 3 && r <= 5 && (board[sq - 9] === 1 || board[sq - 11] === 1) && maxB[f + 1] <= r && maxB[f + 3] <= r) {
                  dmg += 12 * style.struct;
                  deg += 8 * style.struct;
                }
                dmg += b; deg += b;
              } else if (t === 4) {
                wHeavy++;
                dmg += (cnt - 6) * MOB_R * mobMul;
                deg += (cnt - 6) * 2 * MOB_R * mobMul;
                if (pawnCntW[f + 2] === 0) {
                  if (pawnCntB[f + 2] === 0) { dmg += 22; deg += 12; }
                  else { dmg += 10; deg += 8; }
                }
                if (wRookF1 === f && pawnCntW[f + 2] === 0) {
                  const rb = pawnCntB[f + 2] === 0 ? 16 : 10;
                  dmg += rb; deg += rb + 4;
                } else if (wRookF1 === -1) {
                  wRookF1 = f;
                }
                if (pawnCntW[f + 2] > 0 && minW[f + 2] > r && maxB[f + 1] <= minW[f + 2] && maxB[f + 2] <= minW[f + 2] && maxB[f + 3] <= minW[f + 2]) {
                  dmg += 12; deg += 22;
                }
                if (r === 6) { dmg += 14; deg += 22; }
              } else {
                wHeavy++;
                const b = (cnt - 13) * MOB_Q * mobMul;
                dmg += b; deg += b;
              }
              if (zh > 0) { atkUnitsW += ATK_UNIT[t]; atkCntW++; }
            }
          } else {
            if (t === 1) {
              const passed = minW[f + 1] >= r && minW[f + 2] >= r && minW[f + 3] >= r;
              if (passed) {
                let b = PASSED_BONUS[8 - r] * style.passed;
                if (board[sq - 10] !== 0) b *= 0.5;
                dmg -= Math.floor(b / 2);
                deg -= b;
                if (r <= 5) {
                  const ps = 22 + f;
                  deg -= (kdist(kingSq1, ps) - kdist(kingSq2, ps)) * (6 - r) * 2;
                }
              }
            } else if (t === 2) {
              bMinor++;
              let cnt = 0, zh = 0;
              for (let i = 0; i < 8; i++) {
                const s = sq + KN[i];
                const tp = board[s];
                if (tp === 0 || (tp !== 16 && PCOL[tp] === 1)) {
                  cnt++;
                  if (zoneW[s] === stamp) zh++;
                }
              }
              const b = (cnt - 4) * MOB_N * mobMul;
              dmg -= b; deg -= b;
              if (r >= 2 && r <= 4 && (board[sq + 9] === 9 || board[sq + 11] === 9) && minW[f + 1] >= r && minW[f + 3] >= r) {
                dmg -= 20 * style.struct;
                deg -= 10 * style.struct;
              }
              if (zh > 0) { atkUnitsB += ATK_UNIT[2]; atkCntB++; }
            } else if (t === 3 || t === 4 || t === 5) {
              let cnt = 0, zh = 0;
              if (t !== 4) {
                for (let i = 0; i < 4; i++) {
                  const d = BDIR[i];
                  let s = sq + d;
                  let tp = board[s];
                  while (tp === 0) {
                    cnt++;
                    if (zoneW[s] === stamp) zh++;
                    s += d; tp = board[s];
                  }
                  if (tp !== 16 && PCOL[tp] === 1) {
                    cnt++;
                    if (zoneW[s] === stamp) zh++;
                  }
                }
              }
              if (t !== 3) {
                for (let i = 0; i < 4; i++) {
                  const d = RDIR[i];
                  let s = sq + d;
                  let tp = board[s];
                  while (tp === 0) {
                    cnt++;
                    if (zoneW[s] === stamp) zh++;
                    s += d; tp = board[s];
                  }
                  if (tp !== 16 && PCOL[tp] === 1) {
                    cnt++;
                    if (zoneW[s] === stamp) zh++;
                  }
                }
              }
              if (t === 3) {
                bBishops++; bMinor++;
                bBishopCol = PRE_ODD[sq];
                const same = bBishopCol === 0 ? bPC0 : bPC1;
                let b = (cnt - 6) * MOB_B * mobMul;
                if (same > 3) b -= (same - 3) * 3 * style.struct;
                if (r >= 2 && r <= 4 && (board[sq + 9] === 9 || board[sq + 11] === 9) && minW[f + 1] >= r && minW[f + 3] >= r) {
                  dmg -= 12 * style.struct;
                  deg -= 8 * style.struct;
                }
                dmg -= b; deg -= b;
              } else if (t === 4) {
                bHeavy++;
                dmg -= (cnt - 6) * MOB_R * mobMul;
                deg -= (cnt - 6) * 2 * MOB_R * mobMul;
                if (pawnCntB[f + 2] === 0) {
                  if (pawnCntW[f + 2] === 0) { dmg -= 22; deg -= 12; }
                  else { dmg -= 10; deg -= 8; }
                }
                if (bRookF1 === f && pawnCntB[f + 2] === 0) {
                  const rb = pawnCntW[f + 2] === 0 ? 16 : 10;
                  dmg -= rb; deg -= rb + 4;
                } else if (bRookF1 === -1) {
                  bRookF1 = f;
                }
                if (pawnCntB[f + 2] > 0 && maxB[f + 2] < r && minW[f + 1] >= maxB[f + 2] && minW[f + 2] >= maxB[f + 2] && minW[f + 3] >= maxB[f + 2]) {
                  dmg -= 12; deg -= 22;
                }
                if (r === 1) { dmg -= 14; deg -= 22; }
              } else {
                bHeavy++;
                const b = (cnt - 13) * MOB_Q * mobMul;
                dmg -= b; deg -= b;
              }
              if (zh > 0) { atkUnitsB += ATK_UNIT[t]; atkCntB++; }
            }
          }
        }
      }
    }

    // Insufficient material -> dead draw
    if (pawns === 0 && wHeavy === 0 && bHeavy === 0 && wMinor <= 1 && bMinor <= 1) {
      return null;
    }

    // Trapped edge bishops (a7/h7 blocked by b6/g6, a2/h2 blocked by b3/g3)
    if (board[82] === 3 && board[73] === 9 && board[84] === 9) { dmg -= 85; deg -= 75; }
    if (board[89] === 3 && board[78] === 9 && board[87] === 9) { dmg -= 85; deg -= 75; }
    if (board[32] === 11 && board[43] === 1 && board[34] === 1) { dmg += 85; deg += 75; }
    if (board[39] === 11 && board[48] === 1 && board[37] === 1) { dmg += 85; deg += 75; }

    // Central space control (O(1))
    if (board[54] === 1 || board[64] === 1) dmg += 10;
    if (board[55] === 1 || board[65] === 1) dmg += 10;
    if (board[74] === 9 || board[64] === 9) dmg -= 10;
    if (board[75] === 9 || board[65] === 9) dmg -= 10;

    // Development & early queen discipline
    const devW = (board[23] === 2 ? 1 : 0) + (board[28] === 2 ? 1 : 0) + (board[24] === 3 ? 1 : 0) + (board[27] === 3 ? 1 : 0);
    const devB = (board[93] === 10 ? 1 : 0) + (board[98] === 10 ? 1 : 0) + (board[94] === 11 ? 1 : 0) + (board[97] === 11 ? 1 : 0);
    dmg -= (devW - devB) * 10 * style.dev;
    if (qsq1 !== 25 && qsq1 !== 0 && devW >= 2) dmg -= 16;
    if (qsq2 !== 95 && qsq2 !== 0 && devB >= 2) dmg += 16;
    if (qsq2 !== 0 && (kingSq1 === 25 || kingSq1 === 26) && (castle & 3) === 0) dmg -= 18;
    if (qsq1 !== 0 && (kingSq2 === 95 || kingSq2 === 96) && (castle & 12) === 0) dmg += 18;

    // Exposed enemy king in middlegame (Alien Gambit / Fried Liver / King Hunt bonus)
    if (phase >= 10) {
      const bkR = PRE_R[kingSq2], bkF = PRE_F[kingSq2];
      if (bkR <= 6 && bkR >= 4 && bkF >= 3 && bkF <= 6 && (castle & 12) === 0) {
        let compW = 36 + (6 - bkR) * 14;
        if (board[54] === 3 || board[43] === 3 || board[63] === 3) compW += 16; // c4/b3/b5 bishop eye on f7/e6
        if (qsq1 !== 0) compW += 12;
        dmg += compW * (rootSide === 1 ? style.atkFor : style.atkAgainst);
      }
      const wkR = PRE_R[kingSq1], wkF = PRE_F[kingSq1];
      if (wkR >= 1 && wkR <= 3 && wkF >= 3 && wkF <= 6 && (castle & 3) === 0) {
        let compB = 36 + (wkR - 1) * 14;
        if (board[64] === 11 || board[73] === 11 || board[53] === 11) compB += 16;
        if (qsq2 !== 0) compB += 12;
        dmg -= compB * (rootSide === 2 ? style.atkFor : style.atkAgainst);
      }
    }

    // Mop-up & edge driving when materially winning
    if (pawnsB === 0 && bHeavy === 0 && bMinor === 0 && (wHeavy * 5 + wMinor * 3) >= 5) {
      const bonus = 14 * centerDist(kingSq2) + 7 * (7 - kdist(kingSq1, kingSq2));
      dmg += bonus; deg += bonus;
    } else if (pawnsW === 0 && wHeavy === 0 && wMinor === 0 && (bHeavy * 5 + bMinor * 3) >= 5) {
      const bonus = 14 * centerDist(kingSq1) + 7 * (7 - kdist(kingSq1, kingSq2));
      dmg -= bonus; deg -= bonus;
    }

    let scale = 1;
    if (wBishops === 1 && bBishops === 1 && wMinor === 1 && bMinor === 1 && wHeavy === 0 && bHeavy === 0 && wBishopCol !== bBishopCol) {
      scale = 0.52;
    }
    const centerPawns = pawnCntW[5] + pawnCntW[6] + pawnCntB[5] + pawnCntB[6];
    const bpBonus = Math.max(0, 6 - centerPawns) * 3;
    if (wBishops >= 2) { dmg += 30 + bpBonus; deg += 52 + bpBonus; }
    if (bBishops >= 2) { dmg -= 30 + bpBonus; deg -= 52 + bpBonus; }

    // King attack zone danger + pawn shield breach against castled king
    const factorOnBlack = rootSide === 1 ? style.atkFor : style.atkAgainst;
    const factorOnWhite = rootSide === 2 ? style.atkFor : style.atkAgainst;

    let ks = kingSq1, kr = PRE_R[ks];
    let missingW = 0;
    if (kr <= 2) {
      let sh = 0;
      const hasOppQ = qsq2 !== 0 && phase >= 10;
      for (let d = -1; d <= 1; d++) {
        const s1 = ks + 10 + d, s2 = ks + 20 + d;
        if (board[s1] !== 16) {
          if (board[s1] === 1) sh += 12;
          else if (board[s2] === 1) sh += 6;
          else { sh -= hasOppQ ? 24 : 14; missingW++; }
          const fi = PRE_F[s1];
          if (pawnCntW[fi + 2] === 0 && pawnCntB[fi + 2] === 0) sh -= hasOppQ ? 18 : 13;
          if (pawnCntB[fi + 2] > 0 && maxB[fi + 2] <= 3) sh -= (4 - maxB[fi + 2]) * 6;
        }
      }
      dmg += sh * (rootSide === 1 ? style.shield : 1.0);
    }

    ks = kingSq2; kr = PRE_R[ks];
    let missingB = 0;
    if (kr >= 5) {
      let sh = 0;
      const hasOppQ = qsq1 !== 0 && phase >= 10;
      for (let d = -1; d <= 1; d++) {
        const s1 = ks - 10 + d, s2 = ks - 20 + d;
        if (board[s1] !== 16) {
          if (board[s1] === 9) sh += 12;
          else if (board[s2] === 9) sh += 6;
          else { sh -= hasOppQ ? 24 : 14; missingB++; }
          const fi = PRE_F[s1];
          if (pawnCntW[fi + 2] === 0 && pawnCntB[fi + 2] === 0) sh -= hasOppQ ? 18 : 13;
          if (pawnCntW[fi + 2] > 0 && minW[fi + 2] >= 4) sh -= (minW[fi + 2] - 3) * 6;
        }
      }
      dmg -= sh * (rootSide === 2 ? style.shield : 1.0);
    }

    if (atkCntW >= 2) {
      let danger = Math.floor((atkUnitsW * (atkUnitsW + 2 * atkCntW)) / 3) * attackBoost;
      if (qsq1 !== 0 && missingB > 0) danger += missingB * (atkUnitsW * 16 + 52);
      if (danger > 600) danger = 600;
      dmg += danger * factorOnBlack;
    }
    if (atkCntB >= 2) {
      let danger = Math.floor((atkUnitsB * (atkUnitsB + 2 * atkCntB)) / 3) * attackBoost;
      if (qsq2 !== 0 && missingW > 0) danger += missingW * (atkUnitsB * 16 + 52);
      if (danger > 600) danger = 600;
      dmg -= danger * factorOnWhite;
    }

    return [dmg, deg, scale];
  }

  const EV_SIZE = 131072;
  const evKey = new Uint32Array(EV_SIZE);
  const evMg = new Float64Array(EV_SIZE);
  const evEg = new Float64Array(EV_SIZE);
  const evSc = new Float64Array(EV_SIZE).fill(1);
  const evStamp = new Int32Array(EV_SIZE);
  const evDead = new Uint8Array(EV_SIZE);
  let evGen = 1;

  function whiteTotal(dmg, deg, scale) {
    let ph = phase;
    if (ph > 24) ph = 24;
    let total = Math.floor(((mgS + dmg) * ph + (egS + deg) * (24 - ph)) / 24);
    if (scale !== 1) total = Math.floor(total * scale);
    if (total > 150 || total < -150) {
      const bonus = (24 - ph) * 1.5 * style.simplify;
      total = total > 0 ? total + bonus : total - bonus;
    }
    return Math.floor(total);
  }

  function evaluate(alpha, beta) {
    let ph = phase;
    if (ph > 24) ph = 24;
    const base = Math.floor((mgS * ph + egS * (24 - ph)) / 24);
    const sc = side === 1 ? base : -base;
    if (sc - LAZY >= beta || sc + LAZY <= alpha) return sc;

    const slot = h1 & (EV_SIZE - 1);
    let dmg, deg, scale;
    if (evStamp[slot] === evGen && evKey[slot] === h2) {
      if (evDead[slot]) return 0;
      dmg = evMg[slot]; deg = evEg[slot]; scale = evSc[slot];
    } else {
      const res = dynamicTerms();
      evStamp[slot] = evGen;
      evKey[slot] = h2;
      if (!res) {
        evDead[slot] = 1;
        return 0;
      }
      evDead[slot] = 0;
      dmg = res[0]; deg = res[1]; scale = res[2];
      evMg[slot] = dmg; evEg[slot] = deg; evSc[slot] = scale;
    }
    const total = whiteTotal(dmg, deg, scale);
    return side === 1 ? total + 10 : -total + 10;
  }

  // --------------------------------------------------------------------------
  // Search State & TT (512K entries)
  // --------------------------------------------------------------------------
  const TT_SIZE = 524288;
  const ttKey = new Uint32Array(TT_SIZE);
  const ttMove = new Int32Array(TT_SIZE);
  const ttScore = new Int32Array(TT_SIZE);
  const ttDepth = new Int16Array(TT_SIZE).fill(-1);
  const ttFlag = new Uint8Array(TT_SIZE);
  const ttGen = new Uint32Array(TT_SIZE);
  let ttGeneration = 1;

  const MV = Array.from({ length: MAXPLY + 32 }, () => new Int32Array(256));
  const MSC = Array.from({ length: MAXPLY + 4 }, () => new Int32Array(256));
  const QUIETS = Array.from({ length: MAXPLY + 4 }, () => new Int32Array(256));
  const PSEUDO_ROOT = new Int32Array(256);
  const PV = Array.from({ length: MAXPLY + 4 }, () => new Int32Array(MAXPLY + 4));
  const PVLEN = new Int32Array(MAXPLY + 4);
  const KILLER1 = new Int32Array(MAXPLY + 4);
  const KILLER2 = new Int32Array(MAXPLY + 4);
  const HISTORY = new Int32Array(32768);
  const COUNTER = new Int32Array(2048);
  const MOVEAT = new Int32Array(MAXPLY + 4);
  const PIECEAT = new Int32Array(MAXPLY + 4);
  const SEVAL = new Int32Array(MAXPLY + 5).fill(-INF);

  const T = {
    LMR_DIV: 1.98, LMR_BASE: 0.72, RFP: 78, RFP_DEPTH: 8,
    FUT_BASE: 88, FUT_STEP: 78, FUT_DEPTH: 4, LMP_BASE: 3, LMP_DEPTH: 4,
    NMP_BASE: 3, NMP_DIV: 3, NMP_MIN: 2, ASP: 18, SEE_PRUNE: 80, DELTA: 200,
  };
  const FEAT = {
    qchecks: false, razor: true, improving: true, singular: true,
    lmrhist: true, notimprovingLMR: true, sacsafe: true, matethreat: true, queenthreat: true,
  };
  Claude1.FEAT = FEAT;

  const LMR = Array.from({ length: 65 }, () => new Int32Array(65));
  function rebuildLmr() {
    for (let d = 1; d <= 64; d++) {
      for (let m = 1; m <= 64; m++) {
        LMR[d][m] = Math.floor(T.LMR_BASE + (Math.log(d) * Math.log(m)) / T.LMR_DIV);
      }
    }
  }
  rebuildLmr();

  Claude1.tune = function (p = {}) {
    if (p.lmrDiv != null) T.LMR_DIV = p.lmrDiv;
    if (p.lmrBase != null) T.LMR_BASE = p.lmrBase;
    if (p.rfp != null) T.RFP = p.rfp;
    if (p.rfpDepth != null) T.RFP_DEPTH = p.rfpDepth;
    if (p.futBase != null) T.FUT_BASE = p.futBase;
    if (p.futStep != null) T.FUT_STEP = p.futStep;
    if (p.futDepth != null) T.FUT_DEPTH = p.futDepth;
    if (p.lmpBase != null) T.LMP_BASE = p.lmpBase;
    if (p.lmpDepth != null) T.LMP_DEPTH = p.lmpDepth;
    if (p.nmpBase != null) T.NMP_BASE = p.nmpBase;
    if (p.nmpDiv != null) T.NMP_DIV = p.nmpDiv;
    if (p.nmpMin != null) T.NMP_MIN = p.nmpMin;
    if (p.asp != null) T.ASP = p.asp;
    if (p.seePrune != null) T.SEE_PRUNE = p.seePrune;
    if (p.delta != null) T.DELTA = p.delta;
    rebuildLmr();
  };

  let nodes = 0;
  let stopFlag = false;
  let deadline = 0;
  let checkMask = 2047;
  let cancelFn = null;
  let searchStart = 0;
  let selDepth = 0;
  let lastBeat = 0;

  function checkLimits() {
    const now = getClockSec();
    lastBeat = now;
    if (now >= deadline) {
      stopFlag = true;
      return;
    }
    if (cancelFn && cancelFn()) {
      stopFlag = true;
    }
  }

  function drawValue() {
    return side === rootSide ? drawBase : -drawBase;
  }

  function isRepetition() {
    let limit = sp - half;
    if (limit < 1) limit = 1;
    let i = sp - 2;
    while (i >= limit) {
      if (posH1[i] === h1 && posH2[i] === h2) return true;
      i -= 2;
    }
    return false;
  }

  function scoreMoves(list, scores, n, ttm, ply, cm) {
    const k1 = KILLER1[ply], k2 = KILLER2[ply];
    const hbase = side === 1 ? 0 : 16384;
    for (let i = 1; i <= n; i++) {
      const m = list[i];
      const from = m & 127;
      const to = (m >> 7) & 127;
      const promo = (m >> 14) & 7;
      const flag = m >>> 17;
      let sc;
      if (m === ttm) {
        sc = 10000000;
      } else {
        const victim = board[to];
        if (victim !== 0 || flag === 2) {
          const vt = flag === 2 ? 1 : PTYPE[victim];
          const at = PTYPE[board[from]];
          if (vt >= at) {
            sc = 2000000 + vt * 16 - at;
          } else {
            const s = see(m);
            sc = s >= 0 ? 2000000 + vt * 16 - at : -1000000 + s;
          }
          if (promo === 5) sc += 500000;
        } else if (promo !== 0) {
          sc = promo === 5 ? 1900000 : -500000;
        } else if (m === k1) {
          sc = 1500000;
        } else if (m === k2) {
          sc = 1400000;
        } else if (m === cm) {
          sc = 1300000;
        } else {
          sc = HISTORY[hbase + from * 128 + to];
          if (flag >= 3) sc += 300;
        }
      }
      scores[i] = sc;
    }
  }

  function pickMove(list, scores, n, i) {
    let best = i;
    let bs = scores[i];
    for (let j = i + 1; j <= n; j++) {
      if (scores[j] > bs) {
        bs = scores[j];
        best = j;
      }
    }
    if (best !== i) {
      const lm = list[i]; list[i] = list[best]; list[best] = lm;
      const ls = scores[i]; scores[i] = scores[best]; scores[best] = ls;
    }
    return list[i];
  }

  const VALUE_PIECE = [0, 100, 320, 330, 500, 900, 0];

  function evalFast() {
    let ph = phase;
    if (ph > 24) ph = 24;
    const base = Math.floor((mgS * ph + egS * (24 - ph)) / 24);
    return side === 1 ? base + 10 : -base + 10;
  }

  function ttStoreScore(score, ply) {
    if (score > MATE_BOUND) return score + ply;
    if (score < -MATE_BOUND) return score - ply;
    return score;
  }

  function ttLoadScore(score, ply) {
    if (score > MATE_BOUND) return score - ply;
    if (score < -MATE_BOUND) return score + ply;
    return score;
  }

  function givesCheckAfter(from, to, flag, us) {
    const ek = us === 1 ? kingSq2 : kingSq1;
    if (flag >= 2) return isAttacked(ek, us);
    const pt = PTYPE[board[to]];
    if (pt === 1) {
      if (us === 1) {
        if (to + 9 === ek || to + 11 === ek) return true;
      } else if (to - 9 === ek || to - 11 === ek) {
        return true;
      }
    } else if (pt === 2) {
      const d = ek - to;
      if (d === 21 || d === 19 || d === 12 || d === 8 || d === -8 || d === -12 || d === -19 || d === -21) return true;
    }
    const own = us === 1 ? 0 : 8;
    const bishop = own + 3, rook = own + 4, queen = own + 5;
    const row = RAYDIR[ek];
    let step = row[to];
    if (step !== 0) {
      let sq = ek + step;
      let q = board[sq];
      while (q === 0) { sq += step; q = board[sq]; }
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
      while (q === 0) { sq += step; q = board[sq]; }
      if (step === 1 || step === -1 || step === 10 || step === -10) {
        if (q === rook || q === queen) return true;
      } else if (q === bishop || q === queen) {
        return true;
      }
    }
    return false;
  }

  // --------------------------------------------------------------------------
  // Quiescence search
  // --------------------------------------------------------------------------
  function qsearch(alpha, beta, ply, chk, qd) {
    nodes++;
    if ((nodes & checkMask) === 0) checkLimits();
    if (stopFlag) return 0;
    if (ply >= MAXPLY) return evaluate(alpha, beta);
    if (half >= 100 || isRepetition()) return drawValue();

    const idx = h1 & (TT_SIZE - 1);
    let ttm = 0;
    if (ttKey[idx] === h2 && ttDepth[idx] >= 0) {
      const fl = ttFlag[idx];
      const sc = ttLoadScore(ttScore[idx], ply);
      if (fl === 1 || (fl === 2 && sc >= beta) || (fl === 3 && sc <= alpha)) return sc;
      ttm = ttMove[idx];
    }

    const incheck = chk == null ? inCheck() : chk;
    const origAlpha = alpha;
    let stand = -INF;
    if (!incheck) {
      stand = evaluate(alpha, beta);
      if (stand >= beta) return stand;
      if (stand > alpha) alpha = stand;
    }

    const list = MV[ply], scores = MSC[ply];
    const n = generate(list, !incheck);
    for (let i = 1; i <= n; i++) {
      const m = list[i];
      const from = m & 127;
      const to = (m >> 7) & 127;
      const promo = (m >> 14) & 7;
      const flag = m >>> 17;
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
    for (let i = 1; i <= n; i++) {
      const m = pickMove(list, scores, n, i);
      const from = m & 127;
      const to = (m >> 7) & 127;
      const promo = (m >> 14) & 7;
      const flag = m >>> 17;
      let skipMove = false;
      if (!incheck) {
        const victim = board[to];
        let gain = 0;
        if (victim !== 0) gain = VALUE_PIECE[PTYPE[victim]];
        else if (flag === 2) gain = 100;
        if (promo === 5) gain += 800;
        let nearKing = false;
        if (FEAT.sacsafe && qd <= 1) {
          const eks = side === 1 ? kingSq2 : kingSq1;
          nearKing = kdist(to, eks) <= 2;
        }
        if (stand + gain + T.DELTA <= alpha && promo === 0 && !nearKing) skipMove = true;
        else if (victim !== 0 && PTYPE[victim] < PTYPE[board[from]] && see(m) < 0 && !nearKing) skipMove = true;
      }
      if (!skipMove && makeMove(m, incheck)) {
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
              if (ttKey[idx] !== h2 || ttDepth[idx] <= 0) {
                ttKey[idx] = h2; ttMove[idx] = m; ttScore[idx] = ttStoreScore(score, ply);
                ttDepth[idx] = 0; ttFlag[idx] = 2; ttGen[idx] = ttGeneration;
              }
              return score;
            }
          }
        }
      }
    }
    if (incheck && legal === 0) return -(MATE - ply);

    if (FEAT.qchecks && qd === 0 && !incheck && best < beta && stand + 280 >= alpha && ply < MAXPLY - 4) {
      const ek = side === 1 ? kingSq2 : kingSq1;
      const ekRow = RAYDIR[ek];
      const n2 = generate(list, false);
      for (let i = 1; i <= n2; i++) {
        const m = list[i];
        const qfrom = m & 127;
        const to = (m >> 7) & 127;
        const promo = (m >> 14) & 7;
        const flag = m >>> 17;
        if (board[to] === 0 && promo === 0 && flag !== 2) {
          const pt = PTYPE[board[qfrom]];
          let mayCheck = ekRow[to] !== 0 || ekRow[qfrom] !== 0;
          if (!mayCheck) {
            if (pt === 2) {
              const d = ek - to;
              mayCheck = d === 21 || d === 19 || d === 12 || d === 8 || d === -8 || d === -12 || d === -19 || d === -21;
            } else if (pt === 1) {
              mayCheck = side === 1 ? (to + 9 === ek || to + 11 === ek) : (to - 9 === ek || to - 11 === ek);
            } else if (flag >= 3) {
              mayCheck = true;
            }
          }
          if (mayCheck && see(m) >= 0 && makeMove(m, false)) {
            if (givesCheckAfter(qfrom, to, flag, 3 - side)) {
              const score = -qsearch(-beta, -alpha, ply + 1, true, 1);
              unmakeMove(m);
              if (stopFlag) return 0;
              if (score > best) {
                best = score;
                bestMove = m;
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

    if (ttKey[idx] !== h2 || ttDepth[idx] <= 0) {
      ttKey[idx] = h2;
      ttMove[idx] = bestMove;
      ttScore[idx] = ttStoreScore(best, ply);
      ttDepth[idx] = 0;
      ttFlag[idx] = best > origAlpha ? 1 : 3;
      ttGen[idx] = ttGeneration;
    }
    return best;
  }

  // --------------------------------------------------------------------------
  // Main search
  // --------------------------------------------------------------------------
  function search(depth, alpha, beta, ply, isPV, canNull, chk, excl) {
    PVLEN[ply] = 0;
    if (depth <= 0) return qsearch(alpha, beta, ply, chk, 0);
    nodes++;
    if ((nodes & checkMask) === 0) checkLimits();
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

    const incheck = chk == null ? inCheck() : chk;
    if (incheck && ply < 48) depth++;

    if (FEAT.queenthreat && !incheck && ply < 48 && !excl) {
      const qs = side === 1 ? qsq1 : qsq2;
      if (qs !== 0 && board[qs] === (side === 1 ? 5 : 13)) {
        const attacker = leastAttacker(qs, 3 - side);
        if (attacker !== 0 && PTYPE[board[attacker]] < 5) depth++;
      }
    }

    const idx = h1 & (TT_SIZE - 1);
    let ttm = 0, tthit = false, ttscore = 0, ttdepth = -1, ttflag = 0;
    if (ttKey[idx] === h2 && ttDepth[idx] >= 0) {
      tthit = true;
      ttm = ttMove[idx];
      ttscore = ttLoadScore(ttScore[idx], ply);
      ttdepth = ttDepth[idx];
      ttflag = ttFlag[idx];
      if (ttdepth >= depth && !isPV && !excl) {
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
    const improving = FEAT.improving && !incheck && ply >= 2 && SEVAL[ply - 2] !== -INF && staticEval > SEVAL[ply - 2];

    if (!isPV && !incheck && !excl) {
      if (FEAT.razor && depth <= 2 && staticEval + 260 + 120 * (depth - 1) <= alpha) {
        const q = qsearch(alpha, beta, ply, false, 0);
        if (q <= alpha) return q;
      }
      const rfpMargin = (improving ? T.RFP - 15 : T.RFP) * depth;
      if (depth <= T.RFP_DEPTH && staticEval - rfpMargin >= beta && staticEval < MATE_BOUND) {
        return staticEval - rfpMargin;
      }
      if (canNull && depth >= T.NMP_MIN && staticEval >= beta && (side === 1 ? npm1 : npm2) > 0) {
        const R = T.NMP_BASE + Math.floor(depth / T.NMP_DIV) + (staticEval - beta > 200 ? 1 : 0);
        MOVEAT[ply] = 0; PIECEAT[ply] = 0;
        makeNull();
        let score = -search(depth - 1 - R, -beta, -beta + 1, ply + 1, false, false, false, 0);
        unmakeNull();
        if (stopFlag) return 0;
        if (score >= beta) {
          if (score > MATE_BOUND) score = beta;
          return score;
        }
        if (FEAT.matethreat && score < -MATE_BOUND) depth++;
      }
      if (depth >= 5 && Math.abs(beta) < MATE_BOUND && staticEval + 120 >= beta + 220) {
        const pcBeta = beta + 220;
        const pcList = MV[ply], pcScores = MSC[ply];
        const pcN = generate(pcList, true);
        scoreMoves(pcList, pcScores, pcN, 0, ply, 0);
        for (let pci = 1; pci <= pcN; pci++) {
          const pcm = pickMove(pcList, pcScores, pcN, pci);
          if (see(pcm) >= 0 && makeMove(pcm, false)) {
            const pcScore = -search(depth - 4, -pcBeta, -pcBeta + 1, ply + 1, false, true, givesCheckAfter(pcm & 127, (pcm >> 7) & 127, pcm >>> 17, 3 - side), 0);
            unmakeMove(pcm);
            if (stopFlag) return 0;
            if (pcScore >= pcBeta) return pcScore;
          }
        }
      }
    }

    if (depth >= 4 && ttm === 0 && !incheck) depth--;

    let cmIdx = 0, cm = 0;
    if (ply >= 1 && PIECEAT[ply - 1] !== 0) {
      cmIdx = PIECEAT[ply - 1] * 128 + ((MOVEAT[ply - 1] >> 7) & 127);
      cm = COUNTER[cmIdx];
    }

    let singular = false;
    if (FEAT.singular && !excl && depth >= 8 && ttm !== 0 && tthit && ttdepth >= depth - 3 && ttflag !== 3 && Math.abs(ttscore) < MATE_BOUND && !rootNode) {
      const sBeta = ttscore - 2 * depth;
      const sc = search(Math.floor((depth - 1) / 2), sBeta - 1, sBeta, ply, false, false, incheck, ttm);
      if (stopFlag) return 0;
      if (sc < sBeta) singular = true;
    }

    const list = MV[ply], scores = MSC[ply];
    const n = generate(list, false);
    scoreMoves(list, scores, n, ttm, ply, cm);

    const origAlpha = alpha;
    let bestScore = -INF;
    let bestMove = 0;
    let legal = 0;
    let quietsTried = 0;
    const quiets = QUIETS[ply];
    const enemyKingSq = side === 1 ? kingSq2 : kingSq1;
    const prevMoveTo = ply >= 1 ? ((MOVEAT[ply - 1] >> 7) & 127) : 0;

    for (let i = 1; i <= n; i++) {
      const m = pickMove(list, scores, n, i);
      const from = m & 127;
      const to = (m >> 7) & 127;
      const promo = (m >> 14) & 7;
      const flag = m >>> 17;
      const capturedBefore = board[to];
      const isCapture = capturedBefore !== 0 || flag === 2;
      const isQuiet = !isCapture && promo === 0;
      const onEnemyKing = FEAT.sacsafe && kdist(to, enemyKingSq) <= 1;

      const pruneCapture = legal > 0 && !isPV && !incheck && depth <= 3 && !onEnemyKing &&
        scores[i] < -900000 && scores[i] + 1000000 < -T.SEE_PRUNE * depth;

      if (m !== excl && !pruneCapture && makeMove(m, incheck)) {
        legal++;
        const givesCheck = givesCheckAfter(from, to, flag, 3 - side);
        let newDepth = depth - 1;
        if (singular && m === ttm) newDepth++;
        else if (isPV && isCapture && depth <= 8 && to === prevMoveTo && capturedBefore !== 0 && PTYPE[capturedBefore] >= 3) {
          newDepth++;
        }

        let skip = false;
        if (!isPV && !incheck && isQuiet && !givesCheck && bestScore > -MATE_BOUND) {
          if (depth <= T.LMP_DEPTH && legal > T.LMP_BASE + depth * depth + (improving ? Math.floor((depth * depth) / 2) : 0)) {
            skip = true;
          } else if (depth <= T.FUT_DEPTH && staticEval + T.FUT_BASE + T.FUT_STEP * depth <= alpha) {
            skip = true;
          } else if (depth <= 2 && HISTORY[(side === 1 ? 0 : 16384) + from * 128 + to] < -4200) {
            skip = true;
          }
        }

        if (skip) {
          unmakeMove(m);
        } else {
          MOVEAT[ply] = m;
          PIECEAT[ply] = board[to];
          let score;
          if (legal === 1) {
            score = -search(newDepth, -beta, -alpha, ply + 1, isPV, true, givesCheck, 0);
          } else {
            let reduction = 0;
            if (depth >= 3 && legal > 3 && isQuiet && !incheck && !givesCheck) {
              const dd = depth > 63 ? 63 : depth;
              const mm = legal > 63 ? 63 : legal;
              reduction = LMR[dd][mm];
              if (isPV) reduction--;
              if (m === KILLER1[ply] || m === KILLER2[ply] || m === cm) reduction--;
              if (FEAT.notimprovingLMR && !improving) reduction++;
              if (FEAT.lmrhist) {
                const hv = HISTORY[(side === 1 ? 0 : 16384) + from * 128 + to];
                if (hv > 5000) reduction--;
                else if (hv < -2800) reduction++;
              }
              if (reduction < 0) reduction = 0;
              if (reduction > newDepth - 1) reduction = newDepth - 1;
              if (reduction < 0) reduction = 0;
            } else if (depth >= 4 && legal > 4 && isCapture && scores[i] < -900000 && !onEnemyKing && !givesCheck && !isPV) {
              reduction = 1;
            }
            score = -search(newDepth - reduction, -alpha - 1, -alpha, ply + 1, false, true, givesCheck, 0);
            if (score > alpha && reduction > 0) {
              score = -search(newDepth, -alpha - 1, -alpha, ply + 1, false, true, givesCheck, 0);
            }
            if (score > alpha && score < beta && isPV) {
              score = -search(newDepth, -beta, -alpha, ply + 1, true, true, givesCheck, 0);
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
              pvn[1] = m;
              const child = PV[ply + 1];
              const cl = PVLEN[ply + 1];
              for (let j = 1; j <= cl; j++) pvn[j + 1] = child[j];
              PVLEN[ply] = cl + 1;
              if (score >= beta) {
                if (isQuiet) {
                  if (KILLER1[ply] !== m) {
                    KILLER2[ply] = KILLER1[ply];
                    KILLER1[ply] = m;
                  }
                  if (cmIdx !== 0) COUNTER[cmIdx] = m;
                  const hbase = side === 1 ? 0 : 16384;
                  const bonus = Math.min(480, (depth * depth * 5) >> 2);
                  const hi = hbase + from * 128 + to;
                  let v = HISTORY[hi];
                  v += bonus - ((v * bonus) >> 14);
                  HISTORY[hi] = v;
                  for (let j = 0; j < quietsTried; j++) {
                    const qm = quiets[j];
                    const qi = hbase + (qm & 127) * 128 + ((qm >> 7) & 127);
                    let qv = HISTORY[qi];
                    qv -= bonus + ((qv * bonus) >> 14);
                    HISTORY[qi] = qv;
                  }
                }
                break;
              }
            }
          }
        }
      }
    }

    if (legal === 0) {
      if (excl) return alpha;
      if (incheck) return -(MATE - ply);
      return drawValue();
    }
    if (bestScore === -INF) return staticEval !== -INF ? staticEval : 0;
    if (excl) return bestScore;

    const fl = bestScore >= beta ? 2 : (bestScore > origAlpha ? 1 : 3);
    if (ttdepth <= depth || ttKey[idx] !== h2 || ttGen[idx] !== ttGeneration) {
      ttKey[idx] = h2;
      ttMove[idx] = bestMove;
      ttScore[idx] = ttStoreScore(bestScore, ply);
      ttDepth[idx] = depth;
      ttFlag[idx] = fl;
      ttGen[idx] = ttGeneration;
    }
    return bestScore;
  }

  // --------------------------------------------------------------------------
  // Opening book lookup
  // --------------------------------------------------------------------------
  function tagSet(tags) {
    const set = Object.create(null);
    if (!tags) return set;
    for (const t of tags.split(",")) {
      if (t) set[t] = true;
    }
    return set;
  }

  function pickBookMove(rootMoves, styleNameIn, alienAlways, gambitsAnyStyle, openingPlan) {
    const { BOOK } = getBookData();
    const entry = BOOK[h1 + "_" + h2];
    if (!entry) return null;

    const legal = Object.create(null);
    for (let i = 0; i < rootMoves.length; i++) {
      legal[moveToUci(rootMoves[i])] = rootMoves[i];
    }
    const st = STYLE_PARAMS[styleNameIn] || STYLE_PARAMS.Normal;
    const plan = typeof openingPlan === "string" ? openingPlan : "";
    let bestMove = null, bestScore = -100, bestGambit = false, bestUci = null, bestAlien = false;
    let opportunity = null, oppWeight = -1;

    // Position-aware plan preferences
    const isStart = !!(legal.e2e4 && legal.d2d4 && legal.c2c4);
    const isAfterE4 = !!(legal.e7e5 && legal.c7c5 && legal.c7c6 && legal.e7e6);
    const isAfterD4 = !!(legal.d7d5 && legal.g8f6 && legal.e7e5);

    for (let i = 0; i < entry.length; i++) {
      const e = entry[i];
      const uci = e[0], weight = e[1], tagsStr = e[2], lineName = e[3];
      const m = legal[uci];
      if (m) {
        const tags = tagSet(tagsStr);
        let sc = weight * 2;
        if (tags[st.arch]) sc += 3;
        if (tags[styleNameIn]) sc += 5;
        if (styleNameIn === "Alien" && tags.Alien) sc += 10;
        if (tags.Alien && alienAlways && (!plan || plan === "alien")) sc += 14;

        // Per-game randomized opening plan bias (never forces illegal or refuted moves)
        if (plan) {
          if (isStart) {
            if (plan === "queens_gambit" || plan === "london") {
              if (uci === "d2d4") sc += 220;
              else sc -= 40;
            } else if (plan === "english") {
              if (uci === "c2c4" || uci === "g1f3") sc += 220;
              else sc -= 40;
            } else if (plan === "alien" || plan === "evans" || plan === "vienna" || plan === "ruy" || plan === "scotch") {
              if (uci === "e2e4") sc += 200;
              else sc -= 35;
            }
          } else if (isAfterE4) {
            if (plan === "caro" && uci === "c7c6") sc += 220;
            else if (plan === "sicilian" && uci === "c7c5") sc += 220;
            else if (plan === "french" && uci === "e7e6") sc += 220;
            else if ((plan === "e5" || plan === "stafford") && uci === "e7e5") sc += 220;
            else if (plan === "scandinavian" && uci === "d7d5") sc += 220;
            else if (plan === "kid" && (uci === "d7d6" || uci === "g7g6")) sc += 200;
            else if (plan === "nimzo" && (uci === "e7e6" || uci === "c7c6")) sc += 180;
          } else if (isAfterD4) {
            if (plan === "caro" && (uci === "d7d5" || uci === "c7c6")) sc += 200;
            else if ((plan === "kid" || plan === "nimzo") && uci === "g8f6") sc += 210;
            else if (plan === "french" && uci === "e7e6") sc += 180;
          } else {
            const lname = (lineName || "").toLowerCase();
            if (plan === "alien" && (tags.Alien || lname.includes("alien") || lname.includes("martian"))) sc += 110;
            else if (plan === "evans" && (lname.includes("evans") || uci === "b2b4" || uci === "f1c4")) sc += 120;
            else if (plan === "vienna" && (lname.includes("vienna") || uci === "b1c3" || uci === "f2f4")) sc += 120;
            else if (plan === "ruy" && uci === "f1b5") sc += 120;
            else if (plan === "scotch" && (uci === "d2d4" || lname.includes("scotch"))) sc += 120;
            else if (plan === "queens_gambit" && uci === "c2c4") sc += 120;
            else if (plan === "london" && uci === "c1f4") sc += 120;
            else if (plan === "stafford" && (lname.includes("stafford") || uci === "b8c6" || uci === "g8f6")) sc += 120;
          }
        }

        if (tags.G) {
          if (gambitsAnyStyle !== false) {
            sc += st.gambit >= 120 ? 6 : 3;
          } else {
            if (st.gambit < 60) sc -= 5;
            else if (st.gambit >= 120) sc += 2;
          }
          if (lineName && lineName !== "" && weight > oppWeight) {
            opportunity = { uci, name: lineName };
            oppWeight = weight;
          } else if (!opportunity && tags.Alien) {
            opportunity = { uci, name: "Alien / Sharp Gambit" };
            oppWeight = weight;
          }
        }
        if (sc > bestScore) {
          bestMove = m;
          bestScore = sc;
          bestGambit = tags.G === true;
          bestUci = uci;
          bestAlien = tags.Alien === true;
        }
      }
    }
    return { bestMove, bestGambit, opportunity, bestUci, bestAlien };
  }

  Claude1.openingName = function (fen) {
    if (Claude1.isRunning() || !setFen(fen)) return null;
    const { BOOKNAMES } = getBookData();
    const id = BOOKNAMES.at[h1 + "_" + h2];
    return id ? BOOKNAMES.list[id - 1] || null : null;
  };

  // --------------------------------------------------------------------------
  // Root search: iterative deepening, aspiration windows, easy-move, 2-phase MultiPV
  // --------------------------------------------------------------------------
  let rootInCheck = false;

  function legalRootMoves() {
    const n = generate(PSEUDO_ROOT, false);
    const chk = inCheck();
    const out = [];
    for (let i = 1; i <= n; i++) {
      const m = PSEUDO_ROOT[i];
      if (makeMove(m, chk)) {
        unmakeMove(m);
        out.push(m);
      }
    }
    return out;
  }

  function rootBonus(m) {
    const from = m & 127;
    const to = (m >> 7) & 127;
    const flag = m >>> 17;
    let bonus = 0;
    const p = board[from];
    const t = PTYPE[p];
    const capture = board[to] !== 0 || flag === 2;
    if (capture) bonus += style.rootCapture;
    if (flag >= 3) bonus += style.rootCastle;
    if (!capture && t !== 1 && flag < 3) bonus += style.rootQuiet;
    if (style.rootCheck !== 0) {
      if (makeMove(m, rootInCheck)) {
        if (inCheck()) bonus += style.rootCheck;
        unmakeMove(m);
      }
    }
    return bonus;
  }

  function copyPV(m) {
    const pv = [m];
    const src = PV[1];
    const len = PVLEN[1];
    for (let j = 1; j <= len; j++) pv.push(src[j]);
    return pv;
  }

  function enterRootMove(m) {
    makeMove(m, rootInCheck);
    MOVEAT[0] = m;
    PIECEAT[0] = board[(m >> 7) & 127];
  }

  function rootWindow(entries, depth, alpha, beta) {
    let bestEntry = null, bestScore = -INF, bestPV = null;
    let a = alpha;
    const enemyKingRoot = side === 1 ? kingSq2 : kingSq1;
    const canSacExt = FEAT.sacsafe && depth >= 5 && depth <= 9 && phase >= 10;
    for (let idx = 0; idx < entries.length; idx++) {
      const e = entries[idx];
      const m = e.move;
      const toRoot = (m >> 7) & 127;
      const sacNearKing = canSacExt && board[toRoot] !== 0 && kdist(toRoot, enemyKingRoot) <= 1 && see(m) < 0;
      enterRootMove(m);
      const dChild = (sacNearKing && inCheck()) ? depth : depth - 1;
      let score;
      if (idx === 0) {
        score = -search(dChild, -beta, -a, 1, true, true, null, 0);
      } else {
        score = -search(dChild, -a - 1, -a, 1, false, true, null, 0);
        if (score > a && score < beta && !stopFlag) {
          score = -search(dChild, -beta, -a, 1, true, true, null, 0);
        }
      }
      unmakeMove(m);
      if (stopFlag) return null;
      e.score = score;
      if (score > bestScore) {
        bestScore = score;
        bestEntry = e;
        bestPV = copyPV(m);
        if (score > a) a = score;
        if (score >= beta) break;
      }
    }
    return { entry: bestEntry, score: bestScore, pv: bestPV };
  }

  function rootMulti(entries, depth, K) {
    const top = [];
    let alphaK = -INF;
    for (let idx = 0; idx < entries.length; idx++) {
      const e = entries[idx];
      const m = e.move;
      enterRootMove(m);
      let score;
      if (top.length < K) {
        score = -search(depth - 1, -INF, INF, 1, true, true, null, 0);
      } else {
        score = -search(depth - 1, -alphaK - 1, -alphaK, 1, false, true, null, 0);
        if (score > alphaK && !stopFlag) {
          score = -search(depth - 1, -INF, -alphaK, 1, true, true, null, 0);
        }
      }
      unmakeMove(m);
      if (stopFlag) return null;
      e.score = score;
      if (top.length < K || score > alphaK) {
        const entry = { move: m, score, pv: copyPV(m) };
        let pos = top.length;
        for (let j = 0; j < top.length; j++) {
          if (score > top[j].score) { pos = j; break; }
        }
        top.splice(pos, 0, entry);
        if (top.length > K) top.pop();
        if (top.length === K) alphaK = top[K - 1].score;
      }
    }
    return top;
  }

  function sortEntries(entries) {
    for (let i = 1; i < entries.length; i++) {
      const e = entries[i];
      let j = i - 1;
      while (j >= 0 && entries[j].score < e.score) {
        entries[j + 1] = entries[j];
        j--;
      }
      entries[j + 1] = e;
    }
  }

  function scoreSteady(hist) {
    const n = hist.length;
    if (n < 3) return false;
    let lo = hist[n - 1], hi = hist[n - 1];
    for (let i = n - 3; i < n; i++) {
      if (hist[i] < lo) lo = hist[i];
      if (hist[i] > hi) hi = hist[i];
    }
    let tolerance = 35;
    const big = Math.abs(hist[n - 1]) * 0.12;
    if (big > tolerance) tolerance = big;
    return hi - lo <= tolerance;
  }

  function isEasyMove(entries, best, depth, margin, reduce) {
    if (Math.abs(best.score) > MATE_BOUND) return false;
    const target = best.score - margin;
    let rd = depth - reduce;
    if (rd < 1) rd = 1;
    for (let idx = 0; idx < entries.length; idx++) {
      const e = entries[idx];
      if (e.move !== best.move) {
        enterRootMove(e.move);
        const sc = -search(rd - 1, -(target + 1), -target, 1, false, true, null, 0);
        unmakeMove(e.move);
        if (stopFlag || sc > target) return false;
      }
    }
    return true;
  }

  function searchCore(opts) {
    const result = { lines: [], depth: 0, nodes: 0, elapsed: 0, nps: 0, timedOut: false, cancelled: false };
    if (!setFen(opts.fen)) {
      result.badFen = true;
      return result;
    }
    let hardLimit = opts.timeLimit != null ? opts.timeLimit : 1.5;
    let softLimit = opts.softLimit != null ? opts.softLimit : hardLimit * 0.45;
    let maxDepth = Math.min(opts.maxDepth != null ? opts.maxDepth : 64, 64);
    let K = opts.multiPV != null ? opts.multiPV : 3;
    let minDepth = opts.minDepth != null ? opts.minDepth : 1;
    let easyMinDepth = opts.easyMinDepth != null ? opts.easyMinDepth : 6;
    const easyMargin = opts.easyMargin != null ? opts.easyMargin : 160;
    const easyReduce = opts.easyReduce != null ? opts.easyReduce : 2;
    FEAT.qchecks = opts.qchecks !== false;
    FEAT.singular = opts.singular !== false;
    styleName = opts.style || "Normal";
    style = STYLE_PARAMS[styleName] || STYLE_PARAMS.Normal;
    cancelFn = opts.cancel || null;
    rootSide = side;

    rootInCheck = inCheck();
    result.inCheck = rootInCheck;
    let rootMoves = legalRootMoves();
    if (opts.onlyMoves && Array.isArray(opts.onlyMoves) && opts.onlyMoves.length > 0) {
      const allowed = new Set(opts.onlyMoves);
      const keep = rootMoves.filter((m) => allowed.has(moveToUci(m)));
      if (keep.length > 0) rootMoves = keep;
    } else if (opts.onlyMoves && typeof opts.onlyMoves === "object") {
      const keep = rootMoves.filter((m) => opts.onlyMoves[moveToUci(m)]);
      if (keep.length > 0) rootMoves = keep;
    }

    if (rootMoves.length === 0) {
      result.noMoves = true;
      return result;
    }
    if (K > rootMoves.length) K = rootMoves.length;

    let bookMove = null, bookGambit = false, bookUci = null, bookAlien = false;
    const { BOOKNAMES } = getBookData();
    const bnId = BOOKNAMES.at[h1 + "_" + h2];
    if (bnId) result.opening = BOOKNAMES.list[bnId - 1] || null;

    if (opts.useBook !== false) {
      const bm = pickBookMove(
        rootMoves,
        styleName,
        opts.alienGambits !== false,
        opts.allowGambitsAnyStyle !== false,
        opts.openingPlan || ""
      );
      if (bm) {
        result.gambit = bm.opportunity || null;
        if (bm.bestMove) {
          bookMove = bm.bestMove;
          bookGambit = bm.bestGambit;
          bookUci = bm.bestUci;
          bookAlien = bm.bestAlien;
          hardLimit = Math.min(hardLimit, 0.25);
          softLimit = Math.min(softLimit, 0.04);
          maxDepth = Math.min(maxDepth, 5);
          minDepth = Math.min(minDepth, 3);
          easyMinDepth = 0;
        }
      }
    }

    // Contempt
    const st = evaluate(-INF, INF);
    let scaled = 0;
    if (st > 80) scaled = -Math.min(170, (st - 80) * 0.45);
    else if (st < -80) scaled = Math.min(170, (-st - 80) * 0.45);
    drawBase = styleName === "Normal" ? scaled : style.draw + scaled;

    evGen++;
    ttGeneration++;
    nodes = 0;
    stopFlag = false;
    selDepth = 0;
    searchStart = getClockSec();
    deadline = searchStart + hardLimit;
    checkMask = hardLimit <= 0.45 ? 1023 : 2047;
    for (let i = 0; i <= MAXPLY + 2; i++) {
      KILLER1[i] = 0; KILLER2[i] = 0;
    }
    for (let i = 0; i < 32768; i++) {
      HISTORY[i] >>= 2;
    }

    const ordered = rootMoves.map((m) => ({ move: m, score: -INF, order: 0 }));
    const rIdx = h1 & (TT_SIZE - 1);
    const ttmRoot = ttKey[rIdx] === h2 ? ttMove[rIdx] : 0;
    for (const e of ordered) {
      const m = e.move;
      const to = (m >> 7) & 127;
      let sc = 0;
      if (m === ttmRoot) sc = 100000;
      else if (board[to] !== 0) sc = 1000 + PTYPE[board[to]] * 10 - PTYPE[board[m & 127]];
      e.order = sc;
      e.score = sc - 1000000;
    }
    sortEntries(ordered);

    // Phase 1: Best move iterative deepening
    let best = null;
    let prevScore = null;
    let stable = 0;
    let lastBestMove = 0;
    let prevIterTime = null;
    let finalDepth = 0;
    let easy = false;
    const scoreHist = [];

    for (let depth = 1; depth <= maxDepth; depth++) {
      const iterStart = getClockSec();
      let win = null;

      if (depth >= 3 && prevScore !== null && Math.abs(prevScore) < MATE_BOUND) {
        let delta = T.ASP;
        let alpha = prevScore - delta;
        let beta = prevScore + delta;
        while (true) {
          win = rootWindow(ordered, depth, alpha, beta);
          if (!win || !win.entry) break;
          if (win.score <= alpha || win.score >= beta) {
            if (alpha <= -INF && beta >= INF) break;
            const failEntry = win.entry;
            let failPos = -1;
            for (let oi = 0; oi < ordered.length; oi++) {
              if (ordered[oi] === failEntry) { failPos = oi; break; }
            }
            if (failPos > 0) {
              for (let oi = failPos; oi > 0; oi--) ordered[oi] = ordered[oi - 1];
              ordered[0] = failEntry;
            }
            if (win.score <= alpha) alpha = win.score - delta;
            else beta = win.score + delta;
            delta *= 2;
            if (delta > 300) { alpha = -INF; beta = INF; }
          } else {
            break;
          }
        }
      } else {
        win = rootWindow(ordered, depth, -INF, INF);
      }

      if (!win || !win.entry) break;

      sortEntries(ordered);
      const bestEntry = win.entry;
      let bestPos = -1;
      for (let oi = 0; oi < ordered.length; oi++) {
        if (ordered[oi] === bestEntry) { bestPos = oi; break; }
      }
      if (bestPos > 0) {
        for (let oi = bestPos; oi > 0; oi--) ordered[oi] = ordered[oi - 1];
        ordered[0] = bestEntry;
      }

      best = { move: win.entry.move, score: win.score, pv: win.pv };
      scoreHist.push(win.score);
      finalDepth = depth;
      result.depth = depth;
      const iterTime = getClockSec() - iterStart;

      const changed = depth > 1 && best.move !== lastBestMove;
      if (best.move === lastBestMove) stable++;
      else stable = 0;
      lastBestMove = best.move;
      const scoreDrop = prevScore !== null ? prevScore - win.score : 0;
      prevScore = win.score;

      if (opts.onProgress) {
        opts.onProgress({
          lines: [{ uci: moveToUci(best.move), score: win.score, depth, pv: best.pv.map(moveToUci) }],
          depth,
          nodes,
          elapsed: getClockSec() - searchStart,
        });
      }

      if (Math.abs(win.score) > MATE_BOUND && depth >= 2 && (MATE - Math.abs(win.score)) < depth) {
        result.stop = "mate";
        break;
      }
      if (rootMoves.length === 1 && !opts.onlyMoves && depth >= 2) {
        result.stop = "forced";
        break;
      }
      const elapsed = getClockSec() - searchStart;
      if (depth >= minDepth) {
        let soft = softLimit;
        if (stable >= 5) soft *= 0.55;
        else if (stable >= 3) soft *= 0.75;
        if (scoreDrop >= 30) soft = Math.min(soft * 1.6, hardLimit * 0.8);
        if (changed) soft = Math.min(soft * 1.25, hardLimit * 0.8);
        if (elapsed >= soft) {
          result.stop = "soft";
          break;
        }
        let ratio = 2.2;
        if (prevIterTime !== null && prevIterTime > 0.004) {
          ratio = iterTime / prevIterTime;
          if (ratio < 1.5) ratio = 1.5;
          else if (ratio > 3.2) ratio = 3.2;
        }
        if (elapsed + iterTime * ratio > soft * 1.35) {
          result.stop = "predict";
          break;
        }
        if (easyMinDepth > 0 && stable >= 2 && depth >= easyMinDepth && rootMoves.length > 1 && scoreSteady(scoreHist)) {
          if (isEasyMove(ordered, best, depth, easyMargin, easyReduce)) {
            easy = true;
            result.stop = "easy";
            break;
          }
          if (stopFlag) break;
        }
      }
      prevIterTime = iterTime;
      if (getClockSec() >= deadline) break;
    }

    // Phase 2: Alternatives (MultiPV)
    const lines = [];
    const cancelledNow = cancelFn !== null && cancelFn() === true;
    if (best) {
      lines.push(best);
      if (K > 1 && ordered.length > 1 && !cancelledNow) {
        const others = ordered.filter((e) => e.move !== best.move);
        const K2 = Math.min(K - 1, others.length);
        const now = getClockSec();
        const used = now - searchStart;
        let budget = Math.min(hardLimit * 0.5, Math.max(0.04, used * 0.55));
        if (opts.multiPvBudget != null && opts.multiPvBudget >= 0) {
          budget = Math.min(budget, opts.multiPvBudget);
        }
        let top2 = null;
        if (budget > 0.006 && !(cancelFn !== null && cancelFn() === true)) {
          let deadline2 = now + budget;
          if (deadline2 > searchStart + hardLimit + 0.05) deadline2 = searchStart + hardLimit + 0.05;
          stopFlag = false;
          deadline = deadline2;
          checkMask = budget <= 0.20 ? 1023 : 2047;
          const isShallowElo = opts.maxDepth != null && opts.maxDepth <= 2;
          const minD2 = isShallowElo ? 1 : 2;
          const maxD2 = isShallowElo ? Math.max(1, Math.min(opts.maxDepth, finalDepth)) : Math.max(2, finalDepth - 1);
          for (let d = minD2; d <= maxD2; d++) {
            const t = rootMulti(others, d, K2);
            if (!t) break;
            top2 = t;
            sortEntries(others);
            if (getClockSec() >= deadline2) break;
          }
        }
        if (top2) {
          for (const e of top2) {
            if (e.score > best.score && Math.abs(best.score) < MATE_BOUND) e.score = best.score - 1;
            lines.push(e);
          }
        }
        if (lines.length < K) {
          const have = new Set(lines.map((e) => e.move));
          sortEntries(others);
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
    }

    // Style tie-break
    if (lines.length > 1 && styleName !== "Normal") {
      const margin = 12;
      const topScore = lines[0].score;
      for (const entry of lines) {
        if (entry.score >= topScore - margin && Math.abs(entry.score) < MATE_BOUND) {
          entry.score += rootBonus(entry.move);
        }
      }
      sortEntries(lines);
    }

    // Book override verification
    let bookRejected = false;
    if (bookMove && lines.length > 0) {
      const topScore = lines[0].score;
      const at = lines.findIndex((entry) => entry.move === bookMove);
      let chosen;
      if (at >= 0) {
        chosen = lines[at];
      } else {
        stopFlag = false;
        deadline = getClockSec() + 0.05;
        const e = { move: bookMove, score: -INF };
        const w2 = rootWindow([e], Math.max(3, Math.min(finalDepth, 5)), -INF, INF);
        if (w2 && w2.entry) chosen = { move: bookMove, score: w2.score, pv: w2.pv };
        else chosen = { move: bookMove, score: topScore - 10, pv: [bookMove] };
      }
      const allowAnyStyleGambits = opts.allowGambitsAnyStyle !== false;
      let margin = bookGambit ? (allowAnyStyleGambits ? Math.max(style.gambit, 130) : style.gambit) : 85;
      let needsConsensus = bookGambit && !allowAnyStyleGambits && style.gambit < 120 && at !== 0;
      if (bookAlien && opts.alienGambits !== false) {
        margin = Math.max(margin, styleName === "Alien" ? 220 : 175);
        needsConsensus = false;
      }
      if (needsConsensus || Math.abs(topScore) >= MATE_BOUND || chosen.score < topScore - margin) {
        bookRejected = true;
      } else {
        if (at >= 0) lines.splice(at, 1);
        else if (lines.length >= K) lines.pop();
        if (chosen.score < topScore) chosen.score = topScore;
        lines.unshift(chosen);
        result.book = true;
        if ((result.gambit && result.gambit.uci === bookUci) || bookGambit) {
          result.gambitPlayed = true;
        }
      }
    }
    if (bookRejected && !opts._retry) {
      const o = Object.assign({}, opts, { useBook: false, _retry: true });
      const again = searchCore(o);
      again.opening = result.opening;
      again.gambit = result.gambit;
      again.bookRejected = true;
      return again;
    }

    result.lines = lines.map((entry) => ({
      uci: moveToUci(entry.move),
      score: entry.score,
      depth: result.depth,
      pv: entry.pv.map(moveToUci),
    }));
    result.nodes = nodes;
    result.elapsed = getClockSec() - searchStart;
    result.nps = result.elapsed > 0 ? Math.floor(nodes / result.elapsed) : 0;
    result.cancelled = cancelFn !== null && cancelFn() === true;
    result.timedOut = !result.cancelled && getClockSec() >= deadline;
    result.easy = easy;
    result.seldepth = selDepth;
    return result;
  }

  let running = false;
  Claude1.isRunning = function () {
    return running && (getClockSec() - lastBeat) < 3;
  };

  Claude1.search = function (opts = {}) {
    if (Claude1.isRunning()) {
      return { lines: [], depth: 0, nodes: 0, elapsed: 0, nps: 0, busy: true };
    }
    running = true;
    lastBeat = getClockSec();
    try {
      return searchCore(opts);
    } catch (err) {
      return { lines: [], depth: 0, nodes: 0, elapsed: 0, nps: 0, error: String(err && err.message ? err.message : err) };
    } finally {
      running = false;
    }
  };

  function perftRec(depth) {
    if (depth === 0) return 1;
    const pseudo = MV[depth + 70] || (MV[depth + 70] = new Int32Array(256));
    const n = generate(pseudo, false);
    let total = 0;
    const chk = inCheck();
    for (let i = 1; i <= n; i++) {
      const m = pseudo[i];
      if (makeMove(m, chk)) {
        total += perftRec(depth - 1);
        unmakeMove(m);
      }
    }
    return total;
  }

  Claude1.perft = function (fen, depth) {
    if (Claude1.isRunning() || !setFen(fen)) return null;
    return perftRec(depth);
  };

  Claude1.legalMoves = function (fen) {
    if (Claude1.isRunning() || !setFen(fen)) return null;
    return legalRootMoves().map(moveToUci);
  };

  Claude1.evaluate = function (fen, styleOverride) {
    if (Claude1.isRunning() || !setFen(fen)) return null;
    style = STYLE_PARAMS[styleOverride || "Normal"] || STYLE_PARAMS.Normal;
    rootSide = side;
    const res = dynamicTerms();
    if (!res) return 0;
    return whiteTotal(res[0], res[1], res[2]);
  };

  Claude1.positionKey = function (fen) {
    if (Claude1.isRunning() || !setFen(fen)) return null;
    return h1 + "_" + h2;
  };

  Claude1.clearHash = function () {
    ttKey.fill(0); ttMove.fill(0); ttScore.fill(0); ttDepth.fill(-1); ttFlag.fill(0);
    HISTORY.fill(0);
    PH.KEY.fill(-1);
  };

  function toFen() {
    const rows = [];
    for (let r = 7; r >= 0; r--) {
      let row = "", empty = 0;
      for (let f = 0; f <= 7; f++) {
        const p = board[sqOf(r, f)];
        if (p === 0) empty++;
        else {
          if (empty > 0) { row += empty; empty = 0; }
          row += PIECE_FEN[p];
        }
      }
      if (empty > 0) row += empty;
      rows.push(row);
    }
    let c = "";
    if ((castle & 1) !== 0) c += "K";
    if ((castle & 2) !== 0) c += "Q";
    if ((castle & 4) !== 0) c += "k";
    if ((castle & 8) !== 0) c += "q";
    if (!c) c = "-";
    return `${rows.join("/")} ${side === 1 ? "w" : "b"} ${c} ${ep !== 0 ? sqName(ep) : "-"} ${half} ${fullmove}`;
  }

  Claude1.applyMove = function (fen, uci) {
    if (Claude1.isRunning() || !setFen(fen)) return null;
    const low = String(uci || "").toLowerCase();
    for (const m of legalRootMoves()) {
      if (moveToUci(m) === low) {
        const mover = side;
        makeMove(m);
        if (mover === 2) fullmove++;
        return toFen();
      }
    }
    return null;
  };

  Claude1.moveToSan = function (fen, uci) {
    if (Claude1.isRunning() || !setFen(fen)) return uci || "--";
    const low = String(uci || "").toLowerCase();
    const legal = legalRootMoves();
    let targetMove = null;
    for (const m of legal) {
      if (moveToUci(m) === low) { targetMove = m; break; }
    }
    if (!targetMove) return uci || "--";

    const from = targetMove & 127;
    const to = (targetMove >> 7) & 127;
    const promo = (targetMove >> 14) & 7;
    const flag = targetMove >>> 17;
    const p = board[from];
    const pt = PTYPE[p];
    const isCap = board[to] !== 0 || flag === 2;
    const toStr = sqName(to);
    const PIECE_SAN = { 1: "", 2: "N", 3: "B", 4: "R", 5: "Q", 6: "K" };

    let notation = "";
    if (flag === 3) notation = "O-O";
    else if (flag === 4) notation = "O-O-O";
    else if (pt === 1) {
      notation = isCap ? `${String.fromCharCode(97 + PRE_F[from])}x${toStr}` : toStr;
      if (promo) notation += "=" + PIECE_SAN[promo];
    } else {
      let sameFile = false, sameRank = false, ambig = false;
      for (const other of legal) {
        if (other !== targetMove && ((other >> 7) & 127) === to && board[other & 127] === p) {
          ambig = true;
          const of = other & 127;
          if (PRE_F[of] === PRE_F[from]) sameFile = true;
          if (PRE_R[of] === PRE_R[from]) sameRank = true;
        }
      }
      let disambig = "";
      if (ambig) {
        if (!sameFile) disambig = String.fromCharCode(97 + PRE_F[from]);
        else if (!sameRank) disambig = String(PRE_R[from] + 1);
        else disambig = sqName(from);
      }
      notation = PIECE_SAN[pt] + disambig + (isCap ? "x" : "") + toStr;
    }

    makeMove(targetMove);
    const givesChk = inCheck();
    let replies = 0;
    if (givesChk) replies = legalRootMoves().length;
    if (givesChk) notation += replies === 0 ? "#" : "+";
    return notation;
  };

  Claude1.gameState = function (fen) {
    if (Claude1.isRunning() || !setFen(fen)) return null;
    if (legalRootMoves().length === 0) return inCheck() ? "checkmate" : "stalemate";
    if (half >= 100) return "fifty";
    let pawns = 0, minors = 0, heavy = 0;
    for (let r = 0; r <= 7; r++) {
      for (let f = 0; f <= 7; f++) {
        const t = PTYPE[board[sqOf(r, f)]];
        if (t === 1) pawns++;
        else if (t === 2 || t === 3) minors++;
        else if (t === 4 || t === 5) heavy++;
      }
    }
    if (pawns === 0 && heavy === 0 && minors <= 1) return "insufficient";
    return null;
  };

  if (typeof module !== "undefined" && module.exports) {
    module.exports = Claude1;
  }
  root.Claude1 = Claude1;
})(typeof globalThis !== "undefined" ? globalThis : self);
