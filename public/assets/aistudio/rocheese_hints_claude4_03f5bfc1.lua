--[[
	rocheese_hints.luau - RoChess! move hints and review, powered by the Claude 4 engine (local, no web)
	Luau, client side, needs an executor with request() / http_request().

	HINTS + REVIEW ONLY. It never plays a move for you. Hints are shown on your turn. The game itself decides
	which games allow hints; this script does no game-type check of its own.

	Uses the game's own modules for board / legal moves / SAN:
		ReplicatedStorage.Chess.Engine       board, legal moves, UCI/SAN, FEN
		ReplicatedStorage.Chess.Bot          local fallback only, if the API is unreachable
		ReplicatedStorage.ChessClient.App    live client state: session, board, setEval

	Analysis: Claude 4, a self-contained engine running inside this script (no HTTP, no daily limits)
		1st request  -> best move + eval
		2nd / 3rd    -> same request with `searchmoves` = every legal move except the ones
		                already shown, so the 2nd and 3rd arrows are real Stockfish rankings.
	Evals are from WHITE's side of the board.

	Arrows on the board:  green = best   blue = second   yellow = third
	Hotkeys: Home arrows on/off | End minimize | PageUp hide panel | Insert copy FEN
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
local Chess = ReplicatedStorage:WaitForChild("Chess")
local Client = ReplicatedStorage:WaitForChild("ChessClient")

local Engine = require(Chess:WaitForChild("Engine"))
local Bot = require(Chess:WaitForChild("Bot"))
local App = require(Client:WaitForChild("App"))

-- Claude 4 engine (self-contained: no HTTP, no external engine) ----------------------------
local Claude1 = (function()
--[[
	CLAUDE 4  -  self-contained chess engine (successor of Claude 4) (pure Lua/Luau, no external APIs)

	Board        10x12 mailbox, incremental material/PST + Zobrist hashing
	Moves        pseudo-legal generation + make/unmake legality filter, castling, en passant, promotions
	Search       iterative deepening, PVS, transposition table, null-move pruning, reverse futility,
	             futility + late-move pruning, late-move reductions, check extensions, killer + history
	             ordering, SEE-ordered captures, quiescence search, repetition / 50-move draws, MultiPV
	Evaluation   tapered material + piece-square tables, pawn structure (passed / isolated / doubled /
	             connected), mobility, king safety (shield + attack zone), bishop pair, rook files, 7th rank
	Styles       Normal / Aggressive / Defensive / Passive  (evaluation weights, contempt, root tie-breaks)

	Public API (all positions are given as FEN strings):
		Claude1.search(opts) -> result
			opts.fen          position
			opts.timeLimit    seconds (hard limit)         default 1.5
			opts.maxDepth     default 64
			opts.multiPV      number of lines to return    default 3
			opts.style        "Normal"|"Aggressive"|"Defensive"|"Passive"
			opts.yield        function called regularly so the host can stay responsive
			opts.yieldEvery   seconds between yield calls   default 0.012
			opts.cancel       function -> true to abort
			opts.onProgress   function(result) after every completed depth
			opts.minDepth     minimum depth to finish before the time limit may stop the search (default 1)
		result = { lines = { {uci=, score=, depth=, pv={uci,...}} ... }, depth=, nodes=, elapsed=, nps=,
		           timedOut=, cancelled=, noMoves=, inCheck= }
		Scores are centipawns from the SIDE TO MOVE's point of view; mates are +/-(30000 - plies).
		Claude1.evaluate(fen, style) -> centipawns from white's point of view (static)
		Claude1.perft(fen, depth), Claude1.legalMoves(fen), Claude1.clearHash()
]]

local Claude1 = {}
Claude1.NAME = "Claude 4"
Claude1.VERSION = "4.0"
Claude1.STYLES = { "Normal", "Aggressive", "Defensive", "Passive" }

local floor = math.floor
local abs = math.abs
local clock = os.clock
local band = bit32.band
local bxor = bit32.bxor

local INF = 32000
local MATE = 30000
local MATE_BOUND = MATE - 256
local MAXPLY = 96

------------------------------------------------------------------------------------------------
-- constants & tables
------------------------------------------------------------------------------------------------
-- piece codes: 0 empty, 1..6 white P N B R Q K, 9..14 black, 16 off-board
local PTYPE = { [0] = 0 }
local PCOL = { [0] = 0 }
for t = 1, 6 do
	PTYPE[t] = t
	PCOL[t] = 1
	PTYPE[t + 8] = t
	PCOL[t + 8] = 2
end
PTYPE[16] = 0
PCOL[16] = 3

local KN = { 21, 19, 12, 8, -8, -12, -19, -21 }
local KG = { 10, 11, 1, -9, -10, -11, -1, 9 }
local BDIR = { 11, 9, -9, -11 }
local RDIR = { 10, 1, -10, -1 }

local MAT_MG = { 100, 320, 330, 500, 900, 0 }
local MAT_EG = { 110, 310, 335, 520, 940, 0 }
local PHASEW = { 0, 1, 1, 2, 4, 0 }
local SEEV = { 100, 325, 335, 500, 975, 20000 }

-- piece-square tables (white's view, a8..h1 order)
local PST = {
	{ -- pawn
		0, 0, 0, 0, 0, 0, 0, 0,
		50, 50, 50, 50, 50, 50, 50, 50,
		10, 10, 20, 30, 30, 20, 10, 10,
		5, 5, 10, 25, 25, 10, 5, 5,
		0, 0, 0, 20, 20, 0, 0, 0,
		5, -5, -10, 0, 0, -10, -5, 5,
		5, 10, 10, -20, -20, 10, 10, 5,
		0, 0, 0, 0, 0, 0, 0, 0,
	},
	{ -- knight
		-50, -40, -30, -30, -30, -30, -40, -50,
		-40, -20, 0, 0, 0, 0, -20, -40,
		-30, 0, 10, 15, 15, 10, 0, -30,
		-30, 5, 15, 20, 20, 15, 5, -30,
		-30, 0, 15, 20, 20, 15, 0, -30,
		-30, 5, 10, 15, 15, 10, 5, -30,
		-40, -20, 0, 5, 5, 0, -20, -40,
		-50, -40, -30, -30, -30, -30, -40, -50,
	},
	{ -- bishop
		-20, -10, -10, -10, -10, -10, -10, -20,
		-10, 0, 0, 0, 0, 0, 0, -10,
		-10, 0, 5, 10, 10, 5, 0, -10,
		-10, 5, 5, 10, 10, 5, 5, -10,
		-10, 0, 10, 10, 10, 10, 0, -10,
		-10, 10, 10, 10, 10, 10, 10, -10,
		-10, 5, 0, 0, 0, 0, 5, -10,
		-20, -10, -10, -10, -10, -10, -10, -20,
	},
	{ -- rook
		0, 0, 0, 0, 0, 0, 0, 0,
		5, 10, 10, 10, 10, 10, 10, 5,
		-5, 0, 0, 0, 0, 0, 0, -5,
		-5, 0, 0, 0, 0, 0, 0, -5,
		-5, 0, 0, 0, 0, 0, 0, -5,
		-5, 0, 0, 0, 0, 0, 0, -5,
		-5, 0, 0, 0, 0, 0, 0, -5,
		0, 0, 0, 5, 5, 0, 0, 0,
	},
	{ -- queen
		-20, -10, -10, -5, -5, -10, -10, -20,
		-10, 0, 0, 0, 0, 0, 0, -10,
		-10, 0, 5, 5, 5, 5, 0, -10,
		-5, 0, 5, 5, 5, 5, 0, -5,
		0, 0, 5, 5, 5, 5, 0, -5,
		-10, 5, 5, 5, 5, 5, 0, -10,
		-10, 0, 5, 0, 0, 0, 0, -10,
		-20, -10, -10, -5, -5, -10, -10, -20,
	},
	{ -- king (middlegame)
		-30, -40, -40, -50, -50, -40, -40, -30,
		-30, -40, -40, -50, -50, -40, -40, -30,
		-30, -40, -40, -50, -50, -40, -40, -30,
		-30, -40, -40, -50, -50, -40, -40, -30,
		-20, -30, -30, -40, -40, -30, -30, -20,
		-10, -20, -20, -20, -20, -20, -20, -10,
		20, 20, 0, 0, 0, 0, 20, 20,
		20, 30, 10, 0, 0, 10, 30, 20,
	},
}
local PST_KING_EG = {
	-50, -40, -30, -20, -20, -30, -40, -50,
	-30, -20, -10, 0, 0, -10, -20, -30,
	-30, -10, 20, 30, 30, 20, -10, -30,
	-30, -10, 30, 40, 40, 30, -10, -30,
	-30, -10, 30, 40, 40, 30, -10, -30,
	-30, -10, 20, 30, 30, 20, -10, -30,
	-30, -30, 0, 0, 0, 0, -30, -30,
	-50, -30, -30, -30, -30, -30, -30, -50,
}
-- endgame pawns: reward advancement more strongly
local PST_PAWN_EG = {
	0, 0, 0, 0, 0, 0, 0, 0,
	90, 90, 90, 90, 90, 90, 90, 90,
	50, 50, 50, 50, 50, 50, 50, 50,
	30, 30, 30, 30, 30, 30, 30, 30,
	15, 15, 15, 15, 15, 15, 15, 15,
	5, 5, 5, 5, 5, 5, 5, 5,
	0, 0, 0, 0, 0, 0, 0, 0,
	0, 0, 0, 0, 0, 0, 0, 0,
}

-- per-piece, per-square (120 mailbox) incremental scores; black entries are negative
local PSTMG = {}
local PSTEG = {}
for p = 1, 14 do
	if p ~= 7 and p ~= 8 then
		PSTMG[p] = {}
		PSTEG[p] = {}
	end
end
local SQ64 = {} -- mailbox square -> 1..64 (a1 = 1)
local function sqOf(r, f)
	return 22 + r * 10 + f
end
for r = 0, 7 do
	for f = 0, 7 do
		local sq = sqOf(r, f)
		SQ64[sq] = r * 8 + f + 1
		for t = 1, 6 do
			local whiteRow = (7 - r) * 8 + f + 1
			local blackRow = r * 8 + f + 1
			local mgTable = PST[t]
			local egTable = (t == 6 and PST_KING_EG) or (t == 1 and PST_PAWN_EG) or PST[t]
			local mg0 = MAT_MG[t]
			local eg0 = MAT_EG[t]
			PSTMG[t][sq] = mg0 + mgTable[whiteRow]
			PSTEG[t][sq] = eg0 + egTable[whiteRow]
			PSTMG[t + 8][sq] = -(mg0 + mgTable[blackRow])
			PSTEG[t + 8][sq] = -(eg0 + egTable[blackRow])
		end
	end
end

-- RAYDIR[a][b]: step (+-1, +-9, +-10, +-11) from a towards b when they share a rank/file/diagonal, else 0
local RAYDIR = {}
do
	for a = 22, 99 do
		local ar, af = (a - 22) // 10, (a - 22) % 10
		if af <= 7 then
			local row = {}
			RAYDIR[a] = row
			for b = 22, 99 do
				local br, bf = (b - 22) // 10, (b - 22) % 10
				local step = 0
				if bf <= 7 and a ~= b then
					local dr, df = br - ar, bf - af
					if dr == 0 then
						step = (df > 0) and 1 or -1
					elseif df == 0 then
						step = (dr > 0) and 10 or -10
					elseif dr == df or dr == -df then
						step = ((dr > 0) and 10 or -10) + ((df > 0) and 1 or -1)
					end
				end
				row[b] = step
			end
		end
	end
end

-- Zobrist keys (two independent 32-bit halves)
local zseed = 0x2545F491
local function rand32()
	zseed = bxor(zseed, (zseed % 524288) * 8192)
	zseed = bxor(zseed, zseed // 131072)
	zseed = bxor(zseed, (zseed % 134217728) * 32)
	return zseed
end
local Z1, Z2 = {}, {}
for p = 1, 14 do
	for sq = 0, 127 do
		Z1[p * 128 + sq] = rand32()
		Z2[p * 128 + sq] = rand32()
	end
end
local ZC1, ZC2 = {}, {}
for i = 0, 15 do
	ZC1[i] = rand32()
	ZC2[i] = rand32()
end
local ZE1, ZE2 = {}, {}
for i = 0, 127 do
	ZE1[i] = rand32()
	ZE2[i] = rand32()
end
local ZS1, ZS2 = rand32(), rand32()

-- castling rights lost when a move touches these squares
local CMASK = {}
for i = 1, 120 do
	CMASK[i] = 15
end
CMASK[26] = 15 - 1 - 2 -- e1
CMASK[22] = 15 - 2 -- a1
CMASK[29] = 15 - 1 -- h1
CMASK[96] = 15 - 4 - 8 -- e8
CMASK[92] = 15 - 8 -- a8
CMASK[99] = 15 - 4 -- h8

------------------------------------------------------------------------------------------------
-- position state
------------------------------------------------------------------------------------------------
local board = {}
for i = 1, 120 do
	board[i] = 16
end
local side = 1 -- 1 white, 2 black
local castle = 0
local ep = 0
local half = 0
local fullmove = 1
local kingSq1, kingSq2 = 0, 0
local qsq1, qsq2 = 0, 0 -- last known queen squares (for the hunted-queen extension)
local h1, h2 = 0, 0
local mgS, egS, phase = 0, 0, 0
local npm1, npm2 = 0, 0 -- knights/bishops/rooks/queens per side
local sp = 1

local posH1, posH2 = {}, {}
local uCapt, uCastle, uEp, uHalf, uH1, uH2, uMg, uEg, uPh, uK1, uK2 = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
local uN1, uN2 = {}, {}
local uQ1, uQ2 = {}, {}
for i = 1, 1024 do
	posH1[i], posH2[i] = 0, 0
	uCapt[i], uCastle[i], uEp[i], uHalf[i] = 0, 0, 0, 0
	uH1[i], uH2[i], uMg[i], uEg[i], uPh[i], uK1[i], uK2[i] = 0, 0, 0, 0, 0, 0, 0
	uN1[i], uN2[i] = 0, 0
	uQ1[i], uQ2[i] = 0, 0
end

------------------------------------------------------------------------------------------------
-- attack detection
------------------------------------------------------------------------------------------------
local function isAttacked(sq, by)
	if by == 1 then
		if board[sq - 9] == 1 or board[sq - 11] == 1 then
			return true
		end
		for i = 1, 8 do
			if board[sq + KN[i]] == 2 then
				return true
			end
		end
		for i = 1, 8 do
			if board[sq + KG[i]] == 6 then
				return true
			end
		end
		for i = 1, 4 do
			local d = BDIR[i]
			local s = sq + d
			local p = board[s]
			while p == 0 do
				s = s + d
				p = board[s]
			end
			if p == 3 or p == 5 then
				return true
			end
		end
		for i = 1, 4 do
			local d = RDIR[i]
			local s = sq + d
			local p = board[s]
			while p == 0 do
				s = s + d
				p = board[s]
			end
			if p == 4 or p == 5 then
				return true
			end
		end
	else
		if board[sq + 9] == 9 or board[sq + 11] == 9 then
			return true
		end
		for i = 1, 8 do
			if board[sq + KN[i]] == 10 then
				return true
			end
		end
		for i = 1, 8 do
			if board[sq + KG[i]] == 14 then
				return true
			end
		end
		for i = 1, 4 do
			local d = BDIR[i]
			local s = sq + d
			local p = board[s]
			while p == 0 do
				s = s + d
				p = board[s]
			end
			if p == 11 or p == 13 then
				return true
			end
		end
		for i = 1, 4 do
			local d = RDIR[i]
			local s = sq + d
			local p = board[s]
			while p == 0 do
				s = s + d
				p = board[s]
			end
			if p == 12 or p == 13 then
				return true
			end
		end
	end
	return false
end

local function inCheck()
	if side == 1 then
		return isAttacked(kingSq1, 2)
	end
	return isAttacked(kingSq2, 1)
end

------------------------------------------------------------------------------------------------
-- move generation   move = from + 128*to + 16384*promo + 131072*flag
-- flag: 1 double push, 2 en passant, 3 castle king-side, 4 castle queen-side
------------------------------------------------------------------------------------------------
local function generate(list, caps)
	local n = 0
	local us = side
	local them = 3 - us
	local up, startR, promoR
	if us == 1 then
		up, startR, promoR = 10, 1, 6
	else
		up, startR, promoR = -10, 6, 1
	end
	for r = 0, 7 do
		local base = 22 + r * 10
		for f = 0, 7 do
			local sq = base + f
			local p = board[sq]
			if p ~= 0 and PCOL[p] == us then
				local t = PTYPE[p]
				if t == 1 then
					local to = sq + up
					if board[to] == 0 then
						if r == promoR then
							n = n + 1
							list[n] = sq + 128 * to + 16384 * 5
							if not caps then
								list[n + 1] = sq + 128 * to + 16384 * 4
								list[n + 2] = sq + 128 * to + 16384 * 3
								list[n + 3] = sq + 128 * to + 16384 * 2
								n = n + 3
							end
						elseif not caps then
							n = n + 1
							list[n] = sq + 128 * to
							if r == startR and board[to + up] == 0 then
								n = n + 1
								list[n] = sq + 128 * (to + up) + 131072
							end
						end
					end
					for k = -1, 1, 2 do
						local cto = sq + up + k
						local tp = board[cto]
						if tp ~= 0 and tp ~= 16 and PCOL[tp] == them then
							if r == promoR then
								n = n + 1
								list[n] = sq + 128 * cto + 16384 * 5
								if not caps then
									list[n + 1] = sq + 128 * cto + 16384 * 4
									list[n + 2] = sq + 128 * cto + 16384 * 3
									list[n + 3] = sq + 128 * cto + 16384 * 2
									n = n + 3
								end
							else
								n = n + 1
								list[n] = sq + 128 * cto
							end
						elseif cto == ep and tp == 0 then
							n = n + 1
							list[n] = sq + 128 * cto + 131072 * 2
						end
					end
				elseif t == 2 then
					for i = 1, 8 do
						local to = sq + KN[i]
						local tp = board[to]
						if tp == 0 then
							if not caps then
								n = n + 1
								list[n] = sq + 128 * to
							end
						elseif tp ~= 16 and PCOL[tp] == them then
							n = n + 1
							list[n] = sq + 128 * to
						end
					end
				elseif t == 6 then
					for i = 1, 8 do
						local to = sq + KG[i]
						local tp = board[to]
						if tp == 0 then
							if not caps then
								n = n + 1
								list[n] = sq + 128 * to
							end
						elseif tp ~= 16 and PCOL[tp] == them then
							n = n + 1
							list[n] = sq + 128 * to
						end
					end
					if not caps then
						if us == 1 then
							if sq == 26 then
								if band(castle, 1) ~= 0 and board[27] == 0 and board[28] == 0 and board[29] == 4
									and not isAttacked(26, 2) and not isAttacked(27, 2) then
									n = n + 1
									list[n] = 26 + 128 * 28 + 131072 * 3
								end
								if band(castle, 2) ~= 0 and board[25] == 0 and board[24] == 0 and board[23] == 0
									and board[22] == 4 and not isAttacked(26, 2) and not isAttacked(25, 2) then
									n = n + 1
									list[n] = 26 + 128 * 24 + 131072 * 4
								end
							end
						else
							if sq == 96 then
								if band(castle, 4) ~= 0 and board[97] == 0 and board[98] == 0 and board[99] == 12
									and not isAttacked(96, 1) and not isAttacked(97, 1) then
									n = n + 1
									list[n] = 96 + 128 * 98 + 131072 * 3
								end
								if band(castle, 8) ~= 0 and board[95] == 0 and board[94] == 0 and board[93] == 0
									and board[92] == 12 and not isAttacked(96, 1) and not isAttacked(95, 1) then
									n = n + 1
									list[n] = 96 + 128 * 94 + 131072 * 4
								end
							end
						end
					end
				else
					local dirs, nd
					if t == 3 then
						dirs, nd = BDIR, 4
					elseif t == 4 then
						dirs, nd = RDIR, 4
					end
					if t == 5 then
						for pass = 1, 2 do
							local dd = (pass == 1) and BDIR or RDIR
							for i = 1, 4 do
								local d = dd[i]
								local to = sq + d
								local tp = board[to]
								while tp == 0 do
									if not caps then
										n = n + 1
										list[n] = sq + 128 * to
									end
									to = to + d
									tp = board[to]
								end
								if tp ~= 16 and PCOL[tp] == them then
									n = n + 1
									list[n] = sq + 128 * to
								end
							end
						end
					else
						for i = 1, nd do
							local d = dirs[i]
							local to = sq + d
							local tp = board[to]
							while tp == 0 do
								if not caps then
									n = n + 1
									list[n] = sq + 128 * to
								end
								to = to + d
								tp = board[to]
							end
							if tp ~= 16 and PCOL[tp] == them then
								n = n + 1
								list[n] = sq + 128 * to
							end
						end
					end
				end
			end
		end
	end
	return n
end

------------------------------------------------------------------------------------------------
-- make / unmake
------------------------------------------------------------------------------------------------
local function makeMove(m, inChk)
	local from = m % 128
	local rest = m // 128
	local to = rest % 128
	rest = rest // 128
	local promo = rest % 8
	local flag = rest // 8
	local us = side
	local p = board[from]
	local captured = board[to]
	local s0 = sp

	uCastle[s0], uEp[s0], uHalf[s0] = castle, ep, half
	uH1[s0], uH2[s0] = h1, h2
	uMg[s0], uEg[s0], uPh[s0] = mgS, egS, phase
	uK1[s0], uK2[s0] = kingSq1, kingSq2
	uN1[s0], uN2[s0] = npm1, npm2
	uQ1[s0], uQ2[s0] = qsq1, qsq2

	local nh1, nh2 = h1, h2
	local nmg, neg, nph = mgS, egS, phase

	-- lift the moving piece
	nh1 = bxor(nh1, Z1[p * 128 + from])
	nh2 = bxor(nh2, Z2[p * 128 + from])
	nmg = nmg - PSTMG[p][from]
	neg = neg - PSTEG[p][from]
	board[from] = 0

	if flag == 2 then
		local capSq = (us == 1) and (to - 10) or (to + 10)
		captured = board[capSq]
		board[capSq] = 0
		nh1 = bxor(nh1, Z1[captured * 128 + capSq])
		nh2 = bxor(nh2, Z2[captured * 128 + capSq])
		nmg = nmg - PSTMG[captured][capSq]
		neg = neg - PSTEG[captured][capSq]
	elseif captured ~= 0 then
		nh1 = bxor(nh1, Z1[captured * 128 + to])
		nh2 = bxor(nh2, Z2[captured * 128 + to])
		nmg = nmg - PSTMG[captured][to]
		neg = neg - PSTEG[captured][to]
		nph = nph - PHASEW[PTYPE[captured]]
		if captured > 8 then
			if captured ~= 9 then npm2 = npm2 - 1 end
		elseif captured ~= 1 then
			npm1 = npm1 - 1
		end
	end
	uCapt[s0] = captured

	local np = p
	if promo ~= 0 then
		np = promo + ((us == 2) and 8 or 0)
		nph = nph + PHASEW[promo]
		if us == 1 then npm1 = npm1 + 1 else npm2 = npm2 + 1 end
	end
	board[to] = np
	nh1 = bxor(nh1, Z1[np * 128 + to])
	nh2 = bxor(nh2, Z2[np * 128 + to])
	nmg = nmg + PSTMG[np][to]
	neg = neg + PSTEG[np][to]

	if flag == 3 then
		local rf, rt = to + 1, to - 1
		local rook = board[rf]
		board[rf] = 0
		board[rt] = rook
		nh1 = bxor(bxor(nh1, Z1[rook * 128 + rf]), Z1[rook * 128 + rt])
		nh2 = bxor(bxor(nh2, Z2[rook * 128 + rf]), Z2[rook * 128 + rt])
		nmg = nmg - PSTMG[rook][rf] + PSTMG[rook][rt]
		neg = neg - PSTEG[rook][rf] + PSTEG[rook][rt]
	elseif flag == 4 then
		local rf, rt = to - 2, to + 1
		local rook = board[rf]
		board[rf] = 0
		board[rt] = rook
		nh1 = bxor(bxor(nh1, Z1[rook * 128 + rf]), Z1[rook * 128 + rt])
		nh2 = bxor(bxor(nh2, Z2[rook * 128 + rf]), Z2[rook * 128 + rt])
		nmg = nmg - PSTMG[rook][rf] + PSTMG[rook][rt]
		neg = neg - PSTEG[rook][rf] + PSTEG[rook][rt]
	end

	if p == 6 then
		kingSq1 = to
	elseif p == 14 then
		kingSq2 = to
	end
	if np == 5 then
		qsq1 = to
	elseif np == 13 then
		qsq2 = to
	end
	if captured == 5 then
		qsq1 = (qsq1 == to) and 0 or qsq1
	elseif captured == 13 then
		qsq2 = (qsq2 == to) and 0 or qsq2
	end

	-- castling rights, en passant, clocks, side
	local oldCastle = castle
	castle = band(band(castle, CMASK[from]), CMASK[to])
	if castle ~= oldCastle then
		nh1 = bxor(bxor(nh1, ZC1[oldCastle]), ZC1[castle])
		nh2 = bxor(bxor(nh2, ZC2[oldCastle]), ZC2[castle])
	end
	if ep ~= 0 then
		nh1 = bxor(nh1, ZE1[ep])
		nh2 = bxor(nh2, ZE2[ep])
	end
	if flag == 1 then
		ep = (from + to) // 2
		nh1 = bxor(nh1, ZE1[ep])
		nh2 = bxor(nh2, ZE2[ep])
	else
		ep = 0
	end
	if PTYPE[p] == 1 or captured ~= 0 then
		half = 0
	else
		half = half + 1
	end
	side = 3 - us
	nh1 = bxor(nh1, ZS1)
	nh2 = bxor(nh2, ZS2)

	h1, h2, mgS, egS, phase = nh1, nh2, nmg, neg, nph
	sp = s0 + 1
	posH1[sp], posH2[sp] = h1, h2

	-- legality: our own king must not be attacked
	local ksq = (us == 1) and kingSq1 or kingSq2
	local legalMove
	if p == 6 or p == 14 or flag == 2 or inChk ~= false then
		legalMove = not isAttacked(ksq, 3 - us)
	else
		-- our king was safe before the move: only a discovered attack through `from` can hurt it
		local step = RAYDIR[ksq][from]
		legalMove = true
		if step ~= 0 then
			local sq = ksq + step
			local q = board[sq]
			while q == 0 do
				sq = sq + step
				q = board[sq]
			end
			if us == 1 then
				if step == 1 or step == -1 or step == 10 or step == -10 then
					if q == 12 or q == 13 then legalMove = false end
				elseif q == 11 or q == 13 then
					legalMove = false
				end
			else
				if step == 1 or step == -1 or step == 10 or step == -10 then
					if q == 4 or q == 5 then legalMove = false end
				elseif q == 3 or q == 5 then
					legalMove = false
				end
			end
		end
	end
	if not legalMove then
		-- undo
		sp = s0
		side = us
		local piece = board[to]
		if promo ~= 0 then
			piece = (us == 1) and 1 or 9
		end
		board[from] = piece
		if flag == 2 then
			board[to] = 0
			local capSq = (us == 1) and (to - 10) or (to + 10)
			board[capSq] = uCapt[s0]
		else
			board[to] = uCapt[s0]
		end
		if flag == 3 then
			board[to + 1] = board[to - 1]
			board[to - 1] = 0
		elseif flag == 4 then
			board[to - 2] = board[to + 1]
			board[to + 1] = 0
		end
		castle, ep, half = uCastle[s0], uEp[s0], uHalf[s0]
		h1, h2 = uH1[s0], uH2[s0]
		mgS, egS, phase = uMg[s0], uEg[s0], uPh[s0]
		kingSq1, kingSq2 = uK1[s0], uK2[s0]
		npm1, npm2 = uN1[s0], uN2[s0]
		qsq1, qsq2 = uQ1[s0], uQ2[s0]
		return false
	end
	return true
end

local function unmakeMove(m)
	local from = m % 128
	local rest = m // 128
	local to = rest % 128
	rest = rest // 128
	local promo = rest % 8
	local flag = rest // 8
	sp = sp - 1
	local s0 = sp
	local us = 3 - side
	side = us
	local piece = board[to]
	if promo ~= 0 then
		piece = (us == 1) and 1 or 9
	end
	board[from] = piece
	if flag == 2 then
		board[to] = 0
		local capSq = (us == 1) and (to - 10) or (to + 10)
		board[capSq] = uCapt[s0]
	else
		board[to] = uCapt[s0]
	end
	if flag == 3 then
		board[to + 1] = board[to - 1]
		board[to - 1] = 0
	elseif flag == 4 then
		board[to - 2] = board[to + 1]
		board[to + 1] = 0
	end
	castle, ep, half = uCastle[s0], uEp[s0], uHalf[s0]
	h1, h2 = uH1[s0], uH2[s0]
	mgS, egS, phase = uMg[s0], uEg[s0], uPh[s0]
	kingSq1, kingSq2 = uK1[s0], uK2[s0]
	npm1, npm2 = uN1[s0], uN2[s0]
	qsq1, qsq2 = uQ1[s0], uQ2[s0]
end

local function makeNull()
	local s0 = sp
	uEp[s0], uH1[s0], uH2[s0], uHalf[s0] = ep, h1, h2, half
	if ep ~= 0 then
		h1 = bxor(h1, ZE1[ep])
		h2 = bxor(h2, ZE2[ep])
	end
	ep = 0
	half = half + 1
	side = 3 - side
	h1 = bxor(h1, ZS1)
	h2 = bxor(h2, ZS2)
	sp = s0 + 1
	posH1[sp], posH2[sp] = h1, h2
end

local function unmakeNull()
	sp = sp - 1
	local s0 = sp
	side = 3 - side
	ep, h1, h2, half = uEp[s0], uH1[s0], uH2[s0], uHalf[s0]
end

------------------------------------------------------------------------------------------------
-- FEN
------------------------------------------------------------------------------------------------
local FEN_PIECE = {
	P = 1, N = 2, B = 3, R = 4, Q = 5, K = 6,
	p = 9, n = 10, b = 11, r = 12, q = 13, k = 14,
}
local PIECE_FEN = { "P", "N", "B", "R", "Q", "K", [9] = "p", [10] = "n", [11] = "b", [12] = "r", [13] = "q", [14] = "k" }

local function recompute()
	h1, h2, mgS, egS, phase = 0, 0, 0, 0, 0
	npm1, npm2 = 0, 0
	qsq1, qsq2 = 0, 0
	for r = 0, 7 do
		for f = 0, 7 do
			local sq = sqOf(r, f)
			local p = board[sq]
			if p ~= 0 then
				h1 = bxor(h1, Z1[p * 128 + sq])
				h2 = bxor(h2, Z2[p * 128 + sq])
				mgS = mgS + PSTMG[p][sq]
				egS = egS + PSTEG[p][sq]
				phase = phase + PHASEW[PTYPE[p]]
				local pt = PTYPE[p]
				if pt >= 2 and pt <= 5 then
					if p < 9 then npm1 = npm1 + 1 else npm2 = npm2 + 1 end
				end
				if p == 6 then
					kingSq1 = sq
				elseif p == 14 then
					kingSq2 = sq
				elseif p == 5 then
					qsq1 = sq
				elseif p == 13 then
					qsq2 = sq
				end
			end
		end
	end
	h1 = bxor(h1, ZC1[castle])
	h2 = bxor(h2, ZC2[castle])
	if ep ~= 0 then
		h1 = bxor(h1, ZE1[ep])
		h2 = bxor(h2, ZE2[ep])
	end
	if side == 2 then
		h1 = bxor(h1, ZS1)
		h2 = bxor(h2, ZS2)
	end
end

local function setFen(fen)
	for i = 1, 120 do
		board[i] = 16
	end
	for r = 0, 7 do
		for f = 0, 7 do
			board[sqOf(r, f)] = 0
		end
	end
	local placement, stm, cast, eps, hm, fm = string.match(fen, "^%s*(%S+)%s+(%S+)%s*(%S*)%s*(%S*)%s*(%S*)%s*(%S*)")
	if not placement then
		return false
	end
	local r, f = 7, 0
	for ch in string.gmatch(placement, ".") do
		if ch == "/" then
			r = r - 1
			f = 0
		elseif string.match(ch, "%d") then
			f = f + tonumber(ch)
		else
			local p = FEN_PIECE[ch]
			if not p or r < 0 or f > 7 then
				return false
			end
			board[sqOf(r, f)] = p
			f = f + 1
		end
	end
	side = (stm == "b") and 2 or 1
	castle = 0
	if cast and cast ~= "-" then
		if string.find(cast, "K", 1, true) then castle = castle + 1 end
		if string.find(cast, "Q", 1, true) then castle = castle + 2 end
		if string.find(cast, "k", 1, true) then castle = castle + 4 end
		if string.find(cast, "q", 1, true) then castle = castle + 8 end
	end
	ep = 0
	if eps and eps ~= "-" and #eps == 2 then
		local ef = string.byte(eps, 1) - 97
		local er = tonumber(string.sub(eps, 2, 2))
		if ef >= 0 and ef <= 7 and er then
			ep = sqOf(er - 1, ef)
		end
	end
	half = tonumber(hm) or 0
	fullmove = tonumber(fm) or 1
	kingSq1, kingSq2 = 0, 0
	recompute()
	if kingSq1 == 0 or kingSq2 == 0 then
		return false
	end
	-- castling rights are only kept when king and rook really stand on their home squares
	if board[26] ~= 6 then castle = band(castle, 12) end
	if board[96] ~= 14 then castle = band(castle, 3) end
	if board[29] ~= 4 then castle = band(castle, 14) end
	if board[22] ~= 4 then castle = band(castle, 13) end
	if board[99] ~= 12 then castle = band(castle, 11) end
	if board[92] ~= 12 then castle = band(castle, 7) end
	-- an en-passant square is only meaningful if a pawn can really capture there
	if ep ~= 0 then
		local ok = false
		if side == 1 then
			ok = board[ep - 9] == 1 or board[ep - 11] == 1
		else
			ok = board[ep + 9] == 9 or board[ep + 11] == 9
		end
		if not ok then
			ep = 0
		end
	end
	recompute()
	sp = 1
	posH1[1], posH2[1] = h1, h2
	return true
end

local function sqName(sq)
	local r = (sq - 22) // 10
	local f = (sq - 22) % 10
	return string.char(97 + f) .. tostring(r + 1)
end

local PROMO_CHAR = { [2] = "n", [3] = "b", [4] = "r", [5] = "q" }
local function moveToUci(m)
	local from = m % 128
	local rest = m // 128
	local to = rest % 128
	local promo = (rest // 128) % 8
	return sqName(from) .. sqName(to) .. (PROMO_CHAR[promo] or "")
end

------------------------------------------------------------------------------------------------
-- static exchange evaluation
------------------------------------------------------------------------------------------------
local seeGain = {}
local seeRemSq, seeRemPc = {}, {}

local function leastAttacker(sq, col)
	if col == 1 then
		if board[sq - 9] == 1 then return sq - 9 end
		if board[sq - 11] == 1 then return sq - 11 end
	else
		if board[sq + 9] == 9 then return sq + 9 end
		if board[sq + 11] == 9 then return sq + 11 end
	end
	local kn = (col == 1) and 2 or 10
	for i = 1, 8 do
		local s = sq + KN[i]
		if board[s] == kn then return s end
	end
	local b = (col == 1) and 3 or 11
	local r = (col == 1) and 4 or 12
	local q = (col == 1) and 5 or 13
	local k = (col == 1) and 6 or 14
	local qsq = 0
	for i = 1, 4 do
		local d = BDIR[i]
		local s = sq + d
		local p = board[s]
		while p == 0 do
			s = s + d
			p = board[s]
		end
		if p == b then return s end
		if p == q and qsq == 0 then qsq = s end
	end
	for i = 1, 4 do
		local d = RDIR[i]
		local s = sq + d
		local p = board[s]
		while p == 0 do
			s = s + d
			p = board[s]
		end
		if p == r then return s end
		if p == q and qsq == 0 then qsq = s end
	end
	if qsq ~= 0 then return qsq end
	for i = 1, 8 do
		local s = sq + KG[i]
		if board[s] == k then return s end
	end
	return 0
end

local function see(m)
	local from = m % 128
	local rest = m // 128
	local to = rest % 128
	local flag = (rest // 128) // 8
	local target = board[to]
	local value0
	if flag == 2 then
		value0 = SEEV[1]
	elseif target ~= 0 then
		value0 = SEEV[PTYPE[target]]
	else
		value0 = 0
	end
	local piece = board[from]
	local col = PCOL[piece]
	local ptv = SEEV[PTYPE[piece]]
	local gain = seeGain
	gain[0] = value0
	local d = 0
	local nrem = 1
	seeRemSq[1], seeRemPc[1] = from, piece
	board[from] = 0
	while true do
		d = d + 1
		gain[d] = ptv - gain[d - 1]
		if (-gain[d - 1] > gain[d] and -gain[d - 1] or gain[d]) < 0 then
			break
		end
		col = 3 - col
		local asq = leastAttacker(to, col)
		if asq == 0 then
			break
		end
		local ap = board[asq]
		ptv = SEEV[PTYPE[ap]]
		nrem = nrem + 1
		seeRemSq[nrem], seeRemPc[nrem] = asq, ap
		board[asq] = 0
	end
	for i = 1, nrem do
		board[seeRemSq[i]] = seeRemPc[i]
	end
	d = d - 1
	while d > 0 do
		local a, b = -gain[d - 1], gain[d]
		gain[d - 1] = -(a > b and a or b)
		d = d - 1
	end
	return gain[0]
end

------------------------------------------------------------------------------------------------
-- styles
------------------------------------------------------------------------------------------------
-- mob: mobility weight, atkFor: weight of attacks on the opponent king, atkAgainst: weight of attacks
-- on our own king, shield: own pawn shield, struct: pawn structure, passed: passed pawns,
-- draw: value of a draw for the engine (negative = avoids draws), advance: reward for pawn advances
local STYLE_PARAMS = {
	-- archetypes
	Normal = { arch = "N", gambit = 40, dev = 1.0, simplify = 1.0, mob = 1.0, atkFor = 1.0, atkAgainst = 1.0, shield = 1.0, struct = 1.0, passed = 1.0, draw = 0, advance = 0, rootCapture = 0, rootCheck = 0, rootQuiet = 0, rootCastle = 4 },
	Aggressive = { arch = "A", gambit = 120, dev = 1.2, simplify = 0.5, mob = 1.25, atkFor = 1.7, atkAgainst = 0.8, shield = 0.7, struct = 0.9, passed = 1.1, draw = -35, advance = 1.0, rootCapture = 7, rootCheck = 10, rootQuiet = 0, rootCastle = 0 },
	Defensive = { arch = "D", gambit = 15, dev = 1.0, simplify = 1.2, mob = 0.95, atkFor = 0.8, atkAgainst = 1.4, shield = 1.7, struct = 1.2, passed = 1.0, draw = 15, advance = -0.5, rootCapture = 0, rootCheck = 0, rootQuiet = 2, rootCastle = 10 },
	Passive = { arch = "P", gambit = 10, dev = 0.9, simplify = 1.5, mob = 0.8, atkFor = 0.5, atkAgainst = 1.3, shield = 1.4, struct = 1.5, passed = 0.9, draw = 30, advance = -1.5, rootCapture = -3, rootCheck = -4, rootQuiet = 6, rootCastle = 8 },
	-- famous players (approximate playing character, not imitation of their games)
	Tal = { arch = "A", gambit = 180, dev = 1.3, simplify = 0.3, mob = 1.3, atkFor = 2.0, atkAgainst = 0.7, shield = 0.6, struct = 0.8, passed = 1.1, draw = -50, advance = 1.5, rootCapture = 10, rootCheck = 12, rootQuiet = -2, rootCastle = 0 },
	Petrosian = { arch = "D", gambit = 10, dev = 0.9, simplify = 1.3, mob = 0.9, atkFor = 0.6, atkAgainst = 1.8, shield = 1.8, struct = 1.3, passed = 1.0, draw = 25, advance = -1.0, rootCapture = -2, rootCheck = -4, rootQuiet = 5, rootCastle = 10 },
	Fischer = { arch = "N", gambit = 50, dev = 1.1, simplify = 1.0, mob = 1.1, atkFor = 1.1, atkAgainst = 1.0, shield = 1.0, struct = 1.1, passed = 1.2, draw = -10, advance = 0.3, rootCapture = 2, rootCheck = 0, rootQuiet = 0, rootCastle = 4 },
	Kasparov = { arch = "A", gambit = 90, dev = 1.2, simplify = 0.7, mob = 1.4, atkFor = 1.5, atkAgainst = 0.9, shield = 0.9, struct = 1.0, passed = 1.2, draw = -30, advance = 0.8, rootCapture = 4, rootCheck = 6, rootQuiet = 0, rootCastle = 2 },
	Karpov = { arch = "P", gambit = 20, dev = 1.0, simplify = 1.2, mob = 1.2, atkFor = 0.7, atkAgainst = 1.2, shield = 1.2, struct = 1.5, passed = 1.1, draw = 10, advance = -0.5, rootCapture = 0, rootCheck = -2, rootQuiet = 4, rootCastle = 6 },
	Carlsen = { arch = "N", gambit = 40, dev = 1.0, simplify = 1.3, mob = 1.0, atkFor = 1.0, atkAgainst = 1.0, shield = 1.1, struct = 1.2, passed = 1.4, draw = -15, advance = 0.2, rootCapture = 0, rootCheck = 0, rootQuiet = 2, rootCastle = 4 },
	Capablanca = { arch = "P", gambit = 20, dev = 1.1, simplify = 1.6, mob = 1.0, atkFor = 0.8, atkAgainst = 1.0, shield = 1.1, struct = 1.2, passed = 1.3, draw = 0, advance = 0, rootCapture = 1, rootCheck = -2, rootQuiet = 3, rootCastle = 6 },
	Morphy = { arch = "A", gambit = 150, dev = 2.0, simplify = 0.6, mob = 1.3, atkFor = 1.6, atkAgainst = 0.8, shield = 0.8, struct = 0.9, passed = 1.0, draw = -30, advance = 0.6, rootCapture = 5, rootCheck = 8, rootQuiet = 0, rootCastle = 8 },
	Alien = { arch = "A", gambit = 280, dev = 1.2, simplify = 0.4, mob = 1.3, atkFor = 1.9, atkAgainst = 0.7, shield = 0.6, struct = 0.8, passed = 1.1, draw = -45, advance = 1.2, rootCapture = 9, rootCheck = 11, rootQuiet = -1, rootCastle = 0 },
}
Claude1.STYLES = { "Normal", "Aggressive", "Defensive", "Passive", "Tal", "Petrosian", "Fischer", "Kasparov", "Karpov", "Carlsen", "Capablanca", "Morphy", "Alien" }
Claude1.STYLE_INFO = {
	Normal = "Balanced play that adapts to the position.",
	Aggressive = "Attacks, tactics and checkmates first.",
	Defensive = "King safety, solid structure, counterplay.",
	Passive = "Low risk, positional stability.",
	Tal = "Mikhail Tal: sacrifices and wild attacks, loves gambits.",
	Petrosian = "Tigran Petrosian: prophylaxis and an iron-solid defence.",
	Fischer = "Bobby Fischer: clear plans, precise technique, 1.e4.",
	Kasparov = "Garry Kasparov: dynamic initiative and active pieces.",
	Karpov = "Anatoly Karpov: quiet positional squeeze.",
	Carlsen = "Magnus Carlsen: universal, grinds out small edges.",
	Capablanca = "Jose Capablanca: simple, clear, trades into winning endgames.",
	Morphy = "Paul Morphy: rapid development and open attacking play.",
	Alien = "Gambit hunter: Alien and Martian gambits, sharp attacks.",
}
local style = STYLE_PARAMS.Normal
local styleName = "Normal"
local rootSide = 1
local drawBase = 0

------------------------------------------------------------------------------------------------
-- evaluation
------------------------------------------------------------------------------------------------
local wPawnCnt, bPawnCnt, wMinR, bMaxR = {}, {}, {}, {}
for i = 1, 12 do
	wPawnCnt[i], bPawnCnt[i], wMinR[i], bMaxR[i] = 0, 0, 8, -1
end
local zoneStamp = 0
local zoneW, zoneB = {}, {} -- squares around the white / black king
for i = 1, 120 do
	zoneW[i], zoneB[i] = 0, 0
end
local PASSED_BONUS = { 0, 6, 12, 24, 44, 76, 120, 0 } -- by relative rank (index = rank + 1)
local MOB_N, MOB_B, MOB_R, MOB_Q = 4, 3, 2, 1
local ATK_UNIT = { 0, 2, 2, 3, 5, 0 }
local attackBoost = 1.35
local THREAT = { [2] = 18, [3] = 18, [4] = 30, [5] = 40 }
local LAZY = 260

local function kdist(a, b)
	local dr = (a - 22) // 10 - (b - 22) // 10
	local df = (a - 22) % 10 - (b - 22) % 10
	if dr < 0 then dr = -dr end
	if df < 0 then df = -df end
	return (dr > df) and dr or df
end

local function centerDist(sq)
	local r = (sq - 22) // 10
	local f = (sq - 22) % 10
	return ((r <= 3) and (3 - r) or (r - 4)) + ((f <= 3) and (3 - f) or (f - 4))
end

local function dynamicTerms()
	local pawnCntW, pawnCntB, minW, maxB = wPawnCnt, bPawnCnt, wMinR, bMaxR
	for i = 1, 12 do
		pawnCntW[i], pawnCntB[i], minW[i], maxB[i] = 0, 0, 8, -1
	end
	zoneStamp = zoneStamp + 1
	local stamp = zoneStamp
	-- king zones
	do
		local k = kingSq1
		zoneW[k] = stamp
		for i = 1, 8 do zoneW[k + KG[i]] = stamp end
		zoneW[k + 20] = stamp
		zoneW[k + 19] = stamp
		zoneW[k + 21] = stamp
		k = kingSq2
		zoneB[k] = stamp
		for i = 1, 8 do zoneB[k + KG[i]] = stamp end
		zoneB[k - 20] = stamp
		zoneB[k - 19] = stamp
		zoneB[k - 21] = stamp
	end

	local dmg, deg = 0, 0
	local wBishops, bBishops = 0, 0
	local wMinor, bMinor, wHeavy, bHeavy, pawns = 0, 0, 0, 0, 0
	local pawnsW, pawnsB = 0, 0
	local wPC0, wPC1, bPC0, bPC1 = 0, 0, 0, 0 -- own pawns on dark(0)/light(1) squares
	local wBishopCol, bBishopCol = -1, -1
	local atkUnitsW, atkCntW, atkUnitsB, atkCntB = 0, 0, 0, 0
	local mobMul = style.mob

	-- pass 1: pawn files
	for r = 0, 7 do
		local base = 22 + r * 10
		for f = 0, 7 do
			local p = board[base + f]
			if p == 1 then
				pawnCntW[f + 2] = pawnCntW[f + 2] + 1
				if r < minW[f + 2] then minW[f + 2] = r end
				pawns = pawns + 1
				pawnsW = pawnsW + 1
				if (r + f) % 2 == 0 then wPC0 = wPC0 + 1 else wPC1 = wPC1 + 1 end
			elseif p == 9 then
				pawnCntB[f + 2] = pawnCntB[f + 2] + 1
				if r > maxB[f + 2] then maxB[f + 2] = r end
				pawns = pawns + 1
				pawnsB = pawnsB + 1
				if (r + f) % 2 == 0 then bPC0 = bPC0 + 1 else bPC1 = bPC1 + 1 end
			end
		end
	end

	-- pass 2: pieces
	for r = 0, 7 do
		local base = 22 + r * 10
		for f = 0, 7 do
			local sq = base + f
			local p = board[sq]
			if p ~= 0 then
				local t = PTYPE[p]
				-- a minor/major piece attacked by an enemy pawn is in real danger
				if t >= 2 and t <= 5 then
					if p < 9 then
						if board[sq + 9] == 9 or board[sq + 11] == 9 then
							dmg = dmg - THREAT[t]
							deg = deg - THREAT[t]
						end
					elseif board[sq - 9] == 1 or board[sq - 11] == 1 then
						dmg = dmg + THREAT[t]
						deg = deg + THREAT[t]
					end
				end
				if p < 9 then
					-- ---------------- white piece ----------------
					if t == 1 then
						local passed = (maxB[f + 1] <= r) and (maxB[f + 2] <= r) and (maxB[f + 3] <= r)
						if passed then
							local b = PASSED_BONUS[r + 1] * style.passed
							if board[sq + 10] ~= 0 then b = b * 0.5 end
							dmg = dmg + b // 2
							deg = deg + b
							if r >= 2 then
								local ps = 92 + f
								deg = deg + (kdist(kingSq2, ps) - kdist(kingSq1, ps)) * (r - 1) * 2
							end
						end
						if pawnCntW[f + 2] > 1 then
							dmg = dmg - 8 * style.struct
							deg = deg - 14 * style.struct
						end
						if pawnCntW[f + 1] == 0 and pawnCntW[f + 3] == 0 then
							dmg = dmg - 10 * style.struct
							deg = deg - 16 * style.struct
						end
						if board[sq - 1] == 1 or board[sq + 1] == 1 or board[sq - 9] == 1 or board[sq - 11] == 1 then
							local b = (3 + r * 2) * style.struct
							dmg = dmg + b
							deg = deg + b
						end
						if style.advance ~= 0 then
							dmg = dmg + r * style.advance
						end
					elseif t == 2 then
						wMinor = wMinor + 1
						local cnt, zh = 0, 0
						for i = 1, 8 do
							local s = sq + KN[i]
							local tp = board[s]
							if tp == 0 or (tp ~= 16 and PCOL[tp] == 2) then
								cnt = cnt + 1
								if zoneB[s] == stamp then zh = zh + 1 end
							end
						end
						local b = (cnt - 4) * MOB_N * mobMul
						dmg = dmg + b
						deg = deg + b
						if r >= 3 and r <= 5 and (board[sq - 9] == 1 or board[sq - 11] == 1)
							and maxB[f + 1] <= r and maxB[f + 3] <= r then
							dmg = dmg + 20 * style.struct
							deg = deg + 10 * style.struct
						end
						if zh > 0 then atkUnitsW = atkUnitsW + ATK_UNIT[2]; atkCntW = atkCntW + 1 end
					elseif t == 3 or t == 4 or t == 5 then
						local cnt, zh = 0, 0
						if t ~= 4 then
							for i = 1, 4 do
								local d = BDIR[i]
								local s = sq + d
								local tp = board[s]
								while tp == 0 do
									cnt = cnt + 1
									if zoneB[s] == stamp then zh = zh + 1 end
									s = s + d
									tp = board[s]
								end
								if tp ~= 16 and PCOL[tp] == 2 then
									cnt = cnt + 1
									if zoneB[s] == stamp then zh = zh + 1 end
								end
							end
						end
						if t ~= 3 then
							for i = 1, 4 do
								local d = RDIR[i]
								local s = sq + d
								local tp = board[s]
								while tp == 0 do
									cnt = cnt + 1
									if zoneB[s] == stamp then zh = zh + 1 end
									s = s + d
									tp = board[s]
								end
								if tp ~= 16 and PCOL[tp] == 2 then
									cnt = cnt + 1
									if zoneB[s] == stamp then zh = zh + 1 end
								end
							end
						end
						if t == 3 then
							wBishops = wBishops + 1
							wMinor = wMinor + 1
							wBishopCol = (r + f) % 2
							local same = (wBishopCol == 0) and wPC0 or wPC1
							local b = (cnt - 6) * MOB_B * mobMul
							if same > 3 then b = b - (same - 3) * 3 * style.struct end
							dmg = dmg + b
							deg = deg + b
						elseif t == 4 then
							wHeavy = wHeavy + 1
							dmg = dmg + (cnt - 6) * MOB_R * mobMul
							deg = deg + (cnt - 6) * 2 * MOB_R * mobMul
							if pawnCntW[f + 2] == 0 then
								if pawnCntB[f + 2] == 0 then
									dmg = dmg + 22
									deg = deg + 12
								else
									dmg = dmg + 10
									deg = deg + 8
								end
							end
							if r == 6 then
								dmg = dmg + 14
								deg = deg + 22
							end
						else
							wHeavy = wHeavy + 1
							local b = (cnt - 13) * MOB_Q * mobMul
							dmg = dmg + b
							deg = deg + b
						end
						if zh > 0 then atkUnitsW = atkUnitsW + ATK_UNIT[t]; atkCntW = atkCntW + 1 end
					end
				else
					-- ---------------- black piece ----------------
					if t == 1 then
						local passed = (minW[f + 1] >= r) and (minW[f + 2] >= r) and (minW[f + 3] >= r)
						if passed then
							local b = PASSED_BONUS[8 - r] * style.passed
							if board[sq - 10] ~= 0 then b = b * 0.5 end
							dmg = dmg - b // 2
							deg = deg - b
							if r <= 5 then
								local ps = 22 + f
								deg = deg - (kdist(kingSq1, ps) - kdist(kingSq2, ps)) * (6 - r) * 2
							end
						end
						if pawnCntB[f + 2] > 1 then
							dmg = dmg + 8 * style.struct
							deg = deg + 14 * style.struct
						end
						if pawnCntB[f + 1] == 0 and pawnCntB[f + 3] == 0 then
							dmg = dmg + 10 * style.struct
							deg = deg + 16 * style.struct
						end
						if board[sq - 1] == 9 or board[sq + 1] == 9 or board[sq + 9] == 9 or board[sq + 11] == 9 then
							local b = (3 + (7 - r) * 2) * style.struct
							dmg = dmg - b
							deg = deg - b
						end
						if style.advance ~= 0 then
							dmg = dmg - (7 - r) * style.advance
						end
					elseif t == 2 then
						bMinor = bMinor + 1
						local cnt, zh = 0, 0
						for i = 1, 8 do
							local s = sq + KN[i]
							local tp = board[s]
							if tp == 0 or (tp ~= 16 and PCOL[tp] == 1) then
								cnt = cnt + 1
								if zoneW[s] == stamp then zh = zh + 1 end
							end
						end
						local b = (cnt - 4) * MOB_N * mobMul
						dmg = dmg - b
						deg = deg - b
						if r >= 2 and r <= 4 and (board[sq + 9] == 9 or board[sq + 11] == 9)
							and minW[f + 1] >= r and minW[f + 3] >= r then
							dmg = dmg - 20 * style.struct
							deg = deg - 10 * style.struct
						end
						if zh > 0 then atkUnitsB = atkUnitsB + ATK_UNIT[2]; atkCntB = atkCntB + 1 end
					elseif t == 3 or t == 4 or t == 5 then
						local cnt, zh = 0, 0
						if t ~= 4 then
							for i = 1, 4 do
								local d = BDIR[i]
								local s = sq + d
								local tp = board[s]
								while tp == 0 do
									cnt = cnt + 1
									if zoneW[s] == stamp then zh = zh + 1 end
									s = s + d
									tp = board[s]
								end
								if tp ~= 16 and PCOL[tp] == 1 then
									cnt = cnt + 1
									if zoneW[s] == stamp then zh = zh + 1 end
								end
							end
						end
						if t ~= 3 then
							for i = 1, 4 do
								local d = RDIR[i]
								local s = sq + d
								local tp = board[s]
								while tp == 0 do
									cnt = cnt + 1
									if zoneW[s] == stamp then zh = zh + 1 end
									s = s + d
									tp = board[s]
								end
								if tp ~= 16 and PCOL[tp] == 1 then
									cnt = cnt + 1
									if zoneW[s] == stamp then zh = zh + 1 end
								end
							end
						end
						if t == 3 then
							bBishops = bBishops + 1
							bMinor = bMinor + 1
							bBishopCol = (r + f) % 2
							local same = (bBishopCol == 0) and bPC0 or bPC1
							local b = (cnt - 6) * MOB_B * mobMul
							if same > 3 then b = b - (same - 3) * 3 * style.struct end
							dmg = dmg - b
							deg = deg - b
						elseif t == 4 then
							bHeavy = bHeavy + 1
							dmg = dmg - (cnt - 6) * MOB_R * mobMul
							deg = deg - (cnt - 6) * 2 * MOB_R * mobMul
							if pawnCntB[f + 2] == 0 then
								if pawnCntW[f + 2] == 0 then
									dmg = dmg - 22
									deg = deg - 12
								else
									dmg = dmg - 10
									deg = deg - 8
								end
							end
							if r == 1 then
								dmg = dmg - 14
								deg = deg - 22
							end
						else
							bHeavy = bHeavy + 1
							local b = (cnt - 13) * MOB_Q * mobMul
							dmg = dmg - b
							deg = deg - b
						end
						if zh > 0 then atkUnitsB = atkUnitsB + ATK_UNIT[t]; atkCntB = atkCntB + 1 end
					end
				end
			end
		end
	end

	-- insufficient material -> dead draw
	if pawns == 0 and wHeavy == 0 and bHeavy == 0 and wMinor <= 1 and bMinor <= 1 then
		return nil
	end

	-- development: minor pieces still on their start squares (fades out with the game phase)
	do
		local devW = (board[23] == 2 and 1 or 0) + (board[28] == 2 and 1 or 0)
			+ (board[24] == 3 and 1 or 0) + (board[27] == 3 and 1 or 0)
		local devB = (board[93] == 10 and 1 or 0) + (board[98] == 10 and 1 or 0)
			+ (board[94] == 11 and 1 or 0) + (board[97] == 11 and 1 or 0)
		dmg = dmg - (devW - devB) * 9 * style.dev
	end

	-- mop-up: drive a lone king to the edge and bring the winning king close
	if pawnsB == 0 and bHeavy == 0 and bMinor == 0 and (wHeavy * 5 + wMinor * 3) >= 5 then
		local bonus = 12 * centerDist(kingSq2) + 6 * (7 - kdist(kingSq1, kingSq2))
		dmg = dmg + bonus
		deg = deg + bonus
	elseif pawnsW == 0 and wHeavy == 0 and wMinor == 0 and (bHeavy * 5 + bMinor * 3) >= 5 then
		local bonus = 12 * centerDist(kingSq1) + 6 * (7 - kdist(kingSq1, kingSq2))
		dmg = dmg - bonus
		deg = deg - bonus
	end

	-- opposite-coloured bishops (and nothing else but pawns) are drawish
	local scale = 1
	if wBishops == 1 and bBishops == 1 and wMinor == 1 and bMinor == 1 and wHeavy == 0 and bHeavy == 0
		and wBishopCol ~= bBishopCol then
		scale = 0.55
	end

	if wBishops >= 2 then dmg = dmg + 28; deg = deg + 48 end
	if bBishops >= 2 then dmg = dmg - 28; deg = deg - 48 end

	-- king safety: attack zone danger
	local factorOnBlack = (rootSide == 1) and style.atkFor or style.atkAgainst -- white attacking black king
	local factorOnWhite = (rootSide == 2) and style.atkFor or style.atkAgainst
	if atkCntW >= 2 then
		local danger = atkUnitsW * (atkUnitsW + 2 * atkCntW) // 3
		danger = danger * attackBoost
		if danger > 540 then danger = 540 end
		dmg = dmg + danger * factorOnBlack
	end
	if atkCntB >= 2 then
		local danger = atkUnitsB * (atkUnitsB + 2 * atkCntB) // 3
		danger = danger * attackBoost
		if danger > 540 then danger = 540 end
		dmg = dmg - danger * factorOnWhite
	end

	-- king safety: pawn shield (middlegame only)
	do
		local k = kingSq1
		local r = (k - 22) // 10
		if r <= 2 then
			local sh = 0
			for d = -1, 1 do
				local s1 = k + 10 + d
				local s2 = k + 20 + d
				if board[s1] ~= 16 then
					if board[s1] == 1 then
						sh = sh + 12
					elseif board[s2] == 1 then
						sh = sh + 6
					else
						sh = sh - 14
					end
					local fi = (s1 - 22) % 10
					if fi >= 0 and fi <= 7 and pawnCntW[fi + 2] == 0 and pawnCntB[fi + 2] == 0 then
						sh = sh - 12
					end
				end
			end
			dmg = dmg + sh * ((rootSide == 1) and style.shield or 1.0)
		end
		k = kingSq2
		r = (k - 22) // 10
		if r >= 5 then
			local sh = 0
			for d = -1, 1 do
				local s1 = k - 10 + d
				local s2 = k - 20 + d
				if board[s1] ~= 16 then
					if board[s1] == 9 then
						sh = sh + 12
					elseif board[s2] == 9 then
						sh = sh + 6
					else
						sh = sh - 14
					end
					local fi = (s1 - 22) % 10
					if fi >= 0 and fi <= 7 and pawnCntW[fi + 2] == 0 and pawnCntB[fi + 2] == 0 then
						sh = sh - 12
					end
				end
			end
			dmg = dmg - sh * ((rootSide == 2) and style.shield or 1.0)
		end
	end

	return dmg, deg, scale
end

-- cache of dynamic evaluation terms keyed by position hash (valid for one search: style/root side fixed)
local EV_SIZE = 65536
local evKey, evMg, evEg, evSc, evStamp = {}, {}, {}, {}, {}
for i = 1, EV_SIZE do
	evKey[i], evMg[i], evEg[i], evSc[i], evStamp[i] = 0, 0, 0, 1, 0
end
local evGen = 1

-- white-centric total from the incremental score plus the dynamic terms
local function whiteTotal(dmg, deg, scale)
	local ph = phase
	if ph > 24 then ph = 24 end
	local total = ((mgS + dmg) * ph + (egS + deg) * (24 - ph)) // 24
	if scale ~= 1 then
		total = total * scale // 1
	end
	-- the side that is clearly ahead gains by trading down; the side that is behind loses by it
	if total > 150 or total < -150 then
		local bonus = (24 - ph) * 1.5 * style.simplify
		if total > 0 then
			total = total + bonus
		else
			total = total - bonus
		end
	end
	return total // 1
end

-- evaluation from the side-to-move's point of view
local function evaluate(alpha, beta)
	local ph = phase
	if ph > 24 then ph = 24 end
	local base = (mgS * ph + egS * (24 - ph)) // 24
	local sc = (side == 1) and base or -base
	if sc - LAZY >= beta or sc + LAZY <= alpha then
		return sc
	end
	local slot = h1 % EV_SIZE + 1
	local dmg, deg, scale
	if evStamp[slot] == evGen and evKey[slot] == h2 then
		dmg, deg, scale = evMg[slot], evEg[slot], evSc[slot]
		if dmg == nil then
			return 0
		end
	else
		dmg, deg, scale = dynamicTerms()
		evStamp[slot], evKey[slot] = evGen, h2
		evMg[slot], evEg[slot], evSc[slot] = dmg, deg, scale
		if not dmg then
			return 0
		end
	end
	local total = whiteTotal(dmg, deg, scale)
	if side == 1 then
		return total + 10
	end
	return -total + 10
end


------------------------------------------------------------------------------------------------
-- search state
------------------------------------------------------------------------------------------------
local TT_SIZE = 262144
local ttKey, ttMove, ttScore, ttDepth, ttFlag = {}, {}, {}, {}, {}
for i = 1, TT_SIZE do
	ttKey[i], ttMove[i], ttScore[i], ttDepth[i], ttFlag[i] = 0, 0, 0, -1, 0
end

local MV = {}
local MSC = {}
local PV = {}
local PVLEN = {}
for i = 0, MAXPLY + 2 do
	MV[i], MSC[i], PV[i], PVLEN[i] = {}, {}, {}, 0
end
local KILLER1, KILLER2 = {}, {}
for i = 0, MAXPLY + 2 do
	KILLER1[i], KILLER2[i] = 0, 0
end
local HISTORY = {}
for i = 0, 32767 do
	HISTORY[i] = 0
end
local LMR = {}
for d = 1, 64 do
	LMR[d] = {}
	for m = 1, 64 do
		LMR[d][m] = floor(0.6 + math.log(d) * math.log(m) / 2.4)
	end
end

local nodes = 0
local stopFlag = false
local deadline = 0
local yieldFn, cancelFn
local yieldEvery = 0.012
local yieldMin, yieldMax = 0.010, 0.028
local nextYield = 0
local searchStart = 0
local selDepth = 0

local lastBeat = 0

local function checkLimits()
	local now = clock()
	lastBeat = now
	if now >= deadline then
		stopFlag = true
		return
	end
	if cancelFn and cancelFn() then
		stopFlag = true
		return
	end
	if yieldFn and now >= nextYield then
		local waited = yieldFn()
		-- aim for ~70% of each frame being search: slice = 2.2 x the time a frame costs without us
		if type(waited) == "number" and waited > 0 then
			local slice = waited * 2.2
			if slice < yieldMin then slice = yieldMin elseif slice > yieldMax then slice = yieldMax end
			yieldEvery = slice
		end
		nextYield = clock() + yieldEvery
		if cancelFn and cancelFn() then
			stopFlag = true
		end
	end
end

local function drawValue()
	-- value (for the side to move) of a drawn position
	if side == rootSide then
		return drawBase
	end
	return -drawBase
end

local function isRepetition()
	local limit = sp - half
	if limit < 1 then limit = 1 end
	local i = sp - 2
	while i >= limit do
		if posH1[i] == h1 and posH2[i] == h2 then
			return true
		end
		i = i - 2
	end
	return false
end

-- scoring moves for ordering ------------------------------------------------------------------
local SEVAL = {}
for i = 0, MAXPLY + 4 do
	SEVAL[i] = -INF
end
local ttGen = {}
for i = 1, TT_SIZE do
	ttGen[i] = 0
end
local ttGeneration = 1

local T = { -- search tuning constants (one table: the engine is close to Lua's 200-locals limit)
	LMR_DIV = 2.4, LMR_BASE = 0.6, RFP = 90, RFP_DEPTH = 6,
	FUT_BASE = 100, FUT_STEP = 90, FUT_DEPTH = 4, LMP_BASE = 3, LMP_DEPTH = 4,
	NMP_BASE = 3, NMP_DIV = 4, NMP_MIN = 3, ASP = 18, SEE_PRUNE = 80, DELTA = 200,
}
local FEAT = { qchecks = false, razor = false, improving = false, singular = false, lmrhist = false, notimprovingLMR = false, sacsafe = true, matethreat = true, queenthreat = true }
Claude1.FEAT = FEAT
function Claude1.tune(p)
	if p.lmrDiv then T.LMR_DIV = p.lmrDiv end
	if p.lmrBase then T.LMR_BASE = p.lmrBase end
	if p.rfp then T.RFP = p.rfp end
	if p.rfpDepth then T.RFP_DEPTH = p.rfpDepth end
	if p.futBase then T.FUT_BASE = p.futBase end
	if p.futStep then T.FUT_STEP = p.futStep end
	if p.futDepth then T.FUT_DEPTH = p.futDepth end
	if p.lmpBase then T.LMP_BASE = p.lmpBase end
	if p.lmpDepth then T.LMP_DEPTH = p.lmpDepth end
	if p.nmpBase then T.NMP_BASE = p.nmpBase end
	if p.nmpDiv then T.NMP_DIV = p.nmpDiv end
	if p.nmpMin then T.NMP_MIN = p.nmpMin end
	if p.asp then T.ASP = p.asp end
	if p.seePrune then T.SEE_PRUNE = p.seePrune end
	if p.delta then T.DELTA = p.delta end
	for d = 1, 64 do
		for m = 1, 64 do
			LMR[d][m] = floor(T.LMR_BASE + math.log(d) * math.log(m) / T.LMR_DIV)
		end
	end
end

local COUNTER = {}
for i = 0, 2047 do
	COUNTER[i] = 0
end
local MOVEAT, PIECEAT = {}, {}
for i = 0, MAXPLY + 2 do
	MOVEAT[i], PIECEAT[i] = 0, 0
end

-- move scoring for ordering ------------------------------------------------------------------
local function scoreMoves(list, scores, n, ttm, ply, cm)
	local k1, k2 = KILLER1[ply], KILLER2[ply]
	local hbase = (side == 1) and 0 or 16384
	for i = 1, n do
		local m = list[i]
		local from = m % 128
		local rest = m // 128
		local to = rest % 128
		rest = rest // 128
		local promo = rest % 8
		local flag = rest // 8
		local sc
		if m == ttm then
			sc = 10000000
		else
			local victim = board[to]
			if victim ~= 0 or flag == 2 then
				local vt = (flag == 2) and 1 or PTYPE[victim]
				local at = PTYPE[board[from]]
				if vt >= at then
					sc = 2000000 + vt * 16 - at
				else
					local s = see(m)
					if s >= 0 then
						sc = 2000000 + vt * 16 - at
					else
						sc = -1000000 + s
					end
				end
				if promo == 5 then sc = sc + 500000 end
			elseif promo ~= 0 then
				sc = (promo == 5) and 1900000 or -500000
			elseif m == k1 then
				sc = 1500000
			elseif m == k2 then
				sc = 1400000
			elseif m == cm then
				sc = 1300000
			else
				sc = HISTORY[hbase + from * 128 + to]
				if flag >= 3 then sc = sc + 300 end
			end
		end
		scores[i] = sc
	end
end

local function pickMove(list, scores, n, i)
	local best = i
	local bs = scores[i]
	for j = i + 1, n do
		if scores[j] > bs then
			bs = scores[j]
			best = j
		end
	end
	if best ~= i then
		list[i], list[best] = list[best], list[i]
		scores[i], scores[best] = scores[best], scores[i]
	end
	return list[i]
end

local VALUE_PIECE = { 100, 320, 330, 500, 900, 0 }

-- material + piece-square only (incremental): used for pruning decisions at interior nodes
local function evalFast()
	local ph = phase
	if ph > 24 then ph = 24 end
	local base = (mgS * ph + egS * (24 - ph)) // 24
	if side == 1 then
		return base + 10
	end
	return -base + 10
end

local function ttStoreScore(score, ply)
	if score > MATE_BOUND then
		return score + ply
	elseif score < -MATE_BOUND then
		return score - ply
	end
	return score
end

local function ttLoadScore(score, ply)
	if score > MATE_BOUND then
		return score - ply
	elseif score < -MATE_BOUND then
		return score + ply
	end
	return score
end

------------------------------------------------------------------------------------------------
-- quiescence search
------------------------------------------------------------------------------------------------
local function qsearch(alpha, beta, ply, chk, qd)
	nodes = nodes + 1
	if nodes % 256 == 0 then
		checkLimits()
	end
	if stopFlag then
		return 0
	end
	if ply >= MAXPLY then
		return evaluate(alpha, beta)
	end
	if half >= 100 or isRepetition() then
		return drawValue()
	end

	-- transposition table (entries from the main search are always deeper than a quiescence node)
	local idx = h1 % TT_SIZE + 1
	local ttm = 0
	if ttKey[idx] == h2 then
		local fl = ttFlag[idx]
		local sc = ttLoadScore(ttScore[idx], ply)
		if fl == 1 or (fl == 2 and sc >= beta) or (fl == 3 and sc <= alpha) then
			return sc
		end
		ttm = ttMove[idx]
	end

	local incheck = chk
	if incheck == nil then
		incheck = inCheck()
	end
	local origAlpha = alpha
	local stand = -INF
	if not incheck then
		stand = evaluate(alpha, beta)
		if stand >= beta then
			return stand
		end
		if stand > alpha then
			alpha = stand
		end
	end

	local list, scores = MV[ply], MSC[ply]
	local n = generate(list, not incheck)
	for i = 1, n do
		local m = list[i]
		local from = m % 128
		local rest = m // 128
		local to = rest % 128
		rest = rest // 128
		local promo = rest % 8
		local flag = rest // 8
		local victim = board[to]
		local sc = 0
		if m == ttm then
			sc = 100000
		elseif victim ~= 0 then
			sc = PTYPE[victim] * 16 - PTYPE[board[from]] + 1000
		elseif flag == 2 then
			sc = 1000 + 16 - 1
		end
		if promo == 5 then sc = sc + 900 end
		scores[i] = sc
	end

	local legal = 0
	local best = stand
	local bestMove = 0
	for i = 1, n do
		local m = pickMove(list, scores, n, i)
		local from = m % 128
		local rest = m // 128
		local to = rest % 128
		rest = rest // 128
		local promo = rest % 8
		local flag = rest // 8
		local skipMove = false
		if not incheck then
			local victim = board[to]
			local gain = 0
			if victim ~= 0 then
				gain = VALUE_PIECE[PTYPE[victim]]
			elseif flag == 2 then
				gain = 100
			end
			if promo == 5 then gain = gain + 800 end
			local nearKing = false
			if FEAT.sacsafe and qd <= 1 then
				local eks = (side == 1) and kingSq2 or kingSq1
				nearKing = kdist(to, eks) <= 2
			end
			if stand + gain + T.DELTA <= alpha and promo == 0 and not nearKing then
				skipMove = true -- delta pruning
			elseif victim ~= 0 and PTYPE[victim] < PTYPE[board[from]] and see(m) < 0 and not nearKing then
				skipMove = true -- losing capture
			end
		end
		if not skipMove and makeMove(m, incheck) then
			legal = legal + 1
			local score = -qsearch(-beta, -alpha, ply + 1, nil, qd + 1)
			unmakeMove(m)
			if stopFlag then
				return 0
			end
			if score > best then
				best = score
				bestMove = m
				if score > alpha then
					alpha = score
					if score >= beta then
						if ttKey[idx] ~= h2 or ttDepth[idx] <= 0 then
							ttKey[idx], ttMove[idx], ttScore[idx], ttDepth[idx], ttFlag[idx] = h2, m, ttStoreScore(score, ply), 0, 2
						end
						return score
					end
				end
			end
		end
	end
	if incheck and legal == 0 then
		return -(MATE - ply)
	end

	-- first quiescence ply: also try quiet checking moves that do not hang the piece
	-- (finds forcing tactics a plain capture search cannot see)
	if FEAT.qchecks and qd == 0 and not incheck and best < beta and stand + 250 >= alpha and ply < MAXPLY - 4 then
		local n2 = generate(list, false)
		for i = 1, n2 do
			local m = list[i]
			local rest = m // 128
			local to = rest % 128
			rest = rest // 128
			local promo = rest % 8
			local flag = rest // 8
			if board[to] == 0 and promo == 0 and flag ~= 2 then
				if makeMove(m, false) then
					if inCheck() then
						unmakeMove(m)
						if see(m) >= 0 and makeMove(m, false) then
							local score = -qsearch(-beta, -alpha, ply + 1, true, 1)
							unmakeMove(m)
							if stopFlag then
								return 0
							end
							if score > best then
								best = score
								if score > alpha then
									alpha = score
									if score >= beta then
										return score
									end
								end
							end
						end
					else
						unmakeMove(m)
					end
				end
			end
		end
	end

	if ttKey[idx] ~= h2 or ttDepth[idx] <= 0 then
		local fl = (best > origAlpha) and 1 or 3
		ttKey[idx], ttMove[idx], ttScore[idx], ttDepth[idx], ttFlag[idx] = h2, bestMove, ttStoreScore(best, ply), 0, fl
	end
	return best
end

------------------------------------------------------------------------------------------------
-- main search
------------------------------------------------------------------------------------------------
local function search(depth, alpha, beta, ply, isPV, canNull, chk, excl)
	PVLEN[ply] = 0
	if depth <= 0 then
		return qsearch(alpha, beta, ply, chk, 0)
	end
	nodes = nodes + 1
	if nodes % 256 == 0 then
		checkLimits()
	end
	if stopFlag then
		return 0
	end
	if ply > selDepth then
		selDepth = ply
	end

	local rootNode = (ply == 0)
	if not rootNode then
		if half >= 100 or isRepetition() then
			return drawValue()
		end
		if ply >= MAXPLY then
			return evaluate(alpha, beta)
		end
		-- mate distance pruning
		local mateAlpha = -(MATE - ply)
		if mateAlpha > alpha then alpha = mateAlpha end
		local mateBeta = MATE - ply - 1
		if mateBeta < beta then beta = mateBeta end
		if alpha >= beta then
			return alpha
		end
	end

	local incheck = chk
	if incheck == nil then
		incheck = inCheck()
	end
	if incheck then
		depth = depth + 1
	end

	-- hunted-queen extension: when our queen is attacked by a cheaper piece we must react, so these
	-- lines are searched one ply deeper (this exposes queen traps that a shallow search misses)
	if FEAT.queenthreat and not incheck and ply < 48 and not excl then
		local qs = (side == 1) and qsq1 or qsq2
		if qs ~= 0 and board[qs] == ((side == 1) and 5 or 13) then
			local attacker = leastAttacker(qs, 3 - side)
			if attacker ~= 0 and PTYPE[board[attacker]] < 5 then
				depth = depth + 1
			end
		end
	end

	-- transposition table
	local idx = h1 % TT_SIZE + 1
	local ttm = 0
	local tthit = false
	local ttscore, ttdepth, ttflag = 0, -1, 0
	if ttKey[idx] == h2 then
		tthit = true
		ttm = ttMove[idx]
		ttscore = ttLoadScore(ttScore[idx], ply)
		ttdepth = ttDepth[idx]
		ttflag = ttFlag[idx]
		if ttdepth >= depth and not isPV and not excl then
			if ttflag == 1 then
				return ttscore
			elseif ttflag == 2 and ttscore >= beta then
				return ttscore
			elseif ttflag == 3 and ttscore <= alpha then
				return ttscore
			end
		end
	end

	local staticEval = -INF
	if not incheck then
		staticEval = evalFast()
		if tthit and ttdepth >= 0 then
			if (ttflag == 1) or (ttflag == 2 and ttscore > staticEval) or (ttflag == 3 and ttscore < staticEval) then
				staticEval = ttscore
			end
		end
	end
	SEVAL[ply] = staticEval
	local improving = FEAT.improving and (not incheck) and ply >= 2 and SEVAL[ply - 2] ~= -INF and staticEval > SEVAL[ply - 2]

	if not isPV and not incheck and not excl then
		-- razoring: hopeless at the horizon, confirm with a capture search
		if FEAT.razor and depth <= 2 and staticEval + 260 + 120 * (depth - 1) <= alpha then
			local q = qsearch(alpha, beta, ply, false, 0)
			if q <= alpha then
				return q
			end
		end
		-- reverse futility (static null move)
		local rfpMargin = (improving and (T.RFP - 15) or T.RFP) * depth
		if depth <= T.RFP_DEPTH and staticEval - rfpMargin >= beta and staticEval < MATE_BOUND then
			return staticEval - rfpMargin
		end
		-- null move
		if canNull and depth >= T.NMP_MIN and staticEval >= beta and ((side == 1) and npm1 or npm2) > 0 then
			local R = T.NMP_BASE + depth // T.NMP_DIV + ((staticEval - beta) > 200 and 1 or 0)
			MOVEAT[ply], PIECEAT[ply] = 0, 0
			makeNull()
			local score = -search(depth - 1 - R, -beta, -beta + 1, ply + 1, false, false, false)
			unmakeNull()
			if stopFlag then
				return 0
			end
			if score >= beta then
				if score > MATE_BOUND then
					score = beta
				end
				return score
			end
			if FEAT.matethreat and score < -MATE_BOUND then
				depth = depth + 1 -- passing loses to a mate threat: calculate this node deeper
			end
		end
	end

	-- internal iterative reduction
	if depth >= 4 and ttm == 0 and not incheck then
		depth = depth - 1
	end

	-- counter move
	local cmIdx, cm = 0, 0
	if ply >= 1 and PIECEAT[ply - 1] ~= 0 then
		cmIdx = PIECEAT[ply - 1] * 128 + (MOVEAT[ply - 1] // 128) % 128
		cm = COUNTER[cmIdx]
	end

	-- singular extension: if the TT move is far better than every alternative, search it deeper
	local singular = false
	if FEAT.singular and not excl and depth >= 8 and ttm ~= 0 and tthit and ttdepth >= depth - 3 and ttflag ~= 3
		and abs(ttscore) < MATE_BOUND and not rootNode then
		local sBeta = ttscore - 2 * depth
		local sc = search((depth - 1) // 2, sBeta - 1, sBeta, ply, false, false, incheck, ttm)
		if stopFlag then
			return 0
		end
		if sc < sBeta then
			singular = true
		end
	end

	local list, scores = MV[ply], MSC[ply]
	local n = generate(list, false)
	scoreMoves(list, scores, n, ttm, ply, cm)

	local origAlpha = alpha
	local bestScore = -INF
	local bestMove = 0
	local legal = 0
	local quietsTried = 0
	local quiets = nil

	for i = 1, n do
		local m = pickMove(list, scores, n, i)
		local from = m % 128
		local rest = m // 128
		local to = rest % 128
		rest = rest // 128
		local promo = rest % 8
		local flag = rest // 8
		local isCapture = (board[to] ~= 0) or flag == 2
		local isQuiet = (not isCapture) and promo == 0

		-- prune clearly losing captures at shallow depth (never the only move searched)
		local pruneCapture = legal > 0 and not isPV and not incheck and depth <= 3 and scores[i] < -900000
			and scores[i] + 1000000 < -T.SEE_PRUNE * depth
		if pruneCapture and FEAT.sacsafe then
			-- a capture next to the enemy king may be a sacrifice that starts an attack: keep it
			local eks = (side == 1) and kingSq2 or kingSq1
			if kdist(to, eks) <= 2 then
				pruneCapture = false
			end
		end

		if m ~= excl and not pruneCapture and makeMove(m, incheck) then
			legal = legal + 1
			local givesCheck = nil
			if isQuiet and (depth >= 3 or (not isPV and not incheck)) then
				givesCheck = inCheck()
			end
			local newDepth = depth - 1
			if singular and m == ttm then
				newDepth = newDepth + 1
			end
			local skip = false

			local attackingMove = false
			if FEAT.sacsafe and isQuiet then
				local eks = (side == 2) and kingSq2 or kingSq1 -- side already flipped: the mover attacks the other king
				attackingMove = kdist(to, eks) <= 2
			end
			if not isPV and not incheck and isQuiet and givesCheck == false and not attackingMove and bestScore > -MATE_BOUND then
				if depth <= T.LMP_DEPTH and legal > T.LMP_BASE + depth * depth + (improving and depth * depth // 2 or 0) then
					skip = true -- late move pruning
				elseif depth <= T.FUT_DEPTH and staticEval + T.FUT_BASE + T.FUT_STEP * depth <= alpha then
					skip = true -- futility pruning
				end
			end

			if skip then
				unmakeMove(m)
			else
				MOVEAT[ply] = m
				PIECEAT[ply] = board[to]
				local score
				if legal == 1 then
					score = -search(newDepth, -beta, -alpha, ply + 1, isPV, true, givesCheck)
				else
					local reduction = 0
					if depth >= 3 and legal > 3 and isQuiet and not incheck and givesCheck == false then
						local dd = depth > 63 and 63 or depth
						local mm = legal > 63 and 63 or legal
						reduction = LMR[dd][mm]
						if isPV then reduction = reduction - 1 end
						if m == KILLER1[ply] or m == KILLER2[ply] or m == cm then reduction = reduction - 1 end
						if FEAT.notimprovingLMR and not improving then reduction = reduction + 1 end
						if FEAT.lmrhist then
							local hv = HISTORY[((3 - side == 1) and 0 or 16384) + from * 128 + to]
							if hv > 6000 then
								reduction = reduction - 1
							elseif hv < -3000 then
								reduction = reduction + 1
							end
						end
						if reduction < 0 then reduction = 0 end
						if reduction > newDepth - 1 then reduction = newDepth - 1 end
						if reduction < 0 then reduction = 0 end
					end
					score = -search(newDepth - reduction, -alpha - 1, -alpha, ply + 1, false, true, givesCheck)
					if score > alpha and reduction > 0 then
						score = -search(newDepth, -alpha - 1, -alpha, ply + 1, false, true, givesCheck)
					end
					if score > alpha and score < beta and isPV then
						score = -search(newDepth, -beta, -alpha, ply + 1, true, true, givesCheck)
					end
				end
				unmakeMove(m)
				if stopFlag then
					return 0
				end

				if isQuiet and score <= alpha then
					quietsTried = quietsTried + 1
					if not quiets then quiets = {} end
					quiets[quietsTried] = m
				end

				if score > bestScore then
					bestScore = score
					bestMove = m
					if score > alpha then
						alpha = score
						local pvn = PV[ply]
						pvn[1] = m
						local child = PV[ply + 1]
						local cl = PVLEN[ply + 1]
						for j = 1, cl do
							pvn[j + 1] = child[j]
						end
						PVLEN[ply] = cl + 1
						if score >= beta then
							if isQuiet then
								if KILLER1[ply] ~= m then
									KILLER2[ply] = KILLER1[ply]
									KILLER1[ply] = m
								end
								if cmIdx ~= 0 then
									COUNTER[cmIdx] = m
								end
								local hbase = (3 - side == 1) and 0 or 16384
								local bonus = depth * depth
								if bonus > 400 then bonus = 400 end
								local hi = hbase + from * 128 + to
								local v = HISTORY[hi] + bonus
								if v > 16000 then v = 16000 end
								HISTORY[hi] = v
								for j = 1, quietsTried do
									local qm = quiets[j]
									local qf = qm % 128
									local qt = (qm // 128) % 128
									local qi = hbase + qf * 128 + qt
									local qv = HISTORY[qi] - bonus
									if qv < -16000 then qv = -16000 end
									HISTORY[qi] = qv
								end
							end
							break
						end
					end
				end
			end
		end
	end

	if legal == 0 then
		if excl then
			return alpha -- the excluded move was the only one: counts as "singular"
		end
		if incheck then
			return -(MATE - ply)
		end
		return drawValue()
	end
	if bestScore == -INF then
		return staticEval ~= -INF and staticEval or 0
	end
	if excl then
		return bestScore
	end

	local flag
	if bestScore >= beta then
		flag = 2
	elseif bestScore > origAlpha then
		flag = 1
	else
		flag = 3
	end
	if ttdepth <= depth or ttKey[idx] ~= h2 or ttGen[idx] ~= ttGeneration then
		ttKey[idx] = h2
		ttMove[idx] = bestMove
		ttScore[idx] = ttStoreScore(bestScore, ply)
		ttDepth[idx] = depth
		ttFlag[idx] = flag
		ttGen[idx] = ttGeneration
	end
	return bestScore
end

------------------------------------------------------------------------------------------------
-- opening book: {uci, weight, tags} per position. Tags: A/D/P/N archetypes, G = gambit,
-- player names and "Alien" mark lines a style prefers.  The book is only a suggestion: the search
-- scores the book move and the engine ignores it when its own evaluation disagrees.
------------------------------------------------------------------------------------------------
local BOOK = {
["2105153330_3423950716"]={{"e2e4",77,"A,D,P,N,G,Tal,Petrosian,Fischer,Kasparov,Karpov,Carlsen,Capablanca,Morphy,Alien",""},{"d2d4",31,"A,D,P,N,G,Tal,Petrosian,Fischer,Kasparov,Karpov,Carlsen,Capablanca,Morphy",""},{"c2c4",3,"P,N,Karpov,Carlsen",""},{"g1f3",2,"P,N,Fischer,Carlsen,Capablanca",""},{"f2f4",1,"A",""},{"b2b3",1,"N",""}},
["684420154_3972914460"]={{"e7e5",33,"A,D,P,N,G,Tal,Petrosian,Fischer,Karpov,Carlsen,Capablanca,Morphy",""},{"c7c5",16,"A,D,P,N,G,Tal,Petrosian,Fischer,Kasparov,Karpov",""},{"e7e6",5,"A,P,N,Fischer,Kasparov,Karpov",""},{"c7c6",15,"A,D,P,N,G,Tal,Petrosian,Karpov,Alien",""},{"d7d5",2,"A,N",""},{"d7d6",3,"A,D,Petrosian,Kasparov",""},{"g7g6",1,"N",""},{"g8f6",1,"A",""},{"b8c6",1,"N",""}},
["3253743854_979365912"]={{"g1f3",24,"A,D,P,N,G,Tal,Petrosian,Fischer,Karpov,Carlsen,Capablanca,Morphy",""},{"b1c3",2,"A,N,G",""},{"f2f4",4,"A,G,Tal,Morphy","King's Gambit"},{"d2d4",2,"A,G,Tal,Morphy","Danish Gambit"},{"f1c4",1,"P",""}},
["1463094049_1014714665"]={{"b8c6",21,"A,D,P,N,G,Tal,Petrosian,Fischer,Karpov,Carlsen,Capablanca,Morphy",""},{"g8f6",2,"A,D,G,Petrosian,Carlsen",""},{"d7d6",1,"N",""}},
["408951392_2125392182"]={{"f1b5",10,"A,D,P,N,G,Tal,Petrosian,Fischer,Karpov,Carlsen,Capablanca",""},{"f1c4",5,"A,P,G,Tal,Karpov,Carlsen,Morphy",""},{"d2d4",3,"A,N,G,Morphy",""},{"b1c3",2,"N",""},{"c2c3",1,"N",""}},
["1771541017_3779789203"]={{"a7a6",5,"A,P,N,G,Tal,Fischer,Karpov,Capablanca",""},{"g8f6",3,"D,P,N,Petrosian,Carlsen",""},{"f7f5",1,"A,G,Tal",""},{"d7d6",1,"A",""}},
["978157378_554420112"]={{"b5a4",4,"A,N,G,Tal,Fischer,Karpov,Capablanca",""},{"b5c6",1,"P,Fischer",""}},
["1535189885_2184785354"]={{"g8f6",4,"A,N,G,Tal,Fischer,Karpov,Capablanca",""}},
["2950282901_2573271184"]={{"e1g1",4,"A,N,G,Tal,Fischer,Karpov,Capablanca",""}},
["1215707678_1770130692"]={{"f8e7",3,"A,N,G,Tal,Fischer,Karpov,Capablanca",""},{"f6e4",1,"N",""}},
["564414734_3091100876"]={{"f1e1",3,"A,N,G,Tal,Fischer,Karpov,Capablanca",""}},
["1733487666_1614977624"]={{"b7b5",3,"A,N,G,Tal,Fischer,Karpov,Capablanca",""}},
["1468498599_1572149390"]={{"a4b3",3,"A,N,G,Tal,Fischer,Karpov,Capablanca",""}},
["2596708996_2622929967"]={{"d7d6",2,"N,Fischer,Karpov,Capablanca",""},{"e8g8",1,"A,G,Tal",""}},
["1966156715_1489506985"]={{"c2c3",2,"N,Fischer,Karpov,Capablanca",""}},
["3998564817_2340888102"]={{"e8g8",2,"N,Fischer,Karpov,Capablanca",""}},
["491200994_3591943871"]={{"h2h3",2,"N,Fischer,Karpov,Capablanca",""}},
["3574630371_2021402549"]={{"c6a5",1,"N,Fischer,Karpov,Capablanca",""},{"c6b8",1,"N,Karpov",""}},
["4277888928_3555392071"]={{"b3c2",1,"N,Fischer,Karpov,Capablanca",""}},
["2144763308_3155629629"]={{"c7c5",1,"N,Fischer,Karpov,Capablanca",""}},
["295095992_3228891544"]={{"d2d4",1,"N,Fischer,Karpov,Capablanca",""}},
["206463857_3290713921"]={{"d8c7",1,"N,Fischer,Karpov,Capablanca",""}},
["2588251810_984194986"]={{"d2d4",1,"N,Karpov",""}},
["2275228523_1056516467"]={{"b8d7",1,"N,Karpov",""}},
["657862284_3189514271"]={{"b1d2",1,"N,Karpov",""}},
["4228528192_3679378913"]={{"c8b7",1,"N,Karpov",""}},
["1775551159_3251180726"]={{"c2c3",1,"A,G,Tal",""}},
["4071663821_310777913"]={{"d7d5",1,"A,G,Tal",""}},
["3615956343_2970946307"]={{"e4d5",1,"A,G,Tal",""}},
["3397653860_1295949680"]={{"f6d5",1,"A,G,Tal",""}},
["955523926_793321017"]={{"f3e5",1,"A,G,Tal",""}},
["2449118928_2805866304"]={{"c6e5",1,"A,G,Tal",""}},
["1461824584_935018140"]={{"e1e5",1,"A,G,Tal",""}},
["888020167_430336252"]={{"c7c6",1,"A,G,Tal",""}},
["1928331501_794733307"]={{"d2d3",1,"A,G,Tal",""}},
["230252057_3912747428"]={{"e7d6",1,"A,G,Tal",""}},
["2647592945_4195560649"]={{"e1g1",2,"D,N,Petrosian,Carlsen",""},{"d2d3",1,"P",""}},
["2053147514_183509341"]={{"f6e4",1,"D,Petrosian,Carlsen",""},{"f8c5",1,"N",""}},
["3978868815_3188035263"]={{"d2d4",1,"D,Petrosian,Carlsen",""}},
["4042265990_3126147174"]={{"e4d6",1,"D,Petrosian,Carlsen",""}},
["375256893_3220860768"]={{"b5c6",1,"D,Petrosian,Carlsen",""}},
["3232205192_54835491"]={{"d7c6",1,"D,Petrosian,Carlsen",""}},
["2657070559_392920461"]={{"d4e5",1,"D,Petrosian,Carlsen",""}},
["1175289867_933231277"]={{"d6f5",1,"D,Petrosian,Carlsen",""}},
["4155089628_3183093637"]={{"d1d8",1,"D,Petrosian,Carlsen",""}},
["193422607_66594076"]={{"e8d8",1,"D,Petrosian,Carlsen",""}},
["3971416567_2645889491"]={{"d7c6",1,"P,Fischer",""}},
["2991531424_2308625789"]={{"e1g1",1,"P,Fischer",""}},
["1440784683_2038028521"]={{"f7f6",1,"P,Fischer",""}},
["143199881_39812741"]={{"d2d4",1,"P,Fischer",""}},
["357671744_101697628"]={{"e5d4",1,"P,Fischer",""}},
["500872505_617324647"]={{"f3d4",1,"P,Fischer",""}},
["4111456717_3371803670"]={{"c6c5",1,"P,Fischer",""}},
["1100199038_3566309872"]={{"d4b3",1,"P,Fischer",""}},
["1624204788_38132300"]={{"d8d1",1,"P,Fischer",""}},
["304217470_2622184601"]={{"f1d1",1,"P,Fischer",""}},
["3226991920_3251485640"]={{"c8e6",1,"P,Fischer",""}},
["3745384747_3715605222"]={{"d2d4",1,"N",""}},
["3269895394_3643216959"]={{"b7b5",1,"N",""}},
["4063480439_3838875369"]={{"a4b3",1,"N",""}},
["1064495700_624112200"]={{"d7d5",1,"N",""}},
["440754158_2258641266"]={{"d4e5",1,"N",""}},
["3256316474_2790565458"]={{"c8e6",1,"N",""}},
["3551888371_447844566"]={{"b1d2",1,"N",""}},
["143234367_2145611048"]={{"f8c5",1,"N",""}},
["2858601199_2497002864"]={{"c2c3",1,"N",""}},
["2326852144_169980203"]={{"b1c3",1,"A,G,Tal",""}},
["1587121158_2352351946"]={{"f5e4",1,"A,G,Tal",""}},
["527974280_162482764"]={{"c3e4",1,"A,G,Tal",""}},
["3181594810_1110982368"]={{"d7d5",1,"A,G,Tal",""}},
["2559900928_3786091994"]={{"e4g3",1,"A,G,Tal",""}},
["3800453381_1014648726"]={{"f8c5",1,"P",""}},
["1080889045_3612090318"]={{"c2c3",1,"P",""}},
["3674825903_67310401"]={{"e8g8",1,"P",""}},
["1799820382_2958985144"]={{"e1g1",1,"P",""}},
["3484712983_2843719244"]={{"d7d6",1,"P",""}},
["2254445366_634760981"]={{"d2d4",1,"A",""}},
["2612573951_562371020"]={{"c8d7",1,"A",""}},
["4207699456_3079142854"]={{"b1c3",1,"A",""}},
["786765878_831538727"]={{"g8f6",1,"A",""}},
["3669853662_717777789"]={{"b5c6",1,"A",""}},
["206044011_2524364094"]={{"d7c6",1,"A",""}},
["3742101464_4243024544"]={{"d1d3",1,"A",""}},
["3948080526_1787668767"]={{"e5d4",1,"A",""}},
["3822713847_1212793124"]={{"f3d4",1,"A",""}},
["3633042602_3787878661"]={{"c2c3",1,"N",""}},
["1139785424_847871370"]={{"e8g8",1,"N",""}},
["2969427683_1863767315"]={{"d2d4",1,"N",""}},
["2904912682_1799775178"]={{"c5b6",1,"N",""}},
["3507801193_1537264773"]={{"d4e5",1,"N",""}},
["155640253_2069121957"]={{"f6e4",1,"N",""}},
["1165319123_803657300"]={{"f8c5",2,"A,P,G,Tal,Karpov,Carlsen,Morphy",""},{"g8f6",3,"A,G,Tal,Morphy",""}},
["3885892611_3302000140"]={{"c2c3",1,"P,Karpov,Carlsen",""},{"b2b4",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["2096787065_396331651"]={{"g8f6",1,"P,Karpov,Carlsen",""}},
["2292380561_214411225"]={{"d2d3",1,"P,Karpov,Carlsen",""}},
["4159417701_3400451206"]={{"d7d6",1,"P,Karpov,Carlsen",""}},
["404497482_238053888"]={{"e1g1",1,"P,Karpov,Carlsen",""}},
["4289962177_4275267476"]={{"e8g8",1,"P,Karpov,Carlsen",""}},
["211927282_2739719949"]={{"f1e1",1,"P,Karpov,Carlsen",""}},
["1247241678_2066751897"]={{"a7a6",1,"P,Karpov,Carlsen",""}},
["428705941_3144738714"]={{"c4b3",1,"P,Karpov,Carlsen",""}},
["86048718_1107257058"]={{"c8e6",1,"P,Karpov,Carlsen",""}},
["344067591_4246360166"]={{"b1d2",1,"P,Karpov,Carlsen",""}},
["2130741743_2845212881"]={{"c5b4",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["2009969739_3922864585"]={{"c2c3",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["3970555441_983377222"]={{"b4a5",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["3028510911_3943197397"]={{"d2d4",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["2841363830_4015578124"]={{"e5d4",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["2714817295_3449599031"]={{"e1g1",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["1182750596_1031780771"]={{"d4d3",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["2995402786_1145986629"]={{"d1b3",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["1665976543_2965236596"]={{"d8f6",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["338282614_2311373381"]={{"e4e5",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["395942743_3130936558"]={{"f6g6",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["2595330649_2527541796"]={{"c1a3",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["1975332879_2754315249"]={{"g8e7",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["2972567099_884931342"]={{"d2d4",1,"A",""},{"f3g5",2,"A,G,Tal,Morphy",""}},
["2901765106_820923863"]={{"e5d4",1,"A",""}},
["2759753099_304752108"]={{"e1g1",1,"A",""}},
["1137834240_3804833912"]={{"f6e4",1,"A",""}},
["3566848565_1446807450"]={{"f1e1",1,"A",""}},
["2456776457_2386585870"]={{"d7d5",1,"A",""}},
["3076053683_768834100"]={{"c4d5",1,"A",""}},
["3846388178_3445499182"]={{"d8d5",1,"A",""}},
["90859912_1127414021"]={{"b1c3",1,"A",""}},
["3510835134_3307553508"]={{"d5a5",1,"A",""}},
["1163715901_3869118912"]={{"d7d5",2,"A,G,Tal,Morphy",""}},
["1617645703_1158480634"]={{"e4d5",2,"A,G,Tal,Morphy",""}},
["2103990420_3106313865"]={{"f6d5",1,"A,G,Tal,Morphy",""},{"c6a5",1,"A",""}},
["2400743078_3679524800"]={{"g5f7",1,"A,G,Tal,Morphy",""}},
["1860498650_4286992453"]={{"e8f7",1,"A,G,Tal,Morphy",""}},
["1131725050_3054912687"]={{"d1f3",1,"A,G,Tal,Morphy",""}},
["26948349_2672853759"]={{"f7e6",1,"A,G,Tal,Morphy",""}},
["616797138_2173102414"]={{"b1c3",1,"A,G,Tal,Morphy",""}},
["4041928164_126964399"]={{"c6b4",1,"A,G,Tal,Morphy",""}},
["3305824193_1084532664"]={{"f3e4",1,"A,G,Tal,Morphy",""}},
["24409299_1914976164"]={{"c7c6",1,"A,G,Tal,Morphy",""}},
["1198156025_1155331491"]={{"a2a3",1,"A,G,Tal,Morphy",""}},
["824909897_4050088408"]={{"b4a6",1,"A,G,Tal,Morphy",""}},
["2979695885_3880845072"]={{"d2d4",1,"A,G,Tal,Morphy",""}},
["1451473111_313543547"]={{"c4b5",1,"A",""}},
["3869488016_2330887416"]={{"c7c6",1,"A",""}},
["2696785850_3155576575"]={{"d5c6",1,"A",""}},
["2155531639_3814486589"]={{"b7c6",1,"A",""}},
["583588607_192143540"]={{"b5e2",1,"A",""}},
["110033702_3835735475"]={{"h7h6",1,"A",""}},
["1109504973_4284290497"]={{"g5f3",1,"A",""}},
["3058733259_763232015"]={{"e5e4",1,"A",""}},
["2661456336_2122783900"]={{"f3e5",1,"A",""}},
["2631003691_2207189633"]={{"f8d6",1,"A",""}},
["95991721_2063491055"]={{"e5d4",3,"A,N,G,Morphy","Scotch Gambit"}},
["221487568_1480210388"]={{"f3d4",2,"N",""},{"f1c4",1,"A,G,Morphy","Scotch Gambit"}},
["3857108260_3020436389"]={{"g8f6",1,"N",""},{"f8c5",1,"N",""}},
["297685196_2941263615"]={{"d4c6",1,"N",""}},
["3721559118_3643103491"]={{"b7c6",1,"N",""}},
["4197053141_1242901868"]={{"e4e5",1,"N",""}},
["4187595252_2035262407"]={{"d8e7",1,"N",""}},
["3946182469_4000499915"]={{"d1e2",1,"N",""}},
["2913902687_1292561709"]={{"f6d5",1,"N",""}},
["1242483029_4154472487"]={{"c2c4",1,"N",""}},
["1113861170_1000601507"]={{"c8a6",1,"N",""}},
["473367599_1793184950"]={{"b2b3",1,"N",""}},
["1775913466_1011230856"]={{"g7g6",1,"N",""}},
["1192071924_1597924349"]={{"c1e3",1,"N",""}},
["2687852778_2301425982"]={{"d8f6",1,"N",""}},
["3612368963_2958413839"]={{"c2c3",1,"N",""}},
["1278478905_1662704768"]={{"g8e7",1,"N",""}},
["969319238_1483515825"]={{"f1c4",1,"N",""}},
["1691607797_153393363"]={{"c6e5",1,"N",""}},
["469145827_3585674838"]={{"c4e2",1,"N",""}},
["324169968_4106720406"]={{"f6g6",1,"N",""}},
["1344725091_158468278"]={{"f8c5",1,"A,G,Morphy","Scotch Gambit"}},
["4073570227_3796130030"]={{"e1g1",1,"A,G,Morphy","Scotch Gambit"}},
["358759224_312956282"]={{"d7d6",1,"A,G,Morphy","Scotch Gambit"}},
["4204114455_3594124284"]={{"c2c3",1,"A,G,Morphy","Scotch Gambit"}},
["1643239533_91682675"]={{"c8e6",1,"A,G,Morphy","Scotch Gambit"}},
["1884498340_3113468407"]={{"c4e6",1,"A,G,Morphy","Scotch Gambit"}},
["3346092496_1143982549"]={{"f7e6",1,"A,G,Morphy","Scotch Gambit"}},
["3932144020_1606704354"]={{"c3d4",1,"A,G,Morphy","Scotch Gambit"}},
["1593660117_1616287814"]={{"c5b6",1,"A,G,Morphy","Scotch Gambit"}},
["3427361878_4172894935"]={{"g8f6",2,"N",""}},
["940702142_3823206285"]={{"f1b5",1,"N",""},{"d2d4",1,"N",""}},
["1239839175_2080675624"]={{"f8b4",1,"N",""}},
["2650176742_523775923"]={{"e1g1",1,"N",""}},
["2052716653_4024115751"]={{"e8g8",1,"N",""}},
["2303432798_2990836414"]={{"d2d3",1,"N",""}},
["4127377066_1949166049"]={{"d7d6",1,"N",""}},
["435507077_2964539239"]={{"c1g5",1,"N",""}},
["1585752920_3054902095"]={{"b4c3",1,"N",""}},
["785817419_1523563348"]={{"b2c3",1,"N",""}},
["1103114120_3255877520"]={{"d8e7",1,"N",""}},
["1399617849_1429066908"]={{"f1e1",1,"N",""}},
["362470405_2370910728"]={{"c6d8",1,"N",""}},
["1409963297_3412145334"]={{"d3d4",1,"N",""}},
["2857985169_1605106036"]={{"d8e6",1,"N",""}},
["633951351_3887188308"]={{"e5d4",1,"N",""}},
["759317006_3312820591"]={{"f3d4",1,"N",""}},
["3315019514_692561182"]={{"f8b4",1,"N",""}},
["294069211_1249582469"]={{"d4c6",1,"N",""}},
["3723169625_1007573625"]={{"b7c6",1,"N",""}},
["4195385794_2940087830"]={{"f1d3",1,"N",""}},
["620637535_3420586837"]={{"d7d5",1,"N",""}},
["29989093_1752240239"]={{"e4d5",1,"N",""}},
["483037430_2488960028"]={{"c6d5",1,"N",""}},
["844358611_2333948967"]={{"e1g1",1,"N",""}},
["3590088536_2080256435"]={{"e8g8",1,"N",""}},
["653133675_643930410"]={{"c1g5",1,"N",""}},
["1637868470_549766402"]={{"c7c6",1,"N",""}},
["2741868233_656637043"]={{"f3e5",2,"A,D,G,Petrosian,Carlsen",""}},
["174269263_2941549834"]={{"d7d6",2,"A,D,G,Petrosian,Carlsen","Petrov's Defence: Cochrane Gambit"}},
["3851725408_1808454540"]={{"e5f3",1,"D,Petrosian,Carlsen",""},{"e5f7",1,"A,G","Petrov's Defence: Cochrane Gambit"}},
["3890732443_2529346961"]={{"f6e4",1,"D,Petrosian,Carlsen",""}},
["1890578094_574057075"]={{"d2d4",1,"D,Petrosian,Carlsen",""}},
["1836532583_644340906"]={{"d6d5",1,"D,Petrosian,Carlsen",""}},
["997571967_395934034"]={{"f1d3",1,"D,Petrosian,Carlsen",""}},
["3852145122_1933923345"]={{"f8d6",1,"D,Petrosian,Carlsen",""}},
["2353742044_1850141812"]={{"e1g1",1,"D,Petrosian,Carlsen",""}},
["1810154583_2661671392"]={{"e8g8",1,"D,Petrosian,Carlsen",""}},
["2566300772_3275377017"]={{"c2c4",1,"D,Petrosian,Carlsen",""}},
["2426159363_255428349"]={{"c7c6",1,"D,Petrosian,Carlsen",""}},
["3598867753_968967418"]={{"b1c3",1,"D,Petrosian,Carlsen",""}},
["44770079_3218538267"]={{"e4c3",1,"D,Petrosian,Carlsen",""}},
["558417065_40038567"]={{"b2c3",1,"D,Petrosian,Carlsen",""}},
["975316267_2926065512"]={{"d5c4",1,"D,Petrosian,Carlsen",""}},
["818581760_1069461205"]={{"d3c2",1,"D,Petrosian,Carlsen",""}},
["4067058913_1614112986"]={{"e8f7",1,"A,G","Petrov's Defence: Cochrane Gambit"}},
["3757723841_698711088"]={{"d2d4",1,"A,G","Petrov's Defence: Cochrane Gambit"}},
["3257072904_771082985"]={{"f6e4",1,"A,G","Petrov's Defence: Cochrane Gambit"}},
["1433062973_2566939915"]={{"f1d3",1,"A,G","Petrov's Defence: Cochrane Gambit"}},
["2340709024_4259072072"]={{"d6d5",1,"A,G","Petrov's Defence: Cochrane Gambit"}},
["3716586680_3424841136"]={{"e1g1",1,"A,G","Petrov's Defence: Cochrane Gambit"}},
["2037713137_3573800004"]={{"f8e7",1,"A,G","Petrov's Defence: Cochrane Gambit"}},
["3099755022_4175822767"]={{"d2d4",1,"N",""}},
["2769956807_4239739254"]={{"g8f6",1,"N",""}},
["1363325487_3891094572"]={{"b1c3",1,"N",""}},
["2238434329_1643831245"]={{"b8d7",1,"N",""}},
["633395710_3776960161"]={{"f1c4",1,"N",""}},
["2027264077_2958551491"]={{"f8e7",1,"N",""}},
["285731677_1642827787"]={{"e1g1",1,"N",""}},
["4138233814_2433260959"]={{"e8g8",1,"N",""}},
["96079845_3432461574"]={{"d1e2",1,"N",""}},
["1126258943_1877938400"]={{"c7c6",1,"N",""}},
["88032469_1494733543"]={{"a2a4",1,"N",""}},
["366563032_3158854649"]={{"g8f6",2,"A,N,G",""}},
["3783381808_2802869923"]={{"g2g3",1,"N",""},{"f2f4",1,"A,G","Vienna Gambit"}},
["3263629582_1467859837"]={{"d7d5",1,"N",""}},
["3887119540_4109291591"]={{"e4d5",1,"N",""}},
["4206081191_147145780"]={{"f6d5",1,"N",""}},
["147030677_1790100861"]={{"f1g2",1,"N",""}},
["2764148308_878960369"]={{"d5b6",1,"N",""}},
["1145638838_3527430217"]={{"g1e2",1,"N",""}},
["2275966168_2387878113"]={{"b8c6",1,"N",""}},
["3372051865_3431045374"]={{"d2d3",1,"N",""}},
["3082040173_183040929"]={{"f8e7",1,"N",""}},
["3731243133_3679748713"]={{"e1g1",1,"N",""}},
["969524470_733450237"]={{"e8g8",1,"N",""}},
["4107142094_2722949941"]={{"d7d5",1,"A,G","Vienna Gambit"}},
["3522803316_31455247"]={{"f4e5",1,"A,G","Vienna Gambit"}},
["2644735585_2659898646"]={{"f6e4",1,"A,G","Vienna Gambit"}},
["183190868_712997620"]={{"g1f3",1,"A,G","Vienna Gambit"}},
["2620292763_744217541"]={{"f8e7",1,"A,G","Vienna Gambit"}},
["4126936459_4259815949"]={{"d2d4",1,"A,G","Vienna Gambit"}},
["3894714434_4189525204"]={{"e8g8",1,"A,G","Vienna Gambit"}},
["1483395251_1307213869"]={{"f1d3",1,"A,G","Vienna Gambit"}},
["2256829486_691449198"]={{"f7f5",1,"A,G","Vienna Gambit"}},
["415259277_1638898661"]={{"e5f6",1,"A,G","Vienna Gambit"}},
["2581526084_2782719023"]={{"e7f6",1,"A,G","Vienna Gambit"}},
["4274443574_2824923078"]={{"e1g1",1,"A,G","Vienna Gambit"}},
["3569344528_1057193358"]={{"e5f4",2,"A,G,Tal,Morphy","King's Gambit"},{"f8c5",1,"A",""},{"d7d5",1,"A,G","King's Gambit"}},
["2984907375_2270624828"]={{"g1f3",2,"A,G,Tal,Morphy","King's Gambit Accepted"}},
["657402272_2171755789"]={{"g7g5",2,"A,G,Tal,Morphy","King's Gambit Accepted"}},
["598085746_3568055398"]={{"h2h4",1,"A,G,Tal,Morphy","King's Gambit Accepted"},{"f1c4",1,"A,G,Tal","King's Gambit Accepted"}},
["1373586636_2442499471"]={{"g5g4",1,"A,G,Tal,Morphy","King's Gambit Accepted"}},
["2467185101_1036928662"]={{"f3e5",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["2440902198_3234222219"]={{"g8f6",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["1696967646_3684597201"]={{"f1c4",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["942729837_2329297587"]={{"d7d5",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["487022551_692408713"]={{"e4d5",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["284612_3580806650"]={{"f8d6",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["1775503098_3362618783"]={{"d2d4",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["1946987315_3426601798"]={{"f6h5",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["1216026572_2060636973"]={{"b1c3",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["2125681089_2246314756"]={{"g5g4",1,"A,G,Tal","King's Gambit Accepted"}},
["3160560832_700438557"]={{"e1g1",1,"A,G,Tal","King's Gambit: Muzio Gambit"}},
["1540214859_3646739849"]={{"g4f3",1,"A,G,Tal","King's Gambit: Muzio Gambit"}},
["3617797380_2440977701"]={{"d1f3",1,"A,G,Tal","King's Gambit: Muzio Gambit"}},
["946793377_1179491500"]={{"d8f6",1,"A,G,Tal","King's Gambit: Muzio Gambit"}},
["1326181128_2134160797"]={{"e4e5",1,"A,G,Tal","King's Gambit: Muzio Gambit"}},
["1287370793_1282292534"]={{"f6e5",1,"A,G,Tal","King's Gambit: Muzio Gambit"}},
["2133496676_2240199975"]={{"c4f7",1,"A,G,Tal","King's Gambit: Muzio Gambit"}},
["3659667498_3183838105"]={{"e8f7",1,"A,G,Tal","King's Gambit: Muzio Gambit"}},
["1985265600_3560254934"]={{"g1f3",1,"A",""}},
["3767632911_3524365543"]={{"d7d6",1,"A",""}},
["258346272_378479201"]={{"b1c3",1,"A",""}},
["3679417110_2425919872"]={{"g8f6",1,"A",""}},
["790097662_2344662234"]={{"f1c4",1,"A",""}},
["1912778573_3666381752"]={{"b8c6",1,"A",""}},
["1029160460_2556244903"]={{"d2d3",1,"A",""}},
["1109319928_1580486904"]={{"c8g4",1,"A",""}},
["4052243882_2626711220"]={{"e4d5",1,"A,G","Falkbeer Counter Gambit"}},
["3968556473_1622932167"]={{"e5e4",1,"A,G","Falkbeer Counter Gambit"}},
["3296285858_859904340"]={{"d2d3",1,"A,G","Falkbeer Counter Gambit"}},
["3140487766_4113070603"]={{"g8f6",1,"A,G","Falkbeer Counter Gambit"}},
["1332254654_4000339793"]={{"d3e4",1,"A,G","Falkbeer Counter Gambit"}},
["3739816813_1813866703"]={{"f6e4",1,"A,G","Falkbeer Counter Gambit"}},
["1235296344_3639133997"]={{"g1f3",1,"A,G","Falkbeer Counter Gambit"}},
["3747879831_3737937436"]={{"f8c5",1,"A,G","Falkbeer Counter Gambit"}},
["2106541127_905590340"]={{"d1e2",1,"A,G","Falkbeer Counter Gambit"}},
["991171421_2525107106"]={{"d8e7",1,"A,G","Falkbeer Counter Gambit"}},
["699942380_29325486"]={{"c1d2",1,"A,G","Falkbeer Counter Gambit"}},
["1103596304_2753542914"]={{"e4d2",1,"A,G","Falkbeer Counter Gambit"}},
["3702691390_1087844740"]={{"b1d2",1,"A,G","Falkbeer Counter Gambit"}},
["3032047928_2338030487"]={{"b8c6",1,"A,G","Falkbeer Counter Gambit"}},
["4226576505_3381541768"]={{"d2b3",1,"A,G","Falkbeer Counter Gambit"}},
["3693649191_1041188545"]={{"e5d4",2,"A,G,Tal,Morphy","Danish Gambit"}},
["3567487838_483077882"]={{"c2c3",1,"A,G,Tal,Morphy","Danish Gambit"},{"d1d4",1,"A,Morphy",""}},
["1338499364_3481543285"]={{"d4c3",1,"A,G,Tal,Morphy","Danish Gambit"}},
["2173679549_2558372897"]={{"f1c4",1,"A,G,Tal,Morphy","Danish Gambit"}},
["3701143054_3375731523"]={{"c3b2",1,"A,G,Tal,Morphy","Danish Gambit"}},
["1527795581_218564162"]={{"c1b2",1,"A,G,Tal,Morphy","Danish Gambit"}},
["3500085894_1798748097"]={{"d7d5",1,"A,G,Tal,Morphy","Danish Gambit"}},
["4121470780_3366298875"]={{"c4d5",1,"A,G,Tal,Morphy","Danish Gambit"}},
["2813543517_673774561"]={{"g8f6",1,"A,G,Tal,Morphy","Danish Gambit"}},
["1407965621_863033019"]={{"d5f7",1,"A,G,Tal,Morphy","Danish Gambit"}},
["195942228_2577854743"]={{"e8f7",1,"A,G,Tal,Morphy","Danish Gambit"}},
["3304124008_4270709814"]={{"d1d8",1,"A,G,Tal,Morphy","Danish Gambit"}},
["954083771_1087364783"]={{"f8b4",1,"A,G,Tal,Morphy","Danish Gambit"}},
["2632282461_1796722554"]={{"g8f6",1,"P",""}},
["1757277365_1884283424"]={{"d2d3",1,"P",""}},
["401912385_3055976831"]={{"c7c6",1,"P",""}},
["1374334571_2162049912"]={{"g1f3",1,"P",""}},
["3341784484_2264588873"]={{"d7d5",1,"P",""}},
["3793231902_627700083"]={{"c4b3",1,"P",""}},
["4273297221_3756421131"]={{"f8d6",1,"P",""}},
["2539980411_3269838958"]={{"b1c3",1,"P",""}},
["1129085005_1156739983"]={{"e8g8",1,"P",""}},
["4076996796_4038059894"]={{"e1g1",1,"P",""}},
["2994619542_662406624"]={{"b8c6",1,"A,Morphy",""}},
["4247475671_1705917951"]={{"d4e3",1,"A,Morphy",""}},
["320795015_1759548688"]={{"g8f6",1,"A,Morphy",""}},
["3880152175_1941485642"]={{"b1c3",1,"A,Morphy",""}},
["862917209_4121887659"]={{"f8b4",1,"A,Morphy",""}},
["3883868024_2526264112"]={{"c1d2",1,"A,Morphy",""}},
["2399195524_859011228"]={{"e8g8",1,"A,Morphy",""}},
["1062117749_2272193637"]={{"e1c1",1,"A,Morphy",""}},
["2198106138_2917262777"]={{"d7d5",1,"N",""}},
["2788410784_242415235"]={{"d1a4",1,"N",""}},
["1351362020_1378431100"]={{"f7f6",1,"N",""}},
["233146950_688887312"]={{"d2d4",1,"N",""}},
["272443279_761209033"]={{"c8d7",1,"N",""}},
["1183571758_2427335353"]={{"g1f3",12,"A,N,Tal,Fischer,Kasparov,Karpov",""},{"c2c3",1,"P,Karpov",""},{"d2d4",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"},{"b1c3",2,"A,D,Petrosian",""}},
["3494831329_2525664136"]={{"d7d6",6,"A,N,Tal,Fischer,Kasparov,Karpov",""},{"b8c6",4,"A,N,Fischer,Kasparov,Karpov",""},{"e7e6",2,"N,Karpov",""}},
["1069116878_1377058062"]={{"d2d4",5,"A,N,Tal,Fischer,Kasparov,Karpov",""},{"f1b5",1,"N",""}},
["576831495_1447332823"]={{"c5d4",5,"A,N,Tal,Fischer,Kasparov,Karpov",""}},
["1037431278_4276515674"]={{"f3d4",5,"A,N,Tal,Fischer,Kasparov,Karpov",""}},
["3573587226_315914027"]={{"g8f6",5,"A,N,Tal,Fischer,Kasparov,Karpov",""}},
["559415538_160193137"]={{"b1c3",5,"A,N,Tal,Fischer,Kasparov,Karpov",""}},
["4117855940_2409357712"]={{"a7a6",3,"A,N,Fischer,Kasparov",""},{"g7g6",1,"A,Tal",""},{"e7e6",1,"N,Karpov",""}},
["2796262303_1339762579"]={{"c1e3",1,"A,Fischer,Kasparov",""},{"c1g5",1,"A,Fischer,Kasparov",""},{"f1e2",1,"N",""}},
["1100177793_2580135248"]={{"e7e5",1,"A,Fischer,Kasparov",""}},
["2829598037_1331400788"]={{"d4b3",1,"A,Fischer,Kasparov",""}},
["2314530015_2576341992"]={{"c8e6",1,"A,Fischer,Kasparov",""}},
["2555780374_627764588"]={{"f2f3",1,"A,Fischer,Kasparov",""}},
["503612476_1592470749"]={{"f8e7",1,"A,Fischer,Kasparov",""}},
["2010576684_2404865301"]={{"d1d2",1,"A,Fischer,Kasparov",""}},
["2675115186_54678336"]={{"e8g8",1,"A,Fischer,Kasparov",""}},
["792556611_3072313273"]={{"e1c1",1,"A,Fischer,Kasparov",""}},
["3789190978_1233025979"]={{"e7e6",1,"A,Fischer,Kasparov",""}},
["3474047575_472934074"]={{"f2f4",1,"A,Fischer,Kasparov",""}},
["3663598249_426568492"]={{"f8e7",1,"A,Fischer,Kasparov",""}},
["3012321721_3369112292"]={{"d1f3",1,"A,Fischer,Kasparov",""}},
["4049834942_3784725684"]={{"d8c7",1,"A,Fischer,Kasparov",""}},
["3482069762_392528116"]={{"e1c1",1,"A,Fischer,Kasparov",""}},
["145545145_3643567124"]={{"b8d7",1,"A,Fischer,Kasparov",""}},
["1876490418_1763613301"]={{"e7e5",1,"N",""}},
["2263065702_3213670257"]={{"d4b3",1,"N",""}},
["2814342636_1767439565"]={{"f8e7",1,"N",""}},
["3463251708_3101984005"]={{"e1g1",1,"N",""}},
["700613239_1208453265"]={{"e8g8",1,"N",""}},
["3671122500_362291208"]={{"c1e3",1,"N",""}},
["1038618714_3280648907"]={{"c8e6",1,"N",""}},
["2981964649_2396004641"]={{"c1e3",1,"A,Tal",""}},
["1451612535_1489157090"]={{"f8g7",1,"A,Tal",""}},
["2929767860_3134938719"]={{"f2f3",1,"A,Tal",""}},
["686959774_3243941870"]={{"e8g8",1,"A,Tal",""}},
["2562481263_1963395863"]={{"d1d2",1,"A,Tal",""}},
["1880731633_4178709826"]={{"b8c6",1,"A,Tal",""}},
["1061994160_3150427485"]={{"f1c4",1,"A,Tal",""}},
["1650065155_3935275583"]={{"c8d7",1,"A,Tal",""}},
["53293052_2089643573"]={{"e1c1",1,"A,Tal",""}},
["2669409696_3563006871"]={{"d2d4",3,"A,N,Kasparov,Karpov",""},{"f1b5",1,"N,Fischer",""}},
["2193840233_3490684238"]={{"c5d4",3,"A,N,Kasparov,Karpov",""}},
["2641848704_2024629699"]={{"f3d4",3,"A,N,Kasparov,Karpov",""}},
["1973552500_2493473202"]={{"g7g6",1,"N",""},{"g8f6",2,"A,N,Kasparov,Karpov",""}},
["829313241_2513740035"]={{"c2c4",1,"N",""}},
["956609982_1507290759"]={{"f8g7",1,"N",""}},
["3240221053_3150875450"]={{"c1e3",1,"N",""}},
["639183715_1843139065"]={{"g8f6",1,"N",""}},
["3527521931_1988377763"]={{"b1c3",1,"N",""}},
["107530429_4036200258"]={{"e8g8",1,"N",""}},
["3055990860_1154356155"]={{"f1e2",1,"N",""}},
["2136331105_1644932701"]={{"d7d6",1,"N",""}},
["2426559054_2794782939"]={{"e1g1",1,"N",""}},
["877776391_3216257327"]={{"c8d7",1,"N",""}},
["3686452177_3671456913"]={{"f1e2",1,"N,Karpov",""}},
["315203836_4228923767"]={{"f8e7",1,"N,Karpov",""}},
["2065421292_766261439"]={{"e1g1",1,"N,Karpov",""}},
["2629064551_3712955691"]={{"e8g8",1,"N,Karpov",""}},
["1873164116_2161155506"]={{"f2f4",1,"N,Karpov",""}},
["2062149546_2240548900"]={{"b8c6",1,"N,Karpov",""}},
["901576427_3344541755"]={{"c1e3",1,"N,Karpov",""}},
["3531867381_290140920"]={{"c8d7",1,"N,Karpov",""}},
["2180683932_2412203240"]={{"b1c3",2,"A,N,Kasparov,Karpov",""}},
["1439950506_164689673"]={{"e7e5",1,"A,Kasparov",""},{"d7d6",1,"N,Karpov",""}},
["3169368702_3745700365"]={{"d4b5",1,"A,Kasparov",""}},
["2039338638_2832372512"]={{"d7d6",1,"A,Kasparov",""}},
["2524602273_1816935846"]={{"c1g5",1,"A,Kasparov",""}},
["3507207036_1793679758"]={{"a7a6",1,"A,Kasparov",""}},
["2194757159_2863245197"]={{"b5a3",1,"A,Kasparov",""}},
["3046829892_3862000861"]={{"b7b5",1,"A,Kasparov",""}},
["2236580305_3687249419"]={{"g5f6",1,"A,Kasparov",""}},
["1700689324_3600788345"]={{"g7f6",1,"A,Kasparov",""}},
["871502089_1269970400"]={{"c3d5",1,"A,Kasparov",""}},
["3041000884_3557826863"]={{"f6f5",1,"A,Kasparov",""}},
["4270150132_3284438665"]={{"d2d4",2,"N,Karpov",""}},
["3814587453_3348379728"]={{"c5d4",2,"N,Karpov",""}},
["4243181012_1865859293"]={{"f3d4",2,"N,Karpov",""}},
["339517728_2198127788"]={{"b8c6",1,"N",""},{"a7a6",1,"N,Karpov",""}},
["1533653089_3251731635"]={{"b1c3",1,"N",""}},
["2403389015_1204209490"]={{"d8c7",1,"N",""}},
["2981066475_2973045522"]={{"c1e3",1,"N",""}},
["1452770549_1730644433"]={{"a7a6",1,"N",""}},
["88959406_2808565714"]={{"f1e2",1,"N",""}},
["3426615939_2174939700"]={{"g8f6",1,"N",""}},
["946249579_2600132462"]={{"e1g1",1,"N",""}},
["3754499040_1780077306"]={{"f8e7",1,"N",""}},
["1206275195_1128530607"]={{"f1d3",1,"N,Karpov",""}},
["2567495910_664285164"]={{"g8f6",1,"N,Karpov",""}},
["1833991438_1019216566"]={{"e1g1",1,"N,Karpov",""}},
["2332031365_3424849698"]={{"d8c7",1,"N,Karpov",""}},
["3020964153_986766178"]={{"d1e2",1,"N,Karpov",""}},
["4069201443_2577989252"]={{"f8d6",1,"N,Karpov",""}},
["3122950021_3444464015"]={{"c1g5",1,"N,Karpov",""}},
["4250241880_3421177255"]={{"e7e6",1,"N,Karpov",""}},
["3550363213_2661619878"]={{"d1d2",1,"N,Karpov",""}},
["993775059_313532147"]={{"a7a6",1,"N,Karpov",""}},
["1759584392_3538999536"]={{"e1c1",1,"N,Karpov",""}},
["2948717619_481899536"]={{"c8d7",1,"N,Karpov",""}},
["3467971788_2327564314"]={{"f2f4",1,"N,Karpov",""}},
["3690650674_2414304652"]={{"f8e7",1,"N,Karpov",""}},
["3723474260_1138834998"]={{"g8f6",1,"P,Karpov",""}},
["699869372_1488524140"]={{"e4e5",1,"P,Karpov",""}},
["705133469_1810079175"]={{"f6d5",1,"P,Karpov",""}},
["3450278551_3511240909"]={{"d2d4",1,"P,Karpov",""}},
["3498032990_3575250452"]={{"c5d4",1,"P,Karpov",""}},
["3486224055_2109408921"]={{"g1f3",1,"P,Karpov",""}},
["1494136184_2074060712"]={{"b8c6",1,"P,Karpov",""}},
["375104569_961159095"]={{"c3d4",1,"P,Karpov",""}},
["2734241656_114875155"]={{"d7d6",1,"P,Karpov",""}},
["1292811863_3259397525"]={{"f1c4",1,"P,Karpov",""}},
["270270436_2467187447"]={{"d5b6",1,"P,Karpov",""}},
["4036197894_1965933647"]={{"c4b3",1,"P,Karpov",""}},
["3963488605_2409776439"]={{"d6e5",1,"P,Karpov",""}},
["438448434_3700406576"]={{"f3e5",1,"P,Karpov",""}},
["3006039220_1425586249"]={{"c6e5",1,"P,Karpov",""}},
["1979170348_3296565653"]={{"d4e5",1,"P,Karpov",""}},
["3060067276_1219671554"]={{"d8d1",1,"P,Karpov",""}},
["3297407814_3602657495"]={{"e1d1",1,"P,Karpov",""}},
["1532195559_2499708000"]={{"c5d4",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["1156006670_1012694253"]={{"c2c3",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["3749914996_4011028578"]={{"d4c3",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["298549229_3102408246"]={{"b1c3",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["1745963374_1722390512"]={{"b8c6",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["658790447_612118511"]={{"g1f3",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["2978046944_576229086"]={{"d7d6",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["1584851663_3871744088"]={{"f1c4",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["56863612_3079544634"]={{"e7e6",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["765992553_3804234299"]={{"e1g1",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["3389496034_304287663"]={{"g8f6",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["1046415114_159064821"]={{"d1e2",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["2026131472_2852325139"]={{"f8e7",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["286663424_2076147419"]={{"f1d1",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["3049162126_3303118377"]={{"e8g8",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["2460131608_381258072"]={{"b8c6",2,"A,D,Petrosian",""}},
["3723997273_1416376647"]={{"f2f4",1,"A",""},{"g2g3",1,"D,Petrosian",""}},
["3367526567_1362148561"]={{"g7g6",1,"A",""}},
["2356425994_1350270048"]={{"g1f3",1,"A",""}},
["447811269_1449123153"]={{"f8g7",1,"A",""}},
["3801375238_3024500972"]={{"f1c4",1,"A",""}},
["3212911541_3842901902"]={{"e7e6",1,"A",""}},
["2437584544_2956991119"]={{"f4f5",1,"A",""}},
["3027739608_1100806174"]={{"g6f5",1,"A",""}},
["858057322_1666602654"]={{"e4f5",1,"A",""}},
["2540095318_3188208272"]={{"g8e7",1,"A",""}},
["4277234279_2751567001"]={{"g7g6",1,"D,Petrosian",""}},
["3124576202_2773111848"]={{"f1g2",1,"D,Petrosian",""}},
["373240587_4221259684"]={{"f8g7",1,"D,Petrosian",""}},
["3994705864_427993625"]={{"d2d3",1,"D,Petrosian",""}},
["2438136124_3756771654"]={{"d7d6",1,"D,Petrosian",""}},
["2124711955_460679104"]={{"c1e3",1,"D,Petrosian",""}},
["2577168909_3446144259"]={{"e7e6",1,"D,Petrosian",""}},
["3075985176_2552881154"]={{"d1d2",1,"D,Petrosian",""}},
["1609710726_339535447"]={{"g8e7",1,"D,Petrosian",""}},
["704681465_793419110"]={{"g1e2",1,"D,Petrosian",""}},
["3923895959_1935601102"]={{"e8g8",1,"D,Petrosian",""}},
["1504679526_3338893623"]={{"e1g1",1,"D,Petrosian",""}},
["4008476121_1270530866"]={{"g7g6",1,"N,Fischer",""}},
["2854234228_1257309059"]={{"b5c6",1,"N,Fischer",""}},
["2094683841_4132427200"]={{"d7c6",1,"N,Fischer",""}},
["572682902_3797946734"]={{"d2d3",1,"N,Fischer",""}},
["1567304802_604598833"]={{"f8g7",1,"N,Fischer",""}},
["2773368993_3322976140"]={{"h2h3",1,"N,Fischer",""}},
["1830413984_1752434310"]={{"g8f6",1,"N,Fischer",""}},
["2571205448_1932274652"]={{"b1c3",1,"N,Fischer",""}},
["1298662782_4114321469"]={{"e8g8",1,"N,Fischer",""}},
["1313793463_3455178155"]={{"c8d7",1,"N",""}},
["792343880_1542664609"]={{"b5d7",1,"N",""}},
["1676363499_1844596080"]={{"d8d7",1,"N",""}},
["4051291445_3544064538"]={{"e1g1",1,"N",""}},
["383142334_601698190"]={{"b8c6",1,"N",""}},
["1501780223_1627953041"]={{"f1e1",1,"N",""}},
["527826371_3111418117"]={{"g8f6",1,"N",""}},
["3945619499_2720814175"]={{"c2c3",1,"N",""}},
["1883834961_1902336208"]={{"e7e6",1,"N",""}},
["1585626948_606946769"]={{"d2d4",1,"N",""}},
["1129976461_545125128"]={{"c5d4",1,"N",""}},
["1559110500_2296318853"]={{"c3d4",1,"N",""}},
["3897339941_3075329825"]={{"d6d5",1,"N",""}},
["100718895_3112419357"]={{"d2d4",5,"A,P,N,Fischer,Kasparov,Karpov",""}},
["467170534_3184752324"]={{"d7d5",5,"A,P,N,Fischer,Kasparov,Karpov",""}},
["1055899996_507536894"]={{"b1c3",2,"A,N,Fischer,Kasparov,Karpov",""},{"e4e5",1,"N",""},{"b1d2",1,"N,Karpov",""},{"e4d5",1,"P",""}},
["3938893674_2555895327"]={{"f8b4",1,"A,Fischer,Kasparov",""},{"g8f6",1,"N,Karpov",""}},
["1054257739_4218119812"]={{"e4e5",1,"A,Fischer,Kasparov",""}},
["1030152554_3358713903"]={{"c7c5",1,"A,Fischer,Kasparov",""}},
["1395020414_3025274762"]={{"a2a3",1,"A,Fischer,Kasparov",""}},
["627514062_32080881"]={{"b4c3",1,"A,Fischer,Kasparov",""}},
["1429548765_3979355114"]={{"b2c3",1,"A,Fischer,Kasparov",""}},
["975412766_1978607406"]={{"g8e7",1,"A,Fischer,Kasparov",""}},
["1339111265_1318673439"]={{"d1g4",1,"A,Fischer,Kasparov",""}},
["289373728_563817213"]={{"d8c7",1,"A,Fischer,Kasparov",""}},
["802211484_3613982397"]={{"g4g7",1,"A,Fischer,Kasparov",""}},
["2459649576_2979617767"]={{"h8g8",1,"A,Fischer,Kasparov",""}},
["503094944_1261694772"]={{"g7h7",1,"A,Fischer,Kasparov",""}},
["3672114653_2434979568"]={{"c5d4",1,"A,Fischer,Kasparov",""}},
["3310629940_964701821"]={{"g1e2",1,"A,Fischer,Kasparov",""}},
["112543578_1704222421"]={{"b8c6",1,"A,Fischer,Kasparov",""}},
["1239438875_658630346"]={{"f2f4",1,"A,Fischer,Kasparov",""}},
["1555007205_572353372"]={{"c8d7",1,"A,Fischer,Kasparov",""}},
["513680002_2198860613"]={{"c1g5",1,"N,Karpov",""}},
["1508886111_2242555757"]={{"f8e7",1,"N,Karpov",""}},
["809350479_1410782885"]={{"e4e5",1,"N,Karpov",""}},
["864937582_1733056526"]={{"f6d7",1,"N,Karpov",""}},
["1905183658_3078628663"]={{"g5e7",1,"N,Karpov",""}},
["1582725445_3198987962"]={{"d8e7",1,"N,Karpov",""}},
["4167153419_513194283"]={{"f2f4",1,"N,Karpov",""}},
["3979241461_466236605"]={{"e8g8",1,"N,Karpov",""}},
["1566578436_2945949764"]={{"g1f3",1,"N,Karpov",""}},
["3416599755_2847080821"]={{"c7c5",1,"N,Karpov",""}},
["2783289311_3587239632"]={{"d1d2",1,"N,Karpov",""}},
["1296067649_1506142341"]={{"b8c6",1,"N,Karpov",""}},
["34962688_454054042"]={{"e1c1",1,"N,Karpov",""}},
["1029673597_756738901"]={{"c7c5",1,"N",""}},
["1394549097_1366885616"]={{"c2c3",1,"N",""}},
["3363523347_2184579199"]={{"b8c6",1,"N",""}},
["2267961938_3236147296"]={{"g1f3",1,"N",""}},
["300638621_3334934865"]={{"d8b6",1,"N",""}},
["1850243705_1105868218"]={{"a2a3",1,"N",""}},
["403256009_4098994625"]={{"c5c4",1,"N",""}},
["426643220_3373304082"]={{"b2b4",1,"N",""}},
["3645436577_613061839"]={{"c4b3",1,"N",""}},
["1175355931_1610124957"]={{"c1b2",1,"N",""}},
["3855865744_2064816128"]={{"g8f6",1,"N,Karpov",""}},
["294341240_1615508826"]={{"e4e5",1,"N,Karpov",""}},
["305863001_1393572849"]={{"f6d7",1,"N,Karpov",""}},
["1345860765_2212251336"]={{"f1d3",1,"N,Karpov",""}},
["2396428288_3875564427"]={{"c7c5",1,"N,Karpov",""}},
["3767937812_2606990382"]={{"c2c3",1,"N,Karpov",""}},
["2079474030_1210878113"]={{"b8c6",1,"N,Karpov",""}},
["883380271_184103102"]={{"g1e2",1,"N,Karpov",""}},
["4148568897_1458389014"]={{"c5d4",1,"N,Karpov",""}},
["3908178600_4266637467"]={{"c3d4",1,"N,Karpov",""}},
["1548780009_3252517951"]={{"f7f6",1,"N,Karpov",""}},
["20524619_3137067603"]={{"e5f6",1,"N,Karpov",""}},
["1124731779_1295465854"]={{"d7f6",1,"N,Karpov",""}},
["1017833421_1782418276"]={{"d2f3",1,"N,Karpov",""}},
["2402235114_1195019315"]={{"f8d6",1,"N,Karpov",""}},
["602720591_3798725005"]={{"e6d5",1,"P",""}},
["4125416197_3188573351"]={{"g1f3",1,"P",""}},
["1663164618_3089720726"]={{"g8f6",1,"P",""}},
["2541321506_2742110412"]={{"f1d3",1,"P",""}},
["1234686399_3350029711"]={{"f8d6",1,"P",""}},
["541556865_3668893162"]={{"e1g1",1,"P",""}},
["3353871370_709742718"]={{"e8g8",1,"P",""}},
["888824889_2010282215"]={{"c1g5",1,"P",""}},
["1938522340_1903633615"]={{"c8g4",1,"P",""}},
["4051618851_934130590"]={{"b1d2",1,"P",""}},
["709024495_1392463456"]={{"b8d7",1,"P",""}},
["1859481616_3660914459"]={{"d2d4",14,"A,D,P,N,G,Tal,Petrosian,Karpov,Alien",""},{"g1f3",1,"N",""}},
["1930288601_3731204546"]={{"d7d5",14,"A,D,P,N,G,Tal,Petrosian,Karpov,Alien",""}},
["1446668387_2113321720"]={{"b1c3",8,"A,D,G,Tal,Petrosian,Karpov,Alien",""},{"e4e5",2,"A,N",""},{"e4d5",2,"A,P",""},{"f2f3",1,"A",""},{"b1d2",1,"A,G,Tal,Alien",""}},
["2182288981_4225827097"]={{"d5e4",8,"A,D,G,Tal,Petrosian,Karpov,Alien",""}},
["2509064341_2942381466"]={{"c3e4",8,"A,D,G,Tal,Petrosian,Karpov,Alien",""}},
["928399271_3841349942"]={{"c8f5",4,"A,D,G,Tal,Petrosian,Karpov,Alien","Caro-Kann: Martian Gambit"},{"b8d7",1,"D,Karpov",""},{"g8f6",4,"A,G,Tal,Alien","Caro-Kann: Alien Gambit"}},
["122113109_931069267"]={{"e4g3",1,"D,Petrosian,Karpov",""},{"e4g5",3,"A,G,Tal,Alien","Caro-Kann: Martian Gambit"}},
["896623973_577042667"]={{"f5g6",1,"D,Petrosian,Karpov",""}},
["1230444601_3764244273"]={{"h2h4",1,"D,Petrosian,Karpov",""}},
["992889991_2774822616"]={{"h7h6",1,"D,Petrosian,Karpov",""}},
["2139161708_3197753002"]={{"g1f3",1,"D,Petrosian,Karpov",""}},
["3913564067_3099424667"]={{"b8d7",1,"D,Petrosian,Karpov",""}},
["1240410692_945323767"]={{"h4h5",1,"D,Petrosian,Karpov",""}},
["1034014282_2306409406"]={{"g6h7",1,"D,Petrosian,Karpov",""}},
["1085654949_4032981797"]={{"f1d3",1,"D,Petrosian,Karpov",""}},
["2656791352_2495497830"]={{"h7d3",1,"D,Petrosian,Karpov",""}},
["305035850_1905118169"]={{"d1d3",1,"D,Petrosian,Karpov",""}},
["2033621088_3982713565"]={{"e7e6",1,"D,Petrosian,Karpov",""}},
["1476210037_3089989596"]={{"c1f4",1,"D,Petrosian,Karpov",""}},
["2663769224_1758085602"]={{"d8a5",1,"D,Petrosian,Karpov",""}},
["1033480285_450072212"]={{"e1e2",1,"D,Petrosian,Karpov",""}},
["2398760837_2857871872"]={{"g8f6",1,"D,Petrosian,Karpov",""}},
["2549951040_1678987354"]={{"e4g5",1,"D,Karpov",""}},
["1653262914_1133536195"]={{"g8f6",1,"D,Karpov",""}},
["2530367402_1489522329"]={{"f1d3",1,"D,Karpov",""}},
["1211956023_1007969242"]={{"e7e6",1,"D,Karpov",""}},
["1727483426_1767538395"]={{"g1f3",1,"D,Karpov",""}},
["4029838829_1870585834"]={{"f8d6",1,"D,Karpov",""}},
["2581734611_1920821135"]={{"d1e2",1,"D,Karpov",""}},
["3749278665_3506782825"]={{"h7h6",1,"D,Karpov",""}},
["2614508322_3405314587"]={{"g5e4",1,"D,Karpov",""}},
["1856101152_3984312706"]={{"f6e4",1,"D,Karpov",""}},
["2015817484_488669199"]={{"e2e4",1,"D,Karpov",""}},
["1984219235_106112807"]={{"d8c7",1,"D,Karpov",""}},
["1435122498_1319908435"]={{"c8f5",2,"A,N",""}},
["1704675504_2636419126"]={{"g1f3",1,"N",""},{"b1c3",1,"A",""}},
["4083053439_2600481031"]={{"e7e6",1,"N",""}},
["3717580394_3461229574"]={{"f1e2",1,"N",""}},
["350661959_3901460960"]={{"c6c5",1,"N",""}},
["2692399348_4108559366"]={{"e1g1",1,"N",""}},
["1205159039_67152274"]={{"b8c6",1,"N",""}},
["142628158_1188368781"]={{"c2c3",1,"N",""}},
["2481209156_2509905154"]={{"g8e7",1,"N",""}},
["2981246598_456338391"]={{"e7e6",1,"A",""}},
["2675540883_1316828886"]={{"g2g4",1,"A",""}},
["2149478214_4079468061"]={{"f5g6",1,"A",""}},
["4231533082_824084935"]={{"g1e2",1,"A",""}},
["1071210868_1829435759"]={{"g8e7",1,"A",""}},
["1244383243_1451000414"]={{"h2h4",1,"A",""}},
["944938165_323298231"]={{"h7h6",1,"A",""}},
["1262051440_2178756235"]={{"c6d5",2,"A,P",""}},
["1704989525_2660931248"]={{"c2c4",1,"A",""},{"f1d3",1,"P",""}},
["1842017842_1385781556"]={{"g8f6",1,"A",""}},
["2576509914_1237415022"]={{"b1c3",1,"A",""}},
["1304106476_3486961551"]={{"e7e6",1,"A",""}},
["1668325625_2593706638"]={{"g1f3",1,"A",""}},
["4122319670_2629596095"]={{"f8b4",1,"A",""}},
["564499991_4286630692"]={{"c4d5",1,"A",""}},
["528115641_572563871"]={{"f6d5",1,"A",""}},
["3976876427_1079451862"]={{"f1d3",1,"A",""}},
["870645014_613092757"]={{"b8c6",1,"A",""}},
["2092035159_1717482890"]={{"e1g1",1,"A",""}},
["2602461404_2529015838"]={{"e8g8",1,"A",""}},
["4161817567_3692150314"]={{"d7d5",1,"N",""}},
["3710385765_2139270416"]={{"b1c3",1,"N",""}},
["151945299_4187297521"]={{"c8g4",1,"N",""}},
["2348534932_3209658784"]={{"h2h3",1,"N",""}},
["1135372949_288034986"]={{"g4f3",1,"N",""}},
["3346634692_1168952708"]={{"d1f3",1,"N",""}},
["751841937_2059599312"]={{"e7e6",1,"N",""}},
["35358596_797761745"]={{"d2d4",1,"N",""}},
["532884045_735860232"]={{"g8f6",1,"N",""}},
["3952850853_813988690"]={{"f1d3",1,"N",""}},
["896867128_1415075345"]={{"f8e7",1,"N",""}},
["3496538441_108493641"]={{"d5e4",1,"A",""}},
["3354832777_1391941578"]={{"f3e4",1,"A",""}},
["871595122_3554630604"]={{"e7e5",1,"A",""}},
["3670548646_88962760"]={{"g1f3",1,"A",""}},
["1275927401_57268217"]={{"e5d4",1,"A",""}},
["1149635856_565034946"]={{"f1c4",1,"A",""}},
["429083811_1894088864"]={{"g8f6",1,"A",""}},
["3989557579_1807592954"]={{"d1d4",1,"A",""}},
["2333482627_1343031008"]={{"d8e7",1,"A",""}},
["3142500296_4198939635"]={{"b8c6",1,"P",""}},
["4095454857_3096642540"]={{"c2c3",1,"P",""}},
["1870644467_1809583971"]={{"g8f6",1,"P",""}},
["2603047195_1887707705"]={{"c1f4",1,"P",""}},
["1377800422_2690849799"]={{"c8g4",1,"P",""}},
["3505052705_3870919510"]={{"d1b3",1,"P",""}},
["19672284_306855527"]={{"d8d7",1,"P",""}},
["3272516175_4289623148"]={{"e4g5",4,"A,G,Tal,Alien","Caro-Kann: Alien Gambit"}},
["913916493_3626846197"]={{"h7h6",3,"A,G,Tal,Alien","Caro-Kann: Alien Gambit declined with ...e6"},{"e7e6",1,"A,G,Alien","Caro-Kann: Alien Gambit declined with ...e6"}},
["1926630054_3285254023"]={{"g5f7",3,"A,G,Tal,Alien","Caro-Kann: Alien Gambit, Nxf7 sacrifice"}},
["2469040346_3876042754"]={{"e8f7",3,"A,G,Tal,Alien","Caro-Kann: Alien Gambit, Nxf7 sacrifice"}},
["3199902970_2929175784"]={{"d1f3",3,"A,G,Tal,Alien","Caro-Kann: Alien Gambit, Nxf7 sacrifice"}},
["4233451261_2278648504"]={{"f7g6",2,"A,G,Tal,Alien","Caro-Kann: Alien Gambit, Nxf7 sacrifice"},{"f7g8",1,"A,G,Alien","Caro-Kann: Alien Gambit, Nxf7 sacrifice"}},
["3146004789_2834459620"]={{"f1d3",2,"A,G,Tal,Alien","Caro-Kann: Alien Gambit, Nxf7 sacrifice"}},
["2366013103_413419270"]={{"d5e4",1,"A,G,Tal,Alien",""}},
["2593661039_1277455237"]={{"d2e4",1,"A,G,Tal,Alien",""}},
["1765356283_2745752648"]={{"f1c4",1,"A,G,Alien","Caro-Kann: Alien Gambit, 7...Kg8"}},
["875328328_4074824490"]={{"e7e6",1,"A,G,Alien","Caro-Kann: Alien Gambit, 7...Kg8"}},
["451397213_2813263403"]={{"c1f4",1,"A,G,Alien","Caro-Kann: Alien Gambit, 7...Kg8"}},
["414381912_2372098804"]={{"f1d3",1,"A,G,Alien","Caro-Kann: Alien Gambit declined with ...e6"}},
["3327941573_3921639351"]={{"h7h6",1,"A,G,Alien","Caro-Kann: Alien Gambit declined with ...e6"}},
["2196968238_4064464837"]={{"g5f3",1,"A,G,Alien","Caro-Kann: Alien Gambit declined with ...e6"}},
["1988243496_543302923"]={{"c6c5",1,"A,G,Alien","Caro-Kann: Alien Gambit declined with ...e6"}},
["4063276119_285069002"]={{"f5g6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit declined with ...e6"},{"h7h6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit declined with ...e6"},{"e7e6",1,"A,G,Alien","Caro-Kann: Martian Gambit declined with ...e6"}},
["2383859979_3536124176"]={{"g1f3",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Ne6 sacrifice"}},
["416541380_3571472417"]={{"h7h6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Ne6 sacrifice"}},
["1551671855_3474841683"]={{"g5e6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Ne6 sacrifice"}},
["937510885_4238402827"]={{"f7e6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Ne6 sacrifice"}},
["1694529097_317003277"]={{"f3e5",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Ne6 sacrifice"}},
["3063932092_184579768"]={{"g5f7",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["1466138304_802631997"]={{"e8f7",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["2062764768_1715938775"]={{"d1h5",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["3322320010_2255226593"]={{"f5g6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["3122719190_1146433851"]={{"f1c4",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["3879053413_354225753"]={{"e7e6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["3388874096_1079186264"]={{"c4e6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["387477184_1120671648"]={{"f7e6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["4113325363_2949270710"]={{"h5g6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["431187184_3498480294"]={{"g8f6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["3991664920_3420372988"]={{"g1f3",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["2066662103_3455721165"]={{"d8a5",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["3631386114_3219378619"]={{"c1d2",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["2953658622_440603159"]={{"a5b5",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["3707443522_1169413067"]={{"g5f3",1,"A,G,Alien","Caro-Kann: Martian Gambit declined with ...e6"}},
["680147524_2543008005"]={{"f5g6",1,"A,G,Alien","Caro-Kann: Martian Gambit declined with ...e6"}},
["1420576536_1437208287"]={{"f1d3",1,"A,G,Alien","Caro-Kann: Martian Gambit declined with ...e6"}},
["2319641477_829825948"]={{"g6d3",1,"A,G,Alien","Caro-Kann: Martian Gambit declined with ...e6"}},
["3890295189_4222476028"]={{"d1d3",1,"A,G,Alien","Caro-Kann: Martian Gambit declined with ...e6"}},
["2365182911_1732474872"]={{"b8d7",1,"A,G,Alien","Caro-Kann: Martian Gambit declined with ...e6"}},
["234674560_1331613222"]={{"e4d5",2,"A,N",""}},
["285200787_3010812501"]={{"d8d5",1,"A",""},{"g8f6",1,"N",""}},
["4052570883_642695253"]={{"b1c3",1,"A",""}},
["631516469_2690218932"]={{"d5a5",1,"A",""}},
["4002971333_3377816261"]={{"d2d4",1,"A",""}},
["4081111820_3439711260"]={{"g8f6",1,"A",""}},
["119033572_3596482886"]={{"g1f3",1,"A",""}},
["2447209771_3497613431"]={{"c7c6",1,"A",""}},
["3619907841_3867253360"]={{"f1c4",1,"A",""}},
["2329290930_3083445522"]={{"c8f5",1,"A",""}},
["3133627200_1681981815"]={{"c4d3",1,"A",""}},
["2784916707_119933714"]={{"f5d3",1,"A",""}},
["683217186_1496832492"]={{"d1d3",1,"A",""}},
["1134686984_3319361768"]={{"e7e6",1,"A",""}},
["3836169339_2821551887"]={{"d2d4",1,"N",""}},
["4185907634_2893922774"]={{"f6d5",1,"N",""}},
["185587584_3456778399"]={{"g1f3",1,"N",""}},
["2647321679_3358515630"]={{"g7g6",1,"N",""}},
["3641096674_3378848031"]={{"f1e2",1,"N",""}},
["276157135_4020280569"]={{"f8g7",1,"N",""}},
["3897605644_230259012"]={{"e1g1",1,"N",""}},
["268384903_4250563792"]={{"e8g8",1,"N",""}},
["4243413684_2697321545"]={{"c2c4",1,"N",""}},
["4102537171_1824920525"]={{"d5b6",1,"N",""}},
["3342656789_676557722"]={{"d2d4",3,"A,D,Petrosian,Kasparov",""}},
["3672393948_738444611"]={{"g8f6",3,"A,D,Petrosian,Kasparov",""}},
["784127284_928770073"]={{"b1c3",3,"A,D,Petrosian,Kasparov",""}},
["4204112642_2974569464"]={{"g7g6",3,"A,D,Petrosian,Kasparov",""}},
["3193568943_2953286473"]={{"f2f4",1,"A",""},{"g1f3",1,"D,Petrosian",""},{"c1e3",1,"A,Kasparov",""}},
["2870357585_3042647775"]={{"f8g7",1,"A",""}},
["1395868306_1464007522"]={{"g1f3",1,"A",""}},
["3321264477_1365662291"]={{"e8g8",1,"A",""}},
["1974995372_3845901994"]={{"f1d3",1,"A",""}},
["2874582321_2179458025"]={{"b8c6",1,"A",""}},
["3825448048_3274857462"]={{"e1g1",1,"A",""}},
["681362784_3055759992"]={{"f8g7",1,"D,Petrosian",""}},
["3501828515_1413142469"]={{"f1e2",2,"D,N,Petrosian",""}},
["432718478_1929341475"]={{"e8g8",2,"D,N,Petrosian",""}},
["2844045951_3332570842"]={{"e1g1",2,"D,N,Petrosian",""}},
["225912374_3749957422"]={{"c7c6",2,"D,N,Petrosian",""}},
["1265187356_3917155625"]={{"a2a4",2,"D,N,Petrosian",""}},
["920245209_2566669448"]={{"b8d7",2,"D,N,Petrosian",""}},
["1499532465_1712654730"]={{"f8g7",1,"A,Kasparov",""}},
["2705612914_2215439415"]={{"d1d2",1,"A,Kasparov",""}},
["1239520236_135916130"]={{"c7c6",1,"A,Kasparov",""}},
["268406726_1054943333"]={{"f2f3",1,"A,Kasparov",""}},
["2309822188_1163979220"]={{"b7b5",1,"A,Kasparov",""}},
["3111680121_2023189250"]={{"g2g4",1,"A,Kasparov",""}},
["2787087532_3318604745"]={{"b8d7",1,"A,Kasparov",""}},
["1812412823_3984989613"]={{"d2d4",1,"N",""}},
["1910477918_3923159924"]={{"f8g7",1,"N",""}},
["2314926237_198135497"]={{"b1c3",1,"N",""}},
["1574143659_2379805992"]={{"d7d6",1,"N",""}},
["2988707716_1229347758"]={{"g1f3",1,"N",""}},
["618738763_1331886751"]={{"g8f6",1,"N",""}},
["3700683218_4153798726"]={{"e4e5",1,"A",""}},
["3743654643_3301932781"]={{"f6d5",1,"A",""}},
["948161529_2120592359"]={{"d2d4",1,"A",""}},
["626746928_2050301246"]={{"d7d6",1,"A",""}},
["3400331039_3198923704"]={{"g1f3",1,"A",""}},
["1550439632_3096384137"]={{"c8g4",1,"A",""}},
["3734804503_4267017688"]={{"f1e2",1,"A",""}},
["401601338_3633330238"]={{"e7e6",1,"A",""}},
["958678575_2380145983"]={{"e1g1",1,"A",""}},
["3733701284_2101160107"]={{"f8e7",1,"A",""}},
["3076108724_2894156131"]={{"c2c4",1,"A",""}},
["3207812307_1619173095"]={{"d5b6",1,"A",""}},
["1738440059_2920834307"]={{"d2d4",1,"N",""}},
["2051461298_2856899546"]={{"d7d5",1,"N",""}},
["1601266952_165396704"]={{"e4e5",1,"N",""}},
["1556166185_981552715"]={{"c8f5",1,"N",""}},
["1825588699_3909741102"]={{"g1f3",1,"N",""}},
["4195712532_4012722975"]={{"e7e6",1,"N",""}},
["3571370753_3127072286"]={{"f1e2",1,"N",""}},
["497917996_2628185080"]={{"f8e7",1,"N",""}},
["1621277435_3360022949"]={{"d7d5",10,"A,D,P,N,Petrosian,Fischer,Kasparov,Karpov,Carlsen,Capablanca",""},{"g8f6",19,"A,D,P,N,G,Tal,Fischer,Kasparov,Karpov,Carlsen,Morphy",""},{"f7f5",2,"A,D,Fischer",""}},
["1167396673_1809248927"]={{"c2c4",7,"A,D,P,N,Petrosian,Fischer,Kasparov,Karpov,Capablanca",""},{"c1f4",1,"P,Carlsen",""},{"g1f3",1,"P,Capablanca",""},{"b1c3",1,"A",""}},
["1308617254_2815769883"]={{"e7e6",3,"A,P,N,Fischer,Karpov,Capablanca",""},{"d5c4",1,"N",""},{"c7c6",3,"A,D,N,Petrosian,Kasparov",""}},
["1664376627_4070252570"]={{"b1c3",3,"A,P,N,Fischer,Karpov,Capablanca",""}},
["3072139525_1955372027"]={{"g8f6",2,"P,N,Fischer,Karpov,Capablanca",""},{"c7c5",1,"A",""}},
["1128643821_1876211361"]={{"c1g5",1,"N,Fischer,Capablanca",""},{"c4d5",1,"P,Karpov,Capablanca",""}},
["70539312_1769073289"]={{"f8e7",1,"N,Fischer,Capablanca",""}},
["1843800864_3100480321"]={{"e2e3",1,"N,Fischer,Capablanca",""}},
["3522363818_2298818665"]={{"e8g8",1,"N,Fischer,Capablanca",""}},
["1639805275_1029219472"]={{"g1f3",1,"N,Fischer,Capablanca",""}},
["4151855764_997983649"]={{"h7h6",1,"N,Fischer,Capablanca",""}},
["3017212543_545373651"]={{"g5h4",1,"N,Fischer,Capablanca",""}},
["2503832223_1455385128"]={{"b7b6",1,"N,Fischer,Capablanca",""}},
["1273882536_336271524"]={{"c4d5",1,"N,Fischer,Capablanca",""}},
["1966216710_3383456287"]={{"f6d5",1,"N,Fischer,Capablanca",""}},
["2269257780_2883384150"]={{"h4e7",1,"N,Fischer,Capablanca",""}},
["313663670_2185082724"]={{"d8e7",1,"N,Fischer,Capablanca",""}},
["3028676344_570925301"]={{"c3d5",1,"N,Fischer,Capablanca",""}},
["724582655_1188666472"]={{"e6d5",1,"N,Fischer,Capablanca",""}},
["2107264323_2994002970"]={{"e6d5",1,"P,Karpov,Capablanca",""}},
["2878496521_3994216752"]={{"c1g5",1,"P,Karpov,Capablanca",""}},
["3974347732_3904353560"]={{"f8e7",1,"P,Karpov,Capablanca",""}},
["2234632388_957074640"]={{"e2e3",1,"P,Karpov,Capablanca",""}},
["958718542_147025912"]={{"e8g8",1,"P,Karpov,Capablanca",""}},
["2305462975_3164535553"]={{"f1d3",1,"P,Karpov,Capablanca",""}},
["1468284450_3628258882"]={{"b8d7",1,"P,Karpov,Capablanca",""}},
["4147063749_1487396654"]={{"d1c2",1,"P,Karpov,Capablanca",""}},
["1145819791_4250901954"]={{"f8e8",1,"P,Karpov,Capablanca",""}},
["3646788113_149910622"]={{"c4d5",1,"A",""}},
["3884082111_3578732261"]={{"e6d5",1,"A",""}},
["831156725_2301176783"]={{"g1f3",1,"A",""}},
["2806991418_2400029438"]={{"b8c6",1,"A",""}},
["3894041467_3453498081"]={{"g2g3",1,"A",""}},
["3407642949_1035310911"]={{"g8f6",1,"A",""}},
["1061428397_653113957"]={{"f1g2",1,"A",""}},
["2470842476_2017239529"]={{"f8e7",1,"A",""}},
["4204028796_2843793441"]={{"e1g1",1,"A",""}},
["490465271_1499714997"]={{"e8g8",1,"A",""}},
["1192713741_906208422"]={{"g1f3",1,"N",""}},
["3520226754_807863703"]={{"g8f6",1,"N",""}},
["629864490_729753805"]={{"e2e3",1,"N",""}},
["2577388192_448236517"]={{"e7e6",1,"N",""}},
["3075762101_1341757156"]={{"f1c4",1,"N",""}},
["3416669371_2316963523"]={{"c7c5",1,"N",""}},
["2783350703_4135182694"]={{"e1g1",1,"N",""}},
["1112083236_110816498"]={{"a7a6",1,"N",""}},
["294905471_3336186609"]={{"d1e2",1,"N",""}},
["1460187493_1705119511"]={{"b7b5",1,"N",""}},
["1742594032_1482001857"]={{"c4b3",1,"N",""}},
["2070980779_2732199097"]={{"c8b7",1,"N",""}},
["1295364472_2554548821"]={{"f1d1",1,"N",""}},
["3919386614_656259751"]={{"b8d7",1,"N",""}},
["1228276241_2818094027"]={{"b1c3",1,"N",""}},
["2636086311_569313322"]={{"c5d4",1,"N",""}},
["199357964_2435710748"]={{"g1f3",3,"A,D,N,Petrosian,Kasparov",""}},
["2636434883_2533973549"]={{"g8f6",3,"A,D,N,Petrosian,Kasparov",""}},
["1769754667_2354148215"]={{"b1c3",3,"A,D,N,Petrosian,Kasparov",""}},
["3176476189_172411030"]={{"d5c4",1,"D,Petrosian",""},{"e7e6",2,"A,N,Kasparov",""}},
["3082656310_2609926443"]={{"a2a4",1,"D,Petrosian",""}},
["3389879283_3927382154"]={{"c8f5",1,"D,Petrosian",""}},
["4196139009_966769903"]={{"e2e3",1,"D,Petrosian",""}},
["1175005835_139927495"]={{"e7e6",1,"D,Petrosian",""}},
["1757585310_1561920198"]={{"f1c4",1,"D,Petrosian",""}},
["338740368_2566560481"]={{"f8b4",1,"D,Petrosian",""}},
["3223374257_4224066170"]={{"e1g1",1,"D,Petrosian",""}},
["663702842_186986478"]={{"e8g8",1,"D,Petrosian",""}},
["3567070473_1455064951"]={{"d1e2",1,"D,Petrosian",""}},
["2449898003_4123173521"]={{"b8d7",1,"D,Petrosian",""}},
["2476645128_1594414487"]={{"e2e3",1,"N,Kasparov",""},{"c1g5",1,"A,Kasparov",""}},
["797684098_1858107071"]={{"b8d7",1,"N,Kasparov",""}},
["2401281125_3995434963"]={{"f1d3",1,"N,Kasparov",""}},
["1372457208_2331595408"]={{"d5c4",1,"N,Kasparov",""}},
["1529265363_456117037"]={{"d3c4",1,"N,Kasparov",""}},
["1710787021_3974325773"]={{"b7b5",1,"N,Kasparov",""}},
["1429071704_3507807451"]={{"c4d3",1,"N,Kasparov",""}},
["1242876155_2993942206"]={{"a7a6",1,"N,Kasparov",""}},
["432940448_1915955389"]={{"e3e4",1,"N,Kasparov",""}},
["1822996143_902830513"]={{"c6c5",1,"N,Kasparov",""}},
["3572465621_1504545215"]={{"d5c4",1,"A,Kasparov",""}},
["3725052926_3363508226"]={{"e2e4",1,"A,Kasparov",""}},
["2344005878_3903036002"]={{"b7b5",1,"A,Kasparov",""}},
["3143884387_3579058356"]={{"e4e5",1,"A,Kasparov",""}},
["3100872002_3859715615"]={{"h7h6",1,"A,Kasparov",""}},
["4236035497_4260572781"]={{"g5h4",1,"A,Kasparov",""}},
["3667309897_2345531798"]={{"g7g5",1,"A,Kasparov",""}},
["3726609563_3725824253"]={{"f3g5",1,"A,Kasparov",""}},
["4005336713_4057767775"]={{"h6g5",1,"A,Kasparov",""}},
["69410211_2508096360"]={{"h4g5",1,"A,Kasparov",""}},
["3860550743_514830847"]={{"b8d7",1,"A,Kasparov",""}},
["2499421971_3541945599"]={{"c2c4",16,"A,D,P,N,G,Tal,Fischer,Kasparov,Karpov,Carlsen",""},{"c1f4",1,"P",""},{"c1g5",1,"A,Morphy",""},{"g1f3",1,"N",""}},
["2626732660_522060667"]={{"e7e6",6,"A,D,P,N,Fischer,Karpov,Carlsen",""},{"g7g6",6,"A,N,Fischer,Kasparov",""},{"c7c5",2,"A,G,Tal,Kasparov",""},{"d7d6",1,"N",""},{"e7e5",1,"A,G","Budapest Gambit"}},
["2992338785_1246764666"]={{"g2g3",1,"P,Karpov,Carlsen",""},{"b1c3",3,"A,N,Fischer,Karpov",""},{"g1f3",2,"D,P,Karpov,Carlsen",""}},
["2438835551_3124607908"]={{"d7d5",1,"P,Karpov,Carlsen",""}},
["3026852069_430876830"]={{"f1g2",1,"P,Karpov,Carlsen",""}},
["409474084_1199551250"]={{"f8e7",1,"P,Karpov,Carlsen",""}},
["1908041524_2529413850"]={{"g1f3",1,"P,Karpov,Carlsen",""}},
["3883883771_2431085547"]={{"e8g8",1,"P,Karpov,Carlsen",""}},
["1462840330_616234770"]={{"e1g1",1,"P,Karpov,Carlsen",""}},
["4089624643_1033621222"]={{"d5c4",1,"P,Karpov,Carlsen",""}},
["4180282472_2890749787"]={{"d1c2",1,"P,Karpov,Carlsen",""}},
["1246688546_162862519"]={{"a7a6",1,"P,Karpov,Carlsen",""}},
["429135993_3388330932"]={{"c2c4",1,"P,Karpov,Carlsen",""}},
["3843921247_2709360132"]={{"b7b5",1,"P,Karpov,Carlsen",""}},
["3586718666_2626292946"]={{"c4c2",1,"P,Karpov,Carlsen",""}},
["145124433_1621751335"]={{"c8b7",1,"P,Karpov,Carlsen",""}},
["1718749527_3427247515"]={{"f8b4",3,"A,N,Fischer,Karpov",""}},
["2992768118_2944081152"]={{"e2e3",1,"N,Fischer,Karpov",""},{"d1c2",1,"N,Karpov",""},{"a2a3",1,"A",""}},
["242691836_2662579752"]={{"e8g8",1,"N,Fischer,Karpov",""}},
["3191430669_720251601"]={{"f1d3",1,"N,Fischer,Karpov",""}},
["1624765072_1311901586"]={{"d7d5",1,"N,Fischer,Karpov",""}},
["1172326186_3986756776"]={{"g1f3",1,"N,Fischer,Karpov",""}},
["3542449381_3951408537"]={{"c7c5",1,"N,Fischer,Karpov",""}},
["3177566193_2548455996"]={{"e1g1",1,"N,Fischer,Karpov",""}},
["429284280_2395433928"]={{"b8c6",1,"N,Fischer,Karpov",""}},
["1455639289_3423785943"]={{"a2a3",1,"N,Fischer,Karpov",""}},
["545391177_2041141164"]={{"b4c3",1,"N,Fischer,Karpov",""}},
["1355822682_2507208631"]={{"b2c3",1,"N,Fischer,Karpov",""}},
["1069975193_229634931"]={{"d5c4",1,"N,Fischer,Karpov",""}},
["892220082_2625202894"]={{"d3c4",1,"N,Fischer,Karpov",""}},
["200279980_1807075310"]={{"d8c7",1,"N,Fischer,Karpov",""}},
["17235260_176381932"]={{"e8g8",1,"N,Karpov",""}},
["2974322125_3202272021"]={{"a2a3",1,"N,Karpov",""}},
["3339306365_191188846"]={{"b4c3",1,"N,Karpov",""}},
["3076256110_3887918965"]={{"c2c3",1,"N,Karpov",""}},
["2743642624_1876352484"]={{"b7b6",1,"N,Karpov",""}},
["2102935351_761442152"]={{"c1g5",1,"N,Karpov",""}},
["975821802_734524224"]={{"c8b7",1,"N,Karpov",""}},
["208454201_291417516"]={{"e2e3",1,"N,Karpov",""}},
["2960779443_546705028"]={{"d7d6",1,"N,Karpov",""}},
["1603166620_3825770498"]={{"f2f3",1,"N,Karpov",""}},
["3655137462_2676580787"]={{"b8d7",1,"N,Karpov",""}},
["3290647750_448829819"]={{"b4c3",1,"A",""}},
["3027335381_4128848224"]={{"b2c3",1,"A",""}},
["3681011734_1858485668"]={{"c7c5",1,"A",""}},
["3039263490_312857089"]={{"e2e3",1,"A",""}},
["154292616_594374953"]={{"b8c6",1,"A",""}},
["1181171913_1639500086"]={{"f1d3",1,"A",""}},
["2559175764_90498165"]={{"e8g8",1,"A",""}},
["684170405_2973331596"]={{"g1e2",1,"A",""}},
["3945197515_3979149348"]={{"b7b6",1,"A",""}},
["905345788_2946069160"]={{"e3e4",1,"A",""}},
["1083238899_3900326820"]={{"f6e8",1,"A",""}},
["614354094_1282719563"]={{"b7b6",1,"P,Karpov,Carlsen",""},{"f8b4",1,"D",""}},
["4199471513_247516615"]={{"g2g3",1,"P,Karpov,Carlsen",""}},
["3645375399_4272777241"]={{"c8b7",1,"P,Karpov,Carlsen",""}},
["4010613364_3291756277"]={{"f1g2",1,"P,Karpov,Carlsen",""}},
["1125062325_2598710649"]={{"f8e7",1,"P,Karpov,Carlsen",""}},
["719152549_1264145585"]={{"e1g1",1,"P,Karpov,Carlsen",""}},
["3446858030_3149551909"]={{"e8g8",1,"P,Karpov,Carlsen",""}},
["1046511901_3861246396"]={{"b1c3",1,"P,Karpov,Carlsen",""}},
["3930717995_1613908573"]={{"f6e4",1,"P,Karpov,Carlsen",""}},
["3666345467_2183750535"]={{"d1c2",1,"P,Karpov,Carlsen",""}},
["1776485553_668017003"]={{"e4c3",1,"P,Karpov,Carlsen",""}},
["1241572103_2590322391"]={{"c2c3",1,"P,Karpov,Carlsen",""}},
["716171560_651878221"]={{"c7c5",1,"P,Karpov,Carlsen",""}},
["4035854735_793249744"]={{"c1d2",1,"D",""}},
["2565967731_2330510460"]={{"d8e7",1,"D",""}},
["2321406402_500543344"]={{"g2g3",1,"D",""}},
["2841314300_3988261550"]={{"b8c6",1,"D",""}},
["3859681981_2943201969"]={{"f1g2",1,"D",""}},
["1242308220_4055673149"]={{"b4d2",1,"D",""}},
["1465736246_1739041083"]={{"b1d2",1,"D",""}},
["2562684592_3141598468"]={{"d7d6",1,"D",""}},
["2001272735_2145276802"]={{"e1g1",1,"D",""}},
["2431089428_2403163670"]={{"e8g8",1,"D",""}},
["3629946841_508937162"]={{"b1c3",5,"A,N,Fischer,Kasparov",""},{"g2g3",1,"N",""}},
["209054191_2554492971"]={{"f8g7",3,"A,Fischer,Kasparov",""},{"d7d5",2,"A,N,Fischer,Kasparov",""}},
["4098917676_2052824470"]={{"e2e4",3,"A,Fischer,Kasparov",""}},
["2715942436_1518540790"]={{"d7d6",3,"A,Fischer,Kasparov",""}},
["1310095115_2652748144"]={{"g1f3",1,"A,Fischer,Kasparov",""},{"f2f3",1,"A,Kasparov",""},{"f2f4",1,"A",""}},
["3637726404_2553878593"]={{"e8g8",1,"A,Fischer,Kasparov",""}},
["1755135029_744787128"]={{"f1e2",1,"A,Fischer,Kasparov",""}},
["2716751640_178336094"]={{"e7e5",1,"A,Fischer,Kasparov",""}},
["1221921740_3694337114"]={{"e1g1",1,"A,Fischer,Kasparov",""}},
["3961954181_3306302894"]={{"b8c6",1,"A,Fischer,Kasparov",""}},
["2742259396_2278004145"]={{"d4d5",1,"A,Fischer,Kasparov",""}},
["4252540444_970342753"]={{"c6e7",1,"A,Fischer,Kasparov",""}},
["3509552105_184867648"]={{"f3e1",1,"A,Fischer,Kasparov",""}},
["2849442177_1409725362"]={{"f6d7",1,"A,Fischer,Kasparov",""}},
["3956548677_2227883659"]={{"c1e3",1,"A,Fischer,Kasparov",""}},
["216847963_1389909064"]={{"f7f5",1,"A,Fischer,Kasparov",""}},
["3359960609_3852236993"]={{"e8g8",1,"A,Kasparov",""}},
["2013961936_1371663416"]={{"c1e3",1,"A,Kasparov",""}},
["2670881998_2278782715"]={{"e7e5",1,"A,Kasparov",""}},
["1980313626_1363237887"]={{"g1e2",1,"A,Kasparov",""}},
["3051897716_223685463"]={{"c7c6",1,"A,Kasparov",""}},
["4093009758_1001253200"]={{"d1d2",1,"A,Kasparov",""}},
["458468544_3082350341"]={{"b8d7",1,"A,Kasparov",""}},
["3153639719_928900713"]={{"e1c1",1,"A,Kasparov",""}},
["4216999399_3996673556"]={{"f8g7",1,"N",""}},
["58663204_203522985"]={{"f1g2",1,"N",""}},
["2944216549_1391499301"]={{"e8g8",1,"N",""}},
["523459860_3870100700"]={{"b1c3",1,"N",""}},
["3407487778_1622849341"]={{"d7d6",1,"N",""}},
["619555341_2753829307"]={{"g1f3",1,"N",""}},
["2989003202_2717956234"]={{"b8d7",1,"N",""}},
["310608933_585478630"]={{"e1g1",1,"N",""}},
["3060797548_1002733586"]={{"e7e5",1,"N",""}},
["1598770360_3981880598"]={{"e2e4",1,"N",""}},
["184170416_3448645494"]={{"c7c6",1,"N",""}},
["1290021786_4218873201"]={{"h2h3",1,"N",""}},
["2226359707_1427272827"]={{"d8b6",1,"N",""}},
["1532602357_2604741862"]={{"e8g8",1,"A",""}},
["3944208132_790405151"]={{"g1f3",1,"A",""}},
["2110975179_691536174"]={{"c7c5",1,"A",""}},
["328359903_1432088203"]={{"d4d5",1,"A",""}},
["1301892871_3947510363"]={{"e7e6",1,"A",""}},
["1666382354_3187943258"]={{"f1d3",1,"A",""}},
["3183236751_3671591449"]={{"e6d5",1,"A",""}},
["1806976197_2260614963"]={{"c4d5",1,"A",""}},
["1433122155_1528714632"]={{"b7b5",1,"A",""}},
["692214869_1003580177"]={{"c4d5",1,"A,Fischer,Kasparov",""},{"g1f3",1,"N,Kasparov",""}},
["396209659_3866165674"]={{"f6d5",1,"A,Fischer,Kasparov",""}},
["3857554377_2215018723"]={{"e2e4",1,"A,Fischer,Kasparov",""}},
["2958876865_2766015107"]={{"d5c3",1,"A,Fischer,Kasparov",""}},
["1154575533_1104935407"]={{"b2c3",1,"A,Fischer,Kasparov",""}},
["1606126895_3989913120"]={{"f8g7",1,"A,Fischer,Kasparov",""}},
["2812207596_264821661"]={{"g1f3",1,"A,Fischer,Kasparov",""}},
["828103203_166492844"]={{"c7c5",1,"A,Fischer,Kasparov",""}},
["1595631927_1972344073"]={{"c1e3",1,"A,Fischer,Kasparov",""}},
["3089341225_2744979402"]={{"d8a5",1,"A,Fischer,Kasparov",""}},
["461363196_3515138236"]={{"d1d2",1,"A,Fischer,Kasparov",""}},
["4091159650_1569834729"]={{"e8g8",1,"A,Fischer,Kasparov",""}},
["1133794451_3922481680"]={{"f1c4",1,"A,Fischer,Kasparov",""}},
["511776032_3095686514"]={{"b8c6",1,"A,Fischer,Kasparov",""}},
["3213322138_1039518240"]={{"f8g7",1,"N,Kasparov",""}},
["1201802073_3756797853"]={{"d1b3",1,"N,Kasparov",""}},
["2523200420_723491500"]={{"d5c4",1,"N,Kasparov",""}},
["2626441103_3133735697"]={{"b3c4",1,"N,Kasparov",""}},
["44550942_2202708348"]={{"e8g8",1,"N,Kasparov",""}},
["3001662447_924269957"]={{"e2e4",1,"N,Kasparov",""}},
["3881353447_399488997"]={{"c8g4",1,"N,Kasparov",""}},
["1705872416_1360339124"]={{"c1e3",1,"N,Kasparov",""}},
["2190835262_2265430647"]={{"f6d7",1,"N,Kasparov",""}},
["3231077370_1472972622"]={{"c4b3",1,"N,Kasparov",""}},
["2136657366_4209232486"]={{"d7b6",1,"N,Kasparov",""}},
["4073746784_1669197022"]={{"d4d5",2,"A,G,Tal,Kasparov",""}},
["2900058552_3714856974"]={{"e7e6",1,"A,Tal,Kasparov",""},{"b7b5",1,"A,G,Tal","Benko Gambit"}},
["2182141101_2283939087"]={{"b1c3",1,"A,Tal,Kasparov",""}},
["1446619803_238395118"]={{"e6d5",1,"A,Tal,Kasparov",""}},
["2150742225_1381215172"]={{"c4d5",1,"A,Tal,Kasparov",""}},
["3203287423_2415116671"]={{"d7d6",1,"A,Tal,Kasparov",""}},
["1360642128_1265463289"]={{"e2e4",1,"A,Tal,Kasparov",""}},
["78166872_1807082905"]={{"g7g6",1,"A,Tal,Kasparov",""}},
["1080356597_1795040552"]={{"g1f3",1,"A,Tal,Kasparov",""}},
["3600930106_1826259993"]={{"f8g7",1,"A,Tal,Kasparov",""}},
["780450297_2395169188"]={{"f1e2",1,"A,Tal,Kasparov",""}},
["3891778260_2819021890"]={{"e8g8",1,"A,Tal,Kasparov",""}},
["1471783461_475744443"]={{"e1g1",1,"A,Tal,Kasparov",""}},
["4081727084_91912527"]={{"f8e8",1,"A,Tal,Kasparov",""}},
["2618167085_3768302296"]={{"c4b5",1,"A,G,Tal","Benko Gambit"}},
["2852313722_3639720284"]={{"a7a6",1,"A,G,Tal","Benko Gambit"}},
["4191696673_414285663"]={{"b5a6",1,"A,G,Tal","Benko Gambit"}},
["4086315888_1798725871"]={{"c8a6",1,"A,G,Tal","Benko Gambit"}},
["1971121223_4135288733"]={{"b1c3",1,"A,G,Tal","Benko Gambit"}},
["2706739825_1886176380"]={{"d7d6",1,"A,G,Tal","Benko Gambit"}},
["1319246686_3035785978"]={{"e2e4",1,"A,G,Tal","Benko Gambit"}},
["454254678_2485837978"]={{"a6f1",1,"A,G,Tal","Benko Gambit"}},
["2259640661_976975607"]={{"e1f1",1,"A,G,Tal","Benko Gambit"}},
["3193139259_3671816753"]={{"g7g6",1,"A,G,Tal","Benko Gambit"}},
["4204733846_3683695232"]={{"g2g3",1,"A,G,Tal","Benko Gambit"}},
["3650748328_738008926"]={{"f8g7",1,"A,G,Tal","Benko Gambit"}},
["566006635_3387226851"]={{"f1g2",1,"A,G,Tal","Benko Gambit"}},
["2002712443_2676602819"]={{"e8g8",1,"A,G,Tal","Benko Gambit"}},
["1936149339_3682643453"]={{"b1c3",1,"N",""}},
["2806920557_1570182684"]={{"b8d7",1,"N",""}},
["132456586_3715243888"]={{"e2e4",1,"N",""}},
["1381260162_4255814928"]={{"e7e5",1,"N",""}},
["3144615766_725137428"]={{"g1f3",1,"N",""}},
["766131353_756816165"]={{"f8e7",1,"N",""}},
["1148735369_4238369005"]={{"f1e2",1,"N",""}},
["2366317732_3664108811"]={{"e8g8",1,"N",""}},
["1027953749_1849182706"]={{"e1g1",1,"N",""}},
["2578890780_1998157830"]={{"c7c6",1,"N",""}},
["2206587602_590303517"]={{"g2g3",2,"A,D,Fischer",""}},
["2692940012_3544380611"]={{"g8f6",2,"A,D,Fischer",""}},
["1423678724_3357202841"]={{"f1g2",2,"A,D,Fischer",""}},
["4175008197_2529935893"]={{"g7g6",1,"A,Fischer",""},{"e7e6",1,"D",""}},
["3155543144_2541748900"]={{"g1f3",1,"A,Fischer",""}},
["718340007_2443486101"]={{"f8g7",1,"A,Fischer",""}},
["3539309412_1941784104"]={{"e1g1",1,"A,Fischer",""}},
["895096815_2203995068"]={{"e8g8",1,"A,Fischer",""}},
["3326638044_3737248549"]={{"c2c4",1,"A,Fischer",""}},
["3458372283_314715297"]={{"d7d6",1,"A,Fischer",""}},
["567614356_3596386855"]={{"b1c3",1,"A,Fischer",""}},
["4126959010_1347107270"]={{"d8e8",1,"A,Fischer",""}},
["3591513296_3280330516"]={{"g1f3",1,"D",""}},
["1087840031_3315695141"]={{"f8e7",1,"D",""}},
["688221199_337446893"]={{"e1g1",1,"D",""}},
["3467307140_3841854073"]={{"e8g8",1,"D",""}},
["1035503799_3110183648"]={{"c2c4",1,"D",""}},
["902983120_1969384804"]={{"d7d5",1,"D",""}},
["283498602_3606150750"]={{"b1c3",1,"D",""}},
["3301746268_1357301183"]={{"c7c6",1,"D",""}},
["2194848374_1713244088"]={{"d1c2",1,"D",""}},
["834028348_3286648148"]={{"d8e8",1,"D",""}},
["2360198844_3140603041"]={{"g8f6",1,"P,Carlsen",""}},
["2029345620_2691293691"]={{"e2e3",1,"P,Carlsen",""}},
["3303043550_2443264723"]={{"c7c5",1,"P,Carlsen",""}},
["2862662346_3988958582"]={{"c2c3",1,"P,Carlsen",""}},
["834971824_1049469433"]={{"b8c6",1,"P,Carlsen",""}},
["2123479537_2086148582"]={{"b1d2",1,"P,Carlsen",""}},
["2779623229_420144152"]={{"e7e6",1,"P,Carlsen",""}},
["2338724392_1279588633"]={{"g1f3",1,"P,Carlsen",""}},
["497230311_1247828008"]={{"f8d6",2,"P,Carlsen",""}},
["1953722585_1466163277"]={{"f4g3",2,"P,Carlsen",""}},
["1742022016_2949497458"]={{"e8g8",2,"P,Carlsen",""}},
["3617281393_462444171"]={{"f1d3",2,"P,Carlsen",""}},
["158726636_2135718856"]={{"d8c7",1,"P,Carlsen",""}},
["1573056238_66777793"]={{"e7e6",1,"P",""}},
["1929993211_1454698432"]={{"e2e3",1,"P",""}},
["3474747761_1736199400"]={{"c7c5",1,"P",""}},
["2707210853_455058253"]={{"c2c3",1,"P",""}},
["976791583_3360731074"]={{"b8c6",1,"P",""}},
["1970125150_2323978205"]={{"g1f3",1,"P",""}},
["3819471505_2359408364"]={{"d7d5",1,"P",""}},
["3332323115_791848406"]={{"b1d2",1,"P",""}},
["3549152206_3585642711"]={{"f6e4",1,"A,Morphy",""}},
["3812999454_933476621"]={{"g5f4",1,"A,Morphy",""}},
["4056821427_3071460191"]={{"d7d5",1,"A,Morphy",""}},
["3573127945_344051813"]={{"e2e3",1,"A,Morphy",""}},
["1760342403_625570637"]={{"c7c5",1,"A,Morphy",""}},
["111936151_1495964904"]={{"f1d3",1,"A,Morphy",""}},
["3628248586_1039577515"]={{"b8c6",1,"A,Morphy",""}},
["2534915915_2133002676"]={{"c2c3",1,"A,Morphy",""}},
["208917809_2892760379"]={{"d8b6",1,"A,Morphy",""}},
["1943064277_725688784"]={{"d1c2",1,"A,Morphy",""}},
["3233036191_2394514236"]={{"c8d7",1,"A,Morphy",""}},
["3545248910_1844597678"]={{"g8f6",1,"P,Capablanca",""}},
["654879078_1990885108"]={{"e2e3",1,"P,Capablanca",""}},
["2602402796_1197661660"]={{"e7e6",1,"P,Capablanca",""}},
["3050714873_304922845"]={{"f1d3",1,"P,Capablanca",""}},
["1798871652_1995500958"]={{"c7c5",1,"P,Capablanca",""}},
["91761008_177406523"]={{"c2c3",1,"P,Capablanca",""}},
["2652652298_3655077556"]={{"b8c6",1,"P,Capablanca",""}},
["3511243339_2601105067"]={{"b1d2",1,"P,Capablanca",""}},
["175457415_4267395925"]={{"f8d6",1,"P,Capablanca",""}},
["1671763385_3814257456"]={{"e1g1",1,"P,Capablanca",""}},
["2215285042_331087524"]={{"e8g8",1,"P,Capablanca",""}},
["1998123265_1311004221"]={{"d4c5",1,"P,Capablanca",""}},
["438085820_1852213273"]={{"d6c5",1,"P,Capablanca",""}},
["3615004527_2000134405"]={{"b2b4",1,"P,Capablanca",""}},
["1340480131_443656152"]={{"c5d6",1,"P,Capablanca",""}},
["37690588_3577310670"]={{"e7e6",1,"N",""}},
["754231753_2155311311"]={{"c1g5",1,"N",""}},
["1803898132_2261920999"]={{"h7h6",1,"N",""}},
["791283199_2637141141"]={{"g5h4",1,"N",""}},
["163607839_3943777134"]={{"d7d5",1,"N",""}},
["754434213_1216499796"]={{"e2e3",1,"N",""}},
["2430790191_2034955132"]={{"f8e7",1,"N",""}},
["4180711743_2834729652"]={{"b1d2",1,"N",""}},
["571248627_3450107722"]={{"e8g8",1,"N",""}},
["2453864194_2046419891"]={{"f1d3",1,"N",""}},
["1286362015_489017072"]={{"b7b6",1,"N",""}},
["2445046135_3988867454"]={{"g8f6",1,"A",""}},
["1709501599_4137247780"]={{"c1g5",1,"A",""}},
["580192322_4030478348"]={{"b8d7",1,"A",""}},
["2185108901_1893282144"]={{"f2f3",1,"A",""}},
["74220687_190378193"]={{"c7c6",1,"A",""}},
["1114806437_1033908950"]={{"e2e4",1,"A",""}},
["398713773_494450870"]={{"d5e4",1,"A",""}},
["6143341_1241027637"]={{"f3e4",1,"A",""}},
["4099436182_3369113651"]={{"h7h6",1,"A",""}},
["2968987261_3542949953"]={{"g5h4",1,"A",""}},
["2518505117_2769549242"]={{"g7g5",1,"A",""}},
["1974181536_3381407359"]={{"d4e5",1,"A,G","Budapest Gambit"}},
["2918822772_3916999007"]={{"f6g4",1,"A,G","Budapest Gambit"}},
["848421164_3627591862"]={{"c1f4",1,"A,G","Budapest Gambit"}},
["4222167249_148870792"]={{"b8c6",1,"A,G","Budapest Gambit"}},
["3036428688_1242181271"]={{"g1f3",1,"A,G","Budapest Gambit"}},
["574161503_1278119846"]={{"f8b4",1,"A,G","Budapest Gambit"}},
["4129886078_789722941"]={{"b1d2",1,"A,G","Budapest Gambit"}},
["756357554_1245760195"]={{"d8e7",1,"A,G","Budapest Gambit"}},
["1069108995_3715998159"]={{"e2e3",1,"A,G","Budapest Gambit"}},
["2209113481_3971285735"]={{"g4e5",1,"A,G","Budapest Gambit"}},
["1964044885_1480952"]={{"e7e5",2,"P,N,Carlsen",""},{"c7c5",1,"N,Karpov",""}},
["2620108417_3599021564"]={{"b1c3",2,"P,N,Carlsen",""}},
["1208144055_1351814685"]={{"g8f6",1,"N,Carlsen",""},{"b8c6",1,"P",""}},
["3160034655_1271604039"]={{"g1f3",1,"N,Carlsen",""}},
["715093648_1307542134"]={{"b8c6",1,"N,Carlsen",""}},
["1707763665_255474281"]={{"g2g3",1,"N,Carlsen",""}},
["1187823087_4283932599"]={{"d7d5",1,"N,Carlsen",""}},
["1677396053_1556384909"]={{"c4d5",1,"N,Carlsen",""}},
["1562704379_2170873398"]={{"f6d5",1,"N,Carlsen",""}},
["2941571017_3809699711"]={{"f1g2",1,"N,Carlsen",""}},
["56017672_3183639795"]={{"d5b6",1,"N,Carlsen",""}},
["3822994154_1541534283"]={{"e1g1",1,"N,Carlsen",""}},
["74565217_2869100511"]={{"f8e7",1,"N,Carlsen",""}},
["1839445361_2059306519"]={{"a2a3",1,"N,Carlsen",""}},
["467860929_3473212012"]={{"e8g8",1,"N,Carlsen",""}},
["3908083186_2459609845"]={{"b2b4",1,"N,Carlsen",""}},
["1886261278_4292652072"]={{"f7f5",1,"N,Carlsen",""}},
["458244417_2088073053"]={{"g1f3",1,"N,Karpov",""}},
["2375383694_2052183660"]={{"g8f6",1,"N,Karpov",""}},
["2043537254_1628044086"]={{"b1c3",1,"N,Karpov",""}},
["2917439824_3877519575"]={{"b8c6",1,"N,Karpov",""}},
["3803285521_2781608136"]={{"g2g3",1,"N,Karpov",""}},
["3250016815_1436966166"]={{"g7g6",1,"N,Karpov",""}},
["2239432578_1424858535"]={{"f1g2",1,"N,Karpov",""}},
["695798595_171738667"]={{"f8g7",1,"N,Karpov",""}},
["3512493952_3894764438"]={{"e1g1",1,"N,Karpov",""}},
["921953035_415657474"]={{"e8g8",1,"N,Karpov",""}},
["3319890744_1163511451"]={{"d2d4",1,"N,Karpov",""}},
["3627626225_1091137602"]={{"c5d4",1,"N,Karpov",""}},
["3347914520_3920333007"]={{"f3d4",1,"N,Karpov",""}},
["794325996_93949118"]={{"c6d4",1,"N,Karpov",""}},
["863903520_3822488269"]={{"d1d4",1,"N,Karpov",""}},
["3578013690_1725082567"]={{"d7d6",1,"N,Karpov",""}},
["984854229_2722891073"]={{"c1g5",1,"N,Karpov",""}},
["2109884936_2766756201"]={{"c8e6",1,"N,Karpov",""}},
["123191798_306624002"]={{"g2g3",1,"P",""}},
["609295304_3794473948"]={{"g7g6",1,"P",""}},
["1620921957_3814773613"]={{"f1g2",1,"P",""}},
["3432989348_3182545121"]={{"f8g7",1,"P",""}},
["884616807_1604857180"]={{"d2d3",1,"P",""}},
["1274245267_2579582467"]={{"d7d6",1,"P",""}},
["2751789500_1566564485"]={{"e2e4",1,"P",""}},
["4055204532_2106026725"]={{"g8e7",1,"P",""}},
["2219256779_1190203860"]={{"g1e2",1,"P",""}},
["1202084005_451240316"]={{"e8g8",1,"P",""}},
["4159187028_2931357061"]={{"e1g1",1,"P",""}},
["3955174653_3392271949"]={{"d7d5",2,"P,N,Fischer,Carlsen,Capablanca",""}},
["3465058631_1772283255"]={{"c2c4",1,"N,Carlsen",""},{"g2g3",1,"P,Fischer,Capablanca",""}},
["3336731680_2778802931"]={{"e7e6",1,"N,Carlsen",""}},
["3895052597_4042209266"]={{"g2g3",1,"N,Carlsen",""}},
["3408859915_8557100"]={{"g8f6",1,"N,Carlsen",""}},
["1064799971_467320694"]={{"f1g2",1,"N,Carlsen",""}},
["2473951778_1158391034"]={{"f8e7",1,"N,Carlsen",""}},
["4205310258_2495077682"]={{"e1g1",1,"N,Carlsen",""}},
["487093689_1683280038"]={{"e8g8",1,"N,Carlsen",""}},
["3994686858_969635903"]={{"b2b3",1,"N,Carlsen",""}},
["2616678495_1869382657"]={{"c7c5",1,"N,Carlsen",""}},
["4122471243_319777700"]={{"c1b2",1,"N,Carlsen",""}},
["774596418_446939715"]={{"b8c6",1,"N,Carlsen",""}},
["3985523577_2580496553"]={{"g8f6",1,"P,Fischer,Capablanca",""}},
["433512081_2190962163"]={{"f1g2",1,"P,Fischer,Capablanca",""}},
["3050623568_3695605375"]={{"c7c6",1,"P,Fischer,Capablanca",""}},
["4090154618_3938366584"]={{"e1g1",1,"P,Fischer,Capablanca",""}},
["342182641_442350060"]={{"c8g4",1,"P,Fischer,Capablanca",""}},
["2526021174_1552363197"]={{"d2d3",1,"P,Fischer,Capablanca",""}},
["3923335362_2599308770"]={{"b8d7",1,"P,Fischer,Capablanca",""}},
["1232227621_436946062"]={{"b1d2",1,"P,Fischer,Capablanca",""}},
["2454608873_2136586608"]={{"e7e5",1,"P,Fischer,Capablanca",""}},
["2071267133_2848691316"]={{"e2e4",1,"P,Fischer,Capablanca",""}},
["1748355020_3377060586"]={{"d7d5",1,"A",""}},
["1292006006_1792723408"]={{"g1f3",1,"A",""}},
["3687270841_1828612321"]={{"g8f6",1,"A",""}},
["799003729_2007385531"]={{"e2e3",1,"A",""}},
["2475359963_1181673107"]={{"g7g6",1,"A",""}},
["3611732854_1193616930"]={{"f1e2",1,"A",""}},
["506839131_1642109892"]={{"f8g7",1,"A",""}},
["3859852440_2214166137"]={{"e1g1",1,"A",""}},
["29304851_1931113453"]={{"e8g8",1,"A",""}},
["4071442464_780524404"]={{"d2d3",1,"A",""}},
["2380535508_3907827755"]={{"c7c5",1,"A",""}},
["144136935_2595400514"]={{"e7e5",1,"N",""}},
["3786147379_1277199942"]={{"c1b2",1,"N",""}},
["976259642_1166815137"]={{"b8c6",1,"N",""}},
["1969593211_123312062"]={{"e2e3",1,"N",""}},
["3379606001_915485846"]={{"d7d5",1,"N",""}},
["3964077131_2499946412"]={{"f1b5",1,"N",""}},
["2645593138_182963977"]={{"f8d6",1,"N",""}},
["4099988748_400848748"]={{"f2f4",1,"N",""}},
["3777957362_314112762"]={{"d8h4",1,"N",""}},
["623003121_3725997279"]={{"g2g3",1,"N",""}},
["103063503_779849985"]={{"h4e7",1,"N",""}},
["1279738864_588983404"]={{"g1f3",1,"N",""}},
["3665983551_624921949"]={{"c8g4",1,"N",""}},
}

local BOOKNAMES = {
list={"Vienna Game: Falkbeer Variation","Benko Gambit","Scotch Gambit","Modern Defence","Sicilian Defence: Alapin Variation","Queen's Gambit Declined: Orthodox Defence","Caro-Kann: Classical, Bronstein-Larsen","Italian Game: Two Knights, Fried Liver","Caro-Kann Defence: Two Knights Attack","Sicilian Defence: Moscow Variation","Reti Opening: Reti Gambit","Petrov's Defence: Classical Attack","Centre Game","Italian Game: Evans Gambit","Caro-Kann: Martian Gambit, Qh5+ trap","Scandinavian Defence: Modern Variation","French Defence: Tarrasch Variation","London System","Sicilian: Grand Prix Attack","Vienna Gambit","Ruy Lopez: Exchange Variation","Sicilian: Najdorf, Opocensky","Bishop's Opening","Caro-Kann Defence: Panov-Botvinnik Attack","Queen's Indian Defence","Semi-Slav Defence: Botvinnik Variation","Sicilian Defence: Accelerated Dragon","Pirc Defence: 150 Attack","Ruy Lopez: Marshall Attack","Philidor Defence: Hanham Variation","Scandinavian Defence: Main Line","Queen's Gambit Declined: Tarrasch Defence","French Defence: Exchange Variation","Sicilian: Dragon, Yugoslav Attack","Sicilian Defence: Sveshnikov Variation","Falkbeer Counter Gambit","Queen's Gambit Accepted: Classical","Italian Game: Two Knights, Traxler-line","Caro-Kann: Alien Gambit declined with ...e6","Sicilian Defence: Smith-Morra Gambit","English Opening: Four Knights","Caro-Kann Defence: Exchange Variation","French: Winawer, Poisoned Pawn","Ruy Lopez: Closed","French Defence: Classical Variation","Caro-Kann Defence: Advance Variation","Colle System","Ruy Lopez: Closed, Chigorin","Ruy Lopez: Berlin, Rio de Janeiro","French Defence: Advance Variation","Caro-Kann Defence: Classical Variation","King's Gambit Accepted","Caro-Kann: Martian Gambit, Ne6 sacrifice","Catalan Opening: Open Defence","Four Knights Game: Scotch Variation","Sicilian Defence: Kan Variation","Ruy Lopez: Schliemann Defence","Nimzo-Indian Defence: Rubinstein System","French Defence","Nimzo-Larsen Attack","Caro-Kann Defence: Fantasy Variation","Slav Defence: Czech Variation","Ruy Lopez: Open","Reti Opening","Italian Game: Two Knights Defence","Italian Game: Two Knights, Max Lange","Ruy Lopez: Morphy Defence","Four Knights Game: Spanish Variation","Nimzo-Indian Defence: Samisch Variation","Semi-Slav Defence: Meran Variation","Alekhine's Defence: Modern Variation","English Opening: King's English","Trompowsky Attack","Sicilian Defence: Closed","Queen's Gambit Accepted","Scotch Game: Mieses Variation","Sicilian: Accelerated Dragon, Maroczy Bind","Caro-Kann: Alien Gambit, 7...Kg8","Richter-Veresov Attack","Ruy Lopez: Breyer Variation","Bird Opening","Gruenfeld Defence: Exchange Variation","Sicilian Defence: Scheveningen Variation","Nimzowitsch Defence","Caro-Kann: Martian Gambit declined with ...e6","Nimzo-Indian Defence: Classical Variation","Gruenfeld Defence: Russian System","Sicilian: Richter-Rauzer","Ruy Lopez: Classical Defence","Sicilian Defence: Taimanov Variation","Ruy Lopez: Steinitz Defence","Torre Attack","Scotch Game: Classical Variation","English Opening: Reversed Sicilian","Sicilian: Najdorf, Poisoned Pawn setup","King's Gambit: Muzio Gambit","King's Pawn Game","Queen's Gambit Declined: Exchange Variation","Sicilian: Najdorf, English Attack","Petrov's Defence: Cochrane Gambit","Budapest Gambit","Four Knights Game","Italian Game","Queen's Gambit Declined","Danish Gambit","Pirc Defence: Classical Variation","King's Indian Defence: Fianchetto Variation","Sicilian Defence: Najdorf Variation","Vienna Game","Pirc Defence","Caro-Kann: Advance, Short Variation","Sicilian Defence: Open","Indian Defence","Bogo-Indian Defence","King's Gambit: Kieseritzky Gambit","King's Gambit","Caro-Kann: Alien Gambit, Nxf7 sacrifice","French Defence: Winawer Variation","Caro-Kann Defence: Karpov Variation","King's Gambit Declined: Classical","Caro-Kann Defence","Sicilian Defence: Dragon Variation","King's Indian Defence: Classical Variation","Italian Game: Giuoco Pianissimo","King's Indian Defence","Alekhine's Defence","Dutch Defence: Stonewall Variation","English Opening: Symmetrical Variation","King's Indian Defence: Four Pawns Attack","Sicilian Defence: Nimzowitsch-Rossolimo Attack","Ruy Lopez: Berlin, Anti-Berlin","Benoni Defence: Modern Variation","Petrov's Defence","Ruy Lopez: Berlin Defence","Pirc Defence: Austrian Attack","Old Indian Defence","Slav Defence","Catalan Opening","Ponziani Opening","Dutch Defence","King's Indian Attack","Sicilian Defence","Gruenfeld Defence","King's Indian Defence: Saemisch Variation","Scotch Game","Dutch Defence: Leningrad Variation","English Opening","Queen's Gambit","King's Knight Opening","Ruy Lopez","Scandinavian Defence","Nimzo-Indian Defence","Caro-Kann: Martian Gambit","Philidor Defence","Caro-Kann: Alien Gambit","Italian Game: Giuoco Piano","Open Game","Queen's Pawn Game","Closed Game"},
at={["2764148308_878960369"]=1,["3403392197_1982343012"]=1,["3650748328_738008926"]=2,["3932144020_1606704354"]=3,["2988707716_1229347758"]=4,["699869372_1488524140"]=5,["3028676344_570925301"]=6,["2530367402_1489522329"]=7,["3305824193_1084532664"]=8,["1554475048_2246324185"]=9,["383142334_601698190"]=10,["3994686858_969635903"]=11,["1890578094_574057075"]=12,["4247475671_1705917951"]=13,["2995402786_1145986629"]=14,["387477184_1120671648"]=15,["3836169339_2821551887"]=16,["3855865744_2064816128"]=17,["932856144_2311040904"]=18,["3027739608_1100806174"]=19,["2009969739_3922864585"]=14,["2644735585_2659898646"]=20,["143199881_39812741"]=21,["1038618714_3280648907"]=22,["401912385_3055976831"]=23,["1745619183_3408007303"]=24,["614354094_1282719563"]=25,["3726609563_3725824253"]=26,["829313241_2513740035"]=27,["3875496916_1513698390"]=17,["2787087532_3318604745"]=28,["1461824584_935018140"]=29,["719152549_1264145585"]=25,["4138233814_2433260959"]=30,["2329290930_3083445522"]=31,["3894041467_3453498081"]=32,["2540095318_3188208272"]=19,["541556865_3668893162"]=33,["53293052_2089643573"]=34,["1700689324_3600788345"]=35,["2470842476_2017239529"]=32,["1332254654_4000339793"]=36,["1742594032_1482001857"]=37,["583588607_192143540"]=38,["566006635_3387226851"]=2,["414381912_2372098804"]=39,["1643239533_91682675"]=3,["2026131472_2852325139"]=40,["715093648_1307542134"]=41,["294341240_1615508826"]=17,["3142500296_4198939635"]=42,["1037784602_3021967190"]=43,["1966156715_1489506985"]=44,["1508886111_2242555757"]=45,["2263065702_3213670257"]=22,["2692399348_4108559366"]=46,["3058733259_763232015"]=38,["2215285042_331087524"]=47,["295095992_3228891544"]=48,["2657070559_392920461"]=49,["1175355931_1610124957"]=50,["896623973_577042667"]=51,["598085746_3568055398"]=52,["2269257780_2883384150"]=6,["2383859979_3536124176"]=53,["429135993_3388330932"]=54,["699942380_29325486"]=36,["653133675_643930410"]=55,["3897339941_3075329825"]=10,["1228276241_2818094027"]=37,["2606450461_2225817313"]=56,["2326852144_169980203"]=57,["1069975193_229634931"]=58,["3226991920_3251485640"]=21,["467170534_3184752324"]=59,["483037430_2488960028"]=55,["3379606001_915485846"]=60,["2344005878_3903036002"]=26,["862917209_4121887659"]=13,["2027264077_2958551491"]=30,["2103990420_3106313865"]=8,["1373586636_2442499471"]=52,["871595122_3554630604"]=61,["1757585310_1561920198"]=62,["2079474030_1210878113"]=17,["88032469_1494733543"]=30,["4119111957_1952518534"]=6,["3551888371_447844566"]=63,["3465058631_1772283255"]=64,["1163715901_3869118912"]=65,["2806991418_2400029438"]=32,["2029345620_2691293691"]=18,["2456776457_2386585870"]=66,["1775551159_3251180726"]=67,["1103114120_3255877520"]=68,["3666345467_2183750535"]=25,["1083238899_3900326820"]=69,["858057322_1666602654"]=19,["797684098_1858107071"]=70,["3734804503_4267017688"]=71,["1704989525_2660931248"]=24,["884616807_1604857180"]=72,["111936151_1495964904"]=73,["3672114653_2434979568"]=43,["1185956272_2655697043"]=26,["1535189885_2184785354"]=67,["3994705864_427993625"]=74,["629864490_729753805"]=75,["3574630371_2021402549"]=48,["1462840330_616234770"]=54,["2618167085_3768302296"]=2,["2476645128_1594414487"]=70,["1242483029_4154472487"]=76,["503094944_1261694772"]=43,["2602461404_2529015838"]=24,["639183715_1843139065"]=77,["438448434_3700406576"]=5,["3554611104_2001322005"]=78,["2549951040_1678987354"]=7,["1704675504_2636419126"]=46,["4073570227_3796130030"]=3,["398713773_494450870"]=79,["2588251810_984194986"]=80,["3687270841_1828612321"]=81,["1665976543_2965236596"]=14,["3341784484_2264588873"]=23,["2566300772_3275377017"]=12,["2958876865_2766015107"]=82,["1966216710_3383456287"]=6,["901576427_3344541755"]=83,["2661456336_2122783900"]=38,["1954534204_1293586992"]=84,["743622232_3886448276"]=85,["3416599755_2847080821"]=45,["2447209771_3497613431"]=31,["975821802_734524224"]=86,["2139161708_3197753002"]=51,["883380271_184103102"]=17,["3520226754_807863703"]=75,["143234367_2145611048"]=63,["3076108724_2894156131"]=71,["2734241656_114875155"]=5,["1873164116_2161155506"]=83,["527974280_162482764"]=57,["2523200420_723491500"]=87,["891272976_2638615470"]=58,["3641096674_3378848031"]=16,["3297407814_3602657495"]=5,["3573127945_344051813"]=73,["2948717619_481899536"]=88,["3617281393_462444171"]=18,["395942743_3130936558"]=14,["2969427683_1863767315"]=89,["1760342403_625570637"]=73,["3426615939_2174939700"]=90,["3822713847_1212793124"]=91,["1803898132_2261920999"]=92,["3919386614_656259751"]=37,["3948080526_1787668767"]=91,["633951351_3887188308"]=55,["469145827_3585674838"]=93,["2238434329_1643831245"]=30,["3160034655_1271604039"]=94,["1269928575_1178050176"]=15,["4236035497_4260572781"]=26,["2039338638_2832372512"]=35,["1587121158_2352351946"]=57,["3884082111_3578732261"]=32,["4049834942_3784725684"]=95,["1137834240_3804833912"]=66,["2133496676_2240199975"]=96,["3181594810_1110982368"]=57,["3408859915_8557100"]=11,["1455639289_3423785943"]=58,["684420154_3972914460"]=97,["2267961938_3236147296"]=50,["2858601199_2497002864"]=63,["2402235114_1195019315"]=17,["2305462975_3164535553"]=98,["792556611_3072313273"]=99,["3257072904_771082985"]=100,["1295364472_2554548821"]=37,["1296067649_1506142341"]=45,["658790447_612118511"]=40,["221487568_1480210388"]=3,["2559900928_3786091994"]=57,["975412766_1978607406"]=43,["848421164_3627591862"]=101,["631516469_2690218932"]=31,["350661959_3901460960"]=46,["4129886078_789722941"]=101,["940702142_3823206285"]=102,["1165319123_803657300"]=103,["1274245267_2579582467"]=72,["3963488605_2409776439"]=5,["1533653089_3251731635"]=90,["1843800864_3100480321"]=104,["3701143054_3375731523"]=105,["633395710_3776960161"]=30,["1345860765_2212251336"]=17,["2546856114_313470911"]=35,["2844045951_3332570842"]=106,["2901765106_820923863"]=66,["1290021786_4218873201"]=107,["2796262303_1339762579"]=108,["3012321721_3369112292"]=95,["620637535_3420586837"]=55,["3913564067_3099424667"]=51,["444548174_2888391573"]=66,["366563032_3158854649"]=109,["242691836_2662579752"]=58,["3342656789_676557722"]=110,["2783350703_4135182694"]=37,["1244383243_1451000414"]=111,["4187595252_2035262407"]=76,["1452770549_1730644433"]=90,["230252057_3912747428"]=29,["1556166185_981552715"]=84,["1974181536_3381407359"]=101,["1037431278_4276515674"]=112,["2713773920_414943030"]=73,["3076256110_3887918965"]=86,["1175289867_933231277"]=49,["2499421971_3541945599"]=113,["451397213_2813263403"]=78,["336543281_2330303861"]=16,["2941571017_3809699711"]=41,["3859681981_2943201969"]=114,["1696967646_3684597201"]=115,["3627342620_699935831"]=70,["1759584392_3538999536"]=88,["3617797380_2440977701"]=96,["3569344528_1057193358"]=116,["1905183658_3078628663"]=45,["3572465621_1504545215"]=26,["751841937_2059599312"]=9,["824909897_4050088408"]=8,["503612476_1592470749"]=99,["1926630054_3285254023"]=117,["1637868470_549766402"]=55,["3723169625_1007573625"]=55,["2656791352_2495497830"]=51,["1664376627_4070252570"]=104,["3176476189_172411030"]=62,["1055899996_507536894"]=118,["1131725050_3054912687"]=8,["3207812307_1619173095"]=71,["2669409696_3563006871"]=112,["487022551_692408713"]=115,["2366013103_413419270"]=119,["1399617849_1429066908"]=68,["3303043550_2443264723"]=18,["4095454857_3096642540"]=42,["3879053413_354225753"]=15,["1149635856_565034946"]=61,["1912778573_3666381752"]=120,["2396428288_3875564427"]=17,["2440675002_1937444941"]=29,["3567070473_1455064951"]=62,["1930288601_3731204546"]=121,["4069201443_2577989252"]=56,["3388874096_1079186264"]=15,["2981964649_2396004641"]=122,["1355822682_2507208631"]=58,["716171560_651878221"]=25,["2918822772_3916999007"]=101,["1483395251_1307213869"]=20,["1755135029_744787128"]=123,["662831004_373032709"]=55,["2539980411_3269838958"]=23,["428705941_3144738714"]=124,["4197053141_1242901868"]=76,["2471063607_347479184"]=41,["1733487666_1614977624"]=44,["3060797548_1002733586"]=107,["3122719190_1146433851"]=15,["193422607_66594076"]=49,["1842017842_1385781556"]=24,["2960779443_546705028"]=86,["4277888928_3555392071"]=48,["285731677_1642827787"]=30,["209054191_2554492971"]=125,["1856101152_3984312706"]=7,["3890295189_4222476028"]=85,["1451473111_313543547"]=38,["3050623568_3695605375"]=64,["4205310258_2495077682"]=11,["4098917676_2052824470"]=125,["3290647750_448829819"]=69,["401601338_3633330238"]=71,["1124731779_1295465854"]=17,["3427361878_4172894935"]=102,["2065421292_766261439"]=83,["1433062973_2566939915"]=100,["3743654643_3301932781"]=126,["892220082_2625202894"]=58,["1035503799_3110183648"]=127,["2953658622_440603159"]=15,["3446858030_3149551909"]=25,["583855510_1353725705"]=3,["1429071704_3507807451"]=70,["3191430669_720251601"]=58,["2109884936_2766756201"]=128,["2033621088_3982713565"]=51,["1806976197_2260614963"]=129,["992889991_2774822616"]=51,["2097009758_146316229"]=111,["3645436577_613061839"]=50,["1663164618_3089720726"]=33,["195942228_2577854743"]=105,["403256009_4098994625"]=50,["2917439824_3877519575"]=128,["3500085894_1798748097"]=105,["2180683932_2412203240"]=35,["2854234228_1257309059"]=130,["1239839175_2080675624"]=68,["975316267_2926065512"]=12,["1584851663_3871744088"]=40,["1439950506_164689673"]=35,["2596708996_2622929967"]=44,["1639805275_1029219472"]=6,["1988243496_543302923"]=39,["541264184_1843468490"]=131,["4226576505_3381541768"]=36,["3923895959_1935601102"]=74,["3615956343_2970946307"]=29,["415259277_1638898661"]=20,["1460187493_1705119511"]=37,["1928331501_794733307"]=29,["780450297_2395169188"]=132,["680147524_2543008005"]=85,["1975332879_2754315249"]=14,["3018904586_2269763314"]=83,["564414734_3091100876"]=67,["1286362015_489017072"]=92,["871502089_1269970400"]=35,["70539312_1769073289"]=104,["3995699140_83655980"]=32,["4102537171_1824920525"]=16,["2348534932_3209658784"]=9,["1540214859_3646739849"]=96,["4195712532_4012722975"]=84,["2457650856_1603386492"]=92,["2094683841_4132427200"]=130,["74220687_190378193"]=79,["545391177_2041141164"]=58,["239111981_3942727455"]=5,["270270436_2467187447"]=5,["1876490418_1763613301"]=22,["875328328_4074824490"]=78,["3486224055_2109408921"]=5,["576831495_1447332823"]=112,["1567304802_604598833"]=130,["3890732443_2529346961"]=133,["1287370793_1282292534"]=96,["1710787021_3974325773"]=70,["1273882536_336271524"]=6,["4126936459_4259815949"]=20,["1527795581_218564162"]=105,["44550942_2202708348"]=87,["4071442464_780524404"]=81,["2053147514_183509341"]=134,["119033572_3596482886"]=31,["2994619542_662406624"]=13,["2037713137_3573800004"]=100,["357671744_101697628"]=21,["1129085005_1156739983"]=23,["1562704379_2170873398"]=41,["426643220_3373304082"]=50,["4073746784_1669197022"]=132,["2070980779_2732199097"]=37,["3880152175_1941485642"]=13,["3671122500_362291208"]=22,["1748355020_3377060586"]=81,["1089478713_3658705410"]=135,["3193568943_2953286473"]=110,["3679417110_2425919872"]=120,["4122319670_2629596095"]=24,["69410211_2508096360"]=26,["4204028796_2843793441"]=32,["969319238_1483515825"]=93,["4063480439_3838875369"]=63,["2806920557_1570182684"]=136,["3674825903_67310401"]=131,["1215707678_1770130692"]=63,["500872505_617324647"]=21,["1446619803_238395118"]=132,["1566578436_2945949764"]=45,["2636434883_2533973549"]=137,["1574143659_2379805992"]=4,["2438835551_3124607908"]=138,["4274443574_2824923078"]=20,["2219256779_1190203860"]=72,["3039263490_312857089"]=69,["980486394_1990651117"]=87,["3542449381_3951408537"]=58,["2092035159_1717482890"]=24,["1440784683_2038028521"]=21,["2380535508_3907827755"]=81,["4270150132_3284438665"]=112,["404497482_238053888"]=124,["1262051440_2178756235"]=24,["3485341899_2554899864"]=124,["3852145122_1933923345"]=12,["3843921247_2709360132"]=54,["1351362020_1378431100"]=139,["4107142094_2722949941"]=20,["1156536892_1522086120"]=25,["2692940012_3544380611"]=140,["158726636_2135718856"]=18,["3857554377_2215018723"]=82,["948161529_2120592359"]=126,["3304124008_4270709814"]=105,["1606126895_3989913120"]=82,["409474084_1199551250"]=138,["2862662346_3988958582"]=18,["2559175764_90498165"]=69,["1812412823_3984989613"]=4,["2234632388_957074640"]=98,["3082040173_183040929"]=1,["4148568897_1458389014"]=17,["2991531424_2308625789"]=21,["2449118928_2805866304"]=29,["2631003691_2207189633"]=38,["2150742225_1381215172"]=132,["3956548677_2227883659"]=123,["3566848565_1446807450"]=66,["2248670335_1217148891"]=29,["1468498599_1572149390"]=44,["206463857_3290713921"]=48,["1836532583_644340906"]=12,["447811269_1449123153"]=19,["683217186_1496832492"]=31,["1046415114_159064821"]=40,["1775913466_1011230856"]=76,["429284280_2395433928"]=58,["3467307140_3841854073"]=127,["2629064551_3712955691"]=83,["2440902198_3234222219"]=115,["704681465_793419110"]=74,["2503832223_1455385128"]=6,["2062764768_1715938775"]=15,["3970555441_983377222"]=14,["3723997273_1416376647"]=19,["834971824_1049469433"]=18,["619555341_2753829307"]=107,["375256893_3220860768"]=49,["4159187028_2931357061"]=72,["1445147092_858559192"]=96,["1202084005_451240316"]=72,["2873202746_2425624377"]=99,["1822996143_902830513"]=70,["2155531639_3814486589"]=38,["2989010722_1583031364"]=88,["1206275195_1128530607"]=56,["2526021174_1552363197"]=141,["1135372949_288034986"]=9,["4099988748_400848748"]=60,["2319641477_829825948"]=85,["3793231902_627700083"]=23,["2705612914_2215439415"]=28,["1080889045_3612090318"]=131,["3027335381_4128848224"]=69,["320795015_1759548688"]=13,["305035850_1905118169"]=51,["29989093_1752240239"]=55,["1128643821_1876211361"]=104,["297685196_2941263615"]=76,["1973552500_2493473202"]=112,["3075985176_2552881154"]=74,["2469040346_3876042754"]=117,["1833991438_1019216566"]=56,["1139785424_847871370"]=89,["416541380_3571472417"]=53,["3193139259_3671816753"]=2,["1394549097_1366885616"]=50,["2984907375_2270624828"]=52,["1938522340_1903633615"]=33,["1870644467_1809583971"]=42,["1304106476_3486961551"]=24,["1372457208_2331595408"]=70,["276157135_4020280569"]=16,["828103203_166492844"]=82,["294905471_3336186609"]=37,["2459649576_2979617767"]=43,["3754499040_1780077306"]=90,["3072139525_1955372027"]=104,["4250665519_3726788803"]=74,["151945299_4187297521"]=9,["3484712983_2843719244"]=131,["1183571758_2427335353"]=142,["358759224_312956282"]=3,["1757277365_1884283424"]=23,["3998564817_2340888102"]=44,["992211330_3881955947"]=15,["1395020414_3025274762"]=118,["558417065_40038567"]=12,["928399271_3841349942"]=7,["3160560832_700438557"]=96,["3146004789_2834459620"]=117,["3725052926_3363508226"]=26,["1054257739_4218119812"]=118,["1175005835_139927495"]=62,["258346272_378479201"]=120,["3389496034_304287663"]=40,["1671763385_3814257456"]=47,["1850243705_1105868218"]=50,["1775076292_4011363550"]=36,["2254445366_634760981"]=91,["4155089628_3183093637"]=49,["1034014282_2306409406"]=51,["2950282901_2573271184"]=67,["681362784_3055759992"]=106,["692214869_1003580177"]=143,["1208144055_1351814685"]=94,["4071663821_310777913"]=29,["2675115186_54678336"]=99,["4089624643_1033621222"]=54,["2270282629_1527168693"]=34,["2926601992_4038590016"]=49,["759317006_3312820591"]=55,["1033480285_450072212"]=51,["2426559054_2794782939"]=77,["2015817484_488669199"]=7,["3972932762_603153972"]=105,["2198106138_2917262777"]=139,["339517728_2198127788"]=90,["74565217_2869100511"]=41,["183190868_712997620"]=20,["3881353447_399488997"]=87,["958718542_147025912"]=98,["1062117749_2272193637"]=13,["2612573951_562371020"]=91,["3976876427_1079451862"]=24,["3591513296_3280330516"]=140,["3049162126_3303118377"]=40,["268406726_1054943333"]=28,["3846388178_3445499182"]=66,["2658824702_3640582748"]=93,["3633042602_3787878661"]=89,["2993935348_3383478706"]=12,["1585626948_606946769"]=10,["1624765072_1311901586"]=58,["4093009758_1001253200"]=144,["1216026572_2060636973"]=115,["2620108417_3599021564"]=94,["4035854735_793249744"]=114,["2399195524_859011228"]=13,["2595330649_2527541796"]=14,["3693649191_1041188545"]=105,["4056821427_3071460191"]=73,["3522497785_2099809612"]=21,["2565967731_2330510460"]=114,["1468284450_3628258882"]=98,["532884045_735860232"]=9,["110033702_3835735475"]=38,["3573587226_315914027"]=112,["1109319928_1580486904"]=120,["2647592945_4195560649"]=134,["95991721_2063491055"]=145,["1707006974_1726601054"]=129,["490465271_1499714997"]=32,["324169968_4106720406"]=93,["2509064341_2942381466"]=51,["2173679549_2558372897"]=105,["1830413984_1752434310"]=130,["818581760_1069461205"]=12,["3964077131_2499946412"]=60,["657402272_2171755789"]=52,["3082656310_2609926443"]=62,["2398760837_2857871872"]=51,["4159417701_3400451206"]=124,["3028510911_3943197397"]=14,["1775503098_3362618783"]=115,["3510835134_3307553508"]=66,["107530429_4036200258"]=77,["3169368702_3745700365"]=35,["1466138304_802631997"]=15,["1835681309_2425843177"]=31,["2870357585_3042647775"]=135,["2192264654_2303586471"]=37,["163607839_3943777134"]=92,["20524619_3137067603"]=17,["2001272735_2145276802"]=114,["2620292763_744217541"]=20,["1499532465_1712654730"]=28,["1603166620_3825770498"]=86,["1423678724_3357202841"]=140,["3527521931_1988377763"]=77,["2438136124_3756771654"]=74,["3897605644_230259012"]=16,["913916493_3626846197"]=39,["1030152554_3358713903"]=118,["756357554_1245760195"]=101,["2675540883_1316828886"]=111,["17235260_176381932"]=86,["3326638044_3737248549"]=146,["3310629940_964701821"]=43,["944938165_323298231"]=111,["305863001_1393572849"]=17,["3522363818_2298818665"]=6,["1017833421_1782418276"]=17,["3359960609_3852236993"]=144,["1292811863_3259397525"]=5,["491200994_3591943871"]=44,["3800453381_1014648726"]=131,["4289962177_4275267476"]=124,["1103596304_2753542914"]=36,["3407642949_1035310911"]=32,["3498032990_3575250452"]=5,["362470405_2370910728"]=68,["2626441103_3133735697"]=87,["2715942436_1518540790"]=125,["3036428688_1242181271"]=101,["2010576684_2404865301"]=99,["1065637214_282474217"]=144,["2338724392_1279588633"]=18,["2123479537_2086148582"]=18,["2196968238_4064464837"]=39,["2481209156_2509905154"]=46,["958678575_2380145983"]=71,["283498602_3606150750"]=127,["2578890780_1998157830"]=136,["2062149546_2240548900"]=83,["3946182469_4000499915"]=76,["1374334571_2162049912"]=23,["2890014916_3808446921"]=8,["2968987261_3542949953"]=79,["4052243882_2626711220"]=36,["216847963_1389909064"]=123,["3825448048_3274857462"]=135,["4117991882_1847123855"]=98,["3346634692_1168952708"]=9,["2037902673_527198431"]=86,["3063932092_184579768"]=15,["233146950_688887312"]=139,["616797138_2173102414"]=8,["3749278665_3506782825"]=7,["3978868815_3188035263"]=134,["3122950021_3444464015"]=88,["2314530015_2576341992"]=99,["3463251708_3101984005"]=22,["4185907634_2893922774"]=16,["3416669371_2316963523"]=37,["1970125150_2323978205"]=18,["3974347732_3904353560"]=98,["2616678495_1869382657"]=11,["1435122498_1319908435"]=46,["1363325487_3891094572"]=30,["1451612535_1489157090"]=34,["175457415_4267395925"]=47,["145124433_1621751335"]=54,["2518505117_2769549242"]=79,["754231753_2155311311"]=92,["1484207352_1675958796"]=60,["3407487778_1622849341"]=107,["3089341225_2744979402"]=82,["103063503_779849985"]=60,["3494831329_2525664136"]=112,["3777957362_314112762"]=60,["888020167_430336252"]=29,["2645593138_182963977"]=60,["1969593211_123312062"]=60,["3930717995_1613908573"]=25,["1573056238_66777793"]=18,["3786147379_1277199942"]=60,["1883834961_1902336208"]=10,["3819218368_2492422030"]=81,["29304851_1931113453"]=81,["3859852440_2214166137"]=81,["2275966168_2387878113"]=1,["4008476121_1270530866"]=130,["2849442177_1409725362"]=123,["1420576536_1437208287"]=85,["2475359963_1181673107"]=81,["90859912_1127414021"]=66,["112543578_1704222421"]=43,["2904912682_1799775178"]=89,["1691607797_153393363"]=93,["784628789_2299731476"]=141,["2071267133_2848691316"]=141,["2454608873_2136586608"]=141,["1232227621_436946062"]=141,["3923335362_2599308770"]=141,["2002712443_2676602819"]=2,["4090154618_3938366584"]=64,["4005336713_4057767775"]=26,["1694529097_317003277"]=53,["433512081_2190962163"]=64,["2577168909_3446144259"]=74,["895096815_2203995068"]=146,["3783381808_2802869923"]=1,["1635677699_1484159580"]=11,["774596418_446939715"]=11,["4122471243_319777700"]=11,["487093689_1683280038"]=11,["112492875_1160309413"]=28,["2473951778_1158391034"]=11,["2874582321_2179458025"]=135,["2110975179_691536174"]=129,["1064799971_467320694"]=11,["3908083186_2459609845"]=41,["991171421_2525107106"]=36,["3895052597_4042209266"]=11,["3991664920_3420372988"]=15,["3336731680_2778802931"]=11,["1880731633_4178709826"]=34,["2431089428_2403163670"]=114,["2365182911_1732474872"]=85,["844358611_2333948967"]=55,["4055204532_2106026725"]=72,["2751789500_1566564485"]=72,["3670548646_88962760"]=61,["4081727084_91912527"]=132,["1494136184_2074060712"]=5,["849468365_852990721"]=48,["313663670_2185082724"]=6,["1407965621_863033019"]=105,["822517909_1201287679"]=63,["1908041524_2529413850"]=54,["3367526567_1362148561"]=19,["3203287423_2415116671"]=132,["123191798_306624002"]=94,["3531867381_290140920"]=83,["1818278849_403468269"]=128,["695798595_171738667"]=128,["2743642624_1876352484"]=86,["272443279_761209033"]=139,["3578013690_1725082567"]=128,["1100177793_2580135248"]=99,["1825588699_3909741102"]=84,["863903520_3822488269"]=128,["2788410784_242415235"]=139,["2652652298_3655077556"]=47,["3627626225_1091137602"]=128,["3319890744_1163511451"]=128,["921953035_415657474"]=128,["3512493952_3894764438"]=128,["984854229_2722891073"]=128,["2239432578_1424858535"]=128,["3250016815_1436966166"]=128,["3803285521_2781608136"]=128,["3183236751_3671591449"]=129,["2043537254_1628044086"]=128,["2375383694_2052183660"]=128,["3199902970_2929175784"]=117,["1886261278_4292652072"]=41,["3894714434_4189525204"]=20,["4076996796_4038059894"]=23,["4250241880_3421177255"]=88,["3507207036_1793679758"]=35,["684170405_2973331596"]=69,["1839445361_2059306519"]=41,["1446668387_2113321720"]=51,["3124576202_2773111848"]=74,["1501780223_1627953041"]=10,["3659667498_3183838105"]=96,["1677396053_1556384909"]=41,["1187823087_4283932599"]=41,["3327941573_3921639351"]=39,["1707763665_255474281"]=41,["3702691390_1087844740"]=36,["145545145_3643567124"]=95,["4191696673_414285663"]=2,["1239520236_135916130"]=28,["1069108995_3715998159"]=101,["1555007205_572353372"]=43,["1148735369_4238369005"]=136,["574161503_1278119846"]=101,["802211484_3613982397"]=43,["4222167249_148870792"]=101,["2459201359_4040007377"]=79,["2687852778_2301425982"]=93,["3883868024_2526264112"]=13,["2467185101_1036928662"]=115,["1205159039_67152274"]=46,["3749914996_4011028578"]=40,["2878496521_3994216752"]=98,["1114806437_1033908950"]=79,["946249579_2600132462"]=90,["3539309412_1941784104"]=146,["3619907841_3867253360"]=31,["2185108901_1893282144"]=79,["2124711955_460679104"]=74,["580192322_4030478348"]=79,["1585752920_3054902095"]=68,["743104915_2138016847"]=22,["1709501599_4137247780"]=79,["2445046135_3988867454"]=79,["2403389015_1204209490"]=90,["2453864194_2046419891"]=92,["571248627_3450107722"]=92,["4180711743_2834729652"]=92,["3076053683_768834100"]=66,["2783289311_3587239632"]=45,["3908178600_4266637467"]=17,["2449898003_4123173521"]=62,["754434213_1216499796"]=92,["791283199_2637141141"]=92,["37690588_3577310670"]=92,["404739808_3132577697"]=47,["1172326186_3986756776"]=58,["1964044885_1480952"]=147,["3615004527_2000134405"]=47,["1278478905_1662704768"]=93,["438085820_1852213273"]=47,["1998123265_1311004221"]=47,["1395868306_1464007522"]=135,["2857985169_1605106036"]=68,["3511243339_2601105067"]=47,["3347914520_3920333007"]=128,["705133469_1810079175"]=5,["3745384747_3715605222"]=63,["3032047928_2338030487"]=36,["3346092496_1143982549"]=3,["2929767860_3134938719"]=34,["1308617254_2815769883"]=148,["1798871652_1995500958"]=47,["3050714873_304922845"]=47,["4125416197_3188573351"]=33,["4142449900_550717718"]=101,["3522803316_31455247"]=20,["654879078_1990885108"]=47,["1859481616_3660914459"]=121,["3545248910_1844597678"]=47,["1979170348_3296565653"]=5,["2614508322_3405314587"]=7,["3233036191_2394514236"]=73,["784127284_928770073"]=110,["1463094049_1014714665"]=149,["1943064277_725688784"]=73,["2981246598_456338391"]=111,["208917809_2892760379"]=73,["2534915915_2133002676"]=73,["2979695885_3880845072"]=8,["1595631927_1972344073"]=82,["2353742044_1850141812"]=12,["3628248586_1039577515"]=73,["3509552105_184867648"]=123,["26948349_2672853759"]=8,["3006039220_1425586249"]=5,["3549152206_3585642711"]=73,["1701483944_3425584807"]=117,["831156725_2301176783"]=32,["724582655_1188666472"]=6,["3394183571_3788997389"]=80,["3819471505_2359408364"]=18,["4175008197_2529935893"]=140,["1771541017_3779789203"]=150,["364544679_4163258960"]=15,["344067591_4246360166"]=124,["2707210853_455058253"]=18,["3192802877_2259905241"]=10,["3474747761_1736199400"]=18,["1929993211_1454698432"]=18,["976259642_1166815137"]=60,["1742022016_2949497458"]=18,["1953722585_1466163277"]=18,["497230311_1247828008"]=18,["2779623229_420144152"]=18,["3752385590_1105312257"]=136,["2360198844_3140603041"]=18,["1242411345_2027554562"]=127,["1980313626_1363237887"]=144,["834028348_3286648148"]=127,["997571967_395934034"]=12,["2194848374_1713244088"]=127,["513680002_2198860613"]=45,["3883883771_2431085547"]=54,["3450278551_3511240909"]=5,["3301746268_1357301183"]=127,["765992553_3804234299"]=40,["902983120_1969384804"]=127,["688221199_337446893"]=127,["1394326557_3080307825"]=72,["1240410692_945323767"]=51,["3496538441_108493641"]=61,["4023105138_3115508976"]=123,["4126959010_1347107270"]=146,["3177566193_2548455996"]=58,["310608933_585478630"]=107,["567614356_3596386855"]=146,["44770079_3218538267"]=12,["1219195103_4037079911"]=7,["3055990860_1154356155"]=77,["511776032_3095686514"]=82,["4195385794_2940087830"]=55,["208454201_291417516"]=86,["2541321506_2742110412"]=33,["3458372283_314715297"]=146,["3985523577_2580496553"]=64,["1192071924_1597924349"]=93,["206044011_2524364094"]=91,["718340007_2443486101"]=146,["3155543144_2541748900"]=140,["2206587602_590303517"]=140,["1027953749_1849182706"]=136,["2622646778_4240795852"]=115,["3100872002_3859715615"]=26,["3672393948_738444611"]=110,["766131353_756816165"]=136,["2022681872_680565574"]=30,["3144615766_725137428"]=136,["3851725408_1808454540"]=100,["1381260162_4255814928"]=136,["132456586_3715243888"]=136,["3989557579_1807592954"]=61,["955523926_793321017"]=29,["2219611976_3256229722"]=2,["3236670527_418301865"]=120,["1298662782_4114321469"]=130,["342182641_442350060"]=141,["4052570883_642695253"]=151,["4067058913_1614112986"]=100,["4204733846_3683695232"]=2,["4081111820_3439711260"]=31,["454254678_2485837978"]=2,["1319246686_3035785978"]=2,["4231533082_824084935"]=111,["2992768118_2944081152"]=86,["1326181128_2134160797"]=96,["3363523347_2184579199"]=50,["440754158_2258641266"]=63,["2643594770_1448355706"]=50,["4086315888_1798725871"]=2,["2602402796_1197661660"]=47,["2852313722_3639720284"]=2,["1156006670_1012694253"]=40,["3223374257_4224066170"]=62,["3256769947_1007292653"]=39,["2577388192_448236517"]=75,["1145638838_3527430217"]=1,["1476210037_3089989596"]=51,["1114797353_2520595202"]=132,["1620921957_3814773613"]=72,["3646788113_149910622"]=32,["1471783461_475744443"]=132,["3891778260_2819021890"]=132,["2579122226_3341839852"]=61,["1133794451_3922481680"]=82,["1080356597_1795040552"]=132,["1735590322_4025286672"]=53,["794325996_93949118"]=128,["1360642128_1265463289"]=132,["1265187356_3917155625"]=106,["174269263_2941549834"]=133,["4002971333_3377816261"]=31,["2900058552_3714856974"]=132,["2136657366_4209232486"]=87,["3231077370_1472972622"]=87,["2275228523_1056516467"]=80,["3060067276_1219671554"]=5,["2190835262_2265430647"]=87,["3707443522_1169413067"]=85,["2400743078_3679524800"]=8,["3055249648_3148196658"]=90,["3400331039_3198923704"]=71,["225912374_3749957422"]=106,["3001662447_924269957"]=87,["1201802073_3756797853"]=87,["3213322138_1039518240"]=87,["1372849249_4199667053"]=82,["3600930106_1826259993"]=132,["2052716653_4024115751"]=68,["4091159650_1569834729"]=82,["461363196_3515138236"]=82,["1279738864_588983404"]=60,["2812207596_264821661"]=82,["1154575533_1104935407"]=82,["2136331105_1644932701"]=77,["396209659_3866165674"]=82,["3567487838_483077882"]=105,["1433122155_1528714632"]=129,["1061428397_653113957"]=32,["3857108260_3020436389"]=145,["1301892871_3947510363"]=129,["328359903_1432088203"]=129,["4243413684_2697321545"]=16,["3944208132_790405151"]=129,["1532602357_2604741862"]=129,["4212168319_3527364752"]=107,["2226359707_1427272827"]=107,["184170416_3448645494"]=107,["2773368993_3322976140"]=130,["1598770360_3981880598"]=107,["2992338785_1246764666"]=152,["2989003202_2717956234"]=107,["3665983551_624921949"]=60,["523459860_3870100700"]=125,["3143884387_3579058356"]=26,["4204114455_3594124284"]=3,["2944216549_1391499301"]=125,["4196139009_966769903"]=62,["4117855940_2409357712"]=108,["4216999399_3996673556"]=125,["56017672_3183639795"]=41,["458468544_3082350341"]=144,["3051897716_223685463"]=144,["2670881998_2278782715"]=144,["3482069762_392528116"]=95,["2013961936_1371663416"]=144,["3590088536_2080256435"]=55,["1601266952_165396704"]=84,["3474047575_472934074"]=95,["2387056591_3950476176"]=146,["506839131_1642109892"]=81,["3812999454_933476621"]=73,["3723474260_1138834998"]=5,["4147063749_1487396654"]=98,["2742259396_2278004145"]=123,["3961954181_3306302894"]=123,["1182750596_1031780771"]=14,["1221921740_3694337114"]=123,["2102935351_761442152"]=86,["3667309897_2345531798"]=26,["1738440059_2920834307"]=84,["458244417_2088073053"]=128,["3690650674_2414304652"]=88,["3501828515_1413142469"]=106,["1275927401_57268217"]=61,["3637726404_2553878593"]=123,["1071210868_1829435759"]=111,["122113109_931069267"]=153,["1310095115_2652748144"]=125,["2981066475_2973045522"]=90,["2182141101_2283939087"]=132,["1087840031_3315695141"]=127,["2562684592_3141598468"]=114,["4180282472_2890749787"]=54,["4010613364_3291756277"]=25,["1465736246_1739041083"]=114,["1624204788_38132300"]=21,["2149478214_4079468061"]=111,["100718895_3112419357"]=59,["1109504973_4284290497"]=38,["304217470_2622184601"]=21,["2841314300_3988261550"]=114,["2321406402_500543344"]=114,["1550439632_3096384137"]=71,["1241572103_2590322391"]=25,["3979241461_466236605"]=45,["1069116878_1377058062"]=112,["1046511901_3861246396"]=25,["3140635916_2699377893"]=13,["1125062325_2598710649"]=25,["3041000884_3557826863"]=35,["3645375399_4272777241"]=25,["4199471513_247516615"]=25,["1000364641_761274615"]=69,["905345788_2946069160"]=69,["3945197515_3979149348"]=69,["3467971788_2327564314"]=88,["1181171913_1639500086"]=69,["154292616_594374953"]=69,["3681011734_1858485668"]=69,["709024495_1392463456"]=33,["3655137462_2676580787"]=86,["572682902_3797946734"]=130,["4111456717_3371803670"]=21,["3814587453_3348379728"]=112,["2194757159_2863245197"]=35,["3140487766_4113070603"]=36,["1428496120_699847973"]=77,["1344725091_158468278"]=3,["3598867753_968967418"]=12,["408951392_2125392182"]=103,["3240221053_3150875450"]=77,["432940448_1915955389"]=70,["1112083236_110816498"]=37,["211927282_2739719949"]=124,["1235296344_3639133997"]=36,["2562481263_1963395863"]=34,["1429548765_3979355114"]=43,["3026852069_430876830"]=138,["954083771_1087364783"]=105,["956609982_1507290759"]=27,["785817419_1523563348"]=68,["3721559118_3643103491"]=76,["2576509914_1237415022"]=24,["2814342636_1767439565"]=22,["3801378345_2239646113"]=19,["285200787_3010812501"]=16,["284612_3580806650"]=115,["2366317732_3664108811"]=136,["3860239931_2934728243"]=46,["2829598037_1331400788"]=99,["3968556473_1622932167"]=36,["3550363213_2661619878"]=88,["2696785850_3155576575"]=38,["1475452149_3918452354"]=23,["4273297221_3756421131"]=23,["1900672880_3143484611"]=139,["3153639719_928900713"]=144,["1211956023_1007969242"]=7,["602720591_3798725005"]=33,["315203836_4228923767"]=83,["877776391_3216257327"]=77,["2314926237_198135497"]=4,["686959774_3243941870"]=34,["2913902687_1292561709"]=76,["2978046944_576229086"]=40,["3507801193_1537264773"]=89,["1650065155_3935275583"]=34,["1113861170_1000601507"]=76,["1340480131_443656152"]=47,["946793377_1179491500"]=96,["279411681_79668620"]=100,["1532195559_2499708000"]=40,["3747879831_3737937436"]=36,["850227188_1965534205"]=62,["1339111265_1318673439"]=43,["2303432798_2990836414"]=68,["3611732854_1193616930"]=81,["3296285858_859904340"]=36,["4228528192_3679378913"]=80,["792343880_1542664609"]=10,["431187184_3498480294"]=15,["4113325363_2949270710"]=15,["2650176742_523775923"]=68,["3767632911_3524365543"]=120,["2255065465_1016823834"]=45,["4247156111_1097204932"]=130,["4051291445_3544064538"]=10,["2784916707_119933714"]=31,["185374467_2759574869"]=91,["3232205192_54835491"]=49,["3099755022_4175822767"]=154,["1910477918_3923159924"]=4,["1617645703_1158480634"]=8,["1513439615_2973881906"]=20,["3731243133_3679748713"]=1,["3282398547_2951246036"]=29,["3321264477_1365662291"]=135,["2974322125_3202272021"]=86,["1246688546_162862519"]=54,["2125681089_2246314756"]=52,["3339306365_191188846"]=86,["2581734611_1920821135"]=7,["3789190978_1233025979"]=95,["3020964153_986766178"]=56,["920245209_2566669448"]=106,["4233451261_2278648504"]=117,["3046829892_3862000861"]=35,["2972567099_884931342"]=65,["2524104254_404311524"]=106,["3887119540_4109291591"]=1,["1984219235_106112807"]=7,["2769956807_4239739254"]=154,["1029160460_2556244903"]=120,["2741868233_656637043"]=133,["1810154583_2661671392"]=12,["2651771528_3483493447"]=89,["3716586680_3424841136"]=100,["3869488016_2330887416"]=38,["3739816813_1813866703"]=36,["1239438875_658630346"]=43,["3717580394_3461229574"]=46,["375104569_961159095"]=5,["1100199038_3566309872"]=21,["1230444601_3764244273"]=51,["2430790191_2034955132"]=92,["4207699456_3079142854"]=91,["3686452177_3671456913"]=83,["3733701284_2101160107"]=71,["1765356283_2745752648"]=78,["1860498650_4286992453"]=8,["2581526084_2782719023"]=20,["4083053439_2600481031"]=46,["268384903_4250563792"]=16,["5216624_2673735872"]=14,["1559110500_2296318853"]=10,["2236580305_3687249419"]=35,["870645014_613092757"]=24,["3133627200_1681981815"]=31,["623003121_3725997279"]=60,["1593660117_1616287814"]=3,["1946987315_3426601798"]=115,["3700683218_4153798726"]=126,["3256316474_2790565458"]=63,["3505052705_3870919510"]=42,["78166872_1807082905"]=132,["1192713741_906208422"]=75,["3315019514_692561182"]=55,["663702842_186986478"]=62,["294069211_1249582469"]=55,["2066662103_3455721165"]=15,["969524470_733450237"]=1,["2714817295_3449599031"]=14,["4252540444_970342753"]=123,["1292006006_1792723408"]=81,["1247241678_2066751897"]=124,["3272516175_4289623148"]=155,["1145819791_4250901954"]=98,["1313793463_3455178155"]=10,["1884498340_3113468407"]=3,["3663598249_426568492"]=95,["147030677_1790100861"]=1,["559415538_160193137"]=112,["35358596_797761745"]=9,["1985265600_3560254934"]=120,["1936149339_3682643453"]=136,["234674560_1331613222"]=151,["700613239_1208453265"]=22,["3952850853_813988690"]=9,["105141203_200330316"]=68,["34962688_454054042"]=45,["2193840233_3490684238"]=112,["96079845_3432461574"]=30,["1338499364_3481543285"]=105,["435507077_2964539239"]=68,["86048718_1107257058"]=124,["3742101464_4243024544"]=91,["3612368963_2958413839"]=93,["2332031365_3424849698"]=56,["3757723841_698711088"]=100,["2626732660_522060667"]=113,["1504679526_3338893623"]=74,["1769754667_2354148215"]=70,["2292380561_214411225"]=156,["88959406_2808565714"]=90,["2437584544_2956991119"]=19,["1582725445_3198987962"]=45,["1409963297_3412145334"]=68,["4204112642_2974569464"]=110,["1185736125_2575187632"]=40,["4206081191_147145780"]=1,["896867128_1415075345"]=9,["338282614_2311373381"]=14,["3971416567_2645889491"]=21,["155640253_2069121957"]=89,["2460131608_381258072"]=74,["4243181012_1865859293"]=112,["2813543517_673774561"]=105,["609295304_3794473948"]=72,["2603047195_1887707705"]=42,["2768315969_3101790725"]=29,["3801375238_3024500972"]=19,["4277234279_2751567001"]=74,["3822994154_1541534283"]=41,["373240587_4221259684"]=74,["2130741743_2845212881"]=14,["4099436182_3369113651"]=79,["1676363499_1844596080"]=10,["527826371_3111418117"]=10,["3111680121_2023189250"]=28,["144136935_2595400514"]=60,["1234686399_3350029711"]=33,["3938893674_2555895327"]=118,["2096787065_396331651"]=156,["3212911541_3842901902"]=19,["2209113481_3971285735"]=101,["809350479_1410782885"]=45,["2106541127_905590340"]=36,["4167153419_513194283"]=45,["1776485553_668017003"]=25,["2862797872_4105250914"]=57,["4078294773_1889603600"]=42,["1971121223_4135288733"]=2,["1548780009_3252517951"]=17,["1004209810_975440342"]=15,["993775059_313532147"]=88,["473367599_1793184950"]=76,["1606145329_2258702431"]=71,["4121470780_3366298875"]=105,["888824889_2010282215"]=33,["286663424_2076147419"]=40,["2567495910_664285164"]=56,["6143341_1241027637"]=79,["3269895394_3643216959"]=63,["4051618851_934130590"]=33,["786765878_831538727"]=91,["2593661039_1277455237"]=119,["4041928164_126964399"]=8,["3263629582_1467859837"]=1,["799003729_2007385531"]=81,["2256829486_691449198"]=20,["1085654949_4032981797"]=51,["976791583_3360731074"]=18,["790097662_2344662234"]=120,["2663769224_1758085602"]=51,["1126258943_1877938400"]=30,["3629946841_508937162"]=125,["2107264323_2994002970"]=98,["2057482861_2970584922"]=51,["1718749527_3427247515"]=86,["4063276119_285069002"]=85,["2330578696_3524937484"]=33,["58663204_203522985"]=125,["4029838829_1870585834"]=7,["200279980_1807075310"]=58,["1666382354_3187943258"]=129,["142628158_1188368781"]=46,["497917996_2628185080"]=84,["2706739825_1886176380"]=2,["657862284_3189514271"]=80,["1064495700_624112200"]=63,["300638621_3334934865"]=50,["1668325625_2593706638"]=24,["1974995372_3845901994"]=135,["564499991_4286630692"]=24,["528115641_572563871"]=24,["2759753099_304752108"]=66,["1653262914_1133536195"]=7,["1198156025_1155331491"]=8,["2309822188_1163979220"]=28,["3710385765_2139270416"]=9,["1745963374_1722390512"]=40,["2571205448_1932274652"]=130,["756423767_1024321593"]=76,["298549229_3102408246"]=40,["3432989348_3182545121"]=72,["429083811_1894088864"]=61,["2333482627_1343031008"]=61,["1377800422_2690849799"]=42,["2144763308_3155629629"]=48,["4127377066_1949166049"]=68,["2340709024_4259072072"]=100,["2182288981_4225827097"]=51,["1705872416_1360339124"]=87,["185587584_3456778399"]=16,["2555780374_627764588"]=99,["3586718666_2626292946"]=54,["1134686984_3319361768"]=31,["978157378_554420112"]=150,["1242308220_4055673149"]=114,["3075762101_1341757156"]=37,["3767937812_2606990382"]=17,["627514062_32080881"]=118,["4036197894_1965933647"]=5,["1551671855_3474841683"]=53,["1055094146_1513138379"]=54,["2819080798_1506370936"]=95,["56863612_3079544634"]=40,["937510885_4238402827"]=53,["2356425994_1350270048"]=19,["2641848704_2024629699"]=112,["3631386114_3219378619"]=15,["4042265990_3126147174"]=134,["24409299_1914976164"]=8,["3253743854_979365912"]=157,["2716751640_178336094"]=123,["2259640661_976975607"]=2,["2647321679_3358515630"]=16,["1029673597_756738901"]=50,["2841363830_4015578124"]=14,["1061994160_3150427485"]=34,["2426159363_255428349"]=12,["467860929_3473212012"]=41,["864937582_1733056526"]=45,["3353871370_709742718"]=33,["3955174653_3392271949"]=64,["432718478_1929341475"]=106,["4161817567_3692150314"]=9,["3945619499_2720814175"]=10,["1609710726_339535447"]=74,["618738763_1331886751"]=4,["338740368_2566560481"]=62,["626746928_2050301246"]=71,["1129976461_545125128"]=10,["2524602273_1816935846"]=35,["3322320010_2255226593"]=15,["3372051865_3431045374"]=1,["1677007655_3533895311"]=114,["3571370753_3127072286"]=84,["1621277435_3360022949"]=158,["91761008_177406523"]=47,["2051461298_2856899546"]=84,["2636086311_569313322"]=37,["1799820382_2958985144"]=131,["19672284_306855527"]=42,["4151855764_997983649"]=6,["3332323115_791848406"]=18,["3397653860_1295949680"]=29,["289373728_563817213"]=43,["942729837_2329297587"]=115,["3017212543_545373651"]=6,["3354832777_1391941578"]=61,["4110532373_2660020964"]=38,["1107997820_2216884734"]=29,["199357964_2435710748"]=137,["3389879283_3927382154"]=62,["1727483426_1767538395"]=7,["3669853662_717777789"]=91,["2632282461_1796722554"]=23,["2401281125_3995434963"]=70,["1529265363_456117037"]=70,["1242876155_2993942206"]=70,["3885892611_3302000140"]=156,["3860550743_514830847"]=26,["1167396673_1809248927"]=159}
}

local function tagSet(tags)
	local set = {}
	for t in string.gmatch(tags, "[^,]+") do
		set[t] = true
	end
	return set
end

-- picks a legal book move for the current position (and whether it is a gambit), or nil.
-- Third result: the best legal named gambit available here ({uci, name}), whether or not it is chosen.
local function pickBookMove(rootMoves, styleNameIn)
	local entry = BOOK[h1 .. "_" .. h2]
	if not entry then
		return nil
	end
	local legal = {}
	for _, m in ipairs(rootMoves) do
		legal[moveToUci(m)] = m
	end
	local st = STYLE_PARAMS[styleNameIn] or STYLE_PARAMS.Normal
	local bestMove, bestScore, bestGambit, bestUci = nil, -100, false, nil
	local opportunity, oppWeight = nil, -1
	for _, e in ipairs(entry) do
		local m = legal[e[1]]
		if m then
			local tags = tagSet(e[3])
			local sc = e[2] * 2
			if tags[st.arch] then sc = sc + 3 end
			if tags[styleNameIn] then sc = sc + 5 end
			if styleNameIn == "Alien" and tags.Alien then sc = sc + 8 end
			if tags.G then
				if st.gambit < 60 then sc = sc - 5 elseif st.gambit >= 120 then sc = sc + 2 end
				if e[4] and e[4] ~= "" and e[2] > oppWeight then
					opportunity, oppWeight = { uci = e[1], name = e[4] }, e[2]
				end
			end
			if sc > bestScore then
				bestMove, bestScore, bestGambit, bestUci = m, sc, tags.G == true, e[1]
			end
		end
	end
	return bestMove, bestGambit, opportunity, bestUci
end

function Claude1.openingName(fen)
	if Claude1.isRunning() or not setFen(fen) then
		return nil
	end
	local id = BOOKNAMES.at[h1 .. "_" .. h2]
	return id and BOOKNAMES.list[id] or nil
end

------------------------------------------------------------------------------------------------
-- root search: iterative deepening, aspiration windows, easy-move detection, 2-phase MultiPV
------------------------------------------------------------------------------------------------
local rootInCheck = false

local function legalRootMoves()
	local pseudo = {}
	local n = generate(pseudo, false)
	local chk = inCheck()
	local out = {}
	for i = 1, n do
		local m = pseudo[i]
		if makeMove(m, chk) then
			unmakeMove(m)
			out[#out + 1] = m
		end
	end
	return out
end

local function rootBonus(m)
	-- small style-dependent tie-break in centipawns, only used to rank near-equal root moves
	local from = m % 128
	local rest = m // 128
	local to = rest % 128
	local flag = (rest // 128) // 8
	local bonus = 0
	local p = board[from]
	local t = PTYPE[p]
	local capture = board[to] ~= 0 or flag == 2
	if capture then bonus = bonus + style.rootCapture end
	if flag >= 3 then bonus = bonus + style.rootCastle end
	if (not capture) and t ~= 1 and flag < 3 then bonus = bonus + style.rootQuiet end
	if style.rootCheck ~= 0 then
		if makeMove(m, rootInCheck) then
			if inCheck() then bonus = bonus + style.rootCheck end
			unmakeMove(m)
		end
	end
	return bonus
end

local function copyPV(m)
	local pv = { m }
	local src = PV[1]
	for j = 1, PVLEN[1] do
		pv[j + 1] = src[j]
	end
	return pv
end

local function enterRootMove(m)
	makeMove(m, rootInCheck)
	MOVEAT[0] = m
	PIECEAT[0] = board[(m // 128) % 128]
end

-- single-line search of the given entries inside (alpha, beta); nil when aborted
local function rootWindow(entries, depth, alpha, beta)
	local bestEntry, bestScore, bestPV = nil, -INF, nil
	local a = alpha
	for idx = 1, #entries do
		local e = entries[idx]
		local m = e.move
		enterRootMove(m)
		local score
		if idx == 1 then
			score = -search(depth - 1, -beta, -a, 1, true, true, nil)
		else
			score = -search(depth - 1, -a - 1, -a, 1, false, true, nil)
			if score > a and score < beta and not stopFlag then
				score = -search(depth - 1, -beta, -a, 1, true, true, nil)
			end
		end
		unmakeMove(m)
		if stopFlag then
			return nil
		end
		e.score = score
		if score > bestScore then
			bestScore, bestEntry = score, e
			bestPV = copyPV(m)
			if score > a then a = score end
			if score >= beta then
				break
			end
		end
	end
	return bestEntry, bestScore, bestPV
end

-- exact top-K search of the given entries (MultiPV); nil when aborted
local function rootMulti(entries, depth, K)
	local top = {}
	local alphaK = -INF
	for idx = 1, #entries do
		local e = entries[idx]
		local m = e.move
		enterRootMove(m)
		local score
		if #top < K then
			score = -search(depth - 1, -INF, INF, 1, true, true, nil)
		else
			score = -search(depth - 1, -alphaK - 1, -alphaK, 1, false, true, nil)
			if score > alphaK and not stopFlag then
				score = -search(depth - 1, -INF, -alphaK, 1, true, true, nil)
			end
		end
		unmakeMove(m)
		if stopFlag then
			return nil
		end
		e.score = score
		if #top < K or score > alphaK then
			local entry = { move = m, score = score, pv = copyPV(m) }
			local pos = #top + 1
			for j = 1, #top do
				if score > top[j].score then
					pos = j
					break
				end
			end
			table.insert(top, pos, entry)
			if #top > K then
				table.remove(top)
			end
			if #top == K then
				alphaK = top[K].score
			end
		end
	end
	return top
end

-- stable insertion sort, highest score first
local function sortEntries(entries)
	for i = 2, #entries do
		local e = entries[i]
		local j = i - 1
		while j >= 1 and entries[j].score < e.score do
			entries[j + 1] = entries[j]
			j = j - 1
		end
		entries[j + 1] = e
	end
end

-- the last three iteration scores agree (tolerance grows with the size of the advantage)
local function scoreSteady(hist)
	local n = #hist
	if n < 3 then
		return false
	end
	local lo, hi = hist[n], hist[n]
	for i = n - 2, n do
		if hist[i] < lo then lo = hist[i] end
		if hist[i] > hi then hi = hist[i] end
	end
	local tolerance = 35
	local big = abs(hist[n]) * 0.12
	if big > tolerance then tolerance = big end
	return hi - lo <= tolerance
end

-- "easy move": every alternative is clearly worse even in a reduced-depth search
local function isEasyMove(entries, best, depth, margin, reduce)
	if abs(best.score) > MATE_BOUND then
		return false
	end
	local target = best.score - margin
	local rd = depth - reduce
	if rd < 1 then rd = 1 end
	for idx = 1, #entries do
		local e = entries[idx]
		if e.move ~= best.move then
			enterRootMove(e.move)
			local sc = -search(rd - 1, -(target + 1), -target, 1, false, true, nil)
			unmakeMove(e.move)
			if stopFlag or sc > target then
				return false
			end
		end
	end
	return true
end

local function searchCore(opts)
	local result = { lines = {}, depth = 0, nodes = 0, elapsed = 0, nps = 0, timedOut = false, cancelled = false }
	if not setFen(opts.fen) then
		result.badFen = true
		return result
	end
	local hardLimit = opts.timeLimit or 1.5
	local softLimit = opts.softLimit or hardLimit * 0.45
	local maxDepth = math.min(opts.maxDepth or 64, 64)
	local K = opts.multiPV or 3
	local minDepth = opts.minDepth or 1
	local easyMinDepth = opts.easyMinDepth or 6
	local easyMargin = opts.easyMargin or 160
	local easyReduce = opts.easyReduce or 2
	FEAT.qchecks = opts.qchecks ~= false
	FEAT.singular = opts.singular ~= false
	styleName = opts.style or "Normal"
	style = STYLE_PARAMS[styleName] or STYLE_PARAMS.Normal
	yieldFn = opts.yield
	cancelFn = opts.cancel
	yieldEvery = opts.yieldEvery or 0.014
	yieldMin = opts.yieldMin or 0.010
	yieldMax = opts.yieldMax or 0.028
	rootSide = side

	rootInCheck = inCheck()
	result.inCheck = rootInCheck
	local rootMoves = legalRootMoves()
	if opts.onlyMoves then
		local keep = {}
		for _, m in ipairs(rootMoves) do
			if opts.onlyMoves[moveToUci(m)] then keep[#keep + 1] = m end
		end
		if #keep > 0 then rootMoves = keep end
	end
	if #rootMoves == 0 then
		result.noMoves = true
		return result
	end
	if K > #rootMoves then K = #rootMoves end

	-- opening book: still search briefly so the UI gets scores / lines, but do not spend real time
	local bookMove, bookGambit, bookUci = nil, false, nil
	do
		local id = BOOKNAMES.at[h1 .. "_" .. h2]
		if id then
			result.opening = BOOKNAMES.list[id]
		end
	end
	if opts.useBook ~= false then
		local opportunity
		bookMove, bookGambit, opportunity, bookUci = pickBookMove(rootMoves, styleName)
		result.gambit = opportunity -- {uci, name}: a named gambit is available in this position
		if bookMove then
			hardLimit = math.min(hardLimit, 0.25)
			softLimit = math.min(softLimit, 0.04)
			maxDepth = math.min(maxDepth, 5)
			minDepth = math.min(minDepth, 3)
			easyMinDepth = 0
		end
	end

	-- contempt: style decides how a draw is valued; Normal adapts to the static balance
	do
		local st = evaluate(-INF, INF)
		drawBase = style.draw
		-- a draw is a bad result when clearly ahead and a good one when clearly behind: scale with the
		-- advantage so the engine does not settle for repetition lines while it is winning
		local scaled = 0
		if st > 80 then
			scaled = -math.min(170, (st - 80) * 0.45)
		elseif st < -80 then
			scaled = math.min(170, (-st - 80) * 0.45)
		end
		if styleName == "Normal" then
			drawBase = scaled
		else
			drawBase = style.draw + scaled
		end
	end

	evGen = evGen + 1
	ttGeneration = ttGeneration + 1
	nodes = 0
	stopFlag = false
	selDepth = 0
	searchStart = clock()
	deadline = searchStart + hardLimit
	nextYield = searchStart + yieldEvery
	for i = 0, MAXPLY + 2 do
		KILLER1[i], KILLER2[i] = 0, 0
	end
	for i = 0, 32767 do
		HISTORY[i] = HISTORY[i] // 4
	end

	local ordered = {}
	for i, m in ipairs(rootMoves) do
		ordered[i] = { move = m, score = -INF, order = 0 }
	end
	do
		local idx = h1 % TT_SIZE + 1
		local ttm = (ttKey[idx] == h2) and ttMove[idx] or 0
		for _, e in ipairs(ordered) do
			local m = e.move
			local to = (m // 128) % 128
			local sc = 0
			if m == ttm then
				sc = 100000
			elseif board[to] ~= 0 then
				sc = 1000 + PTYPE[board[to]] * 10 - PTYPE[board[m % 128]]
			end
			e.order = sc
			e.score = sc - 1000000
		end
		sortEntries(ordered)
	end

	-- ---------------------------------------------------------------- phase 1: the best move
	local best = nil
	local prevScore = nil
	local stable = 0
	local lastBestMove = 0
	local prevIterTime = nil
	local finalDepth = 0
	local easy = false
	local scoreHist = {}

	for depth = 1, maxDepth do
		local iterStart = clock()
		local entry, score, pv

		if depth >= 5 and prevScore and abs(prevScore) < MATE_BOUND then
			local delta = T.ASP
			local alpha, beta = prevScore - delta, prevScore + delta
			while true do
				entry, score, pv = rootWindow(ordered, depth, alpha, beta)
				if not entry then
					break
				end
				if score <= alpha or score >= beta then
					-- fail low / high: widen and search the failing move first
					for j = 1, #ordered do
						if ordered[j] == entry then
							table.remove(ordered, j)
							table.insert(ordered, 1, entry)
							break
						end
					end
					if score <= alpha then
						alpha = score - delta
					else
						beta = score + delta
					end
					delta = delta * 2
					if delta > 300 then
						alpha, beta = -INF, INF
					end
				else
					break
				end
			end
		else
			entry, score, pv = rootWindow(ordered, depth, -INF, INF)
		end

		if not entry then
			break -- aborted: keep the last completed iteration
		end

		sortEntries(ordered)
		-- the searched-best entry must lead the list even if bounds tie
		for j = 1, #ordered do
			if ordered[j] == entry then
				if j ~= 1 then
					table.remove(ordered, j)
					table.insert(ordered, 1, entry)
				end
				break
			end
		end

		best = { move = entry.move, score = score, pv = pv }
		scoreHist[#scoreHist + 1] = score
		finalDepth = depth
		result.depth = depth
		local iterTime = clock() - iterStart

		local changed = depth > 1 and best.move ~= lastBestMove
		if best.move == lastBestMove then
			stable = stable + 1
		else
			stable = 0
		end
		lastBestMove = best.move
		local scoreDrop = prevScore and (prevScore - score) or 0
		prevScore = score

		if opts.onProgress then
			local uci = {}
			for k2, mv in ipairs(pv) do uci[k2] = moveToUci(mv) end
			opts.onProgress({
				lines = { { uci = moveToUci(best.move), score = score, depth = depth, pv = uci } },
				depth = depth, nodes = nodes, elapsed = clock() - searchStart,
			})
		end

		-- ------------------------------------------------ when to stop
		if abs(score) > MATE_BOUND and depth >= 2 and (MATE - abs(score)) < depth then
			result.stop = 'mate'
			break -- forced mate proven
		end
		if #rootMoves == 1 and depth >= 2 then
			result.stop = 'forced'
			break -- only one legal move
		end
		local elapsed = clock() - searchStart
		if depth >= minDepth then
			local soft = softLimit
			if stable >= 5 then
				soft = soft * 0.55
			elseif stable >= 3 then
				soft = soft * 0.75
			end
			if scoreDrop >= 30 then soft = math.min(soft * 1.6, hardLimit * 0.8) end
			if changed then soft = math.min(soft * 1.25, hardLimit * 0.8) end
			if elapsed >= soft then
				result.stop = 'soft'
				break
			end
			-- do not start an iteration that cannot finish (its work would be thrown away)
			local ratio = 2.2
			if prevIterTime and prevIterTime > 0.004 then
				ratio = iterTime / prevIterTime
				if ratio < 1.5 then ratio = 1.5 elseif ratio > 3.2 then ratio = 3.2 end
			end
			if elapsed + iterTime * ratio > soft * 1.35 then
				result.stop = 'predict'
				break
			end
			-- easy move: same best move for 2+ iterations, steady score, every alternative clearly worse
			if easyMinDepth > 0 and stable >= 2 and depth >= easyMinDepth and #rootMoves > 1 and scoreSteady(scoreHist) then
				if isEasyMove(ordered, best, depth, easyMargin, easyReduce) then
					easy = true
					result.stop = 'easy'
					break
				end
				if stopFlag then
					break
				end
			end
		end
		prevIterTime = iterTime
		if clock() >= deadline then
			break
		end
	end

	-- ---------------------------------------------------------------- phase 2: alternatives
	local lines = {}
	local cancelledNow = cancelFn ~= nil and cancelFn() == true
	if best then
		lines[1] = best
		if K > 1 and #ordered > 1 and not cancelledNow then
			local others = {}
			for _, e in ipairs(ordered) do
				if e.move ~= best.move then
					others[#others + 1] = e
				end
			end
			local K2 = math.min(K - 1, #others)
			local now = clock()
			local used = now - searchStart
			local budget = math.min(hardLimit * 0.5, math.max(0.04, used * 0.55))
			local deadline2 = now + budget
			if deadline2 > searchStart + hardLimit + 0.05 then
				deadline2 = searchStart + hardLimit + 0.05
			end
			stopFlag = false
			deadline = deadline2
			local top2 = nil
			local maxD2 = math.max(2, finalDepth - 1)
			for d = 2, maxD2 do
				local t = rootMulti(others, d, K2)
				if not t then
					break
				end
				top2 = t
				sortEntries(others)
				if clock() >= deadline2 then
					break
				end
			end
			if top2 then
				for _, e in ipairs(top2) do
					if e.score > best.score and abs(best.score) < MATE_BOUND then
						e.score = best.score - 1
					end
					lines[#lines + 1] = e
				end
			end
			-- not enough lines (time ran out): fill with the best-known remaining root moves
			if #lines < K then
				local have = {}
				for _, e in ipairs(lines) do have[e.move] = true end
				sortEntries(others)
				for _, e in ipairs(others) do
					if #lines >= K then break end
					if not have[e.move] then
						local sc = e.score
						if sc <= -INF + 1000 or sc < best.score - 2000 then sc = best.score - 150 end
						if sc > best.score then sc = best.score - 1 end
						lines[#lines + 1] = { move = e.move, score = sc, pv = { e.move } }
					end
				end
			end
		end
	end

	-- style tie-break: lines within a few centipawns of the best get a small style bonus, then re-rank
	if #lines > 1 and styleName ~= "Normal" then
		local margin = 12
		local topScore = lines[1].score
		for _, entry in ipairs(lines) do
			if entry.score >= topScore - margin and abs(entry.score) < MATE_BOUND then
				entry.score = entry.score + rootBonus(entry.move)
			end
		end
		sortEntries(lines)
	end

	local bookRejected = false
	if bookMove and #lines > 0 then
		local topScore = lines[1].score
		local at = nil
		for j, entry in ipairs(lines) do
			if entry.move == bookMove then at = j break end
		end
		local chosen
		if at then
			chosen = lines[at]
		else
			-- the book move was not among the searched lines: score it with a short search
			stopFlag = false
			deadline = clock() + 0.05
			local e = { move = bookMove, score = -INF }
			local entry2, sc2, pv2 = rootWindow({ e }, math.max(3, math.min(finalDepth, 5)), -INF, INF)
			if entry2 then
				chosen = { move = bookMove, score = sc2, pv = pv2 }
			else
				chosen = { move = bookMove, score = topScore - 10, pv = { bookMove } }
			end
		end
		-- the engine's own evaluation has the last word: gambit lines are accepted up to the style's
		-- gambit margin, ordinary book moves only when they are close to the best move
		local margin = bookGambit and style.gambit or 100
		-- styles that do not love gambits only play one when the engine itself ranks it first
		local needsConsensus = bookGambit and style.gambit < 120 and at ~= 1
		if needsConsensus or abs(topScore) >= MATE_BOUND or chosen.score < topScore - margin then
			bookRejected = true
		else
			if at then
				table.remove(lines, at)
			elseif #lines >= K then
				table.remove(lines)
			end
			if chosen.score < topScore then
				chosen.score = topScore -- keep the book move on top
			end
			table.insert(lines, 1, chosen)
			result.book = true
			if result.gambit and result.gambit.uci == bookUci then
				result.gambitPlayed = true
			end
		end
	end
	if bookRejected and not opts._retry then
		-- not trusting the book here: run a normal full-strength search instead
		local o = {}
		for k, v in pairs(opts) do o[k] = v end
		o.useBook, o._retry = false, true
		local again = searchCore(o)
		again.opening = result.opening
		again.gambit = result.gambit
		again.bookRejected = true
		return again
	end

	for j, entry in ipairs(lines) do
		local uci = {}
		for k2, mv in ipairs(entry.pv) do uci[k2] = moveToUci(mv) end
		result.lines[j] = { uci = moveToUci(entry.move), score = entry.score, depth = result.depth, pv = uci }
	end
	result.nodes = nodes
	result.elapsed = clock() - searchStart
	result.nps = result.elapsed > 0 and floor(nodes / result.elapsed) or 0
	result.cancelled = cancelFn ~= nil and cancelFn() == true
	result.timedOut = (not result.cancelled) and clock() >= deadline
	result.easy = easy
	result.seldepth = selDepth
	return result
end

------------------------------------------------------------------------------------------------
-- public entry point (guards the shared board state against overlapping searches)
------------------------------------------------------------------------------------------------
local running = false

function Claude1.isRunning()
	-- a search whose thread died (no heartbeat for 3 s) no longer counts as running
	return running and (clock() - lastBeat) < 3
end

function Claude1.search(opts)
	if Claude1.isRunning() then
		return { lines = {}, depth = 0, nodes = 0, elapsed = 0, nps = 0, busy = true }
	end
	running = true
	lastBeat = clock()
	local ok, result = pcall(searchCore, opts)
	running = false
	if not ok then
		return { lines = {}, depth = 0, nodes = 0, elapsed = 0, nps = 0, error = tostring(result) }
	end
	return result
end

------------------------------------------------------------------------------------------------
-- utilities (tests / host integration)
------------------------------------------------------------------------------------------------
local function perftRec(depth, list)
	if depth == 0 then
		return 1
	end
	local pseudo = MV[depth + 70] or {}
	MV[depth + 70] = pseudo
	local n = generate(pseudo, false)
	local total = 0
	local chk = inCheck()
	for i = 1, n do
		local m = pseudo[i]
		if makeMove(m, chk) then
			total = total + perftRec(depth - 1)
			unmakeMove(m)
		end
	end
	return total
end

function Claude1.perft(fen, depth)
	if Claude1.isRunning() or not setFen(fen) then
		return nil
	end
	return perftRec(depth)
end

function Claude1.legalMoves(fen)
	if Claude1.isRunning() or not setFen(fen) then
		return nil
	end
	local out = {}
	for i, m in ipairs(legalRootMoves()) do
		out[i] = moveToUci(m)
	end
	return out
end

function Claude1.evaluate(fen, styleOverride)
	if Claude1.isRunning() or not setFen(fen) then
		return nil
	end
	style = STYLE_PARAMS[styleOverride or "Normal"] or STYLE_PARAMS.Normal
	rootSide = side
	local dmg, deg, scale = dynamicTerms()
	if not dmg then
		return 0
	end
	return whiteTotal(dmg, deg, scale)
end

function Claude1.positionKey(fen)
	if Claude1.isRunning() or not setFen(fen) then
		return nil
	end
	return h1 .. "_" .. h2
end

function Claude1.clearHash()
	for i = 1, TT_SIZE do
		ttKey[i], ttMove[i], ttScore[i], ttDepth[i], ttFlag[i] = 0, 0, 0, -1, 0
	end
	for i = 0, 32767 do
		HISTORY[i] = 0
	end
end

local function toFen()
	local rows = {}
	for r = 7, 0, -1 do
		local row, empty = {}, 0
		for f = 0, 7 do
			local p = board[sqOf(r, f)]
			if p == 0 then
				empty = empty + 1
			else
				if empty > 0 then row[#row + 1] = tostring(empty); empty = 0 end
				row[#row + 1] = PIECE_FEN[p]
			end
		end
		if empty > 0 then row[#row + 1] = tostring(empty) end
		rows[#rows + 1] = table.concat(row)
	end
	local c = ""
	if band(castle, 1) ~= 0 then c = c .. "K" end
	if band(castle, 2) ~= 0 then c = c .. "Q" end
	if band(castle, 4) ~= 0 then c = c .. "k" end
	if band(castle, 8) ~= 0 then c = c .. "q" end
	if c == "" then c = "-" end
	return table.concat(rows, "/") .. " " .. (side == 1 and "w" or "b") .. " " .. c .. " "
		.. (ep ~= 0 and sqName(ep) or "-") .. " " .. tostring(half) .. " " .. tostring(fullmove)
end

-- returns the FEN after playing `uci` from `fen`, or nil if the move is not legal
function Claude1.applyMove(fen, uci)
	if Claude1.isRunning() or not setFen(fen) then
		return nil
	end
	for _, m in ipairs(legalRootMoves()) do
		if moveToUci(m) == uci then
			local mover = side
			makeMove(m)
			if mover == 2 then fullmove = fullmove + 1 end
			return toFen()
		end
	end
	return nil
end

-- "checkmate" | "stalemate" | "fifty" | "insufficient" | nil
function Claude1.gameState(fen)
	if Claude1.isRunning() or not setFen(fen) then
		return nil
	end
	if #legalRootMoves() == 0 then
		return inCheck() and "checkmate" or "stalemate"
	end
	if half >= 100 then
		return "fifty"
	end
	local pawns, minors, heavy = 0, 0, 0
	for r = 0, 7 do
		for f = 0, 7 do
			local t = PTYPE[board[sqOf(r, f)]]
			if t == 1 then pawns = pawns + 1 elseif t == 2 or t == 3 then minors = minors + 1 elseif t == 4 or t == 5 then heavy = heavy + 1 end
		end
	end
	if pawns == 0 and heavy == 0 and minors <= 1 then
		return "insufficient"
	end
	return nil
end
return Claude1
end)()

local GENV = getgenv()
GENV.__RoCheeseGen = (GENV.__RoCheeseGen or 0) + 1
local GEN = GENV.__RoCheeseGen

local CFG = {
	W = 344,
	H = 282,
	MARGIN = 14,
	TOP = 84,
	STYLE = "Normal", -- Claude 4 style: Normal (pure strength), Aggressive, Defensive, Passive, Tal, ...
	ENGINE_SOFT = 0.30, -- seconds Claude may think per review position (hard limit is ENGINE_HARD)
	ENGINE_HARD = 1.00,
	HINT_SOFT = 0.60, -- seconds for the move hint on your turn
	HINT_HARD = 1.80,
	CACHE_MAX = 300,
	ARROW_1 = Color3.fromRGB(129, 182, 76),
	ARROW_2 = Color3.fromRGB(96, 156, 240),
	ARROW_3 = Color3.fromRGB(240, 200, 70),
}

local RUNTIME = GENV.__RoCheese or {}
RUNTIME.SHOW_ARROW = RUNTIME.SHOW_ARROW ~= false
RUNTIME.MINIMIZED = RUNTIME.MINIMIZED == true
RUNTIME.REVIEW = RUNTIME.REVIEW ~= false
GENV.__RoCheese = RUNTIME

local ARROW_KEYS = { "rc1", "rc2", "rc3" }

local S = {
	ply = -1,
	sessionId = nil,
	token = 0,
	requested = false,
	busy = false,
	lines = {}, -- { {uci=, san=, score=}, ... } best first
	score = 0,
	depth = 0,
	status = "loading",
}
GENV.__RoCheeseState = S

local LIVE = _G.STATE

local function alive()
	if GENV.__RoCheeseGen ~= GEN then
		return false
	end
	if typeof(LIVE) == "table" and type(LIVE.alive) == "function" then
		return LIVE.alive()
	end
	return true
end

local function cleanup(fn)
	if typeof(LIVE) == "table" and type(LIVE.onCleanup) == "function" then
		LIVE.onCleanup(fn)
	end
end

-- board ------------------------------------------------------------------------------------

local function clearArrows()
	local board = App.board
	if not board or type(board.setArrow) ~= "function" then
		return
	end
	for _, key in ARROW_KEYS do
		pcall(function()
			board:setArrow(key, nil)
			board:setTint(key, nil)
		end)
	end
end

local function drawArrow(key, uci, color, tint)
	local board = App.board
	if not board then
		return
	end
	local from = Engine.algToIndex64(uci:sub(1, 2))
	local to = Engine.algToIndex64(uci:sub(3, 4))
	if not from or not to then
		return
	end
	pcall(function()
		board:setArrow(key, from, to, color, 0.12)
		if tint then
			board:setTint(key, to, color, 0.26)
		end
	end)
end

-- chess helpers ---------------------------------------------------------------------------

local function buildEngine(startFen, moves)
	local engine = Engine.new(startFen)
	for _, uci in ipairs(moves) do
		local mv = engine:moveFromUci(uci)
		if not mv then
			return nil
		end
		engine:play(mv)
	end
	return engine
end

local function sanOf(engine, uci)
	if not engine or not uci then
		return nil
	end
	local want = string.lower(uci)
	for _, mv in engine:legalMoves() do
		local u = engine:moveToUci(mv)
		if u and string.lower(u) == want then
			return engine:moveToSan(mv)
		end
	end
	return nil
end

-- every legal move of the position except those in `exclude` (lower-case uci set)
local function legalUcis(engine, exclude)
	local out = {}
	for _, mv in engine:legalMoves() do
		local u = engine:moveToUci(mv)
		if u and not exclude[string.lower(u)] then
			table.insert(out, string.lower(u))
		end
	end
	return out
end

-- Claude 4 access layer ---------------------------------------------------------------------
local engineBusy = false

-- The engine owns one shared board, so searches are serialised.
local function engineSearch(fen, opts)
	local waited = os.clock()
	while engineBusy or Claude1.isRunning() do
		if not alive() or os.clock() - waited > 8 then
			return nil
		end
		task.wait(0.01)
	end
	engineBusy = true
	local ok, res = pcall(function()
		return Claude1.search({
			fen = fen,
			timeLimit = opts.hard,
			softLimit = opts.soft,
			minDepth = opts.minDepth or 4,
			multiPV = opts.multiPV or 1,
			style = CFG.STYLE,
			useBook = false,
			onlyMoves = opts.onlyMoves,
			easyMinDepth = 6,
			qchecks = true,
			singular = true,
			yield = task.wait,
			yieldMin = 0.012,
			yieldMax = 0.030,
			cancel = function()
				return not alive()
			end,
		})
	end)
	engineBusy = false
	if ok and type(res) == "table" and res.lines and #res.lines > 0 then
		S.apiError = nil
		return res
	end
	S.apiError = ok and "no move" or tostring(res)
	return nil
end

-- Claude reports side-to-move centipawns / mates (+-(30000 - plies)); the rest of this script
-- works with white-centric evals, so convert once here.
local function toApiData(fen, line, res)
	local whiteToMove = string.match(fen, "^%S+ (%a)") == "w"
	local score = line.score
	local d = { move = line.uci, depth = res.depth }
	if math.abs(score) > 29700 then
		local n = math.ceil((30000 - math.abs(score)) / 2)
		local m = (score > 0) and n or -n
		d.mate = whiteToMove and m or -m
	else
		d.centipawns = whiteToMove and score or -score
	end
	return d
end

-- one evaluation of a position (optionally restricted to some root moves, as "uci uci ...")
local function queryApi(fen, searchmoves, budget)
	local only = nil
	if searchmoves and searchmoves ~= "" then
		only = {}
		for uci in string.gmatch(searchmoves, "%S+") do
			only[uci] = true
		end
	end
	local res = engineSearch(fen, {
		hard = budget or CFG.ENGINE_HARD,
		soft = budget and budget * 0.6 or CFG.ENGINE_SOFT,
		onlyMoves = only,
	})
	if not res then
		return nil
	end
	return toApiData(fen, res.lines[1], res)
end

-- centipawns from white's side; mate encoded like the game's eval bar (30000 - 100 * moves)
local function scoreOf(d)
	local mate = tonumber(d.mate)
	if mate and mate ~= 0 then
		local v = 30000 - math.abs(mate) * 100
		return mate > 0 and v or -v
	end
	local cp = tonumber(d.centipawns)
	if cp then
		return cp
	end
	return (tonumber(d.eval) or 0) * 100
end

local function lineFrom(d, engine)
	local uci = string.lower(d.move)
	return {
		uci = uci,
		san = (type(d.san) == "string" and d.san) or sanOf(engine, uci),
		score = scoreOf(d),
		depth = tonumber(d.depth) or 0,
	}
end

-- shared single-position eval (used by hints AND review, so each position is asked once) ----

local evalCache = {}
local evalCount = 0
local evalPending = {}

local function evalPosition(fen)
	local hit = evalCache[fen]
	if hit then
		return hit
	end
	if evalPending[fen] then
		local t0 = os.clock()
		while evalPending[fen] and os.clock() - t0 < 10 and alive() do
			task.wait(0.05)
		end
		return evalCache[fen]
	end
	evalPending[fen] = true
	local d = queryApi(fen)
	evalPending[fen] = nil
	if d then
		if evalCount >= 600 then
			evalCache = {}
			evalCount = 0
		end
		evalCount += 1
		evalCache[fen] = d
	end
	return d
end

local function analysePosition(startFen, moves, wantPly, token)
	local engine = buildEngine(startFen, moves)
	if not engine then
		S.busy = false
		S.status = "could not rebuild position"
		return
	end
	local fen = engine:getFen()

	local hit = cache[fen]
	if hit then
		S.lines = hit
		S.score = hit[1].score
		S.depth = hit[1].depth
		S.status = "Claude 4 (cached)"
		S.busy = false
		return
	end

	local function stale()
		if not alive() or S.token ~= token then
			return true
		end
		local live = App.session
		return not live or #live.ucis ~= wantPly
	end

	-- the best three moves from a single Claude 4 search
	local res = engineSearch(fen, { hard = CFG.HINT_HARD, soft = CFG.HINT_SOFT, minDepth = 5, multiPV = 3 })
	if stale() then
		return
	end
	local lines = {}
	if res then
		for i, ln in ipairs(res.lines) do
			lines[i] = lineFrom(toApiData(fen, ln, res), engine)
		end
		S.status = string.format("Claude 4 | depth %d | %d nodes", res.depth, res.nodes)
		-- share the evaluation with the review so this position is not searched twice
		evalCount += 1
		evalCache[fen] = toApiData(fen, res.lines[1], res)
	else
		-- Claude failed (should not happen): fall back to the game's own bot, best move only
		local ok, r = pcall(Bot.analyse, startFen, moves, 0.8, 16)
		if ok and type(r) == "table" and r.best then
			lines[1] = {
				uci = string.lower(r.best),
				san = sanOf(engine, r.best),
				score = tonumber(r.score) or 0,
				depth = tonumber(r.depth) or 0,
			}
			S.status = "Claude 4 failed (" .. tostring(S.apiError or "?") .. ") - game bot"
		else
			S.busy = false
			S.status = "engine failed"
			return
		end
	end
	S.lines = lines
	S.score = lines[1].score
	S.depth = lines[1].depth
	S.busy = false
	cachePut(fen, lines)
end

-- live game review ------------------------------------------------------------------------
-- Every move is judged by how much win chance the mover lost compared with Stockfish's best
-- move (win% from the engine eval, same curve Lichess uses). Needs one API call per position.
--   Brilliant  best-or-equal move that gives up a piece the engine could take, yet stays fine
--   Great      best move where the next-best move is clearly worse
--   Best / Excellent / Good / Inaccuracy / Mistake / Blunder  by win% lost (<2 / <10 / <20 / <30 / 30+)
--   Miss       you failed to punish the opponent's mistake or blunder
-- The coloured badge on the destination square shows the same grade (!!, !, ?!, ?, ??).
-- Brilliant and Great are heuristics, so treat them as a guide, not as a verdict.

local CLS = {
	brilliant = { label = "Brilliant", short = "Brilliant", sym = "!!", color = Color3.fromRGB(38, 194, 186) },
	great = { label = "Great", short = "Great", sym = "!", color = Color3.fromRGB(92, 139, 217) },
	best = { label = "Best", short = "Best", sym = "", color = Color3.fromRGB(129, 182, 76) },
	excellent = { label = "Excellent", short = "Excel", sym = "", color = Color3.fromRGB(160, 196, 80) },
	good = { label = "Good", short = "Good", sym = "", color = Color3.fromRGB(150, 160, 140) },
	inaccuracy = { label = "Inaccuracy", short = "Inacc", sym = "?!", color = Color3.fromRGB(240, 200, 70) },
	mistake = { label = "Mistake", short = "Mistake", sym = "?", color = Color3.fromRGB(240, 150, 60) },
	miss = { label = "Miss", short = "Miss", sym = "", color = Color3.fromRGB(232, 122, 112) },
	blunder = { label = "Blunder", short = "Blunder", sym = "??", color = Color3.fromRGB(215, 70, 60) },
	forced = { label = "Forced", short = "Forced", sym = "", color = Color3.fromRGB(150, 156, 168) },
}

local R = { sid = nil, plies = {}, busy = false }
GENV.__RoCheeseReview = R

local secondCache = {}

local function winPct(cp)
	cp = math.clamp(cp, -1000, 1000)
	return 50 + 50 * (2 / (1 + math.exp(-0.00368208 * cp)) - 1)
end

local PIECE_VALUE = { p = 1, n = 3, b = 3, r = 5, q = 9, k = 0 }

-- piece letter (lower case) on a square like "e4" in a FEN, or nil
local function pieceAt(fen, sq)
	local file = string.byte(sq, 1) - 96
	local rank = tonumber(string.sub(sq, 2, 2))
	if not rank or file < 1 or file > 8 or rank < 1 or rank > 8 then
		return nil
	end
	local placement = string.match(fen, "^(%S+)")
	local r = 8
	for row in string.gmatch(placement, "[^/]+") do
		if r == rank then
			local f = 1
			for ch in string.gmatch(row, ".") do
				local n = tonumber(ch)
				if n then
					f += n
				else
					if f == file then
						return string.lower(ch)
					end
					f += 1
				end
			end
			return nil
		end
		r -= 1
	end
	return nil
end

-- fens[i] = position before ply i, fens[i+1] = after it; legal[i] = number of legal moves there
local function buildPositions(startFen, moves)
	local engine = Engine.new(startFen)
	local fens, legal = {}, {}
	local function snap()
		table.insert(fens, engine:getFen())
		local n = 0
		for _ in engine:legalMoves() do
			n += 1
		end
		table.insert(legal, n)
	end
	snap()
	for _, uci in ipairs(moves) do
		local mv = engine:moveFromUci(uci)
		if not mv then
			return nil
		end
		engine:play(mv)
		snap()
	end
	return fens, legal
end

local function isSacrifice(uci, fenBefore, replyUci)
	if #uci ~= 4 or not replyUci then
		return false
	end
	local mine = pieceAt(fenBefore, string.sub(uci, 1, 2))
	local pv = mine and PIECE_VALUE[mine] or 0
	if pv < 3 then
		return false
	end
	local taken = pieceAt(fenBefore, string.sub(uci, 3, 4))
	local cv = taken and PIECE_VALUE[taken] or 0
	-- the engine's best reply lands on my piece's square: it can win it
	return string.sub(replyUci, 3, 4) == string.sub(uci, 3, 4) and pv - cv >= 3
end

local function secondBest(fenBefore, bestUci)
	local hit = cache[fenBefore]
	if hit and hit[2] then
		return hit[2].score
	end
	if secondCache[fenBefore] ~= nil then
		return secondCache[fenBefore] or nil
	end
	local eng = Engine.new(fenBefore)
	local rest = legalUcis(eng, { [bestUci] = true })
	if #rest == 0 then
		secondCache[fenBefore] = false
		return nil
	end
	local d = queryApi(fenBefore, table.concat(rest, " "))
	if not d then
		return nil
	end
	local sc = scoreOf(d)
	secondCache[fenBefore] = sc
	return sc
end

local function reviewPly(ply, uci, fenBefore, fenAfter, legalBefore, legalAfter, prev, san)
	local mover = (ply % 2 == 1) and 1 or -1 -- 1 = white
	local rec = { ply = ply, uci = uci, san = san, mover = mover, drop = 0 }

	if legalBefore <= 1 then
		rec.cls = "forced"
		return rec
	end
	local d0 = evalPosition(fenBefore)
	if not d0 then
		return nil
	end
	if legalAfter == 0 then
		rec.cls = "best" -- the move ended the game
		return rec
	end
	local d1 = evalPosition(fenAfter)
	if not d1 then
		return nil
	end

	local s0, s1 = scoreOf(d0), scoreOf(d1)
	local before = winPct(mover == 1 and s0 or -s0)
	local after = winPct(mover == 1 and s1 or -s1)
	local drop = math.max(0, before - after)
	local best = string.lower(d0.move)
	local isBest = (uci == best) or drop <= 0.3

	rec.drop = drop
	rec.evalAfter = s1

	if drop < 2 and before < 85 and after >= 40 and isSacrifice(uci, fenBefore, string.lower(d1.move or "")) then
		rec.cls = "brilliant"
	elseif isBest then
		rec.cls = "best"
		if uci == best and before < 90 and legalBefore > 2 then
			local second = secondBest(fenBefore, best)
			if second and before - winPct(mover == 1 and second or -second) >= 15 then
				rec.cls = "great"
			end
		end
	elseif drop < 2 then
		rec.cls = "excellent"
	elseif drop < 10 then
		rec.cls = "good"
	elseif drop < 20 then
		rec.cls = "inaccuracy"
	elseif drop < 30 then
		rec.cls = "mistake"
	else
		rec.cls = "blunder"
	end

	if (rec.cls == "inaccuracy" or rec.cls == "mistake") and before >= 60 and prev
		and (prev.cls == "mistake" or prev.cls == "blunder")
	then
		rec.cls = "miss"
	end
	return rec
end

-- returns how long to wait before the next pass
local function reviewStep()
	local session = App.session
	if not session or not RUNTIME.REVIEW then
		R.busy = false
		return 0.5
	end
	if session.id ~= R.sid then
		R.sid = session.id
		R.plies = {}
		secondCache = {}
	end
	local moves = table.clone(session.ucis)
	local n = #moves

	-- keep reviewed plies that still match the game (handles takebacks / new games)
	local keep = 0
	while keep < #R.plies and keep < n and R.plies[keep + 1].uci == moves[keep + 1] do
		keep += 1
	end
	for j = #R.plies, keep + 1, -1 do
		R.plies[j] = nil
	end
	if keep >= n then
		R.busy = false
		return 0.4
	end

	local fens, legal = buildPositions(session.startFen, moves)
	if not fens then
		return 1
	end
	R.busy = true
	for ply = keep + 1, n do
		local live = App.session
		if not alive() or not RUNTIME.REVIEW or not live or live.id ~= R.sid then
			return 0.2
		end
		local san = session.sans and session.sans[ply]
		local rec = reviewPly(ply, moves[ply], fens[ply], fens[ply + 1], legal[ply], legal[ply + 1], R.plies[ply - 1], san)
		if not rec then
			return 2.5 -- API hiccup: back off and retry this ply
		end
		R.plies[ply] = rec
		task.wait(0.1)
	end
	R.busy = false
	return 0.3
end

-- move badges: small coloured circle on the corner of the destination square ----------------
-- (the "!!" / "??" popups). Placed over the game's board GUI, found by looking at App.board.

local BADGE_TEXT = {
	brilliant = "!!",
	great = "!",
	best = "★",
	excellent = "✓",
	good = "✓",
	inaccuracy = "?!",
	mistake = "?",
	miss = "✕",
	blunder = "??",
}

local badge = nil
local badgeLabel = nil
local boardFrameCache = nil
local dumped = false

local function findBoardFrame()
	if boardFrameCache and boardFrameCache:IsDescendantOf(game) then
		return boardFrameCache
	end
	boardFrameCache = nil
	local b = App.board
	if type(b) ~= "table" then
		return nil
	end
	local bestFrame, bestArea = nil, 0
	for _, v in pairs(b) do
		if typeof(v) == "Instance" and v:IsA("GuiObject") then
			local sz = v.AbsoluteSize
			-- the board is the big, square-ish GUI object
			if sz.X > 100 and math.abs(sz.X - sz.Y) <= sz.X * 0.03 and sz.X * sz.Y > bestArea then
				bestFrame, bestArea = v, sz.X * sz.Y
			end
		end
	end
	if bestFrame then
		boardFrameCache = bestFrame
		return bestFrame
	end
	if not dumped then
		dumped = true
		local parts = {}
		for k, v in pairs(b) do
			table.insert(parts, tostring(k) .. ":" .. typeof(v))
		end
		warn("[rocheese] badge: board GUI not found. App.board fields: " .. table.concat(parts, ", "))
	end
	return nil
end

local function boardFlipped(session)
	local b = App.board
	for _, k in ipairs({ "flipped", "flip", "isFlipped", "reversed" }) do
		if type(b[k]) == "boolean" then
			return b[k]
		end
	end
	return session ~= nil and session.myColor == -1
end

local function hideBadge()
	if badge then
		badge.Visible = false
	end
end

local function showBadge(rec, session)
	local sym = BADGE_TEXT[rec.cls]
	local info = CLS[rec.cls]
	local frame = sym and info and findBoardFrame()
	local host = frame and frame:FindFirstAncestorOfClass("ScreenGui")
	local to = Engine.algToIndex64(string.sub(rec.uci, 3, 4))
	if not host or not to then
		hideBadge()
		return
	end

	if not badge or badge.Parent ~= host then
		if badge then
			badge:Destroy()
		end
		badge = Instance.new("Frame")
		badge.Name = "RoCheeseBadge"
		badge.BorderSizePixel = 0
		badge.ZIndex = 200
		badge.Parent = host
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(1, 0)
		corner.Parent = badge
		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.fromRGB(255, 255, 255)
		stroke.Thickness = 1.5
		stroke.Transparency = 0.25
		stroke.Parent = badge
		badgeLabel = Instance.new("TextLabel")
		badgeLabel.BackgroundTransparency = 1
		badgeLabel.Size = UDim2.fromScale(1, 1)
		badgeLabel.Font = Enum.Font.GothamBlack
		badgeLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
		badgeLabel.TextScaled = true
		badgeLabel.ZIndex = 201
		badgeLabel.Parent = badge
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0.12, 0)
		pad.PaddingRight = UDim.new(0.12, 0)
		pad.PaddingTop = UDim.new(0.14, 0)
		pad.PaddingBottom = UDim.new(0.14, 0)
		pad.Parent = badgeLabel
	end

	-- square position: index 1 = a1, 64 = h8; flipped board puts black at the bottom
	local file = (to - 1) % 8
	local rank = math.floor((to - 1) / 8)
	local col, row = file, 7 - rank
	if boardFlipped(session) then
		col, row = 7 - file, rank
	end
	local size = frame.AbsoluteSize.X
	local sq = size / 8
	local diameter = math.max(14, sq * 0.36)
	local origin = frame.AbsolutePosition - host.AbsolutePosition
	local cx = origin.X + col * sq + sq * 0.86
	local cy = origin.Y + row * sq + sq * 0.14

	badge.Size = UDim2.fromOffset(diameter, diameter)
	badge.Position = UDim2.fromOffset(cx - diameter / 2, cy - diameter / 2)
	badge.BackgroundColor3 = info.color
	badgeLabel.Text = sym
	badge.Visible = true
end

local function clearMark()
	local board = App.board
	if board and type(board.setTint) == "function" then
		pcall(function()
			board:setTint("rcr", nil)
		end)
	end
	hideBadge()
end

local function drawMark(rec, session)
	local board = App.board
	local info = CLS[rec.cls]
	if not board or not info then
		return
	end
	local to = Engine.algToIndex64(string.sub(rec.uci, 3, 4))
	if to then
		pcall(function()
			board:setTint("rcr", to, info.color, 0.38)
		end)
	end
	local ok, err = pcall(showBadge, rec, session)
	if not ok then
		hideBadge()
	end
end

cleanup(function()
	if badge then
		badge:Destroy()
		badge = nil
	end
end)

local function hex(c)
	return "#" .. c:ToHex()
end

-- accuracy per side (Lichess curve) and the player's own class counts
local function summarise(session)
	local my = session and session.myColor or 1
	local acc = { [1] = { sum = 0, n = 0 }, [-1] = { sum = 0, n = 0 } }
	local counts = {}
	for _, rec in ipairs(R.plies) do
		if rec.cls ~= "forced" then
			local a = acc[rec.mover]
			a.sum += math.clamp(103.1668 * math.exp(-0.04354 * rec.drop) - 3.1669, 0, 100)
			a.n += 1
		end
		if rec.mover == my then
			counts[rec.cls] = (counts[rec.cls] or 0) + 1
		end
	end
	local function pct(a)
		return a.n > 0 and string.format("%d%%", math.floor(a.sum / a.n + 0.5)) or "-"
	end
	return pct(acc[my]), pct(acc[-my]), counts
end

local function countRow(counts, keys)
	local parts = {}
	for _, k in ipairs(keys) do
		local info = CLS[k]
		table.insert(
			parts,
			string.format('<font color="%s">%s %d</font>', hex(info.color), info.short, counts[k] or 0)
		)
	end
	return table.concat(parts, "  ")
end

-- gui -------------------------------------------------------------------------------------

local TweenService = game:GetService("TweenService")

local GUI = {
	W = 300,
	HEADER = 38,
	BODY = 330,
	PAD = 14,
}

local gui = nil
local panel = nil
local body = nil
local rows = {}
local btns = {}
local dot = nil
local miniBtn = nil
local dragged = false
local lastEval = nil

local C_BG = Color3.fromRGB(20, 21, 26)
local C_HEAD = Color3.fromRGB(28, 30, 37)
local C_IDLE = Color3.fromRGB(40, 43, 52)
local C_ON = Color3.fromRGB(52, 104, 60)
local C_TXT = Color3.fromRGB(236, 238, 241)
local C_DIM = Color3.fromRGB(150, 156, 168)
local C_ACC = Color3.fromRGB(255, 170, 0)

local refreshButtons, copyPosition, startBotGame, setMinimized

local function panelHeight()
	return RUNTIME.MINIMIZED and GUI.HEADER or (GUI.HEADER + GUI.BODY)
end

local function round(inst, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = inst
	return c
end

local function mkText(parent, x, y, w, h, size, color, bold)
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Size = UDim2.fromOffset(w, h)
	t.Position = UDim2.fromOffset(x, y)
	t.Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham
	t.TextSize = size
	t.TextColor3 = color
	t.TextXAlignment = Enum.TextXAlignment.Left
	t.TextYAlignment = Enum.TextYAlignment.Center
	t.TextTruncate = Enum.TextTruncate.AtEnd
	t.Text = ""
	t.Parent = parent
	return t
end

local function mkButton(parent, x, y, w, h, text, onClick)
	local b = Instance.new("TextButton")
	b.BackgroundColor3 = C_IDLE
	b.BorderSizePixel = 0
	b.AutoButtonColor = false
	b.Size = UDim2.fromOffset(w, h)
	b.Position = UDim2.fromOffset(x, y)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 12
	b.TextColor3 = C_TXT
	b.Text = text
	b.Parent = parent
	round(b, 7)
	local s = Instance.new("UIStroke")
	s.Color = Color3.fromRGB(255, 255, 255)
	s.Thickness = 1
	s.Transparency = 0.88
	s.Parent = b
	b.MouseButton1Click:Connect(onClick)
	b.MouseEnter:Connect(function()
		s.Transparency = 0.5
	end)
	b.MouseLeave:Connect(function()
		s.Transparency = 0.88
	end)
	return b
end

local function mkDot(parent, x, y, size, color)
	local d = Instance.new("Frame")
	d.BackgroundColor3 = color
	d.BorderSizePixel = 0
	d.Size = UDim2.fromOffset(size, size)
	d.Position = UDim2.fromOffset(x, y)
	d.Parent = parent
	round(d, size)
	return d
end

local function mkSeparator(parent, y)
	local sep = Instance.new("Frame")
	sep.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	sep.BackgroundTransparency = 0.9
	sep.BorderSizePixel = 0
	sep.Size = UDim2.fromOffset(GUI.W - GUI.PAD * 2, 1)
	sep.Position = UDim2.fromOffset(GUI.PAD, y)
	sep.Parent = parent
	return sep
end

local function setBtn(b, on, text)
	b.BackgroundColor3 = on and C_ON or C_IDLE
	b.Text = text
end

local function buildGui()
	local playerGui = LocalPlayer:WaitForChild("PlayerGui")
	local old = playerGui:FindFirstChild("RoCheesePanel")
	if old then
		old:Destroy()
	end

	gui = Instance.new("ScreenGui")
	gui.Name = "RoCheesePanel"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 999
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = playerGui

	panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.BackgroundColor3 = C_BG
	panel.BackgroundTransparency = 0.03
	panel.BorderSizePixel = 0
	panel.ClipsDescendants = true
	panel.Size = UDim2.fromOffset(GUI.W, panelHeight())
	panel.Position = UDim2.fromOffset(1920 - GUI.W - CFG.MARGIN, CFG.TOP)
	panel.Parent = gui
	round(panel, 12)

	local stroke = Instance.new("UIStroke")
	stroke.Color = C_ACC
	stroke.Thickness = 1
	stroke.Transparency = 0.5
	stroke.Parent = panel

	-- header: always visible, drag handle, minimize button ---------------------------------
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundColor3 = C_HEAD
	header.BorderSizePixel = 0
	header.Size = UDim2.fromOffset(GUI.W, GUI.HEADER)
	header.Active = true
	header.Parent = panel

	rows.title = mkText(header, GUI.PAD, 0, 104, GUI.HEADER, 14, C_ACC, true)
	rows.title.Text = "ROCHESS"
	rows.mini = mkText(header, 98, 0, 126, GUI.HEADER, 12, C_TXT, true)
	dot = mkDot(header, GUI.W - 70, (GUI.HEADER - 9) / 2, 9, C_DIM)

	miniBtn = mkButton(header, GUI.W - 40, 7, 26, 24, "-", function()
		setMinimized(not RUNTIME.MINIMIZED)
	end)
	miniBtn.TextSize = 16

	-- body: everything that hides when minimized -------------------------------------------
	body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.Size = UDim2.fromOffset(GUI.W, GUI.BODY)
	body.Position = UDim2.fromOffset(0, GUI.HEADER)
	body.Visible = not RUNTIME.MINIMIZED
	body.Parent = panel

	local inner = GUI.W - GUI.PAD * 2

	rows.status = mkText(body, GUI.PAD, 8, inner, 14, 11, C_DIM)
	rows.eval = mkText(body, GUI.PAD, 26, inner, 22, 14, C_TXT, true)

	local arrowColors = { CFG.ARROW_1, CFG.ARROW_2, CFG.ARROW_3 }
	local rowKeys = { "l1", "l2", "l3" }
	for i = 1, 3 do
		local y = 56 + (i - 1) * 24
		mkDot(body, GUI.PAD, y + 7, 9, arrowColors[i])
		rows[rowKeys[i]] = mkText(body, GUI.PAD + 18, y, inner - 18, 22, i == 1 and 13 or 12, i == 1 and C_TXT or C_DIM, i == 1)
	end

	mkSeparator(body, 132)
	rows.rev = mkText(body, GUI.PAD, 138, inner, 22, 13, C_TXT, true)
	rows.acc = mkText(body, GUI.PAD, 160, inner, 14, 11, C_DIM)
	rows.cnt1 = mkText(body, GUI.PAD, 178, inner, 14, 10, C_DIM)
	rows.cnt2 = mkText(body, GUI.PAD, 194, inner, 14, 10, C_DIM)
	rows.cnt1.RichText = true
	rows.cnt2.RichText = true
	rows.game = mkText(body, GUI.PAD, 212, inner, 14, 11, C_DIM)

	mkSeparator(body, 234)

	local half = math.floor((inner - 6) / 2)
	btns.arrows = mkButton(body, GUI.PAD, 244, half, 28, "ARROWS  ON", function()
		RUNTIME.SHOW_ARROW = not RUNTIME.SHOW_ARROW
		if not RUNTIME.SHOW_ARROW then
			clearArrows()
		end
		refreshButtons()
	end)
	btns.review = mkButton(body, GUI.PAD + half + 6, 244, half, 28, "REVIEW  ON", function()
		RUNTIME.REVIEW = not RUNTIME.REVIEW
		if not RUNTIME.REVIEW then
			clearMark()
		end
		refreshButtons()
	end)
	btns.copy = mkButton(body, GUI.PAD, 278, half, 28, "COPY FEN", function()
		copyPosition()
	end)
	btns.bot = mkButton(body, GUI.PAD + half + 6, 278, half, 28, "BOT GAME", function()
		startBotGame()
	end)

	rows.hint = mkText(body, GUI.PAD, 312, inner, 12, 10, Color3.fromRGB(112, 118, 128))
	rows.hint.Text = "drag header | Home arrows | Del review | End minimize"

	-- drag by the header -------------------------------------------------------------------
	local dragging = false
	local dragFrom = Vector2.zero
	local dragStart = UDim2.fromOffset(0, 0)
	header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragged = true
			dragFrom = Vector2.new(input.Position.X, input.Position.Y)
			dragStart = panel.Position
		end
	end)
	header.InputChanged:Connect(function(input)
		if not dragging then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local cam = workspace.CurrentCamera
			local vp = cam and cam.ViewportSize or Vector2.new(1920, 1080)
			local delta = Vector2.new(input.Position.X - dragFrom.X, input.Position.Y - dragFrom.Y)
			local x = math.clamp(dragStart.X.Offset + delta.X, 0, math.max(0, vp.X - GUI.W))
			local y = math.clamp(dragStart.Y.Offset + delta.Y, 0, math.max(0, vp.Y - panelHeight()))
			panel.Position = UDim2.fromOffset(x, y)
		end
	end)
	header.InputEnded:Connect(function()
		dragging = false
	end)

	cleanup(function()
		if gui then
			gui:Destroy()
			gui = nil
			panel = nil
			body = nil
		end
	end)
end

setMinimized = function(state)
	RUNTIME.MINIMIZED = state and true or false
	if not panel or not body then
		return
	end
	if miniBtn then
		miniBtn.Text = RUNTIME.MINIMIZED and "+" or "-"
	end
	if RUNTIME.MINIMIZED then
		-- collapse, then hide the body so it cannot catch clicks
		TweenService:Create(panel, TweenInfo.new(0.18, Enum.EasingStyle.Quad), {
			Size = UDim2.fromOffset(GUI.W, GUI.HEADER),
		}):Play()
		task.delay(0.18, function()
			if body and RUNTIME.MINIMIZED then
				body.Visible = false
			end
		end)
	else
		body.Visible = true
		TweenService:Create(panel, TweenInfo.new(0.18, Enum.EasingStyle.Quad), {
			Size = UDim2.fromOffset(GUI.W, GUI.HEADER + GUI.BODY),
		}):Play()
	end
end

refreshButtons = function()
	if not btns.arrows then
		return
	end
	setBtn(btns.arrows, RUNTIME.SHOW_ARROW, RUNTIME.SHOW_ARROW and "ARROWS  ON" or "ARROWS  OFF")
	setBtn(btns.review, RUNTIME.REVIEW, RUNTIME.REVIEW and "REVIEW  ON" or "REVIEW  OFF")
end

local function layoutPanel()
	if dragged or not panel or not panel.Parent then
		return
	end
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1920, 1080)
	panel.Position = UDim2.fromOffset(vp.X - GUI.W - CFG.MARGIN, CFG.TOP)
end

-- actions ---------------------------------------------------------------------------------

copyPosition = function()
	local session = App.session
	if not session then
		S.status = "no game running"
		return
	end
	local fen = session.engine:getFen()
	local sans = table.concat(session.sans, " ")
	pcall(setclipboard, fen .. "\n" .. sans)
	S.status = "fen + moves copied"
end

startBotGame = function()
	local ok, err = pcall(function()
		App.startBotGame("jasper", "white")
	end)
	S.status = ok and "practice game started" or ("bot game failed: " .. tostring(err))
end

-- hotkeys ---------------------------------------------------------------------------------

local function testApi()
	S.status = "starting Claude 4..."
	task.spawn(function()
		local t0 = os.clock()
		local d = queryApi("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", nil, 0.3)
		if d then
			S.status = string.format("Claude 4 ready (%.1fs, depth %s)", os.clock() - t0, tostring(d.depth))
		else
			S.status = "Claude 4 failed to start: " .. tostring(S.apiError or "unknown")
		end
	end)
end

local function onKey(input, processed)
	if processed or UserInputService:GetFocusedTextBox() then
		return
	end
	local code = input.KeyCode
	if code == Enum.KeyCode.Home then
		RUNTIME.SHOW_ARROW = not RUNTIME.SHOW_ARROW
		if not RUNTIME.SHOW_ARROW then
			clearArrows()
		end
		refreshButtons()
	elseif code == Enum.KeyCode.PageDown then
		testApi()
	elseif code == Enum.KeyCode.Delete then
		RUNTIME.REVIEW = not RUNTIME.REVIEW
		if not RUNTIME.REVIEW then
			clearMark()
		end
		refreshButtons()
	elseif code == Enum.KeyCode.End then
		setMinimized(not RUNTIME.MINIMIZED)
	elseif code == Enum.KeyCode.PageUp then
		if gui then
			gui.Enabled = not gui.Enabled
		end
	elseif code == Enum.KeyCode.Insert then
		copyPosition()
	end
end

local prevConn = GENV.__RoCheeseConn
if prevConn then
	pcall(function()
		prevConn:Disconnect()
	end)
end
local conn = UserInputService.InputBegan:Connect(onKey)
GENV.__RoCheeseConn = conn
cleanup(function()
	conn:Disconnect()
end)

-- eval bar -------------------------------------------------------------------------------
-- the game ships an eval bar next to the board; feeding it our score switches it on

local function pushEval(session)
	if not session or session.kind == "idle" then
		lastEval = nil
		return
	end
	if S.busy or not S.lines[1] then
		return
	end
	local score = S.score
	if lastEval == score then
		return
	end
	lastEval = score
	local mate = nil
	if math.abs(score) >= 29900 then
		mate = math.max(1, math.floor((30000 - math.abs(score)) / 100 + 0.5))
	end
	pcall(function()
		App.setEval(score, mate)
	end)
end

-- panel refresh ---------------------------------------------------------------------------

local function formatClock(ms)
	if type(ms) ~= "number" then
		return "-"
	end
	ms = math.max(0, ms)
	local total = math.floor(ms / 1000)
	return string.format("%d:%02d", math.floor(total / 60), total % 60)
end

local function evalText(score)
	local abs = math.abs(score)
	if abs >= 29900 then
		local moves = math.max(1, math.floor((30000 - abs) / 100 + 0.5))
		return string.format("M%d %s", moves, score > 0 and "white" or "black")
	end
	local pawns = score / 100
	return string.format("%s%.2f", pawns >= 0 and "+" or "", pawns)
end

local function lineText(i)
	local ln = S.lines[i]
	if not ln then
		return ""
	end
	return string.format("%d  %s   %s", i, ln.san or ln.uci, evalText(ln.score))
end

local function hintsActive(session)
	return session ~= nil and session.kind ~= "idle" and not session.over
end

local function updateReviewRows(session)
	if not rows.rev then
		return
	end
	if not RUNTIME.REVIEW then
		rows.rev.Text = "review off"
		rows.rev.TextColor3 = C_DIM
		rows.acc.Text = ""
		rows.cnt1.Text = ""
		rows.cnt2.Text = ""
		return
	end
	local last = R.plies[#R.plies]
	if last then
		local info = CLS[last.cls]
		local num = math.ceil(last.ply / 2)
		local text = string.format("%d%s %s   %s", num, last.mover == 1 and "." or "...", last.san or last.uci, info.label)
		if info.sym ~= "" then
			text ..= " " .. info.sym
		end
		if last.drop >= 5 then
			text ..= string.format("  -%d%%", math.floor(last.drop + 0.5))
		end
		rows.rev.Text = text
		rows.rev.TextColor3 = info.color
	else
		rows.rev.Text = session and "no moves reviewed yet" or "-"
		rows.rev.TextColor3 = C_DIM
	end
	local mine, theirs, counts = summarise(session)
	rows.acc.Text = string.format("Accuracy   you %s   opponent %s", mine, theirs)
	rows.cnt1.Text = countRow(counts, { "brilliant", "great", "best", "excellent" })
	rows.cnt2.Text = countRow(counts, { "good", "inaccuracy", "mistake", "miss", "blunder" })
end

local function refreshPanel(session, ply)
	if not panel or not panel.Parent then
		return
	end

	rows.status.Text = S.status
	if not session or session.kind == "idle" then
		rows.status.Text = "no game running - press BOT GAME"
	elseif not hintsActive(session) then
		rows.status.Text = "game over"
	elseif session and not session:isMyTurn() then
		rows.status.Text = "waiting for the opponent..."
	end

	if hintsActive(session) and session:isMyTurn() then
		rows.eval.Text = S.busy and "EVAL ...      DEPTH ..."
			or string.format("EVAL %s      DEPTH %d", evalText(S.score), S.depth)
		if S.busy then
			rows.l1.Text = "1  thinking..."
			rows.l2.Text = ""
			rows.l3.Text = ""
		else
			rows.l1.Text = S.lines[1] and lineText(1) or "1  -"
			rows.l2.Text = lineText(2)
			rows.l3.Text = lineText(3)
		end
	else
		rows.eval.Text = "EVAL -      DEPTH 0"
		rows.l1.Text = ""
		rows.l2.Text = ""
		rows.l3.Text = ""
	end

	local myClock, oppClock = "-", "-"
	if session and session.clocks and session.myColor then
		myClock = formatClock(session.clocks[session.myColor])
		oppClock = formatClock(session.clocks[-session.myColor])
	end
	rows.game.Text = session
			and string.format(
				"%s | ply %d | clock %s/%s",
				session.myColor == 1 and (session.white and session.white.display or "white")
					or (session.black and session.black.display or "black"),
				ply,
				myClock,
				oppClock
			)
		or "no game"

	if rows.mini then
		if hintsActive(session) and session:isMyTurn() then
			if S.busy then
				rows.mini.Text = "thinking..."
			elseif S.lines[1] then
				rows.mini.Text = string.format("%s   %s", S.lines[1].san or S.lines[1].uci, evalText(S.score))
			else
				rows.mini.Text = "-"
			end
		else
			rows.mini.Text = ""
		end
	end

	if dot then
		if S.busy then
			dot.BackgroundColor3 = C_ACC
		elseif S.lines[1] then
			dot.BackgroundColor3 = CFG.ARROW_1
		else
			dot.BackgroundColor3 = Color3.fromRGB(200, 80, 70)
		end
	end

	if RUNTIME.REVIEW and R.busy then
		rows.status.Text = rows.status.Text .. "  |  reviewing"
	end
	updateReviewRows(session)

	pushEval(session)
end

-- main loop -------------------------------------------------------------------------------

buildGui()
refreshButtons()
S.status = "ready"

GENV.__RoCheese.api = {
	copy = copyPosition,
	review = function()
		return R.plies
	end,
	state = function()
		return {
			ply = S.ply,
			lines = S.lines,
			score = S.score,
			depth = S.depth,
			status = S.status,
		}
	end,
}

task.spawn(function()
	while alive() do
		local session = App.session
		local ply = session and #session.ucis or -1
		local sid = session and session.id or nil

		if session and sid ~= S.sessionId then
			S.sessionId = sid
			S.ply = -1
			lastEval = nil
			pcall(function()
				Bot.clearTT()
			end)
		end

		if session and ply ~= S.ply then
			-- position changed: drop old hints and invalidate any request still in flight
			S.ply = ply
			S.token += 1
			S.requested = false
			S.busy = false
			S.lines = {}
			clearArrows()
		end

		-- only analyse on the player's turn
		if hintsActive(session) and session:isMyTurn() and not S.requested then
			S.requested = true
			S.busy = true
			S.status = "asking Stockfish..."
			local startFen = session.startFen
			local moves = table.clone(session.ucis)
			local token = S.token
			task.spawn(analysePosition, startFen, moves, ply, token)
		end

		if session then
			local show = RUNTIME.SHOW_ARROW
				and hintsActive(session)
				and session:isMyTurn()
				and session.viewPly == ply
			if show then
				local l1, l2, l3 = S.lines[1], S.lines[2], S.lines[3]
				if l1 then
					drawArrow(ARROW_KEYS[1], l1.uci, CFG.ARROW_1, true)
				end
				if l2 then
					drawArrow(ARROW_KEYS[2], l2.uci, CFG.ARROW_2, false)
				end
				if l3 then
					drawArrow(ARROW_KEYS[3], l3.uci, CFG.ARROW_3, false)
				end
			else
				clearArrows()
			end
		end

		if session and RUNTIME.REVIEW then
			local rec = R.plies[ply]
			if rec and session.viewPly == ply then
				drawMark(rec, session)
			else
				clearMark()
			end
		end

		refreshPanel(session, ply)
		layoutPanel()
		task.wait(0.12)
	end
end)

task.spawn(function()
	while alive() do
		local ok, wait = pcall(reviewStep)
		task.wait(ok and tonumber(wait) or 1.5)
	end
end)

cleanup(clearArrows)
cleanup(clearMark)

print("[rocheese] hints ready - Claude 4 engine (PageDown = engine self-test)")
testApi()
