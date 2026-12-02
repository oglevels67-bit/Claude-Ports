// Claude 7 Engine — Core Architecture, FairPlay, Tactical Safety, Threats, Book & Review System
(function (root) {
  "use strict";

  function getClaude1() {
    if (root.Claude1) return root.Claude1;
    if (typeof require === "function") {
      try { return require("./claude-engine.js"); } catch (_) {}
    }
    return null;
  }

  const MATE_SCORE = 1000000;
  const TOP_MOVE_COUNT = 3;
  const STD_START_FEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
  const FILE_NAMES = ["a", "b", "c", "d", "e", "f", "g", "h"];
  const PROMOTION_PIECES = ["queen", "rook", "bishop", "knight"];

  const ENGINE_MODES = {
    Instant: { timeLimit: 0.50, softLimit: 0.22, maxDepth: 32, minDepth: 6, easyMinDepth: 6, easyMargin: 135, easyReduce: 2, qchecks: false, singular: false },
    Blitz:   { timeLimit: 4.80, softLimit: 1.65, maxDepth: 40, minDepth: 7, easyMinDepth: 9, easyMargin: 175, easyReduce: 1, qchecks: true,  singular: true  },
    Deep:    { timeLimit: 15.00, softLimit: 5.60, maxDepth: 52, minDepth: 8, easyMinDepth: 11, easyMargin: 240, easyReduce: 1, qchecks: true,  singular: true  },
  };
  const ENGINE_MODE_ORDER = ["Instant", "Blitz", "Deep"];

  const PIECE_VALUES = { pawn: 100, knight: 320, bishop: 330, rook: 500, queen: 900, king: 20000 };
  const MG_VALUE = { pawn: 100, knight: 325, bishop: 335, rook: 510, queen: 950, king: 20000 };
  const PIECE_LETTERS = { pawn: "", knight: "N", bishop: "B", rook: "R", queen: "Q", king: "K" };
  const PIECE_VAL_REVIEW = { p: 1, n: 3, b: 3, r: 5, q: 9, k: 0 };

  const THEME = {
    background: "#0E1016",
    header: "#1A181E",
    surface: "#1D1B22",
    surface2: "#26232C",
    surface3: "#34303C",
    text: "#F6F3EE",
    muted: "#A8A199",
    faint: "#76706A",
    accent: "#D97757",
    accent2: "#7AA2F7",
    success: "#4AC688",
    warning: "#F0B84C",
    danger: "#E85A5A",
    source: "#7AA2F7",
    destination: "#4AC688",
    premove: "#EC4038",
    blackBar: "#1D1F27",
    whiteBar: "#E8EBF4",
  };

  const CLS_STYLES = {
    brilliant:  { label: "Brilliant",  short: "Brilliant", sym: "!!", color: "#1CC8B4", tint: "#1CC8B4", textColor: "#16A696" },
    great:      { label: "Great Move", short: "Great",     sym: "!",  color: "#5B84B1", tint: "#4A77A8", textColor: "#4A77A8" },
    best:       { label: "Best",       short: "Best",      sym: "★",  color: "#81B64C", tint: "#81B64C" },
    excellent:  { label: "Excellent",  short: "Excel",     sym: "✓",  color: "#96C65C", tint: "#96C65C" },
    good:       { label: "Good",       short: "Good",      sym: "✓",  color: "#91A294", tint: "#91A294" },
    book:       { label: "Book",       short: "Book",      sym: "B",  color: "#BA986C", tint: "#BA986C" },
    forced:     { label: "Forced",     short: "Forced",    sym: "•",  color: "#949CAA", tint: "#949CAA" },
    inaccuracy: { label: "Inaccuracy", short: "Inacc",     sym: "?!", color: "#F0C846", tint: "#F0C846" },
    mistake:    { label: "Mistake",    short: "Mistake",   sym: "?",  color: "#F0923C", tint: "#F0923C" },
    miss:       { label: "Miss",       short: "Miss",      sym: "✕",  color: "#E8766C", tint: "#E8766C" },
    blunder:    { label: "Blunder",    short: "Blunder",   sym: "??", color: "#D7463C", tint: "#D7463C" },
  };

  const ELO_SKILL_ORDER = ["Full", "Expert", "Advanced", "Intermediate", "Casual", "Beginner"];
  const ELO_SKILL_PROFILES = {
    Full: {
      label: "FULL",
      minimumLoss: 0,
      maximumLoss: 0,
      maxAllowedLoss: 0,
      estimated: "maximum",
      poolSize: TOP_MOVE_COUNT,
      bookMaxPly: 99,
    },
    Expert: {
      label: "EXPERT",
      minimumLoss: 0,
      maximumLoss: 12,
      maxAllowedLoss: 22,
      estimated: "2450+",
      qualitySafe: true,
      poolSize: 4,
      bookMaxPly: 14,
      maxDepthCap: null,
      qchecks: true,
      singular: true,
      appealWeight: 0.16,
    },
    Advanced: {
      label: "ADVANCED",
      minimumLoss: 4,
      maximumLoss: 34,
      maxAllowedLoss: 65,
      estimated: "2050+",
      qualitySafe: true,
      poolSize: 6,
      bookMaxPly: 10,
      maxDepthCap: 8,
      qchecks: true,
      singular: true,
      appealWeight: 0.20,
    },
    Intermediate: {
      label: "INTERMEDIATE",
      minimumLoss: 16,
      maximumLoss: 75,
      maxAllowedLoss: 130,
      estimated: "1650-ish",
      poolSize: 9,
      bookMaxPly: 7,
      maxDepthCap: 5,
      qchecks: true,
      singular: true,
      appealWeight: 0.24,
    },
    Casual: {
      label: "CASUAL",
      minimumLoss: 36,
      maximumLoss: 135,
      maxAllowedLoss: 215,
      estimated: "1250-ish",
      poolSize: 12,
      bookMaxPly: 4,
      maxDepthCap: 4,
      qchecks: false,
      singular: false,
      appealWeight: 0.28,
    },
    Beginner: {
      label: "BEGINNER",
      minimumLoss: 75,
      maximumLoss: 215,
      maxAllowedLoss: 320,
      estimated: "850-ish",
      poolSize: 15,
      bookMaxPly: 2,
      maxDepthCap: 2,
      qchecks: false,
      singular: false,
      appealWeight: 0.32,
    },
  };

  const FEN_CHAR_MAP = {
    P: { color: "white", kind: "pawn" },
    N: { color: "white", kind: "knight" },
    B: { color: "white", kind: "bishop" },
    R: { color: "white", kind: "rook" },
    Q: { color: "white", kind: "queen" },
    K: { color: "white", kind: "king" },
    p: { color: "black", kind: "pawn" },
    n: { color: "black", kind: "knight" },
    b: { color: "black", kind: "bishop" },
    r: { color: "black", kind: "rook" },
    q: { color: "black", kind: "queen" },
    k: { color: "black", kind: "king" },
  };

  // ============================================================================
  // Shared Board & Chess Helpers
  // ============================================================================
  function clamp(v, lo, hi) {
    return v < lo ? lo : v > hi ? hi : v;
  }

  function inBounds(file, rank) {
    return file >= 1 && file <= 8 && rank >= 1 && rank <= 8;
  }

  function opposite(color) {
    return color === "white" ? "black" : "white";
  }

  function squareName(file, rank) {
    return FILE_NAMES[file - 1] + String(rank);
  }

  function squareCoordinates(name) {
    if (typeof name !== "string") return null;
    const lower = name.toLowerCase();
    if (!/^[a-h][1-8]$/.test(lower)) return null;
    return {
      file: lower.charCodeAt(0) - 96,
      rank: parseInt(lower[1], 10),
    };
  }

  function createEmptyBoard() {
    const board = new Array(9);
    for (let r = 1; r <= 8; r++) board[r] = new Array(9).fill(null);
    return board;
  }

  function cloneBoard(board) {
    const copy = createEmptyBoard();
    for (let r = 1; r <= 8; r++) {
      for (let f = 1; f <= 8; f++) {
        const p = board[r][f];
        if (p) copy[r][f] = { color: p.color, kind: p.kind };
      }
    }
    return copy;
  }

  function boardHash(board, colorToMove) {
    let out = "";
    for (let r = 1; r <= 8; r++) {
      for (let f = 1; f <= 8; f++) {
        const p = board[r][f];
        if (!p) {
          out += ".";
        } else {
          let letter = p.kind === "knight" ? "n" : p.kind[0];
          if (p.color === "white") letter = letter.toUpperCase();
          out += letter;
        }
      }
    }
    out += colorToMove === "white" ? "w" : "b";
    return out;
  }

  function pieceHash(board) {
    return boardHash(board, "white").slice(0, 64);
  }

  function fenToBoardState(fen) {
    if (typeof fen !== "string") return null;
    const parts = fen.trim().split(/\s+/);
    if (parts.length < 2) return null;
    const [placement, activeColor, castlingField = "-", epField = "-", halfStr = "0", fullStr = "1"] = parts;

    const board = createEmptyBoard();
    const rows = placement.split("/");
    if (rows.length !== 8) return null;

    let pieceCount = 0;
    for (let idx = 0; idx < 8; idx++) {
      const rank = 8 - idx;
      const row = rows[idx];
      let file = 1;
      for (let i = 0; i < row.length; i++) {
        const ch = row[i];
        const empty = Number(ch);
        if (empty >= 1 && empty <= 8) {
          file += empty;
        } else {
          const spec = FEN_CHAR_MAP[ch];
          if (!spec || file > 8) return null;
          board[rank][file] = { color: spec.color, kind: spec.kind };
          pieceCount++;
          file++;
        }
      }
      if (file !== 9) return null;
    }

    const turn = activeColor === "b" ? "black" : "white";
    const castling = {
      K: castlingField.includes("K"),
      Q: castlingField.includes("Q"),
      k: castlingField.includes("k"),
      q: castlingField.includes("q"),
    };
    const enPassant = epField !== "-" && squareCoordinates(epField) ? epField.toLowerCase() : null;
    return {
      board,
      fen,
      turn,
      castling,
      enPassant,
      halfmove: parseInt(halfStr, 10) || 0,
      fullmove: parseInt(fullStr, 10) || 1,
      pieceCount,
    };
  }

  function boardToFen(board, selectedSide, stateMeta) {
    const syms = { pawn: "p", knight: "n", bishop: "b", rook: "r", queen: "q", king: "k" };
    const rows = [];
    for (let r = 8; r >= 1; r--) {
      let row = "";
      let empty = 0;
      for (let f = 1; f <= 8; f++) {
        const p = board[r][f];
        if (!p) {
          empty++;
        } else {
          if (empty > 0) { row += empty; empty = 0; }
          let s = syms[p.kind];
          if (p.color === "white") s = s.toUpperCase();
          row += s;
        }
      }
      if (empty > 0) row += empty;
      rows.push(row);
    }
    const castling = stateMeta && stateMeta.castling
      ? ((stateMeta.castling.K ? "K" : "") + (stateMeta.castling.Q ? "Q" : "") + (stateMeta.castling.k ? "k" : "") + (stateMeta.castling.q ? "q" : "")) || "-"
      : "-";
    const ep = stateMeta && stateMeta.enPassant ? stateMeta.enPassant : "-";
    const half = stateMeta && Number.isFinite(stateMeta.halfmove) ? stateMeta.halfmove : 0;
    const full = stateMeta && Number.isFinite(stateMeta.fullmove) ? stateMeta.fullmove : 1;
    return `${rows.join("/")} ${selectedSide === "white" ? "w" : "b"} ${castling} ${ep} ${half} ${full}`;
  }

  function findKing(board, color) {
    for (let r = 1; r <= 8; r++) {
      for (let f = 1; f <= 8; f++) {
        const p = board[r][f];
        if (p && p.color === color && p.kind === "king") return { file: f, rank: r };
      }
    }
    return null;
  }

  function isSquareAttacked(board, tf, tr, attackingColor) {
    const pawnDir = attackingColor === "white" ? 1 : -1;
    const pawnSrcRank = tr - pawnDir;
    for (const fo of [-1, 1]) {
      const f = tf + fo;
      if (inBounds(f, pawnSrcRank)) {
        const p = board[pawnSrcRank][f];
        if (p && p.color === attackingColor && p.kind === "pawn") return true;
      }
    }

    const knOffsets = [[1, 2], [2, 1], [2, -1], [1, -2], [-1, -2], [-2, -1], [-2, 1], [-1, 2]];
    for (const [df, dr] of knOffsets) {
      const f = tf + df, r = tr + dr;
      if (inBounds(f, r)) {
        const p = board[r][f];
        if (p && p.color === attackingColor && p.kind === "knight") return true;
      }
    }

    for (const [df, dr] of [[1, 1], [1, -1], [-1, 1], [-1, -1]]) {
      let f = tf + df, r = tr + dr;
      while (inBounds(f, r)) {
        const p = board[r][f];
        if (p) {
          if (p.color === attackingColor && (p.kind === "bishop" || p.kind === "queen")) return true;
          break;
        }
        f += df; r += dr;
      }
    }

    for (const [df, dr] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
      let f = tf + df, r = tr + dr;
      while (inBounds(f, r)) {
        const p = board[r][f];
        if (p) {
          if (p.color === attackingColor && (p.kind === "rook" || p.kind === "queen")) return true;
          break;
        }
        f += df; r += dr;
      }
    }

    for (let df = -1; df <= 1; df++) {
      for (let dr = -1; dr <= 1; dr++) {
        if (df !== 0 || dr !== 0) {
          const f = tf + df, r = tr + dr;
          if (inBounds(f, r)) {
            const p = board[r][f];
            if (p && p.color === attackingColor && p.kind === "king") return true;
          }
        }
      }
    }
    return false;
  }

  function isKingInCheck(board, color) {
    const king = findKing(board, color);
    if (!king) return true;
    return isSquareAttacked(board, king.file, king.rank, opposite(color));
  }

  function canCapture(target, movingColor) {
    return target && target.color !== movingColor && target.kind !== "king";
  }

  function applyMoveObj(board, move) {
    const nextBoard = cloneBoard(board);
    const movingPiece = nextBoard[move.fromRank][move.fromFile];
    if (!movingPiece) return nextBoard;
    nextBoard[move.fromRank][move.fromFile] = null;
    if (move.enPassant && move.captureFile && move.captureRank) {
      nextBoard[move.captureRank][move.captureFile] = null;
    }
    nextBoard[move.toRank][move.toFile] = {
      color: movingPiece.color,
      kind: move.promotion || movingPiece.kind,
    };
    if (move.castle && move.rookFromFile && move.rookToFile) {
      const rook = nextBoard[move.toRank][move.rookFromFile];
      nextBoard[move.toRank][move.rookFromFile] = null;
      if (rook) {
        nextBoard[move.toRank][move.rookToFile] = { color: rook.color, kind: rook.kind };
      }
    }
    return nextBoard;
  }

  function generatePseudoLegalMoves(board, color, meta) {
    const moves = [];
    const castling = meta && meta.castling ? meta.castling : { K: false, Q: false, k: false, q: false };
    const enPassant = meta && meta.enPassant ? meta.enPassant : null;

    for (let r = 1; r <= 8; r++) {
      for (let f = 1; f <= 8; f++) {
        const piece = board[r][f];
        if (!piece || piece.color !== color) continue;

        if (piece.kind === "pawn") {
          const dir = color === "white" ? 1 : -1;
          const startRank = color === "white" ? 2 : 7;
          const promoRank = color === "white" ? 8 : 1;
          const oneRank = r + dir;

          if (inBounds(f, oneRank) && !board[oneRank][f]) {
            if (oneRank === promoRank) {
              for (const promo of PROMOTION_PIECES) {
                moves.push({ fromFile: f, fromRank: r, toFile: f, toRank: oneRank, piece, capture: null, promotion: promo });
              }
            } else {
              moves.push({ fromFile: f, fromRank: r, toFile: f, toRank: oneRank, piece, capture: null, promotion: null });
            }
            const twoRank = r + dir * 2;
            if (r === startRank && inBounds(f, twoRank) && !board[twoRank][f]) {
              moves.push({ fromFile: f, fromRank: r, toFile: f, toRank: twoRank, piece, capture: null, promotion: null });
            }
          }

          for (const fo of [-1, 1]) {
            const tf = f + fo, tr = r + dir;
            if (!inBounds(tf, tr)) continue;
            const target = board[tr][tf];
            if (canCapture(target, color)) {
              if (tr === promoRank) {
                for (const promo of PROMOTION_PIECES) {
                  moves.push({ fromFile: f, fromRank: r, toFile: tf, toRank: tr, piece, capture: target, promotion: promo });
                }
              } else {
                moves.push({ fromFile: f, fromRank: r, toFile: tf, toRank: tr, piece, capture: target, promotion: null });
              }
            } else if (!target && enPassant && enPassant === squareName(tf, tr)) {
              const capPawn = board[r][tf];
              if (capPawn && capPawn.color !== color && capPawn.kind === "pawn") {
                moves.push({
                  fromFile: f, fromRank: r, toFile: tf, toRank: tr, piece, capture: capPawn, promotion: null,
                  enPassant: true, captureFile: tf, captureRank: r,
                });
              }
            }
          }
        } else if (piece.kind === "knight") {
          for (const [df, dr] of [[1, 2], [2, 1], [2, -1], [1, -2], [-1, -2], [-2, -1], [-2, 1], [-1, 2]]) {
            const tf = f + df, tr = r + dr;
            if (!inBounds(tf, tr)) continue;
            const target = board[tr][tf];
            if (!target || canCapture(target, color)) {
              moves.push({ fromFile: f, fromRank: r, toFile: tf, toRank: tr, piece, capture: target || null, promotion: null });
            }
          }
        } else if (piece.kind === "bishop" || piece.kind === "rook" || piece.kind === "queen") {
          const dirs = [];
          if (piece.kind === "bishop" || piece.kind === "queen") dirs.push([1, 1], [1, -1], [-1, 1], [-1, -1]);
          if (piece.kind === "rook" || piece.kind === "queen") dirs.push([1, 0], [-1, 0], [0, 1], [0, -1]);
          for (const [df, dr] of dirs) {
            let tf = f + df, tr = r + dr;
            while (inBounds(tf, tr)) {
              const target = board[tr][tf];
              if (!target) {
                moves.push({ fromFile: f, fromRank: r, toFile: tf, toRank: tr, piece, capture: null, promotion: null });
              } else {
                if (canCapture(target, color)) {
                  moves.push({ fromFile: f, fromRank: r, toFile: tf, toRank: tr, piece, capture: target, promotion: null });
                }
                break;
              }
              tf += df; tr += dr;
            }
          }
        } else if (piece.kind === "king") {
          for (let df = -1; df <= 1; df++) {
            for (let dr = -1; dr <= 1; dr++) {
              if (df === 0 && dr === 0) continue;
              const tf = f + df, tr = r + dr;
              if (!inBounds(tf, tr)) continue;
              const target = board[tr][tf];
              if (!target || canCapture(target, color)) {
                moves.push({ fromFile: f, fromRank: r, toFile: tf, toRank: tr, piece, capture: target || null, promotion: null });
              }
            }
          }
          const homeRank = color === "white" ? 1 : 8;
          if (f === 5 && r === homeRank && !isKingInCheck(board, color)) {
            const enemy = opposite(color);
            const kKey = color === "white" ? "K" : "k";
            const qKey = color === "white" ? "Q" : "q";
            if (castling[kKey]) {
              const rook = board[homeRank][8];
              if (rook && rook.color === color && rook.kind === "rook" &&
                  !board[homeRank][6] && !board[homeRank][7] &&
                  !isSquareAttacked(board, 6, homeRank, enemy) &&
                  !isSquareAttacked(board, 7, homeRank, enemy)) {
                moves.push({
                  fromFile: 5, fromRank: homeRank, toFile: 7, toRank: homeRank, piece,
                  capture: null, promotion: null, castle: "king", rookFromFile: 8, rookToFile: 6,
                });
              }
            }
            if (castling[qKey]) {
              const rook = board[homeRank][1];
              if (rook && rook.color === color && rook.kind === "rook" &&
                  !board[homeRank][2] && !board[homeRank][3] && !board[homeRank][4] &&
                  !isSquareAttacked(board, 4, homeRank, enemy) &&
                  !isSquareAttacked(board, 3, homeRank, enemy)) {
                moves.push({
                  fromFile: 5, fromRank: homeRank, toFile: 3, toRank: homeRank, piece,
                  capture: null, promotion: null, castle: "queen", rookFromFile: 1, rookToFile: 4,
                });
              }
            }
          }
        }
      }
    }
    return moves;
  }

  function generateLegalMoves(board, color, meta) {
    const legal = [];
    for (const mv of generatePseudoLegalMoves(board, color, meta)) {
      const nextBoard = applyMoveObj(board, mv);
      if (!isKingInCheck(nextBoard, color)) {
        mv._nextBoard = nextBoard;
        legal.push(mv);
      }
    }
    return legal;
  }

  function moveKey(move) {
    if (!move) return "";
    return `${move.fromFile}${move.fromRank}${move.toFile}${move.toRank}${move.promotion || ""}`;
  }

  function sameMove(a, b) {
    return !!(a && b &&
      a.fromFile === b.fromFile && a.fromRank === b.fromRank &&
      a.toFile === b.toFile && a.toRank === b.toRank &&
      a.promotion === b.promotion);
  }

  function moveToCoordinates(move) {
    if (!move) return "";
    const p = move.promotion ? (move.promotion === "knight" ? "n" : move.promotion[0]) : "";
    return squareName(move.fromFile, move.fromRank) + squareName(move.toFile, move.toRank) + p;
  }

  function moveToDisplay(move) {
    if (!move) return "-- → --";
    return squareName(move.fromFile, move.fromRank).toUpperCase() + " → " + squareName(move.toFile, move.toRank).toUpperCase();
  }

  function moveToNotation(board, move, allLegal) {
    if (!move) return "--";
    const dest = squareName(move.toFile, move.toRank);
    let notation;
    if (move.castle === "king") {
      notation = "O-O";
    } else if (move.castle === "queen") {
      notation = "O-O-O";
    } else if (move.piece.kind === "pawn") {
      notation = move.capture ? `${FILE_NAMES[move.fromFile - 1]}x${dest}` : dest;
    } else {
      let disambig = "";
      if (allLegal) {
        let sameFile = false, sameRank = false, ambig = false;
        for (const other of allLegal) {
          if (other !== move && other.piece.kind === move.piece.kind &&
              other.toFile === move.toFile && other.toRank === move.toRank) {
            ambig = true;
            if (other.fromFile === move.fromFile) sameFile = true;
            if (other.fromRank === move.fromRank) sameRank = true;
          }
        }
        if (ambig) {
          if (!sameFile) disambig = FILE_NAMES[move.fromFile - 1];
          else if (!sameRank) disambig = String(move.fromRank);
          else disambig = squareName(move.fromFile, move.fromRank);
        }
      }
      notation = PIECE_LETTERS[move.piece.kind] + disambig + (move.capture ? "x" : "") + dest;
    }
    if (move.promotion) {
      notation += "=" + PIECE_LETTERS[move.promotion];
    }
    const nextBoard = move._nextBoard || applyMoveObj(board, move);
    const enemy = opposite(move.piece.color);
    if (isKingInCheck(nextBoard, enemy)) {
      const replies = generateLegalMoves(nextBoard, enemy, null);
      notation += replies.length === 0 ? "#" : "+";
    }
    return notation;
  }

  function normalizeCastlingUci(board, color, uci) {
    if (typeof uci !== "string") return uci;
    const lower = uci.toLowerCase();
    const homeRank = color === "white" ? 1 : (color === "black" ? 8 : null);
    if (board && homeRank) {
      const king = board[homeRank] && board[homeRank][5];
      if (king && king.color === color && king.kind === "king") {
        if (lower === `e${homeRank}h${homeRank}`) return `e${homeRank}g${homeRank}`;
        if (lower === `e${homeRank}a${homeRank}`) return `e${homeRank}c${homeRank}`;
      }
    } else {
      if (lower === "e1h1") return "e1g1";
      if (lower === "e1a1") return "e1c1";
      if (lower === "e8h8") return "e8g8";
      if (lower === "e8a8") return "e8c8";
    }
    return lower;
  }

  function resolveArrowSquares(mv, board) {
    if (!mv) return { from: null, to: null };
    let ff = mv.fromFile, fr = mv.fromRank, tf = mv.toFile, tr = mv.toRank;
    if (!ff || !fr || !tf || !tr) return { from: null, to: null };
    const piece = mv.piece || (board && board[fr] && board[fr][ff]);
    if (mv.castle === "king" || (piece && piece.kind === "king" && ff === 5 && (fr === 1 || fr === 8) && tr === fr && (tf === 8 || tf === 7))) {
      tf = 7; tr = fr;
    } else if (mv.castle === "queen" || (piece && piece.kind === "king" && ff === 5 && (fr === 1 || fr === 8) && tr === fr && (tf === 1 || tf === 3))) {
      tf = 3; tr = fr;
    }
    return { from: squareName(ff, fr), to: squareName(tf, tr) };
  }

  function findLegalMoveByUci(board, color, uci, meta) {
    if (typeof uci !== "string" || !board) return null;
    const norm = normalizeCastlingUci(board, color, uci);
    if (norm.length < 4) return null;
    const fromFile = norm.charCodeAt(0) - 96;
    const fromRank = parseInt(norm[1], 10);
    const toFile = norm.charCodeAt(2) - 96;
    const toRank = parseInt(norm[3], 10);
    const promoLetter = norm[4] || "";
    const promoMap = { q: "queen", r: "rook", b: "bishop", n: "knight" };
    const promotion = promoMap[promoLetter] || null;
    if (!inBounds(fromFile, fromRank) || !inBounds(toFile, toRank)) return null;

    const legal = generateLegalMoves(board, color, meta);
    for (const m of legal) {
      if (m.fromFile === fromFile && m.fromRank === fromRank &&
          m.toFile === toFile && m.toRank === toRank &&
          m.promotion === promotion) {
        return m;
      }
    }
    return null;
  }

  // ============================================================================
  // Tactical Safety & Move Ordering (faithful port of EngineCore safety layer)
  // ============================================================================
  function materialBalance(board) {
    let total = 0;
    for (let r = 1; r <= 8; r++) {
      for (let f = 1; f <= 8; f++) {
        const p = board[r][f];
        if (p && p.kind !== "king") {
          const v = PIECE_VALUES[p.kind] || 0;
          total += p.color === "white" ? v : -v;
        }
      }
    }
    return total;
  }

  function materialBalanceForSide(board, selectedSide) {
    const wb = materialBalance(board);
    return selectedSide === "white" ? wb : -wb;
  }

  function captureQuality(board, move) {
    if (!move.capture) return 0;
    const captured = MG_VALUE[move.capture.kind] || 0;
    const attacker = MG_VALUE[move.piece.kind] || 0;
    const nextBoard = move._nextBoard || applyMoveObj(board, move);
    const attacked = isSquareAttacked(nextBoard, move.toFile, move.toRank, opposite(move.piece.color));
    const defended = isSquareAttacked(nextBoard, move.toFile, move.toRank, move.piece.color);
    let q = captured * 16 - attacker;
    if (attacked) q -= attacker * (defended ? 0.45 : 1.0);
    return q;
  }

  function orderMoves(board, moves) {
    return [...moves].sort((a, b) => {
      const sa = (a.capture ? 1000000 + captureQuality(board, a) * 32 : 0) + (a.promotion ? 1800000 : 0);
      const sb = (b.capture ? 1000000 + captureQuality(board, b) * 32 : 0) + (b.promotion ? 1800000 : 0);
      return sb - sa;
    });
  }

  function rebindLegalCandidates(board, selectedSide, candidates, meta) {
    const legalByKey = new Map();
    const legal = generateLegalMoves(board, selectedSide, meta);
    for (const lm of legal) {
      legalByKey.set(moveKey(lm), lm);
    }
    const rebound = [];
    const seen = new Set();
    for (const cand of candidates || []) {
      const key = cand.move ? moveKey(cand.move) : null;
      const lm = key ? legalByKey.get(key) : null;
      if (lm && !seen.has(key)) {
        rebound.push(Object.assign({}, cand, { move: lm }));
        seen.add(key);
      }
    }
    return rebound;
  }

  function candidatePassesImmediateSafety(board, selectedSide, candidate) {
    if (!candidate || !candidate.move) {
      return { accepted: false, reason: "missing move" };
    }
    const nextBoard = candidate.move._nextBoard || applyMoveObj(board, candidate.move);
    if (isKingInCheck(nextBoard, selectedSide)) {
      return { accepted: false, reason: "leaves the king in check" };
    }
    const enemy = opposite(selectedSide);
    const replies = orderMoves(nextBoard, generateLegalMoves(nextBoard, enemy, null));
    if (replies.length === 0) return { accepted: true, reason: null };

    const replyLimit = Math.min(20, replies.length);
    const baseBalance = materialBalanceForSide(board, selectedSide);
    let worstDrop = 0;
    let queenCaptured = false;

    for (let i = 0; i < replyLimit; i++) {
      const reply = replies[i];
      const replyBoard = reply._nextBoard || applyMoveObj(nextBoard, reply);
      const legalResponses = generateLegalMoves(replyBoard, selectedSide, null);
      if (legalResponses.length === 0 && isKingInCheck(replyBoard, selectedSide)) {
        return { accepted: false, reason: "allows mate in one" };
      }
      const balanceAfterReply = materialBalanceForSide(replyBoard, selectedSide);
      const materialDrop = baseBalance - balanceAfterReply;
      if (materialDrop > worstDrop) worstDrop = materialDrop;
      if (reply.capture && reply.capture.color === selectedSide && reply.capture.kind === "queen") {
        queenCaptured = true;
      }
    }

    const score = Number(candidate.score) || 0;
    const relativeScore = selectedSide === "white" ? score : -score;
    const winningMate = relativeScore >= MATE_SCORE - 500;

    candidate.safetyPenalty = 0;
    candidate.safetyWarning = null;

    if (!winningMate && queenCaptured && worstDrop >= 300 && relativeScore < 350) {
      candidate.safetyPenalty = Math.max(candidate.safetyPenalty, Math.min(980, Math.max(520, worstDrop - 80)));
      candidate.safetyWarning = "queen exposed after the opponent's best reply";
    }
    if (!winningMate && worstDrop >= 700 && relativeScore < 450) {
      candidate.safetyPenalty = Math.max(candidate.safetyPenalty, 480);
      candidate.safetyWarning = candidate.safetyWarning || "large immediate material risk";
    }
    return { accepted: true, reason: candidate.safetyWarning };
  }

  function filterSafetyCandidates(board, selectedSide, candidates, meta) {
    const safe = [];
    const rejected = [];
    const rebound = rebindLegalCandidates(board, selectedSide, candidates, meta);

    for (const candidate of rebound) {
      const res = candidatePassesImmediateSafety(board, selectedSide, candidate);
      if (res.accepted) {
        candidate.safetyVerified = true;
        safe.push(candidate);
      } else {
        rejected.push({ move: candidate.move, reason: res.reason || "failed tactical safety check" });
      }
    }

    safe.sort((a, b) => {
      const fa = selectedSide === "white" ? (Number(a.score) || 0) : -(Number(a.score) || 0);
      const fb = selectedSide === "white" ? (Number(b.score) || 0) : -(Number(b.score) || 0);
      const adjA = fa - (Number(a.safetyPenalty) || 0);
      const adjB = fb - (Number(b.safetyPenalty) || 0);
      if (adjA === adjB) return fb - fa;
      return adjB - adjA;
    });

    return { safe, rejected };
  }

  function relativeCandidateScore(candidate, selectedSide) {
    const score = Number(candidate && candidate.score) || 0;
    return selectedSide === "white" ? score : -score;
  }

  function hashText(text) {
    const str = String(text || "");
    let hash = 0;
    for (let i = 0; i < str.length; i++) {
      hash = (hash * 131 + str.charCodeAt(i)) % 2147483647;
    }
    return hash;
  }

  function humanMoveAppeal(board, selectedSide, cand, eloSkill, meta, ply) {
    if (!board || !cand || !cand.move) return 0;
    const m = cand.move;
    const p = m.piece;
    const nextBoard = m._nextBoard || applyMoveObj(board, m);
    const enemy = opposite(selectedSide);
    let appeal = 0;

    const givesChk = isKingInCheck(nextBoard, enemy);
    if (givesChk) {
      appeal += eloSkill === "Beginner" ? 75 : (eloSkill === "Casual" ? 50 : 24);
    }
    if (m.castle) {
      appeal += eloSkill === "Beginner" ? 28 : 42;
    }
    if (m.capture) {
      const capVal = PIECE_VALUES[m.capture.kind] || 100;
      const attVal = PIECE_VALUES[p.kind] || 100;
      if (capVal >= attVal) {
        appeal += eloSkill === "Beginner" ? 55 : 35;
      } else if (eloSkill === "Beginner" || eloSkill === "Casual") {
        // Lower-rated players are tempted by captures/trades even when equal or questionable
        appeal += 22;
      }
    }

    const homeRank = selectedSide === "white" ? 1 : 8;
    const pawnHomeRank = selectedSide === "white" ? 2 : 7;
    const isOpening = (typeof ply === "number" ? ply : 12) <= 16;

    if (p.kind === "knight" || p.kind === "bishop") {
      if (m.fromRank === homeRank && m.toRank !== homeRank) {
        // Natural minor piece development toward center files c..f
        const centerDist = Math.abs(m.toFile - 4.5);
        appeal += (eloSkill === "Beginner" ? 28 : 38) - centerDist * 4;
      } else if ((m.toRank === homeRank) && !m.capture) {
        // Humans often dislike subtle retreating moves
        appeal -= (eloSkill === "Beginner" || eloSkill === "Casual") ? 35 : 14;
      }
    } else if (p.kind === "pawn") {
      const isCenterFile = m.toFile === 4 || m.toFile === 5;
      if (m.fromRank === pawnHomeRank && isCenterFile) {
        appeal += eloSkill === "Beginner" ? 40 : 32;
      } else if (isOpening && (m.fromFile === 1 || m.fromFile === 8 || m.fromFile === 7)) {
        // Beginners often push flank pawns (a3/h3/h6/a6) early; stronger players avoid wasting tempo
        appeal += eloSkill === "Beginner" ? 36 : (eloSkill === "Casual" ? 12 : -22);
      }
    } else if (p.kind === "queen") {
      if (isOpening && m.fromRank === homeRank && !m.capture) {
        // Early Queen sorties are common at Beginner/Casual, discouraged at Advanced+
        appeal += eloSkill === "Beginner" ? 26 : (eloSkill === "Casual" ? 8 : -28);
      }
    }

    return appeal;
  }

  function applyEloSkill(board, selectedSide, candidates, eloSkill, meta) {
    if (!eloSkill || eloSkill === "Full" || !candidates || candidates.length <= 1) {
      return candidates;
    }
    const profile = ELO_SKILL_PROFILES[eloSkill];
    if (!profile) return candidates;

    const pool = [];
    for (const c of candidates) {
      if (c && c.move) {
        const copy = Object.assign({}, c);
        delete copy.eloPrimary;
        delete copy.fullStrengthBest;
        delete copy.eloSkill;
        delete copy.eloLoss;
        delete copy.eloEstimated;
        pool.push(copy);
      }
    }
    if (pool.length <= 1) return pool;

    pool.sort((a, b) => {
      const ra = relativeCandidateScore(a, selectedSide);
      const rb = relativeCandidateScore(b, selectedSide);
      if (ra === rb) return moveKey(a.move) < moveKey(b.move) ? -1 : 1;
      return rb - ra;
    });

    const fullStrengthBest = pool[0];
    const bestRelative = relativeCandidateScore(fullStrengthBest, selectedSide);
    const isMateIn1 = bestRelative >= MATE_SCORE - 2;
    if (Math.abs(bestRelative) >= MATE_SCORE - 500) {
      // Stronger tiers always convert forced mates; Casual/Beginner only reliably convert obvious Mate-in-1 (most of the time)
      if (eloSkill !== "Casual" && eloSkill !== "Beginner") return pool;
      if (isMateIn1) {
        const mateSeed = hashText(`${boardHash(board, selectedSide)}:m1:${eloSkill}`);
        if (eloSkill === "Casual" || (mateSeed % 100) < 75) return pool;
      }
    }

    const ply = meta && typeof meta.ply === "number" ? meta.ply : ((meta && typeof meta.fullmove === "number") ? (meta.fullmove - 1) * 2 : 10);
    const minLoss = Number(profile.minimumLoss) || 0;
    const maxLoss = Number(profile.maximumLoss) || 0;
    const maxAllowedLoss = Number(profile.maxAllowedLoss) || maxLoss;
    const appealWeight = Number(profile.appealWeight) || 0.5;

    const metaKey = meta ? `${meta.castling ? "C" : ""}:${meta.enPassant || "-"}` : "";
    const seed = hashText(`${boardHash(board, selectedSide)}:${metaKey}:${selectedSide}:${eloSkill}`);
    const phaseRoll = seed % 100;

    // Human consistency varies by move (Claude 7 +200-300 Elo calibrated accuracy bands)
    let targetLoss;
    if (eloSkill === "Expert") {
      targetLoss = phaseRoll < 72 ? 0 : Math.min(maxLoss, 4 + (seed % 11));
    } else if (eloSkill === "Advanced") {
      targetLoss = phaseRoll < 52 ? Math.min(10, seed % 11) : (minLoss + (seed % Math.max(1, maxLoss - minLoss + 1)));
    } else if (eloSkill === "Intermediate") {
      targetLoss = phaseRoll < 38 ? Math.min(18, seed % 19) : (minLoss + (seed % Math.max(1, maxLoss - minLoss + 1)));
    } else if (eloSkill === "Casual") {
      targetLoss = phaseRoll < 28 ? Math.min(28, seed % 29) : (minLoss + (seed % Math.max(1, maxLoss - minLoss + 1)));
    } else {
      // Beginner (~850): develops cleanly more often, avoids instant mate blunders, errors mostly 85..240cp
      targetLoss = phaseRoll < 22 ? Math.min(45, seed % 46) : (minLoss + (seed % Math.max(1, maxLoss - minLoss + 1)));
    }

    let chosen = fullStrengthBest;
    let chosenObj = Infinity;

    for (const c of pool) {
      const rel = relativeCandidateScore(c, selectedSide);
      const loss = Math.max(0, bestRelative - rel);
      const pen = Number(c.safetyPenalty) || 0;
      const severeQueenHang = c.safetyWarning === "queen exposed after the opponent's best reply" || pen >= 520;
      const severeOtherHang = c.safetyWarning != null || pen >= 220;
      const mateLoss = c.verificationMateLoss === true || rel <= (-MATE_SCORE + 500);

      // Even Beginners try not to walk directly into forced checkmate or hand away a free Queen on most moves
      if (mateLoss) continue;
      if (eloSkill !== "Beginner" && severeQueenHang) continue;
      if (eloSkill === "Beginner" && severeQueenHang && (seed % 100) < 72) continue;
      if ((eloSkill === "Expert" || eloSkill === "Advanced" || eloSkill === "Intermediate") && severeOtherHang) continue;
      if (eloSkill === "Casual" && severeOtherHang && (seed % 100) < 60) continue;

      if (loss <= maxAllowedLoss) {
        const appeal = humanMoveAppeal(board, selectedSide, c, eloSkill, meta, ply);
        const maxApp = Math.max(8, Math.round(targetLoss * 0.35));
        const boundedAppeal = clamp(appeal * appealWeight, -16, maxApp);
        const moveJitter = (hashText(`${moveKey(c.move)}:${seed}`) % 15) - 7;
        // Minimize distance to targetLoss with bounded human-appeal preference so rating target isn't bypassed
        const obj = Math.abs(loss - targetLoss) - boundedAppeal + moveJitter;
        if (obj < chosenObj || (obj === chosenObj && moveKey(c.move) < moveKey(chosen.move))) {
          chosen = c;
          chosenObj = obj;
        }
      }
    }

    if (chosen !== fullStrengthBest) {
      chosen.eloPrimary = true;
      chosen.eloSkill = eloSkill;
      chosen.eloEstimated = profile.estimated;
      chosen.eloLoss = Math.max(0, bestRelative - relativeCandidateScore(chosen, selectedSide));
      fullStrengthBest.fullStrengthBest = true;
    }

    const reordered = [chosen];
    for (const c of pool) {
      if (c !== chosen) reordered.push(c);
    }
    return reordered;
  }

  // ============================================================================
  // OpeningBook (All 46 Named Grandmaster & Gambit Repertoire Lines)
  // ============================================================================
  const OpeningBook = {
    enabled: true,
    repertoireName: "Claude 7 Grandmaster Repertoire",
    lines: [
      { name: "Caro-Kann: Alien Gambit, 7.Bc4+ Mainline", styles: "Alien,Tal,Morphy,Aggressive,Normal", gambit: true, moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7", "f1c4", "e7e6", "g1f3", "f8d6", "d1e2", "h8e8", "f3e5"] },
      { name: "Caro-Kann: Alien Gambit, 7...Kg6 8.Qd3+", styles: "Alien,Tal,Morphy,Aggressive,Normal", gambit: true, moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7", "f1c4", "f7g6", "d1d3", "c8f5", "d3g3", "g6h7", "g1f3"] },
      { name: "Caro-Kann: Alien Gambit, 7...Ke8", styles: "Alien,Tal,Morphy,Aggressive,Normal", gambit: true, moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7", "f1c4", "f7e8", "g1f3", "c8f5", "f3e5"] },
      { name: "Caro-Kann: Alien Gambit, 7...Nd5", styles: "Alien,Tal,Morphy,Aggressive,Normal", gambit: true, moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7", "f1c4", "f6d5", "g1f3", "e7e6", "f3e5"] },
      { name: "Caro-Kann: Alien Gambit Declined (5...Bf5)", styles: "Alien,Tal,Aggressive,Normal", gambit: true, moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "c8f5", "f1c4", "e7e6", "d1e2", "h7h6", "g5f3"] },
      { name: "Caro-Kann: Alien Gambit Declined (5...e6)", styles: "Alien,Tal,Aggressive,Normal", gambit: true, moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "e7e6", "f1c4", "f8e7", "g1f3"] },
      { name: "Caro-Kann: Martian Gambit (Ne6 trap)", styles: "Alien,Tal,Aggressive,Normal", gambit: true, moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5e6", "c8e6", "g1f3"] },
      { name: "Italian: Evans Gambit Accepted", styles: "Morphy,Tal,Aggressive,Alien,Normal", gambit: true, moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "b2b4", "c5b4", "c2c3", "b4a5", "d2d4", "e5d4", "e1g1"] },
      { name: "Italian: Two Knights, Fried Liver Attack", styles: "Tal,Morphy,Aggressive,Alien,Normal", gambit: true, moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6", "f3g5", "d7d5", "e4d5", "f6d5", "g5f7", "e8f7", "d1f3"] },
      { name: "Italian: Traxler Counterattack", styles: "Alien,Tal,Aggressive,Normal", gambit: true, moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6", "f3g5", "f8c5", "g5f7", "c5f2", "e1f2", "f6e4", "f2g1", "d8h4"] },
      { name: "Sicilian: Smith-Morra Gambit", styles: "Tal,Morphy,Aggressive,Alien,Normal", gambit: true, moves: ["e2e4", "c7c5", "d2d4", "c5d4", "c2c3", "d4c3", "b1c3", "b8c6", "g1f3", "d7d6", "f1c4", "e7e6", "e1g1"] },
      { name: "Petrov: Stafford Gambit", styles: "Alien,Tal,Aggressive,Normal", gambit: true, moves: ["e2e4", "e7e5", "g1f3", "g8f6", "f3e5", "b8c6", "e5c6", "d7c6", "d2d3", "f8c5", "f1e2", "h7h5"] },
      { name: "King's Gambit: Kieseritzky Attack", styles: "Morphy,Tal,Aggressive,Normal", gambit: true, moves: ["e2e4", "e7e5", "f2f4", "e5f4", "g1f3", "g7g5", "h2h4", "g5g4", "f3e5", "g8f6", "d2d4"] },
      { name: "Vienna Gambit: Sharp Mainline", styles: "Tal,Aggressive,Morphy,Kasparov,Normal", gambit: true, moves: ["e2e4", "e7e5", "b1c3", "g8f6", "f2f4", "d7d5", "f4e5", "f6e4", "g1f3", "f8c5"] },
      { name: "Center Game: Danish Gambit Accepted", styles: "Morphy,Tal,Aggressive,Alien,Normal", gambit: true, moves: ["e2e4", "e7e5", "d2d4", "e5d4", "c2c3", "d4c3", "f1c4", "c3b2", "c1b2"] },
      { name: "Four Knights: Halloween Gambit", styles: "Alien,Tal,Aggressive,Normal", gambit: true, moves: ["e2e4", "e7e5", "g1f3", "b8c6", "b1c3", "g8f6", "f3e5", "c6e5", "d2d4"] },
      { name: "Queen's Pawn: Blackmar-Diemer Gambit", styles: "Tal,Morphy,Aggressive,Alien,Normal", gambit: true, moves: ["d2d4", "d7d5", "e2e4", "d5e4", "b1c3", "g8f6", "f2f3", "e4f3", "g1f3"] },
      { name: "Queen's Pawn: Englund Gambit", styles: "Alien,Tal,Aggressive,Normal", gambit: true, moves: ["d2d4", "e7e5", "d4e5", "b8c6", "g1f3", "d8e7", "c1f4", "e7b4"] },
      { name: "Ruy Lopez: Marshall Attack", styles: "Tal,Kasparov,Aggressive,Normal", gambit: true, moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7", "f1e1", "b7b5", "a4b3", "e8g8", "c2c3", "d7d5"] },
      { name: "Benko Gambit: Accepted", styles: "Tal,Kasparov,Aggressive,Normal", gambit: true, moves: ["d2d4", "g8f6", "c2c4", "c7c5", "d4d5", "b7b5", "c4b5", "a7a6", "b5a6", "c8a6", "b1c3", "d7d6"] },
      { name: "Budapest Gambit: Adler Variation", styles: "Tal,Aggressive,Alien,Normal", gambit: true, moves: ["d2d4", "g8f6", "c2c4", "e7e5", "d4e5", "f6g4", "c1f4", "b8c6", "g1f3", "f8b4"] },
      { name: "Ruy Lopez: Morphy Defense, Closed", styles: "Normal,Fischer,Karpov,Carlsen,Capablanca", moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7", "f1e1", "b7b5", "a4b3", "d7d6", "c2c3", "e8g8", "h2h3"] },
      { name: "Ruy Lopez: Berlin Defense", styles: "Defensive,Petrosian,Carlsen,Karpov", moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "g8f6", "e1g1", "f6e4", "d2d4", "e4d6", "b5c6", "d7c6", "d4e5", "d6f5", "d1d8", "e8d8"] },
      { name: "Ruy Lopez: Anti-Berlin 4.d3", styles: "Normal,Carlsen,Karpov", moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "g8f6", "d2d3", "f8c5", "c2c3", "e8g8", "e1g1", "d7d6"] },
      { name: "Ruy Lopez: Exchange Variation", styles: "Normal,Fischer,Capablanca", moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5c6", "d7c6", "e1g1", "f7f6", "d2d4", "e5d4", "f3d4", "c6c5", "d4b3"] },
      { name: "Ruy Lopez: Open Variation", styles: "Normal,Tal,Kasparov", moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f6e4", "d2d4", "b7b5", "a4b3", "d7d5", "d4e5", "c8e6"] },
      { name: "Ruy Lopez: Anti-Marshall 8.a4", styles: "Normal,Carlsen,Karpov", moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7", "f1e1", "b7b5", "a4b3", "e8g8", "a2a4", "c8b7"] },
      { name: "Italian Game: Giuoco Piano", styles: "Normal,Carlsen,Kasparov", moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "c2c3", "g8f6", "d2d4", "e5d4", "c3d4", "c5b4"] },
      { name: "Italian Game: Giuoco Pianissimo", styles: "Normal,Passive,Carlsen,Karpov", moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "d2d3", "g8f6", "c2c3", "d7d6", "e1g1", "e8g8", "f1e1"] },
      { name: "Scotch Game: Mieses Variation", styles: "Normal,Kasparov,Aggressive", moves: ["e2e4", "e7e5", "g1f3", "b8c6", "d2d4", "e5d4", "f3d4", "g8f6", "d4c6", "b7c6", "e4e5", "d8e7"] },
      { name: "Sicilian: Najdorf Mainline", styles: "Normal,Fischer,Kasparov,Tal", moves: ["e2e4", "c7c5", "g1f3", "d7d6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "a7a6", "c1e3", "e7e5", "d4b3", "c8e6", "f2f3"] },
      { name: "Sicilian: Dragon Yugoslav Attack", styles: "Aggressive,Fischer,Kasparov", moves: ["e2e4", "c7c5", "g1f3", "d7d6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "g7g6", "c1e3", "f8g7", "f2f3", "e8g8", "d1d2", "b8c6"] },
      { name: "Sicilian: Sveshnikov Variation", styles: "Normal,Kasparov,Carlsen", moves: ["e2e4", "c7c5", "g1f3", "b8c6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "e7e5", "d4b5", "d7d6", "c1g5", "a7a6"] },
      { name: "Sicilian: Alapin Variation", styles: "Normal,Carlsen,Karpov", moves: ["e2e4", "c7c5", "c2c3", "g8f6", "e4e5", "f6d5", "d2d4", "c5d4", "g1f3", "b8c6", "f1c4"] },
      { name: "Sicilian: Rossolimo Attack", styles: "Normal,Carlsen,Karpov", moves: ["e2e4", "c7c5", "g1f3", "b8c6", "f1b5", "g7g6", "b5c6", "d7c6", "d2d3", "f8g7"] },
      { name: "French Defense: Tarrasch Variation", styles: "Normal,Karpov,Carlsen", moves: ["e2e4", "e7e6", "d2d4", "d7d5", "b1d2", "g8f6", "e4e5", "f6d7", "f1d3", "c7c5", "c2c3"] },
      { name: "French Defense: Winawer Variation", styles: "Aggressive,Kasparov,Tal", moves: ["e2e4", "e7e6", "d2d4", "d7d5", "b1c3", "f8b4", "e4e5", "c7c5", "a2a3", "b4c3", "b2c3", "g8e7"] },
      { name: "Caro-Kann: Classical Variation", styles: "Normal,Karpov,Capablanca,Petrosian", moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "c8f5", "e4g3", "f5g6", "h2h4", "h7h6", "g1f3"] },
      { name: "Caro-Kann: Advance Short Variation", styles: "Normal,Carlsen,Karpov", moves: ["e2e4", "c7c6", "d2d4", "d7d5", "e4e5", "c8f5", "g1f3", "e7e6", "f1e2", "c6c5", "c1e3"] },
      { name: "Scandinavian: Mainline 3...Qd6", styles: "Normal,Defensive,Carlsen", moves: ["e2e4", "d7d5", "e4d5", "d8d5", "b1c3", "d5d6", "d2d4", "g8f6", "g1f3", "a7a6"] },
      { name: "Pirc Defence: Classical", styles: "Normal,Defensive", moves: ["e2e4", "d7d6", "d2d4", "g8f6", "b1c3", "g7g6", "g1f3", "f8g7", "f1e2", "e8g8", "e1g1"] },
      { name: "Queen's Gambit Declined: Orthodox", styles: "Normal,Capablanca,Karpov,Petrosian", moves: ["d2d4", "d7d5", "c2c4", "e7e6", "b1c3", "g8f6", "c1g5", "f8e7", "e2e3", "e8g8", "g1f3", "b8d7"] },
      { name: "Slav Defense: Mainline", styles: "Normal,Defensive,Petrosian,Carlsen", moves: ["d2d4", "d7d5", "c2c4", "c7c6", "g1f3", "g8f6", "b1c3", "d5c4", "a2a4", "c8f5", "e2e3", "e7e6"] },
      { name: "Semi-Slav: Meran Variation", styles: "Normal,Kasparov,Carlsen", moves: ["d2d4", "d7d5", "c2c4", "c7c6", "g1f3", "g8f6", "b1c3", "e7e6", "e2e3", "b8d7", "f1d3", "d5c4", "d3c4", "b7b5"] },
      { name: "Catalan Opening: Open Defence", styles: "Normal,Karpov,Carlsen,Petrosian", moves: ["d2d4", "g8f6", "c2c4", "e7e6", "g2g3", "d7d5", "f1g2", "d5c4", "g1f3", "f8e7", "e1g1", "e8g8"] },
      { name: "Nimzo-Indian: Rubinstein System", styles: "Normal,Karpov,Capablanca,Carlsen", moves: ["d2d4", "g8f6", "c2c4", "e7e6", "b1c3", "f8b4", "e2e3", "e8g8", "f1d3", "d7d5", "g1f3", "c7c5"] },
      { name: "Grunfeld Defense: Exchange", styles: "Aggressive,Kasparov,Fischer", moves: ["d2d4", "g8f6", "c2c4", "g7g6", "b1c3", "d7d5", "c4d5", "f6d5", "e2e4", "d5c3", "b2c3", "f8g7", "g1f3", "c7c5"] },
      { name: "King's Indian: Mar del Plata", styles: "Aggressive,Kasparov,Fischer,Tal", moves: ["d2d4", "g8f6", "c2c4", "g7g6", "b1c3", "f8g7", "e2e4", "d7d6", "g1f3", "e8g8", "f1e2", "e7e5", "e1g1", "b8c6"] },
      { name: "London System: Classical", styles: "Defensive,Passive,Carlsen", moves: ["d2d4", "d7d5", "g1f3", "g8f6", "c1f4", "e7e6", "e2e3", "f8d6", "f4g3", "e8g8", "f1d3", "c7c5"] },
      { name: "English Opening: Reversed Sicilian", styles: "Normal,Carlsen,Karpov", moves: ["c2c4", "e7e5", "b1c3", "g8f6", "g1f3", "b8c6", "g2g3", "f8b4", "f1g2", "e8g8", "e1g1"] },
      { name: "Reti Opening: Solid Setup", styles: "Normal,Passive,Petrosian,Carlsen", moves: ["g1f3", "d7d5", "c2c4", "e7e6", "g2g3", "g8f6", "f1g2", "f8e7", "e1g1", "e8g8"] },
    ],
    _indexed: null,

    _ensureIndex() {
      if (this._indexed) return this._indexed;
      const map = new Map();
      const startState = fenToBoardState(STD_START_FEN);
      for (let lineOrder = 0; lineOrder < this.lines.length; lineOrder++) {
        const line = this.lines[lineOrder];
        let workingBoard = cloneBoard(startState.board);
        let color = "white";
        for (let ply = 0; ply < line.moves.length; ply++) {
          const pHash = pieceHash(workingBoard) + ":" + color;
          if (!map.has(pHash)) map.set(pHash, []);
          map.get(pHash).push({
            lineOrder,
            line,
            nextUci: line.moves[ply],
            replyUci: line.moves[ply + 1] || null,
            plyIndex: ply,
          });
          const mv = this._applyUci(workingBoard, color, line.moves[ply]);
          if (!mv) break;
          workingBoard = mv;
          color = opposite(color);
        }
      }
      this._indexed = map;
      return map;
    },

    _applyUci(board, color, uci) {
      if (typeof uci !== "string" || uci.length < 4) return null;
      const fromFile = uci.charCodeAt(0) - 96;
      const fromRank = parseInt(uci[1], 10);
      const toFile = uci.charCodeAt(2) - 96;
      const toRank = parseInt(uci[3], 10);
      const promoMap = { q: "queen", r: "rook", b: "bishop", n: "knight" };
      const promo = promoMap[uci[4]] || null;
      if (!inBounds(fromFile, fromRank) || !inBounds(toFile, toRank)) return null;
      const piece = board[fromRank][fromFile];
      if (!piece || piece.color !== color) return null;
      const nextBoard = cloneBoard(board);
      nextBoard[fromRank][fromFile] = null;
      if (piece.kind === "pawn" && fromFile !== toFile && !board[toRank][toFile]) {
        nextBoard[fromRank][toFile] = null;
      }
      if (piece.kind === "king" && Math.abs(toFile - fromFile) === 2) {
        const rFrom = toFile > fromFile ? 8 : 1;
        const rTo = toFile > fromFile ? 6 : 4;
        const rook = nextBoard[fromRank][rFrom];
        nextBoard[fromRank][rFrom] = null;
        if (rook) nextBoard[fromRank][rTo] = { color: rook.color, kind: rook.kind };
      }
      nextBoard[toRank][toFile] = { color: piece.color, kind: promo || piece.kind };
      return nextBoard;
    },

    _matchesPlan(line, openingPlan) {
      if (!line || !openingPlan) return false;
      const n = String(line.name || "").toLowerCase();
      switch (openingPlan) {
        case "alien":
          return n.includes("alien gambit") || n.includes("martian gambit");
        case "evans":
          return n.includes("evans gambit") || n.includes("giuoco") || n.includes("italian");
        case "vienna":
          return n.includes("vienna");
        case "ruy":
          return n.includes("ruy lopez");
        case "scotch":
          return n.includes("scotch");
        case "queens_gambit":
          return n.includes("queen's gambit") || n.includes("catalan");
        case "london":
          return n.includes("london system");
        case "english":
          return n.includes("english opening");
        case "caro":
          return n.includes("caro-kann") || n.includes("slav");
        case "sicilian":
          return n.includes("sicilian");
        case "french":
          return n.includes("french");
        case "e5":
          return n.includes("ruy lopez") || n.includes("italian") || n.includes("scotch") || n.includes("king's knight");
        case "stafford":
          return n.includes("stafford") || n.includes("petrov");
        case "kid":
          return n.includes("king's indian") || n.includes("pirc");
        case "nimzo":
          return n.includes("nimzo-indian") || n.includes("queen's gambit declined");
        case "scandinavian":
          return n.includes("scandinavian");
        default:
          return false;
      }
    },

    findCandidates(board, selectedSide, options = {}) {
      if (!this.enabled || !board || !selectedSide) return null;
      const index = this._ensureIndex();
      const hits = index.get(pieceHash(board) + ":" + selectedSide);
      if (!hits || hits.length === 0) return null;

      const styleName = options.style || "Normal";
      const allowAnyGambit = options.allowGambitsAnyStyle !== false;
      const openingPlan = options.openingPlan || "";
      const aggressive = { Alien: true, Tal: true, Morphy: true, Aggressive: true, Kasparov: true };
      const solid = { Defensive: true, Passive: true, Petrosian: true, Karpov: true };
      const hasPlanHit = !!(openingPlan && hits.some((h) => this._matchesPlan(h.line, openingPlan)));

      const bestByUci = new Map();
      let bestGambitInfo = null;
      let bestGambitPriority = -Infinity;
      const C1 = getClaude1();

      for (const hit of hits) {
        let priority = 1000 - hit.lineOrder;
        if (hit.line.styles && hit.line.styles.includes(styleName)) priority += 500;
        if (hasPlanHit) {
          if (this._matchesPlan(hit.line, openingPlan)) priority += 1400;
          else priority -= 600;
        }
        if (hit.line.gambit) {
          if (openingPlan && openingPlan !== "alien" && this._matchesPlan(hit.line, openingPlan)) {
            priority += 260;
          } else if (aggressive[styleName]) {
            priority += (styleName === "Alien" || openingPlan === "alien") ? 450 : 220;
          } else if (allowAnyGambit) {
            priority += (styleName === "Normal" ? 200 : 120);
          } else if (solid[styleName]) {
            priority -= 300;
          } else {
            priority -= 80;
          }
        }
        const prev = bestByUci.get(hit.nextUci);
        if (!prev || priority > prev.priority) {
          const mv = findLegalMoveByUci(board, selectedSide, hit.nextUci, options.meta);
          if (mv) {
            const nextBoard = mv._nextBoard || applyMoveObj(board, mv);
            const reply = hit.replyUci ? findLegalMoveByUci(nextBoard, opposite(selectedSide), hit.replyUci, null) : null;
            let evalScore = materialBalance(nextBoard);
            if (C1 && !C1.isRunning()) {
              const s = C1.evaluate(boardToFen(nextBoard, opposite(selectedSide), null), styleName);
              if (typeof s === "number") evalScore = s;
            }
            const cand = {
              move: mv,
              reply,
              score: evalScore,
              depth: 0,
              book: true,
              gambit: hit.line.gambit === true,
              opening: hit.line.name,
              repertoire: this.repertoireName,
              linePly: hit.plyIndex,
              line: reply ? [moveToCoordinates(mv), moveToCoordinates(reply)] : [moveToCoordinates(mv)],
            };
            bestByUci.set(hit.nextUci, { candidate: cand, priority });
            if (hit.line.gambit && priority > bestGambitPriority) {
              bestGambitPriority = priority;
              bestGambitInfo = { uci: hit.nextUci, name: hit.line.name };
            }
          }
        }
      }

      const ranked = Array.from(bestByUci.values()).sort((a, b) => b.priority - a.priority);
      if (ranked.length === 0) return null;

      const candidates = ranked.slice(0, TOP_MOVE_COUNT).map((x) => x.candidate);
      return {
        candidates,
        info: {
          depth: 0,
          nodes: 0,
          elapsed: 0,
          timedOut: false,
          provider: "Opening Book",
          book: true,
          opening: candidates[0].opening,
          openingName: candidates[0].opening,
          gambit: bestGambitInfo,
          gambitPlayed: candidates[0].gambit === true,
          repertoire: this.repertoireName,
          tacticalVerified: true,
        },
      };
    },
  };

  const OPENING_PLANS_WHITE_VARIETY = ["evans", "vienna", "ruy", "scotch", "queens_gambit", "london", "english"];
  const OPENING_PLANS_BLACK_VARIETY = ["sicilian", "french", "e5", "stafford", "kid", "nimzo", "scandinavian"];

  function generateOpeningPlan(side, style, seedInput) {
    const color = side === "black" ? "black" : "white";
    let r1;
    let r2;
    if (typeof seedInput === "number" && Number.isFinite(seedInput)) {
      const h1 = (Math.imul(Math.floor(seedInput) ^ 0x9e3779b9, 2654435761) >>> 0);
      const h2 = (Math.imul(h1 ^ 0x85ebca6b, 2246822519) >>> 0);
      r1 = (h1 % 10000) / 10000;
      r2 = (h2 % 10000) / 10000;
    } else {
      r1 = Math.random();
      r2 = Math.random();
    }
    if (color === "white") {
      if (style === "Alien") return "alien";
      if (r1 < 0.58) return "alien";
      const idx = Math.floor(r2 * OPENING_PLANS_WHITE_VARIETY.length) % OPENING_PLANS_WHITE_VARIETY.length;
      return OPENING_PLANS_WHITE_VARIETY[idx];
    }
    if (r1 < 0.58) return "caro";
    const idx = Math.floor(r2 * OPENING_PLANS_BLACK_VARIETY.length) % OPENING_PLANS_BLACK_VARIETY.length;
    return OPENING_PLANS_BLACK_VARIETY[idx];
  }

  // Exact actual-move ECO opening prefixes (strictly ordered; defining ply must have been played)
  const ACTUAL_OPENING_TABLE = [
    // Caro-Kann family (never mislabel pre-Ng5 positions as Alien Gambit)
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7", "f1c4", "f7g6"], name: "Caro-Kann: Alien Gambit, 7...Kg6" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7", "f1c4", "e7e6"], name: "Caro-Kann: Alien Gambit, 7.Bc4+ e6" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7", "f1c4"], name: "Caro-Kann: Alien Gambit, 7.Bc4+" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7"], name: "Caro-Kann: Alien Gambit (6...Kxf7)" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5f7"], name: "Caro-Kann: Alien Gambit (Nxf7)" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5e6"], name: "Caro-Kann: Martian Gambit (Ne6)" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "c8f5"], name: "Caro-Kann: Alien Gambit Declined (5...Bf5)" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "e7e6"], name: "Caro-Kann: Alien Gambit Declined (5...e6)" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5"], name: "Caro-Kann: Alien Gambit" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4f6"], name: "Caro-Kann: Tartakower Variation" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6"], name: "Caro-Kann: Nimzowitsch-Larsen Line" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "c8f5"], name: "Caro-Kann: Classical Variation" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "b8d7"], name: "Caro-Kann: Karpov Variation" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4"], name: "Caro-Kann Defense: Main Line" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4"], name: "Caro-Kann Defense: Main Line" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "b1c3"], name: "Caro-Kann Defense" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "e4e5", "c8f5"], name: "Caro-Kann: Advance Variation" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "e4e5"], name: "Caro-Kann: Advance Variation" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5", "e4d5", "c6d5"], name: "Caro-Kann: Exchange Variation" },
    { moves: ["e2e4", "c7c6", "b1c3", "d7d5", "g1f3"], name: "Caro-Kann: Two Knights Attack" },
    { moves: ["e2e4", "c7c6", "g1f3", "d7d5", "b1c3"], name: "Caro-Kann: Two Knights Attack" },
    { moves: ["e2e4", "c7c6", "d2d4", "d7d5"], name: "Caro-Kann Defense" },
    { moves: ["e2e4", "c7c6"], name: "Caro-Kann Defense" },

    // Italian / Fried Liver / Traxler / Evans
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "b2b4", "c5b4"], name: "Italian: Evans Gambit Accepted" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "b2b4"], name: "Italian: Evans Gambit" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "c2c3", "g8f6", "d2d4"], name: "Italian Game: Giuoco Piano" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "d2d3"], name: "Italian Game: Giuoco Pianissimo" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5"], name: "Italian Game: Giuoco Piano" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6", "f3g5", "f8c5"], name: "Italian: Traxler Counterattack" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6", "f3g5", "d7d5", "e4d5", "f6d5", "g5f7"], name: "Italian: Two Knights, Fried Liver Attack" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6", "f3g5", "d7d5", "e4d5", "f6d5"], name: "Italian: Two Knights, Fried Liver Line" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6", "f3g5"], name: "Italian: Two Knights, Knight Attack" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6"], name: "Italian Game: Two Knights Defense" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4"], name: "Italian Game" },

    // Ruy Lopez
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7", "f1e1", "b7b5", "a4b3", "e8g8", "c2c3", "d7d5"], name: "Ruy Lopez: Marshall Attack" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f6e4"], name: "Ruy Lopez: Open Variation" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7"], name: "Ruy Lopez: Closed Variation" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5c6"], name: "Ruy Lopez: Exchange Variation" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6"], name: "Ruy Lopez: Morphy Defense" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "g8f6", "d2d3"], name: "Ruy Lopez: Anti-Berlin" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "g8f6"], name: "Ruy Lopez: Berlin Defense" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1b5"], name: "Ruy Lopez" },

    // Scotch / Four Knights / Petrov / Vienna / King's Gambit / Center Game
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "b1c3", "g8f6", "f3e5"], name: "Four Knights: Halloween Gambit" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "b1c3", "g8f6"], name: "Four Knights Game" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "d2d4", "e5d4", "f3d4"], name: "Scotch Game" },
    { moves: ["e2e4", "e7e5", "g1f3", "b8c6", "d2d4"], name: "Scotch Game" },
    { moves: ["e2e4", "e7e5", "g1f3", "g8f6", "f3e5", "b8c6"], name: "Petrov: Stafford Gambit" },
    { moves: ["e2e4", "e7e5", "g1f3", "g8f6"], name: "Petrov's Defense" },
    { moves: ["e2e4", "e7e5", "b1c3", "g8f6", "f2f4"], name: "Vienna Gambit" },
    { moves: ["e2e4", "e7e5", "b1c3"], name: "Vienna Game" },
    { moves: ["e2e4", "e7e5", "f2f4", "e5f4", "g1f3", "g7g5"], name: "King's Gambit Accepted" },
    { moves: ["e2e4", "e7e5", "f2f4"], name: "King's Gambit" },
    { moves: ["e2e4", "e7e5", "d2d4", "e5d4", "c2c3", "d4c3", "f1c4"], name: "Center Game: Danish Gambit" },
    { moves: ["e2e4", "e7e5", "d2d4"], name: "Center Game" },
    { moves: ["e2e4", "e7e5", "g1f3"], name: "King's Knight Opening" },
    { moves: ["e2e4", "e7e5"], name: "King's Pawn Game" },

    // Sicilian Defense
    { moves: ["e2e4", "c7c5", "d2d4", "c5d4", "c2c3"], name: "Sicilian: Smith-Morra Gambit" },
    { moves: ["e2e4", "c7c5", "c2c3"], name: "Sicilian: Alapin Variation" },
    { moves: ["e2e4", "c7c5", "g1f3", "b8c6", "f1b5"], name: "Sicilian: Rossolimo Attack" },
    { moves: ["e2e4", "c7c5", "g1f3", "d7d6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "a7a6"], name: "Sicilian: Najdorf Variation" },
    { moves: ["e2e4", "c7c5", "g1f3", "d7d6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "g7g6"], name: "Sicilian: Dragon Variation" },
    { moves: ["e2e4", "c7c5", "g1f3", "b8c6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "e7e5"], name: "Sicilian: Sveshnikov Variation" },
    { moves: ["e2e4", "c7c5", "g1f3", "d7d6", "d2d4", "c5d4", "f3d4"], name: "Sicilian Defense: Open" },
    { moves: ["e2e4", "c7c5", "g1f3", "b8c6", "d2d4", "c5d4", "f3d4"], name: "Sicilian Defense: Open" },
    { moves: ["e2e4", "c7c5"], name: "Sicilian Defense" },

    // French / Scandinavian / Pirc / Alekhine / Modern
    { moves: ["e2e4", "e7e6", "d2d4", "d7d5", "b1c3", "f8b4"], name: "French: Winawer Variation" },
    { moves: ["e2e4", "e7e6", "d2d4", "d7d5", "b1d2"], name: "French: Tarrasch Variation" },
    { moves: ["e2e4", "e7e6", "d2d4", "d7d5", "e4e5"], name: "French: Advance Variation" },
    { moves: ["e2e4", "e7e6", "d2d4", "d7d5"], name: "French Defense" },
    { moves: ["e2e4", "e7e6"], name: "French Defense" },
    { moves: ["e2e4", "d7d5", "e4d5", "d8d5"], name: "Scandinavian Defense" },
    { moves: ["e2e4", "d7d5"], name: "Scandinavian Defense" },
    { moves: ["e2e4", "d7d6", "d2d4", "g8f6", "b1c3", "g7g6"], name: "Pirc Defense" },
    { moves: ["e2e4", "g8f6"], name: "Alekhine's Defense" },
    { moves: ["e2e4", "g7g6"], name: "Modern Defense" },
    { moves: ["e2e4"], name: "King's Pawn Opening" },

    // Queen's Pawn openings
    { moves: ["d2d4", "e7e5"], name: "Queen's Pawn: Englund Gambit" },
    { moves: ["d2d4", "d7d5", "e2e4", "d5e4", "b1c3"], name: "Queen's Pawn: Blackmar-Diemer Gambit" },
    { moves: ["d2d4", "d7d5", "c1f4"], name: "London System" },
    { moves: ["d2d4", "d7d5", "g1f3", "g8f6", "c1f4"], name: "London System" },
    { moves: ["d2d4", "g8f6", "c2c4", "e7e5"], name: "Budapest Gambit" },
    { moves: ["d2d4", "g8f6", "c2c4", "c7c5", "d4d5", "b7b5"], name: "Benko Gambit" },
    { moves: ["d2d4", "g8f6", "c2c4", "e7e6", "g2g3"], name: "Catalan Opening" },
    { moves: ["d2d4", "g8f6", "c2c4", "e7e6", "b1c3", "f8b4"], name: "Nimzo-Indian Defense" },
    { moves: ["d2d4", "g8f6", "c2c4", "g7g6", "b1c3", "d7d5"], name: "Grunfeld Defense" },
    { moves: ["d2d4", "g8f6", "c2c4", "g7g6", "b1c3", "f8g7"], name: "King's Indian Defense" },
    { moves: ["d2d4", "d7d5", "c2c4", "c7c6", "g1f3", "g8f6", "b1c3", "e7e6"], name: "Semi-Slav Defense" },
    { moves: ["d2d4", "d7d5", "c2c4", "c7c6"], name: "Slav Defense" },
    { moves: ["d2d4", "d7d5", "c2c4", "e7e6"], name: "Queen's Gambit Declined" },
    { moves: ["d2d4", "d7d5", "c2c4", "d5c4"], name: "Queen's Gambit Accepted" },
    { moves: ["d2d4", "d7d5", "c2c4"], name: "Queen's Gambit" },
    { moves: ["d2d4", "f7f5"], name: "Dutch Defense" },
    { moves: ["d2d4", "d7d5"], name: "Queen's Pawn Game" },
    { moves: ["d2d4", "g8f6"], name: "Indian Defense" },
    { moves: ["d2d4"], name: "Queen's Pawn Opening" },

    // Flank openings
    { moves: ["c2c4", "e7e5"], name: "English Opening: Reversed Sicilian" },
    { moves: ["c2c4"], name: "English Opening" },
    { moves: ["g1f3", "d7d5", "c2c4"], name: "Reti Opening" },
    { moves: ["g1f3", "d7d5"], name: "Reti Opening" },
    { moves: ["g1f3"], name: "Zukertort Opening" },
    { moves: ["b2b3"], name: "Nimzowitsch-Larsen Attack" },
    { moves: ["f2f4"], name: "Bird's Opening" },
    { moves: ["b2b4"], name: "Polish (Orangutan) Opening" },
  ];

  function pieceMatches(board, sq, color, kind) {
    const c = squareCoordinates(sq);
    if (!c) return false;
    const p = board[c.rank][c.file];
    return !!(p && p.color === color && p.kind === kind);
  }

  function sanitizeBookOpeningName(name, board, cleanUcis) {
    if (!name) return null;
    const low = name.toLowerCase();
    // Never label Alien/Martian Gambit unless the defining sacrifice/Ng5 move has actually been played
    if (low.includes("alien gambit") || low.includes("martian gambit")) {
      const hasNg5 = cleanUcis
        ? cleanUcis.includes("e4g5")
        : (pieceMatches(board, "g5", "white", "knight") || pieceMatches(board, "f7", "white", "knight") || pieceMatches(board, "e6", "white", "knight"));
      if (!hasNg5) return "Caro-Kann Defense: Main Line";
      if (low.includes("declined") && !pieceMatches(board, "e6", "black", "pawn")) {
        return "Caro-Kann: Alien Gambit";
      }
      if (low.includes("martian") && !pieceMatches(board, "e6", "white", "knight")) {
        return "Caro-Kann: Alien Gambit";
      }
    }
    if (low.includes("fried liver")) {
      const hasNxf7 = cleanUcis ? cleanUcis.includes("g5f7") : pieceMatches(board, "f7", "white", "knight");
      if (!hasNxf7) return "Italian Game: Two Knights Defense";
    }
    if (low.includes("evans gambit") && !pieceMatches(board, "b4", "white", "pawn") && !pieceMatches(board, "b4", "black", "bishop")) {
      return "Italian Game: Giuoco Piano";
    }
    if (low.includes("stafford gambit") && !pieceMatches(board, "c6", "black", "knight") && !pieceMatches(board, "c6", "black", "pawn")) {
      return "Petrov's Defense";
    }
    return name;
  }

  function detectOpening(board, sideToMove, fen, ucis) {
    if (!board) return "Waiting for position";

    const cleanUcis = Array.isArray(ucis)
      ? ucis.map((u) => normalizeCastlingUci(null, null, String(u || "").toLowerCase()))
      : null;

    if (cleanUcis && cleanUcis.length === 0 && pieceHash(board) === pieceHash(fenToBoardState(STD_START_FEN).board)) {
      return "Starting Position";
    }

    // 1) Exact played-move prefix match first (highest precision; unaffected by Elo/Style)
    let matchedPrefixLen = 0;
    let matchedPrefixName = null;
    if (cleanUcis && cleanUcis.length > 0) {
      for (const entry of ACTUAL_OPENING_TABLE) {
        if (entry.moves.length > cleanUcis.length) continue;
        let allMatch = true;
        for (let i = 0; i < entry.moves.length; i++) {
          if (cleanUcis[i] !== entry.moves[i]) {
            allMatch = false;
            break;
          }
        }
        if (allMatch && entry.moves.length > matchedPrefixLen) {
          matchedPrefixLen = entry.moves.length;
          matchedPrefixName = entry.name;
        }
      }
    }

    // Exact match through all played moves
    if (cleanUcis && matchedPrefixName && matchedPrefixLen === cleanUcis.length) {
      return matchedPrefixName;
    }

    // 2) Exact transposition-safe FEN lookup from BOOKNAMES (with premature-gambit guard)
    const C1 = getClaude1();
    if (C1 && !C1.isRunning() && fen) {
      const bookName = sanitizeBookOpeningName(C1.openingName(fen), board, cleanUcis);
      if (bookName) return bookName;
    }

    // 3) If moves diverged from an established opening prefix (e.g. lower Elo deviated off theory),
    // return the actual verified prefix opening if at least 2 plies matched, NEVER a future unplayed gambit
    if (matchedPrefixName && matchedPrefixLen >= 2) {
      return matchedPrefixName;
    }

    // 4) Verified board-structure fallback when FEN was loaded without full move history
    if (pieceMatches(board, "e4", "white", "pawn") && pieceMatches(board, "c5", "black", "pawn")) return "Sicilian Defense";
    if (pieceMatches(board, "e4", "white", "pawn") && pieceMatches(board, "e6", "black", "pawn")) return "French Defense";
    if (pieceMatches(board, "e4", "white", "pawn") && pieceMatches(board, "c6", "black", "pawn")) return "Caro-Kann Defense";
    if (pieceMatches(board, "e4", "white", "pawn") && pieceMatches(board, "d5", "black", "pawn")) return "Scandinavian Defense";
    if (pieceMatches(board, "d4", "white", "pawn") && pieceMatches(board, "f6", "black", "knight") && pieceMatches(board, "c4", "white", "pawn") && pieceMatches(board, "e6", "black", "pawn") && pieceMatches(board, "g3", "white", "pawn")) return "Catalan Opening";
    if (pieceMatches(board, "d4", "white", "pawn") && pieceMatches(board, "f6", "black", "knight") && pieceMatches(board, "c4", "white", "pawn") && pieceMatches(board, "e6", "black", "pawn") && pieceMatches(board, "b4", "black", "bishop")) return "Nimzo-Indian Defense";
    if (pieceMatches(board, "d4", "white", "pawn") && pieceMatches(board, "f6", "black", "knight") && pieceMatches(board, "c4", "white", "pawn") && pieceMatches(board, "g6", "black", "pawn") && pieceMatches(board, "d5", "black", "pawn")) return "Grunfeld Defense";
    if (pieceMatches(board, "d4", "white", "pawn") && pieceMatches(board, "d5", "black", "pawn") && pieceMatches(board, "c4", "white", "pawn") && pieceMatches(board, "c6", "black", "pawn")) return "Slav Defense";
    if (pieceMatches(board, "d4", "white", "pawn") && pieceMatches(board, "d5", "black", "pawn") && pieceMatches(board, "c4", "white", "pawn")) return "Queen's Gambit";
    if (pieceMatches(board, "d4", "white", "pawn") && pieceMatches(board, "f5", "black", "pawn")) return "Dutch Defense";
    if (pieceMatches(board, "e4", "white", "pawn") && pieceMatches(board, "e5", "black", "pawn") && pieceMatches(board, "f4", "white", "pawn")) return "King's Gambit";
    if (pieceMatches(board, "e4", "white", "pawn") && pieceMatches(board, "e5", "black", "pawn") && pieceMatches(board, "c3", "white", "knight")) return "Vienna Game";
    if (pieceMatches(board, "e4", "white", "pawn") && pieceMatches(board, "e5", "black", "pawn") && pieceMatches(board, "f3", "white", "knight") && pieceMatches(board, "f6", "black", "knight")) return "Petrov's Defense";
    if (pieceMatches(board, "e4", "white", "pawn") && pieceMatches(board, "e5", "black", "pawn") && pieceMatches(board, "f3", "white", "knight") && pieceMatches(board, "c6", "black", "knight") && pieceMatches(board, "b5", "white", "bishop")) return "Ruy Lopez";
    if (pieceMatches(board, "e4", "white", "pawn") && pieceMatches(board, "e5", "black", "pawn") && pieceMatches(board, "f3", "white", "knight") && pieceMatches(board, "c6", "black", "knight") && pieceMatches(board, "c4", "white", "bishop")) return "Italian Game";
    if (pieceMatches(board, "e4", "white", "pawn") && pieceMatches(board, "e5", "black", "pawn") && pieceMatches(board, "f3", "white", "knight") && pieceMatches(board, "c6", "black", "knight") && pieceMatches(board, "d4", "white", "pawn")) return "Scotch Game";
    if (pieceMatches(board, "d4", "white", "pawn") && pieceMatches(board, "f3", "white", "knight") && pieceMatches(board, "f4", "white", "bishop")) return "London System";
    if (pieceMatches(board, "d4", "white", "pawn") && pieceMatches(board, "c4", "white", "pawn") && pieceMatches(board, "f6", "black", "knight") && pieceMatches(board, "g6", "black", "pawn")) return "King's Indian Defense";
    if (pieceMatches(board, "c4", "white", "pawn") && !pieceMatches(board, "d4", "white", "pawn") && !pieceMatches(board, "e4", "white", "pawn")) return "English Opening";
    if (pieceMatches(board, "f3", "white", "knight") && pieceMatches(board, "d5", "black", "pawn") && !pieceMatches(board, "d4", "white", "pawn")) return "Reti Opening";
    if (pieceMatches(board, "e4", "white", "pawn") && pieceMatches(board, "e5", "black", "pawn")) return "King's Pawn Game";
    if (pieceMatches(board, "d4", "white", "pawn") && pieceMatches(board, "d5", "black", "pawn")) return "Queen's Pawn Game";
    if (matchedPrefixName) return matchedPrefixName;
    if (pieceHash(board) === pieceHash(fenToBoardState(STD_START_FEN).board)) return "Starting Position";
    return "Unclassified";
  }

  function detectOpeningInfo(board, sideToMove, fen, ucis, chosenCand, searchInfo) {
    const name = detectOpening(board, sideToMove, fen, ucis);
    const low = String(name || "").toLowerCase();
    const recognizedGambit =
      low.includes("gambit") ||
      low.includes("fried liver") ||
      low.includes("traxler") ||
      low.includes("marshall attack");

    let activeGambit = null;
    if (searchInfo && searchInfo.gambit && chosenCand && chosenCand.uci) {
      const gambitUci = normalizeCastlingUci(board, sideToMove, searchInfo.gambit.uci);
      if (chosenCand.uci === gambitUci) {
        activeGambit = { uci: gambitUci, name: searchInfo.gambit.name };
      }
    }

    const isGambit = !!(recognizedGambit || activeGambit || (chosenCand && chosenCand.book && chosenCand.gambit));
    const displayText = activeGambit ? activeGambit.name : name;
    let openingTag = null;
    if (displayText && displayText !== "Waiting for position" && displayText !== "Starting Position" && displayText !== "Unclassified") {
      openingTag = {
        text: String(displayText).toUpperCase(),
        uci: activeGambit ? activeGambit.uci : (chosenCand && chosenCand.uci ? chosenCand.uci : ""),
        warm: isGambit,
        isGambit,
      };
    }

    return { name, isGambit, activeGambit, openingTag };
  }

  // ============================================================================
  // Tactical Threat Scanner (100% preserved logic)
  // ============================================================================
  function scanThreats(board, selectedSide, meta) {
    if (!board) {
      return { inCheck: false, attacked: [], hanging: [], targets: [], bestCapture: null };
    }
    const enemy = opposite(selectedSide);
    const attacked = [];
    const hanging = [];
    const targets = [];

    for (let r = 1; r <= 8; r++) {
      for (let f = 1; f <= 8; f++) {
        const piece = board[r][f];
        if (!piece) continue;
        const desc = `${piece.kind.toUpperCase()} on ${squareName(f, r).toUpperCase()}`;
        const val = PIECE_VALUES[piece.kind] || 0;
        if (piece.color === selectedSide) {
          if (isSquareAttacked(board, f, r, enemy)) {
            attacked.push({ value: val, text: desc, square: squareName(f, r) });
            if (!isSquareAttacked(board, f, r, selectedSide)) {
              hanging.push({ value: val, text: desc, square: squareName(f, r) });
            }
          }
        } else if (isSquareAttacked(board, f, r, selectedSide)) {
          targets.push({ value: val, text: desc, square: squareName(f, r) });
        }
      }
    }

    attacked.sort((a, b) => b.value - a.value);
    hanging.sort((a, b) => b.value - a.value);
    targets.sort((a, b) => b.value - a.value);

    let bestCapture = null;
    let bestCaptureGain = -Infinity;
    const legal = generateLegalMoves(board, selectedSide, meta);
    for (const mv of legal) {
      if (mv.capture) {
        const gain = (PIECE_VALUES[mv.capture.kind] || 0) - (PIECE_VALUES[mv.piece.kind] || 0) * 0.18;
        if (gain > bestCaptureGain) {
          bestCaptureGain = gain;
          bestCapture = mv;
        }
      }
    }

    return {
      inCheck: isKingInCheck(board, selectedSide),
      attacked,
      hanging,
      targets,
      bestCapture,
      bestCaptureDisplay: bestCapture ? `${moveToDisplay(bestCapture)}   (${moveToNotation(board, bestCapture, legal)})` : null,
    };
  }

  // ============================================================================
  // FairPlay Layer (Advisory-only Pacing, Variance & Self-Test)
  // ============================================================================
  const FairPlay = {
    mode: "Off",
    modeOrder: ["Off", "Balanced", "Strict"],
    advisoryOnly: true,
    modeProfiles: {
      Off:      { label: "OFF",      bookMin: 0,    bookMax: 0,    baseMin: 0,    baseMax: 0,    complexBonus: 0,    maxHumanLossCp: 0,  varianceChance: 0,    lowClockSec: 0 },
      Balanced: { label: "BALANCED", bookMin: 0.32, bookMax: 1.25, baseMin: 0.85, baseMax: 2.65, complexBonus: 0.75, maxHumanLossCp: 20, varianceChance: 0.22, lowClockSec: 0.14 },
      Strict:   { label: "STRICT",   bookMin: 0.55, bookMax: 1.85, baseMin: 1.35, baseMax: 3.90, complexBonus: 1.15, maxHumanLossCp: 35, varianceChance: 0.34, lowClockSec: 0.22 },
    },
    lastDelay: 0,
    lastHumanized: false,

    getProfile(modeOverride) {
      const m = modeOverride || this.mode || "Off";
      return { profile: this.modeProfiles[m] || this.modeProfiles.Off, activeMode: m };
    },

    computeThinkDelay(ctx = {}) {
      const { profile, activeMode } = this.getProfile(ctx.mode);
      if (activeMode === "Off") return 0;
      const u = typeof ctx.randomUnit === "number" ? clamp(ctx.randomUnit, 0, 1) : Math.random();
      const isSimple = ctx.isBook === true || ctx.isForced === true || (ctx.moveCount != null && ctx.moveCount <= 2);
      let targetTotal;
      if (isSimple) {
        targetTotal = profile.bookMin + (profile.bookMax - profile.bookMin) * u;
      } else {
        targetTotal = profile.baseMin + (profile.baseMax - profile.baseMin) * u;
        if (ctx.sharpPosition) targetTotal += profile.complexBonus * (0.4 + 0.6 * u);
        if (typeof ctx.ply === "number" && ctx.ply <= 8) targetTotal *= 0.78;
      }
      const myClock = ctx.myClock;
      if (typeof myClock === "number" && myClock > 0) {
        if (myClock < 8) {
          targetTotal = Math.min(targetTotal, profile.lowClockSec);
        } else if (myClock < 25) {
          targetTotal = Math.min(targetTotal, activeMode === "Strict" ? 1.15 : 0.75);
        }
      }
      const alreadySpent = Number(ctx.searchElapsed) || 0;
      return Math.max(0, targetTotal - alreadySpent);
    },

    applyMoveHumanization(board, selectedSide, safeCandidates, info, rngUnit, modeOverride, eloSkillOverride) {
      this.lastHumanized = false;
      const { profile, activeMode } = this.getProfile(modeOverride);
      if (activeMode === "Off" || !safeCandidates || safeCandidates.length < 2) return safeCandidates;
      if (eloSkillOverride && eloSkillOverride !== "Full") return safeCandidates;
      if (info && info.book) return safeCandidates;

      const best = safeCandidates[0];
      if (!best || !best.move) return safeCandidates;
      const bestRel = relativeCandidateScore(best, selectedSide);
      if (Math.abs(bestRel) >= MATE_SCORE - 500) return safeCandidates;

      const viable = [];
      for (let i = 1; i < safeCandidates.length; i++) {
        const cand = safeCandidates[i];
        const rel = relativeCandidateScore(cand, selectedSide);
        const loss = bestRel - rel;
        if (Math.abs(rel) < MATE_SCORE - 500 && loss <= profile.maxHumanLossCp) {
          viable.push(cand);
        }
      }
      if (viable.length === 0) return safeCandidates;

      const roll = typeof rngUnit === "number" ? rngUnit : Math.random();
      if (roll > profile.varianceChance) return safeCandidates;

      const chosen = viable[0];
      chosen.fairPlayAdjusted = true;
      this.lastHumanized = true;
      const reordered = [chosen];
      for (const c of safeCandidates) {
        if (c !== chosen) reordered.push(c);
      }
      return reordered;
    },

    runSelfTest() {
      const failures = [];
      if (this.advisoryOnly !== true) failures.push("advisoryOnly must remain true");
      const dOff = this.computeThinkDelay({ mode: "Off", isBook: false, searchElapsed: 0, randomUnit: 0.5 });
      if (dOff !== 0) failures.push("Off delay expected 0, got " + dOff);
      const dBal = this.computeThinkDelay({ mode: "Balanced", isBook: false, searchElapsed: 0.1, randomUnit: 0.5 });
      if (dBal <= 0 || dBal > 3.5) failures.push("Balanced delay out of range: " + dBal);
      const dLowClock = this.computeThinkDelay({ mode: "Strict", isBook: false, myClock: 5, searchElapsed: 0, randomUnit: 1.0 });
      if (dLowClock > 0.25) failures.push("Strict low-clock cap failed: " + dLowClock);

      const savedMode = this.mode;
      this.mode = "Strict";
      const mateCands = [
        { move: { fromFile: 1, fromRank: 1, toFile: 1, toRank: 2 }, score: MATE_SCORE - 2 },
        { move: { fromFile: 2, fromRank: 1, toFile: 2, toRank: 2 }, score: 400 },
      ];
      const outMate = this.applyMoveHumanization(null, "white", mateCands, null, 0.0, "Strict", "Full");
      if (outMate[0] !== mateCands[0]) failures.push("FairPlay dropped a forced mate");

      const wideCands = [
        { move: { fromFile: 1, fromRank: 1, toFile: 1, toRank: 2 }, score: 100 },
        { move: { fromFile: 2, fromRank: 1, toFile: 2, toRank: 2 }, score: 40 },
      ];
      const outWide = this.applyMoveHumanization(null, "white", wideCands, null, 0.0, "Strict", "Full");
      if (outWide[0] !== wideCands[0]) failures.push("FairPlay exceeded 35cp tolerance");

      const nearCands = [
        { move: { fromFile: 1, fromRank: 1, toFile: 1, toRank: 2 }, score: 50 },
        { move: { fromFile: 2, fromRank: 1, toFile: 2, toRank: 2 }, score: 32 },
      ];
      const outNear = this.applyMoveHumanization(null, "white", nearCands, null, 0.05, "Strict", "Full");
      if (outNear[0] !== nearCands[1]) failures.push("FairPlay failed to select near-equal candidate within tolerance");

      this.mode = savedMode;
      return {
        passed: failures.length === 0,
        failures,
        summary: failures.length === 0
          ? "FairPlay self-test PASSED (Off=0s, clock caps, mate guard, <=35cp variance)."
          : "FairPlay self-test FAILED: " + failures.join("; "),
      };
    },
  };

  // ============================================================================
  // Score Conversion & Evaluation Helpers (White POV consistently in UI)
  // ============================================================================
  function claudeScoreToHub(score, selectedSide) {
    let hubScore = score;
    if (Math.abs(score) > 29700) {
      const plies = Math.max(1, 30000 - Math.abs(score));
      hubScore = (score > 0 ? 1 : -1) * (MATE_SCORE - plies);
    }
    if (selectedSide === "black") hubScore = -hubScore;
    return hubScore;
  }

  function formatScore(score) {
    if (Math.abs(score) >= MATE_SCORE - 500) {
      return score > 0 ? "WHITE MATE" : "BLACK MATE";
    }
    if (Math.abs(score) < 5) return "EQUAL";
    if (score > 0) return "WHITE +" + (score / 100).toFixed(2);
    return "BLACK +" + (Math.abs(score) / 100).toFixed(2);
  }

  function formatScoreCompact(score, selectedSide) {
    const own = selectedSide === "black" ? -score : score;
    if (Math.abs(own) >= MATE_SCORE - 500) {
      const plies = Math.max(1, MATE_SCORE - Math.abs(own));
      return (own > 0 ? "#" : "-#") + Math.ceil(plies / 2);
    }
    return (own >= 0 ? "+" : "") + (own / 100).toFixed(2);
  }

  // ============================================================================
  // ReviewSystem Math & Classification Engine
  // ============================================================================
  const ReviewHelpers = {
    sourceOrder: ["Auto", "Stockfish", "Lichess", "Local"],

    winPct(cp) {
      const clamped = clamp(Number(cp) || 0, -1000, 1000);
      return 50 + 50 * (2 / (1 + Math.exp(-0.00368208 * clamped)) - 1);
    },

    accuracyPct(drop) {
      return clamp(103.1668 * Math.exp(-0.04354 * (Number(drop) || 0)) - 3.1669, 0, 100);
    },

    sourceDisplayLabel(mode) {
      if (mode === "Stockfish") return "STOCKFISH";
      if (mode === "Lichess") return "LICHESS";
      if (mode === "Local") return "LOCAL C7";
      return "AUTO (SF/LI)";
    },

    apiDataToWhiteScore(d) {
      if (!d) return 0;
      const mate = Number(d.mate);
      if (mate && mate !== 0) {
        const v = 30000 - Math.abs(mate) * 100;
        return mate > 0 ? v : -v;
      }
      if (d.centipawns !== undefined && d.centipawns !== null && !Number.isNaN(Number(d.centipawns))) {
        return Number(d.centipawns);
      }
      if (typeof d.eval === "number") return Math.round(d.eval * 100);
      return 0;
    },

    scoreToHubScore(whiteCp) {
      if (Math.abs(whiteCp) >= 29000) {
        const movesToMate = Math.max(1, Math.round((30000 - Math.abs(whiteCp)) / 100));
        const plies = Math.max(1, movesToMate * 2 - 1);
        return (whiteCp >= 0 ? 1 : -1) * (MATE_SCORE - plies);
      }
      return whiteCp;
    },

    formatWhiteEval(whiteCp) {
      if (Math.abs(whiteCp) >= 29000) {
        const m = Math.max(1, Math.round((30000 - Math.abs(whiteCp)) / 100));
        return (whiteCp >= 0 ? "+#" : "-#") + String(m);
      }
      const val = (whiteCp || 0) / 100;
      return (val >= 0 ? "+" : "") + val.toFixed(2);
    },

    pieceAtFen(fen, sq) {
      if (typeof fen !== "string" || typeof sq !== "string" || sq.length < 2) return null;
      const file = sq.toLowerCase().charCodeAt(0) - 96;
      const rank = parseInt(sq[1], 10);
      if (!rank || file < 1 || file > 8 || rank < 1 || rank > 8) return null;
      const placement = fen.split(" ")[0];
      if (!placement) return null;
      const rows = placement.split("/");
      const row = rows[8 - rank];
      if (!row) return null;
      let f = 1;
      for (let i = 0; i < row.length; i++) {
        const ch = row[i];
        const n = Number(ch);
        if (n >= 1 && n <= 8) {
          f += n;
        } else {
          if (f === file) return ch.toLowerCase();
          f++;
        }
      }
      return null;
    },

    isTacticalSacrifice(uci, fenBefore, fenAfter, replyUci) {
      if (typeof uci !== "string" || uci.length < 4) return false;
      const fromSq = uci.slice(0, 2).toLowerCase();
      const toSq = uci.slice(2, 4).toLowerCase();
      const movedPiece = this.pieceAtFen(fenBefore, fromSq);
      const mvVal = movedPiece ? (PIECE_VAL_REVIEW[movedPiece] || 0) : 0;
      if (mvVal < 3) return false;
      const takenPiece = this.pieceAtFen(fenBefore, toSq);
      const capVal = takenPiece ? (PIECE_VAL_REVIEW[takenPiece] || 0) : 0;
      // Never flag equal/winning captures or ordinary pawn captures as sacrifices
      if (capVal >= mvVal - 1) return false;
      if ((mvVal - capVal) < 2) return false;

      const stateAfter = fenToBoardState(fenAfter);
      if (!stateAfter) return false;
      const moverColor = opposite(stateAfter.turn);
      const coords = squareCoordinates(toSq);
      if (!coords) return false;

      // Reject simple safe captures/moves onto undefended squares where opponent never attacks toSq
      const oppAttacksTo = isSquareAttacked(stateAfter.board, coords.file, coords.rank, stateAfter.turn);
      if (!oppAttacksTo) return false;

      // Verify genuine material sacrifice risk: either opponent's top reply recaptures on toSq losing >=2 points,
      // OR the sacrificed piece is genuinely left en prise (not adequately defended / attacked by lesser value)
      const myDefendsTo = isSquareAttacked(stateAfter.board, coords.file, coords.rank, moverColor);
      if (replyUci && replyUci.slice(2, 4).toLowerCase() === toSq) {
        return true;
      }
      if (!myDefendsTo) {
        return true;
      }
      return false;
    },

    buildPositions(startFen, ucis, cachedSans) {
      const C1 = getClaude1();
      if (!C1) return null;
      const start = startFen || STD_START_FEN;
      const fens = [start];
      const legalCounts = [(C1.legalMoves(start) || []).length];
      const sans = [];
      let curFen = start;

      for (let i = 0; i < (ucis || []).length; i++) {
        const raw = String(ucis[i] || "").toLowerCase();
        let nextFen = C1.applyMove(curFen, raw);
        let usedUci = raw;
        if (!nextFen) {
          const norm = normalizeCastlingUci(null, null, raw);
          nextFen = C1.applyMove(curFen, norm);
          if (nextFen) usedUci = norm;
        }
        if (!nextFen) break;
        const san = (cachedSans && cachedSans[i]) || C1.moveToSan(curFen, usedUci) || usedUci;
        sans.push(san);
        fens.push(nextFen);
        legalCounts.push((C1.legalMoves(nextFen) || []).length);
        curFen = nextFen;
      }
      return { fens, legalCounts, sans };
    },

    localEvalPosition(fen, onlyMoves, evalOpts) {
      const C1 = getClaude1();
      if (!C1 || C1.isRunning()) return null;
      const fast = !evalOpts || evalOpts.fast !== false;
      const res = C1.search({
        fen,
        timeLimit: fast ? 0.16 : 0.36,
        softLimit: fast ? 0.085 : 0.20,
        minDepth: 4,
        maxDepth: fast ? 12 : 16,
        multiPV: onlyMoves ? 1 : 2,
        style: "Normal",
        useBook: false,
        qchecks: true,
        singular: !fast,
        onlyMoves: onlyMoves || null,
      });
      if (!res || !res.lines || res.lines.length === 0) return null;
      const whiteToMove = (fen.split(" ")[1] || "w") === "w";
      const lineToApi = (line) => {
        const out = {
          move: String(line.uci || "").toLowerCase(),
          depth: res.depth || line.depth || 0,
          pv: line.pv,
          source: "Claude 7.0 Local",
        };
        if (Math.abs(line.score) > 29700) {
          const n = Math.max(1, Math.ceil((30000 - Math.abs(line.score)) / 2));
          const m = line.score > 0 ? n : -n;
          out.mate = whiteToMove ? m : -m;
        } else {
          out.centipawns = whiteToMove ? line.score : -line.score;
        }
        return out;
      };
      const primary = lineToApi(res.lines[0]);
      const secondWhiteCp = (!onlyMoves && res.lines.length >= 2) ? this.apiDataToWhiteScore(lineToApi(res.lines[1])) : null;
      return { primary, secondWhiteCp };
    },

    evalGameBatch({ startFen, ucis, sans, cachedEvals, existingPlies }, onPly, shouldCancel) {
      const built = this.buildPositions(startFen, ucis, sans);
      if (!built) return null;
      const total = ucis.length;
      const fens = built.fens;
      const legalCounts = built.legalCounts;
      const cleanSans = built.sans;

      // Persistent map of fen -> { primary, secondWhiteCp } across all N+1 unique positions
      const posCache = new Map(cachedEvals ? Object.entries(cachedEvals) : []);
      const plies = new Array(total).fill(null);

      // Preserve pre-evaluated plies from live review
      if (Array.isArray(existingPlies)) {
        for (let i = 0; i < total; i++) {
          if (existingPlies[i] && existingPlies[i].uci === ucis[i]) {
            plies[i] = existingPlies[i];
          }
        }
      }

      const evalPos = (fenIdx) => {
        const fen = fens[fenIdx];
        if (!fen) return null;
        if (posCache.has(fen)) return posCache.get(fen);
        const ev = this.localEvalPosition(fen, null, { fast: true });
        if (ev) posCache.set(fen, ev);
        return ev;
      };

      for (let ply = 1; ply <= total; ply++) {
        if (shouldCancel && shouldCancel()) break;
        if (plies[ply - 1]) {
          if (onPly) onPly({ ply, total, rec: plies[ply - 1], fenAfter: fens[ply], evalAfterCache: null });
          continue;
        }

        const fenBefore = fens[ply - 1];
        const fenAfter = fens[ply];
        const legalBefore = legalCounts[ply - 1] || 0;
        const legalAfter = legalCounts[ply] || 0;

        let beforeRes = null;
        let afterRes = null;

        if (legalBefore > 1) {
          beforeRes = evalPos(ply - 1);
          if (shouldCancel && shouldCancel()) break;
          if (legalAfter > 0) {
            afterRes = evalPos(ply);
          }
        } else if (legalAfter > 0 && ply < total && (legalCounts[ply] || 0) > 1) {
          // Next ply will need fens[ply] anyway; harmless if cached, optional otherwise
          afterRes = posCache.get(fenAfter) || null;
        }

        const prevRec = ply >= 2 ? plies[ply - 2] : null;
        const rec = this.classifyPlyWithEvalData({
          ply,
          uci: ucis[ply - 1],
          fenBefore,
          fenAfter,
          legalBefore,
          legalAfter,
          prevRec,
          san: cleanSans[ply - 1],
          d0: beforeRes && beforeRes.primary,
          d1: afterRes ? afterRes.primary : null,
          secondWhiteCp: beforeRes ? beforeRes.secondWhiteCp : null,
          backendLabel: "Claude 7.0 Local",
        });

        if (rec) {
          plies[ply - 1] = rec;
          if (onPly) {
            onPly({
              ply,
              total,
              rec,
              fenBefore,
              fenAfter,
              beforeRes,
              afterRes,
            });
          }
        }
      }

      return {
        plies,
        fens,
        sans: cleanSans,
        legalCounts,
        cancelled: !!(shouldCancel && shouldCancel()),
      };
    },

    classifyPlyWithEvalData({ ply, uci, fenBefore, fenAfter, legalBefore, legalAfter, prevRec, san, d0, d1, secondWhiteCp, backendLabel }) {
      const mover = (ply % 2 === 1) ? 1 : -1;
      const rec = {
        ply,
        uci: String(uci || "").toLowerCase(),
        san: san || uci,
        mover,
        drop: 0,
        cls: "good",
        evalAfter: 0,
        evalBefore: 0,
        bestUci: d0 && d0.move ? String(d0.move).toLowerCase() : null,
        pv: d0 && d0.pv ? d0.pv : null,
        source: (d0 && d0.source) || backendLabel || "Claude 7.0 Local",
      };

      if (legalBefore <= 1) {
        rec.evalAfter = d1 ? this.apiDataToWhiteScore(d1) : (prevRec ? prevRec.evalAfter : 0);
        rec.cls = "forced";
        return rec;
      }
      if (!d0) return null;

      const s0 = this.apiDataToWhiteScore(d0);
      rec.evalBefore = s0;

      if (legalAfter === 0) {
        const st = fenToBoardState(fenAfter);
        const oppColor = mover === 1 ? "black" : "white";
        if (st && isKingInCheck(st.board, oppColor)) {
          rec.evalAfter = mover === 1 ? 29900 : -29900;
          rec.cls = "best";
        } else {
          rec.evalAfter = 0;
          rec.cls = "good";
        }
        return rec;
      }
      if (!d1) return null;

      const s1 = this.apiDataToWhiteScore(d1);
      rec.evalAfter = s1;

      const before = this.winPct(mover === 1 ? s0 : -s0);
      const after = this.winPct(mover === 1 ? s1 : -s1);
      const drop = Math.max(0, before - after);
      const best = String(d0.move || "").toLowerCase();
      const isBest = rec.uci === best || drop <= 0.35;

      rec.drop = drop;
      rec.winBefore = before;
      rec.winAfter = after;

      const C1 = getClaude1();
      const isBookAfter = ply <= 8 && drop <= 1.2 && C1 && !C1.isRunning() && !!C1.openingName(fenAfter);
      const isStockfishVerified = /stockfish|lichess|chess-api/i.test(String(rec.source || "")) && !/claude|local/i.test(String(rec.source || ""));
      const moverCpBefore = mover === 1 ? s0 : -s0;

      if (isStockfishVerified && !isBookAfter && legalBefore > 2 && moverCpBefore < 650 &&
          drop < 1.0 && before < 80 && after >= 45 &&
          this.isTacticalSacrifice(rec.uci, fenBefore, fenAfter, d1.move)) {
        rec.cls = "brilliant";
      } else if (isBest) {
        rec.cls = "best";
        if ((rec.uci === best || drop <= 0.5) && before < 92 && legalBefore > 2 && secondWhiteCp != null) {
          const secondWin = this.winPct(mover === 1 ? secondWhiteCp : -secondWhiteCp);
          if ((before - secondWin) >= 15) rec.cls = "great";
        }
      } else if (isBookAfter) {
        rec.cls = "book";
      } else if (drop < 2.0) {
        rec.cls = "excellent";
      } else if (drop < 10.0) {
        rec.cls = "good";
      } else if (drop < 20.0) {
        rec.cls = "inaccuracy";
      } else if (drop < 30.0) {
        rec.cls = "mistake";
      } else {
        rec.cls = "blunder";
      }

      if ((rec.cls === "inaccuracy" || rec.cls === "mistake") && before >= 60 && prevRec &&
          (prevRec.cls === "mistake" || prevRec.cls === "blunder")) {
        rec.cls = "miss";
      }

      return rec;
    },

    summarise(plies, myColor = 1) {
      const acc = { 1: { sum: 0, n: 0 }, [-1]: { sum: 0, n: 0 } };
      const countsAll = {};
      const countsMine = {};
      for (const rec of plies || []) {
        if (!rec) continue;
        if (rec.cls !== "forced") {
          const a = acc[rec.mover];
          if (a) {
            a.sum += this.accuracyPct(rec.drop);
            a.n++;
          }
        }
        countsAll[rec.cls] = (countsAll[rec.cls] || 0) + 1;
        if (rec.mover === myColor) {
          countsMine[rec.cls] = (countsMine[rec.cls] || 0) + 1;
        }
      }
      return {
        whiteAcc: acc[1].n > 0 ? (acc[1].sum / acc[1].n) : null,
        blackAcc: acc[-1].n > 0 ? (acc[-1].sum / acc[-1].n) : null,
        countsAll,
        countsMine,
      };
    },
  };

  // ============================================================================
  // High-Level Position Analysis Pipeline (runs inside Worker or Sandbox)
  // ============================================================================
  function claudeLinesToCandidates(board, selectedSide, lines, meta) {
    const candidates = [];
    const enemy = opposite(selectedSide);
    const allLegal = generateLegalMoves(board, selectedSide, meta);
    for (const line of lines || []) {
      const move = findLegalMoveByUci(board, selectedSide, line.uci, meta);
      if (move) {
        let reply = null;
        let replySan = null;
        if (line.pv && line.pv[1]) {
          const nextBoard = move._nextBoard || applyMoveObj(board, move);
          reply = findLegalMoveByUci(nextBoard, enemy, line.pv[1], null);
          if (reply) {
            replySan = moveToNotation(nextBoard, reply, generateLegalMoves(nextBoard, enemy, null));
          }
        }
        candidates.push({
          move,
          uci: moveToCoordinates(move),
          display: moveToDisplay(move),
          san: moveToNotation(board, move, allLegal),
          reply,
          replyUci: reply ? moveToCoordinates(reply) : null,
          replyDisplay: reply ? moveToDisplay(reply) : null,
          replySan,
          score: claudeScoreToHub(line.score, selectedSide),
          depth: line.depth,
          line: line.pv || [line.uci],
          provider: "Claude 7.0",
        });
      }
    }
    return candidates;
  }

  function formatCandidatesForTransport(candidates, board, selectedSide, meta) {
    const allLegal = generateLegalMoves(board, selectedSide, meta);
    const best = candidates[0];
    return candidates.map((c) => {
      const uci = c.uci || moveToCoordinates(c.move);
      const nextBoard = c.move._nextBoard || applyMoveObj(board, c.move);
      const replyMoves = c.reply ? generateLegalMoves(nextBoard, opposite(selectedSide), null) : null;
      const san = c.san || moveToNotation(board, c.move, allLegal);
      const arrow = resolveArrowSquares(c.move, board);

      let tag = "CHOICE";
      if (c.book) tag = "BOOK";
      else if (c.eloPrimary) tag = "ELO PICK";
      else if (c.fullStrengthBest) tag = "FULL BEST";
      else if (best) {
        const loss = selectedSide === "white" ? (best.score - c.score) : (c.score - best.score);
        if (loss <= 20) tag = "BEST";
        else if (loss <= 75) tag = "STRONG";
        else if (loss <= 180) tag = "PLAYABLE";
        else tag = "RISKY";
      }

      return {
        uci,
        fromSq: arrow.from,
        toSq: arrow.to,
        display: c.display || moveToDisplay(c.move),
        san,
        replyUci: c.reply ? (c.replyUci || moveToCoordinates(c.reply)) : null,
        replyDisplay: c.reply ? (c.replyDisplay || moveToDisplay(c.reply)) : null,
        replySan: c.reply ? (c.replySan || moveToNotation(nextBoard, c.reply, replyMoves)) : null,
        score: c.score,
        depth: c.depth || 0,
        pv: c.line || [uci],
        tag,
        book: !!c.book,
        gambit: !!c.gambit,
        opening: c.opening || null,
        eloPrimary: !!c.eloPrimary,
        eloLoss: c.eloLoss || 0,
        eloSkill: c.eloSkill || null,
        fairPlayAdjusted: !!c.fairPlayAdjusted,
        safetyWarning: c.safetyWarning || null,
        provider: c.provider || "Claude 7.0",
      };
    });
  }

  function analyzePosition(opts = {}) {
    const C1 = getClaude1();
    const fen = opts.fen || STD_START_FEN;
    const state = fenToBoardState(fen);
    if (!state) return { error: "Invalid FEN", candidates: [], info: {} };

    const board = state.board;
    const selectedSide = opts.side || state.turn;
    const modeName = opts.mode || "Blitz";
    const style = opts.style || "Normal";
    const eloSkill = opts.eloSkill || "Full";
    const fairPlayMode = opts.fairPlay || "Off";
    const allowGambitsAnyStyle = opts.allowGambitsAnyStyle !== false;
    const bestMoveOnly = !!opts.bestMoveOnly;
    const myClock = typeof opts.myClock === "number" ? opts.myClock : null;
    const ply = typeof opts.ply === "number" ? opts.ply : 0;

    const openingPlan = typeof opts.openingPlan === "string" ? opts.openingPlan : "";
    const eloProfile = ELO_SKILL_PROFILES[eloSkill] || ELO_SKILL_PROFILES.Full;
    const isFullElo = !eloSkill || eloSkill === "Full";
    const threats = opts.skipDiagnostics ? null : scanThreats(board, selectedSide, state);
    const opening = detectOpening(board, selectedSide, fen, opts.ucis);
    const allowBookForTier = opts.useBook !== false && (isFullElo || ply < (eloProfile.bookMaxPly || 0));

    // 1) Check OpeningBook first (only when enabled, within Elo tier, and tactically sound)
    let rawCandidates = null;
    let info = null;
    if (allowBookForTier) {
      const bookHit = OpeningBook.findCandidates(board, selectedSide, {
        style,
        allowGambitsAnyStyle,
        openingPlan,
        meta: state,
      });
      if (bookHit && bookHit.candidates && bookHit.candidates.length > 0) {
        const filteredBook = filterSafetyCandidates(board, selectedSide, bookHit.candidates, state);
        const topBook = filteredBook.safe[0];
        let bookSafeOk = !!(topBook && (topBook.gambit || !topBook.safetyWarning));
        // If opponent played into a sharp position (ply >= 3), verify book move is not tactically refuted
        if (bookSafeOk && ply >= 3 && C1 && !C1.isRunning()) {
          const topBookUci = moveToCoordinates(topBook.move);
          const quickBest = C1.search({
            fen,
            timeLimit: 0.045,
            softLimit: 0.025,
            minDepth: 3,
            maxDepth: 6,
            multiPV: 1,
            useBook: false,
            style,
            qchecks: true,
            singular: false,
          });
          if (quickBest && quickBest.lines && quickBest.lines[0] && quickBest.lines[0].uci !== topBookUci) {
            const forcedBook = C1.search({
              fen,
              onlyMoves: [topBookUci],
              timeLimit: 0.04,
              softLimit: 0.02,
              minDepth: 3,
              maxDepth: 6,
              multiPV: 1,
              useBook: false,
              style,
              qchecks: true,
              singular: false,
            });
            const bestSc = quickBest.lines[0].score;
            const bookSc = (forcedBook && forcedBook.lines && forcedBook.lines[0]) ? forcedBook.lines[0].score : bestSc;
            const lossCp = bestSc - bookSc;
            const isAlienLine = topBook.opening && String(topBook.opening).toLowerCase().includes("alien");
            const maxBookLoss = isAlienLine ? 220 : (topBook.gambit ? 145 : 85);
            if (lossCp > maxBookLoss || (bestSc >= 29000 && bookSc < 29000) || (bookSc <= -29000 && bestSc > -29000)) {
              bookSafeOk = false;
            }
          }
        }
        if (bookSafeOk) {
          rawCandidates = filteredBook.safe;
          info = Object.assign({}, bookHit.info, { safetyRejectedCount: filteredBook.rejected.length });
        }
      }
    }

    // 2) Full Claude 6 Search (or calibrated human horizon search when eloSkill !== "Full")
    if (!rawCandidates) {
      const mode = ENGINE_MODES[modeName] || ENGINE_MODES.Blitz;
      const lineCount = isFullElo
        ? (bestMoveOnly ? 1 : TOP_MOVE_COUNT)
        : Math.max(bestMoveOnly ? 1 : TOP_MOVE_COUNT, eloProfile.poolSize || TOP_MOVE_COUNT);
      let hardLimit = mode.timeLimit;
      let softLimit = mode.softLimit;
      let effMinDepth = mode.minDepth;
      let effMaxDepth = isFullElo || !eloProfile.maxDepthCap ? mode.maxDepth : Math.min(mode.maxDepth, eloProfile.maxDepthCap);
      let effEasyMinDepth = isFullElo ? mode.easyMinDepth : (eloProfile.maxDepthCap && eloProfile.maxDepthCap <= 4 ? 0 : mode.easyMinDepth);
      let multiPvBudget = null;

      if (typeof opts.timeLimitOverride === "number") {
        hardLimit = Math.min(hardLimit, opts.timeLimitOverride);
        softLimit = Math.min(softLimit, hardLimit * 0.62);
        if (hardLimit <= 0.08) {
          effMinDepth = Math.min(effMinDepth, 3);
          effEasyMinDepth = Math.min(effEasyMinDepth, 4);
        } else if (hardLimit <= 0.18) {
          effMinDepth = Math.min(effMinDepth, 5);
          effEasyMinDepth = Math.min(effEasyMinDepth, 5);
        }
      } else if (!myClock || myClock <= 0) {
        hardLimit = Math.min(hardLimit, 12.0);
        softLimit = Math.min(softLimit, 5.2);
      } else if (myClock > 85) {
        hardLimit = Math.min(hardLimit, Math.max(0.45, myClock / 14));
        softLimit = Math.min(softLimit, Math.max(0.16, myClock / 36));
      } else {
        // Bullet & short-clock scheduling: prioritize fast strong moves without weakening full clocks
        if (myClock < 8) {
          hardLimit = Math.min(hardLimit, 0.14);
          softLimit = Math.min(softLimit, 0.045);
          effMinDepth = Math.min(effMinDepth, 2);
          effEasyMinDepth = Math.min(effEasyMinDepth, 3);
        } else if (myClock < 25) {
          hardLimit = Math.min(hardLimit, Math.max(0.18, myClock / 48));
          softLimit = Math.min(softLimit, Math.max(0.06, myClock / 140));
          effMinDepth = Math.min(effMinDepth, 3);
          effEasyMinDepth = Math.min(effEasyMinDepth, 4);
        } else if (myClock <= 60) {
          hardLimit = Math.min(hardLimit, Math.max(0.32, myClock / 38));
          softLimit = Math.min(softLimit, Math.max(0.11, myClock / 115));
          effMinDepth = Math.min(effMinDepth, 4);
          effEasyMinDepth = Math.min(effEasyMinDepth, 5);
        } else {
          hardLimit = Math.min(hardLimit, Math.max(0.42, myClock / 32));
          softLimit = Math.min(softLimit, Math.max(0.16, myClock / 95));
          effMinDepth = Math.min(effMinDepth, 5);
          effEasyMinDepth = Math.min(effEasyMinDepth, 6);
        }

        if (lineCount > 1) {
          if (myClock < 35 && isFullElo && fairPlayMode === "Off" && !opts.requireMultiPV) {
            multiPvBudget = 0;
          } else if (myClock < 35) {
            multiPvBudget = 0.035;
          } else if (myClock <= 60) {
            multiPvBudget = 0.075;
          } else {
            multiPvBudget = 0.14;
          }
        }
      }

      if (modeName === "Instant" && isFullElo && !opts.requireMultiPV && fairPlayMode === "Off") {
        multiPvBudget = 0;
      }
      if (!isFullElo) {
        effMinDepth = Math.min(effMinDepth, effMaxDepth);
        const capBudget = Math.max(0.02, hardLimit * 0.35);
        multiPvBudget = multiPvBudget != null ? Math.min(capBudget, Math.max(multiPvBudget, 0.04)) : Math.min(0.14, capBudget);
      }

      const useFastBulletQchecks = hardLimit > 0.22;
      const res = C1.search({
        fen,
        timeLimit: hardLimit,
        softLimit,
        maxDepth: effMaxDepth,
        minDepth: effMinDepth,
        easyMinDepth: effEasyMinDepth,
        easyMargin: mode.easyMargin,
        easyReduce: mode.easyReduce,
        qchecks: useFastBulletQchecks && (isFullElo ? mode.qchecks : (eloProfile.qchecks !== false && mode.qchecks)),
        singular: useFastBulletQchecks && (isFullElo ? mode.singular : (eloProfile.singular !== false && mode.singular)),
        multiPV: lineCount,
        multiPvBudget,
        style,
        openingPlan,
        useBook: allowBookForTier,
        alienGambits: allowBookForTier && opts.alienGambits !== false,
        allowGambitsAnyStyle: allowBookForTier && allowGambitsAnyStyle,
        cancel: opts.cancel || null,
        onProgress: opts.onProgress ? (snap) => {
          const partial = claudeLinesToCandidates(board, selectedSide, snap.lines, state);
          if (partial.length > 0) {
            opts.onProgress({
              candidates: formatCandidatesForTransport(partial, board, selectedSide, state),
              depth: snap.depth,
              nodes: snap.nodes,
              elapsed: snap.elapsed,
              thinking: true,
              provider: "Claude 7.0",
            });
          }
        } : null,
      });

      let parsed = [];
      if (res && res.lines && res.lines.length > 0) {
        parsed = claudeLinesToCandidates(board, selectedSide, res.lines, state);
      }

      // Ensure rich candidate pool for calibrated non-Full tiers so realistic human inaccuracies exist
      const wantPool = !isFullElo ? (eloProfile.poolSize || 12) : 0;
      if (!isFullElo && parsed.length < wantPool) {
        const haveUcis = new Set(parsed.map((c) => c.uci));
        const allLegal = generateLegalMoves(board, selectedSide, state);
        for (const mv of allLegal) {
          const u = moveToCoordinates(mv);
          if (!haveUcis.has(u)) {
            const nb = mv._nextBoard || applyMoveObj(board, mv);
            const ev = C1 && !C1.isRunning()
              ? C1.evaluate(boardToFen(nb, opposite(selectedSide), null), style)
              : materialBalance(nb);
            parsed.push({
              move: mv,
              uci: u,
              display: moveToDisplay(mv),
              san: moveToNotation(board, mv, allLegal),
              reply: null,
              replyUci: null,
              replyDisplay: null,
              replySan: null,
              score: ev,
              depth: 1,
              line: [u],
              provider: "Claude 7.0",
            });
            haveUcis.add(u);
          }
        }
      }

      // Tactical safety filter
      let safety = filterSafetyCandidates(board, selectedSide, parsed, state);
      if (safety.safe.length === 0) {
        const allLegal = generateLegalMoves(board, selectedSide, state);
        const fallback = allLegal.map((mv) => {
          const nb = mv._nextBoard || applyMoveObj(board, mv);
          return {
            move: mv,
            score: C1 && !C1.isRunning() ? C1.evaluate(boardToFen(nb, opposite(selectedSide), null), style) : materialBalance(nb),
            depth: 1,
            provider: "Verified local fallback",
          };
        });
        safety = filterSafetyCandidates(board, selectedSide, fallback, state);
      }
      rawCandidates = safety.safe;
      info = {
        depth: res ? res.depth : 0,
        nodes: res ? res.nodes : 0,
        elapsed: res ? res.elapsed : 0,
        nps: res ? res.nps : 0,
        timedOut: !!(res && res.timedOut),
        provider: "Claude 7.0",
        engine: "Claude 7.0",
        style,
        book: !!(res && res.book),
        opening,
        openingName: opening,
        gambit: (res && res.gambit) || null,
        gambitPlayed: !!(res && res.gambitPlayed),
        safetyRejectedCount: safety.rejected.length,
      };
    }

    // 3) Elo Skill shaping & FairPlay candidate variance + pacing calculation
    let shaped = applyEloSkill(board, selectedSide, rawCandidates, eloSkill, Object.assign({}, state, { ply }));
    shaped = FairPlay.applyMoveHumanization(board, selectedSide, shaped, info, opts.rngUnit, fairPlayMode, eloSkill);
    const fairPlayDelaySec = FairPlay.computeThinkDelay({
      mode: fairPlayMode,
      isBook: !!(info && info.book),
      ply,
      myClock,
      searchElapsed: info ? info.elapsed : 0,
      moveCount: shaped.length,
    });

    const finalList = bestMoveOnly ? shaped.slice(0, 1) : shaped.slice(0, TOP_MOVE_COUNT);
    const formatted = formatCandidatesForTransport(finalList, board, selectedSide, state);
    const chosen = formatted[0] || null;

    // Never force unplayed gambit/book labels if Elo or safety picked a different move
    let activeGambit = null;
    if (info && info.gambit && chosen) {
      const gambitUci = normalizeCastlingUci(board, selectedSide, info.gambit.uci);
      if (chosen.uci === gambitUci) {
        activeGambit = { uci: gambitUci, name: info.gambit.name };
      }
    }
    const chosenIsBook = !!(chosen && chosen.book);
    if (!chosenIsBook && info) info.book = false;
    const openInfo = detectOpeningInfo(board, selectedSide, fen, opts.ucis, chosen, info);
    if (info) {
      info.gambit = openInfo.activeGambit;
      info.gambitPlayed = openInfo.isGambit;
      info.opening = openInfo.name;
      info.openingName = openInfo.name;
    }

    return {
      fen,
      side: selectedSide,
      candidates: formatted,
      info: Object.assign({}, info, {
        fairPlayMode,
        fairPlayDelaySec,
        fairPlayHumanized: FairPlay.lastHumanized,
        eloSkill,
        opening: openInfo.name,
        isGambit: openInfo.isGambit,
        openingTag: openInfo.openingTag,
        openingPlan,
      }),
      threats,
    };
  }

  function revalidatePremove(fen, premoveUci, selectedSide, opts = {}) {
    const C1 = getClaude1();
    if (!C1) return { status: "error", message: "Engine unavailable" };
    const uci = String(premoveUci || "").toLowerCase();
    const legal = C1.legalMoves(fen);
    if (!legal) return { status: "cancel", level: "warning", message: `Premove ${uci} cancelled: invalid position.` };
    if (!legal.includes(uci)) {
      return { status: "cancel", level: "danger", message: `Premove ${uci} CANCELLED: no longer legal after opponent's move.` };
    }
    const fast = !!opts.fast;
    const common = {
      fen,
      timeLimit: fast ? 0.18 : 0.45,
      softLimit: fast ? 0.08 : 0.22,
      minDepth: fast ? 3 : 4,
      easyMinDepth: 3,
      multiPV: 1,
      useBook: false,
      style: "Normal",
      qchecks: true,
      singular: false,
    };
    const best = C1.search(common);
    if (!best || !best.lines || !best.lines[0]) return { status: "unknown", message: "Revalidation skipped." };
    let mine;
    if (best.lines[0].uci === uci) {
      mine = best.lines[0];
    } else {
      const forced = C1.search(Object.assign({}, common, { onlyMoves: [uci] }));
      mine = forced && forced.lines && forced.lines[0];
    }
    if (!mine) return { status: "unknown", message: "Revalidation skipped." };
    let loss = best.lines[0].score - mine.score;
    if (Math.abs(best.lines[0].score) > 29000 && Math.abs(mine.score) < 29000) loss = 9999;

    const bestUci = best.lines[0].uci;
    if (loss <= 40) {
      return { status: "safe", level: "success", loss, bestUci, message: `Premove ${uci} is still SAFE (${(loss / 100).toFixed(2)} from best).` };
    }
    if (loss <= 120) {
      return { status: "caution", level: "warning", loss, bestUci, message: `Premove ${uci}: CAUTION — ${(loss / 100).toFixed(2)} worse than ${bestUci}.` };
    }
    return { status: "unsafe", level: "danger", loss, bestUci, message: `Premove ${uci} is UNSAFE (${(loss / 100).toFixed(2)} worse) — play ${bestUci} instead.` };
  }

  function preparePonder(fenOpponentTurn, selectedSide, opts = {}) {
    const C1 = getClaude1();
    if (!C1) return null;
    const oppRes = C1.search({
      fen: fenOpponentTurn,
      timeLimit: opts.oppTimeLimit || 0.22,
      softLimit: opts.oppSoftLimit || 0.11,
      minDepth: 4,
      multiPV: 4,
      multiPvBudget: 0.05,
      style: "Normal",
      useBook: false,
      easyMinDepth: 0,
      qchecks: false,
      singular: false,
      cancel: opts.cancel || null,
    });
    if (!oppRes || !oppRes.lines || oppRes.lines.length === 0) return null;

    const bestScore = oppRes.lines[0].score;
    const replies = [];
    let totalWeight = 0;
    for (const line of oppRes.lines) {
      if (line.score >= bestScore - 165) {
        const w = Math.exp((line.score - bestScore) / 65);
        replies.push({ uci: line.uci, weight: w, score: line.score });
        totalWeight += w;
      }
    }
    if (totalWeight <= 0) return null;
    for (const r of replies) r.weight /= totalWeight;
    const maxReplies = Math.min(opts.maxReplies || 3, replies.length);
    return { replies: replies.slice(0, maxReplies) };
  }

  function stepPonderReply(fenOpponentTurn, reply, selectedSide, plans, cover, opts = {}) {
    const C1 = getClaude1();
    if (!C1 || !reply) return 0;
    const fenC = C1.applyMove(fenOpponentTurn, reply.uci);
    if (!fenC) return 0;
    const reqMulti = !!opts.requireMultiPV;
    const res = C1.search({
      fen: fenC,
      timeLimit: opts.replyTimeLimit || 0.18,
      softLimit: opts.replySoftLimit || 0.10,
      minDepth: 4,
      multiPV: TOP_MOVE_COUNT,
      multiPvBudget: reqMulti ? 0.05 : 0.025,
      style: opts.style || "Normal",
      useBook: false,
      easyMinDepth: 0,
      qchecks: false,
      singular: false,
      cancel: opts.cancel || null,
    });
    if (res && res.lines && res.lines.length > 0) {
      const stC = fenToBoardState(fenC);
      const top = res.lines[0].score;
      const second = res.lines[1] ? res.lines[1].score : -INF_FALLBACK;
      const goodScores = {};
      for (const l of res.lines) {
        goodScores[String(l.uci || "").toLowerCase()] = l.score;
      }
      if (stC) {
        const cands = claudeLinesToCandidates(stC.board, selectedSide, res.lines, stC);
        const bookHit = (stC.fullmove <= 9)
          ? OpeningBook.findCandidates(stC.board, selectedSide, {
              style: opts.style || "Normal",
              allowGambitsAnyStyle: true,
              openingPlan: opts.openingPlan || "",
              meta: stC,
            })
          : null;
        plans[fenC] = {
          oppReplyUci: reply.uci,
          oppWeight: reply.weight,
          oppScore: reply.score,
          legalCount: generateLegalMoves(stC.board, selectedSide, stC).length,
          candidates: formatCandidatesForTransport(cands, stC.board, selectedSide, stC),
          topScore: top,
          secondScore: second,
          bestUci: String(res.lines[0].uci || "").toLowerCase(),
          goodScores,
          bookUci: (bookHit && bookHit.candidates && bookHit.candidates[0])
            ? moveToCoordinates(bookHit.candidates[0].move)
            : null,
          depth: res.depth,
          style: opts.style || "Normal",
          opening: res.opening || null,
          gambit: res.gambit || null,
        };
      }
      for (const l of res.lines) {
        if (l.score >= top - 22) {
          cover[l.uci] = (cover[l.uci] || 0) + reply.weight;
        }
      }
      return reply.weight;
    }
    return 0;
  }

  const INF_FALLBACK = 32000;

  function finalizePonder(fenOpponentTurn, selectedSide, plans, cover, covered, opts = {}) {
    const stateP1 = fenToBoardState(fenOpponentTurn);
    let bestUci = null;
    let bestVal = 0;
    if (covered > 0) {
      for (const [u, w] of Object.entries(cover)) {
        const val = w / covered;
        if (val > bestVal) { bestUci = u; bestVal = val; }
      }
    }

    let premove = null;
    if (bestUci && covered >= 0.72 && bestVal >= 0.74 && stateP1) {
      const norm = normalizeCastlingUci(stateP1.board, selectedSide, bestUci);
      const ff = norm.charCodeAt(0) - 96;
      const fr = parseInt(norm[1], 10);
      const piece = stateP1.board[fr] && stateP1.board[fr][ff];
      if (piece && piece.color === selectedSide) {
        const C1 = getClaude1();
        const normLow = norm.toLowerCase();
        const fromSq = normLow.slice(0, 2);
        const toSq = normLow.slice(2, 4);
        const fromC = squareCoordinates(fromSq);
        const toC = squareCoordinates(toSq);
        const homeRank = selectedSide === "white" ? 1 : 8;
        const pawnHomeRank = selectedSide === "white" ? 2 : 7;

        let maxLoss = 0;
        let minTopScore = Infinity;
        let anyUnsafe = false;
        let isForcedMate = true;
        let hasAnyPlan = false;
        let recaptureWeight = 0;
        let captureWeight = 0;
        let developmentWeight = 0;
        let strategicWeight = 0;

        for (const [fenC, plan] of Object.entries(plans || {})) {
          hasAnyPlan = true;
          const w = Number(plan.oppWeight) || 0;
          const topSc = Number(plan.topScore) || 0;
          if (topSc < minTopScore) minTopScore = topSc;
          if (topSc < 29000) isForcedMate = false;

          const stC = fenToBoardState(fenC);
          const mvObj = stC ? findLegalMoveByUci(stC.board, selectedSide, normLow, stC) : null;
          if (!mvObj) {
            if (w >= 0.08) anyUnsafe = true;
            continue;
          }

          let candScore = plan.goodScores && typeof plan.goodScores[normLow] === "number"
            ? plan.goodScores[normLow]
            : null;
          if (candScore === null && C1 && !C1.isRunning()) {
            const chkRes = C1.search({
              fen: fenC,
              onlyMoves: [normLow],
              timeLimit: 0.08,
              softLimit: 0.04,
              minDepth: 3,
              maxDepth: 10,
              multiPV: 1,
              useBook: false,
              qchecks: true,
              singular: false,
            });
            candScore = (chkRes && chkRes.lines && chkRes.lines[0]) ? chkRes.lines[0].score : topSc - 250;
          }

          // Strict immediate safety verification: never hang a Queen/piece or allow mate across plausible replies
          const safeCand = { move: mvObj, score: claudeScoreToHub(candScore != null ? candScore : topSc, selectedSide) };
          const imm = candidatePassesImmediateSafety(stC.board, selectedSide, safeCand);
          if (!imm.accepted || safeCand.safetyWarning || (safeCand.safetyPenalty || 0) >= 180) {
            if (w >= 0.08) anyUnsafe = true;
          }

          if (candScore !== null) {
            const loss = topSc - candScore;
            if (loss > maxLoss && w >= 0.08) maxLoss = loss;
            if ((topSc >= 29000 && candScore < 29000 && w >= 0.06) || (loss > 45 && w >= 0.08)) {
              anyUnsafe = true;
            }
            if (candScore <= -29000 && topSc > -29000 && w >= 0.05) {
              anyUnsafe = true;
            }
          }

          // 1) Recapture: opponent captured our piece on toSq and we safely recapture
          const oppTo = plan.oppReplyUci ? plan.oppReplyUci.slice(2, 4).toLowerCase() : "";
          const oppC = oppTo ? squareCoordinates(oppTo) : null;
          const oppCapturesOurs = !!(oppC && stateP1.board[oppC.rank] && stateP1.board[oppC.rank][oppC.file] && stateP1.board[oppC.rank][oppC.file].color === selectedSide);
          const lossHere = candScore !== null ? (topSc - candScore) : 999;
          if (oppTo === toSq && oppCapturesOurs && mvObj.capture && lossHere <= 20) {
            recaptureWeight += w;
          }

          // 2) Valuable / safe capture (not blind equal/losing trades)
          if (mvObj.capture && lossHere <= 20) {
            const capVal = PIECE_VALUES[mvObj.capture.kind] || 100;
            const attVal = PIECE_VALUES[mvObj.piece.kind] || 100;
            const nextB = mvObj._nextBoard || applyMoveObj(stC.board, mvObj);
            const targetDefended = isSquareAttacked(stC.board, mvObj.toFile, mvObj.toRank, opposite(selectedSide));
            const improvesPos = candScore !== null && candScore >= -80 && (!targetDefended || capVal > attVal || (topSc - (Number(plan.secondScore) || -INF_FALLBACK)) >= 90);
            if (improvesPos && !isSquareAttacked(nextB, mvObj.toFile, mvObj.toRank, opposite(selectedSide)) || capVal > attVal || !targetDefended) {
              captureWeight += w;
            }
          }

          // 3) Natural piece development / castling in opening without hanging
          const isCastle = !!mvObj.castle;
          const isMinorDev = (mvObj.piece.kind === "knight" || mvObj.piece.kind === "bishop") &&
            fromC && toC && fromC.rank === homeRank && toC.rank !== homeRank &&
            toC.file >= 2 && toC.file <= 7;
          if ((isCastle || isMinorDev) && stateP1.fullmove <= 12 && lossHere <= 15) {
            const nextB = mvObj._nextBoard || applyMoveObj(stC.board, mvObj);
            if (!isSquareAttacked(nextB, mvObj.toFile, mvObj.toRank, opposite(selectedSide)) || isCastle) {
              developmentWeight += w;
            }
          }

          // 4) Sound strategic progression (central space, open file rook, promotion, tactical check, book continuation)
          const isCenterPawn = mvObj.piece.kind === "pawn" && fromC && toC &&
            fromC.rank === pawnHomeRank && (toC.file === 4 || toC.file === 5 || toC.file === 3);
          const isPromo = !!mvObj.promotion;
          const nextBStrat = mvObj._nextBoard || applyMoveObj(stC.board, mvObj);
          const isCheckMove = isKingInCheck(nextBStrat, opposite(selectedSide));
          const isRookFile = mvObj.piece.kind === "rook" && toC && !stC.board.some((row, rk) => rk >= 2 && rk <= 7 && row && row[toC.file] && row[toC.file].kind === "pawn" && row[toC.file].color === selectedSide);
          const isBookCont = !!(plan.bookUci && plan.bookUci.toLowerCase() === normLow);
          if ((isCenterPawn || isPromo || isCheckMove || isRookFile || isBookCont) && lossHere <= 15) {
            strategicWeight += w;
          }
        }

        if (!hasAnyPlan) isForcedMate = false;

        // Strictly reject trivial "only move / forced move" premoves unless they fall under an actual strategic justification
        if (!anyUnsafe && maxLoss <= 22) {
          let category = null;
          let reason = null;
          const recShare = covered > 0 ? recaptureWeight / covered : 0;
          const capShare = covered > 0 ? captureWeight / covered : 0;
          const devShare = covered > 0 ? developmentWeight / covered : 0;
          const stratShare = covered > 0 ? strategicWeight / covered : 0;

          if (isForcedMate && bestVal >= 0.78 && minTopScore >= 29000) {
            category = "FORCED_MATE";
            reason = "Forced checkmate sequence across all opponent defenses";
          } else if (recShare >= 0.70 && bestVal >= 0.76 && maxLoss <= 20) {
            category = "RECAPTURE";
            reason = `Safe recapture on ${toSq} after expected exchange`;
          } else if (capShare >= 0.72 && bestVal >= 0.76 && maxLoss <= 20) {
            category = "CAPTURE";
            reason = `Valuable tactical capture on ${toSq} verified safe across lines`;
          } else if (devShare >= 0.75 && bestVal >= 0.78 && maxLoss <= 15) {
            category = "DEVELOPMENT";
            reason = "Sound piece development / king safety improving activity";
          } else if (stratShare >= 0.74 && bestVal >= 0.84 && covered >= 0.80 && maxLoss <= 12) {
            category = "STRATEGIC";
            reason = "Strategically justified continuation verified safe across replies";
          }

          if (category) {
            premove = {
              uci: norm,
              fromSq: norm.slice(0, 2),
              toSq: norm.slice(2, 4),
              confidence: Math.round(bestVal * 100),
              category,
              reason,
            };
          }
        }
      }
    }

    return { premove, plans };
  }

  function computePonderPremove(fenOpponentTurn, selectedSide, opts = {}) {
    const prep = preparePonder(fenOpponentTurn, selectedSide, opts);
    if (!prep || !prep.replies || prep.replies.length === 0) return null;

    const plans = {};
    const cover = {};
    let covered = 0;

    for (let i = 0; i < prep.replies.length; i++) {
      if (opts.cancel && opts.cancel()) break;
      covered += stepPonderReply(fenOpponentTurn, prep.replies[i], selectedSide, plans, cover, opts);
    }

    return finalizePonder(fenOpponentTurn, selectedSide, plans, cover, covered, opts);
  }

  const ClaudeCore = {
    MATE_SCORE,
    TOP_MOVE_COUNT,
    STD_START_FEN,
    ENGINE_MODES,
    ENGINE_MODE_ORDER,
    ELO_SKILL_ORDER,
    ELO_SKILL_PROFILES,
    THEME,
    CLS_STYLES,
    OpeningBook,
    FairPlay,
    ReviewHelpers,
    // Helpers
    clamp,
    opposite,
    squareName,
    squareCoordinates,
    fenToBoardState,
    boardToFen,
    boardHash,
    pieceHash,
    isSquareAttacked,
    isKingInCheck,
    generateLegalMoves,
    applyMoveObj,
    moveToCoordinates,
    moveToDisplay,
    moveToNotation,
    normalizeCastlingUci,
    resolveArrowSquares,
    findLegalMoveByUci,
    rebindLegalCandidates,
    candidatePassesImmediateSafety,
    filterSafetyCandidates,
    applyEloSkill,
    generateOpeningPlan,
    detectOpening,
    detectOpeningInfo,
    scanThreats,
    claudeScoreToHub,
    formatScore,
    formatScoreCompact,
    claudeLinesToCandidates,
    formatCandidatesForTransport,
    analyzePosition,
    revalidatePremove,
    preparePonder,
    stepPonderReply,
    finalizePonder,
    computePonderPremove,
  };

  if (typeof module !== "undefined" && module.exports) {
    module.exports = ClaudeCore;
  }
  root.ClaudeCore = ClaudeCore;
})(typeof globalThis !== "undefined" ? globalThis : self);
