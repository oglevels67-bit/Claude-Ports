--[[
    Claude 7 Beast Edition (Chess Club Edition) — Full Self-Contained Chess Engine & Hub
    Native Chess Club 3D/2D scanner & overlay hub powered by Claude 7 Beast Edition (v6.0).
    Upgraded v7.0 Beast engine: staged move picker, recapture/passed-pawn extensions, castling/pawn-storm safety,
    endgame scaling, deeper QSearch checks, multi-variation opening book, reworked live + post-game review
    (Stockfish / Lichess / Local), docked live 2D eval bar, Fair Play, & dark-glass cockpit UI.
]]

if not game:IsLoaded() then
    game.Loaded:Wait()
end

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local HttpService = game:GetService("HttpService")

if RunService:IsServer() then
    return
end

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
    error("[Claude 7 Beast] Chess Club Hub must run in a Roblox client environment.")
end

local HUB = (function()
    local envFn = rawget(_G, "getgenv")
    local env = _G
    if type(envFn) == "function" then
        local ok, res = pcall(envFn)
        if ok and type(res) == "table" then
            env = res
        end
    end

    if type(env.__Claude5ChessClubShutdown) == "function" then
        local ok, err = pcall(env.__Claude5ChessClubShutdown)
        if not ok then
            warn("[Claude 7 Beast] Previous instance cleanup warning: " .. tostring(err))
        end
    end

    env.__Claude5ChessClubGen = (env.__Claude5ChessClubGen or 0) + 1
    local gen = env.__Claude5ChessClubGen
    local conns = {}
    local cleanups = {}
    local shutDown = false

    env.__Claude5ChessClubShutdown = function()
        if shutDown then
            return
        end
        shutDown = true
        for i = #cleanups, 1, -1 do
            pcall(cleanups[i])
        end
        table.clear(cleanups)
        for _, conn in ipairs(conns) do
            pcall(function()
                conn:Disconnect()
            end)
        end
        table.clear(conns)
    end

    return {
        genv = env,
        alive = function()
            return (not shutDown) and env.__Claude5ChessClubGen == gen
        end,
        trackConnection = function(conn)
            if conn then
                table.insert(conns, conn)
            end
            return conn
        end,
        registerCleanup = function(fn)
            if type(fn) == "function" then
                table.insert(cleanups, fn)
            end
        end,
    }
end)()

local GENV = HUB.genv
local alive = HUB.alive

local PlayerGui = (
    type(rawget(_G, "TWITCHYS_ENV")) == "table"
    and typeof(rawget(_G, "TWITCHYS_ENV").GuiParent) == "Instance"
    and rawget(_G, "TWITCHYS_ENV").GuiParent
) or LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 10)

if not PlayerGui then
    error("[Claude 7 Beast] Startup failed: PlayerGui could not be resolved.")
end

local GUI_NAME = "Claude6GeminiHub"
local AUTO_SCAN_INTERVAL = 0.035
local MATE_SCORE = 1000000
local TOP_MOVE_COUNT = 3
local BoardTracker = {}
BoardTracker.CHESS_CLUB_PLACE_ID = 139394516128799
BoardTracker.chessClubKingCaptureCompatibility = false -- capturing a king is never a legal chess move

local ENGINE_MODES = {
    Instant = { timeLimit = 1.45, softLimit = 0.52, maxDepth = 32, minDepth = 5, easyMinDepth = 6, easyMargin = 150, easyReduce = 2, qchecks = false, singular = false },
    Blitz = { timeLimit = 6.50, softLimit = 2.40, maxDepth = 44, minDepth = 7, easyMinDepth = 9, easyMargin = 220, easyReduce = 2, qchecks = true, singular = true },
    Deep = { timeLimit = 16.50, softLimit = 6.80, maxDepth = 56, minDepth = 8, easyMinDepth = 11, easyMargin = 280, easyReduce = 2, qchecks = true, singular = true },
}

local ENGINE_MODE_ORDER = { "Instant", "Blitz", "Deep" }
local FILE_NAMES = { "a", "b", "c", "d", "e", "f", "g", "h" }
local PROMOTION_PIECES = { "queen", "rook", "bishop", "knight" }

local PIECE_VALUES = {
    pawn = 100,
    knight = 320,
    bishop = 330,
    rook = 500,
    queen = 900,
    king = 20000,
}

local PIECE_LETTERS = {
    pawn = "",
    knight = "N",
    bishop = "B",
    rook = "R",
    queen = "Q",
    king = "K",
}

local THEME = {
    background = Color3.fromRGB(15, 14, 18),
    header = Color3.fromRGB(26, 24, 30),
    surface = Color3.fromRGB(29, 27, 34),
    surface2 = Color3.fromRGB(38, 35, 44),
    surface3 = Color3.fromRGB(52, 48, 60),

    text = Color3.fromRGB(246, 243, 238),
    muted = Color3.fromRGB(168, 161, 153),
    faint = Color3.fromRGB(118, 112, 106),

    accent = Color3.fromRGB(217, 119, 87),
    accent2 = Color3.fromRGB(122, 162, 247),
    success = Color3.fromRGB(74, 198, 136),
    warning = Color3.fromRGB(240, 184, 76),
    danger = Color3.fromRGB(232, 90, 90),

    source = Color3.fromRGB(122, 162, 247),
    destination = Color3.fromRGB(74, 198, 136),
    blackBar = Color3.fromRGB(29, 31, 39),
    whiteBar = Color3.fromRGB(232, 235, 244),
}

for _, oldName in ipairs({
    GUI_NAME,
    "Claude6Gemini_Ranked2DArrows",
    "Claude6Gemini_DockedEvalBar",
    "Claude6Gemini_ReviewOverlay",
    "Claude6Gemini_LiveReviewOverlay",
    "Claude51GeminiHub",
    "Claude51Gemini_Ranked2DArrows",
    "TwitchysChessClubHub",
    "TwitchysChessClubHubRevamp",
    "Claude2Hub",
    "Claude3Hub",
    "Claude35Hub",
    "Claude4Hub",
    "Claude5Hub",
    "ChessClubAnalyzerGui",
    "TwitchysKeySystemOverlay",
    "TwitchysHub_Ranked2DArrows",
}) do
    local oldGui = PlayerGui:FindFirstChild(oldName)
    if oldGui then
        oldGui:Destroy()
    end
end

for _, descendant in ipairs(PlayerGui:GetDescendants()) do
    if descendant.Name == "TwitchysHub_2DSourceHighlight"
        or descendant.Name == "TwitchysHub_2DDestinationHighlight" then
        descendant:Destroy()
    end
end

for _, oldHighlightName in ipairs({
    "ChessAI_SourceHighlight",
    "ChessAI_DestinationHighlight",
    "TwitchysChess_SourceHighlight",
    "TwitchysChess_DestinationHighlight",
    "TwitchysHub_SourceHighlight",
    "TwitchysHub_DestinationHighlight",
    "TwitchysHub_ArrowStart",
    "TwitchysHub_ArrowEnd",
    "TwitchysHub_RankedArrowStart1",
    "TwitchysHub_RankedArrowEnd1",
    "TwitchysHub_RankedArrowStart2",
    "TwitchysHub_RankedArrowEnd2",
    "TwitchysHub_RankedArrowStart3",
    "TwitchysHub_RankedArrowEnd3",
    "TwitchysHub_RankedArrowStart4",
    "TwitchysHub_RankedArrowEnd4",
}) do
    local oldObject = Workspace:FindFirstChild(oldHighlightName)
    if oldObject then
        oldObject:Destroy()
    end
end

local function inBounds(file, rank) return file >= 1 and file <= 8 and
rank >= 1 and rank <= 8 end

local function opposite(color) return color == "white" and "black" or
"white" end

local function squareName(file, rank) return FILE_NAMES[file] ..
tostring(rank) end

local function squareCoordinates(name) if typeof(name) ~= "string" then
return nil, nil end

    name = string.lower(name)
    if not string.match(name, "^[a-h][1-8]$") then
        return nil, nil
    end

    local file = string.byte(string.sub(name, 1, 1)) - 96
    local rank = tonumber(string.sub(name, 2, 2))
    return file, rank

end

local function horizontalDistance(first, second)
    local dx = first.X - second.X
    local dz = first.Z - second.Z
    return math.sqrt(dx * dx + dz * dz)
end

local function countDictionary(dictionary) local count = 0 for _ in
pairs(dictionary) do count += 1 end return count end

local function getObjectPosition(object) if not object then return nil
end

    if object:IsA("BasePart") then
        return object.Position
    end

    if object:IsA("Model") then
        return object:GetPivot().Position
    end

    local part = object:FindFirstChildWhichIsA("BasePart", true)
    return part and part.Position or nil

end

local function getVisualPart(object) if not object then return nil end

    if object:IsA("BasePart") then
        return object
    end

    local namedLight = object:FindFirstChild("light", true)
        or object:FindFirstChild("Light", true)

    if namedLight and namedLight:IsA("BasePart") then
        return namedLight
    end

    local largestPart = nil
    local largestArea = 0

    for _, descendant in ipairs(object:GetDescendants()) do
        if descendant:IsA("BasePart") then
            local area = descendant.Size.X * descendant.Size.Z
            if area > largestArea then
                largestArea = area
                largestPart = descendant
            end
        end
    end

    return largestPart

end

local function createEmptyBoard() local board = {} for rank = 1, 8 do
board[rank] = {} end return board end

local function cloneBoard(board) local copy = createEmptyBoard()

    for rank = 1, 8 do
        for file = 1, 8 do
            local piece = board[rank][file]
            if piece then
                copy[rank][file] = {
                    color = piece.color,
                    kind = piece.kind,
                    instance = piece.instance,
                }
            end
        end
    end

    return copy

end

local function boardHash(board, colorToMove) local characters =
table.create(65) local index = 1

    for rank = 1, 8 do
        for file = 1, 8 do
            local piece = board[rank][file]
            if not piece then
                characters[index] = "."
            else
                local letter = string.sub(piece.kind, 1, 1)
                if piece.kind == "knight" then
                    letter = "n"
                end
                if piece.color == "white" then
                    letter = string.upper(letter)
                end
                characters[index] = letter
            end
            index += 1
        end
    end

    characters[index] = colorToMove == "white" and "w" or "b"
    return table.concat(characters)

end

local function normalizeColor(value) if typeof(value) ~= "string" then
return nil end

    value = string.lower(value)
    if value == "white" or value == "w" then
        return "white"
    end
    if value == "black" or value == "b" then
        return "black"
    end
    return nil

end

local function normalizePieceType(value) if typeof(value) ~= "string"
then return nil end

    value = string.lower(value)
    if value == "horse" then
        value = "knight"
    end

    return PIECE_VALUES[value] and value or nil

end

local function parseColorFromName(name) local lowerName =
string.lower(name) if string.find(lowerName, "white", 1, true) then
return "white" end if string.find(lowerName, "black", 1, true) then
return "black" end return nil end

local function parsePieceTypeFromName(name) local lowerName =
string.lower(name)

    if string.find(lowerName, "pawn", 1, true) then
        return "pawn"
    elseif string.find(lowerName, "knight", 1, true)
        or string.find(lowerName, "horse", 1, true) then
        return "knight"
    elseif string.find(lowerName, "bishop", 1, true) then
        return "bishop"
    elseif string.find(lowerName, "rook", 1, true) then
        return "rook"
    elseif string.find(lowerName, "queen", 1, true) then
        return "queen"
    elseif string.find(lowerName, "king", 1, true) then
        return "king"
    end

    return nil

end

local function getPieceInformation(piece) local color = normalizeColor(
piece:GetAttribute("Color") or piece:GetAttribute("Team") or
piece:GetAttribute("PieceColor") )

    local kind = normalizePieceType(
        piece:GetAttribute("PieceType")
            or piece:GetAttribute("Type")
            or piece:GetAttribute("Kind")
    )

    color = color or parseColorFromName(piece.Name)
    kind = kind or parsePieceTypeFromName(piece.Name)

    return color, kind

end

BoardTracker.lastSnapshot = nil
BoardTracker.lastPieceHash = nil
BoardTracker.currentPieceHash = nil
BoardTracker.currentIdentity = nil
BoardTracker.lastMove = nil
BoardTracker.enPassantSquare = nil
BoardTracker.halfmoveClock = 0
BoardTracker.fullmoveNumber = 1
BoardTracker.castling = { K = true, Q = true, k = true, q = true }
BoardTracker.historyInitialized = false
BoardTracker.lastWhiteClock = nil
BoardTracker.lastBlackClock = nil
BoardTracker.turnCandidate = nil
BoardTracker.turnCandidateCount = 0
BoardTracker.confirmedTurn = nil
BoardTracker.turnConfidence = 0
BoardTracker.requiredStableScans = 2
BoardTracker.live2DSourceLocked = false
BoardTracker.lastAcceptedDiagnostics = nil
BoardTracker.history = nil
BoardTracker.nextGameCounter = 0
BoardTracker.onArchiveGame = nil
BoardTracker.onHistoryUpdated = nil

function BoardTracker.getRequiredStableScans()
    return BoardTracker.live2DSourceLocked and 1 or (BoardTracker.requiredStableScans or 2)
end

function BoardTracker.boardToFen(board, colorToMove)
    local rows = {}
    local symbols = { pawn = "p", knight = "n", bishop = "b", rook = "r", queen = "q", king = "k" }
    for rank = 8, 1, -1 do
        local row = {}
        local emptyCount = 0
        for file = 1, 8 do
            local piece = board[rank][file]
            if not piece then
                emptyCount += 1
            else
                if emptyCount > 0 then
                    table.insert(row, tostring(emptyCount))
                    emptyCount = 0
                end
                local sym = symbols[piece.kind]
                if piece.color == "white" then
                    sym = string.upper(sym)
                end
                table.insert(row, sym)
            end
        end
        if emptyCount > 0 then
            table.insert(row, tostring(emptyCount))
        end
        table.insert(rows, table.concat(row))
    end
    return table.concat(rows, "/")
        .. " " .. (colorToMove == "black" and "b" or "w")
        .. " " .. BoardTracker.castlingString()
        .. " " .. (BoardTracker.enPassantSquare or "-")
        .. " " .. tostring(BoardTracker.halfmoveClock or 0)
        .. " " .. tostring(BoardTracker.fullmoveNumber or 1)
end

function BoardTracker.isGuiTreeVisible(object) if not object or not
object:IsA("GuiObject") then return false end

    if object.AbsoluteSize.X <= 2 or object.AbsoluteSize.Y <= 2 then
        return false
    end

    local current = object
    while current and current ~= PlayerGui do
        if current:IsA("GuiObject") and not current.Visible then
            return false
        end
        if current:IsA("LayerCollector") and not current.Enabled then
            return false
        end
        current = current.Parent
    end

    return true

end

function BoardTracker.get2DBoardNodes() local boardGui =
PlayerGui:FindFirstChild("2DBoard") local main = boardGui and
boardGui:FindFirstChild("Main") local boardFolder = main and
main:FindFirstChild("Board") local piecesFolder = main and
main:FindFirstChild("Pieces") local clocksFolder = main and
main:FindFirstChild("Clocks")

    if not boardGui or not main or not boardFolder or not piecesFolder then
        return nil
    end

    -- The relative GUI positions remain useful even when the 2D board is
    -- temporarily hidden or Roblox loses focus. Avoid AbsolutePosition here.
    return {
        gui = boardGui,
        main = main,
        board = boardFolder,
        pieces = piecesFolder,
        clocks = clocksFolder,
    }

end

function BoardTracker.is2DBoardVisible()
    local nodes = BoardTracker.get2DBoardNodes()
    return nodes ~= nil and BoardTracker.isGuiTreeVisible(nodes.board)
end

function BoardTracker.guiCenter(object) return object.AbsolutePosition +
object.AbsoluteSize * 0.5 end

function BoardTracker.pieceHash(board) return
string.sub(boardHash(board, "white"), 1, 64) end

function BoardTracker.snapshot(board) local snapshot = {} local symbols
= { pawn = "p", knight = "n", bishop = "b", rook = "r", queen = "q",
king = "k", }

    for rank = 1, 8 do
        for file = 1, 8 do
            local piece = board[rank][file]
            if piece then
                local symbol = symbols[piece.kind]
                if piece.color == "white" then
                    symbol = string.upper(symbol)
                end
                snapshot[squareName(file, rank)] = symbol
            end
        end
    end

    return snapshot

end

function BoardTracker.decodePieceCode(code) if type(code) ~= "string" or
code == "" then return nil, nil end

    local lower = string.lower(code)
    local kinds = {
        p = "pawn",
        n = "knight",
        b = "bishop",
        r = "rook",
        q = "queen",
        k = "king",
    }

    return code == string.upper(code) and "white" or "black", kinds[lower]

end

function BoardTracker.isStartingPosition(board) return
BoardTracker.pieceHash(board) ==
"RNBQKBNRPPPPPPPP................................pppppppprnbqkbnr" end

function BoardTracker.snapshotToBoard(snap)
    local board = createEmptyBoard()
    if type(snap) ~= "table" then
        return board
    end
    for rank = 1, 8 do
        for file = 1, 8 do
            local code = snap[squareName(file, rank)]
            if code then
                local c, k = BoardTracker.decodePieceCode(code)
                if c and k then
                    board[rank][file] = { color = c, kind = k }
                end
            end
        end
    end
    return board
end

function BoardTracker.archiveCurrentHistory()
    local h = BoardTracker.history
    if h and type(h.ucis) == "table" and #h.ucis > 0 and type(BoardTracker.onArchiveGame) == "function" then
        pcall(BoardTracker.onArchiveGame, {
            id = h.gameId,
            kind = "chessclub",
            startFen = h.startFen,
            ucis = h.ucis,
            sans = h.sans,
            myColor = h.myColor or 1,
            over = true,
        })
    end
end

function BoardTracker.resetHistory(board, identity)
    BoardTracker.archiveCurrentHistory()

    local snap = BoardTracker.snapshot(board)
    local currentHash = BoardTracker.pieceHash(board)
    BoardTracker.lastSnapshot = snap
    BoardTracker.lastPieceHash = currentHash
    BoardTracker.currentPieceHash = currentHash
    BoardTracker.currentIdentity = identity
    BoardTracker.lastMove = nil
    BoardTracker.enPassantSquare = nil
    BoardTracker.halfmoveClock = 0
    BoardTracker.fullmoveNumber = 1
    BoardTracker.confirmedTurn = nil
    BoardTracker.turnConfidence = 0
    BoardTracker.turnCandidate = nil
    BoardTracker.turnCandidateCount = 0
    BoardTracker.lastWhiteClock = nil
    BoardTracker.lastBlackClock = nil

    BoardTracker.castling.K = true
    BoardTracker.castling.Q = true
    BoardTracker.castling.k = true
    BoardTracker.castling.q = true
    BoardTracker.reconcileCastlingRights(snap)
    BoardTracker.historyInitialized = true

    BoardTracker.nextGameCounter += 1
    local startFen = BoardTracker.boardToFen(board, "white")
    BoardTracker.history = {
        gameId = "cc_" .. tostring(BoardTracker.nextGameCounter) .. "_" .. tostring(math.floor(os.clock() * 1000)),
        startFen = startFen,
        ucis = {},
        sans = {},
        fens = { startFen },
        hashes = { currentHash },
        castlingHistory = { BoardTracker.castlingString() },
        epHistory = { "-" },
        halfmoveHistory = { 0 },
        fullmoveHistory = { 1 },
        myColor = 1,
    }
    if type(BoardTracker.onHistoryUpdated) == "function" then
        pcall(BoardTracker.onHistoryUpdated, BoardTracker.history)
    end
end

function BoardTracker.castlingString() local result = "" for _, key in
ipairs({ "K", "Q", "k", "q" }) do if BoardTracker.castling[key] then
result ..= key end end return result ~= "" and result or "-" end

function BoardTracker.fenStateKey() return BoardTracker.castlingString()
.. ":" .. (BoardTracker.enPassantSquare or "-") .. ":" ..
tostring(BoardTracker.halfmoveClock or 0) .. ":" ..
tostring(BoardTracker.fullmoveNumber or 1) end

function BoardTracker.matchesCurrentBoard(board) return board and
BoardTracker.currentPieceHash and BoardTracker.pieceHash(board) ==
BoardTracker.currentPieceHash end

function BoardTracker.inferMove(previous, current) local changed = {}
local sources = {} local destinations = {}

    for rank = 1, 8 do
        for file = 1, 8 do
            local square = squareName(file, rank)
            local before = previous[square]
            local after = current[square]
            if before ~= after then
                table.insert(changed, square)
                if before then
                    table.insert(sources, {
                        square = square,
                        code = before,
                        file = file,
                        rank = rank,
                    })
                end
                if after then
                    table.insert(destinations, {
                        square = square,
                        code = after,
                        file = file,
                        rank = rank,
                    })
                end
            end
        end
    end

    -- A normal move changes two squares, en passant changes three, and
    -- castling changes four. More changes means one or more plies were skipped
    -- (usually because of lag or very fast play), so do not invent a move.
    if #changed == 0 or #changed > 4 then
        return nil
    end

    local castlePatterns = {
        { color = "white", king = "K", rook = "R", from = "e1", to = "g1", rookFrom = "h1", rookTo = "f1", castle = "king" },
        { color = "white", king = "K", rook = "R", from = "e1", to = "c1", rookFrom = "a1", rookTo = "d1", castle = "queen" },
        { color = "black", king = "k", rook = "r", from = "e8", to = "g8", rookFrom = "h8", rookTo = "f8", castle = "king" },
        { color = "black", king = "k", rook = "r", from = "e8", to = "c8", rookFrom = "a8", rookTo = "d8", castle = "queen" },
    }

    if #changed == 4 then
        for _, pattern in ipairs(castlePatterns) do
            if previous[pattern.from] == pattern.king
            and previous[pattern.rookFrom] == pattern.rook
            and current[pattern.to] == pattern.king
            and current[pattern.rookTo] == pattern.rook
            and not current[pattern.from]
            and not current[pattern.rookFrom] then
            local fromFile, fromRank = squareCoordinates(pattern.from)
            local toFile, toRank = squareCoordinates(pattern.to)
                return {
                    fromSquare = pattern.from,
                    toSquare = pattern.to,
                    fromFile = fromFile,
                    fromRank = fromRank,
                    toFile = toFile,
                    toRank = toRank,
                    color = pattern.color,
                    kind = "king",
                    castle = pattern.castle,
                    capture = false,
                }
            end
        end
        return nil
    end

    if #changed ~= 2 and #changed ~= 3 then
        return nil
    end

    local best = nil
    local bestScore = math.huge

    for _, source in ipairs(sources) do
        local sourceColor, sourceKind = BoardTracker.decodePieceCode(source.code)
        for _, destination in ipairs(destinations) do
            local destinationColor, destinationKind = BoardTracker.decodePieceCode(destination.code)
            local sameIdentity = sourceColor == destinationColor
                and (sourceKind == destinationKind
                    or (sourceKind == "pawn" and destinationKind ~= "pawn"))

            if sameIdentity and source.square ~= destination.square then
                local fileDistance = math.abs(destination.file - source.file)
                local rankDistance = math.abs(destination.rank - source.rank)
                local score = fileDistance + rankDistance

                if current[source.square] then
                    score += 20
                end
                if sourceKind == "king" and fileDistance > 2 then
                    score += 50
                end

                if score < bestScore then
                    bestScore = score
                    best = {
                        fromSquare = source.square,
                        toSquare = destination.square,
                        fromFile = source.file,
                        fromRank = source.rank,
                        toFile = destination.file,
                        toRank = destination.rank,
                        color = sourceColor,
                        kind = sourceKind,
                        promotion = sourceKind == "pawn"
                            and destinationKind ~= "pawn"
                            and destinationKind
                            or nil,
                        capture = previous[destination.square] ~= nil,
                    }
                end
            end
        end
    end

    if best and best.kind == "pawn" and not best.capture
        and math.abs(best.toFile - best.fromFile) == 1 then
        for _, source in ipairs(sources) do
            if source.square ~= best.fromSquare then
                local color, kind = BoardTracker.decodePieceCode(source.code)
                if kind == "pawn" and color ~= best.color
                    and source.file == best.toFile
                    and source.rank == best.fromRank
                    and not current[source.square] then
                    best.capture = true
                    best.enPassant = true
                    best.capturedSquare = source.square
                    break
                end
            end
        end
    end

    best = best or nil
    if best then
        best.changedSquares = changed
    end
    return best

end

function BoardTracker.updateCastlingRights(move, previous) if not move
then return end

    if move.kind == "king" then
        if move.color == "white" then
            BoardTracker.castling.K = false
            BoardTracker.castling.Q = false
        else
            BoardTracker.castling.k = false
            BoardTracker.castling.q = false
        end
    elseif move.kind == "rook" then
        if move.fromSquare == "h1" then
            BoardTracker.castling.K = false
        elseif move.fromSquare == "a1" then
            BoardTracker.castling.Q = false
        elseif move.fromSquare == "h8" then
            BoardTracker.castling.k = false
        elseif move.fromSquare == "a8" then
            BoardTracker.castling.q = false
        end
    end

    local capturedCode = previous[move.toSquare]
    if capturedCode == "R" then
        if move.toSquare == "h1" then
            BoardTracker.castling.K = false
        elseif move.toSquare == "a1" then
            BoardTracker.castling.Q = false
        end
    elseif capturedCode == "r" then
        if move.toSquare == "h8" then
            BoardTracker.castling.k = false
        elseif move.toSquare == "a8" then
            BoardTracker.castling.q = false
        end
    end

end

function BoardTracker.reconcileCastlingRights(snapshot) if
snapshot["e1"] ~= "K" then BoardTracker.castling.K = false
BoardTracker.castling.Q = false end if snapshot["h1"] ~= "R" then
BoardTracker.castling.K = false end if snapshot["a1"] ~= "R" then
BoardTracker.castling.Q = false end

    if snapshot["e8"] ~= "k" then
        BoardTracker.castling.k = false
        BoardTracker.castling.q = false
    end
    if snapshot["h8"] ~= "r" then
        BoardTracker.castling.k = false
    end
    if snapshot["a8"] ~= "r" then
        BoardTracker.castling.q = false
    end

end

function BoardTracker.getSessionData(selectedSide)
    local h = BoardTracker.history
    if not h or #h.ucis == 0 then
        return nil
    end
    h.myColor = (selectedSide == "black") and -1 or 1
    return {
        id = h.gameId,
        kind = "chessclub",
        startFen = h.startFen,
        ucis = h.ucis,
        sans = h.sans,
        myColor = h.myColor,
        over = false,
    }
end

function BoardTracker.observeBoard(board, turnHint, identity)
    if not board then
        return nil
    end

    local currentHash = BoardTracker.pieceHash(board)
    local currentSnapshot = BoardTracker.snapshot(board)

    if not BoardTracker.historyInitialized
        or (identity and BoardTracker.currentIdentity and identity ~= BoardTracker.currentIdentity) then
        BoardTracker.resetHistory(board, identity)
        if type(BoardTracker.onGameReset) == "function" then
            pcall(BoardTracker.onGameReset)
        end
        if turnHint then
            BoardTracker.confirmedTurn = turnHint
            BoardTracker.turnConfidence = 2
            local hist0 = BoardTracker.history
            if hist0 and #hist0.ucis == 0 and turnHint == "black" and type(hist0.startFen) == "string" and string.find(hist0.startFen, " w ", 1, true) then
                hist0.startFen = BoardTracker.boardToFen(board, "black")
                if hist0.fens then
                    hist0.fens[1] = hist0.startFen
                end
            end
        end
        return nil
    end

    if BoardTracker.isStartingPosition(board)
        and BoardTracker.lastPieceHash
        and BoardTracker.lastPieceHash ~= currentHash then
        BoardTracker.resetHistory(board, identity)
        if type(BoardTracker.onGameReset) == "function" then
            pcall(BoardTracker.onGameReset)
        end
        BoardTracker.confirmedTurn = "white"
        BoardTracker.turnConfidence = 2
        return nil
    end

    BoardTracker.currentIdentity = identity or BoardTracker.currentIdentity
    BoardTracker.currentPieceHash = currentHash

    if currentHash == BoardTracker.lastPieceHash then
        if turnHint then
            BoardTracker.confirmedTurn = turnHint
            local hist0 = BoardTracker.history
            if hist0 and #hist0.ucis == 0 and turnHint == "black" and type(hist0.startFen) == "string" and string.find(hist0.startFen, " w ", 1, true) then
                hist0.startFen = BoardTracker.boardToFen(board, "black")
                if hist0.fens then
                    hist0.fens[1] = hist0.startFen
                end
            end
        end
        return nil
    end

    -- Handle 1-ply takeback cleanly instead of losing history/castling
    local hist = BoardTracker.history
    if hist and #hist.hashes >= 2 and currentHash == hist.hashes[#hist.hashes - 1] then
        table.remove(hist.ucis)
        table.remove(hist.sans)
        table.remove(hist.fens)
        table.remove(hist.hashes)
        table.remove(hist.castlingHistory)
        table.remove(hist.epHistory)
        table.remove(hist.halfmoveHistory)
        table.remove(hist.fullmoveHistory)

        local cStr = hist.castlingHistory[#hist.castlingHistory] or "KQkq"
        BoardTracker.castling.K = string.find(cStr, "K", 1, true) ~= nil
        BoardTracker.castling.Q = string.find(cStr, "Q", 1, true) ~= nil
        BoardTracker.castling.k = string.find(cStr, "k", 1, true) ~= nil
        BoardTracker.castling.q = string.find(cStr, "q", 1, true) ~= nil
        BoardTracker.reconcileCastlingRights(currentSnapshot)
        local epStr = hist.epHistory[#hist.epHistory]
        BoardTracker.enPassantSquare = (epStr and epStr ~= "-") and epStr or nil
        BoardTracker.halfmoveClock = hist.halfmoveHistory[#hist.halfmoveHistory] or 0
        BoardTracker.fullmoveNumber = hist.fullmoveHistory[#hist.fullmoveHistory] or 1
        BoardTracker.lastMove = nil
        local turnColor = (#hist.ucis % 2 == 0) and "white" or "black"
        BoardTracker.confirmedTurn = turnHint or turnColor
        BoardTracker.turnConfidence = 2
        BoardTracker.turnCandidate = BoardTracker.confirmedTurn
        BoardTracker.turnCandidateCount = 2
        BoardTracker.lastSnapshot = currentSnapshot
        BoardTracker.lastPieceHash = currentHash
        if type(BoardTracker.onHistoryUpdated) == "function" then
            pcall(BoardTracker.onHistoryUpdated, hist)
        end
        return nil
    end

    local prevSnap = BoardTracker.lastSnapshot
    local prevCast = {
        K = BoardTracker.castling.K,
        Q = BoardTracker.castling.Q,
        k = BoardTracker.castling.k,
        q = BoardTracker.castling.q,
    }
    local prevEp = BoardTracker.enPassantSquare
    local prevHash = BoardTracker.lastPieceHash

    local move = BoardTracker.inferMove(prevSnap, currentSnapshot)
    if move then
        BoardTracker.updateCastlingRights(move, prevSnap)
        BoardTracker.enPassantSquare = nil

        if move.kind == "pawn" and math.abs(move.toRank - move.fromRank) == 2 then
            BoardTracker.enPassantSquare = squareName(
                move.fromFile,
                math.floor((move.fromRank + move.toRank) / 2)
            )
        end

        if move.kind == "pawn" or move.capture then
            BoardTracker.halfmoveClock = 0
        else
            BoardTracker.halfmoveClock += 1
        end

        if move.color == "black" then
            BoardTracker.fullmoveNumber += 1
        end

        BoardTracker.lastMove = move
        BoardTracker.confirmedTurn = opposite(move.color)
        BoardTracker.turnConfidence = 2
        BoardTracker.turnCandidate = BoardTracker.confirmedTurn
        BoardTracker.turnCandidateCount = 2

        if hist then
            local uci = move.fromSquare .. move.toSquare .. (move.promotion and string.sub(move.promotion, 1, 1) or "")
            local sanStr = uci
            if type(BoardTracker._sanHelper) == "function" then
                local prevBoard = BoardTracker.snapshotToBoard(prevSnap)
                local curCast = {
                    K = BoardTracker.castling.K,
                    Q = BoardTracker.castling.Q,
                    k = BoardTracker.castling.k,
                    q = BoardTracker.castling.q,
                }
                local curEp = BoardTracker.enPassantSquare
                local curHash = BoardTracker.currentPieceHash
                BoardTracker.castling = prevCast
                BoardTracker.enPassantSquare = prevEp
                BoardTracker.currentPieceHash = prevHash
                local moveObj = {
                    fromFile = move.fromFile,
                    fromRank = move.fromRank,
                    toFile = move.toFile,
                    toRank = move.toRank,
                    piece = { color = move.color, kind = move.kind },
                    capture = move.capture and { color = opposite(move.color), kind = "pawn" } or nil,
                    promotion = move.promotion,
                    castle = move.castle,
                    rookFromFile = move.castle == "king" and 8 or (move.castle == "queen" and 1 or nil),
                    rookToFile = move.castle == "king" and 6 or (move.castle == "queen" and 4 or nil),
                }
                if prevBoard[move.toRank] and prevBoard[move.toRank][move.toFile] then
                    moveObj.capture = prevBoard[move.toRank][move.toFile]
                elseif move.enPassant then
                    moveObj.enPassant = true
                    moveObj.captureFile = move.toFile
                    moveObj.captureRank = move.fromRank
                end
                local okSan, computedSan = pcall(BoardTracker._sanHelper, prevBoard, moveObj)
                BoardTracker.castling = curCast
                BoardTracker.enPassantSquare = curEp
                BoardTracker.currentPieceHash = curHash
                if okSan and type(computedSan) == "string" and computedSan ~= "" then
                    sanStr = computedSan
                end
            end
            table.insert(hist.ucis, uci)
            table.insert(hist.sans, sanStr)
            table.insert(hist.fens, BoardTracker.boardToFen(board, opposite(move.color)))
            table.insert(hist.hashes, currentHash)
            table.insert(hist.castlingHistory, BoardTracker.castlingString())
            table.insert(hist.epHistory, BoardTracker.enPassantSquare or "-")
            table.insert(hist.halfmoveHistory, BoardTracker.halfmoveClock)
            table.insert(hist.fullmoveHistory, BoardTracker.fullmoveNumber)
            if type(BoardTracker.onHistoryUpdated) == "function" then
                pcall(BoardTracker.onHistoryUpdated, hist)
            end
        end
    else
        -- Multi-ply jump or joined mid-game: archive old game if any, keep castling reconciled by piece squares
        BoardTracker.archiveCurrentHistory()
        BoardTracker.lastMove = nil
        BoardTracker.enPassantSquare = nil
        BoardTracker.halfmoveClock = 0
        BoardTracker.castling.K = true
        BoardTracker.castling.Q = true
        BoardTracker.castling.k = true
        BoardTracker.castling.q = true
        BoardTracker.reconcileCastlingRights(currentSnapshot)
        BoardTracker.confirmedTurn = turnHint
        BoardTracker.turnConfidence = turnHint and 1 or 0
        BoardTracker.turnCandidate = turnHint
        BoardTracker.turnCandidateCount = turnHint and 1 or 0

        BoardTracker.nextGameCounter += 1
        local startFen = BoardTracker.boardToFen(board, turnHint or "white")
        BoardTracker.history = {
            gameId = "cc_" .. tostring(BoardTracker.nextGameCounter) .. "_" .. tostring(math.floor(os.clock() * 1000)),
            startFen = startFen,
            ucis = {},
            sans = {},
            fens = { startFen },
            hashes = { currentHash },
            castlingHistory = { BoardTracker.castlingString() },
            epHistory = { "-" },
            halfmoveHistory = { 0 },
            fullmoveHistory = { BoardTracker.fullmoveNumber or 1 },
            myColor = 1,
        }
        if type(BoardTracker.onHistoryUpdated) == "function" then
            pcall(BoardTracker.onHistoryUpdated, BoardTracker.history)
        end
    end

    BoardTracker.lastSnapshot = currentSnapshot
    BoardTracker.lastPieceHash = currentHash
    return move
end

function BoardTracker.parseClockText(text) if type(text) ~= "string"
then return nil end

    text = string.gsub(text, "%s+", "")
    if text == "" or string.find(text, "∞", 1, true) then
        return nil
    end

    local hours, minutes, seconds = string.match(text, "^(%d+):(%d+):(%d+%.?%d*)$")
    if hours then
        return tonumber(hours) * 3600 + tonumber(minutes) * 60 + tonumber(seconds)
    end

    minutes, seconds = string.match(text, "^(%d+):(%d+%.?%d*)$")
    if minutes then
        return tonumber(minutes) * 60 + tonumber(seconds)
    end

    return tonumber(text)

end

function BoardTracker.findClockLabel(root, targetName)
    if not root then
        return nil
    end
    BoardTracker.clockLabelCache = BoardTracker.clockLabelCache
        or setmetatable({}, { __mode = "k" })
    local perRoot = BoardTracker.clockLabelCache[root]
    if not perRoot then
        perRoot = {}
        BoardTracker.clockLabelCache[root] = perRoot
    end
    local cached = perRoot[targetName]
    if cached and cached:IsDescendantOf(root) then
        return cached
    end
    for _, descendant in ipairs(root:GetDescendants()) do
        if descendant.Name == targetName
            and (descendant:IsA("TextLabel") or descendant:IsA("TextButton")) then
            perRoot[targetName] = descendant
            return descendant
        end
    end
    return nil
end

function BoardTracker.sampleClockTurn(tableData)
    local is2D = BoardTracker.is2DBoardVisible()
    local clockIdentity = is2D and "2DBoard" or (tableData and tableData.model or "3DNone")
    if BoardTracker.lastClockIdentity ~= clockIdentity then
        BoardTracker.lastClockIdentity = clockIdentity
        BoardTracker.lastWhiteClock = nil
        BoardTracker.lastBlackClock = nil
        BoardTracker.turnCandidate = nil
        BoardTracker.turnCandidateCount = 0
        BoardTracker.confirmedTurn = nil
        BoardTracker.turnConfidence = 0
    end

    local whiteLabel, blackLabel = nil, nil
    if is2D then
        local nodes = BoardTracker.get2DBoardNodes()
        local clockRoot = nodes and nodes.clocks or nil
        whiteLabel = BoardTracker.findClockLabel(clockRoot, "WhiteTime")
        blackLabel = BoardTracker.findClockLabel(clockRoot, "BlackTime")
    end

    if (not whiteLabel or not blackLabel) and tableData and tableData.model then
        local workspaceClock = tableData.model:FindFirstChild("Clock") or tableData.model
        whiteLabel = BoardTracker.findClockLabel(workspaceClock, "WhiteTime")
        blackLabel = BoardTracker.findClockLabel(workspaceClock, "BlackTime")
    end

    if not whiteLabel or not blackLabel then
        return BoardTracker.confirmedTurn
    end

    local whiteSeconds = BoardTracker.parseClockText(whiteLabel.Text)
    local blackSeconds = BoardTracker.parseClockText(blackLabel.Text)
    if not whiteSeconds or not blackSeconds then
        return BoardTracker.confirmedTurn
    end

    local detected = nil
    if BoardTracker.lastWhiteClock and BoardTracker.lastBlackClock then
        local whiteChanged = whiteSeconds < BoardTracker.lastWhiteClock - 0.01
        local blackChanged = blackSeconds < BoardTracker.lastBlackClock - 0.01

        if whiteChanged and not blackChanged then
            detected = "white"
        elseif blackChanged and not whiteChanged then
            detected = "black"
        end
    end

    BoardTracker.lastWhiteClock = whiteSeconds
    BoardTracker.lastBlackClock = blackSeconds

    if detected then
        if detected == BoardTracker.turnCandidate then
            BoardTracker.turnCandidateCount += 1
        else
            BoardTracker.turnCandidate = detected
            BoardTracker.turnCandidateCount = 1
        end

        if BoardTracker.turnCandidateCount >= 2 then
            BoardTracker.confirmedTurn = detected
            BoardTracker.turnConfidence = BoardTracker.turnCandidateCount
        end
    end

    return BoardTracker.confirmedTurn

end

function BoardTracker.getSideToMove(fallback) return
BoardTracker.confirmedTurn or fallback end

function BoardTracker.validateBoard(board, diagnostics) local counts = {
white = 0, black = 0, whiteKings = 0, blackKings = 0, whitePawns = 0,
blackPawns = 0, }

    for rank = 1, 8 do
        for file = 1, 8 do
            local piece = board[rank][file]
            if piece then
                counts[piece.color] += 1
                if piece.kind == "king" then
                    if piece.color == "white" then
                        counts.whiteKings += 1
                    else
                        counts.blackKings += 1
                    end
                elseif piece.kind == "pawn" then
                    if piece.color == "white" then
                        counts.whitePawns += 1
                    else
                        counts.blackPawns += 1
                    end
                end
            end
        end
    end

    diagnostics.counts = counts
    diagnostics.completeMapping = (diagnostics.recognizedPieces or 0)
            == (diagnostics.mappedPieces or 0)
        and (diagnostics.unmappedPieces or 0) == 0

    diagnostics.valid = counts.whiteKings == 1
        and counts.blackKings == 1
        and counts.white >= 1
        and counts.black >= 1
        and counts.white <= 16
        and counts.black <= 16
        and counts.whitePawns <= 8
        and counts.blackPawns <= 8
        and (diagnostics.collisions or 0) == 0
        and diagnostics.completeMapping

    if not diagnostics.valid then
        if (diagnostics.collisions or 0) > 0 then
            diagnostics.validationError = "Live 2D scan rejected: two piece objects mapped to the same square."
        elseif (diagnostics.unmappedPieces or 0) > 0
            or (diagnostics.recognizedPieces or 0) ~= (diagnostics.mappedPieces or 0) then
            diagnostics.validationError = "Live 2D scan rejected: a piece is between squares or the board is still animating."
        else
            diagnostics.validationError = "Invalid live position: expected one king per side and valid piece counts."
        end
    end

    return diagnostics.valid

end

function BoardTracker.read2DBoard()
    local nodes = BoardTracker.get2DBoardNodes()
    local diagnostics = {
        source = "2D GUI",
        totalObjects = 0,
        recognizedPieces = 0,
        mappedPieces = 0,
        unmappedPieces = 0,
        collisions = 0,
        valid = false,
    }

    if not nodes then
        diagnostics.validationError = "The live 2D board is not visible."
        return nil, diagnostics
    end

    BoardTracker._2dSquareCache = BoardTracker._2dSquareCache or setmetatable({}, { __mode = "k" })
    local cachedSquares = BoardTracker._2dSquareCache[nodes.board]
    if not cachedSquares or #cachedSquares < 64 or not cachedSquares[1].object:IsDescendantOf(nodes.board) then
        cachedSquares = {}
        for _, square in ipairs(nodes.board:GetChildren()) do
            local file, rank = squareCoordinates(square.Name)
            if file and rank and square:IsA("GuiObject") then
                cachedSquares[#cachedSquares + 1] = {
                    name = string.lower(square.Name),
                    file = file,
                    rank = rank,
                    x = square.Position.X.Scale,
                    y = square.Position.Y.Scale,
                    object = square,
                }
            end
        end
        if #cachedSquares >= 64 then
            BoardTracker._2dSquareCache[nodes.board] = cachedSquares
        end
    else
        for i = 1, #cachedSquares do
            local sq = cachedSquares[i]
            local pos = sq.object.Position
            sq.x = pos.X.Scale
            sq.y = pos.Y.Scale
        end
    end

    if #cachedSquares < 64 then
        diagnostics.validationError = "The live 2D board squares are incomplete."
        return nil, diagnostics
    end

    local maxDistSq = 0.0081
    local board = createEmptyBoard()
    local occupied = {}

    for _, piece in ipairs(nodes.pieces:GetChildren()) do
        if piece:IsA("ImageButton") then
            diagnostics.totalObjects += 1
            local color, kind = getPieceInformation(piece)
            if color and kind and piece.Visible and piece.ImageTransparency < 0.98 then
                diagnostics.recognizedPieces += 1
                local pos = piece.Position
                local px, py = pos.X.Scale, pos.Y.Scale
                local closest = nil
                local closestDistSq = math.huge

                for i = 1, #cachedSquares do
                    local square = cachedSquares[i]
                    local dx = px - square.x
                    local dy = py - square.y
                    local distSq = dx * dx + dy * dy
                    if distSq < closestDistSq then
                        closestDistSq = distSq
                        closest = square
                    end
                end

                if closest and closestDistSq <= maxDistSq then
                    local current = occupied[closest.name]
                    if not current or closestDistSq < current.distSq then
                        if current then
                            diagnostics.collisions += 1
                        end
                        occupied[closest.name] = {
                            distSq = closestDistSq,
                            color = color,
                            kind = kind,
                            instance = piece,
                            square = closest,
                        }
                    else
                        diagnostics.collisions += 1
                    end
                else
                    diagnostics.unmappedPieces += 1
                end
            end
        end
    end

    for _, occupant in pairs(occupied) do
        local square = occupant.square
        board[square.rank][square.file] = {
            color = occupant.color,
            kind = occupant.kind,
            instance = occupant.instance,
        }
        diagnostics.mappedPieces += 1
    end

    BoardTracker.validateBoard(board, diagnostics)
    diagnostics.boardGui = nodes.gui
    return board, diagnostics
end

local function getBoardSquares(boardFolder) local squares = {}

    if not boardFolder then
        return squares
    end

    for _, square in ipairs(boardFolder:GetChildren()) do
        local file, rank = squareCoordinates(square.Name)
        local position = getObjectPosition(square)

        if file and rank and position then
            local lowerName = string.lower(square.Name)
            squares[lowerName] = {
                name = lowerName,
                file = file,
                rank = rank,
                object = square,
                position = position,
                visualPart = getVisualPart(square),
            }
        end
    end

    return squares

end

local function getTableCenter(squares) local total = Vector3.zero local
count = 0

    for _, square in pairs(squares) do
        total += square.position
        count += 1
    end

    return count > 0 and total / count or nil

end

local function getReferencePosition() local character =
LocalPlayer.Character if character then local rootPart =
character:FindFirstChild("HumanoidRootPart") if rootPart then return
rootPart.Position end end

    local camera = Workspace.CurrentCamera
    return camera and camera.CFrame.Position or Vector3.zero

end

local function findNearestChessTableRaw() local referencePosition =
getReferencePosition() local bestTable = nil local bestDistance =
math.huge local foundTablesetFolder = false

    -- Keep normal-table support and add tournament-table support.
    -- Both layouts use children containing Board and Pieces.
    for _, folderName in ipairs({
        "Tablesets (Main)",
        "Tablesets (Tournament)",
    }) do
        local tablesetsFolder = Workspace:FindFirstChild(folderName)
        if tablesetsFolder then
            foundTablesetFolder = true

            for index, tableModel in ipairs(tablesetsFolder:GetChildren()) do
                local boardFolder = tableModel:FindFirstChild("Board")
                local piecesFolder = tableModel:FindFirstChild("Pieces")

                if boardFolder and piecesFolder then
                    local squares = getBoardSquares(boardFolder)
                    if countDictionary(squares) >= 60 then
                        local center = getTableCenter(squares)
                        if center then
                            local distance = horizontalDistance(
                                center,
                                referencePosition
                            )

                            if distance < bestDistance then
                                bestDistance = distance
                                bestTable = {
                                    model = tableModel,
                                    boardFolder = boardFolder,
                                    piecesFolder = piecesFolder,
                                    squares = squares,
                                    index = index,
                                    distance = distance,
                                    tablesetFolder = tablesetsFolder,
                                }
                            end
                        end
                    end
                end
            end
        end
    end

    if not foundTablesetFolder then
        return nil, "No main or tournament tablesets folder was found."
    end

    if not bestTable then
        return nil, "No usable table with Board and Pieces was found."
    end

    return bestTable, nil

end

-- The raw search rebuilds every table's 64-square map, so memoise it briefly.
local nearestTableMemo = { value = nil, at = 0, pos = nil }
local function findNearestChessTable(forceRefresh)
    local now = os.clock()
    local refPos = getReferencePosition()
    local value = nearestTableMemo.value
    local moved = nearestTableMemo.pos and refPos and ((refPos - nearestTableMemo.pos).Magnitude > 6)
    if not forceRefresh and not moved and value and value.model and value.model.Parent and now - nearestTableMemo.at < 0.35 then
        return value, nil
    end
    local found, problem = findNearestChessTableRaw()
    nearestTableMemo.value = found
    nearestTableMemo.at = now
    nearestTableMemo.pos = refPos
    return found, problem
end

local function calculateSquareSpacing(squares) local distances = {}
local testPairs = { { "a1", "b1" }, { "a1", "a2" }, { "d4", "e4" }, {
"d4", "d5" }, }

    for _, pair in ipairs(testPairs) do
        local first = squares[pair[1]]
        local second = squares[pair[2]]
        if first and second then
            local distance = horizontalDistance(first.position, second.position)
            if distance > 0.01 then
                table.insert(distances, distance)
            end
        end
    end

    if #distances == 0 then
        return 4
    end

    local total = 0
    for _, distance in ipairs(distances) do
        total += distance
    end
    return total / #distances

end

local function getStoredSquareName(piece) for _, attributeName in
ipairs({ "Square", "Tile", "CurrentSquare", "BoardSquare", }) do local
value = piece:GetAttribute(attributeName) if typeof(value) == "string"
then value = string.lower(value) if string.match(value, "^[a-h][1-8]$")
then return value end end end

    for _, childName in ipairs({ "Tile", "Square", "CurrentSquare" }) do
        local valueObject = piece:FindFirstChild(childName)
        if valueObject then
            if valueObject:IsA("ObjectValue") and valueObject.Value then
                local name = string.lower(valueObject.Value.Name)
                if string.match(name, "^[a-h][1-8]$") then
                    return name
                end
            elseif valueObject:IsA("StringValue") then
                local value = string.lower(valueObject.Value)
                if string.match(value, "^[a-h][1-8]$") then
                    return value
                end
            end
        end
    end

    return nil

end

local function findNearestSquare(piece, squares, maximumDistance) local
storedSquare = getStoredSquareName(piece) if storedSquare and
squares[storedSquare] then return squares[storedSquare], 0 end

    local piecePosition = getObjectPosition(piece)
    if not piecePosition then
        return nil, math.huge
    end

    local closestSquare = nil
    local closestDistance = math.huge

    for _, square in pairs(squares) do
        local distance = horizontalDistance(piecePosition, square.position)
        if distance < closestDistance then
            closestDistance = distance
            closestSquare = square
        end
    end

    if closestDistance <= maximumDistance then
        return closestSquare, closestDistance
    end

    return nil, closestDistance

end

local function readBoard3D(tableData) local board = createEmptyBoard()
local spacing = calculateSquareSpacing(tableData.squares) local
maximumDistance = math.max(spacing * 0.72, 1) local occupied = {}

    local diagnostics = {
        totalObjects = 0,
        recognizedPieces = 0,
        mappedPieces = 0,
        unmappedPieces = 0,
        collisions = 0,
    }

    for _, piece in ipairs(tableData.piecesFolder:GetChildren()) do
        diagnostics.totalObjects += 1

        local color, kind = getPieceInformation(piece)
        if color and kind then
            diagnostics.recognizedPieces += 1

            local square, distance = findNearestSquare(
                piece,
                tableData.squares,
                maximumDistance
            )

            if square then
                local current = occupied[square.name]
                if not current or distance < current.distance then
                    if current then
                        diagnostics.collisions += 1
                    end
                    occupied[square.name] = {
                        distance = distance,
                        instance = piece,
                        color = color,
                        kind = kind,
                    }
                else
                    diagnostics.collisions += 1
                end
            else
                diagnostics.unmappedPieces += 1
            end
        end
    end

    for occupiedSquare, occupant in pairs(occupied) do
        local file, rank = squareCoordinates(occupiedSquare)
        if file and rank then
            board[rank][file] = {
                color = occupant.color,
                kind = occupant.kind,
                instance = occupant.instance,
            }
            diagnostics.mappedPieces += 1
        end
    end

    diagnostics.source = "3D Workspace fallback"
    BoardTracker.validateBoard(board, diagnostics)
    return board, diagnostics

end

local function readBoard(tableData)
    if BoardTracker.is2DBoardVisible() then
        BoardTracker.live2DSourceLocked = true
        local guiBoard, guiDiagnostics = BoardTracker.read2DBoard()
        guiDiagnostics = guiDiagnostics or {
            source = "2D GUI (locked)",
            mappedPieces = 0,
            valid = false,
            validationError = "The live 2D board is not ready yet.",
        }
        guiDiagnostics.source = "2D GUI (live)"
        guiDiagnostics.sourceLocked = true
        return guiBoard, guiDiagnostics
    end

    BoardTracker.live2DSourceLocked = false
    if not tableData then
        return nil, {
            source = "3D Workspace (no table)",
            mappedPieces = 0,
            valid = false,
            sourceLocked = false,
            validationError = "No nearby 3D chess table found.",
        }
    end
    local workspaceBoard, workspaceDiagnostics = readBoard3D(tableData)
    if workspaceDiagnostics then
        workspaceDiagnostics.source = "3D Workspace (Nearest Table)"
        workspaceDiagnostics.sourceLocked = false
        workspaceDiagnostics.fallbackReason = "No active visible 2D board — tracking nearest 3D table."
    end
    return workspaceBoard, workspaceDiagnostics
end

function BoardTracker.readStableBoard(tableData, attempts, skipStabilize)
    local req = skipStabilize and 1 or BoardTracker.getRequiredStableScans()
    attempts = math.max(req, tonumber(attempts) or 6)
    local candidateHash = nil
    local consecutiveScans = 0
    local lastBoard = nil
    local lastDiagnostics = nil

    for attempt = 1, attempts do
        local board, diagnostics = readBoard(tableData)
        lastBoard = board
        lastDiagnostics = diagnostics

        if board and diagnostics and diagnostics.valid then
            local hash = BoardTracker.pieceHash(board)
            if hash == candidateHash then
                consecutiveScans += 1
            else
                candidateHash = hash
                consecutiveScans = 1
            end

            if consecutiveScans >= req then
                diagnostics.stable = true
                diagnostics.stableScans = consecutiveScans
                BoardTracker.lastAcceptedDiagnostics = diagnostics
                return board, diagnostics
            end
        else
            candidateHash = nil
            consecutiveScans = 0
        end

        if attempt < attempts then
            task.wait(0.016)
        end
    end

    if lastDiagnostics then
        lastDiagnostics.stable = false
        lastDiagnostics.stableScans = consecutiveScans
        lastDiagnostics.validationError = lastDiagnostics.validationError
            or "The live 2D position did not stabilize across scans."
    end
    return lastBoard, lastDiagnostics
end

function BoardTracker.confirmBoard(tableData, expectedBoard)
    local expectedHash = BoardTracker.pieceHash(expectedBoard)
    local req = BoardTracker.getRequiredStableScans()
    local lastBoard, lastDiagnostics = nil, nil
    for attempt = 1, 3 do
        local board, diagnostics = readBoard(tableData)
        lastBoard, lastDiagnostics = board, diagnostics
        if board and diagnostics and diagnostics.valid then
            diagnostics.stable = true
            diagnostics.stableScans = req
            if BoardTracker.pieceHash(board) == expectedHash then
                BoardTracker.lastAcceptedDiagnostics = diagnostics
            end
            return board, diagnostics
        end
        if attempt < 3 then
            task.wait(0.016)
        end
    end
    if lastDiagnostics then
        lastDiagnostics.stable = false
    end
    return lastBoard, lastDiagnostics
end

local function findKing(board, color) for rank = 1, 8 do for file = 1, 8
do local piece = board[rank][file] if piece and piece.color == color and
piece.kind == "king" then return file, rank end end end return nil, nil
end

local function isSquareAttacked(board, targetFile, targetRank,
attackingColor) local pawnDirection = attackingColor == "white" and 1 or
-1 local pawnSourceRank = targetRank - pawnDirection

    for _, fileOffset in ipairs({ -1, 1 }) do
        local file = targetFile + fileOffset
        local rank = pawnSourceRank
        if inBounds(file, rank) then
            local piece = board[rank][file]
            if piece and piece.color == attackingColor and piece.kind == "pawn" then
                return true
            end
        end
    end

    local knightOffsets = {
        { 1, 2 }, { 2, 1 }, { 2, -1 }, { 1, -2 },
        { -1, -2 }, { -2, -1 }, { -2, 1 }, { -1, 2 },
    }

    for _, offset in ipairs(knightOffsets) do
        local file = targetFile + offset[1]
        local rank = targetRank + offset[2]
        if inBounds(file, rank) then
            local piece = board[rank][file]
            if piece and piece.color == attackingColor and piece.kind == "knight" then
                return true
            end
        end
    end

    for _, direction in ipairs({
        { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 },
    }) do
        local file = targetFile + direction[1]
        local rank = targetRank + direction[2]

        while inBounds(file, rank) do
            local piece = board[rank][file]
            if piece then
                if piece.color == attackingColor
                    and (piece.kind == "bishop" or piece.kind == "queen") then
                    return true
                end
                break
            end
            file += direction[1]
            rank += direction[2]
        end
    end

    for _, direction in ipairs({
        { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 },
    }) do
        local file = targetFile + direction[1]
        local rank = targetRank + direction[2]

        while inBounds(file, rank) do
            local piece = board[rank][file]
            if piece then
                if piece.color == attackingColor
                    and (piece.kind == "rook" or piece.kind == "queen") then
                    return true
                end
                break
            end
            file += direction[1]
            rank += direction[2]
        end
    end

    for fileOffset = -1, 1 do
        for rankOffset = -1, 1 do
            if fileOffset ~= 0 or rankOffset ~= 0 then
                local file = targetFile + fileOffset
                local rank = targetRank + rankOffset
                if inBounds(file, rank) then
                    local piece = board[rank][file]
                    if piece and piece.color == attackingColor and piece.kind == "king" then
                        return true
                    end
                end
            end
        end
    end

    return false

end

local function isKingInCheck(board, color) local kingFile, kingRank =
findKing(board, color) if not kingFile then return true end return
isSquareAttacked(board, kingFile, kingRank, opposite(color)) end

local function addMove( moves, fromFile, fromRank, toFile, toRank,
piece, capture, promotion, special ) local move = { fromFile = fromFile,
fromRank = fromRank, toFile = toFile, toRank = toRank, piece = piece,
capture = capture, promotion = promotion, }

    if type(special) == "table" then
        for key, value in pairs(special) do
            move[key] = value
        end
    end

    table.insert(moves, move)

end

local function canCapture(target, movingColor) return target and
target.color ~= movingColor and target.kind ~= "king" end

 
function BoardTracker.getChessClubKingCaptures(board, color) if not
BoardTracker.chessClubKingCaptureCompatibility then return {} end

    local enemy = opposite(color)
    local kingFile, kingRank = findKing(board, enemy)
    if not kingFile then
        return {}
    end

    local target = board[kingRank][kingFile]
    if not target or target.color == color or target.kind ~= "king" then
        return {}
    end

    local captures = {}

    local function addKingCapture(fromFile, fromRank, piece)
        table.insert(captures, {
            fromFile = fromFile,
            fromRank = fromRank,
            toFile = kingFile,
            toRank = kingRank,
            piece = piece,
            capture = target,
            promotion = nil,
            kingCapture = true,
            chessClubRule = true,
        })
    end

    local function pathIsClear(fromFile, fromRank, stepFile, stepRank)
        local file = fromFile + stepFile
        local rank = fromRank + stepRank
        while file ~= kingFile or rank ~= kingRank do
            if not inBounds(file, rank) or board[rank][file] then
                return false
            end
            file += stepFile
            rank += stepRank
        end
        return true
    end

    for rank = 1, 8 do
        for file = 1, 8 do
            local piece = board[rank][file]
            if piece and piece.color == color then
                local fileDelta = kingFile - file
                local rankDelta = kingRank - rank
                local absoluteFile = math.abs(fileDelta)
                local absoluteRank = math.abs(rankDelta)

                if piece.kind == "pawn" then
                    local direction = color == "white" and 1 or -1
                    if rankDelta == direction and absoluteFile == 1 then
                        addKingCapture(file, rank, piece)
                    end
                elseif piece.kind == "knight" then
                    if (absoluteFile == 1 and absoluteRank == 2)
                        or (absoluteFile == 2 and absoluteRank == 1) then
                        addKingCapture(file, rank, piece)
                    end
                elseif piece.kind == "king" then
                    if absoluteFile <= 1 and absoluteRank <= 1
                        and (absoluteFile ~= 0 or absoluteRank ~= 0) then
                        addKingCapture(file, rank, piece)
                    end
                elseif piece.kind == "bishop" or piece.kind == "rook"
                    or piece.kind == "queen" then
                    local diagonal = absoluteFile == absoluteRank and absoluteFile > 0
                    local straight = (fileDelta == 0 and rankDelta ~= 0)
                        or (rankDelta == 0 and fileDelta ~= 0)
                    local allowed = (piece.kind == "bishop" and diagonal)
                        or (piece.kind == "rook" and straight)
                        or (piece.kind == "queen" and (diagonal or straight))

                    if allowed then
                        local stepFile = fileDelta == 0 and 0
                            or (fileDelta > 0 and 1 or -1)
                        local stepRank = rankDelta == 0 and 0
                            or (rankDelta > 0 and 1 or -1)
                        if pathIsClear(file, rank, stepFile, stepRank) then
                            addKingCapture(file, rank, piece)
                        end
                    end
                end
            end
        end
    end

    table.sort(captures, function(left, right)
        local leftValue = PIECE_VALUES[left.piece.kind] or 0
        local rightValue = PIECE_VALUES[right.piece.kind] or 0
        if leftValue ~= rightValue then
            return leftValue < rightValue
        end
        if left.fromRank ~= right.fromRank then
            return left.fromRank < right.fromRank
        end
        return left.fromFile < right.fromFile
    end)

    return captures

end

function BoardTracker.appendCastlingMoves(moves, board, color, file,
rank, piece) if not BoardTracker.matchesCurrentBoard(board) then return
end

    local homeRank = color == "white" and 1 or 8
    if file ~= 5 or rank ~= homeRank or isKingInCheck(board, color) then
        return
    end

    local enemy = opposite(color)
    local kingSideKey = color == "white" and "K" or "k"
    local queenSideKey = color == "white" and "Q" or "q"

    if BoardTracker.castling[kingSideKey] then
        local rook = board[homeRank][8]
        if rook and rook.color == color and rook.kind == "rook"
            and not board[homeRank][6]
            and not board[homeRank][7]
            and not isSquareAttacked(board, 6, homeRank, enemy)
            and not isSquareAttacked(board, 7, homeRank, enemy) then
            addMove(
                moves,
                5,
                homeRank,
                7,
                homeRank,
                piece,
                nil,
                nil,
                {
                    castle = "king",
                    rookFromFile = 8,
                    rookToFile = 6,
                }
            )
        end
    end

    if BoardTracker.castling[queenSideKey] then
        local rook = board[homeRank][1]
        if rook and rook.color == color and rook.kind == "rook"
            and not board[homeRank][2]
            and not board[homeRank][3]
            and not board[homeRank][4]
            and not isSquareAttacked(board, 4, homeRank, enemy)
            and not isSquareAttacked(board, 3, homeRank, enemy) then
            addMove(
                moves,
                5,
                homeRank,
                3,
                homeRank,
                piece,
                nil,
                nil,
                {
                    castle = "queen",
                    rookFromFile = 1,
                    rookToFile = 4,
                }
            )
        end
    end

end

local function generatePseudoLegalMoves(board, color) local moves = {}

    for rank = 1, 8 do
        for file = 1, 8 do
            local piece = board[rank][file]
            if piece and piece.color == color then
                if piece.kind == "pawn" then
                    local direction = color == "white" and 1 or -1
                    local startingRank = color == "white" and 2 or 7
                    local promotionRank = color == "white" and 8 or 1
                    local oneStepRank = rank + direction

                    if inBounds(file, oneStepRank) and not board[oneStepRank][file] then
                        if oneStepRank == promotionRank then
                            for _, promotion in ipairs(PROMOTION_PIECES) do
                                addMove(
                                    moves,
                                    file,
                                    rank,
                                    file,
                                    oneStepRank,
                                    piece,
                                    nil,
                                    promotion
                                )
                            end
                        else
                            addMove(
                                moves,
                                file,
                                rank,
                                file,
                                oneStepRank,
                                piece,
                                nil,
                                nil
                            )
                        end

                        local twoStepRank = rank + direction * 2
                        if rank == startingRank
                            and inBounds(file, twoStepRank)
                            and not board[twoStepRank][file] then
                            addMove(
                                moves,
                                file,
                                rank,
                                file,
                                twoStepRank,
                                piece,
                                nil,
                                nil
                            )
                        end
                    end

                    for _, fileOffset in ipairs({ -1, 1 }) do
                        local targetFile = file + fileOffset
                        local targetRank = rank + direction
                        if inBounds(targetFile, targetRank) then
                            local target = board[targetRank][targetFile]
                            if canCapture(target, color) then
                                if targetRank == promotionRank then
                                    for _, promotion in ipairs(PROMOTION_PIECES) do
                                        addMove(
                                            moves,
                                            file,
                                            rank,
                                            targetFile,
                                            targetRank,
                                            piece,
                                            target,
                                            promotion
                                        )
                                    end
                                else
                                    addMove(
                                        moves,
                                        file,
                                        rank,
                                        targetFile,
                                        targetRank,
                                        piece,
                                        target,
                                        nil
                                    )
                                end
                            elseif not target
                                and BoardTracker.matchesCurrentBoard(board)
                                and BoardTracker.enPassantSquare
                                    == squareName(targetFile, targetRank) then
                                local capturedPawn = board[rank][targetFile]
                                if capturedPawn
                                    and capturedPawn.color ~= color
                                    and capturedPawn.kind == "pawn" then
                                    addMove(
                                        moves,
                                        file,
                                        rank,
                                        targetFile,
                                        targetRank,
                                        piece,
                                        capturedPawn,
                                        nil,
                                        {
                                            enPassant = true,
                                            captureFile = targetFile,
                                            captureRank = rank,
                                        }
                                    )
                                end
                            end
                        end
                    end

                elseif piece.kind == "knight" then
                    for _, offset in ipairs({
                        { 1, 2 }, { 2, 1 }, { 2, -1 }, { 1, -2 },
                        { -1, -2 }, { -2, -1 }, { -2, 1 }, { -1, 2 },
                    }) do
                        local targetFile = file + offset[1]
                        local targetRank = rank + offset[2]
                        if inBounds(targetFile, targetRank) then
                            local target = board[targetRank][targetFile]
                            if not target or canCapture(target, color) then
                                addMove(
                                    moves,
                                    file,
                                    rank,
                                    targetFile,
                                    targetRank,
                                    piece,
                                    target,
                                    nil
                                )
                            end
                        end
                    end

                elseif piece.kind == "bishop"
                    or piece.kind == "rook"
                    or piece.kind == "queen" then
                    local directions = {}

                    if piece.kind == "bishop" or piece.kind == "queen" then
                        table.insert(directions, { 1, 1 })
                        table.insert(directions, { 1, -1 })
                        table.insert(directions, { -1, 1 })
                        table.insert(directions, { -1, -1 })
                    end

                    if piece.kind == "rook" or piece.kind == "queen" then
                        table.insert(directions, { 1, 0 })
                        table.insert(directions, { -1, 0 })
                        table.insert(directions, { 0, 1 })
                        table.insert(directions, { 0, -1 })
                    end

                    for _, direction in ipairs(directions) do
                        local targetFile = file + direction[1]
                        local targetRank = rank + direction[2]

                        while inBounds(targetFile, targetRank) do
                            local target = board[targetRank][targetFile]
                            if not target then
                                addMove(
                                    moves,
                                    file,
                                    rank,
                                    targetFile,
                                    targetRank,
                                    piece,
                                    nil,
                                    nil
                                )
                            else
                                if canCapture(target, color) then
                                    addMove(
                                        moves,
                                        file,
                                        rank,
                                        targetFile,
                                        targetRank,
                                        piece,
                                        target,
                                        nil
                                    )
                                end
                                break
                            end

                            targetFile += direction[1]
                            targetRank += direction[2]
                        end
                    end

                elseif piece.kind == "king" then
                    for fileOffset = -1, 1 do
                        for rankOffset = -1, 1 do
                            if fileOffset ~= 0 or rankOffset ~= 0 then
                                local targetFile = file + fileOffset
                                local targetRank = rank + rankOffset
                                if inBounds(targetFile, targetRank) then
                                    local target = board[targetRank][targetFile]
                                    if not target or canCapture(target, color) then
                                        addMove(
                                            moves,
                                            file,
                                            rank,
                                            targetFile,
                                            targetRank,
                                            piece,
                                            target,
                                            nil
                                        )
                                    end
                                end
                            end
                        end
                    end

                    BoardTracker.appendCastlingMoves(
                        moves,
                        board,
                        color,
                        file,
                        rank,
                        piece
                    )
                end
            end
        end
    end

    return moves

end

local function applyMove(board, move) local newBoard = cloneBoard(board)
local movingPiece = newBoard[move.fromRank][move.fromFile]

    if not movingPiece then
        return newBoard
    end

    newBoard[move.fromRank][move.fromFile] = nil

    if move.enPassant and move.captureFile and move.captureRank then
        newBoard[move.captureRank][move.captureFile] = nil
    end

    newBoard[move.toRank][move.toFile] = {
        color = movingPiece.color,
        kind = move.promotion or movingPiece.kind,
        instance = movingPiece.instance,
    }

    if move.castle and move.rookFromFile and move.rookToFile then
        local rook = newBoard[move.toRank][move.rookFromFile]
        newBoard[move.toRank][move.rookFromFile] = nil
        if rook then
            newBoard[move.toRank][move.rookToFile] = {
                color = rook.color,
                kind = rook.kind,
                instance = rook.instance,
            }
        end
    end

    return newBoard

end

local function generateLegalMoves(board, color) local legalMoves = {}

    for _, move in ipairs(generatePseudoLegalMoves(board, color)) do
        local nextBoard = applyMove(board, move)
        if not isKingInCheck(nextBoard, color) then
            move._nextBoard = nextBoard
            table.insert(legalMoves, move)
        end
    end

    return legalMoves

end

local function moveToCoordinates(move) return squareName(move.fromFile,
move.fromRank) .. squareName(move.toFile, move.toRank) ..
(move.promotion and string.sub(move.promotion, 1, 1) or "") end

local function moveToDisplay(move) return
string.upper(squareName(move.fromFile, move.fromRank)) .. " → " ..
string.upper(squareName(move.toFile, move.toRank)) end

local function moveToNotation(board, move) local destination =
squareName(move.toFile, move.toRank) local notation

    if move.kingCapture or (move.capture and move.capture.kind == "king") then
        if move.piece.kind == "pawn" then
            notation = FILE_NAMES[move.fromFile] .. "x" .. destination .. "#"
        else
            notation = PIECE_LETTERS[move.piece.kind] .. "x" .. destination .. "#"
        end
        return notation
    end

    if move.castle == "king" then
        notation = "O-O"
    elseif move.castle == "queen" then
        notation = "O-O-O"
    elseif move.piece.kind == "pawn" then
        if move.capture then
            notation = FILE_NAMES[move.fromFile] .. "x" .. destination
        else
            notation = destination
        end
    else
        notation = PIECE_LETTERS[move.piece.kind]
            .. (move.capture and "x" or "")
            .. destination
    end

    if move.promotion then
        notation ..= "=" .. PIECE_LETTERS[move.promotion]
    end

    local nextBoard = applyMove(board, move)
    local enemy = opposite(move.piece.color)
    if isKingInCheck(nextBoard, enemy) then
        local replies = generateLegalMoves(nextBoard, enemy)
        notation ..= #replies == 0 and "#" or "+"
    end

    return notation

end

BoardTracker._sanHelper = moveToNotation
BoardTracker._uciHelper = moveToCoordinates

-- Claude 7 Beast Edition Engine (v6.0)
-- ============================================================================
local Claude1 = (function()
--[[
	CLAUDE 7 BEAST EDITION - self-contained chess engine (pure Lua/Luau, no external APIs)

	Board        10x12 mailbox, incremental material/PST + Zobrist hashing, precomputed coordinate tables
	Moves        pseudo-legal generation + make/unmake legality filter, castling, en passant, promotions
	Search       iterative deepening, PVS, 512K transposition table, null-move pruning, reverse futility,
	             futility + late-move pruning, late-move reductions, razoring, ProbCut, history leaf pruning,
	             improving & history LMR, check extensions, killer + countermove + history ordering, SEE captures, MultiPV
	Evaluation   tapered material + piece-square tables, 32K incremental pawn hash, bishop outposts, doubled rooks,
	             rook behind passed pawn, mobility, king safety, bishop pair, rook files, 7th rank
	Styles       Normal / Aggressive / Defensive / Passive + 9 GM/Gambit personalities

	Public API (all positions are given as FEN strings):
		Claude1.search(opts) -> result
			opts.fen          position
			opts.timeLimit    seconds (hard limit)         default 1.5
			opts.maxDepth     default 64
			opts.multiPV      number of lines to return    default 3
			opts.style        "Normal"|"Aggressive"|"Defensive"|"Passive"
			opts.yield        function called regularly so the host can stay responsive
			opts.yieldEvery   seconds between yield calls   default 0.032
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
Claude1.NAME = "Claude 7 Beast Edition"
Claude1.VERSION = "7.0"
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
local PRE = { R = {}, F = {}, ODD = {}, CDIST = {}, KNDELTA = { [21] = true, [19] = true, [12] = true, [8] = true, [-8] = true, [-12] = true, [-19] = true, [-21] = true } } -- precomputed mailbox coordinate lookups
local function sqOf(r, f)
	return 22 + r * 10 + f
end
for r = 0, 7 do
	for f = 0, 7 do
		local sq = sqOf(r, f)
		SQ64[sq] = r * 8 + f + 1
		PRE.R[sq] = r
		PRE.F[sq] = f
		PRE.ODD[sq] = (r + f) % 2
		PRE.CDIST[sq] = ((r <= 3) and (3 - r) or (r - 4)) + ((f <= 3) and (3 - f) or (f - 4))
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
local PLS = { {}, {} } -- piece lists: squares of each side's pieces (move generation and evaluation visit only real pieces)
local PLNUM = { 0, 0 }
local PLIDX = {} -- square -> index in its side's list
local PLUNDO = {} -- per stack ply: index the captured piece had (swap-remove undo)
local h1, h2 = 0, 0
local mgS, egS, phase = 0, 0, 0
local npm1, npm2 = 0, 0 -- knights/bishops/rooks/queens per side
local sp = 1

local posH1, posH2 = {}, {}
local uCapt, uCastle, uEp, uHalf, uH1, uH2, uMg, uEg, uPh, uK1, uK2 = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
local uN1, uN2 = {}, {}
local uQ1, uQ2 = {}, {}
local PH = {
	SIZE = 32768, h1 = 0, h2 = 0,
	KEY = {}, WCNT = {}, BCNT = {}, WMIN = {}, BMAX = {},
	PAWNS = {}, PW = {}, PB = {}, WC0 = {}, WC1 = {}, BC0 = {}, BC1 = {},
	SMG = {}, SEG = {}, ADV = {}, U1 = {}, U2 = {}, TMPW = {}, TMPB = {},
}
for i = 1, PH.SIZE do
	PH.KEY[i] = -1
end
for i = 1, 1024 do
	posH1[i], posH2[i] = 0, 0
	uCapt[i], uCastle[i], uEp[i], uHalf[i] = 0, 0, 0, 0
	uH1[i], uH2[i], uMg[i], uEg[i], uPh[i], uK1[i], uK2[i] = 0, 0, 0, 0, 0, 0, 0
	uN1[i], uN2[i] = 0, 0
	uQ1[i], uQ2[i] = 0, 0
	PH.U1[i], PH.U2[i] = 0, 0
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
	local plist = PLS[us]
	for li = 1, PLNUM[us] do
		do
			local sq = plist[li]
			local r = PRE.R[sq]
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
	PH.U1[s0], PH.U2[s0] = PH.h1, PH.h2

	local nh1, nh2 = h1, h2
	local nmg, neg, nph = mgS, egS, phase

	-- lift the moving piece
	nh1 = bxor(nh1, Z1[p * 128 + from])
	nh2 = bxor(nh2, Z2[p * 128 + from])
	if p == 1 or p == 9 then
		PH.h1 = bxor(PH.h1, Z1[p * 128 + from])
		PH.h2 = bxor(PH.h2, Z2[p * 128 + from])
	end
	nmg = nmg - PSTMG[p][from]
	neg = neg - PSTEG[p][from]
	board[from] = 0

	if flag == 2 then
		local capSq = (us == 1) and (to - 10) or (to + 10)
		captured = board[capSq]
		board[capSq] = 0
		do
			local them = 3 - us
			local ci = PLIDX[capSq]
			local last = PLNUM[them]
			local lastSq = PLS[them][last]
			PLS[them][ci] = lastSq
			PLIDX[lastSq] = ci
			PLNUM[them] = last - 1
			PLUNDO[s0] = ci
		end
		nh1 = bxor(nh1, Z1[captured * 128 + capSq])
		nh2 = bxor(nh2, Z2[captured * 128 + capSq])
		if captured == 1 or captured == 9 then
			PH.h1 = bxor(PH.h1, Z1[captured * 128 + capSq])
			PH.h2 = bxor(PH.h2, Z2[captured * 128 + capSq])
		end
		nmg = nmg - PSTMG[captured][capSq]
		neg = neg - PSTEG[captured][capSq]
	elseif captured ~= 0 then
		do
			local them = 3 - us
			local ci = PLIDX[to]
			local last = PLNUM[them]
			local lastSq = PLS[them][last]
			PLS[them][ci] = lastSq
			PLIDX[lastSq] = ci
			PLNUM[them] = last - 1
			PLUNDO[s0] = ci
		end
		nh1 = bxor(nh1, Z1[captured * 128 + to])
		nh2 = bxor(nh2, Z2[captured * 128 + to])
		if captured == 1 or captured == 9 then
			PH.h1 = bxor(PH.h1, Z1[captured * 128 + to])
			PH.h2 = bxor(PH.h2, Z2[captured * 128 + to])
		end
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
	do
		local mi = PLIDX[from]
		PLS[us][mi] = to
		PLIDX[to] = mi
	end

	local np = p
	if promo ~= 0 then
		np = promo + ((us == 2) and 8 or 0)
		nph = nph + PHASEW[promo]
		if us == 1 then npm1 = npm1 + 1 else npm2 = npm2 + 1 end
	end
	board[to] = np
	nh1 = bxor(nh1, Z1[np * 128 + to])
	nh2 = bxor(nh2, Z2[np * 128 + to])
	if np == 1 or np == 9 then
		PH.h1 = bxor(PH.h1, Z1[np * 128 + to])
		PH.h2 = bxor(PH.h2, Z2[np * 128 + to])
	end
	nmg = nmg + PSTMG[np][to]
	neg = neg + PSTEG[np][to]

	if flag == 3 then
		local rf, rt = to + 1, to - 1
		local rook = board[rf]
		board[rf] = 0
		board[rt] = rook
		local ri = PLIDX[rf]
		PLS[us][ri] = rt
		PLIDX[rt] = ri
		nh1 = bxor(bxor(nh1, Z1[rook * 128 + rf]), Z1[rook * 128 + rt])
		nh2 = bxor(bxor(nh2, Z2[rook * 128 + rf]), Z2[rook * 128 + rt])
		nmg = nmg - PSTMG[rook][rf] + PSTMG[rook][rt]
		neg = neg - PSTEG[rook][rf] + PSTEG[rook][rt]
	elseif flag == 4 then
		local rf, rt = to - 2, to + 1
		local rook = board[rf]
		board[rf] = 0
		board[rt] = rook
		local ri = PLIDX[rf]
		PLS[us][ri] = rt
		PLIDX[rt] = ri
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
			local ri = PLIDX[to - 1]
			PLS[us][ri] = to + 1
			PLIDX[to + 1] = ri
		elseif flag == 4 then
			board[to - 2] = board[to + 1]
			board[to + 1] = 0
			local ri = PLIDX[to + 1]
			PLS[us][ri] = to - 2
			PLIDX[to - 2] = ri
		end
		do
			local mi = PLIDX[to]
			PLS[us][mi] = from
			PLIDX[from] = mi
		end
		if uCapt[s0] ~= 0 then
			local them = 3 - us
			local cs = (flag == 2) and ((us == 1) and (to - 10) or (to + 10)) or to
			local ci = PLUNDO[s0]
			local last = PLNUM[them] + 1
			local atCi = PLS[them][ci]
			PLS[them][last] = atCi
			PLIDX[atCi] = last
			PLS[them][ci] = cs
			PLIDX[cs] = ci
			PLNUM[them] = last
		end
		castle, ep, half = uCastle[s0], uEp[s0], uHalf[s0]
		h1, h2 = uH1[s0], uH2[s0]
		PH.h1, PH.h2 = PH.U1[s0], PH.U2[s0]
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
		local ri = PLIDX[to - 1]
		PLS[us][ri] = to + 1
		PLIDX[to + 1] = ri
	elseif flag == 4 then
		board[to - 2] = board[to + 1]
		board[to + 1] = 0
		local ri = PLIDX[to + 1]
		PLS[us][ri] = to - 2
		PLIDX[to - 2] = ri
	end
	do
		local mi = PLIDX[to]
		PLS[us][mi] = from
		PLIDX[from] = mi
	end
	if uCapt[s0] ~= 0 then
		local them = 3 - us
		local cs = (flag == 2) and ((us == 1) and (to - 10) or (to + 10)) or to
		local ci = PLUNDO[s0]
		local last = PLNUM[them] + 1
		local atCi = PLS[them][ci]
		PLS[them][last] = atCi
		PLIDX[atCi] = last
		PLS[them][ci] = cs
		PLIDX[cs] = ci
		PLNUM[them] = last
	end
	castle, ep, half = uCastle[s0], uEp[s0], uHalf[s0]
	h1, h2 = uH1[s0], uH2[s0]
	PH.h1, PH.h2 = PH.U1[s0], PH.U2[s0]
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
	PH.h1, PH.h2 = 0, 0
	npm1, npm2 = 0, 0
	qsq1, qsq2 = 0, 0
	PLNUM[1], PLNUM[2] = 0, 0
	for r = 0, 7 do
		for f = 0, 7 do
			local sq = sqOf(r, f)
			local p = board[sq]
			if p ~= 0 then
				local pc = PCOL[p]
				local pn = PLNUM[pc] + 1
				PLNUM[pc] = pn
				PLS[pc][pn] = sq
				PLIDX[sq] = pn
				h1 = bxor(h1, Z1[p * 128 + sq])
				h2 = bxor(h2, Z2[p * 128 + sq])
				if p == 1 or p == 9 then
					PH.h1 = bxor(PH.h1, Z1[p * 128 + sq])
					PH.h2 = bxor(PH.h2, Z2[p * 128 + sq])
				end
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
	-- the side that is NOT to move can never be in check in a legal position: reject it
	if isAttacked((side == 1) and kingSq2 or kingSq1, side) then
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
	return string.char(97 + PRE.F[sq]) .. tostring(PRE.R[sq] + 1)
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
-- personality, not strength: every evaluation weight is pulled 70% of the way back to neutral, so a
-- style changes preferences (book, tie-breaks, draw attitude) without distorting the evaluation
for name, p in pairs(STYLE_PARAMS) do
	if name ~= "Normal" then
		for _, k in ipairs({ "mob", "atkFor", "atkAgainst", "shield", "struct", "passed", "simplify", "dev" }) do
			p[k] = 1 + (p[k] - 1) * 0.3
		end
		p.draw = p.draw * 0.4
		p.advance = p.advance * 0.3
	end
end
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
local PASSED_BONUS = { 0, 8, 15, 28, 52, 90, 145, 0 } -- by relative rank (index = rank + 1)
local MOB_N, MOB_B, MOB_R, MOB_Q = 4, 3, 2, 1
local ATK_UNIT = { 0, 2, 2, 3, 5, 0 }
local attackBoost = 1.48
local THREAT = { [2] = 22, [3] = 22, [4] = 34, [5] = 46 }
local LAZY = 260

local function kdist(a, b)
	local dr = PRE.R[a] - PRE.R[b]
	local df = PRE.F[a] - PRE.F[b]
	if dr < 0 then dr = -dr end
	if df < 0 then df = -df end
	return (dr > df) and dr or df
end

local function centerDist(sq)
	return PRE.CDIST[sq]
end

local function dynamicTerms()
	local pawnCntW, pawnCntB, minW, maxB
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
	local wRookF1, bRookF1 = -1, -1
	local wBestPassR, wPassSq, bBestPassR, bPassSq = 0, 0, 7, 0

	-- pass 1: incremental 32K pawn hash probe & zero-copy style-neutral pawn structure cache
	do
		local pslot = PH.h1 % PH.SIZE + 1
		if PH.KEY[pslot] == PH.h2 then
			pawnCntW, pawnCntB, minW, maxB = PH.WCNT[pslot], PH.BCNT[pslot], PH.WMIN[pslot], PH.BMAX[pslot]
			pawns, pawnsW, pawnsB = PH.PAWNS[pslot], PH.PW[pslot], PH.PB[pslot]
			wPC0, wPC1, bPC0, bPC1 = PH.WC0[pslot], PH.WC1[pslot], PH.BC0[pslot], PH.BC1[pslot]
			dmg = dmg + PH.SMG[pslot] * style.struct + PH.ADV[pslot] * style.advance
			deg = deg + PH.SEG[pslot] * style.struct
		else
			local cw, cb, mw, mb = PH.WCNT[pslot], PH.BCNT[pslot], PH.WMIN[pslot], PH.BMAX[pslot]
			if not cw then
				cw, cb, mw, mb = {}, {}, {}, {}
				PH.WCNT[pslot], PH.BCNT[pslot], PH.WMIN[pslot], PH.BMAX[pslot] = cw, cb, mw, mb
			end
			for i = 1, 12 do
				cw[i], cb[i], mw[i], mb[i] = 0, 0, 8, -1
			end
			pawnCntW, pawnCntB, minW, maxB = cw, cb, mw, mb
			local tmpW, tmpB = PH.TMPW, PH.TMPB
			for c = 1, 2 do
				local plist = PLS[c]
				for li = 1, PLNUM[c] do
					local sq0 = plist[li]
					local p = board[sq0]
					if p == 1 then
						local r, f = PRE.R[sq0], PRE.F[sq0]
						pawnCntW[f + 2] = pawnCntW[f + 2] + 1
						if r < minW[f + 2] then minW[f + 2] = r end
						pawns = pawns + 1
						pawnsW = pawnsW + 1
						tmpW[pawnsW] = sq0
						if PRE.ODD[sq0] == 0 then wPC0 = wPC0 + 1 else wPC1 = wPC1 + 1 end
					elseif p == 9 then
						local r, f = PRE.R[sq0], PRE.F[sq0]
						pawnCntB[f + 2] = pawnCntB[f + 2] + 1
						if r > maxB[f + 2] then maxB[f + 2] = r end
						pawns = pawns + 1
						pawnsB = pawnsB + 1
						tmpB[pawnsB] = sq0
						if PRE.ODD[sq0] == 0 then bPC0 = bPC0 + 1 else bPC1 = bPC1 + 1 end
					end
				end
			end
			local smg, seg, adv = 0, 0, 0
			for wi = 1, pawnsW do
				local sq0 = tmpW[wi]
				local r, f = PRE.R[sq0], PRE.F[sq0]
				if pawnCntW[f + 2] > 1 then
					smg = smg - 8
					seg = seg - 14
				end
				if pawnCntW[f + 1] == 0 and pawnCntW[f + 3] == 0 then
					smg = smg - 10
					seg = seg - 16
				end
				if board[sq0 - 1] == 1 or board[sq0 + 1] == 1 or board[sq0 - 9] == 1 or board[sq0 - 11] == 1 then
					local cb2 = 3 + r * 2
					smg = smg + cb2
					seg = seg + cb2
				end
				adv = adv + r
			end
			for bi = 1, pawnsB do
				local sq0 = tmpB[bi]
				local r, f = PRE.R[sq0], PRE.F[sq0]
				if pawnCntB[f + 2] > 1 then
					smg = smg + 8
					seg = seg + 14
				end
				if pawnCntB[f + 1] == 0 and pawnCntB[f + 3] == 0 then
					smg = smg + 10
					seg = seg + 16
				end
				if board[sq0 - 1] == 9 or board[sq0 + 1] == 9 or board[sq0 + 9] == 9 or board[sq0 + 11] == 9 then
					local cb2 = 3 + (7 - r) * 2
					smg = smg - cb2
					seg = seg - cb2
				end
				adv = adv - (7 - r)
			end
			PH.KEY[pslot] = PH.h2
			PH.PAWNS[pslot], PH.PW[pslot], PH.PB[pslot] = pawns, pawnsW, pawnsB
			PH.WC0[pslot], PH.WC1[pslot], PH.BC0[pslot], PH.BC1[pslot] = wPC0, wPC1, bPC0, bPC1
			PH.SMG[pslot], PH.SEG[pslot], PH.ADV[pslot] = smg, seg, adv
			dmg = dmg + smg * style.struct + adv * style.advance
			deg = deg + seg * style.struct
		end
	end

	-- pass 2: pieces & dynamic passed pawns
	for c = 1, 2 do
		local plist = PLS[c]
		for li = 1, PLNUM[c] do
			local sq = plist[li]
			local r = PRE.R[sq]
			local f = PRE.F[sq]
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
							if r > wBestPassR then wBestPassR, wPassSq = r, sq end
							if r >= 4 and (board[sq - 9] == 1 or board[sq - 11] == 1) then
								dmg = dmg + 16
								deg = deg + 28
							end
							if r >= 2 then
								local ps = 92 + f
								deg = deg + (kdist(kingSq2, ps) - kdist(kingSq1, ps)) * (r - 1) * 2
							end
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
							local ob = (f >= 2 and f <= 5) and 28 or 20
							dmg = dmg + ob * style.struct
							deg = deg + (ob - 10) * style.struct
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
							wBishopCol = PRE.ODD[sq]
							local same = (wBishopCol == 0) and wPC0 or wPC1
							local b = (cnt - 6) * MOB_B * mobMul
							if same > 3 then b = b - (same - 3) * 3 * style.struct end
							if r >= 3 and r <= 5 and (board[sq - 9] == 1 or board[sq - 11] == 1)
								and maxB[f + 1] <= r and maxB[f + 3] <= r then
								local ob = (f >= 2 and f <= 5) and 18 or 12
								dmg = dmg + ob * style.struct
								deg = deg + (ob - 4) * style.struct
							end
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
							if wRookF1 == f and pawnCntW[f + 2] == 0 then
								local rb = (pawnCntB[f + 2] == 0) and 16 or 10
								dmg = dmg + rb
								deg = deg + rb + 4
							elseif wRookF1 == -1 then
								wRookF1 = f
							end
							if pawnCntW[f + 2] > 0 and minW[f + 2] > r
								and maxB[f + 1] <= minW[f + 2] and maxB[f + 2] <= minW[f + 2] and maxB[f + 3] <= minW[f + 2] then
								dmg = dmg + 12
								deg = deg + 22
							end
							if pawnCntB[f + 2] > 0 and maxB[f + 2] < r
								and minW[f + 1] >= maxB[f + 2] and minW[f + 2] >= maxB[f + 2] and minW[f + 3] >= maxB[f + 2] then
								dmg = dmg + 10
								deg = deg + 18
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
							if r == 6 then
								dmg = dmg + 12
								deg = deg + 18
							end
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
							if r < bBestPassR then bBestPassR, bPassSq = r, sq end
							if r <= 3 and (board[sq + 9] == 9 or board[sq + 11] == 9) then
								dmg = dmg - 16
								deg = deg - 28
							end
							if r <= 5 then
								local ps = 22 + f
								deg = deg - (kdist(kingSq1, ps) - kdist(kingSq2, ps)) * (6 - r) * 2
							end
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
							local ob = (f >= 2 and f <= 5) and 28 or 20
							dmg = dmg - ob * style.struct
							deg = deg - (ob - 10) * style.struct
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
							bBishopCol = PRE.ODD[sq]
							local same = (bBishopCol == 0) and bPC0 or bPC1
							local b = (cnt - 6) * MOB_B * mobMul
							if same > 3 then b = b - (same - 3) * 3 * style.struct end
							if r >= 2 and r <= 4 and (board[sq + 9] == 9 or board[sq + 11] == 9)
								and minW[f + 1] >= r and minW[f + 3] >= r then
								local ob = (f >= 2 and f <= 5) and 18 or 12
								dmg = dmg - ob * style.struct
								deg = deg - (ob - 4) * style.struct
							end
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
							if bRookF1 == f and pawnCntB[f + 2] == 0 then
								local rb = (pawnCntW[f + 2] == 0) and 16 or 10
								dmg = dmg - rb
								deg = deg - rb - 4
							elseif bRookF1 == -1 then
								bRookF1 = f
							end
							if pawnCntB[f + 2] > 0 and maxB[f + 2] < r
								and minW[f + 1] >= maxB[f + 2] and minW[f + 2] >= maxB[f + 2] and minW[f + 3] >= maxB[f + 2] then
								dmg = dmg - 12
								deg = deg - 22
							end
							if pawnCntW[f + 2] > 0 and minW[f + 2] > r
								and maxB[f + 1] <= minW[f + 2] and maxB[f + 2] <= minW[f + 2] and maxB[f + 3] <= minW[f + 2] then
								dmg = dmg - 10
								deg = deg - 18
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
							if r == 1 then
								dmg = dmg - 12
								deg = deg - 18
							end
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
		if qsq1 ~= 25 and qsq1 ~= 0 and devW >= 2 then dmg = dmg - 14 end
		if qsq2 ~= 95 and qsq2 ~= 0 and devB >= 2 then dmg = dmg + 14 end
		if qsq2 ~= 0 and (kingSq1 == 25 or kingSq1 == 26) then dmg = dmg - 14 end
		if qsq1 ~= 0 and (kingSq2 == 95 or kingSq2 == 96) then dmg = dmg + 14 end
		if (kingSq1 == 27 or kingSq1 == 28) and (board[28] == 4 or board[29] == 4) and band(castle, 1) == 0 then dmg = dmg - 45 end
		if (kingSq1 == 24 or kingSq1 == 23) and (board[22] == 4 or board[23] == 4) and band(castle, 2) == 0 then dmg = dmg - 45 end
		if (kingSq2 == 97 or kingSq2 == 98) and (board[98] == 12 or board[99] == 12) and band(castle, 4) == 0 then dmg = dmg + 45 end
		if (kingSq2 == 94 or kingSq2 == 93) and (board[92] == 12 or board[93] == 12) and band(castle, 8) == 0 then dmg = dmg + 45 end
		if board[35] == 1 and board[45] ~= 0 then dmg = dmg - 18 end
		if board[36] == 1 and board[46] ~= 0 then dmg = dmg - 18 end
		if board[85] == 9 and board[75] ~= 0 then dmg = dmg + 18 end
		if board[86] == 9 and board[76] ~= 0 then dmg = dmg + 18 end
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

	-- unstoppable passed pawn vs piece-less defender (rule of the square)
	if bMinor == 0 and bHeavy == 0 and wPassSq ~= 0 then
		local wf = PRE.F[wPassSq]
		local clear = true
		for s = wPassSq + 10, 92 + wf, 10 do
			if board[s] ~= 0 then clear = false; break end
		end
		if clear then
			local distPromo = 7 - wBestPassR - (wBestPassR == 1 and 1 or 0)
			local kingD = kdist(kingSq2, 92 + wf) - (side == 2 and 1 or 0)
			if distPromo < kingD then
				dmg = dmg + 180
				deg = deg + 360
			end
		end
	end
	if wMinor == 0 and wHeavy == 0 and bPassSq ~= 0 then
		local bf = PRE.F[bPassSq]
		local clear = true
		for s = bPassSq - 10, 22 + bf, -10 do
			if board[s] ~= 0 then clear = false; break end
		end
		if clear then
			local distPromo = bBestPassR - (bBestPassR == 6 and 1 or 0)
			local kingD = kdist(kingSq1, 22 + bf) - (side == 1 and 1 or 0)
			if distPromo < kingD then
				dmg = dmg - 180
				deg = deg - 360
			end
		end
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
		local r = PRE.R[k]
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
					local fi = PRE.F[s1]
					if pawnCntW[fi + 2] == 0 and pawnCntB[fi + 2] == 0 then
						sh = sh - 12
					end
				end
			end
			dmg = dmg + sh * ((rootSide == 1) and style.shield or 1.0)
		end
		k = kingSq2
		r = PRE.R[k]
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
					local fi = PRE.F[s1]
					if pawnCntW[fi + 2] == 0 and pawnCntB[fi + 2] == 0 then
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
local EV_SIZE = 131072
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
	if half >= 40 then
		local rem = 100 - half
		if rem < 0 then rem = 0 end
		total = (total * rem) // 60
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
local TT_SIZE = 524288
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
for i = 1, 8192 do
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
-- T.yieldEvery, T.yieldMin, T.yieldMax, T.nextYield, T.searchStart, T.selDepth, T.lastBeat moved into T

local function checkLimits()
	local now = clock()
	T.lastBeat = now
	if T._abortRequested then
		stopFlag = true
		return
	end
	if now >= deadline and not T._inDepth1 then
		stopFlag = true
		return
	end
	if cancelFn and cancelFn() then
		stopFlag = true
		return
	end
	if yieldFn and now >= T.nextYield then
		local y0 = clock()
		local waited = yieldFn()
		local y1 = clock()
		T._wait = (T._wait or 0) + (y1 - y0)
		-- 60fps-friendly frame slice (~45% ponder/live-review, ~60% standard, ~70% foreground search)
		if type(waited) == "number" and waited > 0 then
			if waited > 0.025 then waited = 0.025 end
			local frac = (T.yieldMax >= 0.015) and 2.35 or ((T.yieldMax >= 0.008) and 1.15 or 0.45)
			local slice = waited * frac
			if slice < T.yieldMin then slice = T.yieldMin elseif slice > T.yieldMax then slice = T.yieldMax end
			T.yieldEvery = slice
		end
		T.nextYield = y1 + T.yieldEvery
		if T._abortRequested or (cancelFn and cancelFn()) then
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
	NMP_BASE = 3, NMP_DIV = 4, NMP_MIN = 3, ASP = 22, SEE_PRUNE = 80, DELTA = 200, MIN_GEN = 1,
}
T.QUIETS = {}
for qi = 0, MAXPLY + 4 do
	T.QUIETS[qi] = {}
end
T._wait = 0
T._abortRequested = false
T._inDepth1 = false
T.yieldEvery = 0.014
T.yieldMin = 0.010
T.yieldMax = 0.022
T.nextYield = 0
T.searchStart = 0
T.selDepth = 0
T.lastBeat = 0
T.rootInCheck = false
T.sessionSalt = bxor(floor((clock() * 1000000) % 2147483647), 0x9E3779B9)
T.CAPHIST = {}
for i = 1, 4608 do T.CAPHIST[i] = 0 end
local FEAT = { qchecks = true, razor = true, improving = true, singular = false, lmrhist = true, notimprovingLMR = true, sacsafe = true, matethreat = true, queenthreat = true }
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
	local hbase = (side == 1) and -64 or 4032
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
				local p = board[from]
				local at = PTYPE[p]
				local at12 = (p < 9) and (p - 1) or (p - 3)
				local ch = T.CAPHIST[(at12 * 6 + vt - 1) * 64 + SQ64[to]]
				if vt >= at then
					sc = 2000000 + vt * 32 - at + ch // 32
				else
					local s = see(m)
					if s >= 0 then
						sc = 2000000 + vt * 32 - at + ch // 32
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
				local p = board[from]
				local pstDelta = PSTMG[p][to] - PSTMG[p][from]
				if side == 2 then pstDelta = -pstDelta end
				sc = HISTORY[hbase + SQ64[from] * 64 + SQ64[to]] + pstDelta
				if flag >= 3 then sc = sc + 400 end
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
-- cheap "does the move just made give check?" (direct + discovered), replaces a full attack scan
------------------------------------------------------------------------------------------------
-- called AFTER makeMove: board is updated and `side` is already the opponent; us = the mover
local function givesCheckAfter(from, to, flag, us)
	local ek = (us == 1) and kingSq2 or kingSq1
	if flag >= 2 then
		return isAttacked(ek, us) -- castling / en passant: rare, use the full test
	end
	local pt = PTYPE[board[to]]
	if pt == 1 then
		if us == 1 then
			if to + 9 == ek or to + 11 == ek then return true end
		elseif to - 9 == ek or to - 11 == ek then
			return true
		end
	elseif pt == 2 then
		local d = ek - to
		if d == 21 or d == 19 or d == 12 or d == 8 or d == -8 or d == -12 or d == -19 or d == -21 then
			return true
		end
	end
	local own = (us == 1) and 0 or 8
	local bishop, rook, queen = own + 3, own + 4, own + 5
	local row = RAYDIR[ek]
	local step = row[to]
	if step ~= 0 then
		local sq = ek + step
		local q = board[sq]
		while q == 0 do
			sq = sq + step
			q = board[sq]
		end
		if step == 1 or step == -1 or step == 10 or step == -10 then
			if q == rook or q == queen then return true end
		elseif q == bishop or q == queen then
			return true
		end
	end
	step = row[from]
	if step ~= 0 then
		local sq = ek + step
		local q = board[sq]
		while q == 0 do
			sq = sq + step
			q = board[sq]
		end
		if step == 1 or step == -1 or step == 10 or step == -10 then
			if q == rook or q == queen then return true end
		elseif q == bishop or q == queen then
			return true
		end
	end
	return false
end

------------------------------------------------------------------------------------------------
-- quiescence search
------------------------------------------------------------------------------------------------
local function qsearch(alpha, beta, ply, chk, qd)
	nodes = nodes + 1
	if nodes % 512 == 0 then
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
	if ttKey[idx] == h2 and ttGen[idx] >= T.MIN_GEN then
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
			local score = -qsearch(-beta, -alpha, ply + 1, givesCheckAfter(from, to, flag, 3 - side), qd + 1)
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
						if ttGen[idx] < T.MIN_GEN or ttKey[idx] ~= h2 or ttDepth[idx] <= 0 then
							ttKey[idx], ttMove[idx], ttScore[idx], ttDepth[idx], ttFlag[idx], ttGen[idx] = h2, m, ttStoreScore(score, ply), 0, 2, ttGeneration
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
	-- O(1) geometric pre-filter avoids 85-90% of wasted makeMove/unmakeMove pairs on non-checking moves
	if FEAT.qchecks and qd == 0 and not incheck and best < beta and stand + 240 >= alpha and ply < MAXPLY - 4 and ((beta - alpha) > 1 or ply <= 6) then
		local ek = (side == 1) and kingSq2 or kingSq1
		local ekRow = RAYDIR[ek]
		local knd = PRE.KNDELTA
		local pc1 = (side == 1) and 9 or -9
		local pc2 = (side == 1) and 11 or -11
		local n2 = generate(list, false)
		for i = 1, n2 do
			local m = list[i]
			local rest = m // 128
			local to = rest % 128
			rest = rest // 128
			local promo = rest % 8
			local flag = rest // 8
			if board[to] == 0 and promo == 0 and flag ~= 2 then
				local qfrom = m % 128
				local canChk = (flag >= 3) or (ekRow[qfrom] ~= 0)
				if not canChk then
					local qpt = PTYPE[board[qfrom]]
					if qpt == 1 then
						canChk = (to + pc1 == ek or to + pc2 == ek)
					elseif qpt == 2 then
						canChk = knd[ek - to] == true
					elseif qpt == 3 then
						local sd = ekRow[to]
						canChk = (sd == 11 or sd == 9 or sd == -9 or sd == -11)
					elseif qpt == 4 then
						local sd = ekRow[to]
						canChk = (sd == 10 or sd == 1 or sd == -10 or sd == -1)
					elseif qpt == 5 then
						canChk = (ekRow[to] ~= 0)
					end
				end
				if canChk and see(m) >= 0 and makeMove(m, false) then
					if givesCheckAfter(qfrom, to, flag, 3 - side) then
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
					else
						unmakeMove(m)
					end
				end
			end
		end
	end

	if ttGen[idx] < T.MIN_GEN or ttKey[idx] ~= h2 or ttDepth[idx] <= 0 then
		local fl = (best > origAlpha) and 1 or 3
		ttKey[idx], ttMove[idx], ttScore[idx], ttDepth[idx], ttFlag[idx], ttGen[idx] = h2, bestMove, ttStoreScore(best, ply), 0, fl, ttGeneration
	end
	return best
end

local function isPseudoLegal(m)
	local from = m % 128
	local rest = m // 128
	local to = rest % 128
	rest = rest // 128
	local promo = rest % 8
	local flag = rest // 8
	local p = board[from]
	if p == 0 or p == 16 or PCOL[p] ~= side then return false end
	local dst = board[to]
	if dst == 16 or (dst ~= 0 and PCOL[dst] == side) then return false end
	local pt = PTYPE[p]
	if flag >= 3 then
		if pt ~= 6 then return false end
		if side == 1 then
			if from ~= 26 then return false end
			if flag == 3 then
				return to == 28 and band(castle, 1) ~= 0 and board[27] == 0 and board[28] == 0 and board[29] == 4 and not isAttacked(26, 2) and not isAttacked(27, 2)
			elseif flag == 4 then
				return to == 24 and band(castle, 2) ~= 0 and board[25] == 0 and board[24] == 0 and board[23] == 0 and board[22] == 4 and not isAttacked(26, 2) and not isAttacked(25, 2)
			end
		else
			if from ~= 96 then return false end
			if flag == 3 then
				return to == 98 and band(castle, 4) ~= 0 and board[97] == 0 and board[98] == 0 and board[99] == 12 and not isAttacked(96, 1) and not isAttacked(97, 1)
			elseif flag == 4 then
				return to == 94 and band(castle, 8) ~= 0 and board[95] == 0 and board[94] == 0 and board[93] == 0 and board[92] == 12 and not isAttacked(96, 1) and not isAttacked(95, 1)
			end
		end
		return false
	end
	if promo ~= 0 and (pt ~= 1 or PRE.R[to] ~= ((side == 1) and 7 or 0)) then return false end
	if pt == 1 then
		local up = (side == 1) and 10 or -10
		if flag == 2 then
			return to == ep and dst == 0 and (to - from == up + 1 or to - from == up - 1) and board[(side == 1) and (to - 10) or (to + 10)] == ((side == 1) and 9 or 1)
		elseif flag == 1 then
			return to == from + 2 * up and dst == 0 and board[from + up] == 0 and PRE.R[from] == ((side == 1) and 1 or 6)
		elseif to == from + up then
			return dst == 0 and (promo ~= 0 or PRE.R[to] ~= ((side == 1) and 7 or 0))
		elseif to == from + up + 1 or to == from + up - 1 then
			return dst ~= 0 and (promo ~= 0 or PRE.R[to] ~= ((side == 1) and 7 or 0))
		end
		return false
	elseif pt == 2 then
		local d = to - from
		return d == 21 or d == 19 or d == 12 or d == 8 or d == -8 or d == -12 or d == -19 or d == -21
	elseif pt == 6 then
		local dr = PRE.R[to] - PRE.R[from]
		local df = PRE.F[to] - PRE.F[from]
		return dr >= -1 and dr <= 1 and df >= -1 and df <= 1
	end
	local step = RAYDIR[from][to]
	if step == 0 then return false end
	if pt == 3 and (step == 1 or step == -1 or step == 10 or step == -10) then return false end
	if pt == 4 and (step == 9 or step == -9 or step == 11 or step == -11) then return false end
	local s = from + step
	while s ~= to do
		if board[s] ~= 0 then return false end
		s = s + step
	end
	return true
end

local function mayGiveCheck(from, to, flag, us)
	if flag >= 2 then return true end
	local ek = (us == 1) and kingSq2 or kingSq1
	local row = RAYDIR[ek]
	local d0 = row[from]
	if d0 ~= 0 and row[to] ~= d0 then
		local s = from + d0
		local q = board[s]
		while q == 0 do s = s + d0; q = board[s] end
		local own = (us == 1) and 0 or 8
		if q == own + 5
			or ((d0 == 1 or d0 == -1 or d0 == 10 or d0 == -10) and q == own + 4)
			or ((d0 == 9 or d0 == -9 or d0 == 11 or d0 == -11) and q == own + 3) then
			return true
		end
	end
	local pt = PTYPE[board[from]]
	if pt == 1 then
		return (us == 1) and (to + 9 == ek or to + 11 == ek) or (to - 9 == ek or to - 11 == ek)
	elseif pt == 2 then
		local d = ek - to
		return d == 21 or d == 19 or d == 12 or d == 8 or d == -8 or d == -12 or d == -19 or d == -21
	elseif pt == 3 then
		local sd = row[to]
		return sd == 11 or sd == 9 or sd == -9 or sd == -11
	elseif pt == 4 then
		local sd = row[to]
		return sd == 10 or sd == 1 or sd == -10 or sd == -1
	elseif pt == 5 then
		return row[to] ~= 0
	end
	return false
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
	if nodes % 512 == 0 then
		checkLimits()
	end
	if stopFlag then
		return 0
	end
	if ply > T.selDepth then
		T.selDepth = ply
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
	if incheck and ply < 48 then
		depth = depth + 1
	end

	-- hunted-queen extension: when our queen is attacked by a cheaper piece we must react, so these
	-- lines are searched one ply deeper (gated at depth >= 2 so leaf nodes stay fast)
	if FEAT.queenthreat and depth >= 2 and not incheck and ply < 48 and not excl then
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
	if ttKey[idx] == h2 and ttGen[idx] >= T.MIN_GEN then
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
		if FEAT.razor and depth <= 2 and staticEval + 280 + 130 * (depth - 1) <= alpha then
			local q = qsearch(alpha, beta, ply, false, 0)
			if q <= alpha then
				return q
			end
		end
		-- reverse futility (static null move)
		local rfpMargin = (improving and (T.RFP - 12) or T.RFP) * depth
		if depth <= T.RFP_DEPTH and staticEval - rfpMargin >= beta and staticEval < MATE_BOUND then
			return staticEval - rfpMargin
		end
		-- null move (zugzwang-guarded in late minor-only endgames)
		if canNull and depth >= T.NMP_MIN and staticEval >= beta and (((side == 1) and npm1 or npm2) >= 2 or phase >= 4) then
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
				if phase <= 6 and depth >= 6 then
					local v = search(depth - 1 - R, beta - 1, beta, ply, false, false, false)
					if stopFlag then return 0 end
					if v >= beta then return score end
				else
					return score
				end
			end
			if FEAT.matethreat and score < -MATE_BOUND then
				depth = depth + 1 -- passing loses to a mate threat: calculate this node deeper
			end
		end
	end

	-- internal iterative reduction
	if ttm == 0 and not incheck and (depth >= 6 or (not isPV and depth >= 4)) then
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
	if FEAT.singular and not excl and depth >= 7 and ttm ~= 0 and tthit and ttdepth >= depth - 3 and ttflag ~= 3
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

	local origAlpha = alpha
	local bestScore = -INF
	local bestMove = 0
	local legal = 0
	local quietsTried = 0
	local quiets = T.QUIETS[ply]
	local CAPHIST = T.CAPHIST

	if ttm ~= 0 and ttm ~= excl and isPseudoLegal(ttm) then
		local from = ttm % 128
		local rest = ttm // 128
		local to = rest % 128
		rest = rest // 128
		local promo = rest % 8
		local flag = rest // 8
		local isCapture = (board[to] ~= 0) or flag == 2
		local isQuiet = (not isCapture) and promo == 0
		if makeMove(ttm, incheck) then
			legal = 1
			local givesCheck = givesCheckAfter(from, to, flag, 3 - side)
			local newDepth = depth - 1
			local advPawn = promo == 0 and PTYPE[board[to]] == 1 and (((3 - side == 1) and PRE.R[to] >= 5) or ((3 - side == 2) and PRE.R[to] <= 2))
			if singular then
				newDepth = newDepth + 1
			elseif advPawn and (((3 - side == 1) and PRE.R[to] == 6) or ((3 - side == 2) and PRE.R[to] == 1)) and depth >= 2 and ply < 48 then
				newDepth = newDepth + 1
			end
			MOVEAT[ply] = ttm
			PIECEAT[ply] = board[to]
			local score = -search(newDepth, -beta, -alpha, ply + 1, isPV, true, givesCheck)
			local capVictim = isCapture and (flag == 2 and 1 or (uCapt[sp - 1] ~= 0 and PTYPE[uCapt[sp - 1]] or 0)) or 0
			local moverCode = board[to]
			unmakeMove(ttm)
			if stopFlag then return 0 end
			if isQuiet and score <= alpha then
				quietsTried = 1
				quiets[1] = ttm
			end
			bestScore = score
			bestMove = ttm
			if score > alpha then
				alpha = score
				local pvn = PV[ply]
				pvn[1] = ttm
				local child = PV[ply + 1]
				local cl = PVLEN[ply + 1]
				for j = 1, cl do pvn[j + 1] = child[j] end
				PVLEN[ply] = cl + 1
				if score >= beta then
					local bonus = depth * depth * 16
					if bonus > 1400 then bonus = 1400 end
					if isCapture and capVictim >= 1 then
						local at12 = (moverCode < 9) and (moverCode - 1) or (moverCode - 3)
						local ci = (at12 * 6 + capVictim - 1) * 64 + SQ64[to]
						local ch = CAPHIST[ci]
						local cv = ch + bonus - (ch * bonus) // 16384
						if cv > 16384 then cv = 16384 elseif cv < -16384 then cv = -16384 end
						CAPHIST[ci] = cv
					elseif isQuiet then
						if KILLER1[ply] ~= ttm then KILLER2[ply] = KILLER1[ply]; KILLER1[ply] = ttm end
						if cmIdx ~= 0 then COUNTER[cmIdx] = ttm end
						local hbase = (side == 1) and -64 or 4032
						local sqTo64 = SQ64[to]
						local hi = hbase + SQ64[from] * 64 + sqTo64
						local h = HISTORY[hi]
						local v = h + bonus - (h * bonus) // 16384
						if v > 16384 then v = 16384 elseif v < -16384 then v = -16384 end
						HISTORY[hi] = v
					end
					if ttGen[idx] < T.MIN_GEN or ttdepth <= depth or ttKey[idx] ~= h2 or ttGen[idx] ~= ttGeneration then
						ttKey[idx], ttMove[idx], ttScore[idx], ttDepth[idx], ttFlag[idx], ttGen[idx] = h2, ttm, ttStoreScore(bestScore, ply), depth, 2, ttGeneration
					end
					return bestScore
				end
			end
		end
	end

	local list, scores = MV[ply], MSC[ply]
	local n = generate(list, false)
	scoreMoves(list, scores, n, 0, ply, cm)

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

		local preSkip = false
		local advPawnPre = promo == 0 and PTYPE[board[from]] == 1 and (((side == 1) and PRE.R[to] >= 5) or ((side == 2) and PRE.R[to] <= 2))
		if legal > 0 and not isPV and not incheck and isQuiet and not advPawnPre and bestScore > -MATE_BOUND then
			local eks = (side == 1) and kingSq2 or kingSq1
			if not (FEAT.sacsafe and kdist(to, eks) <= 2) then
				if ((depth <= T.LMP_DEPTH and (legal + 1) > T.LMP_BASE + depth * depth + (improving and depth * depth // 2 or 0))
					or (depth <= T.FUT_DEPTH and staticEval + T.FUT_BASE + T.FUT_STEP * depth <= alpha))
					and not mayGiveCheck(from, to, flag, side) then
					preSkip = true
				end
			end
		end
		if m ~= excl and m ~= ttm and not pruneCapture and not preSkip and makeMove(m, incheck) then
			legal = legal + 1
			local givesCheck = givesCheckAfter(from, to, flag, 3 - side)
			local newDepth = depth - 1
			local advPawn = advPawnPre
			if advPawn and (((3 - side == 1) and PRE.R[to] == 6) or ((3 - side == 2) and PRE.R[to] == 1)) and depth >= 2 and ply < 48 then
				newDepth = newDepth + 1
			end
			do
				MOVEAT[ply] = m
				PIECEAT[ply] = board[to]
				local score
				if legal == 1 then
					score = -search(newDepth, -beta, -alpha, ply + 1, isPV, true, givesCheck)
				else
					local reduction = 0
					if depth >= 3 and legal > 3 and isQuiet and not incheck and givesCheck == false and not advPawn then
						local dd = depth > 63 and 63 or depth
						local mm = legal > 63 and 63 or legal
						reduction = LMR[dd][mm]
						if isPV then reduction = reduction - 1 end
						if m == KILLER1[ply] or m == KILLER2[ply] or m == cm then reduction = reduction - 1 end
						if FEAT.notimprovingLMR and not improving then reduction = reduction + 1 end
						if FEAT.lmrhist then
							local hv = HISTORY[((3 - side == 1) and -64 or 4032) + SQ64[from] * 64 + SQ64[to]]
							if hv > 5000 then
								reduction = reduction - 1
							elseif hv < -4500 then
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
				local capVictim = isCapture and (flag == 2 and 1 or (uCapt[sp - 1] ~= 0 and PTYPE[uCapt[sp - 1]] or 0)) or 0
				local moverCode = board[to]
				unmakeMove(m)
				if stopFlag then
					return 0
				end

				if isQuiet and score <= alpha then
					quietsTried = quietsTried + 1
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
							if isCapture and capVictim >= 1 then
								local bonus = depth * depth * 16
								if bonus > 1400 then bonus = 1400 end
								local at12 = (moverCode < 9) and (moverCode - 1) or (moverCode - 3)
								local ci = (at12 * 6 + capVictim - 1) * 64 + SQ64[to]
								local ch = CAPHIST[ci]
								local cv = ch + bonus - (ch * bonus) // 16384
								if cv > 16384 then cv = 16384 elseif cv < -16384 then cv = -16384 end
								CAPHIST[ci] = cv
							elseif isQuiet then
								if KILLER1[ply] ~= m then
									KILLER2[ply] = KILLER1[ply]
									KILLER1[ply] = m
								end
								if cmIdx ~= 0 then
									COUNTER[cmIdx] = m
								end
								local hbase = (side == 1) and -64 or 4032
								local bonus = depth * depth * 16
								if bonus > 1200 then bonus = 1200 end
								local hi = hbase + SQ64[from] * 64 + SQ64[to]
								local h = HISTORY[hi]
								local v = h + bonus - (h * bonus) // 16384
								if v > 16384 then v = 16384 elseif v < -16384 then v = -16384 end
								HISTORY[hi] = v
								for j = 1, quietsTried do
									local qm = quiets[j]
									local qf = qm % 128
									local qt = (qm // 128) % 128
									local qi = hbase + SQ64[qf] * 64 + SQ64[qt]
									local qh = HISTORY[qi]
									local qv = qh - bonus - (qh * bonus) // 16384
									if qv > 16384 then qv = 16384 elseif qv < -16384 then qv = -16384 end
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
	if ttGen[idx] < T.MIN_GEN or ttdepth <= depth or ttKey[idx] ~= h2 or ttGen[idx] ~= ttGeneration then
		if ttKey[idx] ~= h2 or ttGen[idx] < T.MIN_GEN or bestMove ~= 0 then
			ttMove[idx] = bestMove
		end
		ttKey[idx] = h2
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
["2105153330_3423950716"]={{"e2e4",38,"A,D,P,N,G,Tal,Petrosian,Fischer,Kasparov,Karpov,Carlsen,Capablanca,Morphy,Alien","Sicilian: Wing Gambit"},{"d2d4",32,"A,D,P,N,G,Tal,Petrosian,Fischer,Kasparov,Karpov,Carlsen,Capablanca,Morphy,Alien","Blackmar-Diemer Gambit"},{"c2c4",14,"P,N,Karpov,Carlsen,D,Petrosian,Kasparov",""},{"g1f3",12,"P,N,Fischer,Carlsen,Capablanca,A,G,Tal","Reti Gambit"},{"f2f4",4,"A,G,Alien,Tal","Bird's Opening: From's Gambit"},{"b2b3",4,"N,A,Fischer,Carlsen",""}},
["684420154_3972914460"]={{"e7e5",30,"A,D,P,N,G,Tal,Petrosian,Fischer,Karpov,Carlsen,Capablanca,Morphy,Kasparov,Alien","Italian: Evans Gambit Accepted"},{"c7c5",28,"A,D,P,N,G,Tal,Petrosian,Fischer,Kasparov,Karpov,Carlsen,Morphy,Alien","Sicilian: Wing Gambit"},{"e7e6",14,"A,P,N,Fischer,Kasparov,Karpov,Tal,Carlsen,G","French: Advance Milner-Barry Gambit"},{"c7c6",14,"A,D,P,N,G,Tal,Petrosian,Karpov,Alien,Capablanca,Carlsen,Kasparov","Caro-Kann: Alien Gambit"},{"d7d5",8,"A,N,D,Carlsen,G,Tal,Alien","Scandinavian: Icelandic Gambit"},{"d7d6",6,"A,D,Petrosian,Kasparov,N,Fischer",""},{"g7g6",4,"N",""},{"g8f6",4,"A,N,Tal",""},{"b8c6",3,"N",""}},
["3253743854_979365912"]={{"g1f3",24,"A,D,P,N,G,Tal,Petrosian,Fischer,Karpov,Carlsen,Capablanca,Morphy,Kasparov,Alien","Italian: Evans Gambit Accepted"},{"b1c3",8,"A,N,G,Tal,Morphy","Vienna Gambit"},{"f2f4",7,"A,G,Tal,Morphy,Alien","King's Gambit"},{"d2d4",7,"A,G,Tal,Morphy,Alien","Danish Gambit"},{"f1c4",7,"P,A,G,Morphy,Tal,Alien","Bishop's Opening: Urusov Gambit"}},
["1463094049_1014714665"]={{"b8c6",21,"A,D,P,N,G,Tal,Petrosian,Fischer,Karpov,Carlsen,Capablanca,Morphy,Kasparov,Alien","Italian: Evans Gambit Accepted"},{"g8f6",7,"A,D,G,Petrosian,Carlsen,N,Karpov,Alien,Tal","Petrov: Stafford Gambit"},{"d7d6",1,"N",""},{"d7d5",4,"A,G,Alien,Tal","Elephant Gambit"},{"f7f5",4,"A,G,Alien,Tal","Latvian Gambit"}},
["408951392_2125392182"]={{"f1b5",10,"A,D,P,N,G,Tal,Petrosian,Fischer,Karpov,Carlsen,Capablanca,Kasparov,Morphy","Ruy Lopez: Marshall Attack"},{"f1c4",8,"A,P,G,Tal,Karpov,Carlsen,Morphy,N,Kasparov,Alien","Italian: Evans Gambit Accepted"},{"d2d4",8,"A,N,G,Morphy,Kasparov,Tal","Scotch Gambit: Mainline"},{"b1c3",6,"N,A,G,Alien,Tal","Four Knights: Halloween Gambit"},{"c2c3",6,"N,A,Carlsen",""}},
["1771541017_3779789203"]={{"a7a6",8,"A,P,N,G,Tal,Fischer,Karpov,Capablanca,Kasparov,Carlsen,Petrosian,Morphy","Ruy Lopez: Marshall Attack"},{"g8f6",7,"D,P,N,Petrosian,Carlsen,Karpov",""},{"f7f5",7,"A,G,Tal,Alien","Schliemann Gambit"},{"d7d6",1,"A",""}},
["978157378_554420112"]={{"b5a4",8,"A,N,G,Tal,Fischer,Karpov,Capablanca,Kasparov,Carlsen,P,Petrosian,Morphy","Ruy Lopez: Marshall Attack"},{"b5c6",1,"P,Fischer",""}},
["1535189885_2184785354"]={{"g8f6",8,"A,N,G,Tal,Fischer,Karpov,Capablanca,Kasparov,Carlsen,P,Petrosian,Morphy","Ruy Lopez: Marshall Attack"}},
["2950282901_2573271184"]={{"e1g1",8,"A,N,G,Tal,Fischer,Karpov,Capablanca,Kasparov,Carlsen,P,Petrosian,Morphy","Ruy Lopez: Marshall Attack"}},
["1215707678_1770130692"]={{"f8e7",8,"A,N,G,Tal,Fischer,Karpov,Capablanca,Kasparov,Carlsen,P,Petrosian","Ruy Lopez: Marshall Attack"},{"f6e4",1,"N,A,Tal",""},{"b7b5",4,"A,N,Kasparov,Morphy",""}},
["564414734_3091100876"]={{"f1e1",8,"A,N,G,Tal,Fischer,Karpov,Capablanca,Kasparov,Carlsen,P,Petrosian","Ruy Lopez: Marshall Attack"}},
["1733487666_1614977624"]={{"b7b5",8,"A,N,G,Tal,Fischer,Karpov,Capablanca,Kasparov,Carlsen,P,Petrosian","Ruy Lopez: Marshall Attack"}},
["1468498599_1572149390"]={{"a4b3",8,"A,N,G,Tal,Fischer,Karpov,Capablanca,Kasparov,Carlsen,P,Petrosian","Ruy Lopez: Marshall Attack"}},
["2596708996_2622929967"]={{"d7d6",2,"N,Fischer,Karpov,Capablanca,A,Kasparov,Carlsen,P,Petrosian",""},{"e8g8",8,"A,G,Tal,Kasparov,N,Carlsen,Karpov","Ruy Lopez: Marshall Attack"}},
["1966156715_1489506985"]={{"c2c3",2,"N,Fischer,Karpov,Capablanca,A,Kasparov,Carlsen,P,Petrosian",""}},
["3998564817_2340888102"]={{"e8g8",2,"N,Fischer,Karpov,Capablanca,A,Kasparov,Carlsen,P,Petrosian",""}},
["491200994_3591943871"]={{"h2h3",2,"N,Fischer,Karpov,Capablanca,A,Kasparov,Carlsen,P,Petrosian",""}},
["3574630371_2021402549"]={{"c6a5",1,"N,Fischer,Karpov,Capablanca",""},{"c6b8",1,"N,Karpov",""},{"c8b7",4,"A,N,Kasparov,Carlsen,Fischer",""},{"h7h6",4,"P,N,Karpov,Petrosian",""}},
["4277888928_3555392071"]={{"b3c2",1,"N,Fischer,Karpov,Capablanca",""}},
["2144763308_3155629629"]={{"c7c5",1,"N,Fischer,Karpov,Capablanca",""}},
["295095992_3228891544"]={{"d2d4",1,"N,Fischer,Karpov,Capablanca",""}},
["206463857_3290713921"]={{"d8c7",1,"N,Fischer,Karpov,Capablanca",""}},
["2588251810_984194986"]={{"d2d4",1,"N,Karpov",""}},
["2275228523_1056516467"]={{"b8d7",1,"N,Karpov",""}},
["657862284_3189514271"]={{"b1d2",1,"N,Karpov",""}},
["4228528192_3679378913"]={{"c8b7",1,"N,Karpov",""}},
["1775551159_3251180726"]={{"c2c3",8,"A,G,Tal,Kasparov","Ruy Lopez: Marshall Attack"},{"a2a4",4,"N,Carlsen,Karpov",""}},
["4071663821_310777913"]={{"d7d5",8,"A,G,Tal,Kasparov","Marshall Attack"}},
["3615956343_2970946307"]={{"e4d5",8,"A,G,Tal,Kasparov","Ruy Lopez: Marshall Attack"}},
["3397653860_1295949680"]={{"f6d5",8,"A,G,Tal,Kasparov","Ruy Lopez: Marshall Attack"}},
["955523926_793321017"]={{"f3e5",8,"A,G,Tal,Kasparov","Ruy Lopez: Marshall Attack"}},
["2449118928_2805866304"]={{"c6e5",8,"A,G,Tal,Kasparov","Ruy Lopez: Marshall Attack"}},
["1461824584_935018140"]={{"e1e5",8,"A,G,Tal,Kasparov","Ruy Lopez: Marshall Attack"}},
["888020167_430336252"]={{"c7c6",8,"A,G,Tal,Kasparov","Ruy Lopez: Marshall Attack"}},
["1928331501_794733307"]={{"d2d3",1,"A,G,Tal",""},{"d2d4",4,"A,G,Tal,Kasparov",""}},
["230252057_3912747428"]={{"e7d6",1,"A,G,Tal",""}},
["2647592945_4195560649"]={{"e1g1",7,"D,N,Petrosian,Carlsen,P,Karpov",""},{"d2d3",1,"P,N,Carlsen,Karpov",""}},
["2053147514_183509341"]={{"f6e4",7,"D,Petrosian,Carlsen,P,N,Karpov",""},{"f8c5",1,"N",""}},
["3978868815_3188035263"]={{"d2d4",7,"D,Petrosian,Carlsen,P,N,Karpov",""}},
["4042265990_3126147174"]={{"e4d6",7,"D,Petrosian,Carlsen,P,N,Karpov",""}},
["375256893_3220860768"]={{"b5c6",7,"D,Petrosian,Carlsen,P,N,Karpov",""}},
["3232205192_54835491"]={{"d7c6",7,"D,Petrosian,Carlsen,P,N,Karpov",""}},
["2657070559_392920461"]={{"d4e5",7,"D,Petrosian,Carlsen,P,N,Karpov",""}},
["1175289867_933231277"]={{"d6f5",7,"D,Petrosian,Carlsen,P,N,Karpov",""}},
["4155089628_3183093637"]={{"d1d8",7,"D,Petrosian,Carlsen,P,N,Karpov",""}},
["193422607_66594076"]={{"e8d8",7,"D,Petrosian,Carlsen,P,N,Karpov",""}},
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
["3745384747_3715605222"]={{"d2d4",1,"N,A,Tal",""}},
["3269895394_3643216959"]={{"b7b5",1,"N,A,Tal",""}},
["4063480439_3838875369"]={{"a4b3",1,"N,A,Tal",""}},
["1064495700_624112200"]={{"d7d5",1,"N,A,Tal",""}},
["440754158_2258641266"]={{"d4e5",1,"N,A,Tal",""}},
["3256316474_2790565458"]={{"c8e6",1,"N,A,Tal",""}},
["3551888371_447844566"]={{"b1d2",1,"N",""},{"c2c3",4,"A,N,Tal",""}},
["143234367_2145611048"]={{"f8c5",1,"N",""}},
["2858601199_2497002864"]={{"c2c3",1,"N",""}},
["2326852144_169980203"]={{"b1c3",7,"A,G,Tal,Alien","Ruy Lopez: Schliemann Gambit"}},
["1587121158_2352351946"]={{"f5e4",7,"A,G,Tal,Alien","Ruy Lopez: Schliemann Gambit"}},
["527974280_162482764"]={{"c3e4",7,"A,G,Tal,Alien","Ruy Lopez: Schliemann Gambit"}},
["3181594810_1110982368"]={{"d7d5",7,"A,G,Tal,Alien","Ruy Lopez: Schliemann Gambit"}},
["2559900928_3786091994"]={{"e4g3",1,"A,G,Tal",""},{"f3e5",4,"A,G,Tal",""}},
["3800453381_1014648726"]={{"f8c5",1,"P,N,Carlsen,Karpov",""}},
["1080889045_3612090318"]={{"c2c3",1,"P,N,Carlsen,Karpov",""}},
["3674825903_67310401"]={{"e8g8",1,"P,N,Carlsen,Karpov",""}},
["1799820382_2958985144"]={{"e1g1",1,"P,N,Carlsen,Karpov",""}},
["3484712983_2843719244"]={{"d7d6",1,"P,N,Carlsen,Karpov",""}},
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
["1165319123_803657300"]={{"f8c5",8,"A,P,G,Tal,Karpov,Carlsen,Morphy,N,Kasparov,Alien","Italian: Evans Gambit Accepted"},{"g8f6",8,"A,G,Tal,Morphy,Alien","Italian: Fried Liver Attack"}},
["3885892611_3302000140"]={{"c2c3",1,"P,Karpov,Carlsen,N,A,Kasparov",""},{"b2b4",8,"A,G,Tal,Morphy,Alien","Italian Game: Evans Gambit"},{"d2d3",4,"N,P,Carlsen,Karpov",""},{"c4f7",4,"A,G,Alien,Tal","Italian: Jerome Gambit"}},
["2096787065_396331651"]={{"g8f6",1,"P,Karpov,Carlsen,N,A,Kasparov",""}},
["2292380561_214411225"]={{"d2d3",1,"P,Karpov,Carlsen",""},{"d2d4",4,"N,A,Carlsen,Kasparov",""}},
["4159417701_3400451206"]={{"d7d6",1,"P,Karpov,Carlsen,N",""}},
["404497482_238053888"]={{"e1g1",1,"P,Karpov,Carlsen,N",""}},
["4289962177_4275267476"]={{"e8g8",1,"P,Karpov,Carlsen,N",""}},
["211927282_2739719949"]={{"f1e1",1,"P,Karpov,Carlsen,N",""}},
["1247241678_2066751897"]={{"a7a6",1,"P,Karpov,Carlsen,N",""}},
["428705941_3144738714"]={{"c4b3",1,"P,Karpov,Carlsen",""},{"a2a4",4,"N,P,Carlsen,Karpov",""}},
["86048718_1107257058"]={{"c8e6",1,"P,Karpov,Carlsen",""}},
["344067591_4246360166"]={{"b1d2",1,"P,Karpov,Carlsen",""}},
["2130741743_2845212881"]={{"c5b4",8,"A,G,Tal,Morphy,Alien","Italian Game: Evans Gambit"}},
["2009969739_3922864585"]={{"c2c3",8,"A,G,Tal,Morphy,Alien","Italian Game: Evans Gambit"}},
["3970555441_983377222"]={{"b4a5",8,"A,G,Tal,Morphy,Alien","Italian Game: Evans Gambit"}},
["3028510911_3943197397"]={{"d2d4",8,"A,G,Tal,Morphy,Alien","Italian Game: Evans Gambit"}},
["2841363830_4015578124"]={{"e5d4",8,"A,G,Tal,Morphy,Alien","Italian Game: Evans Gambit"}},
["2714817295_3449599031"]={{"e1g1",8,"A,G,Tal,Morphy,Alien","Italian Game: Evans Gambit"}},
["1182750596_1031780771"]={{"d4d3",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"},{"g8e7",4,"A,G,Morphy,Tal",""}},
["2995402786_1145986629"]={{"d1b3",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["1665976543_2965236596"]={{"d8f6",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["338282614_2311373381"]={{"e4e5",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["395942743_3130936558"]={{"f6g6",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["2595330649_2527541796"]={{"c1a3",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["1975332879_2754315249"]={{"g8e7",1,"A,G,Tal,Morphy","Italian Game: Evans Gambit"}},
["2972567099_884931342"]={{"d2d4",1,"A",""},{"f3g5",8,"A,G,Tal,Morphy,Alien","Italian: Fried Liver Attack"}},
["2901765106_820923863"]={{"e5d4",1,"A",""}},
["2759753099_304752108"]={{"e1g1",1,"A,G,Morphy,Tal",""}},
["1137834240_3804833912"]={{"f6e4",1,"A,G,Morphy,Tal",""}},
["3566848565_1446807450"]={{"f1e1",1,"A,G,Morphy,Tal",""}},
["2456776457_2386585870"]={{"d7d5",1,"A,G,Morphy,Tal",""}},
["3076053683_768834100"]={{"c4d5",1,"A,G,Morphy,Tal",""}},
["3846388178_3445499182"]={{"d8d5",1,"A,G,Morphy,Tal",""}},
["90859912_1127414021"]={{"b1c3",1,"A,G,Morphy,Tal",""}},
["3510835134_3307553508"]={{"d5a5",1,"A",""}},
["1163715901_3869118912"]={{"d7d5",8,"A,G,Tal,Morphy,Alien","Italian: Fried Liver Attack"},{"f8c5",7,"A,G,Tal,Alien","Traxler Counterattack"}},
["1617645703_1158480634"]={{"e4d5",8,"A,G,Tal,Morphy,Alien","Italian: Fried Liver Attack"}},
["2103990420_3106313865"]={{"f6d5",8,"A,G,Tal,Morphy,Alien","Italian: Fried Liver Attack"},{"c6a5",7,"A,G,Morphy,Tal,N,Kasparov",""},{"b7b5",6,"A,G,Tal,Morphy","Italian: Two Knights Ulvestad"}},
["2400743078_3679524800"]={{"g5f7",8,"A,G,Tal,Morphy,Alien","Italian: Fried Liver Attack"}},
["1860498650_4286992453"]={{"e8f7",8,"A,G,Tal,Morphy,Alien","Italian: Fried Liver Attack"}},
["1131725050_3054912687"]={{"d1f3",8,"A,G,Tal,Morphy,Alien","Italian: Fried Liver Attack"}},
["26948349_2672853759"]={{"f7e6",1,"A,G,Tal,Morphy",""}},
["616797138_2173102414"]={{"b1c3",1,"A,G,Tal,Morphy",""}},
["4041928164_126964399"]={{"c6b4",1,"A,G,Tal,Morphy",""}},
["3305824193_1084532664"]={{"f3e4",1,"A,G,Tal,Morphy",""}},
["24409299_1914976164"]={{"c7c6",1,"A,G,Tal,Morphy",""}},
["1198156025_1155331491"]={{"a2a3",1,"A,G,Tal,Morphy",""}},
["824909897_4050088408"]={{"b4a6",1,"A,G,Tal,Morphy",""}},
["2979695885_3880845072"]={{"d2d4",1,"A,G,Tal,Morphy",""}},
["1451473111_313543547"]={{"c4b5",7,"A,G,Morphy,Tal,N,Kasparov",""}},
["3869488016_2330887416"]={{"c7c6",7,"A,G,Morphy,Tal,N,Kasparov",""}},
["2696785850_3155576575"]={{"d5c6",7,"A,G,Morphy,Tal,N,Kasparov",""}},
["2155531639_3814486589"]={{"b7c6",7,"A,G,Morphy,Tal,N,Kasparov",""}},
["583588607_192143540"]={{"b5e2",1,"A,G,Morphy,Tal",""}},
["110033702_3835735475"]={{"h7h6",1,"A,G,Morphy,Tal",""}},
["1109504973_4284290497"]={{"g5f3",1,"A,G,Morphy,Tal",""}},
["3058733259_763232015"]={{"e5e4",1,"A,G,Morphy,Tal",""}},
["2661456336_2122783900"]={{"f3e5",1,"A,G,Morphy,Tal",""}},
["2631003691_2207189633"]={{"f8d6",1,"A",""}},
["95991721_2063491055"]={{"e5d4",8,"A,N,G,Morphy,Kasparov,Tal","Scotch Gambit"}},
["221487568_1480210388"]={{"f3d4",2,"N,A,Kasparov",""},{"f1c4",8,"A,G,Morphy,Tal","Scotch Gambit"},{"c2c3",6,"A,G,Morphy,Tal,Alien","Scotch Game: Goering Gambit"}},
["3857108260_3020436389"]={{"g8f6",1,"N,A,Kasparov",""},{"f8c5",1,"N",""}},
["297685196_2941263615"]={{"d4c6",1,"N,A,Kasparov",""}},
["3721559118_3643103491"]={{"b7c6",1,"N,A,Kasparov",""}},
["4197053141_1242901868"]={{"e4e5",1,"N,A,Kasparov",""}},
["4187595252_2035262407"]={{"d8e7",1,"N,A,Kasparov",""}},
["3946182469_4000499915"]={{"d1e2",1,"N,A,Kasparov",""}},
["2913902687_1292561709"]={{"f6d5",1,"N,A,Kasparov",""}},
["1242483029_4154472487"]={{"c2c4",1,"N,A,Kasparov",""}},
["1113861170_1000601507"]={{"c8a6",1,"N,A,Kasparov",""}},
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
["1344725091_158468278"]={{"f8c5",8,"A,G,Morphy,Tal","Scotch Gambit"},{"g8f6",4,"A,G,Morphy,Tal",""}},
["4073570227_3796130030"]={{"e1g1",1,"A,G,Morphy","Scotch Gambit"},{"c2c3",8,"A,G,Morphy,Tal","Scotch Gambit: Mainline"}},
["358759224_312956282"]={{"d7d6",1,"A,G,Morphy","Scotch Gambit"}},
["4204114455_3594124284"]={{"c2c3",1,"A,G,Morphy","Scotch Gambit"}},
["1643239533_91682675"]={{"c8e6",1,"A,G,Morphy","Scotch Gambit"}},
["1884498340_3113468407"]={{"c4e6",1,"A,G,Morphy","Scotch Gambit"}},
["3346092496_1143982549"]={{"f7e6",1,"A,G,Morphy","Scotch Gambit"}},
["3932144020_1606704354"]={{"c3d4",1,"A,G,Morphy","Scotch Gambit"}},
["1593660117_1616287814"]={{"c5b6",1,"A,G,Morphy","Scotch Gambit"}},
["3427361878_4172894935"]={{"g8f6",6,"N,A,G,Alien,Tal","Four Knights: Halloween Gambit"}},
["940702142_3823206285"]={{"f1b5",1,"N",""},{"d2d4",1,"N",""},{"f3e5",6,"A,G,Alien,Tal","Halloween Gambit"}},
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
["2741868233_656637043"]={{"f3e5",7,"A,D,G,Petrosian,Carlsen,Alien,Tal","Petrov: Stafford Gambit"},{"d2d4",4,"N,D,Karpov,Carlsen",""}},
["174269263_2941549834"]={{"d7d6",6,"A,D,G,Petrosian,Carlsen,Tal,Alien","Petrov's Defence: Cochrane Gambit"},{"b8c6",7,"A,G,Alien,Tal","Stafford Gambit"}},
["3851725408_1808454540"]={{"e5f3",1,"D,Petrosian,Carlsen",""},{"e5f7",6,"A,G,Tal,Alien","Petrov's Defence: Cochrane Gambit"}},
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
["4067058913_1614112986"]={{"e8f7",6,"A,G,Tal,Alien","Petrov's Defence: Cochrane Gambit"}},
["3757723841_698711088"]={{"d2d4",6,"A,G,Tal,Alien","Petrov's Defence: Cochrane Gambit"}},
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
["366563032_3158854649"]={{"g8f6",8,"A,N,G,Tal,Morphy","Vienna Gambit"}},
["3783381808_2802869923"]={{"g2g3",1,"N",""},{"f2f4",8,"A,G,Tal,Morphy","Vienna Gambit"}},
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
["4107142094_2722949941"]={{"d7d5",8,"A,G,Tal,Morphy","Vienna Gambit"}},
["3522803316_31455247"]={{"f4e5",8,"A,G,Tal,Morphy","Vienna Gambit"}},
["2644735585_2659898646"]={{"f6e4",8,"A,G,Tal,Morphy","Vienna Gambit"}},
["183190868_712997620"]={{"g1f3",8,"A,G,Tal,Morphy","Vienna Gambit"}},
["2620292763_744217541"]={{"f8e7",1,"A,G","Vienna Gambit"},{"f8c5",8,"A,G,Tal,Morphy","Vienna Gambit"}},
["4126936459_4259815949"]={{"d2d4",1,"A,G","Vienna Gambit"}},
["3894714434_4189525204"]={{"e8g8",1,"A,G","Vienna Gambit"}},
["1483395251_1307213869"]={{"f1d3",1,"A,G","Vienna Gambit"}},
["2256829486_691449198"]={{"f7f5",1,"A,G","Vienna Gambit"}},
["415259277_1638898661"]={{"e5f6",1,"A,G","Vienna Gambit"}},
["2581526084_2782719023"]={{"e7f6",1,"A,G","Vienna Gambit"}},
["4274443574_2824923078"]={{"e1g1",1,"A,G","Vienna Gambit"}},
["3569344528_1057193358"]={{"e5f4",7,"A,G,Tal,Morphy,Alien","King's Gambit"},{"f8c5",1,"A",""},{"d7d5",6,"A,G,Tal","King's Gambit"}},
["2984907375_2270624828"]={{"g1f3",7,"A,G,Tal,Morphy,Alien","King's Gambit Accepted"},{"f1c4",4,"A,G,Morphy",""}},
["657402272_2171755789"]={{"g7g5",7,"A,G,Tal,Morphy,Alien","King's Gambit Accepted"}},
["598085746_3568055398"]={{"h2h4",7,"A,G,Tal,Morphy","King's Gambit Accepted"},{"f1c4",7,"A,G,Tal,Morphy,Alien","King's Gambit Accepted"}},
["1373586636_2442499471"]={{"g5g4",7,"A,G,Tal,Morphy","King's Gambit Accepted"}},
["2467185101_1036928662"]={{"f3e5",7,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["2440902198_3234222219"]={{"g8f6",7,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["1696967646_3684597201"]={{"f1c4",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"},{"d2d4",7,"A,G,Tal,Morphy","King's Gambit: Kieseritzky"}},
["942729837_2329297587"]={{"d7d5",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["487022551_692408713"]={{"e4d5",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["284612_3580806650"]={{"f8d6",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["1775503098_3362618783"]={{"d2d4",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["1946987315_3426601798"]={{"f6h5",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["1216026572_2060636973"]={{"b1c3",1,"A,G,Tal,Morphy","King's Gambit: Kieseritzky Gambit"}},
["2125681089_2246314756"]={{"g5g4",7,"A,G,Tal,Morphy,Alien","King's Gambit Accepted"}},
["3160560832_700438557"]={{"e1g1",7,"A,G,Tal,Morphy,Alien","King's Gambit: Muzio Gambit"}},
["1540214859_3646739849"]={{"g4f3",7,"A,G,Tal,Morphy,Alien","King's Gambit: Muzio Gambit"}},
["3617797380_2440977701"]={{"d1f3",7,"A,G,Tal,Morphy,Alien","King's Gambit: Muzio Gambit"}},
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
["4052243882_2626711220"]={{"e4d5",6,"A,G,Tal","Falkbeer Counter Gambit"}},
["3968556473_1622932167"]={{"e5e4",6,"A,G,Tal","Falkbeer Counter Gambit"}},
["3296285858_859904340"]={{"d2d3",6,"A,G,Tal","Falkbeer Counter Gambit"}},
["3140487766_4113070603"]={{"g8f6",6,"A,G,Tal","Falkbeer Counter Gambit"}},
["1332254654_4000339793"]={{"d3e4",6,"A,G,Tal","Falkbeer Counter Gambit"}},
["3739816813_1813866703"]={{"f6e4",6,"A,G,Tal","Falkbeer Counter Gambit"}},
["1235296344_3639133997"]={{"g1f3",1,"A,G","Falkbeer Counter Gambit"}},
["3747879831_3737937436"]={{"f8c5",1,"A,G","Falkbeer Counter Gambit"}},
["2106541127_905590340"]={{"d1e2",1,"A,G","Falkbeer Counter Gambit"}},
["991171421_2525107106"]={{"d8e7",1,"A,G","Falkbeer Counter Gambit"}},
["699942380_29325486"]={{"c1d2",1,"A,G","Falkbeer Counter Gambit"}},
["1103596304_2753542914"]={{"e4d2",1,"A,G","Falkbeer Counter Gambit"}},
["3702691390_1087844740"]={{"b1d2",1,"A,G","Falkbeer Counter Gambit"}},
["3032047928_2338030487"]={{"b8c6",1,"A,G","Falkbeer Counter Gambit"}},
["4226576505_3381541768"]={{"d2b3",1,"A,G","Falkbeer Counter Gambit"}},
["3693649191_1041188545"]={{"e5d4",7,"A,G,Tal,Morphy,Alien","Danish Gambit"}},
["3567487838_483077882"]={{"c2c3",7,"A,G,Tal,Morphy,Alien","Danish Gambit"},{"d1d4",1,"A,Morphy",""}},
["1338499364_3481543285"]={{"d4c3",7,"A,G,Tal,Morphy,Alien","Danish Gambit"}},
["2173679549_2558372897"]={{"f1c4",7,"A,G,Tal,Morphy,Alien","Danish Gambit"}},
["3701143054_3375731523"]={{"c3b2",7,"A,G,Tal,Morphy,Alien","Danish Gambit"}},
["1527795581_218564162"]={{"c1b2",7,"A,G,Tal,Morphy,Alien","Danish Gambit"}},
["3500085894_1798748097"]={{"d7d5",1,"A,G,Tal,Morphy","Danish Gambit"}},
["4121470780_3366298875"]={{"c4d5",1,"A,G,Tal,Morphy","Danish Gambit"}},
["2813543517_673774561"]={{"g8f6",1,"A,G,Tal,Morphy","Danish Gambit"}},
["1407965621_863033019"]={{"d5f7",1,"A,G,Tal,Morphy","Danish Gambit"}},
["195942228_2577854743"]={{"e8f7",1,"A,G,Tal,Morphy","Danish Gambit"}},
["3304124008_4270709814"]={{"d1d8",1,"A,G,Tal,Morphy","Danish Gambit"}},
["954083771_1087364783"]={{"f8b4",1,"A,G,Tal,Morphy","Danish Gambit"}},
["2632282461_1796722554"]={{"g8f6",7,"P,A,G,Morphy,Tal,Alien","Bishop's Opening: Urusov Gambit"}},
["1757277365_1884283424"]={{"d2d3",1,"P",""},{"d2d4",7,"A,G,Morphy,Tal,Alien","Bishop's Opening: Urusov Gambit"}},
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
["2198106138_2917262777"]={{"d7d5",1,"N",""},{"g8f6",6,"N,A,Carlsen",""}},
["2788410784_242415235"]={{"d1a4",1,"N",""}},
["1351362020_1378431100"]={{"f7f6",1,"N",""}},
["233146950_688887312"]={{"d2d4",1,"N",""}},
["272443279_761209033"]={{"c8d7",1,"N",""}},
["1183571758_2427335353"]={{"g1f3",12,"A,N,Tal,Fischer,Kasparov,Karpov,Carlsen,P,D,Petrosian",""},{"c2c3",8,"P,Karpov,N,Carlsen",""},{"d2d4",8,"A,G,Tal,Morphy,Alien","Sicilian Defence: Smith-Morra Gambit"},{"b1c3",7,"A,D,Petrosian,N,Tal,Kasparov",""},{"b2b4",6,"A,G,Tal,Alien","Sicilian: Wing Gambit"}},
["3494831329_2525664136"]={{"d7d6",9,"A,N,Tal,Fischer,Kasparov,Karpov,Carlsen,P,D",""},{"b8c6",9,"A,N,Fischer,Kasparov,Karpov,Carlsen,P,Tal",""},{"e7e6",2,"N,Karpov,D,Petrosian,P",""}},
["1069116878_1377058062"]={{"d2d4",9,"A,N,Tal,Fischer,Kasparov,Karpov,Carlsen,P",""},{"f1b5",7,"N,D,Carlsen,Karpov,Kasparov",""}},
["576831495_1447332823"]={{"c5d4",9,"A,N,Tal,Fischer,Kasparov,Karpov,Carlsen,P",""}},
["1037431278_4276515674"]={{"f3d4",9,"A,N,Tal,Fischer,Kasparov,Karpov,Carlsen,P",""}},
["3573587226_315914027"]={{"g8f6",9,"A,N,Tal,Fischer,Kasparov,Karpov,Carlsen,P",""}},
["559415538_160193137"]={{"b1c3",9,"A,N,Tal,Fischer,Kasparov,Karpov,Carlsen,P",""}},
["4117855940_2409357712"]={{"a7a6",9,"A,N,Fischer,Kasparov,Carlsen,Tal,P,Karpov",""},{"g7g6",8,"A,Tal,N,Fischer,Kasparov,G",""},{"e7e6",1,"N,Karpov",""},{"b8c6",4,"A,N,Kasparov",""}},
["2796262303_1339762579"]={{"c1e3",9,"A,Fischer,Kasparov,N,Carlsen",""},{"c1g5",1,"A,Fischer,Kasparov,N,Tal",""},{"f1e2",1,"N,P,Karpov,Fischer",""},{"f1c4",4,"A,N,Fischer",""}},
["1100177793_2580135248"]={{"e7e5",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["2829598037_1331400788"]={{"d4b3",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["2314530015_2576341992"]={{"c8e6",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["2555780374_627764588"]={{"f2f3",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["503612476_1592470749"]={{"f8e7",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["2010576684_2404865301"]={{"d1d2",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["2675115186_54678336"]={{"e8g8",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["792556611_3072313273"]={{"e1c1",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["3789190978_1233025979"]={{"e7e6",1,"A,Fischer,Kasparov,N,Tal",""}},
["3474047575_472934074"]={{"f2f4",1,"A,Fischer,Kasparov,N,Tal",""}},
["3663598249_426568492"]={{"f8e7",1,"A,Fischer,Kasparov,N,Tal",""}},
["3012321721_3369112292"]={{"d1f3",1,"A,Fischer,Kasparov,N,Tal",""}},
["4049834942_3784725684"]={{"d8c7",1,"A,Fischer,Kasparov",""},{"h7h6",4,"A,N,Kasparov,Fischer,Tal",""}},
["3482069762_392528116"]={{"e1c1",1,"A,Fischer,Kasparov",""}},
["145545145_3643567124"]={{"b8d7",1,"A,Fischer,Kasparov",""}},
["1876490418_1763613301"]={{"e7e5",1,"N,P,Karpov,Fischer",""}},
["2263065702_3213670257"]={{"d4b3",1,"N,P,Karpov,Fischer",""}},
["2814342636_1767439565"]={{"f8e7",1,"N,P,Karpov,Fischer",""}},
["3463251708_3101984005"]={{"e1g1",1,"N,P,Karpov,Fischer",""}},
["700613239_1208453265"]={{"e8g8",1,"N,P,Karpov,Fischer",""}},
["3671122500_362291208"]={{"c1e3",1,"N",""}},
["1038618714_3280648907"]={{"c8e6",1,"N",""}},
["2981964649_2396004641"]={{"c1e3",8,"A,Tal,N,Fischer,Kasparov,G",""}},
["1451612535_1489157090"]={{"f8g7",8,"A,Tal,N,Fischer,Kasparov,G",""}},
["2929767860_3134938719"]={{"f2f3",8,"A,Tal,N,Fischer,Kasparov,G",""}},
["686959774_3243941870"]={{"e8g8",8,"A,Tal,N,Fischer,Kasparov,G",""}},
["2562481263_1963395863"]={{"d1d2",8,"A,Tal,N,Fischer,Kasparov,G",""}},
["1880731633_4178709826"]={{"b8c6",8,"A,Tal,N,Fischer,Kasparov,G",""}},
["1061994160_3150427485"]={{"f1c4",8,"A,Tal,N,Fischer,Kasparov,G",""}},
["1650065155_3935275583"]={{"c8d7",8,"A,Tal,N,Fischer,Kasparov,G",""}},
["53293052_2089643573"]={{"e1c1",8,"A,Tal,N,Fischer,Kasparov,G",""}},
["2669409696_3563006871"]={{"d2d4",9,"A,N,Kasparov,Karpov,Carlsen,P,Tal",""},{"f1b5",8,"N,Fischer,P,Carlsen,Karpov,D",""}},
["2193840233_3490684238"]={{"c5d4",9,"A,N,Kasparov,Karpov,Carlsen,P,Tal",""}},
["2641848704_2024629699"]={{"f3d4",9,"A,N,Kasparov,Karpov,Carlsen,P,Tal",""}},
["1973552500_2493473202"]={{"g7g6",1,"N,P,Karpov,Carlsen",""},{"g8f6",9,"A,N,Kasparov,Karpov,Carlsen,Tal",""},{"e7e5",7,"A,N,Kasparov",""}},
["829313241_2513740035"]={{"c2c4",1,"N,P,Karpov,Carlsen",""}},
["956609982_1507290759"]={{"f8g7",1,"N",""},{"g8f6",4,"N,P,Karpov,Carlsen",""}},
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
["2180683932_2412203240"]={{"b1c3",9,"A,N,Kasparov,Karpov,Carlsen,Tal",""}},
["1439950506_164689673"]={{"e7e5",9,"A,Kasparov,N,Carlsen,Tal",""},{"d7d6",1,"N,Karpov",""}},
["3169368702_3745700365"]={{"d4b5",9,"A,Kasparov,N,Carlsen,Tal",""}},
["2039338638_2832372512"]={{"d7d6",9,"A,Kasparov,N,Carlsen,Tal",""}},
["2524602273_1816935846"]={{"c1g5",9,"A,Kasparov,N,Carlsen,Tal",""}},
["3507207036_1793679758"]={{"a7a6",9,"A,Kasparov,N,Carlsen,Tal",""}},
["2194757159_2863245197"]={{"b5a3",9,"A,Kasparov,N,Carlsen,Tal",""}},
["3046829892_3862000861"]={{"b7b5",9,"A,Kasparov,N,Carlsen,Tal",""}},
["2236580305_3687249419"]={{"g5f6",1,"A,Kasparov",""},{"c3d5",4,"A,N,Carlsen,Kasparov",""}},
["1700689324_3600788345"]={{"g7f6",1,"A,Kasparov",""}},
["871502089_1269970400"]={{"c3d5",1,"A,Kasparov",""}},
["3041000884_3557826863"]={{"f6f5",1,"A,Kasparov",""}},
["4270150132_3284438665"]={{"d2d4",2,"N,Karpov,D,Petrosian,P",""}},
["3814587453_3348379728"]={{"c5d4",2,"N,Karpov,D,Petrosian,P",""}},
["4243181012_1865859293"]={{"f3d4",2,"N,Karpov,D,Petrosian,P",""}},
["339517728_2198127788"]={{"b8c6",1,"N,D,Karpov,Petrosian",""},{"a7a6",1,"N,Karpov,D,P,Petrosian",""}},
["1533653089_3251731635"]={{"b1c3",1,"N,D,Karpov,Petrosian",""}},
["2403389015_1204209490"]={{"d8c7",1,"N,D,Karpov,Petrosian",""}},
["2981066475_2973045522"]={{"c1e3",1,"N,D,Karpov,Petrosian",""}},
["1452770549_1730644433"]={{"a7a6",1,"N,D,Karpov,Petrosian",""}},
["88959406_2808565714"]={{"f1e2",1,"N",""},{"f1d3",4,"N,D,Karpov,Petrosian",""}},
["3426615939_2174939700"]={{"g8f6",1,"N",""}},
["946249579_2600132462"]={{"e1g1",1,"N",""}},
["3754499040_1780077306"]={{"f8e7",1,"N",""}},
["1206275195_1128530607"]={{"f1d3",1,"N,Karpov,D,P,Petrosian",""}},
["2567495910_664285164"]={{"g8f6",1,"N,Karpov,D,P,Petrosian",""}},
["1833991438_1019216566"]={{"e1g1",1,"N,Karpov,D,P,Petrosian",""}},
["2332031365_3424849698"]={{"d8c7",1,"N,Karpov",""},{"d7d6",4,"D,P,Karpov,Petrosian",""}},
["3020964153_986766178"]={{"d1e2",1,"N,Karpov",""}},
["4069201443_2577989252"]={{"f8d6",1,"N,Karpov",""}},
["3122950021_3444464015"]={{"c1g5",1,"N,Karpov,A,Kasparov",""}},
["4250241880_3421177255"]={{"e7e6",1,"N,Karpov,A,Kasparov",""}},
["3550363213_2661619878"]={{"d1d2",1,"N,Karpov,A,Kasparov",""}},
["993775059_313532147"]={{"a7a6",1,"N,Karpov,A,Kasparov",""}},
["1759584392_3538999536"]={{"e1c1",1,"N,Karpov,A,Kasparov",""}},
["2948717619_481899536"]={{"c8d7",1,"N,Karpov,A,Kasparov",""}},
["3467971788_2327564314"]={{"f2f4",1,"N,Karpov",""}},
["3690650674_2414304652"]={{"f8e7",1,"N,Karpov",""}},
["3723474260_1138834998"]={{"g8f6",8,"P,Karpov,N,Carlsen",""}},
["699869372_1488524140"]={{"e4e5",8,"P,Karpov,N,Carlsen",""}},
["705133469_1810079175"]={{"f6d5",8,"P,Karpov,N,Carlsen",""}},
["3450278551_3511240909"]={{"d2d4",8,"P,Karpov,N,Carlsen",""}},
["3498032990_3575250452"]={{"c5d4",8,"P,Karpov,N,Carlsen",""}},
["3486224055_2109408921"]={{"g1f3",8,"P,Karpov,N,Carlsen",""}},
["1494136184_2074060712"]={{"b8c6",8,"P,Karpov,N,Carlsen",""}},
["375104569_961159095"]={{"c3d4",1,"P,Karpov",""},{"f1c4",8,"N,P,Carlsen,Karpov",""}},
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
["1532195559_2499708000"]={{"c5d4",8,"A,G,Tal,Morphy,Alien","Sicilian Defence: Smith-Morra Gambit"}},
["1156006670_1012694253"]={{"c2c3",8,"A,G,Tal,Morphy,Alien","Sicilian Defence: Smith-Morra Gambit"}},
["3749914996_4011028578"]={{"d4c3",8,"A,G,Tal,Morphy,Alien","Sicilian Defence: Smith-Morra Gambit"}},
["298549229_3102408246"]={{"b1c3",8,"A,G,Tal,Morphy,Alien","Sicilian Defence: Smith-Morra Gambit"}},
["1745963374_1722390512"]={{"b8c6",8,"A,G,Tal,Morphy,Alien","Sicilian Defence: Smith-Morra Gambit"}},
["658790447_612118511"]={{"g1f3",8,"A,G,Tal,Morphy,Alien","Sicilian Defence: Smith-Morra Gambit"}},
["2978046944_576229086"]={{"d7d6",1,"A,G,Tal,Morphy","Sicilian Defence: Smith-Morra Gambit"},{"e7e6",8,"A,G,Tal,Morphy,Alien","Sicilian: Smith-Morra Gambit"}},
["1584851663_3871744088"]={{"f1c4",1,"A,G,Tal,Morphy","Sicilian Defence: Smith-Morra Gambit"}},
["56863612_3079544634"]={{"e7e6",1,"A,G,Tal,Morphy","Sicilian Defence: Smith-Morra Gambit"}},
["765992553_3804234299"]={{"e1g1",1,"A,G,Tal,Morphy","Sicilian Defence: Smith-Morra Gambit"}},
["3389496034_304287663"]={{"g8f6",1,"A,G,Tal,Morphy","Sicilian Defence: Smith-Morra Gambit"}},
["1046415114_159064821"]={{"d1e2",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["2026131472_2852325139"]={{"f8e7",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["286663424_2076147419"]={{"f1d1",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["3049162126_3303118377"]={{"e8g8",1,"A,G,Tal","Sicilian Defence: Smith-Morra Gambit"}},
["2460131608_381258072"]={{"b8c6",7,"A,D,Petrosian,N,Tal,Kasparov",""}},
["3723997273_1416376647"]={{"f2f4",7,"A,N,Tal,Kasparov",""},{"g2g3",1,"D,Petrosian",""}},
["3367526567_1362148561"]={{"g7g6",7,"A,N,Tal,Kasparov",""}},
["2356425994_1350270048"]={{"g1f3",7,"A,N,Tal,Kasparov",""}},
["447811269_1449123153"]={{"f8g7",7,"A,N,Tal,Kasparov",""}},
["3801375238_3024500972"]={{"f1c4",1,"A",""},{"f1b5",7,"A,N,Tal,Kasparov",""}},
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
["4008476121_1270530866"]={{"g7g6",8,"N,Fischer,P,Carlsen,Karpov,D",""}},
["2854234228_1257309059"]={{"b5c6",1,"N,Fischer,P,Carlsen,Karpov",""},{"e1g1",8,"N,D,Carlsen,Karpov",""}},
["2094683841_4132427200"]={{"d7c6",1,"N,Fischer,P,Carlsen,Karpov",""}},
["572682902_3797946734"]={{"d2d3",1,"N,Fischer,P,Carlsen,Karpov",""}},
["1567304802_604598833"]={{"f8g7",1,"N,Fischer,P,Carlsen,Karpov",""}},
["2773368993_3322976140"]={{"h2h3",1,"N,Fischer,P,Carlsen,Karpov",""}},
["1830413984_1752434310"]={{"g8f6",1,"N,Fischer,P,Carlsen,Karpov",""}},
["2571205448_1932274652"]={{"b1c3",1,"N,Fischer",""}},
["1298662782_4114321469"]={{"e8g8",1,"N,Fischer",""}},
["1313793463_3455178155"]={{"c8d7",7,"N,D,Carlsen,Karpov,Kasparov",""}},
["792343880_1542664609"]={{"b5d7",7,"N,D,Carlsen,Karpov,Kasparov",""}},
["1676363499_1844596080"]={{"d8d7",7,"N,D,Carlsen,Karpov,Kasparov",""}},
["4051291445_3544064538"]={{"e1g1",7,"N,D,Carlsen,Kasparov",""},{"c2c4",4,"N,D,Carlsen,Karpov",""}},
["383142334_601698190"]={{"b8c6",7,"N,D,Carlsen,Kasparov",""}},
["1501780223_1627953041"]={{"f1e1",1,"N",""},{"c2c3",7,"N,D,Carlsen,Kasparov",""}},
["527826371_3111418117"]={{"g8f6",1,"N",""}},
["3945619499_2720814175"]={{"c2c3",1,"N",""}},
["1883834961_1902336208"]={{"e7e6",1,"N",""}},
["1585626948_606946769"]={{"d2d4",1,"N",""}},
["1129976461_545125128"]={{"c5d4",1,"N",""}},
["1559110500_2296318853"]={{"c3d4",1,"N",""}},
["3897339941_3075329825"]={{"d6d5",1,"N",""}},
["100718895_3112419357"]={{"d2d4",8,"A,P,N,Fischer,Kasparov,Karpov,Tal,Carlsen,G","French: Advance Milner-Barry Gambit"},{"g1f3",5,"A,G,Alien,Tal","French: Wing Gambit"}},
["467170534_3184752324"]={{"d7d5",8,"A,P,N,Fischer,Kasparov,Karpov,Tal,Carlsen,G","French: Advance Milner-Barry Gambit"}},
["1055899996_507536894"]={{"b1c3",8,"A,N,Fischer,Kasparov,Karpov,Tal",""},{"e4e5",7,"N,A,G,Tal,Morphy","French: Advance Milner-Barry Gambit"},{"b1d2",1,"N,Karpov,P,Carlsen",""},{"e4d5",1,"P",""}},
["3938893674_2555895327"]={{"f8b4",8,"A,Fischer,Kasparov,N,Tal",""},{"g8f6",1,"N,Karpov,A,Fischer,Kasparov",""}},
["1054257739_4218119812"]={{"e4e5",8,"A,Fischer,Kasparov,N,Tal",""}},
["1030152554_3358713903"]={{"c7c5",8,"A,Fischer,Kasparov,N,Tal",""}},
["1395020414_3025274762"]={{"a2a3",8,"A,Fischer,Kasparov,N,Tal",""}},
["627514062_32080881"]={{"b4c3",8,"A,Fischer,Kasparov,N,Tal",""}},
["1429548765_3979355114"]={{"b2c3",8,"A,Fischer,Kasparov,N,Tal",""}},
["975412766_1978607406"]={{"g8e7",8,"A,Fischer,Kasparov,N,Tal",""}},
["1339111265_1318673439"]={{"d1g4",8,"A,Fischer,Kasparov,N,Tal",""}},
["289373728_563817213"]={{"d8c7",1,"A,Fischer,Kasparov",""},{"e8g8",4,"A,N,Tal,Kasparov",""}},
["802211484_3613982397"]={{"g4g7",1,"A,Fischer,Kasparov",""}},
["2459649576_2979617767"]={{"h8g8",1,"A,Fischer,Kasparov",""}},
["503094944_1261694772"]={{"g7h7",1,"A,Fischer,Kasparov",""}},
["3672114653_2434979568"]={{"c5d4",1,"A,Fischer,Kasparov",""}},
["3310629940_964701821"]={{"g1e2",1,"A,Fischer,Kasparov",""}},
["112543578_1704222421"]={{"b8c6",1,"A,Fischer,Kasparov",""}},
["1239438875_658630346"]={{"f2f4",1,"A,Fischer,Kasparov",""}},
["1555007205_572353372"]={{"c8d7",1,"A,Fischer,Kasparov",""}},
["513680002_2198860613"]={{"c1g5",1,"N,Karpov",""},{"e4e5",4,"N,A,Fischer,Kasparov",""}},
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
["1029673597_756738901"]={{"c7c5",7,"N,A,G,Tal,Morphy","French: Advance Milner-Barry Gambit"}},
["1394549097_1366885616"]={{"c2c3",7,"N,A,G,Tal,Morphy","French: Advance Milner-Barry Gambit"}},
["3363523347_2184579199"]={{"b8c6",7,"N,A,G,Tal,Morphy","French: Advance Milner-Barry Gambit"}},
["2267961938_3236147296"]={{"g1f3",7,"N,A,G,Tal,Morphy","French: Advance Milner-Barry Gambit"}},
["300638621_3334934865"]={{"d8b6",7,"N,A,G,Tal,Morphy","French: Advance Milner-Barry Gambit"}},
["1850243705_1105868218"]={{"a2a3",1,"N",""},{"f1d3",7,"A,G,Tal,Morphy","French: Advance Milner-Barry Gambit"}},
["403256009_4098994625"]={{"c5c4",1,"N",""}},
["426643220_3373304082"]={{"b2b4",1,"N",""}},
["3645436577_613061839"]={{"c4b3",1,"N",""}},
["1175355931_1610124957"]={{"c1b2",1,"N",""}},
["3855865744_2064816128"]={{"g8f6",1,"N,Karpov",""},{"c7c5",4,"N,P,Karpov,Carlsen",""}},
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
["1859481616_3660914459"]={{"d2d4",14,"A,D,P,N,G,Tal,Petrosian,Karpov,Alien,Capablanca,Carlsen,Kasparov","Caro-Kann: Alien Gambit"},{"g1f3",1,"N",""}},
["1930288601_3731204546"]={{"d7d5",14,"A,D,P,N,G,Tal,Petrosian,Karpov,Alien,Capablanca,Carlsen,Kasparov","Caro-Kann: Alien Gambit"}},
["1446668387_2113321720"]={{"b1c3",8,"A,D,G,Tal,Petrosian,Karpov,Alien,P,Capablanca,Carlsen","Caro-Kann: Alien Gambit"},{"e4e5",8,"A,N,Carlsen,Karpov,Tal,Kasparov",""},{"e4d5",7,"A,P,N,Kasparov,Carlsen",""},{"f2f3",7,"A,N,Tal,G,Morphy","Caro-Kann: Fantasy Variation"},{"b1d2",1,"A,G,Tal,Alien",""}},
["2182288981_4225827097"]={{"d5e4",8,"A,D,G,Tal,Petrosian,Karpov,Alien,P,Capablanca,Carlsen","Caro-Kann: Alien Gambit"}},
["2509064341_2942381466"]={{"c3e4",8,"A,D,G,Tal,Petrosian,Karpov,Alien,P,Capablanca,Carlsen","Caro-Kann: Alien Gambit"}},
["928399271_3841349942"]={{"c8f5",7,"A,D,G,Tal,Petrosian,Karpov,Alien,P,Capablanca","Caro-Kann: Martian Gambit"},{"b8d7",1,"D,Karpov,P,Carlsen",""},{"g8f6",8,"A,G,Tal,Alien","Caro-Kann: Alien Gambit"}},
["122113109_931069267"]={{"e4g3",1,"D,Petrosian,Karpov,P,Capablanca",""},{"e4g5",7,"A,G,Tal,Alien","Caro-Kann: Martian Gambit"}},
["896623973_577042667"]={{"f5g6",1,"D,Petrosian,Karpov,P,Capablanca",""}},
["1230444601_3764244273"]={{"h2h4",1,"D,Petrosian,Karpov,P,Capablanca",""}},
["992889991_2774822616"]={{"h7h6",1,"D,Petrosian,Karpov,P,Capablanca",""}},
["2139161708_3197753002"]={{"g1f3",1,"D,Petrosian,Karpov,P,Capablanca",""}},
["3913564067_3099424667"]={{"b8d7",1,"D,Petrosian,Karpov,P,Capablanca",""}},
["1240410692_945323767"]={{"h4h5",1,"D,Petrosian,Karpov,P,Capablanca",""}},
["1034014282_2306409406"]={{"g6h7",1,"D,Petrosian,Karpov,P,Capablanca",""}},
["1085654949_4032981797"]={{"f1d3",1,"D,Petrosian,Karpov,P,Capablanca",""}},
["2656791352_2495497830"]={{"h7d3",1,"D,Petrosian,Karpov",""}},
["305035850_1905118169"]={{"d1d3",1,"D,Petrosian,Karpov",""}},
["2033621088_3982713565"]={{"e7e6",1,"D,Petrosian,Karpov",""}},
["1476210037_3089989596"]={{"c1f4",1,"D,Petrosian,Karpov",""}},
["2663769224_1758085602"]={{"d8a5",1,"D,Petrosian,Karpov",""}},
["1033480285_450072212"]={{"e1e2",1,"D,Petrosian,Karpov",""}},
["2398760837_2857871872"]={{"g8f6",1,"D,Petrosian,Karpov",""}},
["2549951040_1678987354"]={{"e4g5",1,"D,Karpov",""},{"g1f3",4,"D,P,Karpov,Carlsen",""}},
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
["1435122498_1319908435"]={{"c8f5",8,"A,N,Carlsen,Karpov,Tal,Kasparov",""}},
["1704675504_2636419126"]={{"g1f3",1,"N,Carlsen,Karpov",""},{"b1c3",1,"A",""},{"h2h4",8,"A,Tal,N,Kasparov,Carlsen",""}},
["4083053439_2600481031"]={{"e7e6",1,"N,Carlsen,Karpov",""}},
["3717580394_3461229574"]={{"f1e2",1,"N,Carlsen,Karpov",""}},
["350661959_3901460960"]={{"c6c5",1,"N,Carlsen,Karpov",""}},
["2692399348_4108559366"]={{"e1g1",1,"N",""},{"c1e3",4,"N,Carlsen,Karpov",""}},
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
["1262051440_2178756235"]={{"c6d5",7,"A,P,N,Kasparov,Carlsen",""}},
["1704989525_2660931248"]={{"c2c4",7,"A,N,Kasparov,Carlsen",""},{"f1d3",1,"P",""}},
["1842017842_1385781556"]={{"g8f6",7,"A,N,Kasparov,Carlsen",""}},
["2576509914_1237415022"]={{"b1c3",7,"A,N,Kasparov,Carlsen",""}},
["1304106476_3486961551"]={{"e7e6",7,"A,N,Kasparov,Carlsen",""}},
["1668325625_2593706638"]={{"g1f3",7,"A,N,Kasparov,Carlsen",""}},
["4122319670_2629596095"]={{"f8b4",7,"A,N,Kasparov,Carlsen",""}},
["564499991_4286630692"]={{"c4d5",1,"A,N,Kasparov",""}},
["528115641_572563871"]={{"f6d5",1,"A,N,Kasparov",""}},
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
["3496538441_108493641"]={{"d5e4",7,"A,N,Tal,G,Morphy","Caro-Kann: Fantasy Variation"}},
["3354832777_1391941578"]={{"f3e4",7,"A,N,Tal,G,Morphy","Caro-Kann: Fantasy Variation"}},
["871595122_3554630604"]={{"e7e5",7,"A,N,Tal,G,Morphy","Caro-Kann: Fantasy Variation"}},
["3670548646_88962760"]={{"g1f3",7,"A,N,Tal,G,Morphy","Caro-Kann: Fantasy Variation"}},
["1275927401_57268217"]={{"e5d4",1,"A",""},{"c8g4",4,"A,N,Tal",""}},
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
["3272516175_4289623148"]={{"e4g5",8,"A,G,Tal,Alien","Caro-Kann: Alien Gambit"}},
["913916493_3626846197"]={{"h7h6",8,"A,G,Tal,Alien","Caro-Kann: Alien Gambit declined with ...e6"},{"e7e6",1,"A,G,Alien","Caro-Kann: Alien Gambit declined with ...e6"}},
["1926630054_3285254023"]={{"g5f7",8,"A,G,Tal,Alien","Caro-Kann: Alien Gambit, Nxf7 sacrifice"},{"g5e6",4,"A,G,Alien,Tal","Martian Gambit"}},
["2469040346_3876042754"]={{"e8f7",8,"A,G,Tal,Alien","Caro-Kann: Alien Gambit, Nxf7 sacrifice"}},
["3199902970_2929175784"]={{"d1f3",3,"A,G,Tal,Alien","Caro-Kann: Alien Gambit, Nxf7 sacrifice"},{"g1f3",8,"A,G,Alien,Tal","Caro-Kann: Alien Gambit"}},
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
["4063276119_285069002"]={{"f5g6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit declined with ...e6"},{"h7h6",7,"A,G,Tal,Alien","Caro-Kann: Martian Gambit declined with ...e6"},{"e7e6",1,"A,G,Alien","Caro-Kann: Martian Gambit declined with ...e6"}},
["2383859979_3536124176"]={{"g1f3",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Ne6 sacrifice"}},
["416541380_3571472417"]={{"h7h6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Ne6 sacrifice"}},
["1551671855_3474841683"]={{"g5e6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Ne6 sacrifice"}},
["937510885_4238402827"]={{"f7e6",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Ne6 sacrifice"}},
["1694529097_317003277"]={{"f3e5",1,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Ne6 sacrifice"}},
["3063932092_184579768"]={{"g5f7",7,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
["1466138304_802631997"]={{"e8f7",7,"A,G,Tal,Alien","Caro-Kann: Martian Gambit, Qh5+ trap"}},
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
["234674560_1331613222"]={{"e4d5",6,"A,N,D,Carlsen,G,Tal,Alien","Scandinavian: Icelandic Gambit"}},
["285200787_3010812501"]={{"d8d5",5,"A,N,D,Carlsen,G,Alien","Scandinavian: Blackburne-Kloosterboer"},{"g8f6",6,"N,A,G,Tal,Alien","Scandinavian: Icelandic Gambit"}},
["4052570883_642695253"]={{"b1c3",5,"A,N,D,Carlsen,G,Alien","Scandinavian: Blackburne-Kloosterboer"}},
["631516469_2690218932"]={{"d5a5",5,"A,N,D,Carlsen,G,Alien","Scandinavian: Blackburne-Kloosterboer"},{"d5d6",4,"N,D,Carlsen",""}},
["4002971333_3377816261"]={{"d2d4",1,"A,N,D,Carlsen",""},{"b2b4",5,"A,G,Alien","Scandinavian: Blackburne-Kloosterboer"}},
["4081111820_3439711260"]={{"g8f6",1,"A,N,D,Carlsen",""}},
["119033572_3596482886"]={{"g1f3",1,"A,N,D,Carlsen",""}},
["2447209771_3497613431"]={{"c7c6",1,"A",""},{"c8f5",4,"N,D,Carlsen",""}},
["3619907841_3867253360"]={{"f1c4",1,"A",""}},
["2329290930_3083445522"]={{"c8f5",1,"A",""}},
["3133627200_1681981815"]={{"c4d3",1,"A",""}},
["2784916707_119933714"]={{"f5d3",1,"A",""}},
["683217186_1496832492"]={{"d1d3",1,"A",""}},
["1134686984_3319361768"]={{"e7e6",1,"A",""}},
["3836169339_2821551887"]={{"d2d4",1,"N",""},{"c2c4",6,"A,G,Tal,Alien","Scandinavian: Icelandic Gambit"}},
["4185907634_2893922774"]={{"f6d5",1,"N",""}},
["185587584_3456778399"]={{"g1f3",1,"N",""}},
["2647321679_3358515630"]={{"g7g6",1,"N",""}},
["3641096674_3378848031"]={{"f1e2",1,"N",""}},
["276157135_4020280569"]={{"f8g7",1,"N",""}},
["3897605644_230259012"]={{"e1g1",1,"N",""}},
["268384903_4250563792"]={{"e8g8",1,"N",""}},
["4243413684_2697321545"]={{"c2c4",1,"N",""}},
["4102537171_1824920525"]={{"d5b6",1,"N",""}},
["3342656789_676557722"]={{"d2d4",3,"A,D,Petrosian,Kasparov,N,Fischer",""}},
["3672393948_738444611"]={{"g8f6",3,"A,D,Petrosian,Kasparov,N,Fischer",""}},
["784127284_928770073"]={{"b1c3",3,"A,D,Petrosian,Kasparov,N,Fischer",""}},
["4204112642_2974569464"]={{"g7g6",3,"A,D,Petrosian,Kasparov,N,Fischer",""}},
["3193568943_2953286473"]={{"f2f4",1,"A,N,Fischer,Kasparov",""},{"g1f3",1,"D,Petrosian",""},{"c1e3",1,"A,Kasparov",""}},
["2870357585_3042647775"]={{"f8g7",1,"A,N,Fischer,Kasparov",""}},
["1395868306_1464007522"]={{"g1f3",1,"A,N,Fischer,Kasparov",""}},
["3321264477_1365662291"]={{"e8g8",1,"A,N,Fischer,Kasparov",""}},
["1974995372_3845901994"]={{"f1d3",1,"A,N,Fischer,Kasparov",""}},
["2874582321_2179458025"]={{"b8c6",1,"A,N,Fischer,Kasparov",""}},
["3825448048_3274857462"]={{"e1g1",1,"A",""},{"e4e5",4,"A,N,Fischer,Kasparov",""}},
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
["3700683218_4153798726"]={{"e4e5",1,"A,N,Tal",""}},
["3743654643_3301932781"]={{"f6d5",1,"A,N,Tal",""}},
["948161529_2120592359"]={{"d2d4",1,"A,N,Tal",""}},
["626746928_2050301246"]={{"d7d6",1,"A,N,Tal",""}},
["3400331039_3198923704"]={{"g1f3",1,"A",""},{"c2c4",4,"A,N,Tal",""}},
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
["1621277435_3360022949"]={{"d7d5",28,"A,D,P,N,Petrosian,Fischer,Kasparov,Karpov,Carlsen,Capablanca,G,Tal,Morphy,Alien","Blackmar-Diemer Gambit"},{"g8f6",30,"A,D,P,N,G,Tal,Fischer,Kasparov,Karpov,Carlsen,Morphy,Petrosian,Capablanca","Budapest Gambit"},{"f7f5",6,"A,D,Fischer,N,Carlsen,P,Petrosian,Tal",""},{"e7e5",8,"A,G,Alien,Tal","Englund Gambit"}},
["1167396673_1809248927"]={{"c2c4",8,"A,D,P,N,Petrosian,Fischer,Kasparov,Karpov,Capablanca,Carlsen,G,Tal,Alien","Albin Countergambit"},{"c1f4",8,"P,Carlsen,N,D,Karpov",""},{"g1f3",1,"P,Capablanca,D,N,Carlsen,Karpov",""},{"b1c3",8,"A,N,Carlsen,Tal",""},{"e2e4",12,"A,G,Tal,Morphy,Alien","Blackmar-Diemer Gambit"}},
["1308617254_2815769883"]={{"e7e6",8,"A,P,N,Fischer,Karpov,Capablanca,D,Petrosian,Kasparov,Carlsen",""},{"d5c4",8,"N,P,Karpov,Petrosian,D,Carlsen",""},{"c7c6",7,"A,D,N,Petrosian,Kasparov,P,Carlsen,Karpov,G,Tal","Slav Defence: Marshall Gambit"},{"e7e5",7,"A,G,Tal,Alien","Albin Countergambit"}},
["1664376627_4070252570"]={{"b1c3",3,"A,P,N,Fischer,Karpov,Capablanca,D,Petrosian,Kasparov,Carlsen",""},{"g1f3",8,"N,A,Carlsen,Kasparov",""}},
["3072139525_1955372027"]={{"g8f6",2,"P,N,Fischer,Karpov,Capablanca,D,Petrosian,Kasparov,Carlsen",""},{"c7c5",1,"A,N,Kasparov",""}},
["1128643821_1876211361"]={{"c1g5",1,"N,Fischer,Capablanca,D,P,Karpov,Petrosian",""},{"c4d5",1,"P,Karpov,Capablanca,N,Kasparov,Carlsen",""}},
["70539312_1769073289"]={{"f8e7",1,"N,Fischer,Capablanca,D,P,Karpov,Petrosian",""}},
["1843800864_3100480321"]={{"e2e3",1,"N,Fischer,Capablanca,D,P,Karpov,Petrosian",""}},
["3522363818_2298818665"]={{"e8g8",1,"N,Fischer,Capablanca,D,P,Karpov,Petrosian",""}},
["1639805275_1029219472"]={{"g1f3",1,"N,Fischer,Capablanca,D,P,Karpov,Petrosian",""}},
["4151855764_997983649"]={{"h7h6",1,"N,Fischer,Capablanca",""},{"b8d7",4,"N,D,P,Capablanca,Karpov,Petrosian",""}},
["3017212543_545373651"]={{"g5h4",1,"N,Fischer,Capablanca",""}},
["2503832223_1455385128"]={{"b7b6",1,"N,Fischer,Capablanca",""}},
["1273882536_336271524"]={{"c4d5",1,"N,Fischer,Capablanca",""}},
["1966216710_3383456287"]={{"f6d5",1,"N,Fischer,Capablanca",""}},
["2269257780_2883384150"]={{"h4e7",1,"N,Fischer,Capablanca",""}},
["313663670_2185082724"]={{"d8e7",1,"N,Fischer,Capablanca",""}},
["3028676344_570925301"]={{"c3d5",1,"N,Fischer,Capablanca",""}},
["724582655_1188666472"]={{"e6d5",1,"N,Fischer,Capablanca",""}},
["2107264323_2994002970"]={{"e6d5",1,"P,Karpov,Capablanca,N,Kasparov,Carlsen",""}},
["2878496521_3994216752"]={{"c1g5",1,"P,Karpov,Capablanca,N,Kasparov,Carlsen",""}},
["3974347732_3904353560"]={{"f8e7",1,"P,Karpov,Capablanca",""},{"c7c6",4,"N,P,Kasparov,Carlsen,Karpov",""}},
["2234632388_957074640"]={{"e2e3",1,"P,Karpov,Capablanca",""}},
["958718542_147025912"]={{"e8g8",1,"P,Karpov,Capablanca",""}},
["2305462975_3164535553"]={{"f1d3",1,"P,Karpov,Capablanca",""}},
["1468284450_3628258882"]={{"b8d7",1,"P,Karpov,Capablanca",""}},
["4147063749_1487396654"]={{"d1c2",1,"P,Karpov,Capablanca",""}},
["1145819791_4250901954"]={{"f8e8",1,"P,Karpov,Capablanca",""}},
["3646788113_149910622"]={{"c4d5",1,"A,N,Kasparov",""}},
["3884082111_3578732261"]={{"e6d5",1,"A,N,Kasparov",""}},
["831156725_2301176783"]={{"g1f3",1,"A,N,Kasparov",""}},
["2806991418_2400029438"]={{"b8c6",1,"A,N,Kasparov",""}},
["3894041467_3453498081"]={{"g2g3",1,"A,N,Kasparov",""}},
["3407642949_1035310911"]={{"g8f6",1,"A,N,Kasparov",""}},
["1061428397_653113957"]={{"f1g2",1,"A,N,Kasparov",""}},
["2470842476_2017239529"]={{"f8e7",1,"A,N,Kasparov",""}},
["4204028796_2843793441"]={{"e1g1",1,"A,N,Kasparov",""}},
["490465271_1499714997"]={{"e8g8",1,"A,N,Kasparov",""}},
["1192713741_906208422"]={{"g1f3",8,"N,P,Karpov,Petrosian,D,Carlsen",""}},
["3520226754_807863703"]={{"g8f6",8,"N,P,Karpov,Petrosian,D,Carlsen",""}},
["629864490_729753805"]={{"e2e3",8,"N,P,Karpov,Petrosian,D,Carlsen",""}},
["2577388192_448236517"]={{"e7e6",8,"N,P,Karpov,Petrosian,D,Carlsen",""}},
["3075762101_1341757156"]={{"f1c4",8,"N,P,Karpov,Petrosian,D,Carlsen",""}},
["3416669371_2316963523"]={{"c7c5",8,"N,P,Karpov,Petrosian,D,Carlsen",""}},
["2783350703_4135182694"]={{"e1g1",8,"N,P,Karpov,Petrosian,D,Carlsen",""}},
["1112083236_110816498"]={{"a7a6",8,"N,P,Karpov,Petrosian,D,Carlsen",""}},
["294905471_3336186609"]={{"d1e2",1,"N",""},{"a2a4",4,"N,P,Karpov,Petrosian",""}},
["1460187493_1705119511"]={{"b7b5",1,"N",""}},
["1742594032_1482001857"]={{"c4b3",1,"N",""}},
["2070980779_2732199097"]={{"c8b7",1,"N",""}},
["1295364472_2554548821"]={{"f1d1",1,"N",""}},
["3919386614_656259751"]={{"b8d7",1,"N",""}},
["1228276241_2818094027"]={{"b1c3",1,"N",""}},
["2636086311_569313322"]={{"c5d4",1,"N",""}},
["199357964_2435710748"]={{"g1f3",7,"A,D,N,Petrosian,Kasparov,P,Carlsen,Karpov,G,Tal","Semi-Slav: Botvinnik Variation"},{"b1c3",6,"A,G,Tal,Kasparov","Slav Defence: Marshall Gambit"}},
["2636434883_2533973549"]={{"g8f6",7,"A,D,N,Petrosian,Kasparov,P,Carlsen,Karpov,G,Tal","Semi-Slav: Botvinnik Variation"}},
["1769754667_2354148215"]={{"b1c3",7,"A,D,N,Petrosian,Kasparov,P,Carlsen,Karpov,G,Tal","Semi-Slav: Botvinnik Variation"}},
["3176476189_172411030"]={{"d5c4",1,"D,Petrosian,P,N,Carlsen,Karpov",""},{"e7e6",7,"A,N,Kasparov,Carlsen,G,Tal","Semi-Slav: Botvinnik Variation"}},
["3082656310_2609926443"]={{"a2a4",1,"D,Petrosian,P,N,Carlsen,Karpov",""}},
["3389879283_3927382154"]={{"c8f5",1,"D,Petrosian,P,N,Carlsen,Karpov",""}},
["4196139009_966769903"]={{"e2e3",1,"D,Petrosian,P,Karpov",""},{"f3e5",4,"D,P,N,Petrosian,Carlsen,Karpov",""}},
["1175005835_139927495"]={{"e7e6",1,"D,Petrosian,P,Karpov",""}},
["1757585310_1561920198"]={{"f1c4",1,"D,Petrosian,P,Karpov",""}},
["338740368_2566560481"]={{"f8b4",1,"D,Petrosian,P,Karpov",""}},
["3223374257_4224066170"]={{"e1g1",1,"D,Petrosian,P,Karpov",""}},
["663702842_186986478"]={{"e8g8",1,"D,Petrosian",""}},
["3567070473_1455064951"]={{"d1e2",1,"D,Petrosian",""}},
["2449898003_4123173521"]={{"b8d7",1,"D,Petrosian",""}},
["2476645128_1594414487"]={{"e2e3",1,"N,Kasparov,A,Carlsen",""},{"c1g5",7,"A,Kasparov,G,Tal","Semi-Slav: Botvinnik Variation"}},
["797684098_1858107071"]={{"b8d7",1,"N,Kasparov,A,Carlsen",""}},
["2401281125_3995434963"]={{"f1d3",1,"N,Kasparov,A,Carlsen",""}},
["1372457208_2331595408"]={{"d5c4",1,"N,Kasparov,A,Carlsen",""}},
["1529265363_456117037"]={{"d3c4",1,"N,Kasparov,A,Carlsen",""}},
["1710787021_3974325773"]={{"b7b5",1,"N,Kasparov,A,Carlsen",""}},
["1429071704_3507807451"]={{"c4d3",1,"N,Kasparov,A,Carlsen",""}},
["1242876155_2993942206"]={{"a7a6",1,"N,Kasparov,A,Carlsen",""}},
["432940448_1915955389"]={{"e3e4",1,"N,Kasparov,A,Carlsen",""}},
["1822996143_902830513"]={{"c6c5",1,"N,Kasparov",""}},
["3572465621_1504545215"]={{"d5c4",7,"A,Kasparov,G,Tal","Semi-Slav: Botvinnik Variation"}},
["3725052926_3363508226"]={{"e2e4",7,"A,Kasparov,G,Tal","Semi-Slav: Botvinnik Variation"}},
["2344005878_3903036002"]={{"b7b5",7,"A,Kasparov,G,Tal","Semi-Slav: Botvinnik Variation"}},
["3143884387_3579058356"]={{"e4e5",1,"A,Kasparov,G,Tal",""}},
["3100872002_3859715615"]={{"h7h6",1,"A,Kasparov,G,Tal",""}},
["4236035497_4260572781"]={{"g5h4",1,"A,Kasparov,G,Tal",""}},
["3667309897_2345531798"]={{"g7g5",1,"A,Kasparov,G,Tal",""}},
["3726609563_3725824253"]={{"f3g5",1,"A,Kasparov",""}},
["4005336713_4057767775"]={{"h6g5",1,"A,Kasparov",""}},
["69410211_2508096360"]={{"h4g5",1,"A,Kasparov",""}},
["3860550743_514830847"]={{"b8d7",1,"A,Kasparov",""}},
["2499421971_3541945599"]={{"c2c4",16,"A,D,P,N,G,Tal,Fischer,Kasparov,Karpov,Carlsen,Petrosian,Capablanca","Budapest Gambit"},{"c1f4",1,"P",""},{"c1g5",1,"A,Morphy,N,Carlsen",""},{"g1f3",1,"N",""}},
["2626732660_522060667"]={{"e7e6",9,"A,D,P,N,Fischer,Karpov,Carlsen,Petrosian,Capablanca,Tal",""},{"g7g6",9,"A,N,Fischer,Kasparov,Carlsen,D,Karpov,Tal,Petrosian,P",""},{"c7c5",8,"A,G,Tal,Kasparov,N,Fischer,Carlsen","Benko Gambit Accepted"},{"d7d6",1,"N",""},{"e7e5",7,"A,G,Tal,Kasparov","Budapest Gambit"}},
["2992338785_1246764666"]={{"g2g3",9,"P,Karpov,Carlsen,N,Petrosian,Capablanca",""},{"b1c3",7,"A,N,Fischer,Karpov,P,Capablanca,Carlsen,Tal,Kasparov",""},{"g1f3",2,"D,P,Karpov,Carlsen,Petrosian",""}},
["2438835551_3124607908"]={{"d7d5",9,"P,Karpov,Carlsen,N,Petrosian,Capablanca",""}},
["3026852069_430876830"]={{"f1g2",9,"P,Karpov,Carlsen,N,Petrosian,Capablanca",""}},
["409474084_1199551250"]={{"f8e7",1,"P,Karpov,Carlsen,N",""},{"d5c4",9,"N,P,Karpov,Carlsen,Petrosian,Capablanca",""}},
["1908041524_2529413850"]={{"g1f3",1,"P,Karpov,Carlsen,N",""}},
["3883883771_2431085547"]={{"e8g8",1,"P,Karpov,Carlsen,N",""}},
["1462840330_616234770"]={{"e1g1",1,"P,Karpov,Carlsen,N",""}},
["4089624643_1033621222"]={{"d5c4",1,"P,Karpov,Carlsen,N",""}},
["4180282472_2890749787"]={{"d1c2",1,"P,Karpov,Carlsen,N,Petrosian",""}},
["1246688546_162862519"]={{"a7a6",1,"P,Karpov,Carlsen,N,Petrosian",""}},
["429135993_3388330932"]={{"c2c4",1,"P,Karpov,Carlsen,N,Petrosian",""}},
["3843921247_2709360132"]={{"b7b5",1,"P,Karpov,Carlsen,N,Petrosian",""}},
["3586718666_2626292946"]={{"c4c2",1,"P,Karpov,Carlsen",""}},
["145124433_1621751335"]={{"c8b7",1,"P,Karpov,Carlsen",""}},
["1718749527_3427247515"]={{"f8b4",7,"A,N,Fischer,Karpov,P,Capablanca,Carlsen,Tal,Kasparov",""}},
["2992768118_2944081152"]={{"e2e3",1,"N,Fischer,Karpov,P,Capablanca,Carlsen",""},{"d1c2",1,"N,Karpov,P,Capablanca",""},{"a2a3",7,"A,N,Tal,Kasparov",""}},
["242691836_2662579752"]={{"e8g8",1,"N,Fischer,Karpov,P,Capablanca,Carlsen",""}},
["3191430669_720251601"]={{"f1d3",1,"N,Fischer,Karpov,P,Capablanca,Carlsen",""}},
["1624765072_1311901586"]={{"d7d5",1,"N,Fischer,Karpov,P,Capablanca,Carlsen",""}},
["1172326186_3986756776"]={{"g1f3",1,"N,Fischer,Karpov,P,Capablanca,Carlsen",""}},
["3542449381_3951408537"]={{"c7c5",1,"N,Fischer,Karpov,P,Capablanca,Carlsen",""}},
["3177566193_2548455996"]={{"e1g1",1,"N,Fischer,Karpov,P,Capablanca,Carlsen",""}},
["429284280_2395433928"]={{"b8c6",1,"N,Fischer,Karpov",""},{"d5c4",4,"N,P,Karpov,Capablanca,Carlsen",""}},
["1455639289_3423785943"]={{"a2a3",1,"N,Fischer,Karpov",""}},
["545391177_2041141164"]={{"b4c3",1,"N,Fischer,Karpov",""}},
["1355822682_2507208631"]={{"b2c3",1,"N,Fischer,Karpov",""}},
["1069975193_229634931"]={{"d5c4",1,"N,Fischer,Karpov",""}},
["892220082_2625202894"]={{"d3c4",1,"N,Fischer,Karpov",""}},
["200279980_1807075310"]={{"d8c7",1,"N,Fischer,Karpov",""}},
["17235260_176381932"]={{"e8g8",1,"N,Karpov,P,Capablanca",""}},
["2974322125_3202272021"]={{"a2a3",1,"N,Karpov,P,Capablanca",""}},
["3339306365_191188846"]={{"b4c3",1,"N,Karpov,P,Capablanca",""}},
["3076256110_3887918965"]={{"c2c3",1,"N,Karpov,P,Capablanca",""}},
["2743642624_1876352484"]={{"b7b6",1,"N,Karpov,P,Capablanca",""}},
["2102935351_761442152"]={{"c1g5",1,"N,Karpov,P,Capablanca",""}},
["975821802_734524224"]={{"c8b7",1,"N,Karpov,P,Capablanca",""}},
["208454201_291417516"]={{"e2e3",1,"N,Karpov",""}},
["2960779443_546705028"]={{"d7d6",1,"N,Karpov",""}},
["1603166620_3825770498"]={{"f2f3",1,"N,Karpov",""}},
["3655137462_2676580787"]={{"b8d7",1,"N,Karpov",""}},
["3290647750_448829819"]={{"b4c3",7,"A,N,Tal,Kasparov",""}},
["3027335381_4128848224"]={{"b2c3",7,"A,N,Tal,Kasparov",""}},
["3681011734_1858485668"]={{"c7c5",7,"A,N,Tal,Kasparov",""}},
["3039263490_312857089"]={{"e2e3",1,"A,N,Tal",""}},
["154292616_594374953"]={{"b8c6",1,"A,N,Tal",""}},
["1181171913_1639500086"]={{"f1d3",1,"A,N,Tal",""}},
["2559175764_90498165"]={{"e8g8",1,"A,N,Tal",""}},
["684170405_2973331596"]={{"g1e2",1,"A",""}},
["3945197515_3979149348"]={{"b7b6",1,"A",""}},
["905345788_2946069160"]={{"e3e4",1,"A",""}},
["1083238899_3900326820"]={{"f6e8",1,"A",""}},
["614354094_1282719563"]={{"b7b6",1,"P,Karpov,Carlsen,D,Petrosian",""},{"f8b4",1,"D,P,Petrosian,Karpov",""}},
["4199471513_247516615"]={{"g2g3",1,"P,Karpov,Carlsen,D,Petrosian",""}},
["3645375399_4272777241"]={{"c8b7",1,"P,Karpov,Carlsen,D,Petrosian",""}},
["4010613364_3291756277"]={{"f1g2",1,"P,Karpov,Carlsen,D,Petrosian",""}},
["1125062325_2598710649"]={{"f8e7",1,"P,Karpov,Carlsen,D,Petrosian",""}},
["719152549_1264145585"]={{"e1g1",1,"P,Karpov,Carlsen,D,Petrosian",""}},
["3446858030_3149551909"]={{"e8g8",1,"P,Karpov,Carlsen,D,Petrosian",""}},
["1046511901_3861246396"]={{"b1c3",1,"P,Karpov,Carlsen,D,Petrosian",""}},
["3930717995_1613908573"]={{"f6e4",1,"P,Karpov,Carlsen,D,Petrosian",""}},
["3666345467_2183750535"]={{"d1c2",1,"P,Karpov,Carlsen",""}},
["1776485553_668017003"]={{"e4c3",1,"P,Karpov,Carlsen",""}},
["1241572103_2590322391"]={{"c2c3",1,"P,Karpov,Carlsen",""}},
["716171560_651878221"]={{"c7c5",1,"P,Karpov,Carlsen",""}},
["4035854735_793249744"]={{"c1d2",1,"D,P,Petrosian,Karpov",""}},
["2565967731_2330510460"]={{"d8e7",1,"D,P,Petrosian,Karpov",""}},
["2321406402_500543344"]={{"g2g3",1,"D,P,Petrosian,Karpov",""}},
["2841314300_3988261550"]={{"b8c6",1,"D,P,Petrosian,Karpov",""}},
["3859681981_2943201969"]={{"f1g2",1,"D,P,Petrosian,Karpov",""}},
["1242308220_4055673149"]={{"b4d2",1,"D,P,Petrosian,Karpov",""}},
["1465736246_1739041083"]={{"b1d2",1,"D",""}},
["2562684592_3141598468"]={{"d7d6",1,"D",""}},
["2001272735_2145276802"]={{"e1g1",1,"D",""}},
["2431089428_2403163670"]={{"e8g8",1,"D",""}},
["3629946841_508937162"]={{"b1c3",9,"A,N,Fischer,Kasparov,Carlsen,D,Karpov,Tal,Petrosian",""},{"g2g3",1,"N,P,Karpov,Petrosian",""}},
["209054191_2554492971"]={{"f8g7",8,"A,Fischer,Kasparov,N,Tal,Petrosian,G",""},{"d7d5",9,"A,N,Fischer,Kasparov,Carlsen,D,Karpov",""}},
["4098917676_2052824470"]={{"e2e4",8,"A,Fischer,Kasparov,N,Tal,Petrosian,G",""}},
["2715942436_1518540790"]={{"d7d6",8,"A,Fischer,Kasparov,N,Tal,Petrosian,G",""}},
["1310095115_2652748144"]={{"g1f3",8,"A,Fischer,Kasparov,N,Tal",""},{"f2f3",1,"A,Kasparov,N,Petrosian,Tal",""},{"f2f4",7,"A,G,Tal,Kasparov",""}},
["3637726404_2553878593"]={{"e8g8",8,"A,Fischer,Kasparov,N,Tal",""}},
["1755135029_744787128"]={{"f1e2",8,"A,Fischer,Kasparov,N,Tal",""}},
["2716751640_178336094"]={{"e7e5",8,"A,Fischer,Kasparov,N,Tal",""}},
["1221921740_3694337114"]={{"e1g1",8,"A,Fischer,Kasparov,N,Tal",""}},
["3961954181_3306302894"]={{"b8c6",8,"A,Fischer,Kasparov,N,Tal",""}},
["2742259396_2278004145"]={{"d4d5",8,"A,Fischer,Kasparov,N,Tal",""}},
["4252540444_970342753"]={{"c6e7",8,"A,Fischer,Kasparov,N,Tal",""}},
["3509552105_184867648"]={{"f3e1",1,"A,Fischer,Kasparov,N,Tal",""}},
["2849442177_1409725362"]={{"f6d7",1,"A,Fischer,Kasparov,N,Tal",""}},
["3956548677_2227883659"]={{"c1e3",1,"A,Fischer,Kasparov",""}},
["216847963_1389909064"]={{"f7f5",1,"A,Fischer,Kasparov",""}},
["3359960609_3852236993"]={{"e8g8",1,"A,Kasparov,N,Petrosian,Tal",""}},
["2013961936_1371663416"]={{"c1e3",1,"A,Kasparov,N,Petrosian,Tal",""}},
["2670881998_2278782715"]={{"e7e5",1,"A,Kasparov,N,Petrosian,Tal",""}},
["1980313626_1363237887"]={{"g1e2",1,"A,Kasparov",""},{"d4d5",4,"A,N,Petrosian,Tal",""}},
["3051897716_223685463"]={{"c7c6",1,"A,Kasparov",""}},
["4093009758_1001253200"]={{"d1d2",1,"A,Kasparov",""}},
["458468544_3082350341"]={{"b8d7",1,"A,Kasparov",""}},
["3153639719_928900713"]={{"e1c1",1,"A,Kasparov",""}},
["4216999399_3996673556"]={{"f8g7",1,"N,P,Karpov,Petrosian",""}},
["58663204_203522985"]={{"f1g2",1,"N,P,Karpov,Petrosian",""}},
["2944216549_1391499301"]={{"e8g8",1,"N,P,Karpov,Petrosian",""}},
["523459860_3870100700"]={{"b1c3",1,"N",""},{"g1f3",4,"N,P,Karpov,Petrosian",""}},
["3407487778_1622849341"]={{"d7d6",1,"N",""}},
["619555341_2753829307"]={{"g1f3",1,"N",""}},
["2989003202_2717956234"]={{"b8d7",1,"N",""}},
["310608933_585478630"]={{"e1g1",1,"N",""}},
["3060797548_1002733586"]={{"e7e5",1,"N,P,Karpov,Petrosian",""}},
["1598770360_3981880598"]={{"e2e4",1,"N",""}},
["184170416_3448645494"]={{"c7c6",1,"N",""}},
["1290021786_4218873201"]={{"h2h3",1,"N",""}},
["2226359707_1427272827"]={{"d8b6",1,"N",""}},
["1532602357_2604741862"]={{"e8g8",7,"A,G,Tal,Kasparov",""}},
["3944208132_790405151"]={{"g1f3",7,"A,G,Tal,Kasparov",""}},
["2110975179_691536174"]={{"c7c5",7,"A,G,Tal,Kasparov",""}},
["328359903_1432088203"]={{"d4d5",7,"A,G,Tal,Kasparov",""}},
["1301892871_3947510363"]={{"e7e6",1,"A",""}},
["1666382354_3187943258"]={{"f1d3",1,"A",""}},
["3183236751_3671591449"]={{"e6d5",1,"A",""}},
["1806976197_2260614963"]={{"c4d5",1,"A",""}},
["1433122155_1528714632"]={{"b7b5",1,"A",""}},
["692214869_1003580177"]={{"c4d5",9,"A,Fischer,Kasparov,N,Carlsen",""},{"g1f3",1,"N,Kasparov,D,Karpov",""}},
["396209659_3866165674"]={{"f6d5",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["3857554377_2215018723"]={{"e2e4",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["2958876865_2766015107"]={{"d5c3",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["1154575533_1104935407"]={{"b2c3",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["1606126895_3989913120"]={{"f8g7",9,"A,Fischer,Kasparov,N,Carlsen",""}},
["2812207596_264821661"]={{"g1f3",1,"A,Fischer,Kasparov,N,Carlsen",""},{"f1c4",9,"A,N,Fischer,Kasparov,Carlsen",""}},
["828103203_166492844"]={{"c7c5",1,"A,Fischer,Kasparov,N,Carlsen",""}},
["1595631927_1972344073"]={{"c1e3",1,"A,Fischer,Kasparov",""},{"a1b1",4,"A,N,Kasparov,Fischer,Carlsen",""}},
["3089341225_2744979402"]={{"d8a5",1,"A,Fischer,Kasparov",""}},
["461363196_3515138236"]={{"d1d2",1,"A,Fischer,Kasparov",""}},
["4091159650_1569834729"]={{"e8g8",1,"A,Fischer,Kasparov",""}},
["1133794451_3922481680"]={{"f1c4",1,"A,Fischer,Kasparov",""}},
["511776032_3095686514"]={{"b8c6",1,"A,Fischer,Kasparov",""}},
["3213322138_1039518240"]={{"f8g7",1,"N,Kasparov,D,Karpov",""}},
["1201802073_3756797853"]={{"d1b3",1,"N,Kasparov,D,Karpov",""}},
["2523200420_723491500"]={{"d5c4",1,"N,Kasparov,D,Karpov",""}},
["2626441103_3133735697"]={{"b3c4",1,"N,Kasparov,D,Karpov",""}},
["44550942_2202708348"]={{"e8g8",1,"N,Kasparov,D,Karpov",""}},
["3001662447_924269957"]={{"e2e4",1,"N,Kasparov,D,Karpov",""}},
["3881353447_399488997"]={{"c8g4",1,"N,Kasparov,D,Karpov",""}},
["1705872416_1360339124"]={{"c1e3",1,"N,Kasparov",""}},
["2190835262_2265430647"]={{"f6d7",1,"N,Kasparov",""}},
["3231077370_1472972622"]={{"c4b3",1,"N,Kasparov",""}},
["2136657366_4209232486"]={{"d7b6",1,"N,Kasparov",""}},
["4073746784_1669197022"]={{"d4d5",8,"A,G,Tal,Kasparov,N,Fischer,Carlsen","Benko Gambit Accepted"}},
["2900058552_3714856974"]={{"e7e6",1,"A,Tal,Kasparov,N,Fischer",""},{"b7b5",8,"A,G,Tal,Kasparov,Carlsen","Benko Gambit"}},
["2182141101_2283939087"]={{"b1c3",1,"A,Tal,Kasparov,N,Fischer",""}},
["1446619803_238395118"]={{"e6d5",1,"A,Tal,Kasparov,N,Fischer",""}},
["2150742225_1381215172"]={{"c4d5",1,"A,Tal,Kasparov,N,Fischer",""}},
["3203287423_2415116671"]={{"d7d6",1,"A,Tal,Kasparov,N,Fischer",""}},
["1360642128_1265463289"]={{"e2e4",1,"A,Tal,Kasparov,N,Fischer",""}},
["78166872_1807082905"]={{"g7g6",1,"A,Tal,Kasparov,N,Fischer",""}},
["1080356597_1795040552"]={{"g1f3",1,"A,Tal,Kasparov,N,Fischer",""}},
["3600930106_1826259993"]={{"f8g7",1,"A,Tal,Kasparov,N,Fischer",""}},
["780450297_2395169188"]={{"f1e2",1,"A,Tal,Kasparov,N,Fischer",""}},
["3891778260_2819021890"]={{"e8g8",1,"A,Tal,Kasparov,N,Fischer",""}},
["1471783461_475744443"]={{"e1g1",1,"A,Tal,Kasparov",""}},
["4081727084_91912527"]={{"f8e8",1,"A,Tal,Kasparov",""}},
["2618167085_3768302296"]={{"c4b5",8,"A,G,Tal,Kasparov,Carlsen","Benko Gambit"}},
["2852313722_3639720284"]={{"a7a6",8,"A,G,Tal,Kasparov,Carlsen","Benko Gambit"}},
["4191696673_414285663"]={{"b5a6",8,"A,G,Tal,Kasparov,Carlsen","Benko Gambit"}},
["4086315888_1798725871"]={{"c8a6",8,"A,G,Tal,Kasparov,Carlsen","Benko Gambit"}},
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
["2206587602_590303517"]={{"g2g3",7,"A,D,Fischer,N,Carlsen,P,Petrosian,Tal",""}},
["2692940012_3544380611"]={{"g8f6",7,"A,D,Fischer,N,Carlsen,P,Petrosian,Tal",""}},
["1423678724_3357202841"]={{"f1g2",7,"A,D,Fischer,N,Carlsen,P,Petrosian,Tal",""}},
["4175008197_2529935893"]={{"g7g6",7,"A,Fischer,N,Carlsen,Tal",""},{"e7e6",1,"D,P,Petrosian",""}},
["3155543144_2541748900"]={{"g1f3",7,"A,Fischer,N,Carlsen,Tal",""}},
["718340007_2443486101"]={{"f8g7",7,"A,Fischer,N,Carlsen,Tal",""}},
["3539309412_1941784104"]={{"e1g1",7,"A,Fischer,N,Carlsen,Tal",""}},
["895096815_2203995068"]={{"e8g8",7,"A,Fischer,N,Carlsen,Tal",""}},
["3326638044_3737248549"]={{"c2c4",7,"A,Fischer,N,Carlsen,Tal",""}},
["3458372283_314715297"]={{"d7d6",7,"A,Fischer,N,Carlsen,Tal",""}},
["567614356_3596386855"]={{"b1c3",1,"A,Fischer,N,Carlsen",""}},
["4126959010_1347107270"]={{"d8e8",1,"A,Fischer,N,Carlsen",""}},
["3591513296_3280330516"]={{"g1f3",1,"D,P,Petrosian",""}},
["1087840031_3315695141"]={{"f8e7",1,"D,P,Petrosian",""}},
["688221199_337446893"]={{"e1g1",1,"D,P,Petrosian",""}},
["3467307140_3841854073"]={{"e8g8",1,"D,P,Petrosian",""}},
["1035503799_3110183648"]={{"c2c4",1,"D,P,Petrosian",""}},
["902983120_1969384804"]={{"d7d5",1,"D,P,Petrosian",""}},
["283498602_3606150750"]={{"b1c3",1,"D,P,Petrosian",""}},
["3301746268_1357301183"]={{"c7c6",1,"D,P,Petrosian",""}},
["2194848374_1713244088"]={{"d1c2",1,"D",""}},
["834028348_3286648148"]={{"d8e8",1,"D",""}},
["2360198844_3140603041"]={{"g8f6",8,"P,Carlsen,N,D,Karpov",""}},
["2029345620_2691293691"]={{"e2e3",8,"P,Carlsen,N,D,Karpov",""}},
["3303043550_2443264723"]={{"c7c5",8,"P,Carlsen,N,D,Karpov",""}},
["2862662346_3988958582"]={{"c2c3",8,"P,Carlsen,N,D,Karpov",""}},
["834971824_1049469433"]={{"b8c6",8,"P,Carlsen,N,D,Karpov",""}},
["2123479537_2086148582"]={{"b1d2",1,"P,Carlsen",""},{"g1f3",8,"P,N,D,Carlsen,Karpov",""}},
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
["3332323115_791848406"]={{"b1d2",8,"P,N,D,Carlsen,Karpov",""}},
["3549152206_3585642711"]={{"f6e4",1,"A,Morphy,N,Carlsen",""}},
["3812999454_933476621"]={{"g5f4",1,"A,Morphy,N,Carlsen",""}},
["4056821427_3071460191"]={{"d7d5",1,"A,Morphy,N,Carlsen",""}},
["3573127945_344051813"]={{"e2e3",1,"A,Morphy,N,Carlsen",""}},
["1760342403_625570637"]={{"c7c5",1,"A,Morphy,N,Carlsen",""}},
["111936151_1495964904"]={{"f1d3",1,"A,Morphy,N,Carlsen",""}},
["3628248586_1039577515"]={{"b8c6",1,"A,Morphy,N,Carlsen",""}},
["2534915915_2133002676"]={{"c2c3",1,"A,Morphy",""}},
["208917809_2892760379"]={{"d8b6",1,"A,Morphy",""}},
["1943064277_725688784"]={{"d1c2",1,"A,Morphy",""}},
["3233036191_2394514236"]={{"c8d7",1,"A,Morphy",""}},
["3545248910_1844597678"]={{"g8f6",1,"P,Capablanca,D,N,Carlsen,Karpov",""}},
["654879078_1990885108"]={{"e2e3",1,"P,Capablanca",""},{"c1f4",4,"D,P,N,Carlsen,Karpov",""}},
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
["2445046135_3988867454"]={{"g8f6",8,"A,N,Carlsen,Tal",""}},
["1709501599_4137247780"]={{"c1g5",1,"A",""},{"c1f4",8,"A,N,Carlsen,Tal",""}},
["580192322_4030478348"]={{"b8d7",1,"A",""}},
["2185108901_1893282144"]={{"f2f3",1,"A",""}},
["74220687_190378193"]={{"c7c6",1,"A",""}},
["1114806437_1033908950"]={{"e2e4",1,"A",""}},
["398713773_494450870"]={{"d5e4",1,"A",""}},
["6143341_1241027637"]={{"f3e4",1,"A",""}},
["4099436182_3369113651"]={{"h7h6",1,"A",""}},
["2968987261_3542949953"]={{"g5h4",1,"A",""}},
["2518505117_2769549242"]={{"g7g5",1,"A",""}},
["1974181536_3381407359"]={{"d4e5",7,"A,G,Tal,Kasparov","Budapest Gambit"}},
["2918822772_3916999007"]={{"f6g4",7,"A,G,Tal,Kasparov","Budapest Gambit"}},
["848421164_3627591862"]={{"c1f4",1,"A,G,Tal","Budapest Gambit"},{"g1f3",7,"A,G,Tal,Kasparov","Budapest Gambit"}},
["4222167249_148870792"]={{"b8c6",1,"A,G,Tal","Budapest Gambit"}},
["3036428688_1242181271"]={{"g1f3",1,"A,G,Tal","Budapest Gambit"}},
["574161503_1278119846"]={{"f8b4",1,"A,G,Tal","Budapest Gambit"}},
["4129886078_789722941"]={{"b1d2",1,"A,G","Budapest Gambit"},{"b1c3",4,"A,G,Tal",""}},
["756357554_1245760195"]={{"d8e7",1,"A,G","Budapest Gambit"}},
["1069108995_3715998159"]={{"e2e3",1,"A,G","Budapest Gambit"}},
["2209113481_3971285735"]={{"g4e5",1,"A,G","Budapest Gambit"}},
["1964044885_1480952"]={{"e7e5",8,"P,N,Carlsen,Karpov,Kasparov",""},{"c7c5",1,"N,Karpov,D,P,Petrosian",""}},
["2620108417_3599021564"]={{"b1c3",8,"P,N,Carlsen,Karpov,Kasparov",""}},
["1208144055_1351814685"]={{"g8f6",8,"N,Carlsen,P,Karpov,Kasparov",""},{"b8c6",7,"P,N,Karpov,Carlsen",""}},
["3160034655_1271604039"]={{"g1f3",8,"N,Carlsen,P,Karpov,Kasparov",""}},
["715093648_1307542134"]={{"b8c6",8,"N,Carlsen,P,Karpov,Kasparov",""}},
["1707763665_255474281"]={{"g2g3",8,"N,Carlsen,P,Karpov,Kasparov",""}},
["1187823087_4283932599"]={{"d7d5",8,"N,Carlsen,P,Karpov,Kasparov",""},{"f8b4",4,"N,P,Carlsen,Karpov",""}},
["1677396053_1556384909"]={{"c4d5",8,"N,Carlsen,P,Karpov,Kasparov",""}},
["1562704379_2170873398"]={{"f6d5",8,"N,Carlsen,P,Karpov,Kasparov",""}},
["2941571017_3809699711"]={{"f1g2",8,"N,Carlsen,P,Karpov,Kasparov",""}},
["56017672_3183639795"]={{"d5b6",1,"N,Carlsen",""}},
["3822994154_1541534283"]={{"e1g1",1,"N,Carlsen",""}},
["74565217_2869100511"]={{"f8e7",1,"N,Carlsen",""}},
["1839445361_2059306519"]={{"a2a3",1,"N,Carlsen",""}},
["467860929_3473212012"]={{"e8g8",1,"N,Carlsen",""}},
["3908083186_2459609845"]={{"b2b4",1,"N,Carlsen",""}},
["1886261278_4292652072"]={{"f7f5",1,"N,Carlsen",""}},
["458244417_2088073053"]={{"g1f3",1,"N,Karpov,D,P,Petrosian",""}},
["2375383694_2052183660"]={{"g8f6",1,"N,Karpov,D,P,Petrosian",""}},
["2043537254_1628044086"]={{"b1c3",1,"N,Karpov,D,P,Petrosian",""}},
["2917439824_3877519575"]={{"b8c6",1,"N,Karpov,D,P,Petrosian",""}},
["3803285521_2781608136"]={{"g2g3",1,"N,Karpov,D,P,Petrosian",""}},
["3250016815_1436966166"]={{"g7g6",1,"N,Karpov",""},{"d7d5",4,"D,P,Petrosian,Karpov",""}},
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
["123191798_306624002"]={{"g2g3",7,"P,N,Karpov,Carlsen",""}},
["609295304_3794473948"]={{"g7g6",7,"P,N,Karpov,Carlsen",""}},
["1620921957_3814773613"]={{"f1g2",7,"P,N,Karpov,Carlsen",""}},
["3432989348_3182545121"]={{"f8g7",7,"P,N,Karpov,Carlsen",""}},
["884616807_1604857180"]={{"d2d3",1,"P",""},{"e2e4",7,"N,P,Karpov,Carlsen",""}},
["1274245267_2579582467"]={{"d7d6",1,"P",""}},
["2751789500_1566564485"]={{"e2e4",1,"P",""}},
["4055204532_2106026725"]={{"g8e7",1,"P",""}},
["2219256779_1190203860"]={{"g1e2",1,"P",""}},
["1202084005_451240316"]={{"e8g8",1,"P",""}},
["4159187028_2931357061"]={{"e1g1",1,"P",""}},
["3955174653_3392271949"]={{"d7d5",7,"P,N,Fischer,Carlsen,Capablanca,A,G,Tal","Reti Gambit"}},
["3465058631_1772283255"]={{"c2c4",7,"N,Carlsen,A,G,Tal","Reti Gambit"},{"g2g3",1,"P,Fischer,Capablanca,N,Carlsen",""}},
["3336731680_2778802931"]={{"e7e6",1,"N,Carlsen",""},{"d5c4",7,"A,N,G,Carlsen,Tal","Reti Gambit"}},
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
["3985523577_2580496553"]={{"g8f6",1,"P,Fischer,Capablanca,N,Carlsen",""}},
["433512081_2190962163"]={{"f1g2",1,"P,Fischer,Capablanca,N,Carlsen",""}},
["3050623568_3695605375"]={{"c7c6",1,"P,Fischer,Capablanca",""},{"e7e6",4,"N,P,Fischer,Carlsen",""}},
["4090154618_3938366584"]={{"e1g1",1,"P,Fischer,Capablanca",""}},
["342182641_442350060"]={{"c8g4",1,"P,Fischer,Capablanca",""}},
["2526021174_1552363197"]={{"d2d3",1,"P,Fischer,Capablanca",""}},
["3923335362_2599308770"]={{"b8d7",1,"P,Fischer,Capablanca",""}},
["1232227621_436946062"]={{"b1d2",1,"P,Fischer,Capablanca",""}},
["2454608873_2136586608"]={{"e7e5",1,"P,Fischer,Capablanca",""}},
["2071267133_2848691316"]={{"e2e4",1,"P,Fischer,Capablanca",""}},
["1748355020_3377060586"]={{"d7d5",1,"A",""},{"e7e5",5,"A,G,Alien,Tal","Bird's Opening: From's Gambit"}},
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
["144136935_2595400514"]={{"e7e5",6,"N,A,Fischer,Carlsen",""}},
["3786147379_1277199942"]={{"c1b2",6,"N,A,Fischer,Carlsen",""}},
["976259642_1166815137"]={{"b8c6",6,"N,A,Fischer,Carlsen",""}},
["1969593211_123312062"]={{"e2e3",6,"N,A,Fischer,Carlsen",""}},
["3379606001_915485846"]={{"d7d5",1,"N,A,Fischer,Carlsen",""},{"g8f6",6,"N,A,Fischer,Carlsen",""}},
["3964077131_2499946412"]={{"f1b5",1,"N,A,Fischer,Carlsen",""}},
["2645593138_182963977"]={{"f8d6",1,"N,A,Fischer,Carlsen",""}},
["4099988748_400848748"]={{"f2f4",1,"N,A,Fischer,Carlsen",""}},
["3777957362_314112762"]={{"d8h4",1,"N,A,Fischer,Carlsen",""}},
["623003121_3725997279"]={{"g2g3",1,"N,A,Fischer,Carlsen",""}},
["103063503_779849985"]={{"h4e7",1,"N",""}},
["1279738864_588983404"]={{"g1f3",1,"N",""}},
["3665983551_624921949"]={{"c8g4",1,"N",""}},
["3814039088_1122335065"]={{"d2d4",4,"A,N,Kasparov,Carlsen,Fischer",""}},
["4270666745_1186320256"]={{"f8e8",4,"A,N,Kasparov,Carlsen,Fischer",""}},
["1337290940_3589443021"]={{"b1d2",4,"A,N,Kasparov,Carlsen,Fischer",""}},
["2492032624_2963304499"]={{"e7f8",4,"A,N,Kasparov,Carlsen,Fischer",""}},
["2445266696_1669439431"]={{"d2d4",4,"P,N,Karpov,Petrosian",""}},
["2355585729_1741760798"]={{"f8e8",4,"P,N,Karpov,Petrosian",""}},
["1029644676_4103498579"]={{"b1d2",4,"P,N,Karpov,Petrosian",""}},
["3865261896_2445579949"]={{"e7f8",4,"P,N,Karpov,Petrosian",""}},
["1864936740_722344994"]={{"e7d6",4,"A,G,Tal,Kasparov",""}},
["4092087687_2973943243"]={{"e5e1",4,"A,G,Tal,Kasparov",""}},
["547047233_1176185976"]={{"d8h4",4,"A,G,Tal,Kasparov",""}},
["3835039554_2327175773"]={{"g2g3",4,"A,G,Tal,Kasparov",""}},
["3348157820_2060994435"]={{"h4h3",4,"A,G,Tal,Kasparov",""}},
["342109042_2957925655"]={{"c8b7",4,"N,Carlsen,Karpov",""}},
["572600993_2329347067"]={{"d2d3",4,"N,Carlsen,Karpov",""}},
["1567124565_1287544996"]={{"d7d6",4,"N,Carlsen,Karpov",""}},
["2023969931_1416990674"]={{"a4b3",4,"A,N,Kasparov,Morphy",""}},
["3051517096_2509646707"]={{"c8b7",4,"A,N,Kasparov,Morphy",""}},
["2208787835_2937025951"]={{"d2d3",4,"A,N,Kasparov,Morphy",""}},
["4243469199_1768298176"]={{"f8c5",4,"A,N,Kasparov,Morphy",""}},
["2926601992_4038590016"]={{"b1c3",4,"D,P,N,Petrosian,Carlsen,Karpov",""}},
["2052659518_1990215073"]={{"h7h6",4,"D,P,N,Petrosian,Carlsen,Karpov",""}},
["1056330197_1834876371"]={{"h2h3",4,"D,P,N,Petrosian,Carlsen,Karpov",""}},
["4137809876_3275320537"]={{"d8e8",4,"D,P,N,Petrosian,Carlsen,Karpov",""}},
["541264184_1843468490"]={{"b1d2",4,"N,Carlsen,Karpov",""}},
["4219412468_146007348"]={{"a7a5",4,"N,Carlsen,Karpov",""}},
["1221716361_3388906585"]={{"f8e7",4,"A,N,Tal",""}},
["553884313_407037329"]={{"b1d2",4,"A,N,Tal",""}},
["4198468693_2098206831"]={{"e8g8",4,"A,N,Tal",""}},
["154004582_546287862"]={{"b3c2",4,"A,N,Tal",""}},
["832194694_1776037027"]={{"d5e4",4,"A,G,Tal",""}},
["2815103327_2045961807"]={{"e5c6",4,"A,G,Tal",""}},
["1764539702_801786899"]={{"d8d5",4,"A,G,Tal",""}},
["2507824728_144118016"]={{"e5d4",4,"N,A,Carlsen,Kasparov",""}},
["2649835553_710113595"]={{"c3d4",8,"N,A,Carlsen,Kasparov,G,Morphy,Tal","Scotch Gambit: Mainline"}},
["693361504_365018527"]={{"c5b4",8,"N,A,Carlsen,Kasparov,G,Morphy,Tal","Scotch Gambit: Mainline"}},
["3278523164_3409464600"]={{"c1d2",4,"N,A,Carlsen,Kasparov",""}},
["2870314464_1855491764"]={{"b4d2",4,"N,A,Carlsen,Kasparov",""}},
["3057960874_4169371314"]={{"b1d2",4,"N,A,Carlsen,Kasparov",""}},
["2040982828_610589325"]={{"d7d5",4,"N,A,Carlsen,Kasparov",""}},
["1553029270_2281163191"]={{"e4d5",4,"N,A,Carlsen,Kasparov",""}},
["1100107909_2078039492"]={{"f6d5",4,"N,A,Carlsen,Kasparov",""}},
["2564250359_45737299"]={{"g8f6",4,"N,P,Carlsen,Karpov",""}},
["1821361951_434227209"]={{"c2c3",4,"N,P,Carlsen,Karpov",""}},
["1681744208_3405229627"]={{"c5a7",4,"N,P,Carlsen,Karpov",""}},
["1184506037_1394392979"]={{"b1d2",4,"N,P,Carlsen,Karpov",""}},
["864943867_101302930"]={{"c3d4",4,"A,G,Morphy,Tal",""}},
["2268032442_966460982"]={{"d7d5",4,"A,G,Morphy,Tal",""}},
["3887577837_229130648"]={{"g5f7",7,"A,G,Tal,Alien","Italian: Traxler Counterattack"}},
["105586833_696190493"]={{"c5f2",7,"A,G,Tal,Alien","Italian: Traxler Counterattack"}},
["2323775814_2684233331"]={{"e1f2",7,"A,G,Tal,Alien","Italian: Traxler Counterattack"}},
["1951493075_2085605254"]={{"f6e4",7,"A,G,Tal,Alien","Italian: Traxler Counterattack"}},
["3810089190_3367657572"]={{"f2g1",4,"A,G,Tal,Alien",""}},
["1138201028_2349231955"]={{"d8h4",4,"A,G,Tal,Alien",""}},
["3199548160_594791082"]={{"f6e4",4,"N,D,Karpov,Carlsen",""}},
["704448565_2542167368"]={{"f1d3",4,"N,D,Karpov,Carlsen",""}},
["4145259688_4082780171"]={{"d7d5",4,"N,D,Karpov,Carlsen",""}},
["3525579026_1355373361"]={{"f3e5",4,"N,D,Karpov,Carlsen",""}},
["2066392212_3636353608"]={{"b8d7",4,"N,D,Karpov,Carlsen",""}},
["3682709875_1482380068"]={{"e5d7",4,"N,D,Karpov,Carlsen",""}},
["927950206_2818169166"]={{"c8d7",4,"N,D,Karpov,Carlsen",""}},
["594339323_1168676946"]={{"e1g1",4,"N,D,Karpov,Carlsen",""}},
["3301138800_3041629638"]={{"d8h4",4,"N,D,Karpov,Carlsen",""}},
["1161179662_3984704789"]={{"e5c6",7,"A,G,Alien,Tal","Petrov: Stafford Gambit"}},
["2345770599_3149492041"]={{"d7c6",7,"A,G,Alien,Tal","Petrov: Stafford Gambit"}},
["2985159157_2528820252"]={{"d2d3",7,"A,G,Alien,Tal","Petrov: Stafford Gambit"}},
["3466901249_1356062531"]={{"f8c5",7,"A,G,Alien,Tal","Petrov: Stafford Gambit"}},
["1817176273_3152383771"]={{"f1e2",4,"A,G,Alien,Tal",""}},
["2772206588_2636133117"]={{"h7h5",4,"A,G,Alien,Tal",""}},
["1053106507_3345845149"]={{"d2d4",8,"A,G,Tal,Morphy","Vienna Gambit"}},
["589139074_3275570500"]={{"c5b4",4,"A,G,Tal,Morphy",""}},
["2029848087_3754871560"]={{"d7d6",4,"A,G,Tal,Morphy",""}},
["2534051640_458253710"]={{"e5d3",4,"A,G,Tal,Morphy",""}},
["4211820606_3549750840"]={{"f6e4",4,"A,G,Tal,Morphy",""}},
["3976156124_3592340318"]={{"g8f6",4,"A,G,Morphy",""}},
["413650484_3443977732"]={{"b1c3",4,"A,G,Morphy",""}},
["3431903234_1263621605"]={{"b8c6",4,"A,G,Morphy",""}},
["2212208963_159706618"]={{"g1f3",4,"A,G,Morphy",""}},
["354327180_262163659"]={{"f8b4",4,"A,G,Morphy",""}},
["3238959021_1822225488"]={{"e1g1",4,"A,G,Morphy",""}},
["648090406_2625632708"]={{"e8g8",4,"A,G,Morphy",""}},
["2002578930_3065628899"]={{"d2d4",6,"N,A,Carlsen",""}},
["1787052091_3001646650"]={{"f6e4",6,"N,A,Carlsen",""}},
["4258034446_102552024"]={{"d4d5",6,"N,A,Carlsen",""}},
["2747753430_3087861000"]={{"c6e7",4,"N,A",""}},
["2408611363_2329911081"]={{"f3e5",4,"N,A",""}},
["647941029_44605008"]={{"e7g6",4,"N,A",""}},
["2434747448_1805025012"]={{"c6e5",6,"A,G,Alien,Tal","Four Knights: Halloween Gambit"}},
["1472493216_4212350760"]={{"d2d4",6,"A,G,Alien,Tal","Four Knights: Halloween Gambit"}},
["1243405161_4282640881"]={{"e5g6",6,"A,G,Alien,Tal","Four Knights: Halloween Gambit"}},
["3173157010_1780969418"]={{"e4e5",6,"A,G,Alien,Tal","Four Knights: Halloween Gambit"}},
["3197295539_1501421921"]={{"f6g8",4,"A,G,Alien,Tal",""}},
["3050101589_4201376966"]={{"g5h4",4,"A,N,Kasparov,Fischer,Tal",""}},
["2468785077_2354395965"]={{"g7g5",4,"A,N,Kasparov,Fischer,Tal",""}},
["2544865895_3649786454"]={{"f4g5",4,"A,N,Kasparov,Fischer,Tal",""}},
["2882319794_2452065007"]={{"f6d7",4,"A,N,Kasparov,Fischer,Tal",""}},
["4223586860_512956657"]={{"e7e6",4,"A,N,Fischer",""}},
["3581241145_1272776176"]={{"c4b3",4,"A,N,Fischer",""}},
["3386380386_2974975112"]={{"b7b5",4,"A,N,Fischer",""}},
["4178411255_2359625310"]={{"e1g1",4,"A,N,Fischer",""}},
["513997436_2084965322"]={{"f8e7",4,"A,N,Fischer",""}},
["66874732_1147462340"]={{"f8e7",4,"A,N,Carlsen,Kasparov",""}},
["1781407356_2514000652"]={{"g5f6",4,"A,N,Carlsen,Kasparov",""}},
["2319444481_2558641790"]={{"e7f6",4,"A,N,Carlsen,Kasparov",""}},
["2627295648_1108167862"]={{"d4b5",7,"A,N,Kasparov",""}},
["1509700944_899483035"]={{"d7d6",7,"A,N,Kasparov",""}},
["3054222463_4043549469"]={{"c2c4",7,"A,N,Kasparov",""}},
["3194050840_1023435929"]={{"f8e7",4,"A,N,Kasparov",""}},
["3618843144_3971751249"]={{"b1c3",4,"A,N,Kasparov",""}},
["60445758_1789634224"]={{"a7a6",4,"A,N,Kasparov",""}},
["1346419045_2867552435"]={{"b5a3",4,"A,N,Kasparov",""}},
["3684943155_3283837585"]={{"g8f6",4,"N,D,Karpov,Petrosian",""}},
["805001435_3638775755"]={{"e1g1",4,"N,D,Karpov,Petrosian",""}},
["1695051946_146645412"]={{"c2c4",4,"D,P,Karpov,Petrosian",""}},
["1835177421_3300814368"]={{"g7g6",4,"D,P,Karpov,Petrosian",""}},
["3445368918_1116685277"]={{"b1c3",4,"N,P,Karpov,Carlsen",""}},
["427120224_3298359356"]={{"d7d6",4,"N,P,Karpov,Carlsen",""}},
["4135771983_415418"]={{"f1e2",4,"N,P,Karpov,Carlsen",""}},
["1072804962_650373980"]={{"c6d4",4,"N,P,Karpov,Carlsen",""}},
["601348270_3230461231"]={{"d1d4",4,"N,P,Karpov,Carlsen",""}},
["3320701044_1166593061"]={{"f8g7",4,"N,P,Karpov,Carlsen",""}},
["1263461770_1744969941"]={{"d5b6",8,"N,P,Carlsen,Karpov",""}},
["2881905768_2384572013"]={{"c4b3",8,"N,P,Carlsen,Karpov",""}},
["4178782290_524152222"]={{"g8f6",4,"N,D,Carlsen,Karpov",""}},
["223065530_73777348"]={{"b1c3",4,"N,D,Carlsen,Karpov",""}},
["3647130508_2188540709"]={{"b8c6",4,"N,D,Carlsen,Karpov",""}},
["2520242893_3232219962"]={{"e1g1",4,"N,D,Carlsen,Karpov",""}},
["2472798847_732155977"]={{"c6d4",4,"A,N,Tal",""}},
["875579094_2713291971"]={{"e1g1",4,"A,N,Tal",""}},
["3550462557_1364885847"]={{"a7a6",4,"A,N,Tal",""}},
["2152017670_2434418516"]={{"b5d3",4,"A,N,Tal",""}},
["2708541137_2512829956"]={{"f1d3",4,"A,N,Tal,Kasparov",""}},
["489583011_2958392814"]={{"f6d7",4,"N,A,Fischer,Kasparov",""}},
["1596808295_1620639959"]={{"f2f4",4,"N,A,Fischer,Kasparov",""}},
["1247972505_1707445569"]={{"c7c5",4,"N,A,Fischer,Kasparov",""}},
["606224269_430334692"]={{"g1f3",4,"N,A,Fischer,Kasparov",""}},
["3001484354_528663509"]={{"b8c6",4,"N,A,Fischer,Kasparov",""}},
["4256306435_1566014410"]={{"c1e3",4,"N,A,Fischer,Kasparov",""}},
["445310749_2336612617"]={{"c5d4",4,"N,A,Fischer,Kasparov",""}},
["88004340_602347908"]={{"f3d4",4,"N,A,Fischer,Kasparov",""}},
["2341692548_124876709"]={{"e4d5",4,"N,P,Karpov,Carlsen",""}},
["2526047383_4217037782"]={{"e6d5",4,"N,P,Karpov,Carlsen",""}},
["1083735773_2805782268"]={{"g1f3",4,"N,P,Karpov,Carlsen",""}},
["3596436754_2702735309"]={{"b8c6",4,"N,P,Karpov,Carlsen",""}},
["2567459923_3821916114"]={{"f1b5",4,"N,P,Karpov,Carlsen",""}},
["3909082154_2083006327"]={{"f8d6",4,"N,P,Karpov,Carlsen",""}},
["2167377172_1630248722"]={{"d4c5",4,"N,P,Karpov,Carlsen",""}},
["3962295465_1097417014"]={{"d6c5",4,"N,P,Karpov,Carlsen",""}},
["558885754_1480091690"]={{"e1g1",4,"N,P,Karpov,Carlsen",""}},
["2963724004_624302329"]={{"c5d4",7,"A,G,Tal,Morphy","French: Advance Milner-Barry Gambit"}},
["2937251597_2375344244"]={{"c3d4",7,"A,G,Tal,Morphy","French: Advance Milner-Barry Gambit"}},
["464548940_2986747088"]={{"c8d7",7,"A,G,Tal,Morphy","French: Advance Milner-Barry Gambit"}},
["2059707571_604291290"]={{"e1g1",7,"A,G,Tal,Morphy","French: Advance Milner-Barry Gambit"}},
["2641043512_3571961166"]={{"c6d4",7,"A,G,Tal,Morphy","Milner-Barry Gambit"}},
["3978363388_1858210067"]={{"f3d4",4,"A,G,Tal",""}},
["2232654362_1011124082"]={{"b6d4",4,"A,G,Tal",""}},
["20451727_1647833451"]={{"g8f6",4,"D,P,Karpov,Carlsen",""}},
["4116745319_2037374001"]={{"e4f6",4,"D,P,Karpov,Carlsen",""}},
["1958574571_2878271819"]={{"d7f6",4,"D,P,Karpov,Carlsen",""}},
["1871494383_4197792775"]={{"c2c3",4,"D,P,Karpov,Carlsen",""}},
["4108899989_695873672"]={{"c8f5",4,"D,P,Karpov,Carlsen",""}},
["1195520746_586235589"]={{"c5d4",4,"N,Carlsen,Karpov",""}},
["1492517635_2320746056"]={{"f3d4",4,"N,Carlsen,Karpov",""}},
["2955112439_1717682745"]={{"g8e7",4,"N,Carlsen,Karpov",""}},
["400694286_3625791967"]={{"h7h5",4,"A,Tal",""},{"h7h6",8,"A,N,Tal,Kasparov,Carlsen",""}},
["2268130376_3448603540"]={{"c2c4",4,"A,Tal",""}},
["2405042479_26102800"]={{"e7e6",4,"A,Tal",""}},
["2710682682_1421889809"]={{"b1c3",4,"A,Tal",""}},
["1975042572_3537365744"]={{"g8e7",4,"A,Tal",""}},
["4877171_3919679937"]={{"g1e2",4,"A,Tal",""}},
["3472381870_1169375400"]={{"f1c4",4,"A,N,Tal",""}},
["2481788445_352026570"]={{"b8d7",4,"A,N,Tal",""}},
["860226554_2485024422"]={{"e1g1",4,"A,N,Tal",""}},
["679452469_2830306777"]={{"e7e6",4,"A,G,Alien,Tal",""}},
["112470560_4261220568"]={{"f1d3",4,"A,G,Alien,Tal",""}},
["424406892_4033739487"]={{"c8e6",4,"A,G,Alien,Tal",""}},
["2957651345_1257675469"]={{"g1f3",4,"A,G,Alien,Tal",""}},
["646911582_1288846332"]={{"e6f5",4,"A,G,Alien,Tal",""}},
["2714502873_66190354"]={{"f1c4",4,"N,D,Carlsen",""}},
["4242098026_1387905904"]={{"e7e6",4,"N,D,Carlsen",""}},
["649868141_3135873957"]={{"d2d4",4,"N,D,Carlsen",""}},
["996449956_3199800700"]={{"g8f6",4,"N,D,Carlsen",""}},
["3476816716_2783000614"]={{"g1f3",4,"N,D,Carlsen",""}},
["1509505155_2747635991"]={{"a7a6",4,"N,D,Carlsen",""}},
["170120664_1669685012"]={{"g2g3",4,"N,D,Carlsen",""}},
["690294758_2481519306"]={{"c8g4",4,"N,D,Carlsen",""}},
["3267758712_1923644476"]={{"d5b6",4,"A,N,Tal",""}},
["575572890_2492199556"]={{"f2f4",4,"A,N,Tal",""}},
["922835812_2446819090"]={{"d6e5",4,"A,N,Tal",""}},
["3239928587_3271197461"]={{"f4e5",4,"A,N,Tal",""}},
["2370282270_1571794444"]={{"b8c6",4,"A,N,Tal",""}},
["1473470323_3147369677"]={{"a1c1",4,"N,D,P,Capablanca,Karpov,Petrosian",""}},
["3747663551_274657636"]={{"c7c6",4,"N,D,P,Capablanca,Karpov,Petrosian",""}},
["2575225493_648426339"]={{"f1d3",4,"N,D,P,Capablanca,Karpov,Petrosian",""}},
["1200651784_1115299360"]={{"d5c4",4,"N,D,P,Capablanca,Karpov,Petrosian",""}},
["1299761699_3551299485"]={{"d3c4",4,"N,D,P,Capablanca,Karpov,Petrosian",""}},
["1940324157_610282173"]={{"f6d5",4,"N,D,P,Capablanca,Karpov,Petrosian",""}},
["2868750334_3729749791"]={{"e2e3",4,"N,P,Kasparov,Carlsen,Karpov",""}},
["384339316_4018656311"]={{"c8f5",4,"N,P,Kasparov,Carlsen,Karpov",""}},
["653917830_1007644754"]={{"d1f3",4,"N,P,Kasparov,Carlsen,Karpov",""}},
["1679166593_357152258"]={{"f5g6",4,"N,P,Kasparov,Carlsen,Karpov",""}},
["405828061_3614474712"]={{"g5f6",4,"N,P,Kasparov,Carlsen,Karpov",""}},
["4162946464_3660176554"]={{"d8f6",4,"N,P,Kasparov,Carlsen,Karpov",""}},
["3256182764_3019031448"]={{"f3f6",4,"N,P,Kasparov,Carlsen,Karpov",""}},
["1612170695_2369936272"]={{"g7f6",4,"N,P,Kasparov,Carlsen,Karpov",""}},
["4126237948_4106191147"]={{"g8f6",8,"N,A,Carlsen,Kasparov",""}},
["27916564_4024937585"]={{"b1c3",8,"N,A,Carlsen,Kasparov",""}},
["3581970210_1777342352"]={{"f8b4",8,"N,A,Carlsen,Kasparov",""},{"d5c4",4,"A,N,Kasparov",""}},
["26249731_181186315"]={{"c4d5",4,"N,A,Carlsen,Kasparov",""},{"c1g5",8,"N,A,Carlsen,Kasparov",""}},
["1062173613_3614229936"]={{"e6d5",4,"N,A,Carlsen,Kasparov",""}},
["3913771495_2332749978"]={{"c1g5",4,"N,A,Carlsen,Kasparov",""}},
["2922810682_2377100466"]={{"h7h6",4,"N,A,Carlsen,Kasparov",""}},
["3935946193_2521961664"]={{"g5h4",4,"N,A,Carlsen,Kasparov",""}},
["3430135089_3765224251"]={{"c7c5",4,"N,A,Carlsen,Kasparov",""}},
["3748147977_4163276333"]={{"e2e4",4,"A,N,Kasparov",""}},
["2329495553_3640525901"]={{"f8b4",4,"A,N,Kasparov",""}},
["1590248736_3150101718"]={{"c1g5",4,"A,N,Kasparov",""}},
["431530493_3177701630"]={{"c7c5",4,"A,N,Kasparov",""}},
["2012746473_3238268763"]={{"f1c4",4,"A,N,Kasparov",""}},
["185223655_82286460"]={{"c5d4",4,"A,N,Kasparov",""}},
["348026894_2890231793"]={{"f3d4",4,"A,N,Kasparov",""}},
["1814237114_3076350800"]={{"b8c6",4,"N,P,Karpov,Petrosian",""}},
["594943739_4119386959"]={{"d1e2",4,"N,P,Karpov,Petrosian",""}},
["1710049761_1458634409"]={{"c5d4",4,"N,P,Karpov,Petrosian",""}},
["4168054778_3298274034"]={{"e7e6",4,"D,P,N,Petrosian,Carlsen,Karpov",""}},
["3601122031_2446964723"]={{"f2f3",4,"D,P,N,Petrosian,Carlsen,Karpov",""}},
["1358322629_3931665986"]={{"f8b4",4,"D,P,N,Petrosian,Carlsen,Karpov",""}},
["2229688036_2305085145"]={{"e2e4",4,"D,P,N,Petrosian,Carlsen,Karpov",""}},
["310419471_3601410735"]={{"g1f3",9,"N,P,Karpov,Carlsen,Petrosian,Capablanca",""}},
["2219154368_3498937246"]={{"f8e7",9,"N,P,Karpov,Carlsen,Petrosian,Capablanca",""}},
["3986155728_20050518"]={{"e1g1",9,"N,P,Karpov,Carlsen,Petrosian,Capablanca",""}},
["171469915_4057137090"]={{"e8g8",9,"N,P,Karpov,Carlsen,Petrosian,Capablanca",""}},
["327085971_521269877"]={{"d3c4",4,"N,P,Karpov,Capablanca,Carlsen",""}},
["17830957_1898121479"]={{"e8g8",4,"A,N,Kasparov,Fischer,Carlsen",""}},
["3618536087_124668873"]={{"f1e2",4,"A,N,Kasparov,Fischer,Carlsen",""}},
["671228098_4015034159"]={{"c7c6",4,"A,N,Petrosian,Tal",""}},
["2314626779_3767119341"]={{"d7d6",4,"N,P,Karpov,Petrosian",""}},
["1711402996_605487979"]={{"e1g1",4,"N,P,Karpov,Petrosian",""}},
["3270671293_1026962079"]={{"b8d7",4,"N,P,Karpov,Petrosian",""}},
["1650028122_3184737267"]={{"b1c3",4,"N,P,Karpov,Petrosian",""}},
["570454344_2835713244"]={{"d8e7",4,"A,G,Tal",""}},
["3996147867_2790080714"]={{"e7e6",4,"D,P,N,Carlsen,Karpov",""}},
["3237729678_4077084107"]={{"e2e3",4,"D,P,N,Carlsen,Karpov",""}},
["2096037636_3268148963"]={{"f8d6",4,"D,P,N,Carlsen,Karpov",""}},
["356429370_3754444422"]={{"f4g3",4,"D,P,N,Carlsen,Karpov",""}},
["110689123_661021881"]={{"e8g8",4,"D,P,N,Carlsen,Karpov",""}},
["3067513746_2470178880"]={{"f1d3",4,"D,P,N,Carlsen,Karpov",""}},
["1748510479_4159167747"]={{"c7c5",4,"D,P,N,Carlsen,Karpov",""}},
["108565531_2340696742"]={{"c2c3",4,"D,P,N,Carlsen,Karpov",""}},
["2635923041_1489714729"]={{"b8c6",4,"D,P,N,Carlsen,Karpov",""}},
["2900108642_645814810"]={{"c7c5",8,"A,N,Carlsen,Tal",""}},
["3265042038_1511896511"]={{"e2e3",8,"A,N,Carlsen,Tal",""}},
["2122956028_1809127063"]={{"a7a6",8,"A,N,Carlsen,Tal",""}},
["760435111_2878722196"]={{"d4c5",4,"A,N,Carlsen",""}},
["1079445530_2346127024"]={{"b8c6",4,"A,N,Carlsen",""}},
["251795803_3372398255"]={{"g1f3",4,"A,N,Carlsen",""}},
["2579964564_3475380126"]={{"e7e6",4,"A,N,Carlsen",""}},
["2308564527_517459105"]={{"d4e5",12,"A,G,Alien,Tal","Englund Gambit: Mainline"}},
["1372310523_1042500481"]={{"b8c6",12,"A,G,Alien,Tal","Englund Gambit: Mainline"}},
["513727162_2096559006"]={{"g1f3",6,"A,G,Alien,Tal","Englund Gambit: Mainline"}},
["2287722869_2060604079"]={{"d8e7",6,"A,G,Alien,Tal","Englund Gambit: Mainline"}},
["2599925700_3991878051"]={{"c1f4",6,"A,G,Alien,Tal","Englund Gambit: Mainline"}},
["1406107193_1023936413"]={{"e7b4",6,"A,G,Alien,Tal","Englund Gambit: Mainline"}},
["704981565_1729855004"]={{"f4d2",4,"A,G,Alien",""}},
["394325937_1152359370"]={{"b4b2",4,"A,G,Alien",""}},
["270824521_1259239679"]={{"d5e4",12,"A,G,Tal,Morphy,Alien","Blackmar-Diemer Gambit"}},
["129641097_529421436"]={{"b1c3",7,"A,G,Tal,Morphy,Alien","Blackmar-Diemer Gambit"}},
["3549648063_2577002397"]={{"g8f6",7,"A,G,Tal,Morphy,Alien","Blackmar-Diemer Gambit"}},
["667666775_2193736391"]={{"f2f3",7,"A,G,Tal,Morphy,Alien","Blackmar-Diemer Gambit"}},
["2711179389_4181721974"]={{"e4f3",7,"A,G,Tal,Morphy,Alien","Blackmar-Diemer Gambit"}},
["1597546177_3505622673"]={{"g1f3",7,"A,G,Tal,Morphy,Alien","Blackmar-Diemer Gambit"}},
["1692371372_681715833"]={{"c8f5",4,"A,G,Tal",""}},
["2463936718_2624268076"]={{"f1g2",4,"N,P,Carlsen,Karpov",""}},
["1054784527_3266985120"]={{"e8g8",4,"N,P,Carlsen,Karpov",""}},
["2391854334_1994893401"]={{"e1g1",4,"N,P,Carlsen,Karpov",""}},
["711153847_1875286445"]={{"e5e4",4,"N,P,Carlsen,Karpov",""}},
["43078060_1010596414"]={{"f3g5",4,"N,P,Carlsen,Karpov",""}},
["3833653141_4130688556"]={{"c4d5",4,"D,P,Petrosian,Karpov",""}},
["3663664699_731194519"]={{"f6d5",4,"D,P,Petrosian,Karpov",""}},
["674177033_1239590366"]={{"f1g2",4,"D,P,Petrosian,Karpov",""}},
["2217553096_389267026"]={{"d5c7",4,"D,P,Petrosian,Karpov",""}},
["2602526533_2299030398"]={{"e1g1",4,"N,P,Fischer,Carlsen",""}},
["2091967438_2045470442"]={{"f8e7",4,"N,P,Fischer,Carlsen",""}},
["358781150_2824281890"]={{"d2d3",4,"N,P,Fischer,Carlsen",""}},
["1781255722_1849588861"]={{"e8g8",4,"N,P,Fischer,Carlsen",""}},
["2570694169_866243812"]={{"b1d2",4,"N,P,Fischer,Carlsen",""}},
["1107671253_1458776346"]={{"c7c5",4,"N,P,Fischer,Carlsen",""}},
["742722497_714131135"]={{"e2e4",4,"N,P,Fischer,Carlsen",""}},
["3725939394_4259853412"]={{"c5b4",6,"A,G,Tal,Alien","Sicilian: Wing Gambit"}},
["3770407000_3986826624"]={{"a2a3",6,"A,G,Tal,Alien","Sicilian: Wing Gambit"}},
["2533003496_1478074875"]={{"d7d5",6,"A,G,Tal,Alien","Sicilian: Wing Gambit"}},
["3016566098_4220170945"]={{"e4d5",6,"A,G,Tal,Alien","Sicilian: Wing Gambit"}},
["2932747585_128001714"]={{"d8d5",6,"A,G,Tal,Alien","Sicilian: Wing Gambit"}},
["2672482037_1997968351"]={{"f1c4",8,"A,G,Tal,Morphy,Alien","Sicilian: Smith-Morra Gambit"}},
["3261044550_643738813"]={{"a7a6",8,"A,G,Tal,Morphy,Alien","Sicilian: Smith-Morra Gambit"}},
["2441443869_3860753086"]={{"e1g1",8,"A,G,Tal,Morphy,Alien","Sicilian: Smith-Morra Gambit"}},
["1982529174_385705770"]={{"d7d6",8,"A,G,Tal,Morphy,Alien","Sicilian: Smith-Morra Gambit"}},
["1301261567_3121745431"]={{"f8g7",8,"N,D,Carlsen,Karpov",""}},
["3047866428_1477176234"]={{"c2c3",8,"N,D,Carlsen,Karpov",""}},
["785295942_2336548645"]={{"g8f6",8,"N,D,Carlsen,Karpov",""}},
["3667277742_2417805951"]={{"f1e1",8,"N,D,Carlsen,Karpov",""}},
["2623574674_1214260459"]={{"e8g8",8,"N,D,Carlsen,Karpov",""}},
["1869804193_369069170"]={{"d2d4",8,"N,D,Carlsen,Karpov",""}},
["1117163341_4237539506"]={{"e8f7",4,"A,G,Alien,Tal","Italian: Jerome Gambit"}},
["2378937969_2612565395"]={{"f3e5",4,"A,G,Alien,Tal","Italian: Jerome Gambit"}},
["1772737993_822826081"]={{"g8f6",8,"A,G,Morphy,Tal","Scotch Gambit: Mainline"}},
["2522336170_2339715931"]={{"d4c3",6,"A,G,Morphy,Tal,Alien","Scotch Game: Goering Gambit"}},
["1478466867_3700208911"]={{"f1c4",6,"A,G,Morphy,Tal,Alien","Scotch Game: Goering Gambit"}},
["84597888_2378467949"]={{"c3b2",6,"A,G,Morphy,Tal,Alien","Scotch Game: Goering Gambit"}},
["2189452787_1240866668"]={{"c1b2",6,"A,G,Morphy,Tal,Alien","Scotch Game: Goering Gambit"}},
["1969570172_1948210425"]={{"e5d4",7,"A,G,Morphy,Tal,Alien","Bishop's Opening: Urusov Gambit"}},
["2112771845_1457208514"]={{"g1f3",7,"A,G,Morphy,Tal,Alien","Bishop's Opening: Urusov Gambit"}},
["3945491658_1358929395"]={{"f6e4",7,"A,G,Morphy,Tal,Alien","Bishop's Opening: Urusov Gambit"}},
["2086887423_3825873425"]={{"d1d4",7,"A,G,Morphy,Tal,Alien","Bishop's Opening: Urusov Gambit"}},
["1912782491_2682798611"]={{"e4d5",4,"A,G,Alien,Tal","Elephant Gambit"}},
["1862383240_1673778784"]={{"f8d6",4,"A,G,Alien,Tal","Elephant Gambit"}},
["3021105928_3608273297"]={{"f3e5",4,"A,G,Alien,Tal","Latvian Gambit"}},
["488431246_1600577768"]={{"d8f6",4,"A,G,Alien,Tal","Latvian Gambit"}},
["2428887776_3215417644"]={{"d7d5",5,"A,G,Alien,Tal","French: Wing Gambit"}},
["3052558170_473199126"]={{"e4e5",5,"A,G,Alien,Tal","French: Wing Gambit"}},
["3057779835_795802813"]={{"c7c5",5,"A,G,Alien,Tal","French: Wing Gambit"}},
["3624056687_1393365784"]={{"b2b4",5,"A,G,Alien,Tal","French: Wing Gambit"}},
["1397576933_3286272429"]={{"g2g4",8,"A,N,Tal,Kasparov,Carlsen",""}},
["1277868080_2126119270"]={{"f5h7",8,"A,N,Tal,Kasparov,Carlsen",""}},
["3972901148_1680783499"]={{"e7e6",6,"A,G,Tal,Alien","Scandinavian: Icelandic Gambit"}},
["3255180297_828417418"]={{"d5e6",6,"A,G,Tal,Alien","Scandinavian: Icelandic Gambit"}},
["242536447_1726473082"]={{"c8e6",6,"A,G,Tal,Alien","Scandinavian: Icelandic Gambit"}},
["2757024483_3726379399"]={{"f8c5",7,"A,G,Tal,Kasparov","Budapest Gambit"}},
["113214771_891967967"]={{"e2e3",7,"A,G,Tal,Kasparov","Budapest Gambit"}},
["2764355314_1900482591"]={{"d4e5",7,"A,G,Tal,Alien","Albin Countergambit"}},
["2090244902_1370724159"]={{"d5d4",7,"A,G,Tal,Alien","Albin Countergambit"}},
["1005479436_316419835"]={{"g1f3",7,"A,G,Tal,Alien","Albin Countergambit"}},
["2905300419_351834058"]={{"b8c6",7,"A,G,Tal,Alien","Albin Countergambit"}},
["1189179102_208270115"]={{"h7h6",8,"N,A,Carlsen,Kasparov",""}},
["3754461242_389694717"]={{"e7e6",6,"A,G,Tal,Kasparov","Slav Defence: Marshall Gambit"}},
["4043521327_1114921468"]={{"e2e4",6,"A,G,Tal,Kasparov","Slav Defence: Marshall Gambit"}},
["2763146791_1655493532"]={{"d5e4",6,"A,G,Tal,Kasparov","Slav Defence: Marshall Gambit"}},
["3006011623_908918559"]={{"c3e4",6,"A,G,Tal,Kasparov","Slav Defence: Marshall Gambit"}},
["301428693_2109442995"]={{"f8b4",6,"A,G,Tal,Kasparov","Slav Defence: Marshall Gambit"}},
["3320275700_512176936"]={{"c1d2",6,"A,G,Tal,Kasparov","Slav Defence: Marshall Gambit"}},
["3897852478_2054994135"]={{"e7e6",8,"P,N,D,Carlsen,Karpov",""}},
["4203454559_1585505535"]={{"c7c5",9,"A,N,Fischer,Kasparov,Carlsen",""}},
["1628132719_2138089276"]={{"d7d6",7,"N,P,Karpov,Carlsen",""}},
["2398936128_3152939450"]={{"g1e2",7,"N,P,Karpov,Carlsen",""}},
["3423258635_880259918"]={{"e2e3",7,"A,N,G,Carlsen,Tal","Reti Gambit"}},
["2165218072_534509550"]={{"f4e5",5,"A,G,Alien,Tal","Bird's Opening: From's Gambit"}},
["3444857613_2156845815"]={{"d7d6",5,"A,G,Alien,Tal","Bird's Opening: From's Gambit"}},
["581161506_1141929073"]={{"e5d6",5,"A,G,Alien,Tal","Bird's Opening: From's Gambit"}},
["393721981_4017447009"]={{"f8d6",5,"A,G,Alien,Tal","Bird's Opening: From's Gambit"}},
["1026042905_768154060"]={{"f1b5",6,"N,A,Fischer,Carlsen",""}},
}


local BOOKNAMES = {
list={"Vienna Game: Falkbeer Variation","Benko Gambit","Scotch Gambit","Modern Defence","Sicilian Defence: Alapin Variation","Queen's Gambit Declined: Orthodox Defence","Caro-Kann: Classical, Bronstein-Larsen","Italian Game: Two Knights, Fried Liver","Caro-Kann Defence: Two Knights Attack","Sicilian Defence: Moscow Variation","Reti Opening: Reti Gambit","Petrov's Defence: Classical Attack","Centre Game","Italian Game: Evans Gambit","Caro-Kann: Martian Gambit, Qh5+ trap","Scandinavian Defence: Modern Variation","French Defence: Tarrasch Variation","London System","Sicilian: Grand Prix Attack","Vienna Gambit","Ruy Lopez: Exchange Variation","Sicilian: Najdorf, Opocensky","Bishop's Opening","Caro-Kann Defence: Panov-Botvinnik Attack","Queen's Indian Defence","Semi-Slav Defence: Botvinnik Variation","Sicilian Defence: Accelerated Dragon","Pirc Defence: 150 Attack","Ruy Lopez: Marshall Attack","Philidor Defence: Hanham Variation","Scandinavian Defence: Main Line","Queen's Gambit Declined: Tarrasch Defence","French Defence: Exchange Variation","Sicilian: Dragon, Yugoslav Attack","Sicilian Defence: Sveshnikov Variation","Falkbeer Counter Gambit","Queen's Gambit Accepted: Classical","Italian Game: Two Knights, Traxler-line","Caro-Kann: Alien Gambit declined with ...e6","Sicilian Defence: Smith-Morra Gambit","English Opening: Four Knights","Caro-Kann Defence: Exchange Variation","French: Winawer, Poisoned Pawn","Ruy Lopez: Closed","French Defence: Classical Variation","Caro-Kann Defence: Advance Variation","Colle System","Ruy Lopez: Closed, Chigorin","Ruy Lopez: Berlin, Rio de Janeiro","French Defence: Advance Variation","Caro-Kann Defence: Classical Variation","King's Gambit Accepted","Caro-Kann: Martian Gambit, Ne6 sacrifice","Catalan Opening: Open Defence","Four Knights Game: Scotch Variation","Sicilian Defence: Kan Variation","Ruy Lopez: Schliemann Defence","Nimzo-Indian Defence: Rubinstein System","French Defence","Nimzo-Larsen Attack","Caro-Kann Defence: Fantasy Variation","Slav Defence: Czech Variation","Ruy Lopez: Open","Reti Opening","Italian Game: Two Knights Defence","Italian Game: Two Knights, Max Lange","Ruy Lopez: Morphy Defence","Four Knights Game: Spanish Variation","Nimzo-Indian Defence: Samisch Variation","Semi-Slav Defence: Meran Variation","Alekhine's Defence: Modern Variation","English Opening: King's English","Trompowsky Attack","Sicilian Defence: Closed","Queen's Gambit Accepted","Scotch Game: Mieses Variation","Sicilian: Accelerated Dragon, Maroczy Bind","Caro-Kann: Alien Gambit, 7...Kg8","Richter-Veresov Attack","Ruy Lopez: Breyer Variation","Bird Opening","Gruenfeld Defence: Exchange Variation","Sicilian Defence: Scheveningen Variation","Nimzowitsch Defence","Caro-Kann: Martian Gambit declined with ...e6","Nimzo-Indian Defence: Classical Variation","Gruenfeld Defence: Russian System","Sicilian: Richter-Rauzer","Ruy Lopez: Classical Defence","Sicilian Defence: Taimanov Variation","Ruy Lopez: Steinitz Defence","Torre Attack","Scotch Game: Classical Variation","English Opening: Reversed Sicilian","Sicilian: Najdorf, Poisoned Pawn setup","King's Gambit: Muzio Gambit","King's Pawn Game","Queen's Gambit Declined: Exchange Variation","Sicilian: Najdorf, English Attack","Petrov's Defence: Cochrane Gambit","Budapest Gambit","Four Knights Game","Italian Game","Queen's Gambit Declined","Danish Gambit","Pirc Defence: Classical Variation","King's Indian Defence: Fianchetto Variation","Sicilian Defence: Najdorf Variation","Vienna Game","Pirc Defence","Caro-Kann: Advance, Short Variation","Sicilian Defence: Open","Indian Defence","Bogo-Indian Defence","King's Gambit: Kieseritzky Gambit","King's Gambit","Caro-Kann: Alien Gambit, Nxf7 sacrifice","French Defence: Winawer Variation","Caro-Kann Defence: Karpov Variation","King's Gambit Declined: Classical","Caro-Kann Defence","Sicilian Defence: Dragon Variation","King's Indian Defence: Classical Variation","Italian Game: Giuoco Pianissimo","King's Indian Defence","Alekhine's Defence","Dutch Defence: Stonewall Variation","English Opening: Symmetrical Variation","King's Indian Defence: Four Pawns Attack","Sicilian Defence: Nimzowitsch-Rossolimo Attack","Ruy Lopez: Berlin, Anti-Berlin","Benoni Defence: Modern Variation","Petrov's Defence","Ruy Lopez: Berlin Defence","Pirc Defence: Austrian Attack","Old Indian Defence","Slav Defence","Catalan Opening","Ponziani Opening","Dutch Defence","King's Indian Attack","Sicilian Defence","Gruenfeld Defence","King's Indian Defence: Saemisch Variation","Scotch Game","Dutch Defence: Leningrad Variation","English Opening","Queen's Gambit","King's Knight Opening","Ruy Lopez","Scandinavian Defence","Nimzo-Indian Defence","Caro-Kann: Martian Gambit","Philidor Defence","Caro-Kann: Alien Gambit","Italian Game: Giuoco Piano","Open Game","Queen's Pawn Game","Closed Game","Ruy Lopez: Closed, Zaitsev System","Ruy Lopez: Closed, Karpov-Smyslov","Ruy Lopez: Anti-Marshall 8.a4","Ruy Lopez: Arkhangelsk Defence","Ruy Lopez: Berlin Wall","Ruy Lopez: Anti-Berlin 4.d3","Ruy Lopez: Open Defence, Howell Attack","Ruy Lopez: Schliemann Gambit","Italian Game: Giuoco Piano Mainline","Italian Game: Evans Gambit Accepted","Italian Game: Traxler Counterattack","Petrov's Defence: Modern Steinitz","Petrov's Defence: Stafford Gambit","Vienna Gambit: Mainline","King's Gambit: Kieseritzky","King's Gambit: Bishop's Gambit","Halloween Gambit","Sicilian: Najdorf, 6.Bg5 Mainline","Sicilian: Najdorf, 6.Bc4 Fischer-Sozin","Sicilian: Sveshnikov Variation","Sicilian: Kalashnikov Variation","Sicilian: Taimanov Variation","Sicilian: Kan Variation","Sicilian: Accelerated Dragon, Maroczy","Sicilian: Alapin Variation","Sicilian: Moscow Variation","French Defence: Winawer Mainline","French Defence: Classical Steinitz","French Defence: Tarrasch Closed","French Defence: Advance Milner-Barry","Caro-Kann: Karpov Variation","Caro-Kann: Advance Short System","Caro-Kann: Advance Tal Variation","Caro-Kann: Fantasy Variation","Caro-Kann: Alien Gambit Mainline","Scandinavian: 3...Qa5 Mainline","Scandinavian: 3...Qd6","Alekhine's Defence: Four Pawns Attack","Queen's Gambit Declined: Orthodox","Queen's Gambit Declined: Exchange","Queen's Gambit Declined: Ragozin","Queen's Gambit Declined: Vienna","Slav Defence: Mainline 6.Ne5","Nimzo-Indian: Rubinstein 4.e3","Grunfeld Defence: Exchange Mainline","King's Indian: Saemisch Variation","King's Indian: Fianchetto Variation","London System: Classical","Jobava London System","Englund Gambit","Blackmar-Diemer Gambit","English Opening: Symmetrical Hedge","Reti Opening: King's Indian Attack","Sicilian: Wing Gambit","Sicilian: Sveshnikov Mainline","Sicilian: Najdorf English Attack","Sicilian: Dragon Yugoslav 9.Bc4","Sicilian: Smith-Morra Gambit","Sicilian: Alapin 2.c3 Nf6","Sicilian: Rossolimo 3.Bb5","Sicilian: Moscow 3.Bb5+","Italian: Evans Gambit Accepted","Italian: Fried Liver Attack","Italian: Polerio Defence","Italian: Traxler Counterattack","Italian: Two Knights Ulvestad","Italian: Jerome Gambit","Scotch Gambit: Mainline","Scotch Game: Goering Gambit","Petrov: Stafford Gambit","Petrov: Cochrane Gambit","Bishop's Opening: Urusov Gambit","Four Knights: Halloween Gambit","King's Gambit: Falkbeer Countergambit","Danish Gambit Accepted","Elephant Gambit","Latvian Gambit","French: Winawer Poisoned Pawn","French: Advance Milner-Barry Gambit","French: Wing Gambit","Caro-Kann: Panov Attack","Scandinavian: Icelandic Gambit","Scandinavian: Blackburne-Kloosterboer","Englund Gambit: Mainline","Albin Countergambit","Benko Gambit Accepted","Slav Defence: Marshall Gambit","Semi-Slav: Botvinnik Variation","Catalan Opening: Open","Nimzo-Indian: Samisch 4.a3","Grunfeld: Exchange","King's Indian: Four Pawns Attack","King's Indian: Mar del Plata","Dutch: Leningrad","English: Reversed Sicilian","English: Botvinnik System","Reti Gambit","Bird's Opening: From's Gambit"},
at={["2764148308_878960369"]=1,["3403392197_1982343012"]=1,["3650748328_738008926"]=2,["3932144020_1606704354"]=3,["2988707716_1229347758"]=4,["699869372_1488524140"]=5,["3028676344_570925301"]=6,["2530367402_1489522329"]=7,["3305824193_1084532664"]=8,["1554475048_2246324185"]=9,["383142334_601698190"]=10,["3994686858_969635903"]=11,["1890578094_574057075"]=12,["4247475671_1705917951"]=13,["2995402786_1145986629"]=14,["387477184_1120671648"]=15,["3836169339_2821551887"]=16,["3855865744_2064816128"]=17,["932856144_2311040904"]=18,["3027739608_1100806174"]=19,["2009969739_3922864585"]=14,["2644735585_2659898646"]=20,["143199881_39812741"]=21,["1038618714_3280648907"]=22,["401912385_3055976831"]=23,["1745619183_3408007303"]=24,["614354094_1282719563"]=25,["3726609563_3725824253"]=26,["829313241_2513740035"]=27,["3875496916_1513698390"]=17,["2787087532_3318604745"]=28,["1461824584_935018140"]=29,["719152549_1264145585"]=25,["4138233814_2433260959"]=30,["2329290930_3083445522"]=31,["3894041467_3453498081"]=32,["2540095318_3188208272"]=19,["541556865_3668893162"]=33,["53293052_2089643573"]=34,["1700689324_3600788345"]=35,["2470842476_2017239529"]=32,["1332254654_4000339793"]=36,["1742594032_1482001857"]=37,["583588607_192143540"]=38,["566006635_3387226851"]=2,["414381912_2372098804"]=39,["1643239533_91682675"]=3,["2026131472_2852325139"]=40,["715093648_1307542134"]=41,["294341240_1615508826"]=17,["3142500296_4198939635"]=42,["1037784602_3021967190"]=43,["1966156715_1489506985"]=44,["1508886111_2242555757"]=45,["2263065702_3213670257"]=22,["2692399348_4108559366"]=46,["3058733259_763232015"]=38,["2215285042_331087524"]=47,["295095992_3228891544"]=48,["2657070559_392920461"]=49,["1175355931_1610124957"]=50,["896623973_577042667"]=51,["598085746_3568055398"]=52,["2269257780_2883384150"]=6,["2383859979_3536124176"]=53,["429135993_3388330932"]=54,["699942380_29325486"]=36,["653133675_643930410"]=55,["3897339941_3075329825"]=10,["1228276241_2818094027"]=37,["2606450461_2225817313"]=56,["2326852144_169980203"]=57,["1069975193_229634931"]=58,["3226991920_3251485640"]=21,["467170534_3184752324"]=59,["483037430_2488960028"]=55,["3379606001_915485846"]=60,["2344005878_3903036002"]=26,["862917209_4121887659"]=13,["2027264077_2958551491"]=30,["2103990420_3106313865"]=8,["1373586636_2442499471"]=52,["871595122_3554630604"]=61,["1757585310_1561920198"]=62,["2079474030_1210878113"]=17,["88032469_1494733543"]=30,["4119111957_1952518534"]=6,["3551888371_447844566"]=63,["3465058631_1772283255"]=64,["1163715901_3869118912"]=65,["2806991418_2400029438"]=32,["2029345620_2691293691"]=18,["2456776457_2386585870"]=66,["1775551159_3251180726"]=67,["1103114120_3255877520"]=68,["3666345467_2183750535"]=25,["1083238899_3900326820"]=69,["858057322_1666602654"]=19,["797684098_1858107071"]=70,["3734804503_4267017688"]=71,["1704989525_2660931248"]=24,["884616807_1604857180"]=72,["111936151_1495964904"]=73,["3672114653_2434979568"]=43,["1185956272_2655697043"]=26,["1535189885_2184785354"]=67,["3994705864_427993625"]=74,["629864490_729753805"]=75,["3574630371_2021402549"]=48,["1462840330_616234770"]=54,["2618167085_3768302296"]=2,["2476645128_1594414487"]=70,["1242483029_4154472487"]=76,["503094944_1261694772"]=43,["2602461404_2529015838"]=24,["639183715_1843139065"]=77,["438448434_3700406576"]=5,["3554611104_2001322005"]=78,["2549951040_1678987354"]=7,["1704675504_2636419126"]=46,["4073570227_3796130030"]=3,["398713773_494450870"]=79,["2588251810_984194986"]=80,["3687270841_1828612321"]=81,["1665976543_2965236596"]=14,["3341784484_2264588873"]=23,["2566300772_3275377017"]=12,["2958876865_2766015107"]=82,["1966216710_3383456287"]=6,["901576427_3344541755"]=83,["2661456336_2122783900"]=38,["1954534204_1293586992"]=84,["743622232_3886448276"]=85,["3416599755_2847080821"]=45,["2447209771_3497613431"]=31,["975821802_734524224"]=86,["2139161708_3197753002"]=51,["883380271_184103102"]=17,["3520226754_807863703"]=75,["143234367_2145611048"]=63,["3076108724_2894156131"]=71,["2734241656_114875155"]=5,["1873164116_2161155506"]=83,["527974280_162482764"]=57,["2523200420_723491500"]=87,["891272976_2638615470"]=58,["3641096674_3378848031"]=16,["3297407814_3602657495"]=5,["3573127945_344051813"]=73,["2948717619_481899536"]=88,["3617281393_462444171"]=18,["395942743_3130936558"]=14,["2969427683_1863767315"]=89,["1760342403_625570637"]=73,["3426615939_2174939700"]=90,["3822713847_1212793124"]=91,["1803898132_2261920999"]=92,["3919386614_656259751"]=37,["3948080526_1787668767"]=91,["633951351_3887188308"]=55,["469145827_3585674838"]=93,["2238434329_1643831245"]=30,["3160034655_1271604039"]=94,["1269928575_1178050176"]=15,["4236035497_4260572781"]=26,["2039338638_2832372512"]=35,["1587121158_2352351946"]=57,["3884082111_3578732261"]=32,["4049834942_3784725684"]=95,["1137834240_3804833912"]=66,["2133496676_2240199975"]=96,["3181594810_1110982368"]=57,["3408859915_8557100"]=11,["1455639289_3423785943"]=58,["684420154_3972914460"]=97,["2267961938_3236147296"]=50,["2858601199_2497002864"]=63,["2402235114_1195019315"]=17,["2305462975_3164535553"]=98,["792556611_3072313273"]=99,["3257072904_771082985"]=100,["1295364472_2554548821"]=37,["1296067649_1506142341"]=45,["658790447_612118511"]=40,["221487568_1480210388"]=3,["2559900928_3786091994"]=57,["975412766_1978607406"]=43,["848421164_3627591862"]=101,["631516469_2690218932"]=31,["350661959_3901460960"]=46,["4129886078_789722941"]=101,["940702142_3823206285"]=102,["1165319123_803657300"]=103,["1274245267_2579582467"]=72,["3963488605_2409776439"]=5,["1533653089_3251731635"]=90,["1843800864_3100480321"]=104,["3701143054_3375731523"]=105,["633395710_3776960161"]=30,["1345860765_2212251336"]=17,["2546856114_313470911"]=35,["2844045951_3332570842"]=106,["2901765106_820923863"]=66,["1290021786_4218873201"]=107,["2796262303_1339762579"]=108,["3012321721_3369112292"]=95,["620637535_3420586837"]=55,["3913564067_3099424667"]=51,["444548174_2888391573"]=66,["366563032_3158854649"]=109,["242691836_2662579752"]=58,["3342656789_676557722"]=110,["2783350703_4135182694"]=37,["1244383243_1451000414"]=111,["4187595252_2035262407"]=76,["1452770549_1730644433"]=90,["230252057_3912747428"]=29,["1556166185_981552715"]=84,["1974181536_3381407359"]=101,["1037431278_4276515674"]=112,["2713773920_414943030"]=73,["3076256110_3887918965"]=86,["1175289867_933231277"]=49,["2499421971_3541945599"]=113,["451397213_2813263403"]=78,["336543281_2330303861"]=16,["2941571017_3809699711"]=41,["3859681981_2943201969"]=114,["1696967646_3684597201"]=115,["3627342620_699935831"]=70,["1759584392_3538999536"]=88,["3617797380_2440977701"]=96,["3569344528_1057193358"]=116,["1905183658_3078628663"]=45,["3572465621_1504545215"]=26,["751841937_2059599312"]=9,["824909897_4050088408"]=8,["503612476_1592470749"]=99,["1926630054_3285254023"]=117,["1637868470_549766402"]=55,["3723169625_1007573625"]=55,["2656791352_2495497830"]=51,["1664376627_4070252570"]=104,["3176476189_172411030"]=62,["1055899996_507536894"]=118,["1131725050_3054912687"]=8,["3207812307_1619173095"]=71,["2669409696_3563006871"]=112,["487022551_692408713"]=115,["2366013103_413419270"]=119,["1399617849_1429066908"]=68,["3303043550_2443264723"]=18,["4095454857_3096642540"]=42,["3879053413_354225753"]=15,["1149635856_565034946"]=61,["1912778573_3666381752"]=120,["2396428288_3875564427"]=17,["2440675002_1937444941"]=29,["3567070473_1455064951"]=62,["1930288601_3731204546"]=121,["4069201443_2577989252"]=56,["3388874096_1079186264"]=15,["2981964649_2396004641"]=122,["1355822682_2507208631"]=58,["716171560_651878221"]=25,["2918822772_3916999007"]=101,["1483395251_1307213869"]=20,["1755135029_744787128"]=123,["662831004_373032709"]=55,["2539980411_3269838958"]=23,["428705941_3144738714"]=124,["4197053141_1242901868"]=76,["2471063607_347479184"]=41,["1733487666_1614977624"]=44,["3060797548_1002733586"]=107,["3122719190_1146433851"]=15,["193422607_66594076"]=49,["1842017842_1385781556"]=24,["2960779443_546705028"]=86,["4277888928_3555392071"]=48,["285731677_1642827787"]=30,["209054191_2554492971"]=125,["1856101152_3984312706"]=7,["3890295189_4222476028"]=85,["1451473111_313543547"]=38,["3050623568_3695605375"]=64,["4205310258_2495077682"]=11,["4098917676_2052824470"]=125,["3290647750_448829819"]=69,["401601338_3633330238"]=71,["1124731779_1295465854"]=17,["3427361878_4172894935"]=102,["2065421292_766261439"]=83,["1433062973_2566939915"]=100,["3743654643_3301932781"]=126,["892220082_2625202894"]=58,["1035503799_3110183648"]=127,["2953658622_440603159"]=15,["3446858030_3149551909"]=25,["583855510_1353725705"]=3,["1429071704_3507807451"]=70,["3191430669_720251601"]=58,["2109884936_2766756201"]=128,["2033621088_3982713565"]=51,["1806976197_2260614963"]=129,["992889991_2774822616"]=51,["2097009758_146316229"]=111,["3645436577_613061839"]=50,["1663164618_3089720726"]=33,["195942228_2577854743"]=105,["403256009_4098994625"]=50,["2917439824_3877519575"]=128,["3500085894_1798748097"]=105,["2180683932_2412203240"]=35,["2854234228_1257309059"]=130,["1239839175_2080675624"]=68,["975316267_2926065512"]=12,["1584851663_3871744088"]=40,["1439950506_164689673"]=35,["2596708996_2622929967"]=44,["1639805275_1029219472"]=6,["1988243496_543302923"]=39,["541264184_1843468490"]=131,["4226576505_3381541768"]=36,["3923895959_1935601102"]=74,["3615956343_2970946307"]=29,["415259277_1638898661"]=20,["1460187493_1705119511"]=37,["1928331501_794733307"]=29,["780450297_2395169188"]=132,["680147524_2543008005"]=85,["1975332879_2754315249"]=14,["3018904586_2269763314"]=83,["564414734_3091100876"]=67,["1286362015_489017072"]=92,["871502089_1269970400"]=35,["70539312_1769073289"]=104,["3995699140_83655980"]=32,["4102537171_1824920525"]=16,["2348534932_3209658784"]=9,["1540214859_3646739849"]=96,["4195712532_4012722975"]=84,["2457650856_1603386492"]=92,["2094683841_4132427200"]=130,["74220687_190378193"]=79,["545391177_2041141164"]=58,["239111981_3942727455"]=5,["270270436_2467187447"]=5,["1876490418_1763613301"]=22,["875328328_4074824490"]=78,["3486224055_2109408921"]=5,["576831495_1447332823"]=112,["1567304802_604598833"]=130,["3890732443_2529346961"]=133,["1287370793_1282292534"]=96,["1710787021_3974325773"]=70,["1273882536_336271524"]=6,["4126936459_4259815949"]=20,["1527795581_218564162"]=105,["44550942_2202708348"]=87,["4071442464_780524404"]=81,["2053147514_183509341"]=134,["119033572_3596482886"]=31,["2994619542_662406624"]=13,["2037713137_3573800004"]=100,["357671744_101697628"]=21,["1129085005_1156739983"]=23,["1562704379_2170873398"]=41,["426643220_3373304082"]=50,["4073746784_1669197022"]=132,["2070980779_2732199097"]=37,["3880152175_1941485642"]=13,["3671122500_362291208"]=22,["1748355020_3377060586"]=81,["1089478713_3658705410"]=135,["3193568943_2953286473"]=110,["3679417110_2425919872"]=120,["4122319670_2629596095"]=24,["69410211_2508096360"]=26,["4204028796_2843793441"]=32,["969319238_1483515825"]=93,["4063480439_3838875369"]=63,["2806920557_1570182684"]=136,["3674825903_67310401"]=131,["1215707678_1770130692"]=63,["500872505_617324647"]=21,["1446619803_238395118"]=132,["1566578436_2945949764"]=45,["2636434883_2533973549"]=137,["1574143659_2379805992"]=4,["2438835551_3124607908"]=138,["4274443574_2824923078"]=20,["2219256779_1190203860"]=72,["3039263490_312857089"]=69,["980486394_1990651117"]=87,["3542449381_3951408537"]=58,["2092035159_1717482890"]=24,["1440784683_2038028521"]=21,["2380535508_3907827755"]=81,["4270150132_3284438665"]=112,["404497482_238053888"]=124,["1262051440_2178756235"]=24,["3485341899_2554899864"]=124,["3852145122_1933923345"]=12,["3843921247_2709360132"]=54,["1351362020_1378431100"]=139,["4107142094_2722949941"]=20,["1156536892_1522086120"]=25,["2692940012_3544380611"]=140,["158726636_2135718856"]=18,["3857554377_2215018723"]=82,["948161529_2120592359"]=126,["3304124008_4270709814"]=105,["1606126895_3989913120"]=82,["409474084_1199551250"]=138,["2862662346_3988958582"]=18,["2559175764_90498165"]=69,["1812412823_3984989613"]=4,["2234632388_957074640"]=98,["3082040173_183040929"]=1,["4148568897_1458389014"]=17,["2991531424_2308625789"]=21,["2449118928_2805866304"]=29,["2631003691_2207189633"]=38,["2150742225_1381215172"]=132,["3956548677_2227883659"]=123,["3566848565_1446807450"]=66,["2248670335_1217148891"]=29,["1468498599_1572149390"]=44,["206463857_3290713921"]=48,["1836532583_644340906"]=12,["447811269_1449123153"]=19,["683217186_1496832492"]=31,["1046415114_159064821"]=40,["1775913466_1011230856"]=76,["429284280_2395433928"]=58,["3467307140_3841854073"]=127,["2629064551_3712955691"]=83,["2440902198_3234222219"]=115,["704681465_793419110"]=74,["2503832223_1455385128"]=6,["2062764768_1715938775"]=15,["3970555441_983377222"]=14,["3723997273_1416376647"]=19,["834971824_1049469433"]=18,["619555341_2753829307"]=107,["375256893_3220860768"]=49,["4159187028_2931357061"]=72,["1445147092_858559192"]=96,["1202084005_451240316"]=72,["2873202746_2425624377"]=99,["1822996143_902830513"]=70,["2155531639_3814486589"]=38,["2989010722_1583031364"]=88,["1206275195_1128530607"]=56,["2526021174_1552363197"]=141,["1135372949_288034986"]=9,["4099988748_400848748"]=60,["2319641477_829825948"]=85,["3793231902_627700083"]=23,["2705612914_2215439415"]=28,["1080889045_3612090318"]=131,["3027335381_4128848224"]=69,["320795015_1759548688"]=13,["305035850_1905118169"]=51,["29989093_1752240239"]=55,["1128643821_1876211361"]=104,["297685196_2941263615"]=76,["1973552500_2493473202"]=112,["3075985176_2552881154"]=74,["2469040346_3876042754"]=117,["1833991438_1019216566"]=56,["1139785424_847871370"]=89,["416541380_3571472417"]=53,["3193139259_3671816753"]=2,["1394549097_1366885616"]=50,["2984907375_2270624828"]=52,["1938522340_1903633615"]=33,["1870644467_1809583971"]=42,["1304106476_3486961551"]=24,["1372457208_2331595408"]=70,["276157135_4020280569"]=16,["828103203_166492844"]=82,["294905471_3336186609"]=37,["2459649576_2979617767"]=43,["3754499040_1780077306"]=90,["3072139525_1955372027"]=104,["4250665519_3726788803"]=74,["151945299_4187297521"]=9,["3484712983_2843719244"]=131,["1183571758_2427335353"]=142,["358759224_312956282"]=3,["1757277365_1884283424"]=23,["3998564817_2340888102"]=44,["992211330_3881955947"]=15,["1395020414_3025274762"]=118,["558417065_40038567"]=12,["928399271_3841349942"]=7,["3160560832_700438557"]=96,["3146004789_2834459620"]=117,["3725052926_3363508226"]=26,["1054257739_4218119812"]=118,["1175005835_139927495"]=62,["258346272_378479201"]=120,["3389496034_304287663"]=40,["1671763385_3814257456"]=47,["1850243705_1105868218"]=50,["1775076292_4011363550"]=36,["2254445366_634760981"]=91,["4155089628_3183093637"]=49,["1034014282_2306409406"]=51,["2950282901_2573271184"]=67,["681362784_3055759992"]=106,["692214869_1003580177"]=143,["1208144055_1351814685"]=94,["4071663821_310777913"]=29,["2675115186_54678336"]=99,["4089624643_1033621222"]=54,["2270282629_1527168693"]=34,["2926601992_4038590016"]=49,["759317006_3312820591"]=55,["1033480285_450072212"]=51,["2426559054_2794782939"]=77,["2015817484_488669199"]=7,["3972932762_603153972"]=105,["2198106138_2917262777"]=139,["339517728_2198127788"]=90,["74565217_2869100511"]=41,["183190868_712997620"]=20,["3881353447_399488997"]=87,["958718542_147025912"]=98,["1062117749_2272193637"]=13,["2612573951_562371020"]=91,["3976876427_1079451862"]=24,["3591513296_3280330516"]=140,["3049162126_3303118377"]=40,["268406726_1054943333"]=28,["3846388178_3445499182"]=66,["2658824702_3640582748"]=93,["3633042602_3787878661"]=89,["2993935348_3383478706"]=12,["1585626948_606946769"]=10,["1624765072_1311901586"]=58,["4093009758_1001253200"]=144,["1216026572_2060636973"]=115,["2620108417_3599021564"]=94,["4035854735_793249744"]=114,["2399195524_859011228"]=13,["2595330649_2527541796"]=14,["3693649191_1041188545"]=105,["4056821427_3071460191"]=73,["3522497785_2099809612"]=21,["2565967731_2330510460"]=114,["1468284450_3628258882"]=98,["532884045_735860232"]=9,["110033702_3835735475"]=38,["3573587226_315914027"]=112,["1109319928_1580486904"]=120,["2647592945_4195560649"]=134,["95991721_2063491055"]=145,["1707006974_1726601054"]=129,["490465271_1499714997"]=32,["324169968_4106720406"]=93,["2509064341_2942381466"]=51,["2173679549_2558372897"]=105,["1830413984_1752434310"]=130,["818581760_1069461205"]=12,["3964077131_2499946412"]=60,["657402272_2171755789"]=52,["3082656310_2609926443"]=62,["2398760837_2857871872"]=51,["4159417701_3400451206"]=124,["3028510911_3943197397"]=14,["1775503098_3362618783"]=115,["3510835134_3307553508"]=66,["107530429_4036200258"]=77,["3169368702_3745700365"]=35,["1466138304_802631997"]=15,["1835681309_2425843177"]=31,["2870357585_3042647775"]=135,["2192264654_2303586471"]=37,["163607839_3943777134"]=92,["20524619_3137067603"]=17,["2001272735_2145276802"]=114,["2620292763_744217541"]=20,["1499532465_1712654730"]=28,["1603166620_3825770498"]=86,["1423678724_3357202841"]=140,["3527521931_1988377763"]=77,["2438136124_3756771654"]=74,["3897605644_230259012"]=16,["913916493_3626846197"]=39,["1030152554_3358713903"]=118,["756357554_1245760195"]=101,["2675540883_1316828886"]=111,["17235260_176381932"]=86,["3326638044_3737248549"]=146,["3310629940_964701821"]=43,["944938165_323298231"]=111,["305863001_1393572849"]=17,["3522363818_2298818665"]=6,["1017833421_1782418276"]=17,["3359960609_3852236993"]=144,["1292811863_3259397525"]=5,["491200994_3591943871"]=44,["3800453381_1014648726"]=131,["4289962177_4275267476"]=124,["1103596304_2753542914"]=36,["3407642949_1035310911"]=32,["3498032990_3575250452"]=5,["362470405_2370910728"]=68,["2626441103_3133735697"]=87,["2715942436_1518540790"]=125,["3036428688_1242181271"]=101,["2010576684_2404865301"]=99,["1065637214_282474217"]=144,["2338724392_1279588633"]=18,["2123479537_2086148582"]=18,["2196968238_4064464837"]=39,["2481209156_2509905154"]=46,["958678575_2380145983"]=71,["283498602_3606150750"]=127,["2578890780_1998157830"]=136,["2062149546_2240548900"]=83,["3946182469_4000499915"]=76,["1374334571_2162049912"]=23,["2890014916_3808446921"]=8,["2968987261_3542949953"]=79,["4052243882_2626711220"]=36,["216847963_1389909064"]=123,["3825448048_3274857462"]=135,["4117991882_1847123855"]=98,["3346634692_1168952708"]=9,["2037902673_527198431"]=86,["3063932092_184579768"]=15,["233146950_688887312"]=139,["616797138_2173102414"]=8,["3749278665_3506782825"]=7,["3978868815_3188035263"]=134,["3122950021_3444464015"]=88,["2314530015_2576341992"]=99,["3463251708_3101984005"]=22,["4185907634_2893922774"]=16,["3416669371_2316963523"]=37,["1970125150_2323978205"]=18,["3974347732_3904353560"]=98,["2616678495_1869382657"]=11,["1435122498_1319908435"]=46,["1363325487_3891094572"]=30,["1451612535_1489157090"]=34,["175457415_4267395925"]=47,["145124433_1621751335"]=54,["2518505117_2769549242"]=79,["754231753_2155311311"]=92,["1484207352_1675958796"]=60,["3407487778_1622849341"]=107,["3089341225_2744979402"]=82,["103063503_779849985"]=60,["3494831329_2525664136"]=112,["3777957362_314112762"]=60,["888020167_430336252"]=29,["2645593138_182963977"]=60,["1969593211_123312062"]=60,["3930717995_1613908573"]=25,["1573056238_66777793"]=18,["3786147379_1277199942"]=60,["1883834961_1902336208"]=10,["3819218368_2492422030"]=81,["29304851_1931113453"]=81,["3859852440_2214166137"]=81,["2275966168_2387878113"]=1,["4008476121_1270530866"]=130,["2849442177_1409725362"]=123,["1420576536_1437208287"]=85,["2475359963_1181673107"]=81,["90859912_1127414021"]=66,["112543578_1704222421"]=43,["2904912682_1799775178"]=89,["1691607797_153393363"]=93,["784628789_2299731476"]=141,["2071267133_2848691316"]=141,["2454608873_2136586608"]=141,["1232227621_436946062"]=141,["3923335362_2599308770"]=141,["2002712443_2676602819"]=2,["4090154618_3938366584"]=64,["4005336713_4057767775"]=26,["1694529097_317003277"]=53,["433512081_2190962163"]=64,["2577168909_3446144259"]=74,["895096815_2203995068"]=146,["3783381808_2802869923"]=1,["1635677699_1484159580"]=11,["774596418_446939715"]=11,["4122471243_319777700"]=11,["487093689_1683280038"]=11,["112492875_1160309413"]=28,["2473951778_1158391034"]=11,["2874582321_2179458025"]=135,["2110975179_691536174"]=129,["1064799971_467320694"]=11,["3908083186_2459609845"]=41,["991171421_2525107106"]=36,["3895052597_4042209266"]=11,["3991664920_3420372988"]=15,["3336731680_2778802931"]=11,["1880731633_4178709826"]=34,["2431089428_2403163670"]=114,["2365182911_1732474872"]=85,["844358611_2333948967"]=55,["4055204532_2106026725"]=72,["2751789500_1566564485"]=72,["3670548646_88962760"]=61,["4081727084_91912527"]=132,["1494136184_2074060712"]=5,["849468365_852990721"]=48,["313663670_2185082724"]=6,["1407965621_863033019"]=105,["822517909_1201287679"]=63,["1908041524_2529413850"]=54,["3367526567_1362148561"]=19,["3203287423_2415116671"]=132,["123191798_306624002"]=94,["3531867381_290140920"]=83,["1818278849_403468269"]=128,["695798595_171738667"]=128,["2743642624_1876352484"]=86,["272443279_761209033"]=139,["3578013690_1725082567"]=128,["1100177793_2580135248"]=99,["1825588699_3909741102"]=84,["863903520_3822488269"]=128,["2788410784_242415235"]=139,["2652652298_3655077556"]=47,["3627626225_1091137602"]=128,["3319890744_1163511451"]=128,["921953035_415657474"]=128,["3512493952_3894764438"]=128,["984854229_2722891073"]=128,["2239432578_1424858535"]=128,["3250016815_1436966166"]=128,["3803285521_2781608136"]=128,["3183236751_3671591449"]=129,["2043537254_1628044086"]=128,["2375383694_2052183660"]=128,["3199902970_2929175784"]=117,["1886261278_4292652072"]=41,["3894714434_4189525204"]=20,["4076996796_4038059894"]=23,["4250241880_3421177255"]=88,["3507207036_1793679758"]=35,["684170405_2973331596"]=69,["1839445361_2059306519"]=41,["1446668387_2113321720"]=51,["3124576202_2773111848"]=74,["1501780223_1627953041"]=10,["3659667498_3183838105"]=96,["1677396053_1556384909"]=41,["1187823087_4283932599"]=41,["3327941573_3921639351"]=39,["1707763665_255474281"]=41,["3702691390_1087844740"]=36,["145545145_3643567124"]=95,["4191696673_414285663"]=2,["1239520236_135916130"]=28,["1069108995_3715998159"]=101,["1555007205_572353372"]=43,["1148735369_4238369005"]=136,["574161503_1278119846"]=101,["802211484_3613982397"]=43,["4222167249_148870792"]=101,["2459201359_4040007377"]=79,["2687852778_2301425982"]=93,["3883868024_2526264112"]=13,["2467185101_1036928662"]=115,["1205159039_67152274"]=46,["3749914996_4011028578"]=40,["2878496521_3994216752"]=98,["1114806437_1033908950"]=79,["946249579_2600132462"]=90,["3539309412_1941784104"]=146,["3619907841_3867253360"]=31,["2185108901_1893282144"]=79,["2124711955_460679104"]=74,["580192322_4030478348"]=79,["1585752920_3054902095"]=68,["743104915_2138016847"]=22,["1709501599_4137247780"]=79,["2445046135_3988867454"]=79,["2403389015_1204209490"]=90,["2453864194_2046419891"]=92,["571248627_3450107722"]=92,["4180711743_2834729652"]=92,["3076053683_768834100"]=66,["2783289311_3587239632"]=45,["3908178600_4266637467"]=17,["2449898003_4123173521"]=62,["754434213_1216499796"]=92,["791283199_2637141141"]=92,["37690588_3577310670"]=92,["404739808_3132577697"]=47,["1172326186_3986756776"]=58,["1964044885_1480952"]=147,["3615004527_2000134405"]=47,["1278478905_1662704768"]=93,["438085820_1852213273"]=47,["1998123265_1311004221"]=47,["1395868306_1464007522"]=135,["2857985169_1605106036"]=68,["3511243339_2601105067"]=47,["3347914520_3920333007"]=128,["705133469_1810079175"]=5,["3745384747_3715605222"]=63,["3032047928_2338030487"]=36,["3346092496_1143982549"]=3,["2929767860_3134938719"]=34,["1308617254_2815769883"]=148,["1798871652_1995500958"]=47,["3050714873_304922845"]=47,["4125416197_3188573351"]=33,["4142449900_550717718"]=101,["3522803316_31455247"]=20,["654879078_1990885108"]=47,["1859481616_3660914459"]=121,["3545248910_1844597678"]=47,["1979170348_3296565653"]=5,["2614508322_3405314587"]=7,["3233036191_2394514236"]=73,["784127284_928770073"]=110,["1463094049_1014714665"]=149,["1943064277_725688784"]=73,["2981246598_456338391"]=111,["208917809_2892760379"]=73,["2534915915_2133002676"]=73,["2979695885_3880845072"]=8,["1595631927_1972344073"]=82,["2353742044_1850141812"]=12,["3628248586_1039577515"]=73,["3509552105_184867648"]=123,["26948349_2672853759"]=8,["3006039220_1425586249"]=5,["3549152206_3585642711"]=73,["1701483944_3425584807"]=117,["831156725_2301176783"]=32,["724582655_1188666472"]=6,["3394183571_3788997389"]=80,["3819471505_2359408364"]=18,["4175008197_2529935893"]=140,["1771541017_3779789203"]=150,["364544679_4163258960"]=15,["344067591_4246360166"]=124,["2707210853_455058253"]=18,["3192802877_2259905241"]=10,["3474747761_1736199400"]=18,["1929993211_1454698432"]=18,["976259642_1166815137"]=60,["1742022016_2949497458"]=18,["1953722585_1466163277"]=18,["497230311_1247828008"]=18,["2779623229_420144152"]=18,["3752385590_1105312257"]=136,["2360198844_3140603041"]=18,["1242411345_2027554562"]=127,["1980313626_1363237887"]=144,["834028348_3286648148"]=127,["997571967_395934034"]=12,["2194848374_1713244088"]=127,["513680002_2198860613"]=45,["3883883771_2431085547"]=54,["3450278551_3511240909"]=5,["3301746268_1357301183"]=127,["765992553_3804234299"]=40,["902983120_1969384804"]=127,["688221199_337446893"]=127,["1394326557_3080307825"]=72,["1240410692_945323767"]=51,["3496538441_108493641"]=61,["4023105138_3115508976"]=123,["4126959010_1347107270"]=146,["3177566193_2548455996"]=58,["310608933_585478630"]=107,["567614356_3596386855"]=146,["44770079_3218538267"]=12,["1219195103_4037079911"]=7,["3055990860_1154356155"]=77,["511776032_3095686514"]=82,["4195385794_2940087830"]=55,["208454201_291417516"]=86,["2541321506_2742110412"]=33,["3458372283_314715297"]=146,["3985523577_2580496553"]=64,["1192071924_1597924349"]=93,["206044011_2524364094"]=91,["718340007_2443486101"]=146,["3155543144_2541748900"]=140,["2206587602_590303517"]=140,["1027953749_1849182706"]=136,["2622646778_4240795852"]=115,["3100872002_3859715615"]=26,["3672393948_738444611"]=110,["766131353_756816165"]=136,["2022681872_680565574"]=30,["3144615766_725137428"]=136,["3851725408_1808454540"]=100,["1381260162_4255814928"]=136,["132456586_3715243888"]=136,["3989557579_1807592954"]=61,["955523926_793321017"]=29,["2219611976_3256229722"]=2,["3236670527_418301865"]=120,["1298662782_4114321469"]=130,["342182641_442350060"]=141,["4052570883_642695253"]=151,["4067058913_1614112986"]=100,["4204733846_3683695232"]=2,["4081111820_3439711260"]=31,["454254678_2485837978"]=2,["1319246686_3035785978"]=2,["4231533082_824084935"]=111,["2992768118_2944081152"]=86,["1326181128_2134160797"]=96,["3363523347_2184579199"]=50,["440754158_2258641266"]=63,["2643594770_1448355706"]=50,["4086315888_1798725871"]=2,["2602402796_1197661660"]=47,["2852313722_3639720284"]=2,["1156006670_1012694253"]=40,["3223374257_4224066170"]=62,["3256769947_1007292653"]=39,["2577388192_448236517"]=75,["1145638838_3527430217"]=1,["1476210037_3089989596"]=51,["1114797353_2520595202"]=132,["1620921957_3814773613"]=72,["3646788113_149910622"]=32,["1471783461_475744443"]=132,["3891778260_2819021890"]=132,["2579122226_3341839852"]=61,["1133794451_3922481680"]=82,["1080356597_1795040552"]=132,["1735590322_4025286672"]=53,["794325996_93949118"]=128,["1360642128_1265463289"]=132,["1265187356_3917155625"]=106,["174269263_2941549834"]=133,["4002971333_3377816261"]=31,["2900058552_3714856974"]=132,["2136657366_4209232486"]=87,["3231077370_1472972622"]=87,["2275228523_1056516467"]=80,["3060067276_1219671554"]=5,["2190835262_2265430647"]=87,["3707443522_1169413067"]=85,["2400743078_3679524800"]=8,["3055249648_3148196658"]=90,["3400331039_3198923704"]=71,["225912374_3749957422"]=106,["3001662447_924269957"]=87,["1201802073_3756797853"]=87,["3213322138_1039518240"]=87,["1372849249_4199667053"]=82,["3600930106_1826259993"]=132,["2052716653_4024115751"]=68,["4091159650_1569834729"]=82,["461363196_3515138236"]=82,["1279738864_588983404"]=60,["2812207596_264821661"]=82,["1154575533_1104935407"]=82,["2136331105_1644932701"]=77,["396209659_3866165674"]=82,["3567487838_483077882"]=105,["1433122155_1528714632"]=129,["1061428397_653113957"]=32,["3857108260_3020436389"]=145,["1301892871_3947510363"]=129,["328359903_1432088203"]=129,["4243413684_2697321545"]=16,["3944208132_790405151"]=129,["1532602357_2604741862"]=129,["4212168319_3527364752"]=107,["2226359707_1427272827"]=107,["184170416_3448645494"]=107,["2773368993_3322976140"]=130,["1598770360_3981880598"]=107,["2992338785_1246764666"]=152,["2989003202_2717956234"]=107,["3665983551_624921949"]=60,["523459860_3870100700"]=125,["3143884387_3579058356"]=26,["4204114455_3594124284"]=3,["2944216549_1391499301"]=125,["4196139009_966769903"]=62,["4117855940_2409357712"]=108,["4216999399_3996673556"]=125,["56017672_3183639795"]=41,["458468544_3082350341"]=144,["3051897716_223685463"]=144,["2670881998_2278782715"]=144,["3482069762_392528116"]=95,["2013961936_1371663416"]=144,["3590088536_2080256435"]=55,["1601266952_165396704"]=84,["3474047575_472934074"]=95,["2387056591_3950476176"]=146,["506839131_1642109892"]=81,["3812999454_933476621"]=73,["3723474260_1138834998"]=5,["4147063749_1487396654"]=98,["2742259396_2278004145"]=123,["3961954181_3306302894"]=123,["1182750596_1031780771"]=14,["1221921740_3694337114"]=123,["2102935351_761442152"]=86,["3667309897_2345531798"]=26,["1738440059_2920834307"]=84,["458244417_2088073053"]=128,["3690650674_2414304652"]=88,["3501828515_1413142469"]=106,["1275927401_57268217"]=61,["3637726404_2553878593"]=123,["1071210868_1829435759"]=111,["122113109_931069267"]=153,["1310095115_2652748144"]=125,["2981066475_2973045522"]=90,["2182141101_2283939087"]=132,["1087840031_3315695141"]=127,["2562684592_3141598468"]=114,["4180282472_2890749787"]=54,["4010613364_3291756277"]=25,["1465736246_1739041083"]=114,["1624204788_38132300"]=21,["2149478214_4079468061"]=111,["100718895_3112419357"]=59,["1109504973_4284290497"]=38,["304217470_2622184601"]=21,["2841314300_3988261550"]=114,["2321406402_500543344"]=114,["1550439632_3096384137"]=71,["1241572103_2590322391"]=25,["3979241461_466236605"]=45,["1069116878_1377058062"]=112,["1046511901_3861246396"]=25,["3140635916_2699377893"]=13,["1125062325_2598710649"]=25,["3041000884_3557826863"]=35,["3645375399_4272777241"]=25,["4199471513_247516615"]=25,["1000364641_761274615"]=69,["905345788_2946069160"]=69,["3945197515_3979149348"]=69,["3467971788_2327564314"]=88,["1181171913_1639500086"]=69,["154292616_594374953"]=69,["3681011734_1858485668"]=69,["709024495_1392463456"]=33,["3655137462_2676580787"]=86,["572682902_3797946734"]=130,["4111456717_3371803670"]=21,["3814587453_3348379728"]=112,["2194757159_2863245197"]=35,["3140487766_4113070603"]=36,["1428496120_699847973"]=77,["1344725091_158468278"]=3,["3598867753_968967418"]=12,["408951392_2125392182"]=103,["3240221053_3150875450"]=77,["432940448_1915955389"]=70,["1112083236_110816498"]=37,["211927282_2739719949"]=124,["1235296344_3639133997"]=36,["2562481263_1963395863"]=34,["1429548765_3979355114"]=43,["3026852069_430876830"]=138,["954083771_1087364783"]=105,["956609982_1507290759"]=27,["785817419_1523563348"]=68,["3721559118_3643103491"]=76,["2576509914_1237415022"]=24,["2814342636_1767439565"]=22,["3801378345_2239646113"]=19,["285200787_3010812501"]=16,["284612_3580806650"]=115,["2366317732_3664108811"]=136,["3860239931_2934728243"]=46,["2829598037_1331400788"]=99,["3968556473_1622932167"]=36,["3550363213_2661619878"]=88,["2696785850_3155576575"]=38,["1475452149_3918452354"]=23,["4273297221_3756421131"]=23,["1900672880_3143484611"]=139,["3153639719_928900713"]=144,["1211956023_1007969242"]=7,["602720591_3798725005"]=33,["315203836_4228923767"]=83,["877776391_3216257327"]=77,["2314926237_198135497"]=4,["686959774_3243941870"]=34,["2913902687_1292561709"]=76,["2978046944_576229086"]=40,["3507801193_1537264773"]=89,["1650065155_3935275583"]=34,["1113861170_1000601507"]=76,["1340480131_443656152"]=47,["946793377_1179491500"]=96,["279411681_79668620"]=100,["1532195559_2499708000"]=40,["3747879831_3737937436"]=36,["850227188_1965534205"]=62,["1339111265_1318673439"]=43,["2303432798_2990836414"]=68,["3611732854_1193616930"]=81,["3296285858_859904340"]=36,["4228528192_3679378913"]=80,["792343880_1542664609"]=10,["431187184_3498480294"]=15,["4113325363_2949270710"]=15,["2650176742_523775923"]=68,["3767632911_3524365543"]=120,["2255065465_1016823834"]=45,["4247156111_1097204932"]=130,["4051291445_3544064538"]=10,["2784916707_119933714"]=31,["185374467_2759574869"]=91,["3232205192_54835491"]=49,["3099755022_4175822767"]=154,["1910477918_3923159924"]=4,["1617645703_1158480634"]=8,["1513439615_2973881906"]=20,["3731243133_3679748713"]=1,["3282398547_2951246036"]=29,["3321264477_1365662291"]=135,["2974322125_3202272021"]=86,["1246688546_162862519"]=54,["2125681089_2246314756"]=52,["3339306365_191188846"]=86,["2581734611_1920821135"]=7,["3789190978_1233025979"]=95,["3020964153_986766178"]=56,["920245209_2566669448"]=106,["4233451261_2278648504"]=117,["3046829892_3862000861"]=35,["2972567099_884931342"]=65,["2524104254_404311524"]=106,["3887119540_4109291591"]=1,["1984219235_106112807"]=7,["2769956807_4239739254"]=154,["1029160460_2556244903"]=120,["2741868233_656637043"]=133,["1810154583_2661671392"]=12,["2651771528_3483493447"]=89,["3716586680_3424841136"]=100,["3869488016_2330887416"]=38,["3739816813_1813866703"]=36,["1239438875_658630346"]=43,["3717580394_3461229574"]=46,["375104569_961159095"]=5,["1100199038_3566309872"]=21,["1230444601_3764244273"]=51,["2430790191_2034955132"]=92,["4207699456_3079142854"]=91,["3686452177_3671456913"]=83,["3733701284_2101160107"]=71,["1765356283_2745752648"]=78,["1860498650_4286992453"]=8,["2581526084_2782719023"]=20,["4083053439_2600481031"]=46,["268384903_4250563792"]=16,["5216624_2673735872"]=14,["1559110500_2296318853"]=10,["2236580305_3687249419"]=35,["870645014_613092757"]=24,["3133627200_1681981815"]=31,["623003121_3725997279"]=60,["1593660117_1616287814"]=3,["1946987315_3426601798"]=115,["3700683218_4153798726"]=126,["3256316474_2790565458"]=63,["3505052705_3870919510"]=42,["78166872_1807082905"]=132,["1192713741_906208422"]=75,["3315019514_692561182"]=55,["663702842_186986478"]=62,["294069211_1249582469"]=55,["2066662103_3455721165"]=15,["969524470_733450237"]=1,["2714817295_3449599031"]=14,["4252540444_970342753"]=123,["1292006006_1792723408"]=81,["1247241678_2066751897"]=124,["3272516175_4289623148"]=155,["1145819791_4250901954"]=98,["1313793463_3455178155"]=10,["1884498340_3113468407"]=3,["3663598249_426568492"]=95,["147030677_1790100861"]=1,["559415538_160193137"]=112,["35358596_797761745"]=9,["1985265600_3560254934"]=120,["1936149339_3682643453"]=136,["234674560_1331613222"]=151,["700613239_1208453265"]=22,["3952850853_813988690"]=9,["105141203_200330316"]=68,["34962688_454054042"]=45,["2193840233_3490684238"]=112,["96079845_3432461574"]=30,["1338499364_3481543285"]=105,["435507077_2964539239"]=68,["86048718_1107257058"]=124,["3742101464_4243024544"]=91,["3612368963_2958413839"]=93,["2332031365_3424849698"]=56,["3757723841_698711088"]=100,["2626732660_522060667"]=113,["1504679526_3338893623"]=74,["1769754667_2354148215"]=70,["2292380561_214411225"]=156,["88959406_2808565714"]=90,["2437584544_2956991119"]=19,["1582725445_3198987962"]=45,["1409963297_3412145334"]=68,["4204112642_2974569464"]=110,["1185736125_2575187632"]=40,["4206081191_147145780"]=1,["896867128_1415075345"]=9,["338282614_2311373381"]=14,["3971416567_2645889491"]=21,["155640253_2069121957"]=89,["2460131608_381258072"]=74,["4243181012_1865859293"]=112,["2813543517_673774561"]=105,["609295304_3794473948"]=72,["2603047195_1887707705"]=42,["2768315969_3101790725"]=29,["3801375238_3024500972"]=19,["4277234279_2751567001"]=74,["3822994154_1541534283"]=41,["373240587_4221259684"]=74,["2130741743_2845212881"]=14,["4099436182_3369113651"]=79,["1676363499_1844596080"]=10,["527826371_3111418117"]=10,["3111680121_2023189250"]=28,["144136935_2595400514"]=60,["1234686399_3350029711"]=33,["3938893674_2555895327"]=118,["2096787065_396331651"]=156,["3212911541_3842901902"]=19,["2209113481_3971285735"]=101,["809350479_1410782885"]=45,["2106541127_905590340"]=36,["4167153419_513194283"]=45,["1776485553_668017003"]=25,["2862797872_4105250914"]=57,["4078294773_1889603600"]=42,["1971121223_4135288733"]=2,["1548780009_3252517951"]=17,["1004209810_975440342"]=15,["993775059_313532147"]=88,["473367599_1793184950"]=76,["1606145329_2258702431"]=71,["4121470780_3366298875"]=105,["888824889_2010282215"]=33,["286663424_2076147419"]=40,["2567495910_664285164"]=56,["6143341_1241027637"]=79,["3269895394_3643216959"]=63,["4051618851_934130590"]=33,["786765878_831538727"]=91,["2593661039_1277455237"]=119,["4041928164_126964399"]=8,["3263629582_1467859837"]=1,["799003729_2007385531"]=81,["2256829486_691449198"]=20,["1085654949_4032981797"]=51,["976791583_3360731074"]=18,["790097662_2344662234"]=120,["2663769224_1758085602"]=51,["1126258943_1877938400"]=30,["3629946841_508937162"]=125,["2107264323_2994002970"]=98,["2057482861_2970584922"]=51,["1718749527_3427247515"]=86,["4063276119_285069002"]=85,["2330578696_3524937484"]=33,["58663204_203522985"]=125,["4029838829_1870585834"]=7,["200279980_1807075310"]=58,["1666382354_3187943258"]=129,["142628158_1188368781"]=46,["497917996_2628185080"]=84,["2706739825_1886176380"]=2,["657862284_3189514271"]=80,["1064495700_624112200"]=63,["300638621_3334934865"]=50,["1668325625_2593706638"]=24,["1974995372_3845901994"]=135,["564499991_4286630692"]=24,["528115641_572563871"]=24,["2759753099_304752108"]=66,["1653262914_1133536195"]=7,["1198156025_1155331491"]=8,["2309822188_1163979220"]=28,["3710385765_2139270416"]=9,["1745963374_1722390512"]=40,["2571205448_1932274652"]=130,["756423767_1024321593"]=76,["298549229_3102408246"]=40,["3432989348_3182545121"]=72,["429083811_1894088864"]=61,["2333482627_1343031008"]=61,["1377800422_2690849799"]=42,["2144763308_3155629629"]=48,["4127377066_1949166049"]=68,["2340709024_4259072072"]=100,["2182288981_4225827097"]=51,["1705872416_1360339124"]=87,["185587584_3456778399"]=16,["2555780374_627764588"]=99,["3586718666_2626292946"]=54,["1134686984_3319361768"]=31,["978157378_554420112"]=150,["1242308220_4055673149"]=114,["3075762101_1341757156"]=37,["3767937812_2606990382"]=17,["627514062_32080881"]=118,["4036197894_1965933647"]=5,["1551671855_3474841683"]=53,["1055094146_1513138379"]=54,["2819080798_1506370936"]=95,["56863612_3079544634"]=40,["937510885_4238402827"]=53,["2356425994_1350270048"]=19,["2641848704_2024629699"]=112,["3631386114_3219378619"]=15,["4042265990_3126147174"]=134,["24409299_1914976164"]=8,["3253743854_979365912"]=157,["2716751640_178336094"]=123,["2259640661_976975607"]=2,["2647321679_3358515630"]=16,["1029673597_756738901"]=50,["2841363830_4015578124"]=14,["1061994160_3150427485"]=34,["2426159363_255428349"]=12,["467860929_3473212012"]=41,["864937582_1733056526"]=45,["3353871370_709742718"]=33,["3955174653_3392271949"]=64,["432718478_1929341475"]=106,["4161817567_3692150314"]=9,["3945619499_2720814175"]=10,["1609710726_339535447"]=74,["618738763_1331886751"]=4,["338740368_2566560481"]=62,["626746928_2050301246"]=71,["1129976461_545125128"]=10,["2524602273_1816935846"]=35,["3322320010_2255226593"]=15,["3372051865_3431045374"]=1,["1677007655_3533895311"]=114,["3571370753_3127072286"]=84,["1621277435_3360022949"]=158,["91761008_177406523"]=47,["2051461298_2856899546"]=84,["2636086311_569313322"]=37,["1799820382_2958985144"]=131,["19672284_306855527"]=42,["4151855764_997983649"]=6,["3332323115_791848406"]=18,["3397653860_1295949680"]=29,["289373728_563817213"]=43,["942729837_2329297587"]=115,["3017212543_545373651"]=6,["3354832777_1391941578"]=61,["4110532373_2660020964"]=38,["1107997820_2216884734"]=29,["199357964_2435710748"]=137,["3389879283_3927382154"]=62,["1727483426_1767538395"]=7,["3669853662_717777789"]=91,["2632282461_1796722554"]=23,["2401281125_3995434963"]=70,["1529265363_456117037"]=70,["1242876155_2993942206"]=70,["3885892611_3302000140"]=156,["3860550743_514830847"]=26,["1167396673_1809248927"]=159,["3814039088_1122335065"]=160,["4270666745_1186320256"]=160,["1337290940_3589443021"]=160,["2492032624_2963304499"]=160,["4250604896_1629227515"]=160,["2445266696_1669439431"]=161,["2355585729_1741760798"]=161,["1029644676_4103498579"]=161,["3865261896_2445579949"]=161,["2410759256_1081667429"]=161,["1864936740_722344994"]=29,["4092087687_2973943243"]=29,["547047233_1176185976"]=29,["3835039554_2327175773"]=29,["3348157820_2060994435"]=29,["2704580206_1842455890"]=29,["342109042_2957925655"]=162,["572600993_2329347067"]=162,["1567124565_1287544996"]=162,["2996823418_2283851298"]=162,["2023969931_1416990674"]=163,["3051517096_2509646707"]=163,["2208787835_2937025951"]=163,["4243469199_1768298176"]=163,["1577413727_2186299032"]=163,["2052659518_1990215073"]=164,["1056330197_1834876371"]=164,["4137809876_3275320537"]=164,["3530770467_3583624856"]=164,["4219412468_146007348"]=165,["634633290_419461511"]=165,["1221716361_3388906585"]=166,["553884313_407037329"]=166,["4198468693_2098206831"]=166,["154004582_546287862"]=166,["2281764458_1332894860"]=166,["832194694_1776037027"]=167,["2815103327_2045961807"]=167,["1764539702_801786899"]=167,["2643353758_1647084112"]=167,["2507824728_144118016"]=168,["2649835553_710113595"]=168,["693361504_365018527"]=168,["3278523164_3409464600"]=168,["2870314464_1855491764"]=168,["3057960874_4169371314"]=168,["2040982828_610589325"]=168,["1553029270_2281163191"]=168,["1100107909_2078039492"]=168,["3017959095_430693517"]=168,["2564250359_45737299"]=124,["1821361951_434227209"]=124,["1681744208_3405229627"]=124,["1184506037_1394392979"]=124,["2644915833_911098477"]=124,["864943867_101302930"]=169,["2268032442_966460982"]=169,["2719537152_2584220940"]=169,["3887577837_229130648"]=170,["105586833_696190493"]=170,["2323775814_2684233331"]=170,["1951493075_2085605254"]=170,["3810089190_3367657572"]=170,["1138201028_2349231955"]=170,["2279266759_1084793206"]=170,["3199548160_594791082"]=171,["704448565_2542167368"]=171,["4145259688_4082780171"]=171,["3525579026_1355373361"]=171,["2066392212_3636353608"]=171,["3682709875_1482380068"]=171,["927950206_2818169166"]=171,["594339323_1168676946"]=171,["3301138800_3041629638"]=171,["13511027_2045074403"]=171,["1161179662_3984704789"]=172,["2345770599_3149492041"]=172,["2985159157_2528820252"]=172,["3466901249_1356062531"]=172,["1817176273_3152383771"]=172,["2772206588_2636133117"]=172,["904819642_2293268662"]=172,["1053106507_3345845149"]=173,["589139074_3275570500"]=173,["3374587134_499436995"]=173,["2029848087_3754871560"]=174,["2534051640_458253710"]=174,["4211820606_3549750840"]=174,["1816361739_1734429146"]=174,["3976156124_3592340318"]=175,["413650484_3443977732"]=175,["3431903234_1263621605"]=175,["2212208963_159706618"]=175,["354327180_262163659"]=175,["3238959021_1822225488"]=175,["648090406_2625632708"]=175,["3585307413_3252703581"]=175,["2002578930_3065628899"]=139,["1787052091_3001646650"]=139,["4258034446_102552024"]=139,["2747753430_3087861000"]=139,["2408611363_2329911081"]=139,["647941029_44605008"]=139,["2194866109_2038633679"]=139,["2434747448_1805025012"]=176,["1472493216_4212350760"]=176,["1243405161_4282640881"]=176,["3173157010_1780969418"]=176,["3197295539_1501421921"]=176,["1254770267_1109773371"]=176,["3050101589_4201376966"]=177,["2468785077_2354395965"]=177,["2544865895_3649786454"]=177,["2882319794_2452065007"]=177,["3922696310_1122760662"]=177,["4223586860_512956657"]=178,["3581241145_1272776176"]=178,["3386380386_2974975112"]=178,["4178411255_2359625310"]=178,["513997436_2084965322"]=178,["2003863916_2918871554"]=178,["66874732_1147462340"]=179,["1781407356_2514000652"]=179,["2319444481_2558641790"]=179,["2648042012_844705975"]=179,["2627295648_1108167862"]=180,["1509700944_899483035"]=180,["3054222463_4043549469"]=180,["3194050840_1023435929"]=180,["3618843144_3971751249"]=180,["60445758_1789634224"]=180,["1346419045_2867552435"]=180,["1728774150_3866342371"]=180,["3684943155_3283837585"]=181,["805001435_3638775755"]=181,["3361004624_671105631"]=181,["1695051946_146645412"]=182,["1835177421_3300814368"]=182,["699318368_3321212561"]=182,["3445368918_1116685277"]=183,["427120224_3298359356"]=183,["4135771983_415418"]=183,["1072804962_650373980"]=183,["601348270_3230461231"]=183,["3320701044_1166593061"]=183,["1036553399_2811308440"]=183,["1263461770_1744969941"]=184,["2881905768_2384572013"]=184,["3077247795_1957572373"]=184,["4178782290_524152222"]=185,["223065530_73777348"]=185,["3647130508_2188540709"]=185,["2520242893_3232219962"]=185,["1905811014_809815726"]=185,["2472798847_732155977"]=19,["875579094_2713291971"]=19,["3550462557_1364885847"]=19,["2152017670_2434418516"]=19,["3013527919_1020304118"]=19,["2708541137_2512829956"]=186,["2141168204_4045050695"]=186,["489583011_2958392814"]=187,["1596808295_1620639959"]=187,["1247972505_1707445569"]=187,["606224269_430334692"]=187,["3001484354_528663509"]=187,["4256306435_1566014410"]=187,["445310749_2336612617"]=187,["88004340_602347908"]=187,["3991648768_3486850549"]=187,["2341692548_124876709"]=188,["2526047383_4217037782"]=188,["1083735773_2805782268"]=188,["3596436754_2702735309"]=188,["2567459923_3821916114"]=188,["3909082154_2083006327"]=188,["2167377172_1630248722"]=188,["3962295465_1097417014"]=188,["558885754_1480091690"]=188,["3336597489_2832950718"]=188,["2963724004_624302329"]=189,["2937251597_2375344244"]=189,["464548940_2986747088"]=189,["2059707571_604291290"]=189,["2641043512_3571961166"]=189,["3978363388_1858210067"]=189,["2232654362_1011124082"]=189,["3379955916_94245787"]=189,["20451727_1647833451"]=190,["4116745319_2037374001"]=190,["1958574571_2878271819"]=190,["1871494383_4197792775"]=190,["4108899989_695873672"]=190,["3304695143_4210201837"]=190,["1195520746_586235589"]=191,["1492517635_2320746056"]=191,["2955112439_1717682745"]=191,["3318859400_1561835784"]=191,["400694286_3625791967"]=192,["2268130376_3448603540"]=192,["2405042479_26102800"]=192,["2710682682_1421889809"]=192,["1975042572_3537365744"]=192,["4877171_3919679937"]=192,["3282769949_3048595817"]=192,["3472381870_1169375400"]=193,["2481788445_352026570"]=193,["860226554_2485024422"]=193,["3572074353_1694333746"]=193,["679452469_2830306777"]=194,["112470560_4261220568"]=194,["3629811389_2569092507"]=194,["424406892_4033739487"]=153,["2957651345_1257675469"]=153,["646911582_1288846332"]=153,["2617136872_1967960409"]=153,["2714502873_66190354"]=195,["4242098026_1387905904"]=195,["3524457087_133684849"]=195,["649868141_3135873957"]=196,["996449956_3199800700"]=196,["3476816716_2783000614"]=196,["1509505155_2747635991"]=196,["170120664_1669685012"]=196,["690294758_2481519306"]=196,["2882552609_3576851867"]=196,["3887327057_4033402205"]=135,["3267758712_1923644476"]=197,["575572890_2492199556"]=197,["922835812_2446819090"]=197,["3239928587_3271197461"]=197,["2370282270_1571794444"]=197,["3256005215_528094739"]=197,["1473470323_3147369677"]=198,["3747663551_274657636"]=198,["2575225493_648426339"]=198,["1200651784_1115299360"]=198,["1299761699_3551299485"]=198,["1940324157_610282173"]=198,["2483459639_2664103863"]=198,["2868750334_3729749791"]=199,["384339316_4018656311"]=199,["653917830_1007644754"]=199,["1679166593_357152258"]=199,["405828061_3614474712"]=199,["4162946464_3660176554"]=199,["3256182764_3019031448"]=199,["1612170695_2369936272"]=199,["3897699656_311692565"]=199,["4126237948_4106191147"]=200,["27916564_4024937585"]=200,["3581970210_1777342352"]=200,["26249731_181186315"]=200,["1062173613_3614229936"]=200,["3913771495_2332749978"]=200,["2922810682_2377100466"]=200,["3935946193_2521961664"]=200,["3430135089_3765224251"]=200,["2721252901_2618240158"]=200,["3748147977_4163276333"]=201,["2329495553_3640525901"]=201,["1590248736_3150101718"]=201,["431530493_3177701630"]=201,["2012746473_3238268763"]=201,["185223655_82286460"]=201,["348026894_2890231793"]=201,["4234876154_1081568128"]=201,["1814237114_3076350800"]=37,["594943739_4119386959"]=37,["1710049761_1458634409"]=37,["2052683784_4266788388"]=37,["4168054778_3298274034"]=202,["3601122031_2446964723"]=202,["1358322629_3931665986"]=202,["2229688036_2305085145"]=202,["3512151532_2847687865"]=202,["310419471_3601410735"]=54,["2219154368_3498937246"]=54,["3986155728_20050518"]=54,["171469915_4057137090"]=54,["327085971_521269877"]=203,["765516429_3906821973"]=203,["17830957_1898121479"]=204,["3618536087_124668873"]=204,["517804474_564917807"]=204,["671228098_4015034159"]=205,["1847344360_3651685672"]=205,["2314626779_3767119341"]=206,["1711402996_605487979"]=206,["3270671293_1026962079"]=206,["1650028122_3184737267"]=206,["570454344_2835713244"]=101,["816588793_1043916752"]=101,["3996147867_2790080714"]=207,["3237729678_4077084107"]=207,["2096037636_3268148963"]=207,["356429370_3754444422"]=207,["110689123_661021881"]=207,["3067513746_2470178880"]=207,["1748510479_4159167747"]=207,["108565531_2340696742"]=207,["2635923041_1489714729"]=207,["3528060704_438208054"]=207,["2900108642_645814810"]=208,["3265042038_1511896511"]=208,["2122956028_1809127063"]=208,["760435111_2878722196"]=208,["1079445530_2346127024"]=208,["251795803_3372398255"]=208,["2579964564_3475380126"]=208,["3071055745_2590509727"]=208,["1372310523_1042500481"]=209,["513727162_2096559006"]=209,["2287722869_2060604079"]=209,["2599925700_3991878051"]=209,["1406107193_1023936413"]=209,["704981565_1729855004"]=209,["394325937_1152359370"]=209,["2267111694_3407766862"]=209,["270824521_1259239679"]=210,["129641097_529421436"]=210,["3549648063_2577002397"]=210,["667666775_2193736391"]=210,["2711179389_4181721974"]=210,["1597546177_3505622673"]=210,["1692371372_681715833"]=210,["1422850654_4213869596"]=210,["2463936718_2624268076"]=41,["1054784527_3266985120"]=41,["2391854334_1994893401"]=41,["711153847_1875286445"]=41,["43078060_1010596414"]=41,["4141904554_3994849520"]=41,["3833653141_4130688556"]=211,["3663664699_731194519"]=211,["674177033_1239590366"]=211,["2217553096_389267026"]=211,["2925840709_3737267843"]=211,["2602526533_2299030398"]=212,["2091967438_2045470442"]=212,["358781150_2824281890"]=212,["1781255722_1849588861"]=212,["2570694169_866243812"]=212,["1107671253_1458776346"]=212,["742722497_714131135"]=212,["2046062793_172510431"]=212,["3725939394_4259853412"]=213,["3770407000_3986826624"]=213,["2533003496_1478074875"]=213,["3016566098_4220170945"]=213,["2932747585_128001714"]=213,["1337765841_2459614386"]=213,["2672482037_1997968351"]=217,["3261044550_643738813"]=217,["2441443869_3860753086"]=217,["1982529174_385705770"]=217,["2581428153_3529755052"]=217,["1301261567_3121745431"]=219,["3047866428_1477176234"]=219,["785295942_2336548645"]=219,["3667277742_2417805951"]=219,["2623574674_1214260459"]=219,["1869804193_369069170"]=219,["1923768168_296696491"]=219,["3269931653_2991037214"]=220,["1304245761_2228294751"]=225,["1117163341_4237539506"]=226,["2378937969_2612565395"]=226,["616891383_332371178"]=226,["1772737993_822826081"]=227,["2522336170_2339715931"]=228,["1478466867_3700208911"]=228,["84597888_2378467949"]=228,["2189452787_1240866668"]=228,["151992328_801615599"]=228,["1969570172_1948210425"]=231,["2112771845_1457208514"]=231,["3945491658_1358929395"]=231,["2086887423_3825873425"]=231,["448696375_3753548043"]=231,["1912782491_2682798611"]=235,["1862383240_1673778784"]=235,["114419638_2126540293"]=235,["3021105928_3608273297"]=236,["488431246_1600577768"]=236,["1786371623_1713359321"]=236,["2428887776_3215417644"]=239,["3052558170_473199126"]=239,["3057779835_795802813"]=239,["3624056687_1393365784"]=239,["1083980419_1045108165"]=239,["1397576933_3286272429"]=192,["1277868080_2126119270"]=192,["3520728590_2473281123"]=192,["3972901148_1680783499"]=241,["3255180297_828417418"]=241,["242536447_1726473082"]=241,["909859785_4111005800"]=241,["1980166953_2752734232"]=242,["2308564527_517459105"]=243,["2757024483_3726379399"]=101,["113214771_891967967"]=101,["3131748281_81984247"]=101,["2764355314_1900482591"]=244,["2090244902_1370724159"]=244,["1005479436_316419835"]=244,["2905300419_351834058"]=244,["3799927938_1445803989"]=244,["1189179102_208270115"]=200,["38676021_395594577"]=200,["3754461242_389694717"]=246,["4043521327_1114921468"]=246,["2763146791_1655493532"]=246,["3006011623_908918559"]=246,["301428693_2109442995"]=246,["3320275700_512176936"]=246,["2912463880_3139956868"]=246,["3897852478_2054994135"]=207,["4203454559_1585505535"]=250,["2496336715_585304922"]=250,["1628132719_2138089276"]=255,["2398936128_3152939450"]=255,["1293791022_3891951890"]=255,["3423258635_880259918"]=256,["1881137793_96407654"]=256,["2165218072_534509550"]=257,["3444857613_2156845815"]=257,["581161506_1141929073"]=257,["393721981_4017447009"]=257,["370309390_2134976375"]=257,["1026042905_768154060"]=60,["1289725024_2989289833"]=60},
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
local function pickBookMove(rootMoves, styleNameIn, alienAlways, gambitsAnyStyle, gameSeed)
	local entry = BOOK[h1 .. "_" .. h2]
	if not entry then
		return nil
	end
	local legal = {}
	for _, m in ipairs(rootMoves) do
		legal[moveToUci(m)] = m
	end
	local st = STYLE_PARAMS[styleNameIn] or STYLE_PARAMS.Normal
	local cands = {}
	local bestScore = -100
	local opportunity, oppWeight = nil, -1
	for _, e in ipairs(entry) do
		local m = legal[e[1]]
		if m then
			local tags = tagSet(e[3])
			local sc = e[2] * 2
			if tags[st.arch] then sc = sc + 3 end
			if tags[styleNameIn] then sc = sc + 5 end
			if styleNameIn == "Alien" and tags.Alien then sc = sc + 8 end
			if tags.Alien and alienAlways then
				sc = sc + ((styleNameIn == "Alien" or styleNameIn == "Tal" or styleNameIn == "Morphy" or styleNameIn == "Aggressive") and 14 or 0)
			end
			if tags.G then
				if gambitsAnyStyle then
					sc = sc + (st.gambit >= 120 and 8 or (styleNameIn == "Normal" and 2 or 4))
				else
					if st.gambit < 60 then sc = sc - 5 elseif st.gambit >= 120 then sc = sc + 4 end
				end
				if e[4] and e[4] ~= "" and e[2] > oppWeight then
					opportunity, oppWeight = { uci = e[1], name = e[4] }, e[2]
				elseif (not opportunity) and tags.Alien then
					opportunity, oppWeight = { uci = e[1], name = "Alien / Sharp Gambit" }, e[2]
				end
			end
			if sc < 2 then sc = 2 end
			if sc > bestScore then bestScore = sc end
			cands[#cands + 1] = { m = m, sc = sc, gambit = tags.G == true, uci = e[1], alien = tags.Alien == true }
		end
	end
	if #cands == 0 then
		return nil
	end
	local chosen = cands[1]
	if #cands > 1 then
		local cutoff = math.max(8, floor(bestScore * 0.30))
		local pool, totalW = {}, 0
		for _, c in ipairs(cands) do
			if c.sc >= cutoff then
				local w = floor((c.sc * c.sc) / 8) + 1
				totalW = totalW + w
				pool[#pool + 1] = { c = c, w = w }
			end
		end
		if totalW > 0 and #pool > 1 then
			local gs = (gameSeed ~= nil) and abs(floor(gameSeed)) or T.sessionSalt
			local seed = bxor(bxor(gs, h1), h2)
			seed = bxor(seed, 0x9E3779B9)
			seed = (seed * 1664525 + 1013904223) % 4294967296
			seed = (seed * 1664525 + 1013904223) % 4294967296
			local roll = (seed // 65536) % totalW
			local acc = 0
			for _, p in ipairs(pool) do
				acc = acc + p.w
				if roll < acc then
					chosen = p.c
					break
				end
			end
		elseif #pool == 1 then
			chosen = pool[1].c
		end
	end
	return chosen.m, chosen.gambit, opportunity, chosen.uci, chosen.alien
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
-- T.rootInCheck lives in T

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
		if makeMove(m, T.rootInCheck) then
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
	makeMove(m, T.rootInCheck)
	MOVEAT[0] = m
	PIECEAT[0] = board[(m // 128) % 128]
end

-- single-line search of the given entries inside (alpha, beta); nil when aborted
local function rootWindow(entries, depth, alpha, beta)
	local bestEntry, bestScore, bestPV = nil, -INF, nil
	local a = alpha
	for idx = 1, #entries do
		checkLimits()
		if stopFlag then return nil end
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
		checkLimits()
		if stopFlag then return nil end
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
		checkLimits()
		if stopFlag then return false end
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
	T.yieldEvery = opts.yieldEvery or 0.014
	T.yieldMin = opts.yieldMin or 0.010
	T.yieldMax = opts.yieldMax or 0.022
	rootSide = side

	T.rootInCheck = inCheck()
	result.inCheck = T.rootInCheck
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
	local bookMove, bookGambit, bookUci, bookAlien = nil, false, nil, false
	do
		local id = BOOKNAMES.at[h1 .. "_" .. h2]
		if id then
			result.opening = BOOKNAMES.list[id]
		end
	end
	if opts.useBook ~= false then
		local opportunity
		bookMove, bookGambit, opportunity, bookUci, bookAlien = pickBookMove(
			rootMoves,
			styleName,
			opts.alienGambits ~= false,
			opts.allowGambitsAnyStyle == true,
			opts.gameSeed
		)
		result.gambit = opportunity -- {uci, name}: a named gambit is available in this position
		if bookMove then
			hardLimit = math.min(hardLimit, 0.40)
			softLimit = math.min(softLimit, 0.12)
			maxDepth = math.min(maxDepth, 6)
			minDepth = math.min(minDepth, 4)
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
	T._wait = 0
	T._abortRequested = false
	T._inDepth1 = false
	stopFlag = false
	T.selDepth = 0
	T.searchStart = clock()
	deadline = T.searchStart + hardLimit
	T.nextYield = T.searchStart + T.yieldEvery
	for i = 0, MAXPLY + 2 do
		KILLER1[i], KILLER2[i] = 0, 0
	end
	for i = 1, 8192 do
		HISTORY[i] = HISTORY[i] // 4
	end

	local ordered = {}
	for i, m in ipairs(rootMoves) do
		ordered[i] = { move = m, score = -INF, order = 0 }
	end
	do
		local idx = h1 % TT_SIZE + 1
		local ttm = (ttKey[idx] == h2 and ttGen[idx] >= T.MIN_GEN) and ttMove[idx] or 0
		for _, e in ipairs(ordered) do
			local m = e.move
			local from = m % 128
			local rest = m // 128
			local to = rest % 128
			local flag = (rest // 128) // 8
			local sc = 0
			if m == ttm then
				sc = 100000
			elseif board[to] ~= 0 then
				sc = 1000 + PTYPE[board[to]] * 10 - PTYPE[board[from]]
			else
				local p = board[from]
				sc = PSTMG[p][to] - PSTMG[p][from]
				if side == 2 then sc = -sc end
				if flag >= 3 then sc = sc + 45 end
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

		if depth == 1 then
			T._inDepth1 = true
			entry, score, pv = rootWindow(ordered, depth, -INF, INF)
			T._inDepth1 = false
		elseif depth >= 4 and prevScore and abs(prevScore) < MATE_BOUND then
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
				depth = depth, nodes = nodes, elapsed = clock() - T.searchStart,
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
		local elapsed = clock() - T.searchStart
		if depth >= minDepth then
			local soft = softLimit
			if stable >= 5 then
				soft = soft * 0.68
			elseif stable >= 3 then
				soft = soft * 0.82
			end
			if scoreDrop >= 30 then soft = math.min(soft * 1.6, hardLimit * 0.85) end
			if changed then soft = math.min(soft * 1.25, hardLimit * 0.85) end
			local nodeFloor = (softLimit <= 0.24) and 3500 or ((softLimit <= 0.65) and 7500 or 16000)
			local enoughWork = (bookMove ~= nil) or (#rootMoves <= 1) or nodes >= nodeFloor or elapsed >= hardLimit * 0.78
			if enoughWork and elapsed >= soft then
				result.stop = 'soft'
				break
			end
			-- do not start an iteration that cannot finish (its work would be thrown away)
			local ratio = 2.2
			if prevIterTime and prevIterTime > 0.004 then
				ratio = iterTime / prevIterTime
				if ratio < 1.5 then ratio = 1.5 elseif ratio > 3.2 then ratio = 3.2 end
			end
			if enoughWork and elapsed + iterTime * ratio > soft * 1.35 then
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
			local used = now - T.searchStart
			local budget = (hardLimit <= 1.0)
				and math.min(hardLimit * 0.26, math.max(0.035, used * 0.28))
				or math.min(hardLimit * 0.5, math.max(0.06, used * 0.55))
			local deadline2 = now + budget
			if deadline2 > T.searchStart + hardLimit + 0.05 then
				deadline2 = T.searchStart + hardLimit + 0.05
			end
			stopFlag = false
			deadline = deadline2
			local top2 = nil
			local maxD2 = (hardLimit <= 0.55)
				and math.min(4, math.max(2, finalDepth - 1))
				or math.max(2, finalDepth - 1)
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
		-- gambit margin (or universal gambit margin when enabled across all styles)
		local allowAnyStyleGambits = opts.allowGambitsAnyStyle == true
		local margin = bookGambit and (allowAnyStyleGambits and math.max(style.gambit, 65) or style.gambit) or 75
		local needsConsensus = bookGambit and (not allowAnyStyleGambits) and style.gambit < 120 and at ~= 1
		if bookAlien and opts.alienGambits ~= false and (style.gambit >= 120 or allowAnyStyleGambits) then
			margin = math.max(margin, (style.gambit >= 120) and 280 or 160)
			needsConsensus = false
		end
		if needsConsensus or abs(topScore) >= MATE_BOUND or chosen.score < topScore - margin then
			bookRejected = true
		else
			if at then
				table.remove(lines, at)
			elseif #lines >= K then
				table.remove(lines)
			end
			table.insert(lines, 1, chosen)
			result.book = true
			if result.gambit and result.gambit.uci == bookUci then
				result.gambitPlayed = true
			elseif bookGambit then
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
	result.elapsed = clock() - T.searchStart
	result.cpuTime = math.max(0.0001, result.elapsed - (T._wait or 0))
	result.nps = result.elapsed > 0 and floor(nodes / result.elapsed) or 0
	result.cancelled = cancelFn ~= nil and cancelFn() == true
	result.timedOut = (not result.cancelled) and clock() >= deadline
	result.easy = easy
	result.seldepth = T.selDepth
	return result
end

------------------------------------------------------------------------------------------------
-- public entry point (guards the shared board state against overlapping searches)
------------------------------------------------------------------------------------------------
local running = false

function Claude1.requestStop()
	T._abortRequested = true
end

function Claude1.isRunning()
	-- a search whose thread died (no heartbeat for 3 s) no longer counts as running
	return running and (clock() - T.lastBeat) < 3
end

function Claude1.search(opts)
	if Claude1.isRunning() then
		return { lines = {}, depth = 0, nodes = 0, elapsed = 0, nps = 0, busy = true }
	end
	running = true
	T.lastBeat = clock()
	local ok, result = pcall(searchCore, opts)
	T._inDepth1 = false
	T._abortRequested = false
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

function Claude1._testGivesCheck(fen, depth)
	if not setFen(fen) then return nil end
	local bad, total = 0, 0
	local function walk(d)
		local list = {}
		local n = generate(list, false)
		local chk = inCheck()
		for i = 1, n do
			local m = list[i]
			local from = m % 128
			local rest = m // 128
			local to = rest % 128
			local flag = (rest // 128) // 8
			if makeMove(m, chk) then
				total = total + 1
				if givesCheckAfter(from, to, flag, 3 - side) ~= inCheck() then bad = bad + 1 end
				if d > 1 then walk(d - 1) end
				unmakeMove(m)
			end
		end
	end
	walk(depth)
	return bad, total
end

function Claude1._testLists(fen, depth)
	if not setFen(fen) then return nil end
	local bad, nodes = 0, 0
	local function verify()
		local cnt = { 0, 0 }
		for sq = 22, 99 do
			local p = board[sq]
			if p ~= 0 and p ~= 16 then
				local c = PCOL[p]
				cnt[c] = cnt[c] + 1
				if PLS[c][PLIDX[sq]] ~= sq then bad = bad + 1 end
			end
		end
		if cnt[1] ~= PLNUM[1] or cnt[2] ~= PLNUM[2] then bad = bad + 1 end
	end
	local function walk(d)
		local list = {}
		local n = generate(list, false)
		local chk = inCheck()
		for i = 1, n do
			local m = list[i]
			if makeMove(m, chk) then
				nodes = nodes + 1
				verify()
				if d > 1 then walk(d - 1) end
				unmakeMove(m)
				verify()
			else
				verify()
			end
		end
	end
	verify()
	walk(depth)
	return bad, nodes
end

function Claude1.clearHash()
	T.MIN_GEN = ttGeneration + 1
	for i = 1, 4608 do T.CAPHIST[i] = 0 end
	ttGeneration = ttGeneration + 1
	evGen = evGen + 1
	for i = 1, 8192 do
		HISTORY[i] = 0
	end
	for i = 1, PH.SIZE do
		PH.KEY[i] = -1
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

local EngineCore = {}

EngineCore.enginePreference = "Normal" EngineCore.enginePreferenceOrder =
Claude1.STYLES EngineCore.eloSkill = "Full"
EngineCore.eloSkillOrder = { "Full", "Expert", "Advanced",
"Intermediate", "Casual", "Beginner" } EngineCore.eloSkillProfiles = {
Full = { label = "FULL", minimumLoss = 0, maximumLoss = 0, estimated =
"maximum", }, Expert = { label = "EXPERT", minimumLoss = 0, maximumLoss
= 18, estimated = "2200+", qualitySafe = true, }, Advanced = { label =
"ADVANCED", minimumLoss = 0, maximumLoss = 35, estimated = "1800-ish",
qualitySafe = true, }, Intermediate = { label = "INTERMEDIATE",
minimumLoss = 0, maximumLoss = 90, estimated = "1400-ish", }, Casual = {
label = "CASUAL", minimumLoss = 0, maximumLoss = 180, estimated =
"1000-ish", }, Beginner = { label = "BEGINNER", minimumLoss = 0,
maximumLoss = 320, estimated = "600-ish", }, }
EngineCore.multiArrowEnabled = false EngineCore.rankedArrows = {}
EngineCore.allowGambitsAnyStyle = false


EngineCore.MG_VALUE = { pawn = 100, knight = 325, bishop = 335, rook =
510, queen = 950, king = 20000, }

EngineCore.EG_VALUE = { pawn = 120, knight = 315, bishop = 345, rook =
525, queen = 930, king = 20000, }

EngineCore.PHASE_VALUE = { pawn = 0, knight = 1, bishop = 1, rook = 2,
queen = 4, king = 0, }

function EngineCore.moveKey(move) return tostring(move.fromFile) ..
tostring(move.fromRank) .. tostring(move.toFile) ..
tostring(move.toRank) .. (move.promotion or "") end

function EngineCore.sameMove(first, second) return first and second and
first.fromFile == second.fromFile and first.fromRank == second.fromRank
and first.toFile == second.toFile and first.toRank == second.toRank and
first.promotion == second.promotion end

 
function EngineCore.materialBalanceForSide(board, selectedSide) local
whiteMaterial = 0 local blackMaterial = 0

    for rank = 1, 8 do
        for file = 1, 8 do
            local piece = board[rank][file]
            if piece then
                local value = PIECE_VALUES[piece.kind] or 0
                if piece.kind ~= "king" then
                    if piece.color == "white" then
                        whiteMaterial += value
                    else
                        blackMaterial += value
                    end
                end
            end
        end
    end

    local whiteBalance = whiteMaterial - blackMaterial
    return selectedSide == "white" and whiteBalance or -whiteBalance

end

function EngineCore.rebindLegalCandidates(board, selectedSide,
candidates) local legalByKey = {} for _, legalMove in
ipairs(generateLegalMoves(board, selectedSide)) do
legalByKey[EngineCore.moveKey(legalMove)] = legalMove end

    local rebound = {}
    local seen = {}

    for _, candidate in ipairs(candidates or {}) do
        local key = candidate.move and EngineCore.moveKey(candidate.move) or nil
        local legalMove = key and legalByKey[key] or nil

        if legalMove and not seen[key] then
            local copy = {}
            for field, value in pairs(candidate) do
                copy[field] = value
            end
            copy.move = legalMove
            table.insert(rebound, copy)
            seen[key] = true
        end
    end

    return rebound

end

function EngineCore.candidatePassesImmediateSafety( board, selectedSide,
candidate, cancelCheck, fastMode ) if not candidate or not candidate.move then
return false, "missing move", false end

    if cancelCheck and cancelCheck() then
        return false, "cancelled", true
    end

    local nextBoard = candidate.move._nextBoard
        or applyMove(board, candidate.move)

    if isKingInCheck(nextBoard, selectedSide) then
        return false, "leaves the king in check", false
    end

    if fastMode or (candidate.provider == "Claude 7 Beast Edition" and (tonumber(candidate.depth) or 0) >= 4) then
        return true, nil, false
    end

    local enemy = opposite(selectedSide)
    local replies = EngineCore.orderMoves(
        nextBoard,
        generateLegalMoves(nextBoard, enemy),
        nil,
        1,
        nil
    )

    -- Checkmate/stalemate cannot contain an immediate tactical refutation.
    if #replies == 0 then
        return true, nil, false
    end

    -- Captures, promotions, and checks are ordered first. Checking a bounded
    -- forcing set prevents the safety pass from freezing the client in high-
    -- mobility positions while still covering the replies most likely to win
    -- a queen or deliver mate.
    local replyLimit = math.min(20, #replies)

    local baseBalance = EngineCore.materialBalanceForSide(board, selectedSide)
    local worstDrop = 0
    local queenCaptured = false
    local sliceStart = os.clock()

    for index = 1, replyLimit do
        local reply = replies[index]
        if cancelCheck and cancelCheck() then
            return false, "cancelled", true
        end

        local replyBoard = reply._nextBoard or applyMove(nextBoard, reply)
        local legalResponses = generateLegalMoves(replyBoard, selectedSide)

        if #legalResponses == 0 and isKingInCheck(replyBoard, selectedSide) then
            return false, "allows mate in one", false
        end

        local balanceAfterReply = EngineCore.materialBalanceForSide(
            replyBoard,
            selectedSide
        )
        local materialDrop = baseBalance - balanceAfterReply
        if materialDrop > worstDrop then
            worstDrop = materialDrop
        end

        if reply.capture
            and reply.capture.color == selectedSide
            and reply.capture.kind == "queen" then
            queenCaptured = true
        end

        if index % 4 == 0 and (os.clock() - sliceStart) > 0.0040 then
            task.wait()
            sliceStart = os.clock()
        end
    end

    local score = tonumber(candidate.score) or 0
    local relativeScore = selectedSide == "white" and score or -score
    local winningMate = relativeScore >= MATE_SCORE - 500

    -- Only hard-reject illegal moves and confirmed mate-in-one losses. Material
    -- alarms are retained as ranking penalties instead of deleting every move.
    -- This prevents the safety layer from producing "no engine move found" in
    -- tactical positions where all returned lines contain a temporary sacrifice.
    candidate.safetyPenalty = 0
    candidate.safetyWarning = nil

    if not winningMate
        and queenCaptured
        and worstDrop >= 300
        and relativeScore < 350 then
        candidate.safetyPenalty = math.max(
            candidate.safetyPenalty,
            math.min(980, math.max(520, worstDrop - 80))
        )
        candidate.safetyWarning = "queen exposed after the opponent's best reply"
    end

    if not winningMate
        and worstDrop >= 700
        and relativeScore < 450 then
        candidate.safetyPenalty = math.max(candidate.safetyPenalty, 480)
        candidate.safetyWarning = candidate.safetyWarning
            or "large immediate material risk"
    end

    return true, candidate.safetyWarning, false

end

function EngineCore.filterSafetyCandidates( board, selectedSide,
candidates, cancelCheck, fastMode ) local safe = {} local rejected = {} local
rebound = EngineCore.rebindLegalCandidates( board, selectedSide,
candidates )

    for _, candidate in ipairs(rebound) do
        local accepted, reason, wasCancelled =
            EngineCore.candidatePassesImmediateSafety(
                board,
                selectedSide,
                candidate,
                cancelCheck,
                fastMode
            )

        if wasCancelled then
            return {}, rejected, true
        end

        if accepted then
            candidate.safetyVerified = true
            table.insert(safe, candidate)
        else
            table.insert(rejected, {
                move = candidate.move,
                reason = reason or "failed tactical safety check",
            })
        end
    end

    -- Keep the engine evaluation as the main signal, but demote candidates with
    -- an immediate tactical warning. A risky move remains available when it is
    -- the only legal/engine-backed option instead of causing an empty result.
    table.sort(safe, function(first, second)
        -- Cloud candidates are authoritative. Local quick/fallback scores use a
        -- different, much shallower evaluation scale and previously could jump
        -- above Stockfish merely because their raw number looked larger.
        local firstCloud = first.cloud == true
        local secondCloud = second.cloud == true
        if firstCloud ~= secondCloud then
            return firstCloud
        end

        local firstRelative = selectedSide == "white"
            and (tonumber(first.score) or 0)
            or -(tonumber(first.score) or 0)
        local secondRelative = selectedSide == "white"
            and (tonumber(second.score) or 0)
            or -(tonumber(second.score) or 0)
        local firstAdjusted = firstRelative
            - (tonumber(first.safetyPenalty) or 0)
            + (first.consensus and 24 or 0)
        local secondAdjusted = secondRelative
            - (tonumber(second.safetyPenalty) or 0)
            + (second.consensus and 24 or 0)

        if firstAdjusted == secondAdjusted then
            return firstRelative > secondRelative
        end
        return firstAdjusted > secondAdjusted
    end)

    return safe, rejected, false

end

-- Claude 7 Beast Edition's own search already ranks the final candidates, so the old second-engine
-- cross-check is no longer needed. Returning nil skips the extra re-filter at the call site.
function EngineCore.verifyCandidatePool( board, selectedSide, candidates,
modeName, cancelCheck )
    return nil, { depth = 0, nodes = 0 }, false
end

function EngineCore.captureQuality(board, move) if not move.capture then
return 0 end

    local captured = EngineCore.MG_VALUE[move.capture.kind] or 0
    local attacker = EngineCore.MG_VALUE[move.piece.kind] or 0
    local nextBoard = move._nextBoard or applyMove(board, move)
    local destinationAttacked = isSquareAttacked(
        nextBoard,
        move.toFile,
        move.toRank,
        opposite(move.piece.color)
    )
    local destinationDefended = isSquareAttacked(
        nextBoard,
        move.toFile,
        move.toRank,
        move.piece.color
    )

    local quality = captured * 16 - attacker
    if destinationAttacked then
        quality -= attacker * (destinationDefended and 0.45 or 1.0)
    end
    return quality

end

function EngineCore.moveOrderingScore(board, move, state, ply,
preferredMove) local score = 0

    if EngineCore.sameMove(move, preferredMove) then
        score += 20000000
    end

    if move.capture then
        score += 1000000 + EngineCore.captureQuality(board, move) * 32
    end

    if move.promotion then
        score += 1800000 + (EngineCore.MG_VALUE[move.promotion] or 0) * 100
    end

    local key = EngineCore.moveKey(move)
    local killers = state and state.killers[ply]
    if not move.capture and killers then
        if killers[1] == key then
            score += 900000
        elseif killers[2] == key then
            score += 800000
        end
    end

    if state then
        local counterKey = state.previousMoveKeys[ply]
        local counterMove = counterKey and state.counterMoves[counterKey]
        if counterMove == key then
            score += 750000
        end

        local history = state.history[move.piece.color]
        if history then
            score += history[key] or 0
        end
    end

    local centerDistance = math.abs(4.5 - move.toFile) + math.abs(4.5 - move.toRank)
    score += math.max(0, 12 - centerDistance * 2)

    local nextBoard = move._nextBoard or applyMove(board, move)
    if isKingInCheck(nextBoard, opposite(move.piece.color)) then
        score += 500000
    end

    return score

end

function EngineCore.orderMoves(board, moves, state, ply, preferredMove)
local scored = table.create(#moves)

    for index, move in ipairs(moves) do
        scored[index] = {
            move = move,
            order = EngineCore.moveOrderingScore(board, move, state, ply, preferredMove),
        }
    end

    table.sort(scored, function(first, second)
        return first.order > second.order
    end)

    local ordered = table.create(#moves)
    for index, entry in ipairs(scored) do
        ordered[index] = entry.move
    end
    return ordered

end

function EngineCore.sortCandidates(candidates, selectedSide)
table.sort(candidates, function(first, second) if selectedSide ==
"white" then return first.score > second.score end return first.score <
second.score end) end

function EngineCore.relativeCandidateScore(candidate, selectedSide)
local score = tonumber(candidate and candidate.score) or 0 return
selectedSide == "white" and score or -score end

function EngineCore.hashText(text) text = tostring(text or "") local
hash = 0

    for index = 1, #text do
        hash = (hash * 131 + string.byte(text, index)) % 2147483647
    end

    return hash

end

function EngineCore.applyEloSkill(board, selectedSide, candidates) if
EngineCore.eloSkill == "Full" or not candidates or #candidates <= 1 then
return candidates end

    local profile = EngineCore.eloSkillProfiles[EngineCore.eloSkill]
    if not profile then
        EngineCore.eloSkill = "Full"
        return candidates
    end

    local pool = {}
    for _, candidate in ipairs(candidates) do
        if candidate and candidate.move then
            local copy = {}
            for key, value in pairs(candidate) do
                if key ~= "eloPrimary"
                    and key ~= "fullStrengthBest"
                    and key ~= "eloSkill"
                    and key ~= "eloLoss"
                    and key ~= "eloEstimated" then
                    copy[key] = value
                end
            end
            table.insert(pool, copy)
        end
    end

    if #pool <= 1 then
        return pool
    end

    table.sort(pool, function(first, second)
        local firstRelative = EngineCore.relativeCandidateScore(first, selectedSide)
        local secondRelative = EngineCore.relativeCandidateScore(second, selectedSide)
        if firstRelative == secondRelative then
            return EngineCore.moveKey(first.move) < EngineCore.moveKey(second.move)
        end
        return firstRelative > secondRelative
    end)

    local fullStrengthBest = pool[1]
    local bestRelative = EngineCore.relativeCandidateScore(fullStrengthBest, selectedSide)

    -- Never weaken a forced mate/winning king-capture line. Elo Skill is a
    -- training selector, not a tactical blunder generator.
    if math.abs(bestRelative) >= MATE_SCORE - 500
        or fullStrengthBest.move.kingCapture then
        return pool
    end

    local minimumLoss = tonumber(profile.minimumLoss) or 0
    local maximumLoss = tonumber(profile.maximumLoss) or 0
    local seed = EngineCore.hashText(
        boardHash(board, selectedSide)
            .. ":"
            .. BoardTracker.fenStateKey()
            .. ":"
            .. selectedSide
            .. ":"
            .. tostring(EngineCore.eloSkill)
    )
    local targetLoss = minimumLoss
    if maximumLoss > minimumLoss then
        targetLoss += seed % (maximumLoss - minimumLoss + 1)
    end

    -- Quality-safe presets should mostly behave like Full Strength. They only
    -- choose an alternate move when it is genuinely close to the engine's best
    -- verified move. This keeps Advanced/Expert from turning the feature into a
    -- mistake generator while still allowing realistic variety.
    if profile.qualitySafe and targetLoss > maximumLoss * 0.55 then
        targetLoss = math.floor(maximumLoss * 0.55)
    end

    local chosen = fullStrengthBest
    local chosenDistance = math.huge

    for index, candidate in ipairs(pool) do
        local relative = EngineCore.relativeCandidateScore(candidate, selectedSide)
        local loss = math.max(0, bestRelative - relative)
        local safetyPenalty = tonumber(candidate.safetyPenalty) or 0
        local severeWarning = candidate.safetyWarning ~= nil or safetyPenalty >= 220
        local mateLoss = candidate.verificationMateLoss == true
            or relative <= (-MATE_SCORE + 500)
        local majorDrop = loss >= math.max(120, maximumLoss * 2)

        -- Keep every preset legal and tactically sane. Weak levels may choose a
        -- lower-ranked move, but they are not allowed to pick proven mate losses,
        -- immediate queen hangs, severe safety warnings, or large drops from the
        -- verified best line.
        if not mateLoss and not severeWarning and not majorDrop and loss <= maximumLoss then
            local distance = math.abs(loss - targetLoss)
            if distance < chosenDistance
                or (distance == chosenDistance
                    and EngineCore.moveKey(candidate.move)
                        < EngineCore.moveKey(chosen.move)) then
                chosen = candidate
                chosenDistance = distance
            end
        end
    end

    if chosen ~= fullStrengthBest then
        chosen.eloPrimary = true
        chosen.eloSkill = EngineCore.eloSkill
        chosen.eloEstimated = profile.estimated
        chosen.eloLoss = math.max(
            0,
            bestRelative - EngineCore.relativeCandidateScore(chosen, selectedSide)
        )
        fullStrengthBest.fullStrengthBest = true
    end

    local reordered = { chosen }
    for _, candidate in ipairs(pool) do
        if candidate ~= chosen then
            table.insert(reordered, candidate)
        end
    end

    return reordered

end

function EngineCore.boardToFen(board, selectedSide) local rows = {}
local symbols = { pawn = "p", knight = "n", bishop = "b", rook = "r",
queen = "q", king = "k", }

    for rank = 8, 1, -1 do
        local row = {}
        local emptyCount = 0

        for file = 1, 8 do
            local piece = board[rank][file]
            if not piece then
                emptyCount += 1
            else
                if emptyCount > 0 then
                    table.insert(row, tostring(emptyCount))
                    emptyCount = 0
                end

                local symbol = symbols[piece.kind]
                if piece.color == "white" then
                    symbol = string.upper(symbol)
                end
                table.insert(row, symbol)
            end
        end

        if emptyCount > 0 then
            table.insert(row, tostring(emptyCount))
        end
        table.insert(rows, table.concat(row))
    end

    return table.concat(rows, "/")
        .. " "
        .. (selectedSide == "white" and "w" or "b")
        .. " "
        .. BoardTracker.castlingString()
        .. " "
        .. (BoardTracker.enPassantSquare or "-")
        .. " "
        .. tostring(BoardTracker.halfmoveClock or 0)
        .. " "
        .. tostring(BoardTracker.fullmoveNumber or 1)

end

function EngineCore.normalizeCastlingUci(board, color, uci)
    if type(uci) ~= "string" then
        return uci
    end
    local lower = string.lower(uci)
    local homeRank = color == "white" and 1 or (color == "black" and 8 or nil)
    if board and homeRank then
        local king = board[homeRank] and board[homeRank][5]
        if king and king.color == color and king.kind == "king" then
            if lower == ("e" .. homeRank .. "h" .. homeRank) then
                return "e" .. homeRank .. "g" .. homeRank
            elseif lower == ("e" .. homeRank .. "a" .. homeRank) then
                return "e" .. homeRank .. "c" .. homeRank
            end
        end
    elseif lower == "e1h1" then
        return "e1g1"
    elseif lower == "e1a1" then
        return "e1c1"
    elseif lower == "e8h8" then
        return "e8g8"
    elseif lower == "e8a8" then
        return "e8c8"
    end
    return lower
end

function EngineCore.resolveArrowSquares(mv, board)
    if not mv then
        return nil, nil
    end
    local ff, fr = mv.fromFile, mv.fromRank
    local tf, tr = mv.toFile, mv.toRank
    if not ff or not fr or not tf or not tr then
        return nil, nil
    end
    local piece = mv.piece or (board and board[fr] and board[fr][ff])
    if mv.castle == "king" or (piece and piece.kind == "king" and ff == 5 and (fr == 1 or fr == 8) and tr == fr and (tf == 8 or tf == 7)) then
        tf, tr = 7, fr
    elseif mv.castle == "queen" or (piece and piece.kind == "king" and ff == 5 and (fr == 1 or fr == 8) and tr == fr and (tf == 1 or tf == 3)) then
        tf, tr = 3, fr
    end
    return squareName(ff, fr), squareName(tf, tr)
end

function EngineCore.findLegalMoveByUci(board, color, uci)
    if type(uci) ~= "string" then
        return nil
    end
    uci = EngineCore.normalizeCastlingUci(board, color, uci)
    if #uci < 4 then
        return nil
    end

    local fromFile = string.byte(string.sub(uci, 1, 1)) - 96
    local fromRank = tonumber(string.sub(uci, 2, 2))
    local toFile = string.byte(string.sub(uci, 3, 3)) - 96
    local toRank = tonumber(string.sub(uci, 4, 4))
    local promotionLetter = string.sub(uci, 5, 5)
    local promotion = nil
    if promotionLetter == "q" then
        promotion = "queen"
    elseif promotionLetter == "r" then
        promotion = "rook"
    elseif promotionLetter == "b" then
        promotion = "bishop"
    elseif promotionLetter == "n" then
        promotion = "knight"
    end

    if not inBounds(fromFile, fromRank) or not inBounds(toFile, toRank) then
        return nil
    end

    for _, move in ipairs(generateLegalMoves(board, color)) do
        if move.fromFile == fromFile
            and move.fromRank == fromRank
            and move.toFile == toFile
            and move.toRank == toRank
            and move.promotion == promotion then
            return move
        end
    end

    -- Resolve castling moves on derived/future boards (replies, pondering, book/PV caching)
    local homeRank = color == "white" and 1 or 8
    if not BoardTracker.matchesCurrentBoard(board)
        and fromFile == 5
        and fromRank == homeRank
        and toRank == homeRank
        and not promotion
        and (toFile == 7 or toFile == 3) then
        local king = board[homeRank] and board[homeRank][5]
        if king and king.color == color and king.kind == "king" and not isKingInCheck(board, color) then
            local enemy = opposite(color)
            if toFile == 7 then
                local rightKey = color == "white" and "K" or "k"
                local rook = board[homeRank][8]
                if BoardTracker.castling[rightKey]
                    and rook and rook.color == color and rook.kind == "rook"
                    and not board[homeRank][6]
                    and not board[homeRank][7]
                    and not isSquareAttacked(board, 6, homeRank, enemy)
                    and not isSquareAttacked(board, 7, homeRank, enemy) then
                    local cmove = {
                        fromFile = 5,
                        fromRank = homeRank,
                        toFile = 7,
                        toRank = homeRank,
                        piece = king,
                        capture = nil,
                        promotion = nil,
                        castle = "king",
                        rookFromFile = 8,
                        rookToFile = 6,
                    }
                    cmove._nextBoard = applyMove(board, cmove)
                    return cmove
                end
            else
                local rightKey = color == "white" and "Q" or "q"
                local rook = board[homeRank][1]
                if BoardTracker.castling[rightKey]
                    and rook and rook.color == color and rook.kind == "rook"
                    and not board[homeRank][2]
                    and not board[homeRank][3]
                    and not board[homeRank][4]
                    and not isSquareAttacked(board, 4, homeRank, enemy)
                    and not isSquareAttacked(board, 3, homeRank, enemy) then
                    local cmove = {
                        fromFile = 5,
                        fromRank = homeRank,
                        toFile = 3,
                        toRank = homeRank,
                        piece = king,
                        capture = nil,
                        promotion = nil,
                        castle = "queen",
                        rookFromFile = 1,
                        rookToFile = 4,
                    }
                    cmove._nextBoard = applyMove(board, cmove)
                    return cmove
                end
            end
        end
    end

    return nil
end

local OpeningBook = {
    enabled = true,
    repertoireName = "Claude 7 Beast Repertoire",
    lines = {
        { name = "Caro-Kann: Alien Gambit (Nxf7 sacrifice)", styles = "Alien,Tal,Morphy,Aggressive", gambit = true, moves = { "e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5f7", "e8f7", "g1f3", "e7e6", "f1d3" } },
        { name = "Caro-Kann: Martian Gambit (Ne6 trap)", styles = "Alien,Tal,Aggressive", gambit = true, moves = { "e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "g8f6", "e4g5", "h7h6", "g5e6", "c8e6", "g1f3" } },
        { name = "Italian: Evans Gambit Accepted", styles = "Morphy,Tal,Aggressive,Alien,Normal", gambit = true, moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "b2b4", "c5b4", "c2c3", "b4a5", "d2d4", "e5d4", "e1g1" } },
        { name = "Italian: Two Knights, Fried Liver Attack", styles = "Tal,Morphy,Aggressive,Alien", gambit = true, moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6", "f3g5", "d7d5", "e4d5", "f6d5", "g5f7", "e8f7", "d1f3" } },
        { name = "Italian: Traxler Counterattack", styles = "Alien,Tal,Aggressive", gambit = true, moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6", "f3g5", "f8c5", "g5f7", "c5f2", "e1f2", "f6e4", "f2g1", "d8h4" } },
        { name = "Sicilian: Smith-Morra Gambit", styles = "Tal,Morphy,Aggressive,Alien", gambit = true, moves = { "e2e4", "c7c5", "d2d4", "c5d4", "c2c3", "d4c3", "b1c3", "b8c6", "g1f3", "d7d6", "f1c4", "e7e6", "e1g1" } },
        { name = "Petrov: Stafford Gambit", styles = "Alien,Tal,Aggressive", gambit = true, moves = { "e2e4", "e7e5", "g1f3", "g8f6", "f3e5", "b8c6", "e5c6", "d7c6", "d2d3", "f8c5", "f1e2", "h7h5" } },
        { name = "King's Gambit: Kieseritzky Attack", styles = "Morphy,Tal,Aggressive", gambit = true, moves = { "e2e4", "e7e5", "f2f4", "e5f4", "g1f3", "g7g5", "h2h4", "g5g4", "f3e5", "g8f6", "d2d4" } },
        { name = "Vienna Gambit: Sharp Mainline", styles = "Tal,Aggressive,Morphy,Kasparov,Normal", gambit = true, moves = { "e2e4", "e7e5", "b1c3", "g8f6", "f2f4", "d7d5", "f4e5", "f6e4", "g1f3", "f8c5" } },
        { name = "Center Game: Danish Gambit Accepted", styles = "Morphy,Tal,Aggressive,Alien", gambit = true, moves = { "e2e4", "e7e5", "d2d4", "e5d4", "c2c3", "d4c3", "f1c4", "c3b2", "c1b2" } },
        { name = "Four Knights: Halloween Gambit", styles = "Alien,Tal,Aggressive", gambit = true, moves = { "e2e4", "e7e5", "g1f3", "b8c6", "b1c3", "g8f6", "f3e5", "c6e5", "d2d4" } },
        { name = "Queen's Pawn: Blackmar-Diemer Gambit", styles = "Tal,Morphy,Aggressive,Alien", gambit = true, moves = { "d2d4", "d7d5", "e2e4", "d5e4", "b1c3", "g8f6", "f2f3", "e4f3", "g1f3" } },
        { name = "Queen's Pawn: Englund Gambit", styles = "Alien,Tal,Aggressive", gambit = true, moves = { "d2d4", "e7e5", "d4e5", "b8c6", "g1f3", "d8e7", "c1f4", "e7b4" } },
        { name = "Ruy Lopez: Marshall Attack", styles = "Tal,Kasparov,Aggressive,Normal", gambit = true, moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7", "f1e1", "b7b5", "a4b3", "e8g8", "c2c3", "d7d5" } },
        { name = "Benko Gambit: Accepted", styles = "Tal,Kasparov,Aggressive,Normal", gambit = true, moves = { "d2d4", "g8f6", "c2c4", "c7c5", "d4d5", "b7b5", "c4b5", "a7a6", "b5a6", "c8a6", "b1c3", "d7d6" } },
        { name = "Budapest Gambit: Adler Variation", styles = "Tal,Aggressive,Alien,Normal", gambit = true, moves = { "d2d4", "g8f6", "c2c4", "e7e5", "d4e5", "f6g4", "c1f4", "b8c6", "g1f3", "f8b4" } },
        { name = "Ruy Lopez: Morphy Defense, Closed", styles = "Normal,Fischer,Karpov,Carlsen,Capablanca", moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7", "f1e1", "b7b5", "a4b3", "d7d6", "c2c3", "e8g8", "h2h3" } },
        { name = "Ruy Lopez: Berlin Defense", styles = "Defensive,Petrosian,Carlsen,Karpov", moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "g8f6", "e1g1", "f6e4", "d2d4", "e4d6", "b5c6", "d7c6", "d4e5", "d6f5", "d1d8", "e8d8" } },
        { name = "Ruy Lopez: Anti-Berlin 4.d3", styles = "Normal,Carlsen,Karpov", moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "g8f6", "d2d3", "f8c5", "c2c3", "e8g8", "e1g1", "d7d6" } },
        { name = "Ruy Lopez: Exchange Variation", styles = "Normal,Fischer,Capablanca", moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5c6", "d7c6", "e1g1", "f7f6", "d2d4", "e5d4", "f3d4", "c6c5", "d4b3" } },
        { name = "Ruy Lopez: Open Variation", styles = "Normal,Tal,Kasparov", moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f6e4", "d2d4", "b7b5", "a4b3", "d7d5", "d4e5", "c8e6" } },
        { name = "Ruy Lopez: Anti-Marshall 8.a4", styles = "Normal,Carlsen,Karpov", moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1b5", "a7a6", "b5a4", "g8f6", "e1g1", "f8e7", "f1e1", "b7b5", "a4b3", "e8g8", "a2a4", "c8b7" } },
        { name = "Italian Game: Giuoco Piano", styles = "Normal,Carlsen,Kasparov", moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "c2c3", "g8f6", "d2d4", "e5d4", "c3d4", "c5b4" } },
        { name = "Italian Game: Giuoco Pianissimo", styles = "Normal,Passive,Carlsen,Karpov", moves = { "e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "f8c5", "d2d3", "g8f6", "c2c3", "d7d6", "e1g1", "e8g8", "f1e1" } },
        { name = "Scotch Game: Mieses Variation", styles = "Normal,Kasparov,Aggressive", moves = { "e2e4", "e7e5", "g1f3", "b8c6", "d2d4", "e5d4", "f3d4", "g8f6", "d4c6", "b7c6", "e4e5", "d8e7" } },
        { name = "Sicilian: Najdorf Mainline", styles = "Normal,Fischer,Kasparov,Tal", moves = { "e2e4", "c7c5", "g1f3", "d7d6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "a7a6", "c1e3", "e7e5", "d4b3", "c8e6", "f2f3" } },
        { name = "Sicilian: Dragon Yugoslav Attack", styles = "Aggressive,Fischer,Kasparov", moves = { "e2e4", "c7c5", "g1f3", "d7d6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "g7g6", "c1e3", "f8g7", "f2f3", "e8g8", "d1d2", "b8c6" } },
        { name = "Sicilian: Sveshnikov Variation", styles = "Normal,Kasparov,Carlsen", moves = { "e2e4", "c7c5", "g1f3", "b8c6", "d2d4", "c5d4", "f3d4", "g8f6", "b1c3", "e7e5", "d4b5", "d7d6", "c1g5", "a7a6" } },
        { name = "Sicilian: Alapin Variation", styles = "Normal,Carlsen,Karpov", moves = { "e2e4", "c7c5", "c2c3", "g8f6", "e4e5", "f6d5", "d2d4", "c5d4", "g1f3", "b8c6", "f1c4" } },
        { name = "Sicilian: Rossolimo Attack", styles = "Normal,Carlsen,Karpov", moves = { "e2e4", "c7c5", "g1f3", "b8c6", "f1b5", "g7g6", "b5c6", "d7c6", "d2d3", "f8g7" } },
        { name = "French Defense: Tarrasch Variation", styles = "Normal,Karpov,Carlsen", moves = { "e2e4", "e7e6", "d2d4", "d7d5", "b1d2", "g8f6", "e4e5", "f6d7", "f1d3", "c7c5", "c2c3" } },
        { name = "French Defense: Winawer Variation", styles = "Aggressive,Kasparov,Tal", moves = { "e2e4", "e7e6", "d2d4", "d7d5", "b1c3", "f8b4", "e4e5", "c7c5", "a2a3", "b4c3", "b2c3", "g8e7" } },
        { name = "Caro-Kann: Classical Variation", styles = "Normal,Karpov,Capablanca,Petrosian", moves = { "e2e4", "c7c6", "d2d4", "d7d5", "b1c3", "d5e4", "c3e4", "c8f5", "e4g3", "f5g6", "h2h4", "h7h6", "g1f3" } },
        { name = "Caro-Kann: Advance Short Variation", styles = "Normal,Carlsen,Karpov", moves = { "e2e4", "c7c6", "d2d4", "d7d5", "e4e5", "c8f5", "g1f3", "e7e6", "f1e2", "c6c5", "c1e3" } },
        { name = "Scandinavian: Mainline 3...Qd6", styles = "Normal,Defensive,Carlsen", moves = { "e2e4", "d7d5", "e4d5", "d8d5", "b1c3", "d5d6", "d2d4", "g8f6", "g1f3", "a7a6" } },
        { name = "Pirc Defence: Classical", styles = "Normal,Defensive", moves = { "e2e4", "d7d6", "d2d4", "g8f6", "b1c3", "g7g6", "g1f3", "f8g7", "f1e2", "e8g8", "e1g1" } },
        { name = "Queen's Gambit Declined: Orthodox", styles = "Normal,Capablanca,Karpov,Petrosian", moves = { "d2d4", "d7d5", "c2c4", "e7e6", "b1c3", "g8f6", "c1g5", "f8e7", "e2e3", "e8g8", "g1f3", "b8d7" } },
        { name = "Slav Defense: Mainline", styles = "Normal,Defensive,Petrosian,Carlsen", moves = { "d2d4", "d7d5", "c2c4", "c7c6", "g1f3", "g8f6", "b1c3", "d5c4", "a2a4", "c8f5", "e2e3", "e7e6" } },
        { name = "Semi-Slav: Meran Variation", styles = "Normal,Kasparov,Carlsen", moves = { "d2d4", "d7d5", "c2c4", "c7c6", "g1f3", "g8f6", "b1c3", "e7e6", "e2e3", "b8d7", "f1d3", "d5c4", "d3c4", "b7b5" } },
        { name = "Catalan Opening: Open Defence", styles = "Normal,Karpov,Carlsen,Petrosian", moves = { "d2d4", "g8f6", "c2c4", "e7e6", "g2g3", "d7d5", "f1g2", "d5c4", "g1f3", "f8e7", "e1g1", "e8g8" } },
        { name = "Nimzo-Indian: Rubinstein System", styles = "Normal,Karpov,Capablanca,Carlsen", moves = { "d2d4", "g8f6", "c2c4", "e7e6", "b1c3", "f8b4", "e2e3", "e8g8", "f1d3", "d7d5", "g1f3", "c7c5" } },
        { name = "Grunfeld Defense: Exchange", styles = "Aggressive,Kasparov,Fischer", moves = { "d2d4", "g8f6", "c2c4", "g7g6", "b1c3", "d7d5", "c4d5", "f6d5", "e2e4", "d5c3", "b2c3", "f8g7", "g1f3", "c7c5" } },
        { name = "King's Indian: Mar del Plata", styles = "Aggressive,Kasparov,Fischer,Tal", moves = { "d2d4", "g8f6", "c2c4", "g7g6", "b1c3", "f8g7", "e2e4", "d7d6", "g1f3", "e8g8", "f1e2", "e7e5", "e1g1", "b8c6" } },
        { name = "London System: Classical", styles = "Defensive,Passive,Carlsen", moves = { "d2d4", "d7d5", "g1f3", "g8f6", "c1f4", "e7e6", "e2e3", "f8d6", "f4g3", "e8g8", "f1d3", "c7c5" } },
        { name = "English Opening: Reversed Sicilian", styles = "Normal,Carlsen,Karpov", moves = { "c2c4", "e7e5", "b1c3", "g8f6", "g1f3", "b8c6", "g2g3", "f8b4", "f1g2", "e8g8", "e1g1" } },
        { name = "Reti Opening: Solid Setup", styles = "Normal,Passive,Petrosian,Carlsen", moves = { "g1f3", "d7d5", "c2c4", "e7e6", "g2g3", "g8f6", "f1g2", "f8e7", "e1g1", "e8g8" } },
    },
}

function OpeningBook.createStartingBoard()
    local board = createEmptyBoard()
    local backRank = { "rook", "knight", "bishop", "queen", "king", "bishop", "knight", "rook" }
    for file, kind in ipairs(backRank) do
        board[1][file] = { color = "white", kind = kind }
        board[8][file] = { color = "black", kind = kind }
    end
    for file = 1, 8 do
        board[2][file] = { color = "white", kind = "pawn" }
        board[7][file] = { color = "black", kind = "pawn" }
    end
    return board
end

function OpeningBook.applyBookMove(board, color, uci)
    if type(uci) ~= "string" or #uci < 4 then
        return nil
    end
    local fromFile = string.byte(string.sub(uci, 1, 1)) - 96
    local fromRank = tonumber(string.sub(uci, 2, 2))
    local toFile = string.byte(string.sub(uci, 3, 3)) - 96
    local toRank = tonumber(string.sub(uci, 4, 4))
    local promotionLetter = string.sub(uci, 5, 5)
    local promotion = nil
    if promotionLetter == "q" then
        promotion = "queen"
    elseif promotionLetter == "r" then
        promotion = "rook"
    elseif promotionLetter == "b" then
        promotion = "bishop"
    elseif promotionLetter == "n" then
        promotion = "knight"
    end
    if not inBounds(fromFile, fromRank) or not inBounds(toFile, toRank) then
        return nil
    end
    local piece = board[fromRank] and board[fromRank][fromFile]
    if not piece or piece.color ~= color then
        return nil
    end
    local nextBoard = cloneBoard(board)
    nextBoard[fromRank][fromFile] = nil
    if piece.kind == "pawn" and fromFile ~= toFile and not board[toRank][toFile] then
        nextBoard[fromRank][toFile] = nil
    end
    if piece.kind == "king" and math.abs(toFile - fromFile) == 2 then
        local rookFromFile = toFile > fromFile and 8 or 1
        local rookToFile = toFile > fromFile and 6 or 4
        local rook = nextBoard[fromRank][rookFromFile]
        nextBoard[fromRank][rookFromFile] = nil
        if rook then
            nextBoard[fromRank][rookToFile] = { color = rook.color, kind = rook.kind }
        end
    end
    nextBoard[toRank][toFile] = {
        color = piece.color,
        kind = promotion or piece.kind,
    }
    return nextBoard
end

function OpeningBook.positionMatches(firstBoard, secondBoard)
    return firstBoard and secondBoard
        and BoardTracker.pieceHash(firstBoard) == BoardTracker.pieceHash(secondBoard)
end

function OpeningBook.makeCandidate(board, selectedSide, line, nextUci, replyUci, plyIndex)
    local move = EngineCore.findLegalMoveByUci(board, selectedSide, nextUci)
    if not move then
        return nil
    end
    local nextBoard = move._nextBoard or applyMove(board, move)
    local reply = replyUci
        and EngineCore.findLegalMoveByUci(nextBoard, opposite(selectedSide), replyUci)
        or nil
    return {
        move = move,
        reply = reply,
        score = EngineCore.evaluateBoard(nextBoard, opposite(selectedSide)),
        depth = 0,
        book = true,
        gambit = line.gambit == true,
        opening = line.name,
        repertoire = OpeningBook.repertoireName,
        linePly = plyIndex or 0,
    }
end

function OpeningBook.findCandidates(board, selectedSide)
    if not OpeningBook.enabled or not board or not selectedSide then
        return nil, nil
    end
    local styleName = EngineCore.enginePreference or "Normal"
    local aggressiveStyles = { Alien = true, Tal = true, Morphy = true, Aggressive = true, Kasparov = true }
    local solidStyles = { Defensive = true, Passive = true, Petrosian = true, Karpov = true }
    local anyGambit = EngineCore.allowGambitsAnyStyle == true
    local bestByUci = {}
    local bestGambitInfo, bestGambitPriority = nil, -math.huge
    for lineOrder, line in ipairs(OpeningBook.lines) do
        local isTrap = line.gambit and (
            string.find(line.name or "", "Alien", 1, true)
            or string.find(line.name or "", "Martian", 1, true)
            or string.find(line.name or "", "Englund", 1, true)
            or string.find(line.name or "", "Stafford", 1, true)
            or string.find(line.name or "", "Halloween", 1, true)
            or string.find(line.name or "", "Traxler", 1, true)
            or string.find(line.name or "", "Blackmar-Diemer", 1, true)
            or string.find(line.name or "", "Fried Liver", 1, true)
        )
        local allowLine = true
        if line.gambit then
            if isTrap then
                allowLine = (styleName == "Alien") or (aggressiveStyles[styleName] and anyGambit)
            else
                allowLine = aggressiveStyles[styleName] or (anyGambit and not solidStyles[styleName])
            end
        end
        if allowLine then
            local workingBoard = OpeningBook.createStartingBoard()
            local colorToMove = "white"
            for plyIndex = 0, #line.moves do
                if OpeningBook.positionMatches(workingBoard, board) and colorToMove == selectedSide then
                    local nextUci = line.moves[plyIndex + 1]
                    if nextUci then
                        local priority = 1000 - lineOrder
                        if line.styles and string.find(line.styles, styleName, 1, true) then
                            priority += 500
                        end
                        if line.gambit then
                            if aggressiveStyles[styleName] then
                                priority += 450
                            elseif anyGambit and styleName ~= "Normal" and not solidStyles[styleName] then
                                priority += 60
                            elseif solidStyles[styleName] then
                                priority -= 350
                            else
                                priority -= 220
                            end
                        end
                        local prev = bestByUci[nextUci]
                        if not prev or priority > prev.priority then
                            local candidate = OpeningBook.makeCandidate(
                                board, selectedSide, line, nextUci, line.moves[plyIndex + 2], plyIndex
                            )
                            if candidate then
                                bestByUci[nextUci] = { candidate = candidate, priority = priority }
                                if line.gambit and priority > bestGambitPriority then
                                    bestGambitPriority = priority
                                    bestGambitInfo = { uci = nextUci, name = line.name }
                                end
                            end
                        end
                    end
                end
                local playedUci = line.moves[plyIndex + 1]
                if not playedUci then
                    break
                end
                local nextWorkingBoard = OpeningBook.applyBookMove(workingBoard, colorToMove, playedUci)
                if not nextWorkingBoard then
                    break
                end
                workingBoard = nextWorkingBoard
                colorToMove = opposite(colorToMove)
            end
        end
    end

    local ranked = {}
    for _, item in pairs(bestByUci) do
        table.insert(ranked, item)
    end
    if #ranked == 0 then
        return nil, nil
    end
    table.sort(ranked, function(a, b)
        return a.priority > b.priority
    end)

    local candidates = {}
    for i = 1, math.min(TOP_MOVE_COUNT, #ranked) do
        table.insert(candidates, ranked[i].candidate)
    end
    return candidates, {
        depth = 0,
        nodes = 0,
        elapsed = 0,
        timedOut = false,
        provider = "Opening Book",
        book = true,
        opening = candidates[1].opening,
        openingName = candidates[1].opening,
        gambit = bestGambitInfo,
        gambitPlayed = candidates[1].gambit == true,
        repertoire = OpeningBook.repertoireName,
        tacticalVerified = true,
    }
end

function OpeningBook.describePosition(board, selectedSide)
    local candidates, info = OpeningBook.findCandidates(board, selectedSide)
    if candidates and candidates[1] then
        return "Repertoire: " .. (info and info.repertoire or OpeningBook.repertoireName)
            .. " — " .. candidates[1].opening
    end
    return nil
end

EngineCore.analysisPlanCache = {} EngineCore.analysisPlanOrder = {}
EngineCore.analysisPlanLimit = 96

function EngineCore.analysisPlanKey(board, selectedSide, modeName)
return boardHash(board, selectedSide) .. ":" ..
BoardTracker.fenStateKey() .. ":" .. selectedSide .. ":" ..
tostring(modeName) .. ":" .. tostring(EngineCore.enginePreference) ..
":" .. tostring(EngineCore.eloSkill) end

function EngineCore.storeAnalysisPlanEntry(key, entry) if not
EngineCore.analysisPlanCache[key] then
table.insert(EngineCore.analysisPlanOrder, key) end

    EngineCore.analysisPlanCache[key] = entry

    while #EngineCore.analysisPlanOrder > EngineCore.analysisPlanLimit do
        local oldestKey = table.remove(EngineCore.analysisPlanOrder, 1)
        EngineCore.analysisPlanCache[oldestKey] = nil
    end

end

function EngineCore.serializeCandidate(candidate)
    if not candidate or not candidate.move then
        return nil
    end
    return {
        move = moveToCoordinates(candidate.move),
        reply = candidate.reply and moveToCoordinates(candidate.reply) or nil,
        score = candidate.score,
        depth = candidate.depth,
        cloud = candidate.cloud == true,
        opening = candidate.opening,
        gambit = candidate.gambit,
        provider = candidate.provider,
    }
end

function EngineCore.deserializeCandidates(board, selectedSide,
serializedCandidates) local candidates = {}

    for _, serialized in ipairs(serializedCandidates or {}) do
        local move = EngineCore.findLegalMoveByUci(board, selectedSide, serialized.move)
        if move then
            local reply = nil
            if serialized.reply then
                local nextBoard = move._nextBoard or applyMove(board, move)
                reply = EngineCore.findLegalMoveByUci(
                    nextBoard,
                    opposite(selectedSide),
                    serialized.reply
                )
            end

            table.insert(candidates, {
                move = move,
                reply = reply,
                score = serialized.score,
                depth = serialized.depth,
                cloud = serialized.cloud == true,
                planned = true,
                provider = serialized.provider or "Claude 7 Beast Edition",
            })
        end
    end

    return candidates

end

function EngineCore.getPlannedAnalysis(board, selectedSide, modeName)
local key = EngineCore.analysisPlanKey(board, selectedSide, modeName)
local entry = EngineCore.analysisPlanCache[key] if not entry then return
nil, nil end

    local candidates = EngineCore.deserializeCandidates(
        board,
        selectedSide,
        entry.candidates
    )

    if #candidates == 0 then
        EngineCore.analysisPlanCache[key] = nil
        return nil, nil
    end

    return candidates, {
        depth = entry.depth or candidates[1].depth or 0,
        nodes = entry.nodes or 0,
        elapsed = entry.elapsed or 0,
        nps = entry.nps or 0,
        seldepth = entry.seldepth or 0,
        book = entry.book == true,
        timedOut = false,
        cloud = entry.cloud == true,
        planned = true,
        opening = entry.opening,
        openingName = entry.opening,
        gambit = entry.gambit,
        provider = "Claude 7 Beast (cached)",
    }

end

function EngineCore.rememberPrincipalLine( board, selectedSide,
modeName, line, depth, cloud ) if type(line) ~= "table" or #line < 3
then return end

    local workingBoard = board
    local colorToMove = selectedSide

    for index, uci in ipairs(line) do
        local move = EngineCore.findLegalMoveByUci(workingBoard, colorToMove, uci)
        if not move then
            break
        end

        if colorToMove == selectedSide and index > 1 then
            local nextBoard = move._nextBoard or applyMove(workingBoard, move)
            local reply = nil
            local evaluationBoard = nextBoard

            if line[index + 1] then
                reply = EngineCore.findLegalMoveByUci(
                    nextBoard,
                    opposite(selectedSide),
                    line[index + 1]
                )
                if reply then
                    evaluationBoard = reply._nextBoard or applyMove(nextBoard, reply)
                end
            end

            local candidate = {
                move = move,
                reply = reply,
                score = EngineCore.evaluateBoard(evaluationBoard, selectedSide),
                depth = math.max(1, (depth or #line) - index + 1),
                cloud = cloud == true,
            }
            local serialized = EngineCore.serializeCandidate(candidate)
            if serialized then
                EngineCore.storeAnalysisPlanEntry(
                    EngineCore.analysisPlanKey(workingBoard, selectedSide, modeName),
                    {
                        candidates = { serialized },
                        depth = candidate.depth,
                        cloud = cloud == true,
                    }
                )
            end
        end

        workingBoard = move._nextBoard or applyMove(workingBoard, move)
        colorToMove = opposite(colorToMove)
    end

end

function EngineCore.rememberAnalysis( board, selectedSide, modeName,
candidates, searchInfo ) local serializedCandidates = {} for _,
candidate in ipairs(candidates or {}) do local serialized =
EngineCore.serializeCandidate(candidate) if serialized then
table.insert(serializedCandidates, serialized) end end

    if #serializedCandidates == 0 then
        return
    end

    local best = candidates[1]

    EngineCore.storeAnalysisPlanEntry(
        EngineCore.analysisPlanKey(board, selectedSide, modeName),
        {
            candidates = serializedCandidates,
            depth = searchInfo and searchInfo.depth or best.depth,
            nodes = searchInfo and searchInfo.nodes or 0,
            elapsed = searchInfo and searchInfo.elapsed or 0,
            nps = searchInfo and searchInfo.nps or 0,
            seldepth = searchInfo and searchInfo.seldepth or 0,
            book = (searchInfo and searchInfo.book == true) or false,
            cloud = searchInfo and searchInfo.cloud == true or best.cloud == true,
            opening = searchInfo and searchInfo.opening or nil,
            gambit = searchInfo and searchInfo.gambit or nil,
        }
    )

end

-- ============================================================================
-- Claude 7 Beast Edition integration: engine glue, pondering, stable premove,
-- gambit awareness, clock-aware time, input-mismatch recovery, and game recorder.
-- ============================================================================
EngineCore.CLAUDE_YIELD_INTERVAL = 0.014
EngineCore.CLAUDE_YIELD_MIN = 0.010
EngineCore.CLAUDE_YIELD_MAX = 0.022
EngineCore.PONDER_YIELD_MIN = 0.0015
EngineCore.PONDER_YIELD_MAX = 0.0032
EngineCore.foregroundWanted = 0
EngineCore.remoteEngineEnabled = false
EngineCore.remoteEngineUrl = "https://claude-ports.onrender.com"
EngineCore.remoteCooldownUntil = 0
EngineCore.remoteLastNps = 0
EngineCore.remoteLastElapsedMs = 0
EngineCore.remoteLastError = nil
EngineCore.remoteLastTransport = nil

local function findHttpRequestFromEnv()
    for _, name in ipairs({ "request", "http_request" }) do
        local okF, fenv = pcall(function() return getfenv and getfenv(0) end)
        if okF and type(fenv) == "table" then
            local okV, v = pcall(function() return fenv[name] end)
            if okV and type(v) == "function" then return v end
        end
        local fn = rawget(GENV, name) or rawget(_G, name)
        if type(fn) == "function" then return fn end
        local okGenv, genvFn = pcall(function() return GENV[name] end)
        if okGenv and type(genvFn) == "function" then return genvFn end
        local okG, gFn = pcall(function() return _G[name] end)
        if okG and type(gFn) == "function" then return gFn end
    end
    for _, tblName in ipairs({ "syn", "http", "fluxus" }) do
        local tbl = rawget(GENV, tblName) or rawget(_G, tblName)
        if type(tbl) ~= "table" then
            local okF, fenv = pcall(function() return getfenv and getfenv(0) end)
            if okF and type(fenv) == "table" then
                local okT, fTbl = pcall(function() return fenv[tblName] end)
                if okT and type(fTbl) == "table" then tbl = fTbl end
            end
        end
        if type(tbl) ~= "table" then
            local okT, gTbl = pcall(function() return GENV[tblName] or _G[tblName] end)
            if okT and type(gTbl) == "table" then tbl = gTbl end
        end
        if type(tbl) == "table" then
            local okR, req = pcall(function() return tbl.request end)
            if okR and type(req) == "function" then return req end
        end
    end
    return nil
end

local function extractHttpResponse(resp)
    if type(resp) == "string" then
        return 200, resp
    end
    if type(resp) ~= "table" then
        return 0, nil
    end
    local code = tonumber(resp.StatusCode or resp.statusCode or resp.Status or resp.status)
    if not code then
        if resp.Success == true or resp.success == true then
            code = 200
        else
            code = 0
        end
    end
    local body = resp.Body or resp.body
    return code, (type(body) == "string" and body or nil)
end

function EngineCore.findHttpRequest()
    return findHttpRequestFromEnv()
end

function EngineCore.normalizeRemoteUrl(raw)
    if type(raw) ~= "string" then return "" end
    local s = string.gsub(raw, "^%s+", "")
    s = string.gsub(s, "%s+$", "")
    s = string.gsub(s, "/+$", "")
    if s == "" then return "" end
    if not string.match(s, "^https?://") then
        s = "https://" .. s
    end
    return s
end

function EngineCore.testRemoteEngine(rawUrl)
    local base = EngineCore.normalizeRemoteUrl(rawUrl or EngineCore.remoteEngineUrl)
    if base == "" then
        return false, "Enter your server URL in Remote URL first."
    end
    local reqFn = EngineCore.findHttpRequest()
    local started = os.clock()
    local ok, resp = pcall(function()
        if reqFn then
            return reqFn({ Url = base .. "/health", Method = "GET" })
        end
        return game:HttpGet(base .. "/health")
    end)
    if not ok then
        return false, "Remote health failed: " .. tostring(resp)
    end
    local code, body = extractHttpResponse(resp)
    if code < 200 or code >= 300 or type(body) ~= "string" then
        return false, "Remote HTTP " .. tostring(code)
    end
    local dOk, data = pcall(function() return HttpService:JSONDecode(body) end)
    if not dOk or type(data) ~= "table" or not data.ok then
        return false, "Invalid JSON response from /health."
    end

    local probeFen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    local searchTransport = nil
    local postErr = nil
    if reqFn then
        local pOk, pResp = pcall(function()
            return reqFn({
                Url = base .. "/api/search",
                Method = "POST",
                Headers = { ["Content-Type"] = "application/json", ["Accept"] = "application/json" },
                Body = HttpService:JSONEncode({
                    fen = probeFen,
                    timeLimitMs = 120,
                    softLimitMs = 70,
                    maxDepth = 4,
                    minDepth = 2,
                    multiPV = 1,
                    style = "Normal",
                    useBook = false,
                }),
            })
        end)
        if pOk then
            local pCode, pBody = extractHttpResponse(pResp)
            if pCode >= 200 and pCode < 300 and type(pBody) == "string" then
                local jOk, pData = pcall(function() return HttpService:JSONDecode(pBody) end)
                if jOk and type(pData) == "table" and pData.ok and type(pData.lines) == "table" and #pData.lines > 0 then
                    searchTransport = "POST"
                else
                    postErr = "invalid POST search JSON"
                end
            else
                postErr = "POST HTTP " .. tostring(pCode)
            end
        else
            postErr = tostring(pResp)
        end
    else
        postErr = "executor lacks request()"
    end

    if not searchTransport then
        local getUrl = base .. "/api/search?fen=" .. HttpService:UrlEncode(probeFen)
            .. "&timeLimitMs=120&softLimitMs=70&maxDepth=4&minDepth=2&multiPV=1&useBook=0"
        local gOk, gResp = pcall(function()
            local okHttpGet, rawBody = pcall(function() return game:HttpGet(getUrl) end)
            if okHttpGet and type(rawBody) == "string" and #rawBody > 0 then
                return rawBody
            end
            if reqFn then
                return reqFn({ Url = getUrl, Method = "GET" })
            end
            error(rawBody)
        end)
        if gOk then
            local gCode, gBody = extractHttpResponse(gResp)
            if gCode >= 200 and gCode < 300 and type(gBody) == "string" then
                local jOk, gData = pcall(function() return HttpService:JSONDecode(gBody) end)
                if jOk and type(gData) == "table" and gData.ok and type(gData.lines) == "table" and #gData.lines > 0 then
                    searchTransport = "HttpGet"
                end
            end
        end
    end

    if not searchTransport then
        EngineCore.remoteLastError = postErr or "search endpoint unreachable"
        return false, "/health OK, but /api/search failed (" .. tostring(EngineCore.remoteLastError) .. ")."
    end

    EngineCore.remoteCooldownUntil = 0
    EngineCore.remoteLastError = nil
    EngineCore.remoteLastTransport = searchTransport
    local ms = math.floor((os.clock() - started) * 1000 + 0.5)
    return true, tostring(data.engine or "Remote Engine") .. " ready [" .. searchTransport .. "] (" .. tostring(ms) .. "ms)"
end

function EngineCore.queryRemoteEngine(fen, options)
    if not EngineCore.remoteEngineEnabled then return nil end
    if os.clock() < (EngineCore.remoteCooldownUntil or 0) then return nil end
    local base = EngineCore.normalizeRemoteUrl(EngineCore.remoteEngineUrl)
    if base == "" then
        EngineCore.remoteLastError = "empty URL"
        return nil
    end

    local timeMs = math.max(80, math.min(5500, math.floor(((options and options.timeLimit) or 0.45) * 1000 + 0.5)))
    local softMs = math.max(40, math.min(timeMs, math.floor(((options and options.softLimit) or (timeMs * 0.55 / 1000)) * 1000 + 0.5)))
    local maxD = math.min(30, (options and options.maxDepth) or 24)
    local minD = math.min(maxD, (options and options.minDepth) or 4)
    local pvCount = math.max(1, math.min(3, (options and options.multiPV) or TOP_MOVE_COUNT))
    local styleName = (options and options.style) or EngineCore.enginePreference or "Normal"
    local useBookVal = not options or options.useBook ~= false
    local allowGambitsVal = (options and options.allowGambitsAnyStyle == true)
        or ((not options or options.allowGambitsAnyStyle == nil) and EngineCore.allowGambitsAnyStyle == true)

    local payload = {
        fen = fen,
        timeLimitMs = timeMs,
        softLimitMs = softMs,
        maxDepth = maxD,
        minDepth = minD,
        multiPV = pvCount,
        style = styleName,
        useBook = useBookVal,
        allowGambitsAnyStyle = allowGambitsVal,
    }

    local reqFn = EngineCore.findHttpRequest()
    local data = nil
    local usedTransport = nil
    local lastErr = nil

    if reqFn then
        local ok, resp = pcall(function()
            return reqFn({
                Url = base .. "/api/search",
                Method = "POST",
                Headers = { ["Content-Type"] = "application/json", ["Accept"] = "application/json" },
                Body = HttpService:JSONEncode(payload),
            })
        end)
        if ok then
            local code, body = extractHttpResponse(resp)
            if code >= 200 and code < 300 and type(body) == "string" then
                local dOk, parsed = pcall(function() return HttpService:JSONDecode(body) end)
                if dOk and type(parsed) == "table" and parsed.ok and type(parsed.lines) == "table" and #parsed.lines > 0 then
                    data = parsed
                    usedTransport = "POST"
                else
                    lastErr = "invalid POST search payload"
                end
            else
                lastErr = "POST HTTP " .. tostring(code)
            end
        else
            lastErr = "POST error: " .. tostring(resp)
        end
    else
        lastErr = "no executor request()"
    end

    if not data then
        local getUrl = base .. "/api/search?fen=" .. HttpService:UrlEncode(fen)
            .. "&timeLimitMs=" .. tostring(timeMs)
            .. "&softLimitMs=" .. tostring(softMs)
            .. "&maxDepth=" .. tostring(maxD)
            .. "&minDepth=" .. tostring(minD)
            .. "&multiPV=" .. tostring(pvCount)
            .. "&style=" .. HttpService:UrlEncode(tostring(styleName))
            .. "&useBook=" .. (useBookVal and "1" or "0")
            .. "&allowGambitsAnyStyle=" .. (allowGambitsVal and "1" or "0")
        local okGet, respGet = pcall(function()
            local okHttpGet, rawBody = pcall(function() return game:HttpGet(getUrl) end)
            if okHttpGet and type(rawBody) == "string" and #rawBody > 0 then
                return rawBody
            end
            if reqFn then
                return reqFn({ Url = getUrl, Method = "GET" })
            end
            error(rawBody)
        end)
        if okGet then
            local code, body = extractHttpResponse(respGet)
            if code >= 200 and code < 300 and type(body) == "string" then
                local dOk, parsed = pcall(function() return HttpService:JSONDecode(body) end)
                if dOk and type(parsed) == "table" and parsed.ok and type(parsed.lines) == "table" and #parsed.lines > 0 then
                    data = parsed
                    usedTransport = "GET"
                else
                    lastErr = (lastErr and (lastErr .. " | ") or "") .. "invalid GET search payload"
                end
            else
                lastErr = (lastErr and (lastErr .. " | ") or "") .. "GET HTTP " .. tostring(code)
            end
        else
            lastErr = (lastErr and (lastErr .. " | ") or "") .. "GET error: " .. tostring(respGet)
        end
    end

    if not data then
        EngineCore.remoteLastError = lastErr or "remote search failed"
        EngineCore.remoteCooldownUntil = os.clock() + 1.2
        if EngineCore.logEvent then
            EngineCore.logEvent("REMOTE FAIL: " .. tostring(EngineCore.remoteLastError))
        end
        return nil
    end

    EngineCore.remoteCooldownUntil = 0
    EngineCore.remoteLastError = nil
    EngineCore.remoteLastTransport = usedTransport
    EngineCore.remoteLastNps = tonumber(data.nps) or 0
    EngineCore.remoteLastElapsedMs = tonumber(data.elapsedMs) or 0
    return {
        lines = data.lines,
        depth = tonumber(data.depth) or 0,
        nodes = tonumber(data.nodes) or 0,
        elapsed = (tonumber(data.elapsedMs) or 0) / 1000,
        nps = tonumber(data.nps) or 0,
        timedOut = data.timedOut == true,
        opening = data.opening,
        remote = true,
        transport = usedTransport,
    }
end

EngineCore.bestMoveOnly = false
EngineCore.ponderEnabled = false
EngineCore.premoveEnabled = false
EngineCore.ponderGeneration = 0
EngineCore.ponderPositionKey = nil
EngineCore.premove = { move = nil, uci = nil, vsReplyUci = nil, tableData = nil }
EngineCore.gameSeed = math.max(1, math.floor((os.clock() * 1000) % 1000000) + 1)
BoardTracker.onGameReset = function()
    EngineCore.gameSeed = (EngineCore.gameSeed or 1) + 1
end
EngineCore.ponderPlans = {}
EngineCore.ponderPlanOrder = {}

function EngineCore.materialBalance(board)
    local total = 0
    for rank = 1, 8 do
        for file = 1, 8 do
            local piece = board[rank][file]
            if piece and piece.kind ~= "king" then
                local value = PIECE_VALUES[piece.kind] or 0
                if piece.color == "white" then
                    total = total + value
                else
                    total = total - value
                end
            end
        end
    end
    return total
end

function EngineCore.evaluateBoard(board, colorToMove)
    if not Claude1.isRunning() then
        local fen = EngineCore.boardToFen(board, colorToMove)
        local score = Claude1.evaluate(fen, "Normal")
        if score then
            return score
        end
    end
    return EngineCore.materialBalance(board)
end

function EngineCore.claudeScoreToHub(score, selectedSide)
    local hubScore = score
    if math.abs(score) > 29700 then
        local plies = 30000 - math.abs(score)
        hubScore = (score > 0 and 1 or -1) * (MATE_SCORE - plies)
    end
    if selectedSide == "black" then
        hubScore = -hubScore
    end
    return hubScore
end

function EngineCore.claudeLinesToCandidates(board, selectedSide, lines, providerOverride)
    local candidates = {}
    local enemy = opposite(selectedSide)
    local label = providerOverride or "Claude 7 Beast Edition"

    for _, line in ipairs(lines or {}) do
        local move = EngineCore.findLegalMoveByUci(board, selectedSide, line.uci)
        if move then
            local reply = nil
            if line.pv and line.pv[2] then
                local nextBoard = move._nextBoard or applyMove(board, move)
                reply = EngineCore.findLegalMoveByUci(nextBoard, enemy, line.pv[2])
            end

            table.insert(candidates, {
                move = move,
                reply = reply,
                score = EngineCore.claudeScoreToHub(line.score, selectedSide),
                depth = line.depth,
                line = line.pv,
                provider = label,
            })
        end
    end

    return candidates
end

function EngineCore.claudeSearch(board, selectedSide, options)
    local cancelCheck = options.cancelCheck
    local isBackground = options.background == true
    if not isBackground then
        EngineCore.foregroundWanted = (EngineCore.foregroundWanted or 0) + 1
        if Claude1.isRunning() and Claude1.requestStop then
            Claude1.requestStop()
        end
    end

    local function releaseForeground()
        if not isBackground then
            EngineCore.foregroundWanted = math.max(0, (EngineCore.foregroundWanted or 1) - 1)
        end
    end

    local function combinedCancel()
        if not HUB.alive() or (cancelCheck ~= nil and cancelCheck() == true) then
            return true
        end
        if isBackground and (EngineCore.foregroundWanted or 0) > 0 then
            return true
        end
        return false
    end

    local fenToSearch = options.fen or EngineCore.boardToFen(board, selectedSide)
    if not isBackground and EngineCore.remoteEngineEnabled and not options.onlyMoves then
        if combinedCancel() then
            releaseForeground()
            return nil
        end
        local remoteRes = EngineCore.queryRemoteEngine(fenToSearch, options)
        if combinedCancel() then
            releaseForeground()
            return nil
        end
        if remoteRes and remoteRes.lines and #remoteRes.lines > 0 then
            releaseForeground()
            return remoteRes
        end
    end

    local waitStarted = os.clock()
    local maxWait = isBackground and 2.5 or 4.5
    while Claude1.isRunning() or (isBackground and (EngineCore.foregroundWanted or 0) > 0) do
        if not isBackground and Claude1.isRunning() and Claude1.requestStop then
            Claude1.requestStop()
        end
        if combinedCancel() or os.clock() - waitStarted > maxWait then
            releaseForeground()
            return nil
        end
        task.wait()
    end

    local ok, result = pcall(Claude1.search, {
        fen = fenToSearch,
        timeLimit = options.timeLimit,
        softLimit = options.softLimit,
        maxDepth = options.maxDepth,
        minDepth = options.minDepth,
        easyMinDepth = options.easyMinDepth,
        easyMargin = options.easyMargin,
        easyReduce = options.easyReduce,
        qchecks = options.qchecks,
        singular = options.singular,
        useBook = options.useBook,
        gameSeed = options.gameSeed or EngineCore.gameSeed,
        alienGambits = options.alienGambits ~= false,
        allowGambitsAnyStyle = (options.allowGambitsAnyStyle == true) or (options.allowGambitsAnyStyle == nil and EngineCore.allowGambitsAnyStyle == true),
        multiPV = options.multiPV or TOP_MOVE_COUNT,
        style = options.style or EngineCore.enginePreference,
        yield = task.wait,
        yieldEvery = options.yieldEvery or EngineCore.CLAUDE_YIELD_INTERVAL,
        yieldMin = options.yieldMin or EngineCore.CLAUDE_YIELD_MIN,
        yieldMax = options.yieldMax or EngineCore.CLAUDE_YIELD_MAX,
        onlyMoves = options.onlyMoves,
        cancel = combinedCancel,
        onProgress = options.onProgress,
    })

    releaseForeground()
    if not ok then
        return { lines = {}, error = tostring(result) }
    end
    return result
end

function EngineCore.tacticalEmergencySearch(board, selectedSide, maxPly)
    local rootMoves = EngineCore.orderMoves(board, generateLegalMoves(board, selectedSide), nil, 1, nil)
    if #rootMoves == 0 then
        return {}
    end
    local plyDepth = math.max(1, math.min(2, tonumber(maxPly) or 2))
    local enemy = opposite(selectedSide)
    local sliceStart = os.clock()

    local function qEval(b, color, alpha, beta, qd)
        local stand = EngineCore.evaluateBoard(b, color)
        local relStand = color == "white" and stand or -stand
        if qd >= 2 then
            return relStand
        end
        if relStand >= beta then
            return relStand
        end
        if relStand > alpha then
            alpha = relStand
        end
        local moves = generateLegalMoves(b, color)
        if #moves == 0 then
            return isKingInCheck(b, color) and -(MATE_SCORE - 50 - qd) or 0
        end
        local ordered = EngineCore.orderMoves(b, moves, nil, 2, nil)
        for _, mv in ipairs(ordered) do
            if mv.capture or mv.promotion then
                local nb = mv._nextBoard or applyMove(b, mv)
                local sc = -qEval(nb, opposite(color), -beta, -alpha, qd + 1)
                if sc >= beta then
                    return sc
                end
                if sc > alpha then
                    alpha = sc
                end
            end
        end
        return alpha
    end

    local function ab(b, color, d, alpha, beta)
        if d <= 0 then
            return qEval(b, color, alpha, beta, 0)
        end
        local moves = generateLegalMoves(b, color)
        if #moves == 0 then
            return isKingInCheck(b, color) and -(MATE_SCORE - (4 - d)) or 0
        end
        local ordered = EngineCore.orderMoves(b, moves, nil, d, nil)
        local best = -MATE_SCORE
        for _, mv in ipairs(ordered) do
            local nb = mv._nextBoard or applyMove(b, mv)
            local sc = -ab(nb, opposite(color), d - 1, -beta, -alpha)
            if sc > best then
                best = sc
            end
            if sc > alpha then
                alpha = sc
            end
            if alpha >= beta then
                break
            end
        end
        return best
    end

    local candidates = {}
    for i, mv in ipairs(rootMoves) do
        local nb = mv._nextBoard or applyMove(board, mv)
        local relScore = -ab(nb, enemy, plyDepth - 1, -MATE_SCORE, MATE_SCORE)
        local whiteScore = selectedSide == "white" and relScore or -relScore
        local oppMoves = EngineCore.orderMoves(nb, generateLegalMoves(nb, enemy), nil, 1, nil)
        table.insert(candidates, {
            move = mv,
            reply = oppMoves[1],
            score = whiteScore,
            depth = plyDepth,
            provider = "Claude 7 Beast (tactical)",
        })
        if i % 6 == 0 and (os.clock() - sliceStart) > 0.008 then
            task.wait()
            sliceStart = os.clock()
        end
    end

    EngineCore.sortCandidates(candidates, selectedSide)
    while #candidates > TOP_MOVE_COUNT do
        table.remove(candidates)
    end
    return candidates
end

function EngineCore.fallbackRootCandidates(board, selectedSide, options)
    options = options or {}
    local budget = math.max(0.18, (options.deadline or (os.clock() + 0.45)) - os.clock())

    local result = EngineCore.claudeSearch(board, selectedSide, {
        timeLimit = budget,
        softLimit = math.max(0.10, budget * 0.6),
        minDepth = 2,
        maxDepth = 12,
        multiPV = TOP_MOVE_COUNT,
        useBook = false,
        cancelCheck = options.cancelCheck,
        qchecks = false,
        singular = false,
    })

    local candidates = {}
    if result and result.lines and #result.lines > 0 then
        candidates = EngineCore.claudeLinesToCandidates(board, selectedSide, result.lines, "Claude 7 Beast Edition")
    end
    if #candidates == 0 and not (options.cancelCheck and options.cancelCheck()) then
        candidates = EngineCore.tacticalEmergencySearch(board, selectedSide, 2)
    end
    return candidates
end

function EngineCore.ponderKey(board, side, modeName)
    return boardHash(board, side) .. ":" .. BoardTracker.castlingString() .. ":"
        .. (BoardTracker.enPassantSquare or "-") .. ":" .. side .. ":" .. tostring(modeName) .. ":"
        .. tostring(EngineCore.enginePreference) .. ":" .. tostring(EngineCore.eloSkill)
end

function EngineCore.storePonderPlan(board, side, modeName, candidates, depth, opening, gambit, nodes, elapsed)
    local serialized = {}
    for _, candidate in ipairs(candidates) do
        local entry = EngineCore.serializeCandidate(candidate)
        if entry then
            table.insert(serialized, entry)
        end
    end
    if #serialized == 0 then
        return
    end
    local key = EngineCore.ponderKey(board, side, modeName)
    local existing = EngineCore.ponderPlans[key]
    if existing and (existing.depth or 0) > (depth or 0) then
        return
    end
    if not existing then
        table.insert(EngineCore.ponderPlanOrder, key)
        while #EngineCore.ponderPlanOrder > 40 do
            EngineCore.ponderPlans[table.remove(EngineCore.ponderPlanOrder, 1)] = nil
        end
    end
    EngineCore.ponderPlans[key] = { candidates = serialized, depth = depth, nodes = nodes or 0, elapsed = elapsed or 0, opening = opening, gambit = gambit }
end

local baseGetPlannedAnalysis = EngineCore.getPlannedAnalysis
function EngineCore.getPlannedAnalysis(board, selectedSide, modeName)
    local mode = ENGINE_MODES[modeName] or ENGINE_MODES.Blitz
    local requiredDepth = math.max(5, (mode.minDepth or 6) - 1)
    local entry = EngineCore.ponderPlans[EngineCore.ponderKey(board, selectedSide, modeName)]
    if entry and (tonumber(entry.depth) or 0) >= requiredDepth then
        local list = EngineCore.deserializeCandidates(board, selectedSide, entry.candidates)
        if #list > 0 then
            return list, {
                depth = entry.depth or 0,
                nodes = entry.nodes or 0,
                elapsed = entry.elapsed or 0,
                timedOut = false,
                planned = true,
                pondered = true,
                opening = entry.opening,
                openingName = entry.opening,
                gambit = entry.gambit,
                provider = "Claude 7 Beast (pondered)",
            }
        end
    end
    return baseGetPlannedAnalysis(board, selectedSide, modeName)
end

-- ----------------------------------------------------------------------------
-- Searching
-- ----------------------------------------------------------------------------
local function searchTopMoves(board, selectedSide, modeName, progressCallback, cancelCheck)
    local function cancelled()
        return not HUB.alive() or (cancelCheck and cancelCheck())
    end

    local startedAt = os.clock()

    local function cancelledResult(nodes)
        return {}, {
            depth = 0,
            nodes = nodes or 0,
            elapsed = os.clock() - startedAt,
            timedOut = false,
            cancelled = true,
            provider = "Claude 7 Beast Edition",
        }
    end

    if cancelled() then
        return cancelledResult(0)
    end

    local _, bookInfo = OpeningBook.findCandidates(board, selectedSide)

    local plannedCandidates, plannedInfo = EngineCore.getPlannedAnalysis(
        board,
        selectedSide,
        modeName
    )
    if plannedCandidates then
        return plannedCandidates, plannedInfo
    end

    local mode = ENGINE_MODES[modeName] or ENGINE_MODES.Blitz
    local rootMoves = generateLegalMoves(board, selectedSide)
    if #rootMoves == 0 then
        return {}, {
            depth = 0,
            nodes = 0,
            elapsed = os.clock() - startedAt,
            timedOut = false,
        }
    end

    local style = EngineCore.enginePreference
    local isRemoteOn = EngineCore.remoteEngineEnabled == true
    local phaseText = (isRemoteOn and "Claude 7 Remote (" or "Claude 7.0 (") .. style .. ") searching"
    local hardLimit, softLimit = mode.timeLimit, mode.softLimit
    local myClock = selectedSide == "white" and BoardTracker.lastWhiteClock or BoardTracker.lastBlackClock
    local isBulletQuick = (modeName == "Instant") or (type(myClock) == "number" and myClock > 0 and myClock < 25)
    local lineCount = (EngineCore.bestMoveOnly or isBulletQuick) and 1 or TOP_MOVE_COUNT
    local effectiveMinDepth = mode.minDepth
    if type(myClock) ~= "number" or myClock <= 0 then
        hardLimit = math.min(hardLimit, 14.0)
        softLimit = math.min(softLimit, 5.6)
    else
        hardLimit = math.min(hardLimit, math.max(0.45, myClock / 14))
        softLimit = math.min(softLimit, math.max(0.20, myClock / 32))
        if myClock < 4 then
            softLimit, hardLimit = 0.08, 0.18
            effectiveMinDepth = math.min(effectiveMinDepth, 3)
        elseif myClock < 10 then
            softLimit = math.min(softLimit, 0.18)
            hardLimit = math.min(hardLimit, 0.40)
            effectiveMinDepth = math.min(effectiveMinDepth, 4)
        elseif myClock < 22 then
            softLimit = math.min(softLimit, 0.32)
            hardLimit = math.min(hardLimit, 0.72)
            effectiveMinDepth = math.min(effectiveMinDepth, 5)
        elseif myClock < 42 then
            softLimit = math.min(softLimit, 0.65)
            hardLimit = math.min(hardLimit, 1.40)
            effectiveMinDepth = math.min(effectiveMinDepth, 6)
        end
    end

    if isRemoteOn and progressCallback and not cancelled() then
        pcall(progressCallback, nil, {
            depth = 0,
            nodes = 0,
            elapsed = 0,
            provider = "Claude 7 Remote",
            phase = phaseText,
            thinking = true,
        })
    end

    local result = EngineCore.claudeSearch(board, selectedSide, {
        timeLimit = hardLimit,
        softLimit = softLimit,
        maxDepth = mode.maxDepth,
        minDepth = effectiveMinDepth,
        easyMinDepth = mode.easyMinDepth,
        easyMargin = mode.easyMargin,
        easyReduce = mode.easyReduce,
        qchecks = mode.qchecks,
        singular = mode.singular,
        multiPV = lineCount,
        style = style,
        gameSeed = EngineCore.gameSeed,
        yieldEvery = isBulletQuick and 0.015 or nil,
        yieldMin = isBulletQuick and 0.010 or nil,
        yieldMax = isBulletQuick and 0.024 or nil,
        cancelCheck = cancelCheck,
        onProgress = function(snapshot)
            if cancelled() or not progressCallback then
                return
            end
            pcall(progressCallback, nil, {
                depth = snapshot.depth,
                nodes = snapshot.nodes,
                elapsed = snapshot.elapsed,
                provider = "Claude 7.0",
                phase = phaseText,
                thinking = true,
            })
        end,
    })

    if cancelled() then
        return cancelledResult(result and result.nodes or 0)
    end

    local provider = (result and result.remote) and "Claude 7 Remote" or "Claude 7 Beast Edition"
    local candidates = {}
    if result and result.lines and #result.lines > 0 then
        candidates = EngineCore.claudeLinesToCandidates(board, selectedSide, result.lines, provider)
    end

    if result and result.error then
        warn("[Claude 7 Beast] search error: " .. tostring(result.error))
    end

    local neededLines = math.min(lineCount, #rootMoves)
    if #candidates < neededLines and not cancelled() then
        if result and result.lines and #result.lines > 0 then
            local mapped = {}
            for _, candidate in ipairs(candidates) do
                mapped[moveToCoordinates(candidate.move)] = true
            end
            local rejected = {}
            for _, line in ipairs(result.lines) do
                if not mapped[line.uci] then
                    table.insert(rejected, line.uci)
                end
            end
            EngineCore.logEvent("INPUT MISMATCH: engine moves rejected by the game rules: " .. table.concat(rejected, " ")
                .. " | fen " .. EngineCore.boardToFen(board, selectedSide))
        end
        local safeFen = (string.gsub(EngineCore.boardToFen(board, selectedSide), "^(%S+ %S+) %S+ %S+ (.*)$", "%1 - - %2"))
        local retry = EngineCore.claudeSearch(board, selectedSide, {
            fen = safeFen,
            timeLimit = math.min(math.max(hardLimit, 0.35), 1.0), softLimit = math.min(math.max(softLimit, 0.18), 0.45),
            minDepth = 1, maxDepth = mode.maxDepth, multiPV = lineCount, style = style, useBook = false,
            qchecks = mode.qchecks, singular = mode.singular, cancelCheck = cancelCheck,
        })
        if retry and retry.lines and #retry.lines > 0 then
            local retryProvider = retry.remote and "Claude 7 Remote" or "Claude 7 Beast Edition"
            local again = EngineCore.claudeLinesToCandidates(board, selectedSide, retry.lines, retryProvider)
            if #again > #candidates then
                candidates, result, provider = again, retry, retryProvider
                EngineCore.logEvent("INPUT MISMATCH recovered with conservative castling/en-passant state.")
            end
        end
    end

    if #candidates == 0 and not cancelled() then
        local tactical = EngineCore.tacticalEmergencySearch(board, selectedSide, 2)
        if #tactical > 0 then
            candidates = tactical
            provider = tactical[1].provider or "Claude 7 Beast (tactical)"
        end
    end

    local resolvedOpening = (result and result.opening) or (bookInfo and bookInfo.opening) or nil
    local info = {
        depth = result and result.depth or 0,
        nodes = result and result.nodes or 0,
        elapsed = os.clock() - startedAt,
        timedOut = result ~= nil and result.timedOut == true,
        provider = provider,
        engine = "Claude 7 Beast Edition",
        style = style,
        nps = result and result.nps or 0,
        seldepth = result and result.seldepth or 0,
        book = (result and result.book == true) or false,
        opening = resolvedOpening,
        openingName = resolvedOpening,
        gambit = (result and result.gambit) or (bookInfo and bookInfo.gambit) or nil,
        gambitPlayed = (result and result.gambitPlayed == true) or false,
    }

    if not cancelled() and (provider == "Claude 7 Beast Edition" or provider == "Claude 7 Remote") then
        EngineCore.rememberAnalysis(
            board,
            selectedSide,
            modeName,
            candidates,
            info
        )
    end

    return candidates, info
end

-- ----------------------------------------------------------------------------
-- Pondering + intelligent premove
-- ----------------------------------------------------------------------------
function EngineCore.revalidatePremove(uci, board, side, report)
    if not uci or not report or not EngineCore.premoveEnabled then
        return
    end
    local normUci = EngineCore.normalizeCastlingUci(board, side, uci)
    local legalMove = EngineCore.findLegalMoveByUci(board, side, normUci)
    if not legalMove then
        report("Premove " .. normUci .. " CANCELLED: it is no longer legal after the opponent's move.", THEME.danger)
        return
    end

    local targetHash = boardHash(board, side)
    local expectedPendingKey = EngineCore.pendingBoardPositionKey
    task.spawn(function()
        task.wait(0.08)
        local started = os.clock()
        while analyzing or (EngineCore.foregroundWanted or 0) > 0 or Claude1.isRunning() do
            if not HUB.alive() or os.clock() - started > 4.0 then
                return
            end
            task.wait(0.06)
        end
        if not HUB.alive() or (expectedPendingKey and EngineCore.pendingBoardPositionKey ~= expectedPendingKey) then
            return
        end

        if lastBoard and lastCandidates and #lastCandidates > 0 and boardHash(lastBoard, side) == targetHash then
            local bestCand = lastCandidates[1]
            local bestScore = side == "white" and bestCand.score or -bestCand.score
            local myScore = nil
            for _, c in ipairs(lastCandidates) do
                if EngineCore.normalizeCastlingUci(board, side, moveToCoordinates(c.move)) == normUci then
                    myScore = side == "white" and c.score or -c.score
                    break
                end
            end
            if myScore ~= nil then
                local loss = bestScore - myScore
                if loss <= 40 then
                    report(string.format("Premove %s is still SAFE (%.2f from the best move).", normUci, loss / 100), THEME.success)
                elseif loss <= 120 then
                    report(string.format("Premove %s: CAUTION - %.2f worse than %s. Consider the new best move.", normUci, loss / 100, moveToCoordinates(bestCand.move)), THEME.warning)
                else
                    report(string.format("Premove %s is UNSAFE (%.2f worse) - play %s instead.", normUci, loss / 100, moveToCoordinates(bestCand.move)), THEME.danger)
                end
                return
            end
        end

        local fen = EngineCore.boardToFen(board, side)
        local best = EngineCore.claudeSearch(board, side, {
            fen = fen, timeLimit = 0.22, softLimit = 0.12, minDepth = 3, multiPV = 1, useBook = false,
            style = "Normal", qchecks = false, singular = false, background = true,
            yieldEvery = 0.0014, yieldMin = EngineCore.PONDER_YIELD_MIN, yieldMax = EngineCore.PONDER_YIELD_MAX,
        })
        if not HUB.alive() or (expectedPendingKey and EngineCore.pendingBoardPositionKey ~= expectedPendingKey) or not best or not best.lines or not best.lines[1] then
            return
        end
        local mine
        if best.lines[1].uci == normUci then
            mine = best.lines[1]
        else
            local forced = EngineCore.claudeSearch(board, side, {
                fen = fen, timeLimit = 0.18, softLimit = 0.10, minDepth = 3, multiPV = 1, useBook = false,
                style = "Normal", qchecks = false, singular = false, background = true,
                onlyMoves = { [normUci] = true },
                yieldEvery = 0.0014, yieldMin = EngineCore.PONDER_YIELD_MIN, yieldMax = EngineCore.PONDER_YIELD_MAX,
            })
            mine = forced and forced.lines and forced.lines[1]
        end
        if not HUB.alive() or not mine then
            return
        end
        local loss = best.lines[1].score - mine.score
        if math.abs(best.lines[1].score) > 29000 and math.abs(mine.score) < 29000 then
            loss = 9999
        end
        if loss <= 40 then
            report(string.format("Premove %s is still SAFE (%.2f from the best move).", normUci, loss / 100), THEME.success)
        elseif loss <= 120 then
            report(string.format("Premove %s: CAUTION - %.2f worse than %s. Consider the new best move.", normUci, loss / 100, best.lines[1].uci), THEME.warning)
        else
            report(string.format("Premove %s is UNSAFE (%.2f worse) - play %s instead.", normUci, loss / 100, best.lines[1].uci), THEME.danger)
        end
    end)
end

function EngineCore.clearPremove()
    local pm = EngineCore.premove
    if pm.move or pm.uci or pm.vsReplyUci then
        pm.move, pm.uci, pm.vsReplyUci = nil, nil, nil
        if EngineCore.refreshPremoveArrow then
            pcall(EngineCore.refreshPremoveArrow)
        end
        if EngineCore.onPremoveChanged then
            pcall(EngineCore.onPremoveChanged, nil, nil)
        end
        pm.tableData = nil
    end
end

function EngineCore.cancelPonder(clearArrow)
    EngineCore.ponderGeneration = EngineCore.ponderGeneration + 1
    EngineCore.ponderPositionKey = nil
    if clearArrow ~= false then
        EngineCore.clearPremove()
    end
end

function EngineCore.uciToArrowMove(uci, board, side)
    uci = EngineCore.normalizeCastlingUci(board, side, uci)
    local ff = string.byte(string.sub(uci, 1, 1)) - 96
    local fr = tonumber(string.sub(uci, 2, 2))
    local tf = string.byte(string.sub(uci, 3, 3)) - 96
    local tr = tonumber(string.sub(uci, 4, 4))
    local castle = nil
    if ff == 5 and (fr == 1 or fr == 8) and tr == fr then
        local piece = board and board[fr] and board[fr][ff]
        if (not piece or piece.kind == "king") then
            if tf == 7 then
                castle = "king"
            elseif tf == 3 then
                castle = "queen"
            end
        end
    end
    return {
        fromFile = ff,
        fromRank = fr,
        toFile = tf,
        toRank = tr,
        castle = castle,
    }
end

function EngineCore.ponderOpponentTurn(generation, tableData, board, side, modeName)
    local function ponderAlive()
        return HUB.alive() and generation == EngineCore.ponderGeneration and EngineCore.ponderEnabled
    end
    local function cancelled()
        return not ponderAlive() or (EngineCore.foregroundWanted or 0) > 0
    end

    local opponent = opposite(side)
    local fenP1 = EngineCore.boardToFen(board, opponent)
    local style = EngineCore.enginePreference
    local rounds = { { 0.18, 0.09 }, { 0.45, 0.25 }, { 1.15, 0.65 } }
    local smooth, committed, committedMiss, challenger, challengerRounds = {}, nil, 0, nil, 0
    local committedConditionalVs = nil

    for roundIdx, round in ipairs(rounds) do
        if not ponderAlive() then return end

        local oppResult = EngineCore.claudeSearch(board, opponent, {
            fen = fenP1,
            timeLimit = round[1], softLimit = round[2],
            multiPV = 3, style = "Normal", useBook = (roundIdx == 1),
            gameSeed = EngineCore.gameSeed,
            easyMinDepth = 0, qchecks = false, singular = false,
            background = true,
            cancelCheck = cancelled,
            yieldEvery = 0.0014,
            yieldMin = EngineCore.PONDER_YIELD_MIN, yieldMax = EngineCore.PONDER_YIELD_MAX,
        })
        if not ponderAlive() then return end
        if not oppResult or not oppResult.lines or #oppResult.lines == 0 then
            return
        end

        local bestScore = oppResult.lines[1].score
        local replies, totalWeight = {}, 0
        for _, line in ipairs(oppResult.lines) do
            if line.score >= bestScore - 150 then
                local weight = math.exp((line.score - bestScore) / 70)
                table.insert(replies, { uci = line.uci, weight = weight })
                totalWeight = totalWeight + weight
            end
        end
        for _, reply in ipairs(replies) do
            reply.weight = reply.weight / totalWeight
        end

        local maxReplies = roundIdx >= 3 and 3 or 2
        local analysed = {}
        local covered = 0
        for index, reply in ipairs(replies) do
            if index > maxReplies or not ponderAlive() then break end
            task.wait(0.02)
            if not ponderAlive() then return end
            local fenC = Claude1.applyMove(fenP1, reply.uci)
            if fenC then
                local result = EngineCore.claudeSearch(nil, side, {
                    fen = fenC,
                    timeLimit = round[1] * 0.85, softLimit = round[2] * 0.75,
                    multiPV = TOP_MOVE_COUNT, style = style, useBook = (roundIdx == 1),
                    gameSeed = EngineCore.gameSeed,
                    easyMinDepth = 0, qchecks = (roundIdx >= 2), singular = false,
                    background = true,
                    cancelCheck = cancelled,
                    yieldEvery = 0.0014,
                    yieldMin = EngineCore.PONDER_YIELD_MIN, yieldMax = EngineCore.PONDER_YIELD_MAX,
                })
                if not ponderAlive() then return end
                if result and result.lines and #result.lines > 0 then
                    table.insert(analysed, { reply = reply, lines = result.lines })
                    covered = covered + reply.weight

                    local replyMove = EngineCore.findLegalMoveByUci(board, opponent, reply.uci)
                    if replyMove then
                        local boardC = replyMove._nextBoard or applyMove(board, replyMove)
                        local candidates = EngineCore.claudeLinesToCandidates(boardC, side, result.lines)
                        if #candidates > 0 then
                            EngineCore.storePonderPlan(boardC, side, modeName, candidates, result.depth, result.opening, result.gambit, result.nodes, result.elapsed)
                        end
                    end
                end
            end
        end
        if not ponderAlive() then return end

        if #analysed > 0 then
            local cover = {}
            for _, entry in ipairs(analysed) do
                local top = entry.lines[1].score
                for _, line in ipairs(entry.lines) do
                    if line.score >= top - 30 then
                        cover[line.uci] = (cover[line.uci] or 0) + entry.reply.weight
                    end
                end
            end
            if covered > 0 then
                for uci, weight in pairs(cover) do
                    cover[uci] = weight / covered
                end
            end
            for uci, value in pairs(cover) do
                smooth[uci] = smooth[uci] and (0.5 * smooth[uci] + 0.5 * value) or value
            end
            for uci, value in pairs(smooth) do
                if cover[uci] == nil then
                    smooth[uci] = value * 0.5
                end
            end

            local bestUci, bestValue = nil, 0
            for uci, value in pairs(smooth) do
                if value > bestValue then
                    bestUci, bestValue = uci, value
                end
            end
            local strong = bestUci ~= nil and covered >= 0.55 and bestValue >= 0.62

            local pm = EngineCore.premove
            local previous, prevVs = pm.uci, pm.vsReplyUci
            if committed and not committedConditionalVs then
                local current = smooth[committed] or 0
                if current >= 0.50 and covered >= 0.50 then
                    committedMiss = 0
                    if strong and current < 0.65 and bestUci ~= committed and bestValue >= current + 0.22 then
                        if challenger == bestUci then
                            challengerRounds = challengerRounds + 1
                        else
                            challenger, challengerRounds = bestUci, 1
                        end
                        if challengerRounds >= 2 then
                            committed, challenger, challengerRounds = bestUci, nil, 0
                            committedConditionalVs = nil
                        end
                    else
                        challenger, challengerRounds = nil, 0
                    end
                else
                    committedMiss = committedMiss + 1
                    if committedMiss >= 2 then
                        committed = nil
                    end
                end
            elseif committedConditionalVs then
                committed = nil
                committedConditionalVs = nil
            end
            if not committed and strong then
                committed, committedMiss, challenger, challengerRounds = bestUci, 0, nil, 0
                committedConditionalVs = nil
            end

            -- Expected-reply conditional premove fallback when opponent replies diverge cleanly
            local vsReplyUci = nil
            if not committed and analysed[1] and analysed[1].reply and (analysed[1].reply.weight or 0) >= 0.28 and analysed[1].lines[1] then
                committed = analysed[1].lines[1].uci
                vsReplyUci = EngineCore.normalizeCastlingUci(board, opponent, analysed[1].reply.uci)
                committedConditionalVs = vsReplyUci
            end

            if committed then
                local arrowMove = EngineCore.uciToArrowMove(committed, board, side)
                local piece = board[arrowMove.fromRank] and board[arrowMove.fromRank][arrowMove.fromFile]
                if piece and piece.color == side then
                    pm.move = arrowMove
                    pm.uci = EngineCore.normalizeCastlingUci(board, side, committed)
                    pm.vsReplyUci = vsReplyUci
                    pm.tableData = tableData
                else
                    committed = nil
                    pm.vsReplyUci = nil
                end
            end
            if not committed then
                pm.move, pm.uci, pm.vsReplyUci = nil, nil, nil
            end
            if (pm.uci ~= previous or pm.vsReplyUci ~= prevVs) then
                if EngineCore.refreshPremoveArrow then
                    pcall(EngineCore.refreshPremoveArrow)
                end
                if EngineCore.onPremoveChanged then
                    pcall(EngineCore.onPremoveChanged, pm.uci, pm.vsReplyUci)
                end
            end
        end
        task.wait(0.06)
    end
end

function EngineCore.onOpponentTurn(tableData, board, positionKey, side, modeName)
    if not EngineCore.ponderEnabled or EngineCore.ponderPositionKey == positionKey then
        return
    end
    EngineCore.cancelPonder(false)
    EngineCore.ponderPositionKey = positionKey
    local generation = EngineCore.ponderGeneration
    task.spawn(function()
        task.wait(0.10)
        if not HUB.alive() or generation ~= EngineCore.ponderGeneration or not EngineCore.ponderEnabled then
            return
        end
        local ok, err = pcall(EngineCore.ponderOpponentTurn, generation, tableData, board, side, modeName)
        if not ok then
            warn("[Claude 7 Beast] ponder error: " .. tostring(err))
        end
    end)
end

function EngineCore.ponderPredicted(generation, board, best, side, modeName)
    local function ponderAlive()
        return HUB.alive() and generation == EngineCore.ponderGeneration and EngineCore.ponderEnabled
    end
    local function cancelled()
        return not ponderAlive() or (EngineCore.foregroundWanted or 0) > 0
    end

    local fenA = EngineCore.boardToFen(board, side)
    local fenB = Claude1.applyMove(fenA, moveToCoordinates(best.move))
    local fenC = fenB and Claude1.applyMove(fenB, moveToCoordinates(best.reply))
    if not fenC then
        return
    end
    local nextBoard = best.move._nextBoard or applyMove(board, best.move)
    local boardC = best.reply._nextBoard or applyMove(nextBoard, best.reply)
    local style = EngineCore.enginePreference

    for roundIdx, round in ipairs({ { 0.55, 0.30 }, { 1.25, 0.70 } }) do
        if not ponderAlive() then return end
        local result = EngineCore.claudeSearch(nil, side, {
            fen = fenC,
            timeLimit = round[1], softLimit = round[2],
            multiPV = TOP_MOVE_COUNT, style = style, useBook = false,
            easyMinDepth = 0, qchecks = (roundIdx >= 2), singular = false,
            background = true,
            cancelCheck = cancelled,
            yieldEvery = 0.0014,
            yieldMin = EngineCore.PONDER_YIELD_MIN, yieldMax = EngineCore.PONDER_YIELD_MAX,
        })
        if not ponderAlive() then return end
        if result and result.lines and #result.lines > 0 and not result.cancelled then
            local candidates = EngineCore.claudeLinesToCandidates(boardC, side, result.lines)
            if #candidates > 0 then
                EngineCore.storePonderPlan(boardC, side, modeName, candidates, result.depth, result.opening, result.gambit, result.nodes, result.elapsed)
            end
        end
        task.wait(0.08)
    end
end

function EngineCore.afterFinalDisplay(board, tableData, candidates, searchInfo, side, modeName)
    if not EngineCore.ponderEnabled then
        return
    end
    local best = candidates and candidates[1]
    if not best or not best.reply or not best.move then
        return
    end
    EngineCore.cancelPonder(false)
    local generation = EngineCore.ponderGeneration
    task.spawn(function()
        task.wait(0.12)
        if not HUB.alive() or generation ~= EngineCore.ponderGeneration or not EngineCore.ponderEnabled then
            return
        end
        local ok, err = pcall(EngineCore.ponderPredicted, generation, board, best, side, modeName)
        if not ok then
            warn("[Claude 7 Beast] ponder error: " .. tostring(err))
        end
    end)
end

EngineCore.gameLog = {}
EngineCore.gameLogCount = 0

function EngineCore.logEvent(text)
    table.insert(EngineCore.gameLog, string.format("[%s] %s", os.date("%H:%M:%S"), text))
    while #EngineCore.gameLog > 600 do
        table.remove(EngineCore.gameLog, 1)
    end
end

local function logScore(score, side)
    local own = side == "white" and score or -score
    if math.abs(own) >= MATE_SCORE - 1000 then
        local plies = MATE_SCORE - math.abs(own)
        return (own > 0 and "#" or "-#") .. tostring(math.ceil(plies / 2))
    end
    return string.format("%+.2f", own / 100)
end

function EngineCore.recordAnalysis(board, side, candidates, info, modeName)
    if not candidates or not candidates[1] then
        return
    end
    EngineCore.gameLogCount = EngineCore.gameLogCount + 1
    local clock = side == "white" and BoardTracker.lastWhiteClock or BoardTracker.lastBlackClock
    local alternatives = {}
    for index = 2, #candidates do
        table.insert(alternatives, moveToCoordinates(candidates[index].move) .. "(" .. logScore(candidates[index].score, side) .. ")")
    end
    EngineCore.logEvent(string.format(
        "#%d %s mode=%s style=%s src=%s depth=%s nodes=%s time=%.2fs clock=%s | best %s (%s) | alt %s | opening=%s%s | fen %s",
        EngineCore.gameLogCount, side, tostring(modeName), tostring(EngineCore.enginePreference),
        tostring(info and info.provider or "?"), tostring(info and info.depth or "?"),
        tostring(info and info.nodes or "?"), tonumber(info and info.elapsed) or 0,
        type(clock) == "number" and string.format("%.0fs", clock) or "?",
        moveToCoordinates(candidates[1].move), logScore(candidates[1].score, side),
        #alternatives > 0 and table.concat(alternatives, " ") or "-",
        tostring(info and info.opening or "-"),
        info and info.gambit and (" gambit=" .. info.gambit.name) or "",
        EngineCore.boardToFen(board, side)
    ))
end

function EngineCore.copyGameLog()
    if #EngineCore.gameLog == 0 then
        return false, 0
    end
    local text = "Claude 7 Beast Edition (Chess Club) game log\n" .. table.concat(EngineCore.gameLog, "\n")
    local copied = MobileSupport.tryCopyText(text)
    return copied and true or false, #EngineCore.gameLog
end

local function pieceMatches(board, square, color, kind)
    local file, rank = squareCoordinates(square)
    if not file then
        return false
    end
    local piece = board[rank][file]
    return piece and piece.color == color and piece.kind == kind
end

local function detectOpening(board, sideToMove)
    if not Claude1.isRunning() then
        local fen = EngineCore.boardToFen(board, sideToMove)
        local bookName = Claude1.openingName(fen)
        if bookName then
            return bookName
        end
    end
    local bookDescription = OpeningBook.describePosition(board, sideToMove)
    if bookDescription then
        return bookDescription
    end
    if pieceMatches(board, "e4", "white", "pawn") and pieceMatches(board, "c5", "black", "pawn") then
        return "Sicilian Defense"
    elseif pieceMatches(board, "e4", "white", "pawn") and pieceMatches(board, "e6", "black", "pawn") then
        return "French Defense"
    elseif pieceMatches(board, "e4", "white", "pawn") and pieceMatches(board, "c6", "black", "pawn") then
        return "Caro-Kann Defense"
    elseif pieceMatches(board, "e4", "white", "pawn") and pieceMatches(board, "d5", "black", "pawn") then
        return "Scandinavian Defense"
    elseif pieceMatches(board, "d4", "white", "pawn") and pieceMatches(board, "f6", "black", "knight")
        and pieceMatches(board, "c4", "white", "pawn") and pieceMatches(board, "e6", "black", "pawn")
        and pieceMatches(board, "g3", "white", "pawn") then
        return "Catalan Opening"
    elseif pieceMatches(board, "d4", "white", "pawn") and pieceMatches(board, "f6", "black", "knight")
        and pieceMatches(board, "c4", "white", "pawn") and pieceMatches(board, "e6", "black", "pawn")
        and pieceMatches(board, "b4", "black", "bishop") then
        return "Nimzo-Indian Defense"
    elseif pieceMatches(board, "d4", "white", "pawn") and pieceMatches(board, "f6", "black", "knight")
        and pieceMatches(board, "c4", "white", "pawn") and pieceMatches(board, "g6", "black", "pawn")
        and pieceMatches(board, "d5", "black", "pawn") then
        return "Grunfeld Defense"
    elseif pieceMatches(board, "d4", "white", "pawn") and pieceMatches(board, "d5", "black", "pawn")
        and pieceMatches(board, "c4", "white", "pawn") and pieceMatches(board, "c6", "black", "pawn") then
        return "Slav Defense"
    elseif pieceMatches(board, "d4", "white", "pawn") and pieceMatches(board, "d5", "black", "pawn")
        and pieceMatches(board, "c4", "white", "pawn") then
        return "Queen's Gambit"
    elseif pieceMatches(board, "d4", "white", "pawn") and pieceMatches(board, "f5", "black", "pawn") then
        return "Dutch Defense"
    elseif pieceMatches(board, "e4", "white", "pawn") and pieceMatches(board, "e5", "black", "pawn")
        and pieceMatches(board, "f4", "white", "pawn") then
        return "King's Gambit"
    elseif pieceMatches(board, "e4", "white", "pawn") and pieceMatches(board, "e5", "black", "pawn")
        and pieceMatches(board, "c3", "white", "knight") then
        return "Vienna Game"
    elseif pieceMatches(board, "e4", "white", "pawn") and pieceMatches(board, "e5", "black", "pawn")
        and pieceMatches(board, "f3", "white", "knight") and pieceMatches(board, "f6", "black", "knight") then
        return "Petrov's Defense"
    elseif pieceMatches(board, "e4", "white", "pawn") and pieceMatches(board, "e5", "black", "pawn")
        and pieceMatches(board, "f3", "white", "knight") and pieceMatches(board, "c6", "black", "knight")
        and pieceMatches(board, "b5", "white", "bishop") then
        return "Ruy Lopez"
    elseif pieceMatches(board, "e4", "white", "pawn") and pieceMatches(board, "e5", "black", "pawn")
        and pieceMatches(board, "f3", "white", "knight") and pieceMatches(board, "c6", "black", "knight")
        and pieceMatches(board, "c4", "white", "bishop") then
        return "Italian Game"
    elseif pieceMatches(board, "e4", "white", "pawn") and pieceMatches(board, "e5", "black", "pawn")
        and pieceMatches(board, "f3", "white", "knight") and pieceMatches(board, "c6", "black", "knight")
        and pieceMatches(board, "d4", "white", "pawn") then
        return "Scotch Game"
    elseif pieceMatches(board, "d4", "white", "pawn") and pieceMatches(board, "f3", "white", "knight")
        and pieceMatches(board, "f4", "white", "bishop") then
        return "London System"
    elseif pieceMatches(board, "d4", "white", "pawn") and pieceMatches(board, "c4", "white", "pawn")
        and pieceMatches(board, "f6", "black", "knight") and pieceMatches(board, "g6", "black", "pawn") then
        return "King's Indian Defense"
    elseif pieceMatches(board, "c4", "white", "pawn") then
        return "English Opening"
    elseif pieceMatches(board, "f3", "white", "knight") and pieceMatches(board, "d5", "black", "pawn") then
        return "Reti Opening"
    elseif pieceMatches(board, "e4", "white", "pawn") and pieceMatches(board, "e5", "black", "pawn") then
        return "King's Pawn Game"
    elseif pieceMatches(board, "d4", "white", "pawn") and pieceMatches(board, "d5", "black", "pawn") then
        return "Queen's Pawn Game"
    end
    return "Custom / Middlegame Position"
end
local function pieceDescription(piece, file, rank) return
string.upper(piece.kind) .. " on " .. string.upper(squareName(file,
rank)) end

local function scanThreats(board, selectedSide) local enemy =
opposite(selectedSide) local attacked = {} local hanging = {} local
targets = {}

    for rank = 1, 8 do
        for file = 1, 8 do
            local piece = board[rank][file]
            if piece then
                if piece.color == selectedSide then
                    local underAttack = isSquareAttacked(board, file, rank, enemy)
                    if underAttack then
                        table.insert(attacked, {
                            value = PIECE_VALUES[piece.kind],
                            text = pieceDescription(piece, file, rank),
                        })

                        local defended = isSquareAttacked(board, file, rank, selectedSide)
                        if not defended then
                            table.insert(hanging, {
                                value = PIECE_VALUES[piece.kind],
                                text = pieceDescription(piece, file, rank),
                            })
                        end
                    end
                elseif isSquareAttacked(board, file, rank, selectedSide) then
                    table.insert(targets, {
                        value = PIECE_VALUES[piece.kind],
                        text = pieceDescription(piece, file, rank),
                    })
                end
            end
        end
    end

    local function sortByValue(list)
        table.sort(list, function(first, second)
            return first.value > second.value
        end)
    end

    sortByValue(attacked)
    sortByValue(hanging)
    sortByValue(targets)

    local bestCapture = nil
    local bestCaptureGain = -math.huge

    for _, move in ipairs(generateLegalMoves(board, selectedSide)) do
        if move.capture then
            local gain = (PIECE_VALUES[move.capture.kind] or 0)
                - (PIECE_VALUES[move.piece.kind] or 0) * 0.18

            if gain > bestCaptureGain then
                bestCaptureGain = gain
                bestCapture = move
            end
        end
    end

    return {
        inCheck = isKingInCheck(board, selectedSide),
        attacked = attacked,
        hanging = hanging,
        targets = targets,
        bestCapture = bestCapture,
    }

end

local function summarizeThreatList(list, emptyText) if #list == 0 then
return emptyText end

    local lines = {}
    for index = 1, math.min(4, #list) do
        table.insert(lines, "• " .. list[index].text)
    end

    if #list > 4 then
        table.insert(lines, "+ " .. tostring(#list - 4) .. " more")
    end

    return table.concat(lines, "\n")

end

EngineCore._fx = {
    sourceHighlight = nil,
    destinationHighlight = nil,
    sourcePulse = nil,
    destinationPulse = nil,
    arrowStart = nil,
    arrowEnd = nil,
    arrowBeam = nil,
    board2DEffects = { source = nil, destination = nil, sourcePulse = nil, destinationPulse = nil },
}

local highlightsEnabled = true local arrowEnabled = true

local function createHighlightPart(name, color) local part =
Instance.new("Part") part.Name = name part.Anchored = true
part.CanCollide = false part.CanTouch = false part.CanQuery = false
part.CastShadow = false part.Material = Enum.Material.Neon part.Color =
color part.Transparency = 1 part.Size = Vector3.new(1, 0.07, 1)
part.Parent = Workspace return part end

local function createArrowNode(name) local part = Instance.new("Part")
part.Name = name part.Anchored = true part.CanCollide = false
part.CanTouch = false part.CanQuery = false part.Transparency = 1
part.Size = Vector3.new(0.1, 0.1, 0.1) part.Parent = Workspace

    local attachment = Instance.new("Attachment")
    attachment.Name = "ArrowAttachment"
    attachment.Parent = part

    return part, attachment

end

local function ensureBoardEffects() if not EngineCore._fx.sourceHighlight or not
EngineCore._fx.sourceHighlight.Parent then EngineCore._fx.sourceHighlight = createHighlightPart(
"TwitchysHub_SourceHighlight", THEME.source ) end

    if not EngineCore._fx.destinationHighlight or not EngineCore._fx.destinationHighlight.Parent then
        EngineCore._fx.destinationHighlight = createHighlightPart(
            "TwitchysHub_DestinationHighlight",
            THEME.destination
        )
    end

    if not EngineCore._fx.arrowStart or not EngineCore._fx.arrowStart.Parent then
        local startAttachment
        EngineCore._fx.arrowStart, startAttachment = createArrowNode("TwitchysHub_ArrowStart")

        local endAttachment
        EngineCore._fx.arrowEnd, endAttachment = createArrowNode("TwitchysHub_ArrowEnd")

        EngineCore._fx.arrowBeam = Instance.new("Beam")
        EngineCore._fx.arrowBeam.Name = "MoveArrow"
        EngineCore._fx.arrowBeam.Attachment0 = startAttachment
        EngineCore._fx.arrowBeam.Attachment1 = endAttachment
        EngineCore._fx.arrowBeam.FaceCamera = true
        EngineCore._fx.arrowBeam.Width0 = 0.22
        EngineCore._fx.arrowBeam.Width1 = 0.10
        EngineCore._fx.arrowBeam.LightEmission = 1
        EngineCore._fx.arrowBeam.LightInfluence = 0
        EngineCore._fx.arrowBeam.Color = ColorSequence.new(THEME.accent2, THEME.destination)
        EngineCore._fx.arrowBeam.Transparency = NumberSequence.new(0.12)
        EngineCore._fx.arrowBeam.Enabled = false
        EngineCore._fx.arrowBeam.Parent = EngineCore._fx.arrowStart
    end

end

local function stopEffectTweens() if EngineCore._fx.sourcePulse then
EngineCore._fx.sourcePulse:Cancel() EngineCore._fx.sourcePulse = nil end if EngineCore._fx.destinationPulse then
EngineCore._fx.destinationPulse:Cancel() EngineCore._fx.destinationPulse = nil end if
EngineCore._fx.board2DEffects.sourcePulse then EngineCore._fx.board2DEffects.sourcePulse:Cancel()
EngineCore._fx.board2DEffects.sourcePulse = nil end if EngineCore._fx.board2DEffects.destinationPulse
then EngineCore._fx.board2DEffects.destinationPulse:Cancel()
EngineCore._fx.board2DEffects.destinationPulse = nil end end

local function clear2DBoardEffects() for _, key in ipairs({ "source",
"destination" }) do local overlay = EngineCore._fx.board2DEffects[key] if overlay then
overlay:Destroy() EngineCore._fx.board2DEffects[key] = nil end end end

local function find2DBoardSquare(name)
    local boardGui = PlayerGui:FindFirstChild("2DBoard")
    if not boardGui then
        return nil
    end
    local lowerName = string.lower(name)
    EngineCore.board2DSquareCache = EngineCore.board2DSquareCache or setmetatable({}, { __mode = "k" })
    local perGui = EngineCore.board2DSquareCache[boardGui]
    if not perGui then
        perGui = {}
        EngineCore.board2DSquareCache[boardGui] = perGui
    end
    local cached = perGui[lowerName]
    if cached and cached:IsDescendantOf(boardGui) then
        return cached
    end
    local upperName = string.upper(name)
    local main = boardGui:FindFirstChild("Main")
    local boardFolder = main and main:FindFirstChild("Board")
    if boardFolder then
        local direct = boardFolder:FindFirstChild(lowerName) or boardFolder:FindFirstChild(upperName)
        if direct and direct:IsA("GuiObject") then
            perGui[lowerName] = direct
            return direct
        end
    end
    local square = boardGui:FindFirstChild(lowerName, true) or boardGui:FindFirstChild(upperName, true)
    if square and square:IsA("GuiObject") then
        perGui[lowerName] = square
        return square
    end
    return nil
end

local function create2DBoardHighlight(square, name, color, transparency)
if not square then return nil end

    local overlay = Instance.new("Frame")
    overlay.Name = name
    overlay.BackgroundColor3 = color
    overlay.BackgroundTransparency = transparency
    overlay.BorderSizePixel = 0
    overlay.Position = UDim2.fromScale(0, 0)
    overlay.Size = UDim2.fromScale(1, 1)
    overlay.ZIndex = math.max(50, square.ZIndex + 20)
    overlay.Parent = square

    local stroke = Instance.new("UIStroke")
    stroke.Color = color
    stroke.Transparency = 0.08
    stroke.Thickness = 3
    stroke.Parent = overlay

    return overlay

end

local function show2DBoardEffects(fromSquare, toSquare)
clear2DBoardEffects()

    if not highlightsEnabled then
        return
    end

    local sourceSquare = find2DBoardSquare(fromSquare)
    local destinationSquare = find2DBoardSquare(toSquare)

    EngineCore._fx.board2DEffects.source = create2DBoardHighlight(
        sourceSquare,
        "TwitchysHub_2DSourceHighlight",
        THEME.source,
        0.48
    )
    EngineCore._fx.board2DEffects.destination = create2DBoardHighlight(
        destinationSquare,
        "TwitchysHub_2DDestinationHighlight",
        THEME.destination,
        0.40
    )

    if EngineCore._fx.board2DEffects.source then
        EngineCore._fx.board2DEffects.sourcePulse = TweenService:Create(
            EngineCore._fx.board2DEffects.source,
            TweenInfo.new(0.68, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
            { BackgroundTransparency = 0.67 }
        )
        EngineCore._fx.board2DEffects.sourcePulse:Play()
    end

    if EngineCore._fx.board2DEffects.destination then
        EngineCore._fx.board2DEffects.destinationPulse = TweenService:Create(
            EngineCore._fx.board2DEffects.destination,
            TweenInfo.new(0.58, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
            { BackgroundTransparency = 0.61 }
        )
        EngineCore._fx.board2DEffects.destinationPulse:Play()
    end

end

local function hideBoardEffects() stopEffectTweens()
clear2DBoardEffects() EngineCore.hideRankedMoveArrows()

    if EngineCore._fx.sourceHighlight then
        EngineCore._fx.sourceHighlight.Transparency = 1
    end
    if EngineCore._fx.destinationHighlight then
        EngineCore._fx.destinationHighlight.Transparency = 1
    end
    if EngineCore._fx.arrowBeam then
        EngineCore._fx.arrowBeam.Enabled = false
    end

end

local function positionHighlight(highlight, squareEntry) if not
highlight or not squareEntry then return false end

    local part = squareEntry.visualPart or getVisualPart(squareEntry.object)
    if not part then
        return false
    end

    highlight.Size = Vector3.new(
        math.max(part.Size.X * 0.91, 0.2),
        0.075,
        math.max(part.Size.Z * 0.91, 0.2)
    )

    highlight.CFrame = part.CFrame * CFrame.new(0, part.Size.Y / 2 + 0.05, 0)
    return true

end

local function squareTopPosition(squareEntry) if not squareEntry then
return nil end

    local part = squareEntry.visualPart or getVisualPart(squareEntry.object)
    if not part then
        return squareEntry.position + Vector3.new(0, 0.35, 0)
    end

    return (part.CFrame * CFrame.new(0, part.Size.Y / 2 + 0.26, 0)).Position

end

function EngineCore.ensureRankedArrowObjects() for index = 1,
TOP_MOVE_COUNT + 1 do local entry = EngineCore.rankedArrows[index] if not
entry or not entry.start or not entry.start.Parent or not entry.finish
or not entry.finish.Parent or not entry.beam or not entry.beam.Parent
then

            local startPart, startAttachment = createArrowNode(
                "TwitchysHub_RankedArrowStart" .. tostring(index)
            )
            local endPart, endAttachment = createArrowNode(
                "TwitchysHub_RankedArrowEnd" .. tostring(index)
            )

            local beam = Instance.new("Beam")
            beam.Name = "RankedMoveArrow" .. tostring(index)
            beam.Attachment0 = startAttachment
            beam.Attachment1 = endAttachment
            beam.FaceCamera = true
            beam.Width0 = index == 1 and 0.26 or (index == 2 and 0.20 or 0.16)
            beam.Width1 = index == 1 and 0.12 or (index == 2 and 0.09 or 0.07)
            beam.LightEmission = 1
            beam.LightInfluence = 0
            beam.Transparency = NumberSequence.new(index == 1 and 0.06 or 0.18)
            beam.Enabled = false
            beam.Parent = startPart

            EngineCore.rankedArrows[index] = {
                start = startPart,
                finish = endPart,
                beam = beam,
            }
        end
    end

    local overlay = PlayerGui:FindFirstChild("Claude6Gemini_Ranked2DArrows")
    if not overlay then
        overlay = Instance.new("ScreenGui")
        overlay.Name = "Claude6Gemini_Ranked2DArrows"
        overlay.ResetOnSpawn = false
        overlay.IgnoreGuiInset = false
        overlay.DisplayOrder = 1490
        overlay.ZIndexBehavior = Enum.ZIndexBehavior.Global
        overlay.Parent = PlayerGui
    end
    overlay.Enabled = EngineCore.windowFocused ~= false
    EngineCore.ranked2DOverlay = overlay

end

function EngineCore.clearRanked2DOverlay()
    local overlay = EngineCore.ranked2DOverlay or PlayerGui:FindFirstChild("Claude6Gemini_Ranked2DArrows")
    if overlay then
        overlay:ClearAllChildren()
    end
end

function EngineCore.hideRankedMoveArrows()
    for _, entry in ipairs(EngineCore.rankedArrows) do
        if entry.beam then
            entry.beam.Enabled = false
        end
        if entry.billboard then
            entry.billboard.Enabled = false
        end
    end
    EngineCore.clearRanked2DOverlay()
end

function EngineCore.isGuiObjectVisibleOnScreen(object) if
EngineCore.windowFocused == false or (EngineCore.suspend2DArrowsUntil
and os.clock() < EngineCore.suspend2DArrowsUntil) then return false end

    if not object or not object:IsA("GuiObject") then
        return false
    end

    local current = object
    while current and current ~= PlayerGui do
        if current:IsA("GuiObject") and not current.Visible then
            return false
        end
        if current:IsA("LayerCollector") and not current.Enabled then
            return false
        end
        current = current.Parent
    end

    local size = object.AbsoluteSize
    local position = object.AbsolutePosition
    if size.X <= 1 or size.Y <= 1 then
        return false
    end

    local camera = Workspace.CurrentCamera
    local viewport = camera and camera.ViewportSize
    if viewport then
        if position.X + size.X <= 0
            or position.Y + size.Y <= 0
            or position.X >= viewport.X
            or position.Y >= viewport.Y then
            return false
        end
    end

    return true

end

EngineCore.PREMOVE_COLOR = Color3.fromRGB(236, 64, 56)

-- Validates both squares and returns screen geometry for a 2D arrow, or nil.
function EngineCore.arrowGeometry(fromSquare, toSquare)
    if not EngineCore.ranked2DOverlay or not fromSquare or not toSquare then
        return nil
    end

    -- The 2D chessboard stays in PlayerGui while hidden during normal 3D play and can keep stale
    -- AbsolutePosition values. Draw only when both squares and every ancestor are really visible.
    if not EngineCore.isGuiObjectVisibleOnScreen(fromSquare)
        or not EngineCore.isGuiObjectVisibleOnScreen(toSquare) then
        return nil
    end

    local fromSize = fromSquare.AbsoluteSize
    local toSize = toSquare.AbsoluteSize
    local smallest = math.min(fromSize.X, fromSize.Y, toSize.X, toSize.Y)
    local largest = math.max(fromSize.X, fromSize.Y, toSize.X, toSize.Y)

    -- transient mixed geometry after alt-tab / resize would draw a huge diagonal: reject it
    if smallest <= 1 or largest / smallest > 1.35 then
        return nil
    end

    local startPosition = fromSquare.AbsolutePosition + fromSize / 2
    local endPosition = toSquare.AbsolutePosition + toSize / 2
    local delta = endPosition - startPosition
    local length = delta.Magnitude
    if length < 8 then
        return nil
    end

    local averageSquareSize = (fromSize.X + fromSize.Y + toSize.X + toSize.Y) / 4
    local fromFile, fromRank = squareCoordinates(fromSquare.Name)
    local toFile, toRank = squareCoordinates(toSquare.Name)
    if fromFile and toFile then
        local gridDistance = math.sqrt(
            (toFile - fromFile) * (toFile - fromFile) + (toRank - fromRank) * (toRank - fromRank)
        )
        local expectedLength = gridDistance * averageSquareSize
        if expectedLength > 0 and (length < expectedLength * 0.58 or length > expectedLength * 1.55) then
            return nil
        end
    end

    return startPosition, endPosition, delta, length, math.deg(math.atan2(delta.Y, delta.X)), averageSquareSize
end

local function arrowFrame(parent, name, center, width, height, angle, color, transparency, zIndex)
    local frame = Instance.new("Frame")
    frame.Name = name
    frame.AnchorPoint = Vector2.new(0.5, 0.5)
    frame.Position = UDim2.fromOffset(center.X, center.Y)
    frame.Size = UDim2.fromOffset(width, height)
    frame.Rotation = angle or 0
    frame.BackgroundColor3 = color
    frame.BackgroundTransparency = transparency
    frame.BorderSizePixel = 0
    frame.ZIndex = zIndex
    frame.Parent = parent
    return frame
end

local function roundFrame(frame, radius)
    local corner = Instance.new("UICorner")
    corner.CornerRadius = radius or UDim.new(1, 0)
    corner.Parent = frame
    return corner
end

-- index 1..3 = ranked best / second / third, index 4 = premove (dashed red)
function EngineCore.create2DRankedArrow(index, fromSquare, toSquare, color)
    local startPosition, endPosition, delta, length, angle, square = EngineCore.arrowGeometry(fromSquare, toSquare)
    if not startPosition then
        return
    end

    local overlay = EngineCore.ranked2DOverlay
    local premove = index == 4
    local direction = delta / length
    local weights = { 0.17, 0.135, 0.11, 0.12 }
    local thickness = math.max(5, square * weights[index])
    local headSize = thickness * 3.0
    local z = 80 + index * 8

    local tailPosition = startPosition + direction * (square * 0.22)
    local tipPosition = endPosition - direction * (square * 0.05)
    local shaftEnd = tipPosition - direction * (headSize * 0.62)
    local shaftLength = math.max(6, (shaftEnd - tailPosition).Magnitude)
    local shaftCenter = (tailPosition + shaftEnd) / 2

    -- soft landing disc on the destination square (best move and premove only)
    if index == 1 or premove then
        local disc = arrowFrame(overlay, "ArrowTarget" .. index, endPosition, square * 0.80, square * 0.80, 0, color, 0.80, z - 3)
        roundFrame(disc)
        if premove then
            disc.BackgroundTransparency = 1
            local ring = Instance.new("UIStroke")
            ring.Color = color
            ring.Thickness = 2.5
            ring.Transparency = 0.15
            ring.Parent = disc
        end
    end

    -- drop shadow
    local shadow = arrowFrame(overlay, "ArrowShadow" .. index, shaftCenter + Vector2.new(0, 2), shaftLength + 4, thickness + 5, angle, Color3.new(0, 0, 0), 0.78, z - 2)
    roundFrame(shadow)

    if premove then
        -- dashed shaft: clearly different from the solid engine arrows
        local dash = thickness * 2.6
        local gap = thickness * 1.5
        local count = math.max(1, math.floor((shaftLength + gap) / (dash + gap)))
        local used = count * dash + (count - 1) * gap
        local first = tailPosition + direction * ((shaftLength - used) / 2)
        for step = 0, count - 1 do
            local center = first + direction * (step * (dash + gap) + dash / 2)
            local piece = arrowFrame(overlay, "ArrowDash" .. step, center, dash, thickness, angle, color, 0.04, z)
            roundFrame(piece)
        end
    else
        local shaft = arrowFrame(overlay, "ArrowShaft" .. index, shaftCenter, shaftLength, thickness, angle, color, index == 1 and 0.02 or 0.14, z)
        roundFrame(shaft)
        local gradient = Instance.new("UIGradient")
        gradient.Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.55),
            NumberSequenceKeypoint.new(0.55, 0.10),
            NumberSequenceKeypoint.new(1, 0),
        })
        gradient.Parent = shaft
        local outline = Instance.new("UIStroke")
        outline.Color = Color3.new(0, 0, 0)
        outline.Thickness = 1
        outline.Transparency = 0.65
        outline.Parent = shaft
    end

    -- arrow head (with its own shadow)
    local headCenter = tipPosition - direction * (headSize * 0.42)
    for pass = 1, 2 do
        local head = Instance.new("TextLabel")
        head.Name = "ArrowHead" .. index .. "_" .. pass
        head.AnchorPoint = Vector2.new(0.5, 0.5)
        head.Position = UDim2.fromOffset(headCenter.X + (pass == 1 and 2 or 0), headCenter.Y + (pass == 1 and 2 or 0))
        head.Size = UDim2.fromOffset(headSize, headSize)
        head.BackgroundTransparency = 1
        head.Font = Enum.Font.GothamBold
        head.Text = "▶"
        head.TextColor3 = pass == 1 and Color3.new(0, 0, 0) or color
        head.TextTransparency = pass == 1 and 0.72 or 0
        head.TextSize = math.max(18, headSize * 1.25)
        head.Rotation = angle
        head.ZIndex = z + pass
        head.Parent = overlay
    end

    -- origin ring
    local ring = arrowFrame(overlay, "ArrowOrigin" .. index, startPosition, square * 0.34, square * 0.34, 0, color, 1, z + 1)
    roundFrame(ring)
    local ringStroke = Instance.new("UIStroke")
    ringStroke.Color = color
    ringStroke.Thickness = 2.5
    ringStroke.Transparency = 0.12
    ringStroke.Parent = ring

    if premove then
        local pm = EngineCore.premove
        local pmText = (pm and pm.vsReplyUci) and ("PRE vs " .. pm.vsReplyUci) or "PREMOVE"
        local pill = arrowFrame(overlay, "ArrowPremoveTag", endPosition + Vector2.new(0, -square * 0.50), math.max(60, #pmText * 6.4 + 12), 16, 0, color, 0.05, z + 4)
        roundFrame(pill)
        local label = Instance.new("TextLabel")
        label.BackgroundTransparency = 1
        label.Size = UDim2.fromScale(1, 1)
        label.Font = Enum.Font.GothamBold
        label.Text = pmText
        label.TextColor3 = Color3.new(1, 1, 1)
        label.TextSize = 9
        label.ZIndex = z + 5
        label.Parent = pill
    else
        local badge = arrowFrame(overlay, "ArrowBadge" .. index, endPosition + Vector2.new(square * 0.27, -square * 0.27), square * 0.30, square * 0.30, 0, color, 0.04, z + 4)
        roundFrame(badge)
        local badgeStroke = Instance.new("UIStroke")
        badgeStroke.Color = Color3.new(0, 0, 0)
        badgeStroke.Thickness = 1
        badgeStroke.Transparency = 0.55
        badgeStroke.Parent = badge
        local label = Instance.new("TextLabel")
        label.BackgroundTransparency = 1
        label.Size = UDim2.fromScale(1, 1)
        label.Font = Enum.Font.GothamBold
        label.Text = tostring(index)
        label.TextColor3 = Color3.new(0.06, 0.06, 0.08)
        label.TextSize = math.max(10, square * 0.20)
        label.ZIndex = z + 5
        label.Parent = badge
    end
end

-- red dashed premove arrow (only while Pondering + Premove are on and a premove is proposed)
function EngineCore.drawPremoveArrow(tableData)
    local pm = EngineCore.premove
    if not (EngineCore.premoveEnabled and EngineCore.ponderEnabled and pm and pm.move) then
        return
    end

    local move = pm.move
    local fromName, toName = EngineCore.resolveArrowSquares(move, lastBoard)
    if not fromName or not toName or fromName == toName then
        return
    end

    local entry = EngineCore.rankedArrows[4]
    if entry and tableData.squares then
        local startPosition = squareTopPosition(tableData.squares[fromName])
        local endPosition = squareTopPosition(tableData.squares[toName])
        if startPosition and endPosition then
            entry.start.Position = startPosition
            entry.finish.Position = endPosition
            entry.beam.Color = ColorSequence.new(EngineCore.PREMOVE_COLOR)
            entry.beam.Enabled = true

            local pmText = pm.vsReplyUci and ("PRE vs " .. pm.vsReplyUci) or "PREMOVE"
            local bb = entry.billboard
            if not bb or not bb.Parent then
                bb = Instance.new("BillboardGui")
                bb.Name = "PremoveTagBillboard"
                bb.AlwaysOnTop = true
                bb.StudsOffset = Vector3.new(0, 1.35, 0)
                bb.Adornee = entry.finish
                bb.Parent = entry.finish
                local bg = Instance.new("Frame")
                bg.Name = "Pill"
                bg.Size = UDim2.fromScale(1, 1)
                bg.BackgroundColor3 = Color3.fromRGB(28, 16, 18)
                bg.BackgroundTransparency = 0.08
                bg.BorderSizePixel = 0
                bg.Parent = bb
                local corner = Instance.new("UICorner")
                corner.CornerRadius = UDim.new(1, 0)
                corner.Parent = bg
                local stroke = Instance.new("UIStroke")
                stroke.Color = EngineCore.PREMOVE_COLOR
                stroke.Thickness = 1.6
                stroke.Parent = bg
                local lbl = Instance.new("TextLabel")
                lbl.Name = "Label"
                lbl.Size = UDim2.fromScale(1, 1)
                lbl.BackgroundTransparency = 1
                lbl.Font = Enum.Font.GothamBold
                lbl.TextColor3 = Color3.new(1, 1, 1)
                lbl.TextSize = 11
                lbl.Parent = bg
                entry.billboard = bb
            end
            local pillW = math.max(66, #pmText * 6.8 + 14)
            bb.Size = UDim2.fromOffset(pillW, 18)
            local lbl = bb:FindFirstChild("Pill") and bb.Pill:FindFirstChild("Label")
            if lbl then
                lbl.Text = pmText
            end
            bb.Enabled = true
        end
    end

    EngineCore.create2DRankedArrow(
        4,
        find2DBoardSquare(fromName),
        find2DBoardSquare(toName),
        EngineCore.PREMOVE_COLOR
    )
end


-- opening / gambit tag shown directly above the piece that makes the key move (2D boards)
function EngineCore.drawOpeningTag(tableData)
    local tag = EngineCore.openingTag
    local overlay = EngineCore.ranked2DOverlay
    if not tag or not tag.uci or not overlay then
        return
    end
    local square = find2DBoardSquare(string.sub(tag.uci, 1, 2))
    if not square or not EngineCore.isGuiObjectVisibleOnScreen(square) then
        return
    end
    local size = square.AbsoluteSize
    local center = square.AbsolutePosition + size / 2
    local color = tag.warm and Color3.fromRGB(217, 119, 87) or Color3.fromRGB(122, 162, 247)
    local width = math.max(84, #tag.text * 6.4 + 16)
    local pill = arrowFrame(overlay, "OpeningTag", center + Vector2.new(0, -size.Y * 0.66), width, 18, 0, color, 0.06, 160)
    roundFrame(pill)
    local stroke = Instance.new("UIStroke")
    stroke.Color = Color3.new(0, 0, 0)
    stroke.Thickness = 1
    stroke.Transparency = 0.5
    stroke.Parent = pill
    local label = Instance.new("TextLabel")
    label.BackgroundTransparency = 1
    label.Size = UDim2.fromScale(1, 1)
    label.Font = Enum.Font.GothamBold
    label.Text = tag.text
    label.TextColor3 = Color3.new(0.07, 0.06, 0.08)
    label.TextSize = 10
    label.ZIndex = 161
    label.Parent = pill
end

function EngineCore.showRankedMoveArrows(tableData, candidates)
    EngineCore.hideRankedMoveArrows()
    if not tableData then
        return
    end

    EngineCore.ensureRankedArrowObjects()
    if arrowEnabled then
        candidates = candidates or {}
        local colors = { THEME.success, THEME.accent2, THEME.warning }
        local multi = EngineCore.multiArrowEnabled and not EngineCore.bestMoveOnly
        local limit = multi and math.min(TOP_MOVE_COUNT, #candidates) or math.min(1, #candidates)

        for index = 1, limit do
            local candidate = candidates[index]
            local move = candidate and candidate.move
            local entry = EngineCore.rankedArrows[index]
            if move and entry then
                local fromName, toName = EngineCore.resolveArrowSquares(move, lastBoard)
                if fromName and toName and fromName ~= toName then
                    local color = colors[index]

                    -- 3D beams for ranked arrows (the single best-move beam is drawn by showMoveEffects)
                    if multi then
                        local startPosition = squareTopPosition(tableData.squares[fromName])
                        local endPosition = squareTopPosition(tableData.squares[toName])
                        if startPosition and endPosition then
                            entry.start.Position = startPosition
                            entry.finish.Position = endPosition
                            entry.beam.Color = ColorSequence.new(color)
                            entry.beam.Enabled = true
                        end
                    end

                    EngineCore.create2DRankedArrow(
                        index,
                        find2DBoardSquare(fromName),
                        find2DBoardSquare(toName),
                        color
                    )
                end
            end
        end
        EngineCore.drawOpeningTag(tableData)
    end

    EngineCore.drawPremoveArrow(tableData)
end

local function showMoveEffects(tableData, move)
    ensureBoardEffects()
    stopEffectTweens()

    local fromSquare, toSquare = EngineCore.resolveArrowSquares(move, lastBoard)
    if not fromSquare or not toSquare then
        return
    end
    local fromEntry = tableData.squares[fromSquare]
    local toEntry = tableData.squares[toSquare]

    show2DBoardEffects(fromSquare, toSquare)

    if highlightsEnabled then
        local sourceReady = positionHighlight(EngineCore._fx.sourceHighlight, fromEntry)
        local destinationReady = positionHighlight(EngineCore._fx.destinationHighlight, toEntry)

        if sourceReady then
            EngineCore._fx.sourceHighlight.Transparency = 0.20
            EngineCore._fx.sourcePulse = TweenService:Create(
                EngineCore._fx.sourceHighlight,
                TweenInfo.new(0.68, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
                { Transparency = 0.60 }
            )
            EngineCore._fx.sourcePulse:Play()
        end

        if destinationReady then
            EngineCore._fx.destinationHighlight.Transparency = 0.13
            EngineCore._fx.destinationPulse = TweenService:Create(
                EngineCore._fx.destinationHighlight,
                TweenInfo.new(0.58, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
                { Transparency = 0.49 }
            )
            EngineCore._fx.destinationPulse:Play()
        end
    else
        EngineCore._fx.sourceHighlight.Transparency = 1
        EngineCore._fx.destinationHighlight.Transparency = 1
    end

    if arrowEnabled and not EngineCore.multiArrowEnabled and fromEntry and toEntry and fromSquare ~= toSquare then
        local startPosition = squareTopPosition(fromEntry)
        local endPosition = squareTopPosition(toEntry)

        if startPosition and endPosition then
            EngineCore._fx.arrowStart.Position = startPosition
            EngineCore._fx.arrowEnd.Position = endPosition
            EngineCore._fx.arrowBeam.Enabled = true
        end
    elseif EngineCore._fx.arrowBeam then
        EngineCore._fx.arrowBeam.Enabled = false
    end

end

-- ============================================================================
-- Claude 7 Beast Edition (Chess Club): Pure-Luau FEN/SAN/2D Overlay Helpers,
-- Docked Live 2D Eval Bar, FairPlay Layer, ReviewAnimator, & Stockfish ReviewSystem
-- ============================================================================
do
    local FEN_CHAR_MAP = {
        p = { color = "black", kind = "pawn" },
        n = { color = "black", kind = "knight" },
        b = { color = "black", kind = "bishop" },
        r = { color = "black", kind = "rook" },
        q = { color = "black", kind = "queen" },
        k = { color = "black", kind = "king" },
        P = { color = "white", kind = "pawn" },
        N = { color = "white", kind = "knight" },
        B = { color = "white", kind = "bishop" },
        R = { color = "white", kind = "rook" },
        Q = { color = "white", kind = "queen" },
        K = { color = "white", kind = "king" },
    }
    local PIECE_SYMBOLS = { pawn = "p", knight = "n", bishop = "b", rook = "r", queen = "q", king = "k" }

    function EngineCore.fenToBoardState(fen)
        local board = createEmptyBoard()
        if type(fen) ~= "string" or fen == "" then
            return nil, nil
        end
        local fields = {}
        for tok in string.gmatch(fen, "%S+") do
            table.insert(fields, tok)
        end
        local placement = fields[1]
        if not placement then
            return nil, nil
        end
        local rank = 8
        local pieceCount = 0
        for rowStr in string.gmatch(placement, "[^/]+") do
            if rank < 1 then break end
            local file = 1
            for i = 1, #rowStr do
                local ch = string.sub(rowStr, i, i)
                local skip = tonumber(ch)
                if skip then
                    file += skip
                else
                    local info = FEN_CHAR_MAP[ch]
                    if info and file >= 1 and file <= 8 then
                        board[rank][file] = { color = info.color, kind = info.kind }
                        pieceCount += 1
                    end
                    file += 1
                end
            end
            rank -= 1
        end
        local castStr = fields[3] or "-"
        local meta = {
            turn = (fields[2] == "b") and "black" or "white",
            castling = {
                K = string.find(castStr, "K", 1, true) ~= nil,
                Q = string.find(castStr, "Q", 1, true) ~= nil,
                k = string.find(castStr, "k", 1, true) ~= nil,
                q = string.find(castStr, "q", 1, true) ~= nil,
            },
            enPassant = (fields[4] and fields[4] ~= "-") and string.lower(fields[4]) or nil,
            halfmove = tonumber(fields[5]) or 0,
            fullmove = tonumber(fields[6]) or 1,
            pieceCount = pieceCount,
        }
        return board, meta
    end

    function EngineCore.boardStateToFen(board, meta)
        local rows = {}
        for rank = 8, 1, -1 do
            local row = {}
            local emptyCount = 0
            for file = 1, 8 do
                local piece = board[rank][file]
                if not piece then
                    emptyCount += 1
                else
                    if emptyCount > 0 then
                        table.insert(row, tostring(emptyCount))
                        emptyCount = 0
                    end
                    local sym = PIECE_SYMBOLS[piece.kind] or "p"
                    if piece.color == "white" then
                        sym = string.upper(sym)
                    end
                    table.insert(row, sym)
                end
            end
            if emptyCount > 0 then
                table.insert(row, tostring(emptyCount))
            end
            table.insert(rows, table.concat(row))
        end
        local c = meta.castling or {}
        local cast = ""
        if c.K then cast ..= "K" end
        if c.Q then cast ..= "Q" end
        if c.k then cast ..= "k" end
        if c.q then cast ..= "q" end
        if cast == "" then cast = "-" end
        return table.concat(rows, "/")
            .. " " .. (meta.turn == "black" and "b" or "w")
            .. " " .. cast
            .. " " .. (meta.enPassant or "-")
            .. " " .. tostring(meta.halfmove or 0)
            .. " " .. tostring(meta.fullmove or 1)
    end

    local function withBoardTrackerState(board, meta, fn)
        local savedK, savedQ, savedk, savedq = BoardTracker.castling.K, BoardTracker.castling.Q, BoardTracker.castling.k, BoardTracker.castling.q
        local savedEp = BoardTracker.enPassantSquare
        local savedHash = BoardTracker.currentPieceHash
        BoardTracker.castling.K = meta.castling.K == true
        BoardTracker.castling.Q = meta.castling.Q == true
        BoardTracker.castling.k = meta.castling.k == true
        BoardTracker.castling.q = meta.castling.q == true
        BoardTracker.enPassantSquare = meta.enPassant
        BoardTracker.currentPieceHash = BoardTracker.pieceHash(board)
        local ok, r1, r2, r3, r4 = pcall(fn)
        BoardTracker.castling.K = savedK
        BoardTracker.castling.Q = savedQ
        BoardTracker.castling.k = savedk
        BoardTracker.castling.q = savedq
        BoardTracker.enPassantSquare = savedEp
        BoardTracker.currentPieceHash = savedHash
        if not ok then
            return nil
        end
        return r1, r2, r3, r4
    end

    function EngineCore.legalMovesForFen(fen)
        local board, meta = EngineCore.fenToBoardState(fen)
        if not board or not meta then
            return {}, board, meta
        end
        local moves = withBoardTrackerState(board, meta, function()
            return generateLegalMoves(board, meta.turn)
        end) or {}
        return moves, board, meta
    end

    function EngineCore.applyUciToFenAndSan(fen, rawUci)
        local board, meta = EngineCore.fenToBoardState(fen)
        if not board or not meta or type(rawUci) ~= "string" or #rawUci < 4 then
            return nil, rawUci, nil, nil
        end
        local normUci = EngineCore.normalizeCastlingUci(board, meta.turn, string.lower(rawUci))
        local ff = string.byte(string.sub(normUci, 1, 1)) - 96
        local fr = tonumber(string.sub(normUci, 2, 2))
        local tf = string.byte(string.sub(normUci, 3, 3)) - 96
        local tr = tonumber(string.sub(normUci, 4, 4))
        local promChar = string.sub(normUci, 5, 5)
        local promKind = promChar == "q" and "queen"
            or (promChar == "r" and "rook"
            or (promChar == "b" and "bishop"
            or (promChar == "n" and "knight" or nil)))

        return withBoardTrackerState(board, meta, function()
            local legal = generateLegalMoves(board, meta.turn)
            local chosen = nil
            for _, mv in ipairs(legal) do
                if mv.fromFile == ff and mv.fromRank == fr and mv.toFile == tf and mv.toRank == tr and mv.promotion == promKind then
                    chosen = mv
                    break
                end
            end
            if not chosen then
                return nil, rawUci, nil, nil
            end

            local nextBoard = chosen._nextBoard or applyMove(board, chosen)
            local nextCast = {
                K = meta.castling.K,
                Q = meta.castling.Q,
                k = meta.castling.k,
                q = meta.castling.q,
            }
            if chosen.piece.kind == "king" then
                if meta.turn == "white" then nextCast.K, nextCast.Q = false, false else nextCast.k, nextCast.q = false, false end
            elseif chosen.piece.kind == "rook" then
                if chosen.fromFile == 8 and chosen.fromRank == 1 then nextCast.K = false
                elseif chosen.fromFile == 1 and chosen.fromRank == 1 then nextCast.Q = false
                elseif chosen.fromFile == 8 and chosen.fromRank == 8 then nextCast.k = false
                elseif chosen.fromFile == 1 and chosen.fromRank == 8 then nextCast.q = false end
            end
            if chosen.toFile == 8 and chosen.toRank == 1 then nextCast.K = false
            elseif chosen.toFile == 1 and chosen.toRank == 1 then nextCast.Q = false
            elseif chosen.toFile == 8 and chosen.toRank == 8 then nextCast.k = false
            elseif chosen.toFile == 1 and chosen.toRank == 8 then nextCast.q = false end

            local nextEp = nil
            if chosen.piece.kind == "pawn" and math.abs(chosen.toRank - chosen.fromRank) == 2 then
                nextEp = squareName(chosen.fromFile, math.floor((chosen.fromRank + chosen.toRank) / 2))
            end

            -- Temporarily point BoardTracker at nextBoard so check/mate suffix in moveToNotation evaluates accurately
            BoardTracker.castling.K, BoardTracker.castling.Q, BoardTracker.castling.k, BoardTracker.castling.q = nextCast.K, nextCast.Q, nextCast.k, nextCast.q
            BoardTracker.enPassantSquare = nextEp
            BoardTracker.currentPieceHash = BoardTracker.pieceHash(nextBoard)
            local san = moveToNotation(board, chosen)

            local nextMeta = {
                turn = opposite(meta.turn),
                castling = nextCast,
                enPassant = nextEp,
                halfmove = (chosen.piece.kind == "pawn" or chosen.capture) and 0 or ((meta.halfmove or 0) + 1),
                fullmove = meta.turn == "black" and ((meta.fullmove or 1) + 1) or (meta.fullmove or 1),
            }
            return EngineCore.boardStateToFen(nextBoard, nextMeta), san, nextBoard, nextMeta
        end)
    end
end

function EngineCore.get2DBoardGridBounds()
    if EngineCore.windowFocused == false then
        return nil
    end
    local a1 = find2DBoardSquare("a1")
    local h1 = find2DBoardSquare("h1")
    local a8 = find2DBoardSquare("a8")
    local h8 = find2DBoardSquare("h8")
    if not a1 or not h1 or not a8 or not h8 then
        return nil
    end
    if not EngineCore.isGuiObjectVisibleOnScreen(a1) or not EngineCore.isGuiObjectVisibleOnScreen(h8) then
        return nil
    end
    local minX = math.min(a1.AbsolutePosition.X, h1.AbsolutePosition.X, a8.AbsolutePosition.X, h8.AbsolutePosition.X)
    local minY = math.min(a1.AbsolutePosition.Y, h1.AbsolutePosition.Y, a8.AbsolutePosition.Y, h8.AbsolutePosition.Y)
    local maxX = math.max(
        a1.AbsolutePosition.X + a1.AbsoluteSize.X,
        h1.AbsolutePosition.X + h1.AbsoluteSize.X,
        a8.AbsolutePosition.X + a8.AbsoluteSize.X,
        h8.AbsolutePosition.X + h8.AbsoluteSize.X
    )
    local maxY = math.max(
        a1.AbsolutePosition.Y + a1.AbsoluteSize.Y,
        h1.AbsolutePosition.Y + h1.AbsoluteSize.Y,
        a8.AbsolutePosition.Y + a8.AbsoluteSize.Y,
        h8.AbsolutePosition.Y + h8.AbsoluteSize.Y
    )
    local w = maxX - minX
    local h = maxY - minY
    if w <= 24 or h <= 24 then
        return nil
    end
    return {
        left = minX,
        top = minY,
        width = w,
        height = h,
        sq = w / 8,
        flipped = a1.AbsolutePosition.Y < a8.AbsolutePosition.Y,
    }
end

function EngineCore.ensureReviewOverlay()
    if not EngineCore.reviewOverlayGui or not EngineCore.reviewOverlayGui.Parent then
        local existing = PlayerGui:FindFirstChild("Claude6Gemini_ReviewOverlay")
        if existing then
            existing:Destroy()
        end
        local gui = Instance.new("ScreenGui")
        gui.Name = "Claude6Gemini_ReviewOverlay"
        gui.ResetOnSpawn = false
        gui.IgnoreGuiInset = false
        gui.DisplayOrder = 1495
        gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
        gui.Parent = PlayerGui
        EngineCore.reviewOverlayGui = gui
    end
    return EngineCore.reviewOverlayGui
end

function EngineCore.clearReviewOverlay()
    if EngineCore.reviewOverlayGui then
        EngineCore.reviewOverlayGui:ClearAllChildren()
    end
end

function EngineCore.ensureLiveReviewOverlay()
    if not EngineCore.liveReviewOverlayGui or not EngineCore.liveReviewOverlayGui.Parent then
        local existing = PlayerGui:FindFirstChild("Claude6Gemini_LiveReviewOverlay")
        if existing then
            existing:Destroy()
        end
        local gui = Instance.new("ScreenGui")
        gui.Name = "Claude6Gemini_LiveReviewOverlay"
        gui.ResetOnSpawn = false
        gui.IgnoreGuiInset = false
        gui.DisplayOrder = 1485
        gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
        gui.Parent = PlayerGui
        EngineCore.liveReviewOverlayGui = gui
    end
    return EngineCore.liveReviewOverlayGui
end

function EngineCore.clearLiveReviewOverlay()
    if EngineCore.liveReviewOverlayGui then
        EngineCore.liveReviewOverlayGui:ClearAllChildren()
    end
end

-- Docked Live 2D Eval Bar (flush-left of Chess Club 2D Board)
do
    local DockedEvalBar = {
        enabled = true,
        lastScore = 0,
        gui = nil,
        barFrame = nil,
        whiteFill = nil,
        readout = nil,
    }

    function DockedEvalBar.ensureGui()
        if DockedEvalBar.gui and DockedEvalBar.gui.Parent and DockedEvalBar.barFrame then
            return DockedEvalBar.gui
        end
        local existing = PlayerGui:FindFirstChild("Claude6Gemini_DockedEvalBar")
        if existing then
            existing:Destroy()
        end
        local gui = Instance.new("ScreenGui")
        gui.Name = "Claude6Gemini_DockedEvalBar"
        gui.ResetOnSpawn = false
        gui.IgnoreGuiInset = false
        gui.DisplayOrder = 1485
        gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
        gui.Parent = PlayerGui

        local bar = Instance.new("Frame")
        bar.Name = "EvalBarFrame"
        bar.Size = UDim2.fromOffset(16, 260)
        bar.Position = UDim2.fromOffset(0, 0)
        bar.BackgroundColor3 = Color3.fromRGB(24, 26, 34)
        bar.BorderSizePixel = 0
        bar.ClipsDescendants = true
        bar.Visible = false
        bar.Parent = gui

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 5)
        corner.Parent = bar

        local stroke = Instance.new("UIStroke")
        stroke.Color = Color3.fromRGB(95, 112, 160)
        stroke.Transparency = 0.4
        stroke.Thickness = 1
        stroke.Parent = bar

        local fill = Instance.new("Frame")
        fill.Name = "WhiteFill"
        fill.AnchorPoint = Vector2.new(0, 1)
        fill.Position = UDim2.fromScale(0, 1)
        fill.Size = UDim2.fromScale(1, 0.5)
        fill.BackgroundColor3 = Color3.fromRGB(238, 240, 246)
        fill.BorderSizePixel = 0
        fill.Parent = bar

        local lbl = Instance.new("TextLabel")
        lbl.Name = "ScoreReadout"
        lbl.AnchorPoint = Vector2.new(0.5, 0)
        lbl.Position = UDim2.new(0.5, 0, 0, 4)
        lbl.Size = UDim2.new(1, -2, 0, 18)
        lbl.BackgroundColor3 = Color3.fromRGB(16, 18, 26)
        lbl.BackgroundTransparency = 0.25
        lbl.BorderSizePixel = 0
        lbl.Font = Enum.Font.GothamBold
        lbl.Text = "0.0"
        lbl.TextSize = 8
        lbl.TextColor3 = Color3.fromRGB(244, 245, 250)
        lbl.ZIndex = 4
        lbl.Parent = bar

        local lc = Instance.new("UICorner")
        lc.CornerRadius = UDim.new(0, 4)
        lc.Parent = lbl

        DockedEvalBar.gui = gui
        DockedEvalBar.barFrame = bar
        DockedEvalBar.whiteFill = fill
        DockedEvalBar.readout = lbl
        return gui
    end

    local function formatShortEval(whiteCp)
        if math.abs(whiteCp) >= MATE_SCORE - 200 then
            local plies = math.max(1, MATE_SCORE - math.abs(whiteCp))
            local moves = math.max(1, math.ceil(plies / 2))
            return (whiteCp >= 0 and "M" or "-M") .. tostring(moves)
        end
        local pawns = whiteCp / 100
        if math.abs(pawns) < 0.05 then
            return "0.0"
        end
        return string.format("%+.1f", pawns)
    end

    function DockedEvalBar.syncGeometry(prefetchedBounds)
        if not DockedEvalBar.enabled or EngineCore.windowFocused == false then
            if DockedEvalBar.barFrame then
                DockedEvalBar.barFrame.Visible = false
            end
            return
        end
        local bounds = prefetchedBounds or EngineCore.get2DBoardGridBounds()
        if not bounds then
            if DockedEvalBar.barFrame then
                DockedEvalBar.barFrame.Visible = false
            end
            return
        end
        local gui = DockedEvalBar.ensureGui()
        local bar = DockedEvalBar.barFrame
        local origin = gui.AbsolutePosition
        local barX = math.max(4, math.floor((bounds.left - origin.X) - 22 + 0.5))
        local barY = math.floor((bounds.top - origin.Y) + 0.5)
        local barH = math.max(60, math.floor(bounds.height + 0.5))
        DockedEvalBar._lastFlipped = bounds.flipped
        local gKey = string.format("%d,%d,%d,%s", barX, barY, barH, tostring(bounds.flipped))
        if DockedEvalBar._lastGeomKey == gKey and bar.Visible then
            return
        end
        DockedEvalBar._lastGeomKey = gKey
        bar.Position = UDim2.fromOffset(barX, barY)
        bar.Size = UDim2.fromOffset(16, barH)
        bar.Visible = true

        local whiteRatio = math.clamp(0.5 + (tonumber(DockedEvalBar.lastScore) or 0) / 2200, 0.04, 0.96)
        local fill = DockedEvalBar.whiteFill
        if bounds.flipped then
            fill.AnchorPoint = Vector2.new(0, 0)
            fill.Position = UDim2.fromScale(0, 0)
        else
            fill.AnchorPoint = Vector2.new(0, 1)
            fill.Position = UDim2.fromScale(0, 1)
        end
        fill.Size = UDim2.fromScale(1, whiteRatio)

        local whiteLeading = (tonumber(DockedEvalBar.lastScore) or 0) >= 0
        local putAtBottom = (whiteLeading and not bounds.flipped) or ((not whiteLeading) and bounds.flipped)
        if putAtBottom then
            DockedEvalBar.readout.AnchorPoint = Vector2.new(0.5, 1)
            DockedEvalBar.readout.Position = UDim2.new(0.5, 0, 1, -4)
        else
            DockedEvalBar.readout.AnchorPoint = Vector2.new(0.5, 0)
            DockedEvalBar.readout.Position = UDim2.new(0.5, 0, 0, 4)
        end
    end

    function DockedEvalBar.update(whiteScore, prefetchedBounds)
        DockedEvalBar.lastScore = tonumber(whiteScore) or 0
        DockedEvalBar.syncGeometry(prefetchedBounds)
        if DockedEvalBar.readout and DockedEvalBar.whiteFill then
            DockedEvalBar.readout.Text = formatShortEval(DockedEvalBar.lastScore)
            local whiteRatio = math.clamp(0.5 + DockedEvalBar.lastScore / 2200, 0.04, 0.96)
            if DockedEvalBar._fillTween then
                pcall(function() DockedEvalBar._fillTween:Cancel() end)
            end
            local tw = TweenService:Create(
                DockedEvalBar.whiteFill,
                TweenInfo.new(0.20, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                { Size = UDim2.fromScale(1, whiteRatio) }
            )
            DockedEvalBar._fillTween = tw
            tw:Play()
            local flipped = prefetchedBounds and prefetchedBounds.flipped
            if flipped == nil then
                flipped = DockedEvalBar._lastFlipped == true
            end
            local whiteLeading = DockedEvalBar.lastScore >= 0
            local putAtBottom = (whiteLeading and not flipped) or ((not whiteLeading) and flipped)
            DockedEvalBar.readout.AnchorPoint = Vector2.new(0.5, putAtBottom and 1 or 0)
            DockedEvalBar.readout.Position = putAtBottom and UDim2.new(0.5, 0, 1, -4) or UDim2.new(0.5, 0, 0, 4)
        end
    end

    function DockedEvalBar.destroy()
        if DockedEvalBar.gui then
            pcall(function() DockedEvalBar.gui:Destroy() end)
            DockedEvalBar.gui = nil
            DockedEvalBar.barFrame = nil
            DockedEvalBar.whiteFill = nil
            DockedEvalBar.readout = nil
        end
    end

    EngineCore.DockedEvalBar = DockedEvalBar
end

-- ============================================================================
-- Claude 7 Beast Edition: FairPlay Layer, ReviewAnimator, & Stockfish ReviewSystem
-- ============================================================================
do
    local FairPlay = {
        mode = "Off",
        modeOrder = { "Off", "Balanced", "Strict" },
        advisoryOnly = true,
        modeProfiles = {
            Off = {
                label = "OFF",
                bookMin = 0, bookMax = 0,
                baseMin = 0, baseMax = 0,
                complexBonus = 0,
                maxHumanLossCp = 0,
                varianceChance = 0,
                lowClockSec = 0,
            },
            Balanced = {
                label = "BALANCED",
                bookMin = 0.32, bookMax = 1.25,
                baseMin = 0.85, baseMax = 2.65,
                complexBonus = 0.75,
                maxHumanLossCp = 20,
                varianceChance = 0.22,
                lowClockSec = 0.14,
            },
            Strict = {
                label = "STRICT",
                bookMin = 0.55, bookMax = 1.85,
                baseMin = 1.35, baseMax = 3.90,
                complexBonus = 1.15,
                maxHumanLossCp = 35,
                varianceChance = 0.34,
                lowClockSec = 0.22,
            },
        },
        lastDelay = 0,
        lastHumanized = false,
    }

    function FairPlay.getProfile(modeOverride)
        local m = modeOverride or FairPlay.mode or "Off"
        return FairPlay.modeProfiles[m] or FairPlay.modeProfiles.Off, m
    end

    function FairPlay.computeThinkDelay(ctx)
        ctx = ctx or {}
        local profile, activeMode = FairPlay.getProfile(ctx.mode)
        if activeMode == "Off" then
            return 0
        end
        local u = type(ctx.randomUnit) == "number" and math.clamp(ctx.randomUnit, 0, 1) or math.random()
        local isSimple = ctx.isBook == true or ctx.isForced == true or (ctx.moveCount and ctx.moveCount <= 2)
        local targetTotal
        if isSimple then
            targetTotal = profile.bookMin + (profile.bookMax - profile.bookMin) * u
        else
            targetTotal = profile.baseMin + (profile.baseMax - profile.baseMin) * u
            if ctx.sharpPosition then
                targetTotal = targetTotal + profile.complexBonus * (0.4 + 0.6 * u)
            end
            if type(ctx.ply) == "number" and ctx.ply <= 8 then
                targetTotal = targetTotal * 0.78
            end
        end

        local myClock = ctx.myClock
        if type(myClock) == "number" and myClock > 0 then
            if myClock < 8 then
                targetTotal = math.min(targetTotal, profile.lowClockSec)
            elseif myClock < 25 then
                targetTotal = math.min(targetTotal, activeMode == "Strict" and 1.15 or 0.75)
            end
        end

        local alreadySpent = tonumber(ctx.searchElapsed) or 0
        return math.max(0, targetTotal - alreadySpent)
    end

    function FairPlay.waitForPacing(seconds, cancelFn)
        local waitSec = tonumber(seconds) or 0
        FairPlay.lastDelay = waitSec
        if waitSec <= 0.02 then
            return true
        end
        local deadline = os.clock() + waitSec
        while HUB.alive() and os.clock() < deadline do
            if cancelFn and cancelFn() then
                return false
            end
            task.wait(math.min(0.05, math.max(0.01, deadline - os.clock())))
        end
        return HUB.alive() and not (cancelFn and cancelFn())
    end

    function FairPlay.applyMoveHumanization(board, selectedSide, safeCandidates, info, rngUnit)
        FairPlay.lastHumanized = false
        local profile, activeMode = FairPlay.getProfile()
        if activeMode == "Off" or not safeCandidates or #safeCandidates < 2 then
            return safeCandidates
        end
        if EngineCore.eloSkill and EngineCore.eloSkill ~= "Full" then
            return safeCandidates
        end
        if info and info.book then
            return safeCandidates
        end

        local best = safeCandidates[1]
        if not best or not best.move then
            return safeCandidates
        end
        local bestRel = EngineCore.relativeCandidateScore(best, selectedSide)
        if math.abs(bestRel) >= MATE_SCORE - 500 then
            return safeCandidates
        end

        local viable = {}
        for i = 2, #safeCandidates do
            local cand = safeCandidates[i]
            local rel = EngineCore.relativeCandidateScore(cand, selectedSide)
            local loss = bestRel - rel
            if math.abs(rel) < MATE_SCORE - 500 and loss <= profile.maxHumanLossCp then
                table.insert(viable, cand)
            end
        end
        if #viable == 0 then
            return safeCandidates
        end

        local roll = type(rngUnit) == "number" and rngUnit or math.random()
        if roll > profile.varianceChance then
            return safeCandidates
        end

        local chosen = viable[1]
        chosen.fairPlayAdjusted = true
        FairPlay.lastHumanized = true
        local reordered = { chosen }
        for _, cand in ipairs(safeCandidates) do
            if cand ~= chosen then
                table.insert(reordered, cand)
            end
        end
        return reordered
    end

    function FairPlay.runSelfTest()
        local failures = {}
        if FairPlay.advisoryOnly ~= true then
            table.insert(failures, "advisoryOnly must remain true")
        end
        local dOff = FairPlay.computeThinkDelay({ mode = "Off", isBook = false, searchElapsed = 0, randomUnit = 0.5 })
        if dOff ~= 0 then
            table.insert(failures, "Off delay expected 0, got " .. tostring(dOff))
        end
        local dBal = FairPlay.computeThinkDelay({ mode = "Balanced", isBook = false, searchElapsed = 0.1, randomUnit = 0.5 })
        if dBal <= 0 or dBal > 3.5 then
            table.insert(failures, "Balanced delay out of range: " .. tostring(dBal))
        end
        local dLowClock = FairPlay.computeThinkDelay({ mode = "Strict", isBook = false, myClock = 5, searchElapsed = 0, randomUnit = 1.0 })
        if dLowClock > 0.25 then
            table.insert(failures, "Strict low-clock cap failed: " .. tostring(dLowClock))
        end

        local savedMode = FairPlay.mode
        local savedElo = EngineCore.eloSkill
        FairPlay.mode = "Strict"
        EngineCore.eloSkill = "Full"
        local mateCands = {
            { move = { fromFile = 1, fromRank = 1, toFile = 1, toRank = 2 }, score = MATE_SCORE - 2 },
            { move = { fromFile = 2, fromRank = 1, toFile = 2, toRank = 2 }, score = 400 },
        }
        local outMate = FairPlay.applyMoveHumanization(nil, "white", mateCands, nil, 0.0)
        if outMate[1] ~= mateCands[1] then
            table.insert(failures, "FairPlay dropped a forced mate")
        end
        local wideCands = {
            { move = { fromFile = 1, fromRank = 1, toFile = 1, toRank = 2 }, score = 100 },
            { move = { fromFile = 2, fromRank = 1, toFile = 2, toRank = 2 }, score = 40 },
        }
        local outWide = FairPlay.applyMoveHumanization(nil, "white", wideCands, nil, 0.0)
        if outWide[1] ~= wideCands[1] then
            table.insert(failures, "FairPlay exceeded 35cp tolerance")
        end
        local nearCands = {
            { move = { fromFile = 1, fromRank = 1, toFile = 1, toRank = 2 }, score = 50 },
            { move = { fromFile = 2, fromRank = 1, toFile = 2, toRank = 2 }, score = 32 },
        }
        local outNear = FairPlay.applyMoveHumanization(nil, "white", nearCands, nil, 0.05)
        if outNear[1] ~= nearCands[2] then
            table.insert(failures, "FairPlay failed to select near-equal candidate within tolerance")
        end
        FairPlay.mode = savedMode
        EngineCore.eloSkill = savedElo

        return {
            passed = #failures == 0,
            failures = failures,
            summary = #failures == 0
                and "FairPlay self-test PASSED (Off=0s, clock caps, mate guard, <=35cp variance)."
                or ("FairPlay self-test FAILED: " .. table.concat(failures, "; ")),
        }
    end

    EngineCore.FairPlay = FairPlay
end

do
    local CLS_STYLES = {
        brilliant = { label = "Brilliant", short = "Brilliant", sym = "!!", color = Color3.fromRGB(28, 200, 180), tint = Color3.fromRGB(28, 200, 180) },
        great = { label = "Great Move", short = "Great", sym = "!", color = Color3.fromRGB(91, 132, 177), tint = Color3.fromRGB(74, 119, 168), textColor = Color3.fromRGB(74, 119, 168) },
        best = { label = "Best", short = "Best", sym = "★", color = Color3.fromRGB(129, 182, 76), tint = Color3.fromRGB(129, 182, 76) },
        excellent = { label = "Excellent", short = "Excel", sym = "✓", color = Color3.fromRGB(150, 198, 92), tint = Color3.fromRGB(150, 198, 92) },
        good = { label = "Good", short = "Good", sym = "✓", color = Color3.fromRGB(145, 162, 148), tint = Color3.fromRGB(145, 162, 148) },
        book = { label = "Book", short = "Book", sym = "B", color = Color3.fromRGB(186, 152, 108), tint = Color3.fromRGB(186, 152, 108) },
        forced = { label = "Forced", short = "Forced", sym = "•", color = Color3.fromRGB(148, 156, 170), tint = Color3.fromRGB(148, 156, 170) },
        inaccuracy = { label = "Inaccuracy", short = "Inacc", sym = "?!", color = Color3.fromRGB(240, 200, 70), tint = Color3.fromRGB(240, 200, 70) },
        mistake = { label = "Mistake", short = "Mistake", sym = "?", color = Color3.fromRGB(240, 146, 60), tint = Color3.fromRGB(240, 146, 60) },
        miss = { label = "Miss", short = "Miss", sym = "✕", color = Color3.fromRGB(232, 118, 108), tint = Color3.fromRGB(232, 118, 108) },
        blunder = { label = "Blunder", short = "Blunder", sym = "??", color = Color3.fromRGB(215, 70, 60), tint = Color3.fromRGB(215, 70, 60) },
    }

    local PIECE_UNICODE = {
        white = { king = "♔", queen = "♕", rook = "♖", bishop = "♗", knight = "♘", pawn = "♙" },
        black = { king = "♚", queen = "♛", rook = "♜", bishop = "♝", knight = "♞", pawn = "♟" },
    }

    local ReviewAnimator = {
        animToken = 0,
        activeTweens = {},
        transientNodes = {},
        syncBoardContainer = nil,
        staticBadgeNode = nil,
        liveContainer = nil,
        CLS_STYLES = CLS_STYLES,
    }

    local function trackTween(tw)
        if tw then
            table.insert(ReviewAnimator.activeTweens, tw)
        end
        return tw
    end

    local function trackNode(obj)
        if obj then
            table.insert(ReviewAnimator.transientNodes, obj)
        end
        return obj
    end

    function ReviewAnimator.cancel()
        ReviewAnimator.animToken += 1
        for _, tw in ipairs(ReviewAnimator.activeTweens) do
            pcall(function() tw:Cancel() end)
        end
        table.clear(ReviewAnimator.activeTweens)
        for _, node in ipairs(ReviewAnimator.transientNodes) do
            pcall(function()
                if node and node.Parent then
                    node:Destroy()
                end
            end)
        end
        table.clear(ReviewAnimator.transientNodes)
    end

    function ReviewAnimator.clearLiveVisuals()
        if ReviewAnimator.liveContainer then
            pcall(function() ReviewAnimator.liveContainer:Destroy() end)
            ReviewAnimator.liveContainer = nil
        end
        EngineCore.clearLiveReviewOverlay()
    end

    function ReviewAnimator.clearBoardVisuals()
        ReviewAnimator.cancel()
        if ReviewAnimator.syncBoardContainer then
            pcall(function() ReviewAnimator.syncBoardContainer:Destroy() end)
            ReviewAnimator.syncBoardContainer = nil
        end
        if ReviewAnimator.staticBadgeNode then
            pcall(function() ReviewAnimator.staticBadgeNode:Destroy() end)
            ReviewAnimator.staticBadgeNode = nil
        end
        EngineCore.clearReviewOverlay()
    end

    local function squareRectOnBoard(bounds, overlay, algSq)
        if not bounds or not overlay or type(algSq) ~= "string" then
            return nil
        end
        local file, rank = squareCoordinates(algSq)
        if not file or not rank then
            return nil
        end
        local col = bounds.flipped and (8 - file) or (file - 1)
        local row = bounds.flipped and (rank - 1) or (8 - rank)
        local sq = bounds.sq
        local originX = bounds.left - overlay.AbsolutePosition.X
        local originY = bounds.top - overlay.AbsolutePosition.Y
        local left = originX + col * sq
        local top = originY + row * sq
        return {
            col = col,
            row = row,
            sq = sq,
            left = left,
            top = top,
            center = Vector2.new(left + sq * 0.5, top + sq * 0.5),
            corner = Vector2.new(left + sq * 0.82, top + sq * 0.18),
        }
    end

    local function draw2DArrow(parent, bounds, overlay, fromSq, toSq, color, transparency, zIndex, transient)
        local rFrom = squareRectOnBoard(bounds, overlay, fromSq)
        local rTo = squareRectOnBoard(bounds, overlay, toSq)
        if not rFrom or not rTo then
            return nil
        end
        local delta = rTo.center - rFrom.center
        local length = delta.Magnitude
        if length < 6 then
            return nil
        end
        local sq = rTo.sq
        local angle = math.deg(math.atan2(delta.Y, delta.X))
        local dir = delta / length
        local thickness = math.max(5, sq * 0.13)
        local headSize = thickness * 2.5
        local tailPos = rFrom.center + dir * (sq * 0.16)
        local tipPos = rTo.center - dir * (sq * 0.08)
        local shaftEnd = tipPos - dir * (headSize * 0.52)
        local shaftLen = math.max(4, (shaftEnd - tailPos).Magnitude)
        local shaftMid = (tailPos + shaftEnd) * 0.5

        local container = Instance.new("Frame")
        container.Name = "ReviewArrow"
        container.BackgroundTransparency = 1
        container.Size = UDim2.fromScale(1, 1)
        container.Active = false
        container.ZIndex = zIndex
        container.Parent = parent
        if transient then
            trackNode(container)
        end

        local shaft = Instance.new("Frame")
        shaft.AnchorPoint = Vector2.new(0.5, 0.5)
        shaft.Position = UDim2.fromOffset(shaftMid.X, shaftMid.Y)
        shaft.Size = UDim2.fromOffset(shaftLen, thickness)
        shaft.Rotation = angle
        shaft.BackgroundColor3 = color
        shaft.BackgroundTransparency = transparency or 0.15
        shaft.BorderSizePixel = 0
        shaft.Active = false
        shaft.ZIndex = zIndex
        shaft.Parent = container
        local shCorner = Instance.new("UICorner")
        shCorner.CornerRadius = UDim.new(1, 0)
        shCorner.Parent = shaft

        local headCenter = tipPos - dir * (headSize * 0.36)
        local head = Instance.new("TextLabel")
        head.AnchorPoint = Vector2.new(0.5, 0.5)
        head.Position = UDim2.fromOffset(headCenter.X, headCenter.Y)
        head.Size = UDim2.fromOffset(headSize, headSize)
        head.BackgroundTransparency = 1
        head.Active = false
        head.Font = Enum.Font.GothamBold
        head.Text = "▶"
        head.TextColor3 = color
        head.TextTransparency = transparency or 0.15
        head.TextSize = math.max(15, headSize * 1.15)
        head.Rotation = angle
        head.ZIndex = zIndex + 1
        head.Parent = container

        return container
    end

    local function drawCornerBadge(overlay, rect, clsInfo, zIndex, transient)
        local sq = rect.sq
        local diameter = math.max(16, sq * 0.36)
        local badge = Instance.new("Frame")
        badge.Name = "ReviewClassBadge"
        badge.AnchorPoint = Vector2.new(0.5, 0.5)
        badge.Position = UDim2.fromOffset(rect.corner.X, rect.corner.Y)
        badge.Size = UDim2.fromOffset(diameter, diameter)
        badge.BackgroundColor3 = clsInfo.color
        badge.BorderSizePixel = 0
        badge.Active = false
        badge.ZIndex = zIndex
        badge.Parent = overlay
        if transient then
            trackNode(badge)
        end

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(1, 0)
        corner.Parent = badge

        local stroke = Instance.new("UIStroke")
        stroke.Color = Color3.new(1, 1, 1)
        stroke.Thickness = 1.5
        stroke.Transparency = 0.18
        stroke.Parent = badge

        local lbl = Instance.new("TextLabel")
        lbl.BackgroundTransparency = 1
        lbl.Size = UDim2.fromScale(1, 1)
        lbl.Active = false
        lbl.Font = Enum.Font.GothamBlack
        lbl.Text = clsInfo.sym ~= "" and clsInfo.sym or "•"
        lbl.TextColor3 = Color3.new(1, 1, 1)
        lbl.TextScaled = true
        lbl.ZIndex = zIndex + 1
        lbl.Parent = badge

        local pad = Instance.new("UIPadding")
        pad.PaddingLeft = UDim.new(0.12, 0)
        pad.PaddingRight = UDim.new(0.12, 0)
        pad.PaddingTop = UDim.new(0.12, 0)
        pad.PaddingBottom = UDim.new(0.12, 0)
        pad.Parent = lbl

        return badge
    end

    function ReviewAnimator.renderReviewState(fen, fromSq, toSq, rec, useSyncBoardOverlay)
        ReviewAnimator.clearBoardVisuals()
        if not EngineCore.windowFocused then
            return
        end
        local bounds = EngineCore.get2DBoardGridBounds()
        if not bounds then
            return
        end
        local overlay = EngineCore.ensureReviewOverlay()
        overlay.Enabled = true

        local clsName = rec and rec.cls or nil
        local clsInfo = clsName and CLS_STYLES[clsName] or nil
        local originX = bounds.left - overlay.AbsolutePosition.X
        local originY = bounds.top - overlay.AbsolutePosition.Y
        local sizeX = bounds.width
        local sq = bounds.sq
        local fromLow = fromSq and string.lower(fromSq)
        local toLow = toSq and string.lower(toSq)

        if useSyncBoardOverlay and fen then
            local boardLayer = Instance.new("Frame")
            boardLayer.Name = "ReviewSyncBoard"
            boardLayer.Position = UDim2.fromOffset(originX, originY)
            boardLayer.Size = UDim2.fromOffset(sizeX, sizeX)
            boardLayer.BackgroundColor3 = Color3.fromRGB(30, 32, 40)
            boardLayer.BorderSizePixel = 0
            boardLayer.Active = false
            boardLayer.ClipsDescendants = true
            boardLayer.ZIndex = 10
            boardLayer.Parent = overlay
            ReviewAnimator.syncBoardContainer = boardLayer

            local lightSq = Color3.fromRGB(232, 235, 224)
            local darkSq = Color3.fromRGB(115, 138, 102)
            for rank = 1, 8 do
                for file = 1, 8 do
                    local sqNm = squareName(file, rank)
                    local col = bounds.flipped and (8 - file) or (file - 1)
                    local row = bounds.flipped and (rank - 1) or (8 - rank)
                    local isLight = ((file + rank) % 2) == 1
                    local tile = Instance.new("Frame")
                    tile.Position = UDim2.fromOffset(col * sq, row * sq)
                    tile.Size = UDim2.fromOffset(math.ceil(sq), math.ceil(sq))
                    tile.BackgroundColor3 = isLight and lightSq or darkSq
                    tile.BorderSizePixel = 0
                    tile.Active = false
                    tile.ZIndex = 10
                    tile.Parent = boardLayer

                    if sqNm == fromLow then
                        local srcTint = Instance.new("Frame")
                        srcTint.Size = UDim2.fromScale(1, 1)
                        srcTint.BackgroundColor3 = Color3.fromRGB(246, 232, 120)
                        srcTint.BackgroundTransparency = 0.58
                        srcTint.BorderSizePixel = 0
                        srcTint.Active = false
                        srcTint.ZIndex = 11
                        srcTint.Parent = tile
                    elseif sqNm == toLow and clsName ~= "great" and clsName ~= "brilliant" then
                        local dstTint = Instance.new("Frame")
                        dstTint.Size = UDim2.fromScale(1, 1)
                        dstTint.BackgroundColor3 = clsInfo and clsInfo.tint or Color3.fromRGB(246, 232, 120)
                        dstTint.BackgroundTransparency = clsInfo and 0.56 or 0.58
                        dstTint.BorderSizePixel = 0
                        dstTint.Active = false
                        dstTint.ZIndex = 11
                        dstTint.Parent = tile
                    end
                end
            end

            if fromLow and toLow and fromLow ~= toLow and clsName ~= "brilliant" then
                local arrowColor = (clsName == "mistake" or clsName == "blunder" or clsName == "miss")
                    and (clsInfo and clsInfo.color or THEME.warning)
                    or Color3.fromRGB(102, 168, 224)
                draw2DArrow(overlay, bounds, overlay, fromLow, toLow, arrowColor, 0.28, 20, false)
            end

            local boardState = EngineCore.fenToBoardState(fen)
            if boardState then
                for rank = 1, 8 do
                    for file = 1, 8 do
                        local p = boardState[rank][file]
                        if p then
                            local col = bounds.flipped and (8 - file) or (file - 1)
                            local row = bounds.flipped and (rank - 1) or (8 - rank)
                            local glyph = PIECE_UNICODE[p.color] and PIECE_UNICODE[p.color][p.kind] or "?"
                            local pl = Instance.new("TextLabel")
                            pl.Position = UDim2.fromOffset(col * sq, row * sq)
                            pl.Size = UDim2.fromOffset(sq, sq)
                            pl.BackgroundTransparency = 1
                            pl.Active = false
                            pl.Font = Enum.Font.GothamBold
                            pl.Text = glyph
                            pl.TextColor3 = p.color == "white" and Color3.fromRGB(252, 252, 250) or Color3.fromRGB(26, 28, 34)
                            pl.TextStrokeColor3 = p.color == "white" and Color3.fromRGB(28, 30, 36) or Color3.fromRGB(235, 238, 245)
                            pl.TextStrokeTransparency = p.color == "white" and 0.12 or 0.55
                            pl.TextSize = math.max(18, math.floor(sq * 0.74))
                            pl.ZIndex = 30
                            pl.Parent = boardLayer
                        end
                    end
                end
            end
        elseif clsInfo and toLow and clsName ~= "great" and clsName ~= "brilliant" then
            local rDst = squareRectOnBoard(bounds, overlay, toLow)
            if rDst then
                local dstTint = trackNode(Instance.new("Frame"))
                dstTint.Position = UDim2.fromOffset(rDst.left, rDst.top)
                dstTint.Size = UDim2.fromOffset(math.ceil(sq), math.ceil(sq))
                dstTint.BackgroundColor3 = clsInfo.tint
                dstTint.BackgroundTransparency = 0.62
                dstTint.BorderSizePixel = 0
                dstTint.Active = false
                dstTint.ZIndex = 12
                dstTint.Parent = overlay
            end
        end

        if clsName == "great" or clsName == "brilliant" then
            EngineCore.playMoveClassificationAnim(clsName, fromSq, toSq)
        elseif clsInfo and toSq then
            local rect = squareRectOnBoard(bounds, overlay, toSq)
            if rect then
                ReviewAnimator.staticBadgeNode = drawCornerBadge(overlay, rect, clsInfo, 42, false)
            end
        end
    end

    function ReviewAnimator.playMoveClassificationAnim(classification, fromSquare, toSquare)
        ReviewAnimator.cancel()
        local cls = string.lower(tostring(classification or ""))
        if cls ~= "great" and cls ~= "brilliant" then
            return false
        end
        if not toSquare or type(toSquare) ~= "string" then
            return false
        end
        local bounds = EngineCore.get2DBoardGridBounds()
        if not bounds then
            return false
        end

        local overlay = EngineCore.ensureReviewOverlay()
        overlay.Enabled = true
        local rect = squareRectOnBoard(bounds, overlay, toSquare)
        if not rect then
            return false
        end

        local token = ReviewAnimator.animToken
        local isBrilliant = (cls == "brilliant")
        local accentColor = isBrilliant and Color3.fromRGB(28, 200, 180) or Color3.fromRGB(91, 132, 177)
        local highlightColor = isBrilliant and Color3.fromRGB(28, 200, 180) or Color3.fromRGB(74, 119, 168)
        local textColor = isBrilliant and Color3.fromRGB(22, 166, 150) or Color3.fromRGB(74, 119, 168)
        local sym = isBrilliant and "!!" or "!"
        local bannerText = isBrilliant and "Brilliant" or "Great Move"
        local sq = rect.sq

        local hl = trackNode(Instance.new("Frame"))
        hl.Name = "ReviewAnimHighlight"
        hl.Position = UDim2.fromOffset(rect.left, rect.top)
        hl.Size = UDim2.fromOffset(math.ceil(sq), math.ceil(sq))
        hl.BackgroundColor3 = highlightColor
        hl.BackgroundTransparency = isBrilliant and 0.45 or 0.50
        hl.BorderSizePixel = 0
        hl.Active = false
        hl.ZIndex = 12
        hl.Parent = overlay

        if isBrilliant and fromSquare and toSquare and string.lower(fromSquare) ~= string.lower(toSquare) then
            draw2DArrow(overlay, bounds, overlay, fromSquare, toSquare, accentColor, 0.16, 22, true)
        end

        local pillWidth = math.clamp(sq * (isBrilliant and 1.78 or 1.98), 104, 168)
        local pillHeight = math.clamp(sq * 0.48, 28, 38)
        local finalDiameter = math.max(16, sq * 0.36)

        local boardLeft = bounds.left - overlay.AbsolutePosition.X
        local boardTop = bounds.top - overlay.AbsolutePosition.Y
        local boardRight = boardLeft + bounds.width
        local pillX = math.clamp(rect.center.X, boardLeft + pillWidth * 0.5 + 4, boardRight - pillWidth * 0.5 - 4)
        local pillY = math.max(boardTop + pillHeight * 0.5 + 4, rect.top - pillHeight * 0.25)

        local shadow = trackNode(Instance.new("Frame"))
        shadow.Name = "ReviewAnimShadow"
        shadow.AnchorPoint = Vector2.new(0.5, 0.5)
        shadow.Position = UDim2.fromOffset(pillX, pillY + 3)
        shadow.Size = UDim2.fromOffset(pillWidth + 6, pillHeight + 6)
        shadow.BackgroundColor3 = Color3.new(0, 0, 0)
        shadow.BackgroundTransparency = 0.85
        shadow.BorderSizePixel = 0
        shadow.Active = false
        shadow.ZIndex = 44
        shadow.Parent = overlay
        local shC = Instance.new("UICorner")
        shC.CornerRadius = UDim.new(1, 0)
        shC.Parent = shadow

        local pill = trackNode(Instance.new("Frame"))
        pill.Name = "ReviewAnimPill"
        pill.AnchorPoint = Vector2.new(0.5, 0.5)
        pill.Position = UDim2.fromOffset(pillX, pillY)
        pill.Size = UDim2.fromOffset(pillWidth, pillHeight)
        pill.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        pill.BackgroundTransparency = 0.35
        pill.BorderSizePixel = 0
        pill.Active = false
        pill.ClipsDescendants = true
        pill.ZIndex = 46
        pill.Parent = overlay

        local pillCorner = Instance.new("UICorner")
        pillCorner.CornerRadius = UDim.new(1, 0)
        pillCorner.Parent = pill

        local pillScale = Instance.new("UIScale")
        pillScale.Scale = 0.8
        pillScale.Parent = pill

        local iconBadge = Instance.new("Frame")
        iconBadge.Name = "IconCircle"
        iconBadge.AnchorPoint = Vector2.new(0, 0.5)
        iconBadge.Position = UDim2.new(0, 5, 0.5, 0)
        iconBadge.Size = UDim2.fromOffset(pillHeight - 10, pillHeight - 10)
        iconBadge.BackgroundColor3 = isBrilliant and Color3.fromRGB(28, 200, 180) or Color3.fromRGB(74, 119, 168)
        iconBadge.BorderSizePixel = 0
        iconBadge.Active = false
        iconBadge.ZIndex = 47
        iconBadge.Parent = pill
        local icCorner = Instance.new("UICorner")
        icCorner.CornerRadius = UDim.new(1, 0)
        icCorner.Parent = iconBadge

        local iconTxt = Instance.new("TextLabel")
        iconTxt.BackgroundTransparency = 1
        iconTxt.Size = UDim2.fromScale(1, 1)
        iconTxt.Active = false
        iconTxt.Font = Enum.Font.GothamBlack
        iconTxt.Text = sym
        iconTxt.TextColor3 = Color3.new(1, 1, 1)
        iconTxt.TextScaled = true
        iconTxt.ZIndex = 48
        iconTxt.Parent = iconBadge

        local label = Instance.new("TextLabel")
        label.Name = "BannerText"
        label.BackgroundTransparency = 1
        label.Position = UDim2.fromOffset(pillHeight - 2, 0)
        label.Size = UDim2.new(1, -(pillHeight + 4), 1, 0)
        label.Active = false
        label.Font = Enum.Font.GothamBold
        label.Text = bannerText
        label.TextColor3 = textColor
        label.TextSize = math.clamp(math.floor(pillHeight * 0.44), 11, 15)
        label.TextXAlignment = Enum.TextXAlignment.Left
        label.ZIndex = 47
        label.Parent = pill

        local collapsedSym = Instance.new("TextLabel")
        collapsedSym.Name = "CollapsedSym"
        collapsedSym.BackgroundTransparency = 1
        collapsedSym.Size = UDim2.fromScale(1, 1)
        collapsedSym.Active = false
        collapsedSym.Font = Enum.Font.GothamBlack
        collapsedSym.Text = sym
        collapsedSym.TextColor3 = Color3.new(1, 1, 1)
        collapsedSym.TextTransparency = 1
        collapsedSym.TextScaled = true
        collapsedSym.ZIndex = 49
        collapsedSym.Parent = pill
        local cPad = Instance.new("UIPadding")
        cPad.PaddingLeft = UDim.new(0.12, 0)
        cPad.PaddingRight = UDim.new(0.12, 0)
        cPad.PaddingTop = UDim.new(0.12, 0)
        cPad.PaddingBottom = UDim.new(0.12, 0)
        cPad.Parent = collapsedSym

        trackTween(TweenService:Create(pillScale, TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1.05 })):Play()
        trackTween(TweenService:Create(pill, TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 0.02 })):Play()
        trackTween(TweenService:Create(shadow, TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 0.68 })):Play()

        task.spawn(function()
            task.wait(0.08)
            if not HUB.alive() or token ~= ReviewAnimator.animToken then return end
            trackTween(TweenService:Create(pillScale, TweenInfo.new(0.04, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1.0 })):Play()

            task.wait(0.33)
            if not HUB.alive() or token ~= ReviewAnimator.animToken then return end

            local collapseInfo = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
            trackTween(TweenService:Create(label, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { TextTransparency = 1 })):Play()
            trackTween(TweenService:Create(iconBadge, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 })):Play()
            trackTween(TweenService:Create(iconTxt, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { TextTransparency = 1 })):Play()
            trackTween(TweenService:Create(shadow, collapseInfo, {
                Position = UDim2.fromOffset(rect.corner.X, rect.corner.Y + 1),
                Size = UDim2.fromOffset(finalDiameter + 3, finalDiameter + 3),
                BackgroundTransparency = 0.78,
            })):Play()
            trackTween(TweenService:Create(pill, collapseInfo, {
                Position = UDim2.fromOffset(rect.corner.X, rect.corner.Y),
                Size = UDim2.fromOffset(finalDiameter, finalDiameter),
                BackgroundColor3 = accentColor,
                BackgroundTransparency = 0,
            })):Play()
            trackTween(TweenService:Create(collapsedSym, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
                TextTransparency = 0,
            })):Play()

            local badgeStroke = Instance.new("UIStroke")
            badgeStroke.Color = Color3.new(1, 1, 1)
            badgeStroke.Thickness = 1.5
            badgeStroke.Transparency = 0.18
            badgeStroke.Parent = pill
        end)

        return true
    end

    function ReviewAnimator.renderLiveAnnotation(fromSq, toSq, clsName, animateNew)
        ReviewAnimator.clearLiveVisuals()
        if not EngineCore.windowFocused or not toSq or type(toSq) ~= "string" then
            return
        end
        local clsInfo = clsName and CLS_STYLES[string.lower(clsName)] or nil
        if not clsInfo then
            return
        end
        local bounds = EngineCore.get2DBoardGridBounds()
        if not bounds then
            return
        end
        local overlay = EngineCore.ensureLiveReviewOverlay()
        overlay.Enabled = true
        local rect = squareRectOnBoard(bounds, overlay, toSq)
        if not rect then
            return
        end

        local holder = Instance.new("Frame")
        holder.Name = "LiveReviewAnnotation"
        holder.BackgroundTransparency = 1
        holder.Size = UDim2.fromScale(1, 1)
        holder.Active = false
        holder.ZIndex = 12
        holder.Parent = overlay
        ReviewAnimator.liveContainer = holder

        local tint = Instance.new("Frame")
        tint.Name = "LiveSqTint"
        tint.Position = UDim2.fromOffset(rect.left, rect.top)
        tint.Size = UDim2.fromOffset(math.ceil(rect.sq), math.ceil(rect.sq))
        tint.BackgroundColor3 = clsInfo.tint
        tint.BackgroundTransparency = (clsName == "brilliant" or clsName == "great") and 0.62 or 0.72
        tint.BorderSizePixel = 0
        tint.Active = false
        tint.ZIndex = 12
        tint.Parent = holder

        drawCornerBadge(holder, rect, clsInfo, 42, false)

        if animateNew and (clsName == "great" or clsName == "brilliant") then
            ReviewAnimator.playMoveClassificationAnim(clsName, fromSq, toSq)
        end
    end

    EngineCore.ReviewAnimator = ReviewAnimator
    EngineCore.playMoveClassificationAnim = function(classification, fromSquare, toSquare)
        return ReviewAnimator.playMoveClassificationAnim(classification, fromSquare, toSquare)
    end
    GENV.playMoveClassificationAnim = EngineCore.playMoveClassificationAnim
end

do
    local ReviewSystem = {
        active = false,
        reviewing = false,
        sourceMode = "Auto",
        sourceOrder = { "Auto", "Stockfish", "Lichess", "Local" },
        gameId = nil,
        startFen = nil,
        moves = {},
        sans = {},
        fens = {},
        legalCounts = {},
        plies = {},
        viewPly = 0,
        myColor = 1,
        latestGame = nil,
        evalCache = {},
        secondCache = {},
        runToken = 0,
        backendUsed = "Ready",
        progressText = "Play a game on the 2D board, then press REVIEW GAME.",
        onUiRefresh = nil,
        liveEnabled = true,
        liveToken = 0,
        liveRunning = false,
        liveGameId = nil,
        liveStartFen = nil,
        liveMoves = {},
        liveSans = {},
        liveFens = {},
        liveLegal = {},
        livePlies = {},
        liveLastRec = nil,
        liveStatusText = "Live Review: waiting for moves...",
        playedLiveAnimKeys = {},
        onLiveUiRefresh = nil,
        sfCooldownUntil = 0,
        liCooldownUntil = 0,
    }

    local PIECE_VAL = { p = 1, n = 3, b = 3, r = 5, q = 9, k = 0 }
    local STD_START_FEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    local function findHttpRequest()
        return EngineCore.findHttpRequest()
    end

    function ReviewSystem.winPct(cp)
        local clamped = math.clamp(tonumber(cp) or 0, -1000, 1000)
        return 50 + 50 * (2 / (1 + math.exp(-0.00368208 * clamped)) - 1)
    end

    function ReviewSystem.accuracyPct(drop)
        return math.clamp(103.1668 * math.exp(-0.04354 * (tonumber(drop) or 0)) - 3.1669, 0, 100)
    end

    function ReviewSystem.sourceDisplayLabel(mode)
        mode = mode or ReviewSystem.sourceMode
        if mode == "Stockfish" then
            return "STOCKFISH"
        elseif mode == "Lichess" then
            return "LICHESS"
        elseif mode == "Local" then
            return "LOCAL C7"
        end
        return "AUTO (SF/LI)"
    end

    function ReviewSystem.pieceAtFen(fen, sq)
        if type(fen) ~= "string" or type(sq) ~= "string" or #sq < 2 then
            return nil
        end
        local file = string.byte(string.lower(sq), 1) - 96
        local rank = tonumber(string.sub(sq, 2, 2))
        if not rank or file < 1 or file > 8 or rank < 1 or rank > 8 then
            return nil
        end
        local placement = string.match(fen, "^(%S+)")
        if not placement then return nil end
        local r = 8
        for row in string.gmatch(placement, "[^/]+") do
            if r == rank then
                local f = 1
                for i = 1, #row do
                    local ch = string.sub(row, i, i)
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

    function ReviewSystem.apiDataToWhiteScore(d)
        if not d then return 0 end
        local mate = tonumber(d.mate)
        if mate and mate ~= 0 then
            local v = 30000 - math.abs(mate) * 100
            return mate > 0 and v or -v
        end
        local cp = tonumber(d.centipawns)
        if cp then
            return cp
        end
        if type(d.eval) == "number" then
            return math.floor(d.eval * 100 + 0.5)
        end
        return 0
    end

    function ReviewSystem.scoreToHubScore(whiteCp)
        if math.abs(whiteCp) >= 29000 then
            local movesToMate = math.max(1, math.floor((30000 - math.abs(whiteCp)) / 100 + 0.5))
            local plies = math.max(1, movesToMate * 2 - 1)
            return (whiteCp >= 0 and 1 or -1) * (MATE_SCORE - plies)
        end
        return whiteCp
    end

    function ReviewSystem.formatWhiteEval(whiteCp)
        if math.abs(whiteCp) >= 29000 then
            local m = math.max(1, math.floor((30000 - math.abs(whiteCp)) / 100 + 0.5))
            return (whiteCp >= 0 and "+#" or "-#") .. tostring(m)
        end
        return string.format("%+.2f", (whiteCp or 0) / 100)
    end

    local function normalizeApiResponse(fen, data)
        if type(data) ~= "table" then return nil end
        local bestUci = data.move or data.lan or (type(data.from) == "string" and type(data.to) == "string" and (data.from .. data.to .. (data.promotion or "")))
        if type(bestUci) ~= "string" or #bestUci < 4 then
            return nil
        end
        local d = {
            move = string.lower(bestUci),
            san = data.san,
            depth = tonumber(data.depth) or 12,
            source = "Stockfish API",
            pv = data.continuationArr or data.pv,
        }
        if data.mate ~= nil and tonumber(data.mate) and tonumber(data.mate) ~= 0 then
            d.mate = tonumber(data.mate)
        elseif type(data.centipawns) == "number" or tonumber(data.centipawns) then
            d.centipawns = tonumber(data.centipawns)
        elseif type(data.eval) == "number" then
            d.centipawns = math.floor(data.eval * 100 + 0.5)
        else
            d.centipawns = 0
        end
        return d
    end

    function ReviewSystem.queryLichessApi(fen)
        if os.clock() < (ReviewSystem.liCooldownUntil or 0) then
            return nil, "lichess_cooldown"
        end
        local reqFn = findHttpRequest()
        if not reqFn then
            ReviewSystem.liCooldownUntil = os.clock() + 300
            return nil, "no_http"
        end
        local url = "https://lichess.org/api/cloud-eval?fen=" .. HttpService:UrlEncode(fen) .. "&multiPv=3"
        local ok, resp = pcall(reqFn, { Url = url, Method = "GET" })
        if ok and type(resp) == "table" and tonumber(resp.StatusCode) == 200 and type(resp.Body) == "string" then
            local okJson, parsed = pcall(function()
                return HttpService:JSONDecode(resp.Body)
            end)
            if okJson and type(parsed) == "table" and type(parsed.pvs) == "table" and #parsed.pvs >= 1 then
                local pv1 = parsed.pvs[1]
                local moves1 = type(pv1.moves) == "string" and string.split(pv1.moves, " ") or {}
                local bestMove = moves1[1]
                if type(bestMove) == "string" and #bestMove >= 4 then
                    local out = {
                        move = string.lower(bestMove),
                        depth = tonumber(parsed.depth) or 20,
                        source = "Lichess Cloud",
                        pv = moves1,
                    }
                    if pv1.mate ~= nil and tonumber(pv1.mate) and tonumber(pv1.mate) ~= 0 then
                        out.mate = tonumber(pv1.mate)
                    elseif tonumber(pv1.cp) then
                        out.centipawns = tonumber(pv1.cp)
                    else
                        out.centipawns = 0
                    end
                    local pv2 = parsed.pvs[2]
                    if type(pv2) == "table" and ReviewSystem.secondCache[fen] == nil then
                        local d2 = {}
                        if pv2.mate ~= nil and tonumber(pv2.mate) and tonumber(pv2.mate) ~= 0 then
                            d2.mate = tonumber(pv2.mate)
                        elseif tonumber(pv2.cp) then
                            d2.centipawns = tonumber(pv2.cp)
                        end
                        ReviewSystem.secondCache[fen] = ReviewSystem.apiDataToWhiteScore(d2)
                    end
                    return out, "Lichess Cloud"
                end
            end
        elseif not ok or type(resp) ~= "table" or (tonumber(resp.StatusCode) ~= 200 and tonumber(resp.StatusCode) ~= 404) then
            ReviewSystem.liCooldownUntil = os.clock() + 25
        end
        return nil, "lichess_unavailable"
    end

    function ReviewSystem.queryStockfishApi(fen, searchmoves)
        if os.clock() < (ReviewSystem.sfCooldownUntil or 0) then
            return nil, "api_cooldown"
        end
        local reqFn = findHttpRequest()
        if not reqFn then
            ReviewSystem.sfCooldownUntil = os.clock() + 300
            return nil, "no_http"
        end
        local payload = { fen = fen, depth = 12, variants = searchmoves and 1 or 3 }
        if searchmoves and searchmoves ~= "" then
            payload.searchmoves = searchmoves
        end
        local ok, resp = pcall(reqFn, {
            Url = "https://chess-api.com/v1",
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = HttpService:JSONEncode(payload),
        })
        if ok and type(resp) == "table" and tonumber(resp.StatusCode) == 200 and type(resp.Body) == "string" then
            local okJson, parsed = pcall(function()
                return HttpService:JSONDecode(resp.Body)
            end)
            if okJson and type(parsed) == "table" then
                local primary = normalizeApiResponse(fen, parsed)
                if primary then
                    if type(parsed.variants) == "table" and #parsed.variants >= 2 then
                        local v2 = normalizeApiResponse(fen, parsed.variants[2])
                        if v2 then
                            ReviewSystem.secondCache[fen] = ReviewSystem.apiDataToWhiteScore(v2)
                        end
                    end
                    return primary, "Stockfish API"
                end
            end
        end

        if not searchmoves or searchmoves == "" then
            local url = "https://stockfish.online/api/s/v2.php?fen=" .. HttpService:UrlEncode(fen) .. "&depth=12"
            local ok2, resp2 = pcall(reqFn, { Url = url, Method = "GET" })
            if ok2 and type(resp2) == "table" and tonumber(resp2.StatusCode) == 200 and type(resp2.Body) == "string" then
                local okJ2, p2 = pcall(function()
                    return HttpService:JSONDecode(resp2.Body)
                end)
                if okJ2 and type(p2) == "table" and p2.success then
                    local bestMove = type(p2.bestmove) == "string" and string.match(p2.bestmove, "bestmove%s+(%S+)") or nil
                    if bestMove then
                        local out = {
                            move = string.lower(bestMove),
                            depth = 12,
                            source = "Stockfish Online API",
                        }
                        if p2.mate ~= nil and tonumber(p2.mate) then
                            out.mate = tonumber(p2.mate)
                        elseif tonumber(p2.evaluation) then
                            out.centipawns = math.floor(tonumber(p2.evaluation) * 100 + 0.5)
                        else
                            out.centipawns = 0
                        end
                        return out, "Stockfish Online API"
                    end
                end
            end
        end

        ReviewSystem.sfCooldownUntil = os.clock() + 25
        return nil, "api_unavailable"
    end

    function ReviewSystem.seedFromCandidates(fen, _sideColor, candidates, depth)
        if type(fen) ~= "string" or type(candidates) ~= "table" or #candidates == 0 or ReviewSystem.evalCache[fen] then
            return
        end
        local function toApi(c)
            if not c or not c.move then return nil end
            local out = {
                move = string.lower(moveToCoordinates(c.move)),
                depth = depth or c.depth or 8,
                pv = c.line,
                source = "Claude 7.0 Local",
            }
            local hubScore = tonumber(c.score) or 0
            if math.abs(hubScore) >= MATE_SCORE - 256 then
                local plies = math.max(1, MATE_SCORE - math.abs(hubScore))
                local n = math.max(1, math.ceil(plies / 2))
                out.mate = (hubScore >= 0) and n or -n
            else
                out.centipawns = math.floor(hubScore + 0.5)
            end
            return out
        end
        local primary = toApi(candidates[1])
        if primary then
            ReviewSystem.evalCache[fen] = primary
            if candidates[2] and ReviewSystem.secondCache[fen] == nil then
                local second = toApi(candidates[2])
                if second then
                    ReviewSystem.secondCache[fen] = ReviewSystem.apiDataToWhiteScore(second)
                end
            end
        end
    end

    function ReviewSystem.queryLocalEngine(fen, searchmoves, fastLive)
        local only = nil
        if searchmoves and searchmoves ~= "" then
            only = {}
            for u in string.gmatch(searchmoves, "%S+") do
                only[string.lower(u)] = true
            end
        end
        if EngineCore.remoteEngineEnabled and not only and (EngineCore.foregroundWanted or 0) == 0 then
            local remoteRes = EngineCore.queryRemoteEngine(fen, {
                timeLimit = fastLive and 0.16 or 0.34,
                softLimit = fastLive and 0.08 or 0.20,
                maxDepth = fastLive and 14 or 16,
                multiPV = 2,
                style = "Normal",
            })
            if remoteRes and remoteRes.lines and #remoteRes.lines > 0 then
                local whiteToMove = string.match(fen, "^%S+ (%a)") == "w"
                local function rLineToApi(line, depthVal)
                    local out = {
                        move = string.lower(line.uci),
                        depth = depthVal or line.depth or 0,
                        pv = line.pv,
                        source = "Claude 7 Remote",
                    }
                    if math.abs(line.score) > 29700 then
                        local plies = math.max(1, 30000 - math.abs(line.score))
                        local moves = math.ceil(plies / 2)
                        out.mate = ((line.score > 0) == whiteToMove) and moves or -moves
                    else
                        out.centipawns = whiteToMove and line.score or -line.score
                    end
                    return out
                end
                local primary = rLineToApi(remoteRes.lines[1], remoteRes.depth)
                local second = remoteRes.lines[2] and rLineToApi(remoteRes.lines[2], remoteRes.depth) or nil
                return primary, nil, second
            end
        end
        local res = nil
        for attempt = 1, 3 do
            local waited = os.clock()
            while Claude1.isRunning() or (EngineCore.foregroundWanted or 0) > 0 do
                if not HUB.alive() or os.clock() - waited > (fastLive and 2.5 or 6.0) then
                    return nil
                end
                task.wait(0.05)
            end
            res = Claude1.search({
                fen = fen,
                timeLimit = fastLive and 0.16 or 0.34,
                softLimit = fastLive and 0.08 or 0.20,
                minDepth = fastLive and 3 or 4,
                maxDepth = fastLive and 12 or 14,
                multiPV = only and 1 or 2,
                style = "Normal",
                useBook = false,
                qchecks = false,
                singular = false,
                yield = task.wait,
                yieldEvery = fastLive and 0.0055 or 0.0075,
                yieldMin = fastLive and 0.0035 or 0.0045,
                yieldMax = fastLive and 0.0070 or 0.0095,
                onlyMoves = only,
                cancel = function()
                    return not HUB.alive() or (EngineCore.foregroundWanted or 0) > 0
                end,
            })
            if not HUB.alive() then
                return nil
            end
            if res and res.cancelled and (EngineCore.foregroundWanted or 0) > 0 then
                task.wait(0.08)
            else
                break
            end
        end
        local whiteToMove = string.match(fen, "^%S+ (%a)") == "w"
        local function lineToApi(line, depthVal)
            local out = {
                move = string.lower(line.uci),
                depth = depthVal or line.depth or 0,
                pv = line.pv,
                source = "Claude 7.0 Local",
            }
            if math.abs(line.score) > 29700 then
                local n = math.max(1, math.ceil((30000 - math.abs(line.score)) / 2))
                local m = (line.score > 0) and n or -n
                out.mate = whiteToMove and m or -m
            else
                out.centipawns = whiteToMove and line.score or -line.score
            end
            return out
        end
        if res and res.lines and #res.lines > 0 then
            local primary = lineToApi(res.lines[1], res.depth)
            if not only and #res.lines >= 2 and ReviewSystem.secondCache[fen] == nil then
                ReviewSystem.secondCache[fen] = ReviewSystem.apiDataToWhiteScore(lineToApi(res.lines[2], res.depth))
            end
            return primary, "Claude 7.0 Local"
        end
        return nil
    end

    function ReviewSystem.evalPosition(fen, fastLive)
        if ReviewSystem.evalCache[fen] then
            return ReviewSystem.evalCache[fen]
        end
        local mode = ReviewSystem.sourceMode or "Auto"
        local d, src
        if mode == "Auto" then
            d, src = ReviewSystem.queryStockfishApi(fen, nil)
            if not d then
                d, src = ReviewSystem.queryLichessApi(fen)
            end
        elseif mode == "Stockfish" then
            d, src = ReviewSystem.queryStockfishApi(fen, nil)
        elseif mode == "Lichess" then
            d, src = ReviewSystem.queryLichessApi(fen)
            if not d then
                d, src = ReviewSystem.queryStockfishApi(fen, nil)
            end
        end
        if not d then
            d, src = ReviewSystem.queryLocalEngine(fen, nil, fastLive)
        end
        if d then
            d.source = src or d.source
            ReviewSystem.evalCache[fen] = d
            ReviewSystem.backendUsed = d.source or "Ready"
        end
        return d
    end

    function ReviewSystem.secondBestEval(fenBefore, bestUci, fastLive)
        if ReviewSystem.secondCache[fenBefore] ~= nil then
            return ReviewSystem.secondCache[fenBefore] or nil
        end
        local mode = ReviewSystem.sourceMode or "Auto"
        if not fastLive and (mode == "Lichess" or mode == "Auto") then
            ReviewSystem.queryLichessApi(fenBefore)
            if ReviewSystem.secondCache[fenBefore] ~= nil then
                return ReviewSystem.secondCache[fenBefore] or nil
            end
        end

        local legalMoves = EngineCore.legalMovesForFen(fenBefore)
        local rest = {}
        local bestLow = string.lower(bestUci or "")
        for _, mv in ipairs(legalMoves) do
            local u = string.lower(moveToCoordinates(mv))
            if u ~= bestLow then
                table.insert(rest, u)
            end
        end
        if #rest == 0 then
            ReviewSystem.secondCache[fenBefore] = false
            return nil
        end
        local searchmoves = table.concat(rest, " ")
        local d
        if not fastLive and (mode == "Auto" or mode == "Stockfish" or mode == "Lichess") then
            d = ReviewSystem.queryStockfishApi(fenBefore, searchmoves)
        end
        if not d then
            d = ReviewSystem.queryLocalEngine(fenBefore, searchmoves, fastLive)
        end
        if not d then
            ReviewSystem.secondCache[fenBefore] = false
            return nil
        end
        local sc = ReviewSystem.apiDataToWhiteScore(d)
        ReviewSystem.secondCache[fenBefore] = sc
        return sc
    end

    function ReviewSystem.isTacticalSacrifice(uci, fenBefore, fenAfter, replyUci)
        if type(uci) ~= "string" or #uci < 4 then
            return false
        end
        local fromSq = string.sub(uci, 1, 2)
        local toSq = string.sub(uci, 3, 4)
        local movedPiece = ReviewSystem.pieceAtFen(fenBefore, fromSq)
        local mvVal = movedPiece and PIECE_VAL[movedPiece] or 0
        if mvVal < 3 then
            return false
        end
        local takenPiece = ReviewSystem.pieceAtFen(fenBefore, toSq)
        local capVal = takenPiece and PIECE_VAL[takenPiece] or 0
        if capVal >= mvVal then
            return false
        end
        if replyUci and string.sub(string.lower(replyUci), 3, 4) == toSq and (mvVal - capVal) >= 2 then
            return true
        end
        local boardAfter, metaAfter = EngineCore.fenToBoardState(fenAfter)
        if boardAfter and metaAfter then
            local moverColor = opposite(metaAfter.turn)
            local tf, tr = squareCoordinates(toSq)
            if tf and tr and isSquareAttacked(boardAfter, tf, tr, metaAfter.turn) then
                if not isSquareAttacked(boardAfter, tf, tr, moverColor) and (mvVal - capVal) >= 2 then
                    return true
                end
            end
        end
        return false
    end

    function ReviewSystem.classifyPly(ply, uci, fenBefore, fenAfter, legalBefore, legalAfter, prevRec, san, fastLive)
        local mover = (ply % 2 == 1) and 1 or -1
        local rec = {
            ply = ply,
            uci = string.lower(uci),
            san = san or uci,
            mover = mover,
            drop = 0,
            cls = "good",
            evalAfter = 0,
            evalBefore = 0,
            bestUci = nil,
            pv = nil,
            source = ReviewSystem.backendUsed,
        }

        if legalBefore <= 1 then
            local d1 = legalAfter > 0 and ReviewSystem.evalPosition(fenAfter, fastLive) or nil
            rec.evalAfter = d1 and ReviewSystem.apiDataToWhiteScore(d1) or (prevRec and prevRec.evalAfter or 0)
            rec.cls = "forced"
            return rec
        end

        local d0 = ReviewSystem.evalPosition(fenBefore, fastLive)
        if not d0 then
            return nil
        end
        local s0 = ReviewSystem.apiDataToWhiteScore(d0)
        rec.evalBefore = s0
        rec.bestUci = string.lower(d0.move or "")
        rec.pv = d0.pv
        rec.source = d0.source or ReviewSystem.backendUsed

        if legalAfter == 0 then
            local boardAfter = EngineCore.fenToBoardState(fenAfter)
            local oppColor = mover == 1 and "black" or "white"
            if boardAfter and isKingInCheck(boardAfter, oppColor) then
                rec.evalAfter = mover == 1 and 29900 or -29900
                rec.cls = "best"
            else
                rec.evalAfter = 0
                rec.cls = "good"
            end
            return rec
        end

        local d1 = ReviewSystem.evalPosition(fenAfter, fastLive)
        if not d1 then
            return nil
        end
        local s1 = ReviewSystem.apiDataToWhiteScore(d1)
        rec.evalAfter = s1

        local before = ReviewSystem.winPct(mover == 1 and s0 or -s0)
        local after = ReviewSystem.winPct(mover == 1 and s1 or -s1)
        local drop = math.max(0, before - after)
        local best = string.lower(d0.move or "")
        local isBest = (rec.uci == best) or drop <= 0.35

        rec.drop = drop
        rec.winBefore = before
        rec.winAfter = after

        if drop < 2.2 and before < 85 and after >= 42 and ReviewSystem.isTacticalSacrifice(rec.uci, fenBefore, fenAfter, d1.move) then
            rec.cls = "brilliant"
        elseif isBest then
            rec.cls = "best"
            if (rec.uci == best or drop <= 0.5) and before < 92 and legalBefore > 2 then
                local secondScore = ReviewSystem.secondBestEval(fenBefore, best, fastLive)
                if secondScore then
                    local secondWin = ReviewSystem.winPct(mover == 1 and secondScore or -secondScore)
                    if (before - secondWin) >= 15 then
                        rec.cls = "great"
                    end
                end
            end
        elseif ply <= 8 and drop <= 1.2 and not Claude1.isRunning() and Claude1.openingName(fenAfter) then
            rec.cls = "book"
        elseif drop < 2.0 then
            rec.cls = "excellent"
        elseif drop < 10.0 then
            rec.cls = "good"
        elseif drop < 20.0 then
            rec.cls = "inaccuracy"
        elseif drop < 30.0 then
            rec.cls = "mistake"
        else
            rec.cls = "blunder"
        end

        if (rec.cls == "inaccuracy" or rec.cls == "mistake") and before >= 60 and prevRec
            and (prevRec.cls == "mistake" or prevRec.cls == "blunder") then
            rec.cls = "miss"
        end

        return rec
    end

    function ReviewSystem.captureGameSnapshot(session)
        if not session or type(session.ucis) ~= "table" or #session.ucis == 0 then
            return
        end
        local copiedUcis = {}
        for i, u in ipairs(session.ucis) do
            copiedUcis[i] = u
        end
        local copiedSans = {}
        if type(session.sans) == "table" then
            for i, s in ipairs(session.sans) do
                copiedSans[i] = s
            end
        end
        ReviewSystem.latestGame = {
            id = session.id,
            kind = session.kind or "chessclub",
            startFen = (type(session.startFen) == "string" and session.startFen ~= "") and session.startFen or STD_START_FEN,
            ucis = copiedUcis,
            sans = copiedSans,
            myColor = session.myColor or 1,
            over = session.over == true,
        }
    end

    function ReviewSystem.resolveTargetGame(selectedSide)
        local session = BoardTracker.getSessionData(selectedSide)
        if session and type(session.ucis) == "table" and #session.ucis > 0 then
            ReviewSystem.captureGameSnapshot(session)
            return ReviewSystem.latestGame
        end
        if ReviewSystem.latestGame and #ReviewSystem.latestGame.ucis > 0 then
            return ReviewSystem.latestGame
        end
        return nil
    end

    function ReviewSystem.buildPositions(startFen, ucis, cachedSans, allowYield)
        local fen = (type(startFen) == "string" and startFen ~= "") and startFen or STD_START_FEN
        local legal0 = EngineCore.legalMovesForFen(fen)
        if not legal0 then
            return nil, nil, nil
        end
        local fens = { fen }
        local legal = { #legal0 }
        local sans = {}

        for i, rawUci in ipairs(ucis) do
            local nextFen, sanStr = EngineCore.applyUciToFenAndSan(fen, rawUci)
            if not nextFen then
                nextFen = Claude1.applyMove(fen, rawUci)
                sanStr = rawUci
            end
            if not nextFen then
                break
            end
            local chosenSan = (cachedSans and cachedSans[i]) or sanStr or rawUci
            table.insert(sans, chosenSan)
            fen = nextFen
            table.insert(fens, fen)
            local legalN = EngineCore.legalMovesForFen(fen)
            table.insert(legal, #legalN)
            if allowYield and i % 10 == 0 then
                task.wait()
            end
        end
        return fens, legal, sans
    end

    function ReviewSystem.advanceLivePositions(targetUcis, cachedSans)
        local prevMoves = ReviewSystem.liveMoves or {}
        local fens = ReviewSystem.liveFens
        local legal = ReviewSystem.liveLegal
        local sans = ReviewSystem.liveSans
        local prefixMatch = (#prevMoves > 0) and (#fens == #prevMoves + 1) and (#targetUcis >= #prevMoves)
        if prefixMatch then
            for i = 1, #prevMoves do
                if prevMoves[i] ~= targetUcis[i] then
                    prefixMatch = false
                    break
                end
            end
        end
        if not prefixMatch then
            return ReviewSystem.buildPositions(ReviewSystem.liveStartFen, targetUcis, cachedSans, true)
        end
        local fen = fens[#fens]
        for i = #prevMoves + 1, #targetUcis do
            local rawUci = targetUcis[i]
            local nextFen, sanStr = EngineCore.applyUciToFenAndSan(fen, rawUci)
            if not nextFen then
                nextFen = Claude1.applyMove(fen, rawUci)
                sanStr = rawUci
            end
            if not nextFen then
                break
            end
            local chosenSan = (cachedSans and cachedSans[i]) or sanStr or rawUci
            table.insert(sans, chosenSan)
            fen = nextFen
            table.insert(fens, fen)
            local legalN = EngineCore.legalMovesForFen(fen)
            table.insert(legal, #legalN)
            if (i - #prevMoves) % 10 == 0 then
                task.wait()
            end
        end
        return fens, legal, sans
    end

    function ReviewSystem.summarise()
        local my = ReviewSystem.myColor or 1
        local acc = { [1] = { sum = 0, n = 0 }, [-1] = { sum = 0, n = 0 } }
        local countsAll = {}
        local countsMine = {}
        for _, rec in ipairs(ReviewSystem.plies) do
            if rec.cls ~= "forced" then
                local a = acc[rec.mover]
                a.sum += ReviewSystem.accuracyPct(rec.drop)
                a.n += 1
            end
            countsAll[rec.cls] = (countsAll[rec.cls] or 0) + 1
            if rec.mover == my then
                countsMine[rec.cls] = (countsMine[rec.cls] or 0) + 1
            end
        end
        return {
            whiteAcc = acc[1].n > 0 and (acc[1].sum / acc[1].n) or nil,
            blackAcc = acc[-1].n > 0 and (acc[-1].sum / acc[-1].n) or nil,
            countsAll = countsAll,
            countsMine = countsMine,
        }
    end

    function ReviewSystem.clearLiveVisuals(resetState)
        ReviewSystem.liveToken += 1
        ReviewSystem.liveRunning = false
        if resetState ~= false then
            ReviewSystem.liveGameId = nil
            ReviewSystem.liveMoves = {}
            ReviewSystem.liveSans = {}
            ReviewSystem.liveFens = {}
            ReviewSystem.liveLegal = {}
            ReviewSystem.livePlies = {}
            ReviewSystem.liveLastRec = nil
            ReviewSystem.liveStatusText = "Live Review: waiting for moves..."
        end
        if EngineCore.ReviewAnimator then
            EngineCore.ReviewAnimator.clearLiveVisuals()
        end
        if type(ReviewSystem.onLiveUiRefresh) == "function" then
            ReviewSystem.onLiveUiRefresh()
        end
    end

    function ReviewSystem.renderCurrentLiveAnnotation(animateNew)
        if not ReviewSystem.liveEnabled or ReviewSystem.active then
            if EngineCore.ReviewAnimator then
                EngineCore.ReviewAnimator.clearLiveVisuals()
            end
            return
        end
        local session = BoardTracker.getSessionData(nil)
        local ply = #ReviewSystem.liveMoves
        local rec = ply >= 1 and ReviewSystem.livePlies[ply] or ReviewSystem.liveLastRec
        if not session or not rec then
            return
        end
        local rawUci = rec.uci or ReviewSystem.liveMoves[ply]
        if type(rawUci) ~= "string" or #rawUci < 4 then
            return
        end
        local norm = EngineCore.normalizeCastlingUci(nil, (ply % 2 == 1) and "white" or "black", rawUci)
        local fromSq = string.sub(norm, 1, 2)
        local toSq = string.sub(norm, 3, 4)
        local animKey = tostring(ReviewSystem.liveGameId or "live") .. ":" .. tostring(ply)
        local shouldAnimate = false
        if animateNew and (rec.cls == "great" or rec.cls == "brilliant") and not ReviewSystem.playedLiveAnimKeys[animKey] then
            ReviewSystem.playedLiveAnimKeys[animKey] = true
            shouldAnimate = true
        end
        EngineCore.ReviewAnimator.renderLiveAnnotation(fromSq, toSq, rec.cls, shouldAnimate)
    end

    function ReviewSystem.onLiveSessionTick(session)
        if not ReviewSystem.liveEnabled or ReviewSystem.active or ReviewSystem.reviewing then
            if EngineCore.ReviewAnimator then
                EngineCore.ReviewAnimator.clearLiveVisuals()
            end
            return
        end
        if not session or type(session.ucis) ~= "table" or #session.ucis == 0 then
            if ReviewSystem.liveGameId ~= nil then
                ReviewSystem.clearLiveVisuals(true)
            end
            return
        end

        local ucis = session.ucis
        local total = #ucis
        local sid = session.id or "chessclub"
        if sid ~= ReviewSystem.liveGameId or total < #ReviewSystem.liveMoves then
            ReviewSystem.liveToken += 1
            ReviewSystem.liveRunning = false
            ReviewSystem.liveGameId = sid
            ReviewSystem.liveStartFen = (type(session.startFen) == "string" and session.startFen ~= "") and session.startFen or STD_START_FEN
            ReviewSystem.liveMoves = {}
            ReviewSystem.liveSans = {}
            ReviewSystem.liveFens = {}
            ReviewSystem.liveLegal = {}
            ReviewSystem.livePlies = {}
            ReviewSystem.liveLastRec = nil
            ReviewSystem.playedLiveAnimKeys = {}
            if EngineCore.ReviewAnimator then
                EngineCore.ReviewAnimator.clearLiveVisuals()
            end
        end

        if total == #ReviewSystem.liveMoves and ReviewSystem.livePlies[total] then
            return
        end
        if ReviewSystem.liveRunning then
            return
        end

        ReviewSystem.liveRunning = true
        local token = ReviewSystem.liveToken
        local targetUcis = {}
        for i = 1, total do
            targetUcis[i] = string.lower(ucis[i])
        end
        local cachedSans = session.sans

        task.spawn(function()
            local fens, legal, sans = ReviewSystem.advanceLivePositions(targetUcis, cachedSans)
            if not HUB.alive() or token ~= ReviewSystem.liveToken or not fens or #fens < 2 then
                if token == ReviewSystem.liveToken then
                    ReviewSystem.liveRunning = false
                end
                return
            end

            ReviewSystem.liveMoves = targetUcis
            ReviewSystem.liveFens = fens
            ReviewSystem.liveLegal = legal
            ReviewSystem.liveSans = sans

            -- Rate the latest ply FIRST for instant live eval/badge feedback, then backfill older unrated plies
            local order = {}
            local latestPly = #targetUcis
            if not ReviewSystem.livePlies[latestPly] then
                table.insert(order, latestPly)
            end
            for p = math.max(1, latestPly - 1), 1, -1 do
                if not ReviewSystem.livePlies[p] then
                    table.insert(order, p)
                end
            end

            for _, ply in ipairs(order) do
                if not HUB.alive() or token ~= ReviewSystem.liveToken or not ReviewSystem.liveEnabled or ReviewSystem.active then
                    break
                end
                if not ReviewSystem.livePlies[ply] then
                    if ply == latestPly then
                        ReviewSystem.liveStatusText = string.format("Live rating ply %d (%s)...", ply, ReviewSystem.sourceDisplayLabel())
                        if type(ReviewSystem.onLiveUiRefresh) == "function" then
                            ReviewSystem.onLiveUiRefresh()
                        end
                    end
                    local rec = ReviewSystem.classifyPly(
                        ply,
                        targetUcis[ply],
                        fens[ply],
                        fens[ply + 1],
                        legal[ply] or 20,
                        legal[ply + 1] or 20,
                        ReviewSystem.livePlies[ply - 1],
                        sans[ply],
                        true
                    )
                    if not HUB.alive() or token ~= ReviewSystem.liveToken or not ReviewSystem.liveEnabled or ReviewSystem.active then
                        break
                    end
                    if rec then
                        ReviewSystem.livePlies[ply] = rec
                        if ply == latestPly then
                            ReviewSystem.liveLastRec = rec
                            local sty = EngineCore.ReviewAnimator.CLS_STYLES[rec.cls]
                            ReviewSystem.liveStatusText = string.format(
                                "Last: %s [%s] • %s • %s",
                                tostring(rec.san or rec.uci),
                                sty and sty.short or rec.cls,
                                ReviewSystem.formatWhiteEval(rec.evalAfter or 0),
                                tostring(rec.source or ReviewSystem.backendUsed)
                            )
                            if EngineCore.DockedEvalBar then
                                EngineCore.DockedEvalBar.update(ReviewSystem.scoreToHubScore(rec.evalAfter or 0))
                            end
                            ReviewSystem.renderCurrentLiveAnnotation(true)
                            if type(ReviewSystem.onLiveUiRefresh) == "function" then
                                ReviewSystem.onLiveUiRefresh()
                            end
                        end
                    end
                end
                task.wait()
            end

            if token == ReviewSystem.liveToken then
                ReviewSystem.liveRunning = false
            end
        end)
    end

    function ReviewSystem.syncBoardForCurrentPly()
        if not ReviewSystem.active or not EngineCore.windowFocused then
            return
        end
        local ply = math.clamp(ReviewSystem.viewPly or 0, 0, #ReviewSystem.moves)
        local fen = ReviewSystem.fens[ply + 1]
        if not fen then
            return
        end
        local rec = ply >= 1 and ReviewSystem.plies[ply] or nil
        local rawUci = (rec and rec.uci) or ReviewSystem.moves[ply]
        local fromSq, toSq = nil, nil
        if type(rawUci) == "string" and #rawUci >= 4 then
            local bBefore = ReviewSystem.fens[ply] and EngineCore.fenToBoardState(ReviewSystem.fens[ply]) or nil
            local sideColor = (ply % 2 == 1) and "white" or "black"
            local norm = EngineCore.normalizeCastlingUci(bBefore, sideColor, rawUci)
            fromSq = string.sub(norm, 1, 2)
            toSq = string.sub(norm, 3, 4)
        end

        local liveSession = BoardTracker.getSessionData(nil)
        local livePly = (liveSession and type(liveSession.ucis) == "table") and #liveSession.ucis or -1
        local liveMatchesPly = liveSession ~= nil
            and liveSession.id == ReviewSystem.gameId
            and ply == livePly

        local evalWhite = (ply == 0 and 0)
            or (rec and rec.evalAfter)
            or (ReviewSystem.plies[ply - 1] and ReviewSystem.plies[ply - 1].evalAfter)
            or 0
        if EngineCore.DockedEvalBar then
            EngineCore.DockedEvalBar.update(ReviewSystem.scoreToHubScore(evalWhite))
        end

        EngineCore.ReviewAnimator.renderReviewState(fen, fromSq, toSq, rec, not liveMatchesPly)
    end

    function ReviewSystem.stepToPly(targetPly)
        local total = #ReviewSystem.moves
        ReviewSystem.viewPly = math.clamp(tonumber(targetPly) or 0, 0, total)
        ReviewSystem.syncBoardForCurrentPly()
        if type(ReviewSystem.onUiRefresh) == "function" then
            ReviewSystem.onUiRefresh()
        end
    end

    function ReviewSystem.stopReview()
        ReviewSystem.runToken += 1
        ReviewSystem.reviewing = false
        if type(ReviewSystem.onUiRefresh) == "function" then
            ReviewSystem.onUiRefresh()
        end
    end

    function ReviewSystem.startReview(selectedSide)
        local gameData = ReviewSystem.resolveTargetGame(selectedSide)
        if not gameData or not gameData.ucis or #gameData.ucis == 0 then
            ReviewSystem.progressText = "No completed or active game moves recorded yet."
            if type(ReviewSystem.onUiRefresh) == "function" then
                ReviewSystem.onUiRefresh()
            end
            return false
        end

        ReviewSystem.sfCooldownUntil = 0
        ReviewSystem.liCooldownUntil = 0
        ReviewSystem.runToken += 1
        local token = ReviewSystem.runToken
        ReviewSystem.reviewing = true
        ReviewSystem.active = true
        ReviewSystem.gameId = gameData.id
        ReviewSystem.startFen = gameData.startFen
        ReviewSystem.myColor = gameData.myColor or 1

        local fens, legal, sans = ReviewSystem.buildPositions(gameData.startFen, gameData.ucis, gameData.sans, false)
        if not fens or #fens < 2 then
            ReviewSystem.reviewing = false
            ReviewSystem.progressText = "Failed to reconstruct move positions for review."
            if type(ReviewSystem.onUiRefresh) == "function" then
                ReviewSystem.onUiRefresh()
            end
            return false
        end

        ReviewSystem.moves = {}
        for i = 1, #sans do
            ReviewSystem.moves[i] = string.lower(gameData.ucis[i])
        end
        ReviewSystem.fens = fens
        ReviewSystem.legalCounts = legal
        ReviewSystem.sans = sans
        ReviewSystem.plies = {}
        ReviewSystem.viewPly = #ReviewSystem.moves
        ReviewSystem.progressText = string.format("Reviewing 0/%d (%s)...", #ReviewSystem.moves, ReviewSystem.sourceDisplayLabel())

        if type(ReviewSystem.onUiRefresh) == "function" then
            ReviewSystem.onUiRefresh()
        end
        ReviewSystem.syncBoardForCurrentPly()

        task.spawn(function()
            local total = #ReviewSystem.moves
            for ply = 1, total do
                if not HUB.alive() or token ~= ReviewSystem.runToken then
                    return
                end
                local rec = ReviewSystem.classifyPly(
                    ply,
                    ReviewSystem.moves[ply],
                    ReviewSystem.fens[ply],
                    ReviewSystem.fens[ply + 1],
                    ReviewSystem.legalCounts[ply] or 20,
                    ReviewSystem.legalCounts[ply + 1] or 20,
                    ReviewSystem.plies[ply - 1],
                    ReviewSystem.sans[ply]
                )
                if not HUB.alive() or token ~= ReviewSystem.runToken then
                    return
                end
                if rec then
                    ReviewSystem.plies[ply] = rec
                    ReviewSystem.progressText = string.format(
                        "Reviewed %d/%d • %s",
                        ply, total, tostring(rec.source or ReviewSystem.backendUsed)
                    )
                    if ReviewSystem.viewPly == ply then
                        ReviewSystem.syncBoardForCurrentPly()
                    end
                    if type(ReviewSystem.onUiRefresh) == "function" then
                        ReviewSystem.onUiRefresh()
                    end
                end
                task.wait(0.02)
            end
            if HUB.alive() and token == ReviewSystem.runToken then
                ReviewSystem.reviewing = false
                ReviewSystem.progressText = string.format(
                    "Review complete (%d moves • %s)",
                    total, ReviewSystem.backendUsed
                )
                if type(ReviewSystem.onUiRefresh) == "function" then
                    ReviewSystem.onUiRefresh()
                end
            end
        end)
        return true
    end

    EngineCore.ReviewSystem = ReviewSystem
end

BoardTracker.onArchiveGame = function(gameObj)
    if EngineCore.ReviewSystem then
        EngineCore.ReviewSystem.captureGameSnapshot(gameObj)
    end
end

-- Must exist before helper methods are assigned below.
local MobileSupport = {
    BASE_MENU_WIDTH = 520,
    BASE_MENU_HEIGHT = 600,
    COLLAPSED_MENU_HEIGHT = 64,
    BASE_MENU_SCALE = 0.92,
    menuTargetScale = 0.92,
    expandedFrameHeight = 600,
    responsiveViewportConnection = nil,
}

function MobileSupport.tryCopyText(text) local environment = rawget(_G,
"TWITCHYS_ENV") if type(environment) == "table" and
type(environment.CopyText) == "function" then local succeeded, copied =
pcall(environment.CopyText, text) if succeeded and copied ~= false then
return true end end

    local globalEnvironment = _G
    local getEnvironment = rawget(_G, "getgenv")
    if type(getEnvironment) == "function" then
        local succeeded, result = pcall(getEnvironment)
        if succeeded and type(result) == "table" then
            globalEnvironment = result
        end
    end

    for _, name in ipairs({ "setclipboard", "toclipboard", "set_clipboard" }) do
        local copyFunction = rawget(globalEnvironment, name) or rawget(_G, name)
        if type(copyFunction) == "function" then
            local succeeded = pcall(copyFunction, text)
            if succeeded then
                return true
            end
        end
    end

    return false

end

local function addCorner(object, radius) local corner =
Instance.new("UICorner") corner.CornerRadius = UDim.new(0, radius)
corner.Parent = object return corner end

local function addStroke(object, color, transparency, thickness) local
stroke = Instance.new("UIStroke") stroke.Color = color
stroke.Transparency = transparency stroke.Thickness = thickness or 1
stroke.Parent = object return stroke end

local function createLabel(parent, name, text, position, size, textSize,
color, font) local label = Instance.new("TextLabel") label.Name = name
label.BackgroundTransparency = 1 label.Position = position label.Size =
size label.Font = font or Enum.Font.Gotham label.Text = text
label.TextSize = textSize label.TextColor3 = color label.TextXAlignment
= Enum.TextXAlignment.Left label.TextYAlignment =
Enum.TextYAlignment.Center label.Parent = parent return label end

local function createButton(parent, name, text, position, size,
backgroundColor) local button = Instance.new("TextButton") button.Name =
name button.Position = position button.Size = size
button.BackgroundColor3 = backgroundColor button.BorderSizePixel = 0
button.AutoButtonColor = false button.Font = Enum.Font.GothamBold
button.Text = text button.TextSize = 12 button.TextColor3 = THEME.text
button.Parent = parent

    addCorner(button, 10)
    addStroke(button, Color3.new(1, 1, 1), 0.88, 1)

    button.MouseEnter:Connect(function()
        TweenService:Create(
            button,
            TweenInfo.new(0.12),
            { BackgroundTransparency = 0.08 }
        ):Play()
    end)

    button.MouseLeave:Connect(function()
        TweenService:Create(
            button,
            TweenInfo.new(0.12),
            { BackgroundTransparency = 0 }
        ):Play()
    end)

    return button

end

local function createPanel(parent, name, position, size) local panel =
Instance.new("Frame") panel.Name = name panel.Position = position
panel.Size = size panel.BackgroundColor3 = THEME.surface
panel.BorderSizePixel = 0 panel.Parent = parent addCorner(panel, 13)
addStroke(panel, Color3.fromRGB(113, 124, 164), 0.78, 1) return panel
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = GUI_NAME
screenGui:SetAttribute("Build", "CLAUDE6_GEMINI_CHESSCLUB")
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = false
screenGui.DisplayOrder = 1500
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = PlayerGui

local mainFrame = Instance.new("Frame")
mainFrame.Name = "Hub"
mainFrame.Size = UDim2.fromOffset(520, 600)
mainFrame.Position = UDim2.fromOffset(35, 75)
mainFrame.BackgroundColor3 = Color3.fromRGB(14, 16, 22)
mainFrame.BackgroundTransparency = 0.04
mainFrame.BorderSizePixel = 0
mainFrame.ClipsDescendants = true
mainFrame.Active = true
mainFrame.Visible = false
mainFrame.Parent = screenGui
addCorner(mainFrame, 18)
addStroke(mainFrame, Color3.fromRGB(110, 140, 215), 0.42, 1.2)

local menuScale = Instance.new("UIScale")
menuScale.Scale = 0.92
menuScale.Parent = mainFrame

local header = Instance.new("Frame")
header.Name = "DragHeader"
header.Size = UDim2.new(1, 0, 0, 64)
header.BackgroundColor3 = THEME.header
header.BorderSizePixel = 0
header.Active = true
header.Parent = mainFrame

MobileSupport.headerGradient = Instance.new("UIGradient")
MobileSupport.headerGradient.Color = ColorSequence.new({
    ColorSequenceKeypoint.new(0, Color3.fromRGB(36, 42, 68)),
    ColorSequenceKeypoint.new(0.5, Color3.fromRGB(26, 26, 36)),
    ColorSequenceKeypoint.new(1, Color3.fromRGB(18, 20, 28)),
})
MobileSupport.headerGradient.Rotation = 10
MobileSupport.headerGradient.Parent = header

MobileSupport.titleLabel = createLabel(
    header, "Title", "Claude <font color=\"#D97757\">6</font>  <font size=\"11\" color=\"#7AA2F7\">GEMINI EDITION</font>",
    UDim2.fromOffset(18, 6), UDim2.new(1, -118, 0, 26), 21, THEME.text, Enum.Font.GothamBold
)
MobileSupport.titleLabel.ZIndex = 3
MobileSupport.titleLabel.RichText = true

do
    local headerLine = Instance.new("Frame")
    headerLine.Name = "AccentLine"
    headerLine.Position = UDim2.new(0, 0, 1, -1)
    headerLine.Size = UDim2.new(1, 0, 0, 1)
    headerLine.BackgroundColor3 = Color3.fromRGB(122, 162, 247)
    headerLine.BackgroundTransparency = 0.65
    headerLine.BorderSizePixel = 0
    headerLine.Parent = header

    local pillStrip = Instance.new("Frame")
    pillStrip.Name = "HeaderPills"
    pillStrip.Position = UDim2.fromOffset(18, 36)
    pillStrip.Size = UDim2.new(1, -120, 0, 20)
    pillStrip.BackgroundTransparency = 1
    pillStrip.ZIndex = 3
    pillStrip.Parent = header

    local layout = Instance.new("UIListLayout")
    layout.FillDirection = Enum.FillDirection.Horizontal
    layout.Padding = UDim.new(0, 6)
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Parent = pillStrip

    local function makePill(name, txt, bg, fg, order)
        local lbl = Instance.new("TextLabel")
        lbl.Name = name
        lbl.LayoutOrder = order
        lbl.AutomaticSize = Enum.AutomaticSize.X
        lbl.Size = UDim2.fromOffset(0, 18)
        lbl.BackgroundColor3 = bg
        lbl.BorderSizePixel = 0
        lbl.Font = Enum.Font.GothamBold
        lbl.Text = "  " .. txt .. "  "
        lbl.TextSize = 10
        lbl.TextColor3 = fg
        lbl.ZIndex = 4
        lbl.Parent = pillStrip
        addCorner(lbl, 6)
        addStroke(lbl, Color3.new(1, 1, 1), 0.88, 1)
        return lbl
    end

    MobileSupport.headerPills = {
        fp = makePill("FPPill", "FP: OFF", Color3.fromRGB(34, 38, 52), THEME.muted, 1),
        live = makePill("LivePill", "LIVE: ON", Color3.fromRGB(28, 72, 56), THEME.success, 2),
        engine = makePill("EnginePill", "BLITZ • NORMAL", Color3.fromRGB(38, 48, 76), THEME.accent2, 3),
    }
end

MobileSupport.minimizeButton = createButton(header, "Minimize", "—", UDim2.new(1, -82, 0, 18), UDim2.fromOffset(28, 28), THEME.surface3)
MobileSupport.minimizeButton.TextSize = 17
MobileSupport.minimizeButton.ZIndex = 4

MobileSupport.closeButton = createButton(header, "Close", "×", UDim2.new(1, -46, 0, 18), UDim2.fromOffset(28, 28), Color3.fromRGB(105, 46, 65))
MobileSupport.closeButton.TextSize = 16
MobileSupport.closeButton.ZIndex = 4

local tabBar = Instance.new("Frame")
tabBar.Name = "Tabs"
tabBar.Position = UDim2.fromOffset(14, 72)
tabBar.Size = UDim2.new(1, -28, 0, 34)
tabBar.BackgroundTransparency = 1
tabBar.Parent = mainFrame

MobileSupport.analyzeTab = createButton(tabBar, "AnalyzeTab", "ANALYZE", UDim2.fromOffset(0, 0), UDim2.new(0.25, -4, 1, 0), THEME.accent)
MobileSupport.threatsTab = createButton(tabBar, "ThreatsTab", "THREATS", UDim2.new(0.25, 2, 0, 0), UDim2.new(0.25, -4, 1, 0), THEME.surface2)
MobileSupport.reviewTab = createButton(tabBar, "ReviewTab", "REVIEW", UDim2.new(0.50, 2, 0, 0), UDim2.new(0.25, -4, 1, 0), THEME.surface2)
MobileSupport.settingsTab = createButton(tabBar, "SettingsTab", "SETTINGS", UDim2.new(0.75, 2, 0, 0), UDim2.new(0.25, -2, 1, 0), THEME.surface2)

local contentHolder = Instance.new("ScrollingFrame")
contentHolder.Name = "Content"
contentHolder.Position = UDim2.fromOffset(14, 114)
contentHolder.Size = UDim2.new(1, -28, 0, 434)
contentHolder.BackgroundTransparency = 1
contentHolder.BorderSizePixel = 0
contentHolder.CanvasSize = UDim2.fromOffset(0, 434)
contentHolder.AutomaticCanvasSize = Enum.AutomaticSize.None
contentHolder.ScrollingDirection = Enum.ScrollingDirection.Y
contentHolder.ScrollBarThickness = 4
contentHolder.ScrollBarImageColor3 = THEME.accent2
contentHolder.ScrollBarImageTransparency = 0.25
contentHolder.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
contentHolder.ClipsDescendants = true
contentHolder.Parent = mainFrame

MobileSupport.analyzePage = Instance.new("Frame")
MobileSupport.analyzePage.Name = "AnalyzePage"
MobileSupport.analyzePage.Size = UDim2.new(1, 0, 0, 434)
MobileSupport.analyzePage.BackgroundTransparency = 1
MobileSupport.analyzePage.Parent = contentHolder

MobileSupport.threatsPage = Instance.new("Frame")
MobileSupport.threatsPage.Name = "ThreatsPage"
MobileSupport.threatsPage.Size = UDim2.new(1, 0, 0, 434)
MobileSupport.threatsPage.BackgroundTransparency = 1
MobileSupport.threatsPage.Visible = false
MobileSupport.threatsPage.Parent = contentHolder

MobileSupport.reviewPage = Instance.new("Frame")
MobileSupport.reviewPage.Name = "ReviewPage"
MobileSupport.reviewPage.Size = UDim2.new(1, 0, 0, 434)
MobileSupport.reviewPage.BackgroundTransparency = 1
MobileSupport.reviewPage.Visible = false
MobileSupport.reviewPage.Parent = contentHolder

MobileSupport.settingsPage = Instance.new("Frame")
MobileSupport.settingsPage.Name = "SettingsPage"
MobileSupport.settingsPage.Size = UDim2.new(1, 0, 0, 802)
MobileSupport.settingsPage.BackgroundTransparency = 1
MobileSupport.settingsPage.Visible = false
MobileSupport.settingsPage.Parent = contentHolder

MobileSupport.controlRow = Instance.new("Frame")
MobileSupport.controlRow.Size = UDim2.new(1, 0, 0, 34)
MobileSupport.controlRow.BackgroundTransparency = 1
MobileSupport.controlRow.Parent = MobileSupport.analyzePage

MobileSupport.aiButton = createButton(MobileSupport.controlRow, "AIButton", "AI: ON", UDim2.fromOffset(0, 0), UDim2.new(0.22, -4, 1, 0), THEME.success)
MobileSupport.sideButton = createButton(MobileSupport.controlRow, "SideButton", "SIDE: WHITE", UDim2.new(0.22, 3, 0, 0), UDim2.new(0.28, -4, 1, 0), Color3.fromRGB(196, 200, 216))
MobileSupport.sideButton.TextColor3 = Color3.fromRGB(31, 35, 48)
MobileSupport.modeButton = createButton(MobileSupport.controlRow, "ModeButton", "MODE: BLITZ", UDim2.new(0.50, 3, 0, 0), UDim2.new(0.28, -4, 1, 0), THEME.accent)
MobileSupport.autoButton = createButton(MobileSupport.controlRow, "AutoButton", "AUTO: OFF", UDim2.new(0.78, 3, 0, 0), UDim2.new(0.22, -3, 1, 0), THEME.surface2)

MobileSupport.openingLabel = createLabel(MobileSupport.analyzePage, "Opening", "Opening: waiting for board scan", UDim2.fromOffset(2, 38), UDim2.new(1, -4, 0, 20), 12, THEME.muted, Enum.Font.GothamMedium)

MobileSupport.evaluationPanel = createPanel(MobileSupport.analyzePage, "EvaluationPanel", UDim2.fromOffset(0, 62), UDim2.new(1, 0, 0, 62))
MobileSupport.evaluationTitle = createLabel(MobileSupport.evaluationPanel, "EvaluationTitle", "POSITION EVALUATION", UDim2.fromOffset(12, 6), UDim2.fromOffset(146, 18), 10, THEME.muted, Enum.Font.GothamBold)

do
    local wp = createLabel(MobileSupport.evaluationPanel, "WinPctLabel", "W 50% | B 50%", UDim2.new(0.5, -56, 0, 6), UDim2.fromOffset(112, 18), 10, THEME.accent2, Enum.Font.GothamBold)
    wp.TextXAlignment = Enum.TextXAlignment.Center
    MobileSupport.winPctLabel = wp
end

MobileSupport.evaluationText = createLabel(MobileSupport.evaluationPanel, "EvaluationText", "EQUAL", UDim2.new(1, -170, 0, 6), UDim2.fromOffset(158, 18), 11, THEME.text, Enum.Font.GothamBold)
MobileSupport.evaluationText.TextXAlignment = Enum.TextXAlignment.Right

MobileSupport.evaluationBar = Instance.new("Frame")
MobileSupport.evaluationBar.Position = UDim2.fromOffset(12, 32)
MobileSupport.evaluationBar.Size = UDim2.new(1, -24, 0, 16)
MobileSupport.evaluationBar.BackgroundColor3 = THEME.blackBar
MobileSupport.evaluationBar.BorderSizePixel = 0
MobileSupport.evaluationBar.ClipsDescendants = true
MobileSupport.evaluationBar.Parent = MobileSupport.evaluationPanel
addCorner(MobileSupport.evaluationBar, 8)

MobileSupport.whiteEvaluationFill = Instance.new("Frame")
MobileSupport.whiteEvaluationFill.Position = UDim2.fromScale(0.5, 0)
MobileSupport.whiteEvaluationFill.Size = UDim2.fromScale(0.5, 1)
MobileSupport.whiteEvaluationFill.BackgroundColor3 = THEME.whiteBar
MobileSupport.whiteEvaluationFill.BorderSizePixel = 0
MobileSupport.whiteEvaluationFill.Parent = MobileSupport.evaluationBar

MobileSupport.evaluationMarker = Instance.new("Frame")
MobileSupport.evaluationMarker.AnchorPoint = Vector2.new(0.5, 0)
MobileSupport.evaluationMarker.Position = UDim2.fromScale(0.5, 0)
MobileSupport.evaluationMarker.Size = UDim2.fromOffset(2, 16)
MobileSupport.evaluationMarker.BackgroundColor3 = THEME.accent2
MobileSupport.evaluationMarker.BorderSizePixel = 0
MobileSupport.evaluationMarker.Parent = MobileSupport.evaluationBar

MobileSupport.bestMovePanel = createPanel(MobileSupport.analyzePage, "BestMovePanel", UDim2.fromOffset(0, 132), UDim2.new(1, 0, 0, 80))
MobileSupport.bestBadge = createLabel(MobileSupport.bestMovePanel, "Badge", "BEST MOVE", UDim2.fromOffset(13, 6), UDim2.fromOffset(140, 16), 10, THEME.success, Enum.Font.GothamBold)
MobileSupport.bestMoveText = createLabel(MobileSupport.bestMovePanel, "BestMove", "-- → --", UDim2.fromOffset(13, 21), UDim2.fromOffset(216, 30), 23, THEME.text, Enum.Font.GothamBold)
MobileSupport.bestNotationText = createLabel(MobileSupport.bestMovePanel, "BestNotation", "--", UDim2.new(1, -104, 0, 20), UDim2.fromOffset(88, 30), 22, THEME.accent2, Enum.Font.GothamBold)
MobileSupport.bestNotationText.TextXAlignment = Enum.TextXAlignment.Right
MobileSupport.expectedReplyText = createLabel(MobileSupport.bestMovePanel, "ExpectedReply", "Expected reply: --", UDim2.fromOffset(13, 52), UDim2.new(1, -26, 0, 20), 11, THEME.muted, Enum.Font.Gotham)

MobileSupport.topMovesTitle = createLabel(MobileSupport.analyzePage, "TopMovesTitle", "TOP 3 CHOICES — click one to preview it", UDim2.fromOffset(2, 218), UDim2.new(1, -4, 0, 16), 10, THEME.muted, Enum.Font.GothamBold)

MobileSupport.moveRows = {}
for idx = 1, TOP_MOVE_COUNT do
    local row = createButton(
        MobileSupport.analyzePage,
        "MoveRow" .. tostring(idx),
        tostring(idx) .. ". Waiting for analysis...",
        UDim2.fromOffset(0, 238 + (idx - 1) * 38),
        UDim2.new(1, 0, 0, 32),
        idx == 1 and THEME.surface3 or THEME.surface2
    )
    row.TextXAlignment = Enum.TextXAlignment.Left
    row.TextSize = 11
    row.Text = " " .. row.Text
    MobileSupport.moveRows[idx] = row
end

do
    local livePanel = createPanel(MobileSupport.analyzePage, "LiveReviewHud", UDim2.fromOffset(0, 354), UDim2.new(1, 0, 0, 32))
    livePanel.BackgroundColor3 = Color3.fromRGB(22, 26, 36)
    local badge = Instance.new("TextLabel")
    badge.Name = "LiveBadge"
    badge.Position = UDim2.fromOffset(8, 6)
    badge.Size = UDim2.fromOffset(62, 20)
    badge.BackgroundColor3 = THEME.accent2
    badge.BorderSizePixel = 0
    badge.Font = Enum.Font.GothamBold
    badge.Text = "LIVE"
    badge.TextSize = 10
    badge.TextColor3 = Color3.new(1, 1, 1)
    badge.Parent = livePanel
    addCorner(badge, 6)

    local infoLbl = createLabel(livePanel, "LiveInfo", "Live Review: waiting for moves...", UDim2.fromOffset(78, 0), UDim2.new(1, -86, 1, 0), 11, THEME.text, Enum.Font.GothamMedium)
    MobileSupport.liveHud = {
        panel = livePanel,
        badge = badge,
        info = infoLbl,
    }
end

MobileSupport.analyzeButton = createButton(MobileSupport.analyzePage, "AnalyzeButton", "ANALYZE NEAREST BOARD", UDim2.fromOffset(0, 392), UDim2.new(1, 0, 0, 38), THEME.accent)
MobileSupport.analyzeButton.TextSize = 13

MobileSupport.analyzeGradient = Instance.new("UIGradient")
MobileSupport.analyzeGradient.Color = ColorSequence.new(THEME.accent, THEME.accent2)
MobileSupport.analyzeGradient.Parent = MobileSupport.analyzeButton

MobileSupport.threatHeader = createLabel(MobileSupport.threatsPage, "ThreatHeader", "TACTICAL THREAT SCANNER", UDim2.fromOffset(2, 0), UDim2.new(1, -4, 0, 24), 13, THEME.text, Enum.Font.GothamBold)
MobileSupport.checkPanel = createPanel(MobileSupport.threatsPage, "CheckPanel", UDim2.fromOffset(0, 31), UDim2.new(1, 0, 0, 48))
MobileSupport.checkStatusLabel = createLabel(MobileSupport.checkPanel, "CheckStatus", "King status: waiting for scan", UDim2.fromOffset(13, 0), UDim2.new(1, -26, 1, 0), 13, THEME.muted, Enum.Font.GothamBold)

MobileSupport.hangingPanel = createPanel(MobileSupport.threatsPage, "HangingPanel", UDim2.fromOffset(0, 87), UDim2.new(0.49, 0, 0, 142))
createLabel(MobileSupport.hangingPanel, "Title", "HANGING PIECES", UDim2.fromOffset(12, 7), UDim2.new(1, -24, 0, 18), 10, THEME.danger, Enum.Font.GothamBold)
MobileSupport.hangingText = createLabel(MobileSupport.hangingPanel, "Body", "No scan yet.", UDim2.fromOffset(12, 28), UDim2.new(1, -24, 1, -36), 11, THEME.text, Enum.Font.Gotham)
MobileSupport.hangingText.TextWrapped = true
MobileSupport.hangingText.TextYAlignment = Enum.TextYAlignment.Top

MobileSupport.attackedPanel = createPanel(MobileSupport.threatsPage, "AttackedPanel", UDim2.new(0.51, 0, 0, 87), UDim2.new(0.49, 0, 0, 142))
createLabel(MobileSupport.attackedPanel, "Title", "UNDER ATTACK", UDim2.fromOffset(12, 7), UDim2.new(1, -24, 0, 18), 10, THEME.warning, Enum.Font.GothamBold)
MobileSupport.attackedText = createLabel(MobileSupport.attackedPanel, "Body", "No scan yet.", UDim2.fromOffset(12, 28), UDim2.new(1, -24, 1, -36), 11, THEME.text, Enum.Font.Gotham)
MobileSupport.attackedText.TextWrapped = true
MobileSupport.attackedText.TextYAlignment = Enum.TextYAlignment.Top

MobileSupport.capturePanel = createPanel(MobileSupport.threatsPage, "CapturePanel", UDim2.fromOffset(0, 237), UDim2.new(1, 0, 0, 72))
createLabel(MobileSupport.capturePanel, "Title", "BEST AVAILABLE CAPTURE", UDim2.fromOffset(12, 7), UDim2.new(1, -24, 0, 18), 10, THEME.success, Enum.Font.GothamBold)
MobileSupport.bestCaptureText = createLabel(MobileSupport.capturePanel, "Capture", "No scan yet.", UDim2.fromOffset(12, 28), UDim2.new(1, -24, 0, 30), 15, THEME.text, Enum.Font.GothamBold)

MobileSupport.targetPanel = createPanel(MobileSupport.threatsPage, "TargetPanel", UDim2.fromOffset(0, 317), UDim2.new(1, 0, 0, 77))
createLabel(MobileSupport.targetPanel, "Title", "VALUABLE ENEMY TARGETS", UDim2.fromOffset(12, 7), UDim2.new(1, -24, 0, 18), 10, THEME.accent2, Enum.Font.GothamBold)
MobileSupport.targetText = createLabel(MobileSupport.targetPanel, "Targets", "No scan yet.", UDim2.fromOffset(12, 27), UDim2.new(1, -24, 0, 39), 11, THEME.text, Enum.Font.Gotham)
MobileSupport.targetText.TextWrapped = true

do
    local rp = MobileSupport.reviewPage
    local startBtn = createButton(rp, "ReviewStartButton", "REVIEW GAME", UDim2.fromOffset(0, 0), UDim2.new(0.46, -4, 0, 34), THEME.accent)
    local srcBtn = createButton(rp, "ReviewSourceButton", "ENGINE: AUTO (SF/LI)", UDim2.new(0.46, 2, 0, 0), UDim2.new(0.34, -4, 0, 34), THEME.surface3)
    srcBtn.TextScaled = true
    local srcCons = Instance.new("UITextSizeConstraint")
    srcCons.MaxTextSize = 12
    srcCons.MinTextSize = 8
    srcCons.Parent = srcBtn
    local liveBtn = createButton(rp, "LiveToggleButton", "LIVE: ON", UDim2.new(0.80, 2, 0, 0), UDim2.new(0.20, -2, 0, 34), THEME.success)
    liveBtn.TextScaled = true
    local liveCons = Instance.new("UITextSizeConstraint")
    liveCons.MaxTextSize = 12
    liveCons.MinTextSize = 8
    liveCons.Parent = liveBtn
    local statusLbl = createLabel(rp, "ReviewStatus", "Play a game on the 2D board, then press REVIEW GAME.", UDim2.fromOffset(2, 38), UDim2.new(1, -4, 0, 18), 11, THEME.muted, Enum.Font.GothamMedium)

    local summaryPanel = createPanel(rp, "ReviewSummaryPanel", UDim2.fromOffset(0, 60), UDim2.new(1, 0, 0, 58))
    local accLbl = createLabel(summaryPanel, "AccLabel", "White Accuracy: --%   •   Black Accuracy: --%", UDim2.fromOffset(12, 6), UDim2.new(1, -24, 0, 20), 11, THEME.text, Enum.Font.GothamBold)
    local countsLbl = createLabel(summaryPanel, "CountsLabel", "!! 0  •  ! 0  •  ★ 0  •  ?! 0  •  ? 0  •  ?? 0", UDim2.fromOffset(12, 29), UDim2.new(1, -24, 0, 20), 11, THEME.muted, Enum.Font.GothamMedium)

    local moveCard = createPanel(rp, "ReviewMoveCard", UDim2.fromOffset(0, 124), UDim2.new(1, 0, 0, 84))
    local moveTitle = createLabel(moveCard, "MoveTitle", "Starting Position", UDim2.fromOffset(12, 7), UDim2.new(1, -130, 0, 24), 15, THEME.text, Enum.Font.GothamBold)
    local clsPill = Instance.new("TextLabel")
    clsPill.Name = "ClassPill"
    clsPill.Position = UDim2.new(1, -118, 0, 7)
    clsPill.Size = UDim2.fromOffset(106, 22)
    clsPill.BackgroundColor3 = THEME.surface2
    clsPill.BorderSizePixel = 0
    clsPill.Font = Enum.Font.GothamBold
    clsPill.Text = "START"
    clsPill.TextSize = 11
    clsPill.TextColor3 = THEME.text
    clsPill.Parent = moveCard
    addCorner(clsPill, 8)

    local evalLbl = createLabel(moveCard, "EvalLine", "Eval: +0.00   •   Win% drop: 0.0%   •   Best: --", UDim2.fromOffset(12, 34), UDim2.new(1, -24, 0, 20), 11, THEME.accent2, Enum.Font.GothamBold)
    local srcLine = createLabel(moveCard, "SourceLine", "Engine: Ready   •   Opening: --", UDim2.fromOffset(12, 56), UDim2.new(1, -24, 0, 18), 10, THEME.muted, Enum.Font.Gotham)

    local navRow = Instance.new("Frame")
    navRow.Name = "ReviewNavRow"
    navRow.Position = UDim2.fromOffset(0, 214)
    navRow.Size = UDim2.new(1, 0, 0, 34)
    navRow.BackgroundTransparency = 1
    navRow.Parent = rp

    local firstBtn = createButton(navRow, "FirstPly", "|<", UDim2.fromOffset(0, 0), UDim2.new(0.16, -4, 1, 0), THEME.surface3)
    local prevBtn = createButton(navRow, "PrevPly", "<", UDim2.new(0.16, 2, 0, 0), UDim2.new(0.18, -4, 1, 0), THEME.surface3)
    local plyLbl = createLabel(navRow, "PlyCounter", "Ply 0 / 0", UDim2.new(0.34, 2, 0, 0), UDim2.new(0.32, -4, 1, 0), 12, THEME.text, Enum.Font.GothamBold)
    plyLbl.TextXAlignment = Enum.TextXAlignment.Center
    local nextBtn = createButton(navRow, "NextPly", ">", UDim2.new(0.66, 2, 0, 0), UDim2.new(0.18, -4, 1, 0), THEME.surface3)
    local lastBtn = createButton(navRow, "LastPly", ">|", UDim2.new(0.84, 2, 0, 0), UDim2.new(0.16, -2, 1, 0), THEME.surface3)

    local listPanel = createPanel(rp, "ReviewMoveListPanel", UDim2.fromOffset(0, 254), UDim2.new(1, 0, 0, 180))
    local movesScroll = Instance.new("ScrollingFrame")
    movesScroll.Name = "MovesScroll"
    movesScroll.Position = UDim2.fromOffset(6, 6)
    movesScroll.Size = UDim2.new(1, -12, 1, -12)
    movesScroll.BackgroundTransparency = 1
    movesScroll.BorderSizePixel = 0
    movesScroll.CanvasSize = UDim2.fromOffset(0, 0)
    movesScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
    movesScroll.ScrollingDirection = Enum.ScrollingDirection.Y
    movesScroll.ScrollBarThickness = 4
    movesScroll.ScrollBarImageColor3 = THEME.accent2
    movesScroll.ClipsDescendants = true
    movesScroll.Parent = listPanel

    local listLayout = Instance.new("UIListLayout")
    listLayout.Padding = UDim.new(0, 4)
    listLayout.SortOrder = Enum.SortOrder.LayoutOrder
    listLayout.Parent = movesScroll

    MobileSupport.reviewUi = {
        startBtn = startBtn,
        srcBtn = srcBtn,
        liveBtn = liveBtn,
        statusLbl = statusLbl,
        accLbl = accLbl,
        countsLbl = countsLbl,
        moveTitle = moveTitle,
        clsPill = clsPill,
        evalLbl = evalLbl,
        srcLine = srcLine,
        firstBtn = firstBtn,
        prevBtn = prevBtn,
        plyLbl = plyLbl,
        nextBtn = nextBtn,
        lastBtn = lastBtn,
        movesScroll = movesScroll,
        rowCacheKey = nil,
    }
end

createLabel(MobileSupport.settingsPage, "SettingsTitle", "HUB SETTINGS", UDim2.fromOffset(2, 0), UDim2.new(1, -4, 0, 24), 13, THEME.text, Enum.Font.GothamBold)
MobileSupport.settingsPanel = createPanel(MobileSupport.settingsPage, "SettingsPanel", UDim2.fromOffset(0, 31), UDim2.new(1, 0, 0, 586))

MobileSupport.settingsSideButton = createButton(MobileSupport.settingsPanel, "SideSetting", "PLAYING COLOR: WHITE", UDim2.fromOffset(12, 12), UDim2.new(1, -24, 0, 36), Color3.fromRGB(196, 200, 216))
MobileSupport.settingsSideButton.TextColor3 = Color3.fromRGB(31, 35, 48)
MobileSupport.settingsModeButton = createButton(MobileSupport.settingsPanel, "ModeSetting", "MODE: BLITZ", UDim2.fromOffset(12, 56), UDim2.new(0.5, -18, 0, 36), THEME.accent)
createButton(MobileSupport.settingsPanel, "EngineSwitch", "STYLE: NORMAL", UDim2.new(0.5, 6, 0, 56), UDim2.new(0.5, -18, 0, 36), THEME.accent2)
MobileSupport.settingsAutoButton = createButton(MobileSupport.settingsPanel, "AutoSetting", "AUTO: OFF", UDim2.fromOffset(12, 100), UDim2.new(0.5, -18, 0, 36), THEME.surface2)
createButton(MobileSupport.settingsPanel, "EloSkillSwitch", "ELO SKILL: FULL", UDim2.new(0.5, 6, 0, 100), UDim2.new(0.5, -18, 0, 36), THEME.success)
MobileSupport.highlightButton = createButton(MobileSupport.settingsPanel, "HighlightSetting", "SQUARE HIGHLIGHTS: ON", UDim2.fromOffset(12, 144), UDim2.new(0.5, -18, 0, 36), THEME.success)
MobileSupport.arrowButton = createButton(MobileSupport.settingsPanel, "ArrowSetting", "MOVE ARROW: ON", UDim2.new(0.5, 6, 0, 144), UDim2.new(0.5, -18, 0, 36), THEME.success)
createButton(MobileSupport.settingsPanel, "RankedArrowSwitch", "TOP 3 ARROWS: OFF", UDim2.fromOffset(12, 188), UDim2.new(0.5, -18, 0, 36), THEME.surface2)
MobileSupport.resetPositionButton = createButton(MobileSupport.settingsPanel, "ResetPosition", "RESET WINDOW", UDim2.new(0.5, 6, 0, 188), UDim2.new(0.5, -18, 0, 36), THEME.surface3)
createButton(MobileSupport.settingsPanel, "BestOnlySwitch", "BEST MOVE ONLY: OFF", UDim2.fromOffset(12, 232), UDim2.new(0.5, -18, 0, 36), THEME.surface2)
createButton(MobileSupport.settingsPanel, "PonderSwitch", "PONDER: OFF", UDim2.new(0.5, 6, 0, 232), UDim2.new(0.5, -18, 0, 36), THEME.surface2)
createButton(MobileSupport.settingsPanel, "PremoveSwitch", "PREMOVE: OFF", UDim2.fromOffset(12, 276), UDim2.new(0.5, -18, 0, 36), THEME.surface2)
createButton(MobileSupport.settingsPanel, "NewGameSwitch", "NEW GAME (CLEAR MEMORY)", UDim2.new(0.5, 6, 0, 276), UDim2.new(0.5, -18, 0, 36), THEME.surface3)
createButton(MobileSupport.settingsPanel, "CopyLogSwitch", "COPY GAME LOG", UDim2.fromOffset(12, 320), UDim2.new(0.5, -18, 0, 36), THEME.accent2)
createButton(MobileSupport.settingsPanel, "ClearLogSwitch", "CLEAR GAME LOG", UDim2.new(0.5, 6, 0, 320), UDim2.new(0.5, -18, 0, 36), THEME.surface3)
createButton(MobileSupport.settingsPanel, "FairPlaySwitch", "FAIR PLAY: OFF", UDim2.fromOffset(12, 364), UDim2.new(0.5, -18, 0, 36), THEME.surface2)
createButton(MobileSupport.settingsPanel, "GambitAnyStyleSwitch", "GAMBITS (ANY STYLE): OFF", UDim2.new(0.5, 6, 0, 364), UDim2.new(0.5, -18, 0, 36), THEME.surface2)
createButton(MobileSupport.settingsPanel, "ReviewSourceSwitch", "REVIEW: AUTO (SF/LI)", UDim2.fromOffset(12, 408), UDim2.new(0.5, -18, 0, 36), THEME.accent2)
createButton(MobileSupport.settingsPanel, "FairPlayTestSwitch", "TEST FAIR PLAY", UDim2.new(0.5, 6, 0, 408), UDim2.new(0.5, -18, 0, 36), THEME.surface3)
createButton(MobileSupport.settingsPanel, "LiveReviewSwitch", "LIVE REVIEW: ON", UDim2.fromOffset(12, 452), UDim2.new(0.5, -18, 0, 36), THEME.success)
createButton(MobileSupport.settingsPanel, "DockedEvalBarSwitch", "BOARD EVAL BAR: ON", UDim2.new(0.5, 6, 0, 452), UDim2.new(0.5, -18, 0, 36), THEME.success)
createButton(MobileSupport.settingsPanel, "RemoteEngineSwitch", "REMOTE ENGINE: OFF", UDim2.fromOffset(12, 496), UDim2.new(0.5, -18, 0, 36), THEME.surface2)
createButton(MobileSupport.settingsPanel, "RemoteTestSwitch", "TEST REMOTE", UDim2.new(0.5, 6, 0, 496), UDim2.new(0.5, -18, 0, 36), THEME.surface3)

do
    local urlBox = Instance.new("TextBox")
    urlBox.Name = "RemoteUrlBox"
    urlBox.Position = UDim2.fromOffset(12, 540)
    urlBox.Size = UDim2.new(1, -24, 0, 34)
    urlBox.BackgroundColor3 = THEME.surface2
    urlBox.BorderSizePixel = 0
    urlBox.ClearTextOnFocus = false
    urlBox.Font = Enum.Font.Code
    urlBox.PlaceholderText = "Remote URL (e.g. https://claude-ports.onrender.com)"
    urlBox.PlaceholderColor3 = THEME.muted
    urlBox.Text = EngineCore.remoteEngineUrl
    urlBox.TextSize = 11
    urlBox.TextColor3 = THEME.text
    urlBox.TextXAlignment = Enum.TextXAlignment.Left
    urlBox.Parent = MobileSupport.settingsPanel
    addCorner(urlBox, 8)
    addStroke(urlBox, Color3.new(1, 1, 1), 0.88, 1)
    local pad = Instance.new("UIPadding")
    pad.PaddingLeft = UDim.new(0, 10)
    pad.PaddingRight = UDim.new(0, 10)
    pad.Parent = urlBox
    MobileSupport.remoteUrlBox = urlBox
end

MobileSupport.modeInfoPanel = createPanel(MobileSupport.settingsPage, "ModeInfo", UDim2.fromOffset(0, 626), UDim2.new(1, 0, 0, 168))
MobileSupport.modeInfoText = createLabel(
    MobileSupport.modeInfoPanel,
    "ModeInfoText",
    "CLAUDE 7 BEAST • Staged Picker + Recapture/Passed Ext + Threat Eval + Endgame Scaling + Precomputed Tables\nINSTANT / BLITZ / DEEP • high-NPS iterative deepening with Grandmaster depth\nSTYLE • 13 styles (Normal + all styles can play gambits when enabled)\nFAIR PLAY • advisory-only natural think pacing + bounded candidate variance (Off = max strength)\nLIVE & POST-GAME REVIEW + EVAL BAR • Auto (SF/LI/Local) + docked 2D eval bar + ! / !! anims\nBOOK • 280+ named opening lines incl. gambits, traps & cross-game variety",
    UDim2.fromOffset(13, 8), UDim2.new(1, -26, 1, -16), 11, THEME.muted, Enum.Font.Gotham
)
MobileSupport.modeInfoText.TextWrapped = true
MobileSupport.modeInfoText.TextYAlignment = Enum.TextYAlignment.Top

MobileSupport.footerStatus = createLabel(mainFrame, "FooterStatus", "Ready — move near a board and press Analyze.", UDim2.fromOffset(16, 556), UDim2.new(1, -164, 0, 28), 11, THEME.muted, Enum.Font.Gotham)
MobileSupport.footerStatus.TextWrapped = true

createButton(mainFrame, "CopyLinkButton", "COPY LINK", UDim2.new(1, -128, 0, 556), UDim2.fromOffset(112, 28), THEME.accent)
mainFrame.CopyLinkButton.TextSize = 11
mainFrame.CopyLinkButton.ZIndex = 6

MobileSupport.launcherButton = createButton(screenGui, "Launcher", "♞", UDim2.new(1, -70, 1, -70), UDim2.fromOffset(52, 52), THEME.accent)
MobileSupport.launcherButton.TextSize = 23
MobileSupport.launcherButton.Visible = false
MobileSupport.launcherButton.ZIndex = 50
addCorner(MobileSupport.launcherButton, 17)

local selectedSide = "white"
local engineMode = "Blitz"
local aiEnabled = true
local autoEnabled = false
local analyzing = false
local menuVisible = true
local collapsed = false
local activeTab = "Analyze"
MobileSupport.activeTab = activeTab
MobileSupport.CONTENT_PAGE_HEIGHTS = { Analyze = 434, Threats = 434, Review = 434, Settings = 802 }

local function updateContentScrolling(resetPosition)
    local pageHeight = MobileSupport.CONTENT_PAGE_HEIGHTS[activeTab] or 434
    contentHolder.CanvasSize = UDim2.fromOffset(0, pageHeight)
    local holderHeight = contentHolder.AbsoluteSize.Y
    if holderHeight <= 1 then
        holderHeight = contentHolder.Size.Y.Offset
    end
    contentHolder.ScrollingEnabled = pageHeight > holderHeight + 1
    if resetPosition then
        contentHolder.CanvasPosition = Vector2.zero
    elseif contentHolder.CanvasPosition.Y > math.max(0, pageHeight - holderHeight) then
        contentHolder.CanvasPosition = Vector2.new(0, math.max(0, pageHeight - holderHeight))
    end
end

local lastTableData = nil
local lastBoard = nil
local lastCandidates = {}
local lastSearchInfo = nil
local lastAnalyzedSignature = nil
local previewedCandidateIndex = 1
MobileSupport.visibilityAnimationId = 0

EngineCore.windowFocused = true
EngineCore.suspend2DArrowsUntil = 0
EngineCore.focusRefreshToken = 0
EngineCore.analysisGeneration = 0
EngineCore.activeAnalysisPositionKey = nil
EngineCore.lastObservedPositionKey = nil
EngineCore.pendingBoardPositionKey = nil
EngineCore.pendingBoardStableScans = 0
EngineCore.requiredStableBoardScans = 2
EngineCore.committedVisualPositionKey = nil
EngineCore.committedVisualMoveKey = nil
EngineCore.lastBoardGeomKey = nil
EngineCore.tableIdentityMap = setmetatable({}, { __mode = "k" })
EngineCore.nextTableIdentity = 0

function EngineCore.getTableIdentity(tableData)
    if not tableData or not tableData.model then
        return "unknown-table"
    end
    local model = tableData.model
    local identity = EngineCore.tableIdentityMap[model]
    if not identity then
        EngineCore.nextTableIdentity += 1
        local folderName = tableData.tablesetFolder and tableData.tablesetFolder.Name or "Tableset"
        identity = folderName .. "#" .. tostring(EngineCore.nextTableIdentity) .. "@" .. tostring(tableData.index or 0)
        EngineCore.tableIdentityMap[model] = identity
    end
    return identity
end

function EngineCore.positionKey(tableData, board, side)
    if not tableData or not tableData.model or not board then
        return nil
    end
    return EngineCore.getTableIdentity(tableData)
        .. "|" .. boardHash(board, side)
        .. "|" .. BoardTracker.fenStateKey()
end

function EngineCore.analysisIsCurrent(generation, positionKey)
    return generation == EngineCore.analysisGeneration
        and (not positionKey or EngineCore.activeAnalysisPositionKey == positionKey)
end

function EngineCore.abortActiveAnalysis(clearVisuals)
    EngineCore.analysisGeneration += 1
    EngineCore.activeAnalysisPositionKey = nil
    analyzing = false
    MobileSupport.analyzeButton.Active = true
    MobileSupport.analyzeButton.Text = "ANALYZE NEAREST BOARD"
    if clearVisuals then
        hideBoardEffects()
    end
end

function EngineCore.get2DBoardGeometrySignature(prefetchedBounds)
    local camera = Workspace.CurrentCamera
    local viewport = camera and camera.ViewportSize or Vector2.zero
    local bounds = prefetchedBounds or EngineCore.get2DBoardGridBounds()
    if bounds then
        return string.format(
            "%d:%d:%d:%d:%d:%d:%s",
            math.floor(viewport.X + 0.5),
            math.floor(viewport.Y + 0.5),
            math.floor(bounds.left + 0.5),
            math.floor(bounds.top + 0.5),
            math.floor(bounds.width + 0.5),
            math.floor(bounds.height + 0.5),
            tostring(bounds.flipped)
        )
    end
    return nil
end

function EngineCore.refreshBoardEffectsAfterWindowFocus(token)
    local lastSignature = nil
    local stableFrames = 0
    local deadline = os.clock() + 0.50

    while token == EngineCore.focusRefreshToken
        and EngineCore.windowFocused
        and os.clock() < deadline do
        RunService.RenderStepped:Wait()

        local signature = EngineCore.get2DBoardGeometrySignature()
        if signature and signature == lastSignature then
            stableFrames += 1
        else
            lastSignature = signature
            stableFrames = signature and 1 or 0
        end
        if stableFrames >= 2 then
            break
        end
    end

    if not HUB.alive() or token ~= EngineCore.focusRefreshToken or not EngineCore.windowFocused then
        return
    end

    EngineCore.suspend2DArrowsUntil = 0
    if EngineCore.DockedEvalBar then
        EngineCore.DockedEvalBar.syncGeometry()
    end

    if EngineCore.ReviewSystem and EngineCore.ReviewSystem.active then
        if EngineCore.reviewOverlayGui then
            EngineCore.reviewOverlayGui.Enabled = true
        end
        EngineCore.ReviewSystem.syncBoardForCurrentPly()
    else
        if EngineCore.liveReviewOverlayGui then
            EngineCore.liveReviewOverlayGui.Enabled = EngineCore.ReviewSystem and EngineCore.ReviewSystem.liveEnabled == true
        end
        if lastCandidates[previewedCandidateIndex] and lastTableData then
            showMoveEffects(lastTableData, lastCandidates[previewedCandidateIndex].move)
            EngineCore.showRankedMoveArrows(lastTableData, lastCandidates)
        elseif EngineCore.premove.move and lastTableData then
            EngineCore.refreshPremoveArrow()
        end
        if EngineCore.ranked2DOverlay then
            EngineCore.ranked2DOverlay.Enabled = true
        end
        if EngineCore.ReviewSystem then
            EngineCore.ReviewSystem.renderCurrentLiveAnnotation(false)
        end
    end
end

MobileSupport.windowFocusReleasedConnection = HUB.trackConnection(
    UserInputService.WindowFocusReleased:Connect(function()
        EngineCore.windowFocused = false
        EngineCore.focusRefreshToken += 1
        EngineCore.suspend2DArrowsUntil = math.huge

        if EngineCore.ranked2DOverlay then
            EngineCore.ranked2DOverlay.Enabled = false
        end
        if EngineCore.ReviewAnimator then
            EngineCore.ReviewAnimator.cancel()
        end
        if EngineCore.reviewOverlayGui then
            EngineCore.reviewOverlayGui.Enabled = false
        end
        if EngineCore.liveReviewOverlayGui then
            EngineCore.liveReviewOverlayGui.Enabled = false
        end
        if EngineCore.DockedEvalBar then
            EngineCore.DockedEvalBar.syncGeometry()
        end
    end)
)

MobileSupport.windowFocusedConnection = HUB.trackConnection(
    UserInputService.WindowFocused:Connect(function()
        EngineCore.windowFocused = true
        EngineCore.focusRefreshToken += 1
        EngineCore.suspend2DArrowsUntil = os.clock() + 0.05
        local token = EngineCore.focusRefreshToken
        task.spawn(function()
            EngineCore.refreshBoardEffectsAfterWindowFocus(token)
        end)
    end)
)

MobileSupport.suggestionWatchActive = false
MobileSupport.suggestionResolved = true
MobileSupport.suggestionTableIndex = nil
MobileSupport.suggestionOriginalHash = nil
MobileSupport.suggestionExpectedHashes = {}
MobileSupport.pendingBoardChangeHash = nil
MobileSupport.pendingBoardChangeScans = 0
MobileSupport.staleSuggestionWarningShown = false

local function setStatus(text, color)
    MobileSupport.footerStatus.Text = text
    MobileSupport.footerStatus.TextColor3 = color or THEME.muted
end

EngineCore.onPremoveChanged = function(uci, vsReplyUci)
    if not (HUB.alive() and EngineCore.premoveEnabled and EngineCore.ponderEnabled) then
        return
    end
    if uci and not analyzing then
        setStatus(
            "Premove prepared: " .. tostring(uci) .. (vsReplyUci and (" (if " .. tostring(vsReplyUci) .. ")") or " (universal)"),
            EngineCore.PREMOVE_COLOR
        )
    end
end

function MobileSupport.clearSuggestionWatch(keepBadge)
    MobileSupport.suggestionWatchActive = false
    MobileSupport.suggestionResolved = true
    MobileSupport.suggestionTableIndex = nil
    MobileSupport.suggestionOriginalHash = nil
    MobileSupport.suggestionExpectedHashes = {}
    MobileSupport.pendingBoardChangeHash = nil
    MobileSupport.pendingBoardChangeScans = 0
    if not keepBadge then
        MobileSupport.staleSuggestionWarningShown = false
        if lastSearchInfo and lastSearchInfo.book then
            MobileSupport.bestBadge.Text = "BOOK MOVE"
            MobileSupport.bestBadge.TextColor3 = THEME.accent2
        else
            MobileSupport.bestBadge.Text = EngineCore.eloSkill ~= "Full"
                and ("ELO " .. string.upper(EngineCore.eloSkill))
                or "BEST MOVE"
            MobileSupport.bestBadge.TextColor3 = EngineCore.eloSkill ~= "Full"
                and THEME.warning
                or THEME.success
        end
    end
end

function MobileSupport.armSuggestionWatch()
    local candidate = lastCandidates[previewedCandidateIndex]
    if not lastBoard or not lastTableData or not candidate or not candidate.move then
        MobileSupport.clearSuggestionWatch()
        return
    end
    MobileSupport.suggestionWatchActive = true
    MobileSupport.suggestionResolved = false
    MobileSupport.suggestionTableIndex = lastTableData.index
    MobileSupport.suggestionOriginalHash = boardHash(lastBoard, "white")
    MobileSupport.suggestionExpectedHashes = {}
    MobileSupport.pendingBoardChangeHash = nil
    MobileSupport.pendingBoardChangeScans = 0
    MobileSupport.staleSuggestionWarningShown = false

    MobileSupport.bestBadge.Text = "BEST MOVE"
    MobileSupport.bestBadge.TextColor3 = THEME.success

    local suggestedBoard = candidate.move._nextBoard or applyMove(lastBoard, candidate.move)
    MobileSupport.suggestionExpectedHashes[boardHash(suggestedBoard, "white")] = true

    local moveSide = (candidate.move.piece and candidate.move.piece.color) or EngineCore.lastAnalysisSide or selectedSide
    for _, reply in ipairs(generateLegalMoves(suggestedBoard, opposite(moveSide))) do
        local replyBoard = reply._nextBoard or applyMove(suggestedBoard, reply)
        MobileSupport.suggestionExpectedHashes[boardHash(replyBoard, "white")] = true
    end
end

function MobileSupport.checkSuggestionBoardChange(board, tableData)
    if not MobileSupport.suggestionWatchActive
        or MobileSupport.suggestionResolved
        or MobileSupport.staleSuggestionWarningShown
        or not board
        or not tableData
        or tableData.index ~= MobileSupport.suggestionTableIndex then
        return
    end

    local currentHash = boardHash(board, "white")
    if currentHash == MobileSupport.suggestionOriginalHash then
        MobileSupport.pendingBoardChangeHash = nil
        MobileSupport.pendingBoardChangeScans = 0
        return
    end
    if MobileSupport.suggestionExpectedHashes[currentHash] then
        MobileSupport.suggestionResolved = true
        MobileSupport.pendingBoardChangeHash = nil
        MobileSupport.pendingBoardChangeScans = 0
        return
    end

    if MobileSupport.pendingBoardChangeHash == currentHash then
        MobileSupport.pendingBoardChangeScans += 1
    else
        MobileSupport.pendingBoardChangeHash = currentHash
        MobileSupport.pendingBoardChangeScans = 1
    end

    if MobileSupport.pendingBoardChangeScans < 3 then
        return
    end

    MobileSupport.staleSuggestionWarningShown = true
    MobileSupport.suggestionResolved = true
    MobileSupport.bestBadge.Text = "BOARD CHANGED"
    MobileSupport.bestBadge.TextColor3 = THEME.danger
    setStatus("Warning: the board changed before the suggested move was played. Analyze again.", THEME.warning)
end

local function formatScore(score)
    if math.abs(score) >= MATE_SCORE - 100 then
        return score > 0 and "WHITE MATE" or "BLACK MATE"
    end
    if math.abs(score) < 5 then
        return "EQUAL"
    end
    if score > 0 then
        return "WHITE +" .. string.format("%.2f", score / 100)
    end
    return "BLACK +" .. string.format("%.2f", math.abs(score) / 100)
end

local function scoreForSelectedSide(score, sideOverride)
    local activeSide = sideOverride or EngineCore.lastAnalysisSide or selectedSide
    return activeSide == "white" and score or -score
end

local function candidateTag(candidate, bestCandidate, sideOverride)
    if candidate and candidate.book then
        return "BOOK"
    end
    if candidate and candidate.eloPrimary then
        return "ELO PICK"
    end
    if candidate and candidate.fullStrengthBest then
        return "FULL BEST"
    end
    if not bestCandidate then
        return "CHOICE"
    end
    local activeSide = sideOverride or EngineCore.lastAnalysisSide or selectedSide
    local loss = activeSide == "white"
        and (bestCandidate.score - candidate.score)
        or (candidate.score - bestCandidate.score)
    if loss <= 20 then
        return "BEST"
    elseif loss <= 75 then
        return "STRONG"
    elseif loss <= 180 then
        return "PLAYABLE"
    end
    return "RISKY"
end

local function setEvaluationBar(score)
    local ratio = math.clamp(0.5 + score / 2200, 0.05, 0.95)
    TweenService:Create(
        MobileSupport.whiteEvaluationFill,
        TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
        {
            Position = UDim2.fromScale(1 - ratio, 0),
            Size = UDim2.fromScale(ratio, 1),
        }
    ):Play()
    TweenService:Create(
        MobileSupport.evaluationMarker,
        TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
        { Position = UDim2.fromScale(1 - ratio, 0) }
    ):Play()
    MobileSupport.evaluationText.Text = formatScore(score)
    if MobileSupport.winPctLabel and EngineCore.ReviewSystem then
        local wPct = math.floor(EngineCore.ReviewSystem.winPct(score) + 0.5)
        MobileSupport.winPctLabel.Text = string.format("W %d%% | B %d%%", wPct, 100 - wPct)
    end
    if EngineCore.DockedEvalBar then
        EngineCore.DockedEvalBar.update(score)
    end
end

function MobileSupport.updateHeaderPills()
    local pills = MobileSupport.headerPills
    if not pills then
        return
    end
    local fpMode = EngineCore.FairPlay and EngineCore.FairPlay.mode or "Off"
    pills.fp.Text = "  FP: " .. string.upper(fpMode) .. "  "
    pills.fp.BackgroundColor3 = fpMode == "Off" and Color3.fromRGB(34, 38, 52)
        or (fpMode == "Balanced" and Color3.fromRGB(34, 62, 104) or Color3.fromRGB(92, 68, 28))
    pills.fp.TextColor3 = fpMode == "Off" and THEME.muted or THEME.text

    local liveOn = EngineCore.ReviewSystem and EngineCore.ReviewSystem.liveEnabled ~= false
    pills.live.Text = liveOn and "  LIVE: ON  " or "  LIVE: OFF  "
    pills.live.BackgroundColor3 = liveOn and Color3.fromRGB(28, 72, 56) or Color3.fromRGB(48, 38, 44)
    pills.live.TextColor3 = liveOn and THEME.success or THEME.muted

    pills.engine.Text = "  " .. string.upper(engineMode) .. " • " .. string.upper(EngineCore.enginePreference or "Normal") .. "  "
end

local function updateSideButtons()
    if EngineCore.spectateMode then
        MobileSupport.sideButton.Text = "SIDE: BOTH"
        MobileSupport.sideButton.BackgroundColor3 = THEME.accent2
        MobileSupport.sideButton.TextColor3 = Color3.new(1, 1, 1)

        MobileSupport.settingsSideButton.Text = "PLAYING COLOR: BOTH (SPECTATE)"
        MobileSupport.settingsSideButton.BackgroundColor3 = THEME.accent2
        MobileSupport.settingsSideButton.TextColor3 = Color3.new(1, 1, 1)
        return
    end
    local white = selectedSide == "white"
    MobileSupport.sideButton.Text = white and "SIDE: WHITE" or "SIDE: BLACK"
    MobileSupport.sideButton.BackgroundColor3 = white
        and Color3.fromRGB(196, 200, 216)
        or Color3.fromRGB(44, 48, 62)
    MobileSupport.sideButton.TextColor3 = white
        and Color3.fromRGB(31, 35, 48)
        or THEME.text

    MobileSupport.settingsSideButton.Text = white
        and "PLAYING COLOR: WHITE"
        or "PLAYING COLOR: BLACK"
    MobileSupport.settingsSideButton.BackgroundColor3 = MobileSupport.sideButton.BackgroundColor3
    MobileSupport.settingsSideButton.TextColor3 = MobileSupport.sideButton.TextColor3
end

local function updateModeButtons()
    MobileSupport.modeButton.Text = "MODE: " .. string.upper(engineMode)
    MobileSupport.settingsModeButton.Text = "MODE: " .. string.upper(engineMode)
    MobileSupport.updateHeaderPills()
end

local function updateEnginePreferenceButton()
    local style = EngineCore.enginePreference
    local button = MobileSupport.settingsPanel.EngineSwitch
    button.Text = "STYLE: " .. string.upper(style)
    button.TextScaled = true
    if not button:FindFirstChildOfClass("UITextSizeConstraint") then
        local constraint = Instance.new("UITextSizeConstraint")
        constraint.MaxTextSize = 13
        constraint.MinTextSize = 8
        constraint.Parent = button
    end

    local hot = { Aggressive = true, Tal = true, Kasparov = true, Morphy = true, Alien = true }
    local solid = { Defensive = true, Petrosian = true }
    local quiet = { Passive = true, Karpov = true, Capablanca = true }
    if hot[style] then
        button.BackgroundColor3 = THEME.danger
    elseif solid[style] then
        button.BackgroundColor3 = THEME.success
    elseif quiet[style] then
        button.BackgroundColor3 = THEME.warning
    else
        button.BackgroundColor3 = THEME.accent
    end
    MobileSupport.updateHeaderPills()
end

local function updateEloSkillButton()
    local skill = EngineCore.eloSkill or "Full"
    MobileSupport.settingsPanel.EloSkillSwitch.Text = "ELO SKILL: " .. string.upper(skill)
    if skill == "Full" then
        MobileSupport.settingsPanel.EloSkillSwitch.BackgroundColor3 = THEME.success
    elseif skill == "Expert" or skill == "Advanced" then
        MobileSupport.settingsPanel.EloSkillSwitch.BackgroundColor3 = THEME.accent2
    elseif skill == "Intermediate" then
        MobileSupport.settingsPanel.EloSkillSwitch.BackgroundColor3 = THEME.accent
    else
        MobileSupport.settingsPanel.EloSkillSwitch.BackgroundColor3 = THEME.warning
    end
end

local function updateAutoButtons()
    MobileSupport.autoButton.Text = autoEnabled and "AUTO: ON" or "AUTO: OFF"
    MobileSupport.autoButton.BackgroundColor3 = autoEnabled and THEME.success or THEME.surface2
    MobileSupport.settingsAutoButton.Text = autoEnabled and "AUTO: ON" or "AUTO: OFF"
    MobileSupport.settingsAutoButton.BackgroundColor3 = MobileSupport.autoButton.BackgroundColor3
end

local function updateAIButton()
    MobileSupport.aiButton.Text = aiEnabled and "AI: ON" or "AI: OFF"
    MobileSupport.aiButton.BackgroundColor3 = aiEnabled and THEME.success or THEME.danger
end

local function updateEffectButtons()
    MobileSupport.highlightButton.Text = highlightsEnabled and "SQUARE HIGHLIGHTS: ON" or "SQUARE HIGHLIGHTS: OFF"
    MobileSupport.highlightButton.BackgroundColor3 = highlightsEnabled and THEME.success or THEME.surface2

    MobileSupport.arrowButton.Text = arrowEnabled and "MOVE ARROW: ON" or "MOVE ARROW: OFF"
    MobileSupport.arrowButton.BackgroundColor3 = arrowEnabled and THEME.success or THEME.surface2

    MobileSupport.settingsPanel.RankedArrowSwitch.Text = EngineCore.multiArrowEnabled
        and "TOP 3 ARROWS: ON"
        or "TOP 3 ARROWS: OFF"
    MobileSupport.settingsPanel.RankedArrowSwitch.BackgroundColor3 = EngineCore.multiArrowEnabled
        and THEME.success
        or THEME.surface2
end

local function refreshReviewUi()
    local ui = MobileSupport.reviewUi
    local rs = EngineCore.ReviewSystem
    if not ui or not rs then
        return
    end
    ui.startBtn.Text = rs.reviewing and "STOP REVIEW" or "REVIEW GAME"
    ui.startBtn.BackgroundColor3 = rs.reviewing and THEME.danger or THEME.accent
    ui.srcBtn.Text = "ENGINE: " .. rs.sourceDisplayLabel()
    ui.srcBtn.BackgroundColor3 = rs.sourceMode == "Local" and THEME.surface3 or THEME.accent2
    if ui.liveBtn then
        ui.liveBtn.Text = rs.liveEnabled and "LIVE: ON" or "LIVE: OFF"
        ui.liveBtn.BackgroundColor3 = rs.liveEnabled and THEME.success or THEME.surface2
    end
    ui.statusLbl.Text = rs.progressText or "Ready"

    local sum = rs.summarise()
    local wStr = sum.whiteAcc and string.format("%.1f%%", sum.whiteAcc) or "--%"
    local bStr = sum.blackAcc and string.format("%.1f%%", sum.blackAcc) or "--%"
    ui.accLbl.Text = string.format("White Accuracy: %s   •   Black Accuracy: %s", wStr, bStr)
    local ca = sum.countsAll or {}
    ui.countsLbl.Text = string.format(
        "!! %d  •  ! %d  •  ★ %d  •  ?! %d  •  ? %d  •  ?? %d",
        ca.brilliant or 0, ca.great or 0, (ca.best or 0) + (ca.excellent or 0),
        ca.inaccuracy or 0, (ca.mistake or 0) + (ca.miss or 0), ca.blunder or 0
    )

    local total = #rs.moves
    local ply = math.clamp(rs.viewPly or 0, 0, total)
    ui.plyLbl.Text = string.format("Ply %d / %d", ply, total)

    local rec = ply >= 1 and rs.plies[ply] or nil
    if ply == 0 then
        ui.moveTitle.Text = total > 0 and "Starting Position" or "No game loaded"
        ui.clsPill.Text = "START"
        ui.clsPill.BackgroundColor3 = THEME.surface2
        ui.evalLbl.Text = "Eval: +0.00   •   Win% drop: 0.0%   •   Best: --"
        ui.srcLine.Text = "Engine: " .. tostring(rs.backendUsed) .. "   •   Step with > or move list"
    else
        local san = (rec and rec.san) or rs.sans[ply] or rs.moves[ply] or "--"
        local moveNum = math.floor((ply + 1) / 2)
        local prefix = (ply % 2 == 1) and (tostring(moveNum) .. ". ") or (tostring(moveNum) .. "... ")
        local clsName = rec and rec.cls or nil
        local styleInfo = clsName and EngineCore.ReviewAnimator.CLS_STYLES[clsName] or nil
        local sym = styleInfo and styleInfo.sym or ""
        ui.moveTitle.Text = prefix .. san .. (sym ~= "" and ("  " .. sym) or "")
        ui.clsPill.Text = styleInfo and string.upper(styleInfo.label) or "PENDING"
        ui.clsPill.BackgroundColor3 = styleInfo and styleInfo.color or THEME.surface2
        if rec then
            local bestDisp = (rec.bestUci and #rec.bestUci >= 4) and (string.sub(rec.bestUci, 1, 2) .. "->" .. string.sub(rec.bestUci, 3, 4)) or "--"
            ui.evalLbl.Text = string.format(
                "Eval: %s   •   Drop: %.1f%%   •   Best: %s",
                rs.formatWhiteEval(rec.evalAfter or 0),
                rec.drop or 0,
                bestDisp
            )
            local fenAfterBoard = rs.fens[ply + 1] and EngineCore.fenToBoardState(rs.fens[ply + 1]) or nil
            local opName = fenAfterBoard and detectOpening(fenAfterBoard, (ply % 2 == 1) and "black" or "white") or "--"
            ui.srcLine.Text = "Engine: " .. tostring(rec.source or rs.backendUsed) .. "   •   " .. tostring(opName)
        else
            ui.evalLbl.Text = rs.reviewing and "Evaluating move..." or "Press REVIEW GAME to evaluate"
            ui.srcLine.Text = "Move " .. tostring(ply) .. " of " .. tostring(total)
        end
    end

    local keyParts = { tostring(total), tostring(#rs.plies), tostring(rs.gameId or "") }
    local rowCacheKey = table.concat(keyParts, "|")
    if ui.rowCacheKey ~= rowCacheKey then
        ui.rowCacheKey = rowCacheKey
        for _, child in ipairs(ui.movesScroll:GetChildren()) do
            if child:IsA("TextButton") then
                child:Destroy()
            end
        end
        for i = 1, total do
            local r = rs.plies[i]
            local sInfo = r and EngineCore.ReviewAnimator.CLS_STYLES[r.cls] or nil
            local mNum = math.floor((i + 1) / 2)
            local mPref = (i % 2 == 1) and (tostring(mNum) .. ". ") or (tostring(mNum) .. "... ")
            local mSan = (r and r.san) or rs.sans[i] or rs.moves[i] or "--"
            local tag = sInfo and (" [" .. sInfo.short .. (sInfo.sym ~= "" and (" " .. sInfo.sym) or "") .. "]") or " [pending]"
            local ev = r and ("   " .. rs.formatWhiteEval(r.evalAfter or 0)) or ""
            local rowBtn = createButton(
                ui.movesScroll,
                "ReviewMove_" .. tostring(i),
                " " .. mPref .. mSan .. tag .. ev,
                UDim2.fromOffset(0, 0),
                UDim2.new(1, -6, 0, 26),
                (i == ply) and THEME.accent or THEME.surface2
            )
            rowBtn.LayoutOrder = i
            rowBtn.TextSize = 11
            rowBtn.TextXAlignment = Enum.TextXAlignment.Left
            local normalTextColor = THEME.text
            if sInfo and r and (r.cls == "brilliant" or r.cls == "great" or r.cls == "blunder" or r.cls == "mistake") then
                normalTextColor = sInfo.color
            end
            rowBtn:SetAttribute("NormalColor", normalTextColor)
            rowBtn.TextColor3 = (i == ply) and THEME.text or normalTextColor
            rowBtn.Activated:Connect(function()
                rs.stepToPly(i)
            end)
        end
    else
        for _, child in ipairs(ui.movesScroll:GetChildren()) do
            if child:IsA("TextButton") then
                local idx = tonumber(string.match(child.Name, "^ReviewMove_(%d+)$"))
                if idx then
                    child.BackgroundColor3 = (idx == ply) and THEME.accent or THEME.surface2
                    child.TextColor3 = (idx == ply) and THEME.text or (child:GetAttribute("NormalColor") or THEME.text)
                end
            end
        end
    end
end
EngineCore.ReviewSystem.onUiRefresh = refreshReviewUi
EngineCore.ReviewSystem.onLiveUiRefresh = function()
    local hud = MobileSupport.liveHud
    local rs = EngineCore.ReviewSystem
    if not hud or not rs then
        return
    end
    if not rs.liveEnabled then
        hud.badge.Text = "OFF"
        hud.badge.BackgroundColor3 = THEME.surface3
        hud.info.Text = "Live Review is paused (enable in REVIEW or SETTINGS)."
    else
        local rec = rs.liveLastRec
        local sty = rec and EngineCore.ReviewAnimator and EngineCore.ReviewAnimator.CLS_STYLES[rec.cls] or nil
        hud.badge.Text = (sty and sty.sym ~= "" and sty.sym) or (sty and string.upper(sty.short) or "LIVE")
        hud.badge.BackgroundColor3 = (sty and sty.color) or THEME.accent2
        hud.info.Text = rs.liveStatusText or "Live Review: waiting for moves..."
    end
    MobileSupport.updateHeaderPills()
end

local function selectTab(tabName)
    local previousTab = activeTab
    activeTab = tabName
    MobileSupport.activeTab = tabName
    MobileSupport.analyzePage.Visible = tabName == "Analyze"
    MobileSupport.threatsPage.Visible = tabName == "Threats"
    MobileSupport.reviewPage.Visible = tabName == "Review"
    MobileSupport.settingsPage.Visible = tabName == "Settings"
    updateContentScrolling(true)

    MobileSupport.analyzeTab.BackgroundColor3 = tabName == "Analyze" and THEME.accent or THEME.surface2
    MobileSupport.threatsTab.BackgroundColor3 = tabName == "Threats" and THEME.accent or THEME.surface2
    MobileSupport.reviewTab.BackgroundColor3 = tabName == "Review" and THEME.accent or THEME.surface2
    MobileSupport.settingsTab.BackgroundColor3 = tabName == "Settings" and THEME.accent or THEME.surface2

    if tabName == "Review" then
        EngineCore.ReviewSystem.active = true
        EngineCore.ReviewSystem.clearLiveVisuals(false)
        hideBoardEffects()
        if not EngineCore.ReviewSystem.reviewing and #EngineCore.ReviewSystem.moves == 0 then
            local g = EngineCore.ReviewSystem.resolveTargetGame(selectedSide)
            if g and g.ucis and #g.ucis > 0 then
                local fens, legal, sans = EngineCore.ReviewSystem.buildPositions(g.startFen, g.ucis, g.sans)
                if fens and #fens >= 2 then
                    EngineCore.ReviewSystem.gameId = g.id
                    EngineCore.ReviewSystem.startFen = g.startFen
                    EngineCore.ReviewSystem.myColor = g.myColor or 1
                    EngineCore.ReviewSystem.moves = {}
                    for i = 1, #sans do
                        EngineCore.ReviewSystem.moves[i] = string.lower(g.ucis[i])
                    end
                    EngineCore.ReviewSystem.fens = fens
                    EngineCore.ReviewSystem.legalCounts = legal
                    EngineCore.ReviewSystem.sans = sans
                    EngineCore.ReviewSystem.plies = {}
                    EngineCore.ReviewSystem.viewPly = #EngineCore.ReviewSystem.moves
                    EngineCore.ReviewSystem.progressText = string.format("Loaded %d moves — press REVIEW GAME.", #sans)
                end
            end
        end
        refreshReviewUi()
        EngineCore.ReviewSystem.syncBoardForCurrentPly()
    elseif previousTab == "Review" then
        EngineCore.ReviewSystem.active = false
        EngineCore.ReviewAnimator.clearBoardVisuals()
        if lastCandidates[previewedCandidateIndex] and lastTableData then
            showMoveEffects(lastTableData, lastCandidates[previewedCandidateIndex].move)
            EngineCore.showRankedMoveArrows(lastTableData, lastCandidates)
        elseif EngineCore.premove.move and lastTableData then
            EngineCore.refreshPremoveArrow()
        end
        EngineCore.ReviewSystem.renderCurrentLiveAnnotation(false)
    end
end

local function setMenuVisible(visible)
    MobileSupport.visibilityAnimationId += 1
    local animationId = MobileSupport.visibilityAnimationId
    menuVisible = visible

    if visible then
        MobileSupport.launcherButton.Visible = false
        mainFrame.Visible = true
        menuScale.Scale = math.max(0.5, MobileSupport.menuTargetScale - 0.08)

        TweenService:Create(
            menuScale,
            TweenInfo.new(0.20, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
            { Scale = MobileSupport.menuTargetScale }
        ):Play()
    else
        TweenService:Create(
            menuScale,
            TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
            { Scale = math.max(0.5, MobileSupport.menuTargetScale - 0.08) }
        ):Play()

        task.delay(0.14, function()
            if not HUB.alive() or animationId ~= MobileSupport.visibilityAnimationId then
                return
            end
            mainFrame.Visible = false
            MobileSupport.launcherButton.Visible = true
        end)
    end
end

local clearMoveRows

task.defer(function()
    if HUB.alive() then
        setMenuVisible(true)
    end
end)

local function setCollapsed(value)
    collapsed = value

    if value then
        tabBar.Visible = false
        contentHolder.Visible = false
        MobileSupport.footerStatus.Visible = false
        mainFrame.CopyLinkButton.Visible = false

        local copyBox = mainFrame:FindFirstChild("CopyLinkBox")
        if copyBox then
            copyBox.Visible = false
        end

        MobileSupport.minimizeButton.Text = "+"

        TweenService:Create(
            mainFrame,
            TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
            { Size = UDim2.fromOffset(MobileSupport.BASE_MENU_WIDTH, MobileSupport.COLLAPSED_MENU_HEIGHT) }
        ):Play()
    else
        MobileSupport.minimizeButton.Text = "—"

        TweenService:Create(
            mainFrame,
            TweenInfo.new(0.20, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
            { Size = UDim2.fromOffset(MobileSupport.BASE_MENU_WIDTH, MobileSupport.expandedFrameHeight) }
        ):Play()

        task.delay(0.12, function()
            if HUB.alive() and not collapsed then
                tabBar.Visible = true
                contentHolder.Visible = true
                MobileSupport.footerStatus.Visible = true
                mainFrame.CopyLinkButton.Visible = true
            end
        end)
    end
end

MobileSupport.desiredMenuPosition = Vector2.new(35, 75)
MobileSupport.currentMenuPosition = MobileSupport.desiredMenuPosition
MobileSupport.dragging = false
MobileSupport.dragInput = nil
MobileSupport.dragStartPosition = nil
MobileSupport.menuStartPosition = nil

local function getViewportSize()
    local camera = Workspace.CurrentCamera
    return camera and camera.ViewportSize or Vector2.new(1280, 720)
end

function MobileSupport.displayedMenuHeight()
    return collapsed and MobileSupport.COLLAPSED_MENU_HEIGHT or MobileSupport.expandedFrameHeight
end

local function clampMenuPosition(position)
    local viewport = getViewportSize()
    local width = MobileSupport.BASE_MENU_WIDTH * MobileSupport.menuTargetScale
    local height = MobileSupport.displayedMenuHeight() * MobileSupport.menuTargetScale
    return Vector2.new(
        math.clamp(position.X, 8, math.max(8, viewport.X - width - 8)),
        math.clamp(position.Y, 8, math.max(8, viewport.Y - height - 8))
    )
end

local function resetWindowPosition()
    local viewport = getViewportSize()
    local visibleWidth = MobileSupport.BASE_MENU_WIDTH * MobileSupport.menuTargetScale
    local visibleHeight = MobileSupport.displayedMenuHeight() * MobileSupport.menuTargetScale

    if UserInputService.TouchEnabled then
        MobileSupport.desiredMenuPosition = clampMenuPosition(Vector2.new(
            (viewport.X - visibleWidth) * 0.5,
            math.max(8, (viewport.Y - visibleHeight) * 0.5)
        ))
    else
        MobileSupport.desiredMenuPosition = clampMenuPosition(Vector2.new(
            viewport.X - visibleWidth - 20,
            70
        ))
    end

    MobileSupport.currentMenuPosition = MobileSupport.desiredMenuPosition
    mainFrame.Position = UDim2.fromOffset(
        math.floor(MobileSupport.currentMenuPosition.X + 0.5),
        math.floor(MobileSupport.currentMenuPosition.Y + 0.5)
    )
end

function MobileSupport.updateResponsiveLayout(recenter)
    local viewport = getViewportSize()
    local horizontalScale = (viewport.X - 16) / MobileSupport.BASE_MENU_WIDTH
    MobileSupport.menuTargetScale = math.clamp(
        math.min(MobileSupport.BASE_MENU_SCALE, horizontalScale),
        0.52,
        MobileSupport.BASE_MENU_SCALE
    )

    local availableLogicalHeight = (viewport.Y - 16) / MobileSupport.menuTargetScale
    MobileSupport.expandedFrameHeight = math.floor(math.clamp(
        availableLogicalHeight,
        350,
        MobileSupport.BASE_MENU_HEIGHT
    ))

    local targetHeight = MobileSupport.displayedMenuHeight()
    mainFrame.Size = UDim2.fromOffset(MobileSupport.BASE_MENU_WIDTH, targetHeight)

    local contentHeight = math.max(174, MobileSupport.expandedFrameHeight - 166)
    contentHolder.Size = UDim2.new(1, -28, 0, contentHeight)
    updateContentScrolling(false)
    MobileSupport.footerStatus.Position = UDim2.fromOffset(16, MobileSupport.expandedFrameHeight - 44)
    mainFrame.CopyLinkButton.Position = UDim2.new(1, -128, 0, MobileSupport.expandedFrameHeight - 44)

    local copyBox = mainFrame:FindFirstChild("CopyLinkBox")
    if copyBox then
        copyBox.Position = UDim2.new(1, -250, 0, MobileSupport.expandedFrameHeight - 48)
    end

    if UserInputService.TouchEnabled then
        MobileSupport.launcherButton.Size = UDim2.fromOffset(58, 58)
        MobileSupport.launcherButton.Position = UDim2.new(1, -74, 1, -74)
    else
        MobileSupport.launcherButton.Size = UDim2.fromOffset(52, 52)
        MobileSupport.launcherButton.Position = UDim2.new(1, -70, 1, -70)
    end

    if mainFrame.Visible then
        menuScale.Scale = MobileSupport.menuTargetScale
    end

    if recenter then
        resetWindowPosition()
    else
        MobileSupport.desiredMenuPosition = clampMenuPosition(MobileSupport.desiredMenuPosition)
        MobileSupport.currentMenuPosition = clampMenuPosition(MobileSupport.currentMenuPosition)
        mainFrame.Position = UDim2.fromOffset(
            math.floor(MobileSupport.currentMenuPosition.X + 0.5),
            math.floor(MobileSupport.currentMenuPosition.Y + 0.5)
        )
    end
end

function MobileSupport.connectResponsiveViewport()
    if MobileSupport.responsiveViewportConnection then
        MobileSupport.responsiveViewportConnection:Disconnect()
        MobileSupport.responsiveViewportConnection = nil
    end

    local camera = Workspace.CurrentCamera
    if camera then
        MobileSupport.responsiveViewportConnection = HUB.trackConnection(
            camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
                MobileSupport.updateResponsiveLayout(true)
            end)
        )
    end

    MobileSupport.updateResponsiveLayout(true)
end

HUB.trackConnection(Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(MobileSupport.connectResponsiveViewport))
task.defer(function()
    if HUB.alive() then
        MobileSupport.connectResponsiveViewport()
    end
end)

header.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        MobileSupport.dragging = true
        MobileSupport.dragInput = input
        MobileSupport.dragStartPosition = input.Position
        MobileSupport.menuStartPosition = MobileSupport.desiredMenuPosition
    end
end)

header.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
        MobileSupport.dragInput = input
    end
end)

HUB.trackConnection(UserInputService.InputChanged:Connect(function(input)
    if MobileSupport.dragging and input == MobileSupport.dragInput then
        local delta = input.Position - MobileSupport.dragStartPosition
        MobileSupport.desiredMenuPosition = clampMenuPosition(
            MobileSupport.menuStartPosition + Vector2.new(delta.X, delta.Y)
        )
    end
end))

HUB.trackConnection(UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        MobileSupport.dragging = false
        MobileSupport.dragInput = nil
    end
end))

HUB.trackConnection(RunService.RenderStepped:Connect(function(deltaTime)
    if not MobileSupport.dragging and (MobileSupport.desiredMenuPosition - MobileSupport.currentMenuPosition).Magnitude < 0.25 then
        return
    end
    local interpolation = math.clamp(deltaTime * 24, 0, 1)
    MobileSupport.currentMenuPosition = MobileSupport.currentMenuPosition:Lerp(MobileSupport.desiredMenuPosition, interpolation)
    mainFrame.Position = UDim2.fromOffset(
        math.floor(MobileSupport.currentMenuPosition.X + 0.5),
        math.floor(MobileSupport.currentMenuPosition.Y + 0.5)
    )
end))

clearMoveRows = function()
    for index, row in ipairs(MobileSupport.moveRows) do
        row.Text = " " .. tostring(index) .. ". No move available"
        row.BackgroundColor3 = index == 1 and THEME.surface3 or THEME.surface2
    end
end

function MobileSupport.detectSideFrom2DBoard()
    local boardGui = PlayerGui:FindFirstChild("2DBoard")
    if not boardGui then
        return nil, nil
    end
    if boardGui:IsA("LayerCollector") and not boardGui.Enabled then
        return nil, nil
    end
    local main = boardGui:FindFirstChild("Main")
    if main and not BoardTracker.isGuiTreeVisible(main) then
        return nil, nil
    end

    local a1 = find2DBoardSquare("a1") or boardGui:FindFirstChild("a1", true)
    local a8 = find2DBoardSquare("a8") or boardGui:FindFirstChild("a8", true)
    if not a1 or not a8 or not a1:IsA("GuiObject") or not a8:IsA("GuiObject") then
        return nil, boardGui
    end

    if a1.AbsoluteSize.X <= 1 or a1.AbsoluteSize.Y <= 1
        or a8.AbsoluteSize.X <= 1 or a8.AbsoluteSize.Y <= 1 then
        return nil, boardGui
    end

    local verticalDifference = a1.AbsolutePosition.Y - a8.AbsolutePosition.Y
    if math.abs(verticalDifference) < 8 then
        return nil, boardGui
    end

    return verticalDifference > 0 and "white" or "black", boardGui
end

function MobileSupport.refreshDetectedSide(showStatus)
    local detectedSide, boardGui = MobileSupport.detectSideFrom2DBoard()
    if not detectedSide then
        return false
    end

    local newBoard = boardGui ~= MobileSupport.detectedSideBoardGui
    local orientationChanged = detectedSide ~= MobileSupport.lastDetectedSide
    if not newBoard and not orientationChanged then
        return false
    end

    MobileSupport.detectedSideBoardGui = boardGui
    MobileSupport.lastDetectedSide = detectedSide

    local sideChanged = (selectedSide ~= detectedSide) or (EngineCore.spectateMode == true)
    EngineCore.spectateMode = false
    selectedSide = detectedSide
    updateSideButtons()
    lastAnalyzedSignature = nil
    lastCandidates = {}
    MobileSupport.clearSuggestionWatch()
    clearMoveRows()
    hideBoardEffects()

    MobileSupport.bestMoveText.Text = "-- → --"
    MobileSupport.bestNotationText.Text = "--"
    MobileSupport.expectedReplyText.Text = "Expected reply: --"

    if showStatus or not analyzing then
        setStatus("Playing color auto-detected: " .. string.upper(selectedSide) .. ".", THEME.success)
    end

    return sideChanged
end

local function updateThreatPage(board, sideOverride)
    local threatSide = sideOverride or (EngineCore.spectateMode and (BoardTracker.confirmedTurn or EngineCore.lastAnalysisSide)) or selectedSide
    local report = scanThreats(board, threatSide)
    MobileSupport.checkStatusLabel.Text = report.inCheck
        and string.upper(threatSide) .. " KING IS IN CHECK"
        or string.upper(threatSide) .. " king is currently safe"
    MobileSupport.checkStatusLabel.TextColor3 = report.inCheck and THEME.danger or THEME.success

    MobileSupport.hangingText.Text = summarizeThreatList(report.hanging, "No hanging pieces detected.")
    MobileSupport.attackedText.Text = summarizeThreatList(report.attacked, "No pieces are currently attacked.")
    MobileSupport.targetText.Text = summarizeThreatList(report.targets, "No valuable target is directly attacked.")

    if report.bestCapture then
        MobileSupport.bestCaptureText.Text = moveToDisplay(report.bestCapture)
            .. "   (" .. moveToNotation(board, report.bestCapture) .. ")"
    else
        MobileSupport.bestCaptureText.Text = "No legal capture is available."
    end
end

local function previewCandidate(index)
    local candidate = lastCandidates[index]
    if not candidate or not lastTableData or not lastBoard then
        return
    end
    previewedCandidateIndex = index
    for rowIndex, row in ipairs(MobileSupport.moveRows) do
        row.BackgroundColor3 = rowIndex == index and THEME.accent or THEME.surface2
    end

    MobileSupport.bestMoveText.Text = moveToDisplay(candidate.move)
    MobileSupport.bestNotationText.Text = moveToNotation(lastBoard, candidate.move)

    if candidate.move.kingCapture then
        MobileSupport.expectedReplyText.Text = "Game-ending move: capture the enemy king"
    elseif candidate.reply then
        local nextBoard = candidate.move._nextBoard or applyMove(lastBoard, candidate.move)
        MobileSupport.expectedReplyText.Text = "Expected reply: "
            .. moveToDisplay(candidate.reply)
            .. "  (" .. moveToNotation(nextBoard, candidate.reply) .. ")"
    else
        MobileSupport.expectedReplyText.Text = "Expected reply: not reached at this depth"
    end

    setEvaluationBar(candidate.score)
    showMoveEffects(lastTableData, candidate.move)
    EngineCore.showRankedMoveArrows(lastTableData, lastCandidates)

    if lastSearchInfo and not lastSearchInfo.thinking and lastSearchInfo.visualPositionKey then
        EngineCore.committedVisualPositionKey = lastSearchInfo.visualPositionKey
        EngineCore.committedVisualMoveKey = EngineCore.moveKey(candidate.move)
    end

    if lastSearchInfo and lastSearchInfo.thinking then
        MobileSupport.clearSuggestionWatch()
        local quick = lastSearchInfo.quick == true
        local quickSafe = quick and lastSearchInfo.quickSafe == true
        MobileSupport.bestBadge.Text = quick
            and (quickSafe and "SAFE QUICK" or "QUICK CHECK")
            or "THINKING"
        MobileSupport.bestBadge.TextColor3 = quick and THEME.warning or THEME.accent2
    else
        MobileSupport.armSuggestionWatch()
    end
end

function EngineCore.refreshPremoveArrow()
    local tableData = EngineCore.premove.tableData or lastTableData
    if not tableData then
        return
    end
    EngineCore.showRankedMoveArrows(tableData, lastCandidates or {})
end

local function displayCandidates(board, tableData, candidates, searchInfo)
    local displaySide = (searchInfo and searchInfo.analysisSide)
        or (candidates[1] and candidates[1].move and candidates[1].move.piece and candidates[1].move.piece.color)
        or EngineCore.lastAnalysisSide
        or selectedSide
    EngineCore.lastAnalysisSide = displaySide
    lastBoard = board
    lastTableData = tableData
    lastCandidates = candidates
    lastSearchInfo = searchInfo
    EngineCore.fullCandidates = candidates
    EngineCore.openingTag = nil
    if searchInfo and not searchInfo.thinking then
        if searchInfo.gambit then
            EngineCore.openingTag = {
                text = string.upper(searchInfo.gambit.name),
                uci = EngineCore.normalizeCastlingUci(board, displaySide, searchInfo.gambit.uci),
                warm = true,
            }
        elseif searchInfo.opening and candidates[1] and candidates[1].move then
            EngineCore.openingTag = {
                text = string.upper(searchInfo.opening),
                uci = EngineCore.normalizeCastlingUci(board, displaySide, moveToCoordinates(candidates[1].move)),
                warm = false,
            }
        end
    end
    if EngineCore.bestMoveOnly and #candidates > 1 then
        candidates = { candidates[1] }
        lastCandidates = candidates
    end

    clearMoveRows()
    if #candidates == 0 then
        MobileSupport.clearSuggestionWatch()
        MobileSupport.bestMoveText.Text = "-- → --"
        MobileSupport.bestNotationText.Text = "--"
        MobileSupport.expectedReplyText.Text = "Expected reply: --"
        setEvaluationBar(0)
        hideBoardEffects()
        return
    end

    local bestCandidate = candidates[1]
    local thinking = searchInfo and searchInfo.thinking == true
    local quick = thinking and searchInfo.quick == true
    local quickSafe = quick and searchInfo.quickSafe == true

    for index, candidate in ipairs(candidates) do
        local tag = thinking
            and (quick
                and (quickSafe and "SAFE" or "CHECK")
                or ((searchInfo.depth or 0) > 0
                    and ("DEPTH " .. tostring(searchInfo.depth))
                    or "THINKING"))
            or candidateTag(candidate, bestCandidate, displaySide)
        local selectedEvaluation = scoreForSelectedSide(candidate.score, displaySide) / 100
        local evaluationPrefix = selectedEvaluation > 0 and "+" or ""

        MobileSupport.moveRows[index].Text = string.format(
            "  %d.  %s   %-7s   %-8s   %s%.2f",
            index,
            moveToDisplay(candidate.move),
            moveToNotation(board, candidate.move),
            tag,
            evaluationPrefix,
            selectedEvaluation
        )
    end

    if thinking then
        previewedCandidateIndex = 1
        for rowIndex, row in ipairs(MobileSupport.moveRows) do
            row.BackgroundColor3 = rowIndex == 1 and THEME.accent or THEME.surface2
        end
        MobileSupport.bestMoveText.Text = moveToDisplay(bestCandidate.move)
        MobileSupport.bestNotationText.Text = moveToNotation(board, bestCandidate.move)
        if bestCandidate.reply then
            local nextBoard = bestCandidate.move._nextBoard or applyMove(board, bestCandidate.move)
            MobileSupport.expectedReplyText.Text = "Expected reply: "
                .. moveToDisplay(bestCandidate.reply)
                .. "  (" .. moveToNotation(nextBoard, bestCandidate.reply) .. ")"
        else
            MobileSupport.expectedReplyText.Text = "Expected reply: still calculating"
        end
        setEvaluationBar(bestCandidate.score)
        MobileSupport.clearSuggestionWatch()
        MobileSupport.bestBadge.Text = quick
            and (quickSafe and "SAFE QUICK" or "QUICK CHECK")
            or "THINKING"
        MobileSupport.bestBadge.TextColor3 = quick and THEME.warning or THEME.accent2
        return
    end

    local finalPreviewIndex = 1
    local visualPositionKey = searchInfo and searchInfo.visualPositionKey or nil
    previewCandidate(finalPreviewIndex)
    if visualPositionKey then
        EngineCore.committedVisualPositionKey = visualPositionKey
        EngineCore.committedVisualMoveKey = EngineCore.moveKey(candidates[finalPreviewIndex].move)
        EngineCore.committedVisualAt = os.clock()
    end
    MobileSupport.bestBadge.Text = EngineCore.eloSkill ~= "Full"
        and ("ELO " .. string.upper(EngineCore.eloSkill))
        or "BEST MOVE"
    MobileSupport.bestBadge.TextColor3 = EngineCore.eloSkill ~= "Full"
        and THEME.warning
        or THEME.success

    if EngineCore.ReviewSystem and searchInfo and searchInfo.provider == "Claude 7 Beast Edition" then
        EngineCore.ReviewSystem.seedFromCandidates(EngineCore.boardToFen(board, displaySide), displaySide, EngineCore.fullCandidates or candidates, searchInfo.depth)
    end
    if EngineCore.recordAnalysis then
        pcall(EngineCore.recordAnalysis, board, displaySide, EngineCore.fullCandidates or candidates, searchInfo, engineMode)
    end
    if EngineCore.afterFinalDisplay then
        pcall(EngineCore.afterFinalDisplay, board, tableData, candidates, searchInfo, displaySide, engineMode)
    end
end

local function hasBothKings(board)
    return findKing(board, "white") ~= nil and findKing(board, "black") ~= nil
end

local function finishAnalysisButton(generation)
    if generation and generation ~= EngineCore.analysisGeneration then
        return
    end
    MobileSupport.analyzeButton.Text = "ANALYZE NEAREST BOARD"
    MobileSupport.analyzeButton.Active = true
    analyzing = false
end

local function runAnalysis(generation)
    if generation ~= EngineCore.analysisGeneration then
        return
    end
    if not aiEnabled then
        setStatus("Turn AI back on before analyzing.", THEME.warning)
        finishAnalysisButton(generation)
        return
    end

    MobileSupport.refreshDetectedSide(false)

    local analysisSide = selectedSide
    local analysisMode = engineMode
    local analysisPreference = EngineCore.enginePreference

    MobileSupport.analyzeButton.Active = false
    MobileSupport.analyzeButton.Text = "READING BOARD..."
    setStatus("Finding the nearest chess table...", THEME.accent2)

    if analysisMode ~= "Instant" then
        task.wait()
        if generation ~= EngineCore.analysisGeneration then
            return
        end
    end

    local tableData, tableError = findNearestChessTable(true)
    if not tableData then
        setStatus(tableError or "No chess table was found.", THEME.danger)
        finishAnalysisButton(generation)
        return
    end

    local skipStabilize = (analysisMode == "Instant")
        and (EngineCore.pendingBoardStableScans or 0) >= BoardTracker.getRequiredStableScans()
    local board, diagnostics = BoardTracker.readStableBoard(tableData, skipStabilize and 1 or 6, skipStabilize)
    if not board or not diagnostics or diagnostics.mappedPieces == 0 then
        setStatus("No pieces could be mapped to the nearest board.", THEME.danger)
        finishAnalysisButton(generation)
        return
    end

    if diagnostics.valid == false or not hasBothKings(board) then
        setStatus(
            diagnostics.validationError
                or ("Mapped " .. tostring(diagnostics.mappedPieces) .. " pieces, but the position failed validation."),
            THEME.danger
        )
        finishAnalysisButton(generation)
        return
    end

    if diagnostics.stable == false then
        setStatus("Board is still moving — waiting for identical live scans.", THEME.warning)
        finishAnalysisButton(generation)
        return
    end

    local clockTurn = BoardTracker.sampleClockTurn(tableData)
    BoardTracker.observeBoard(board, clockTurn, tableData.model)

    local spectateActive = (EngineCore.spectateMode == true) or (not BoardTracker.live2DSourceLocked and not autoEnabled)
    local detectedTurn = BoardTracker.getSideToMove(nil)
    local whiteInCheck = isKingInCheck(board, "white")
    local blackInCheck = isKingInCheck(board, "black")
    local preliminarySide = detectedTurn or selectedSide
    local chessClubKingCaptures = BoardTracker.getChessClubKingCaptures(board, preliminarySide)

    if #chessClubKingCaptures == 0 and preliminarySide ~= selectedSide then
        local selectedSideCaptures = BoardTracker.getChessClubKingCaptures(board, selectedSide)
        if #selectedSideCaptures > 0 then
            preliminarySide = selectedSide
            chessClubKingCaptures = selectedSideCaptures
        end
    end

    local chessClubCaptureAvailable = #chessClubKingCaptures > 0
    if not chessClubCaptureAvailable then
        if whiteInCheck and blackInCheck then
            setStatus("The live board is temporarily illegal — both kings appear in check.", THEME.danger)
            finishAnalysisButton(generation)
            return
        end
        local checkTurn = whiteInCheck and "white" or (blackInCheck and "black" or nil)
        if checkTurn then
            detectedTurn = checkTurn
            BoardTracker.confirmedTurn = checkTurn
            BoardTracker.turnConfidence = math.max(BoardTracker.turnConfidence or 0, 2)
        end
    end

    if not spectateActive and detectedTurn and detectedTurn ~= selectedSide and not chessClubCaptureAvailable then
        setStatus(
            "Waiting for " .. string.upper(selectedSide)
                .. " to move — the live position shows " .. string.upper(detectedTurn) .. " to move.",
            THEME.warning
        )
        finishAnalysisButton(generation)
        return
    end

    analysisSide = chessClubCaptureAvailable and preliminarySide or (detectedTurn or selectedSide)
    if BoardTracker.chessClubKingCaptureCompatibility then
        chessClubKingCaptures = BoardTracker.getChessClubKingCaptures(board, analysisSide)
        chessClubCaptureAvailable = #chessClubKingCaptures > 0
    end

    if not chessClubCaptureAvailable and isKingInCheck(board, opposite(analysisSide)) then
        setStatus("Turn/board mismatch detected — waiting for the live board to settle.", THEME.warning)
        finishAnalysisButton(generation)
        return
    end

    local detectedFen = EngineCore.boardToFen(board, analysisSide)
    screenGui:SetAttribute("Build", "CLAUDE6_GEMINI_CHESSCLUB")
    screenGui:SetAttribute("LastBoardSource", diagnostics.source or "unknown")
    screenGui:SetAttribute("LastDetectedFEN", detectedFen)
    screenGui:SetAttribute("LastMappedPieceCount", diagnostics.mappedPieces or 0)
    print(
        "[Claude 7 Beast] Accepted board:",
        diagnostics.source or "unknown",
        "pieces:", diagnostics.mappedPieces or 0,
        "stable scans:", diagnostics.stableScans or 0,
        "FEN:", detectedFen
    )

    local positionKey = EngineCore.positionKey(tableData, board, analysisSide)
    EngineCore.activeAnalysisPositionKey = positionKey
    EngineCore.lastObservedPositionKey = positionKey
    EngineCore.pendingBoardPositionKey = EngineCore.getTableIdentity(tableData) .. "|" .. BoardTracker.pieceHash(board)
    EngineCore.pendingBoardStableScans = math.max(
        EngineCore.pendingBoardStableScans,
        BoardTracker.getRequiredStableScans()
    )

    local function analysisCancelled()
        return not HUB.alive()
            or generation ~= EngineCore.analysisGeneration
            or EngineCore.activeAnalysisPositionKey ~= positionKey
    end

    if analysisCancelled() then
        return
    end

    MobileSupport.openingLabel.Text = "Opening: " .. detectOpening(board, analysisSide)
    if analysisMode ~= "Instant" or activeTab == "Threats" then
        updateThreatPage(board, analysisSide)
    end

    local positionChanged = not lastBoard or boardHash(lastBoard, analysisSide) ~= boardHash(board, analysisSide)
    if positionChanged then
        hideBoardEffects()
        EngineCore.committedVisualPositionKey = nil
        EngineCore.committedVisualMoveKey = nil
    end

    screenGui:SetAttribute("ChessClubKingCaptureCompatibility", BoardTracker.chessClubKingCaptureCompatibility)
    screenGui:SetAttribute("LastKingCaptureOverride", chessClubCaptureAvailable)

    if chessClubCaptureAvailable then
        local kingCaptureCandidates = {}
        local winningScore = analysisSide == "white" and MATE_SCORE or -MATE_SCORE
        for index, move in ipairs(chessClubKingCaptures) do
            if index > TOP_MOVE_COUNT then
                break
            end
            move._nextBoard = applyMove(board, move)
            table.insert(kingCaptureCandidates, {
                move = move,
                score = winningScore,
                reply = nil,
                pv = { move },
                source = "Chess Club king-capture rule",
                kingCapture = true,
            })
        end

        local directSearchInfo = {
            provider = "Chess Club rules",
            depth = 0,
            nodes = 0,
            elapsed = 0,
            thinking = false,
            quick = false,
            tacticalVerified = true,
            kingCaptureOverride = true,
            visualPositionKey = positionKey,
            analysisSide = analysisSide,
        }

        lastAnalyzedSignature = positionKey .. "|CHESS_CLUB_KING_CAPTURE"
        displayCandidates(board, tableData, kingCaptureCandidates, directSearchInfo)
        MobileSupport.bestBadge.Text = "KING CAPTURE"
        MobileSupport.bestBadge.TextColor3 = THEME.success
        setStatus("Chess Club rule detected: the enemy king can be captured now.", THEME.success)
        finishAnalysisButton(generation)
        return
    end

    MobileSupport.analyzeButton.Text = string.upper(analysisMode) .. " SEARCHING..."
    setStatus(
        "Calculating the best " .. string.upper(analysisSide)
            .. " moves in " .. analysisMode
            .. " mode using " .. analysisPreference
            .. " • Elo Skill " .. string.upper(EngineCore.eloSkill) .. "...",
        THEME.accent2
    )

    if analysisMode ~= "Instant" then
        task.wait()
        if analysisCancelled() then
            return
        end
    end

    local quickTextShown = false
    local lastProgressBoardCheck = 0
    local function showSearchProgress(progressCandidates, progressInfo)
        if analysisCancelled() then
            return
        end

        local nowClk = os.clock()
        if nowClk - lastProgressBoardCheck >= 0.16 then
            lastProgressBoardCheck = nowClk
            local liveBoard, liveDiagnostics = readBoard(tableData)
            if liveBoard and liveDiagnostics and liveDiagnostics.valid
                and BoardTracker.pieceHash(liveBoard) ~= BoardTracker.pieceHash(board) then
                EngineCore.abortActiveAnalysis(true)
                setStatus("Board changed — cancelled the previous analysis.", THEME.warning)
                return
            end
        end

        progressInfo = progressInfo or {}
        progressInfo.thinking = true

        if progressInfo.quick then
            local visibleCandidates = {}
            for _, candidate in ipairs(progressCandidates or {}) do
                if candidate.move and candidate.move.piece and candidate.move.piece.color == analysisSide then
                    table.insert(visibleCandidates, candidate)
                end
            end
            if #visibleCandidates == 0 then
                return
            end
            local safeQuick, rejectedQuick, quickCancelled =
                EngineCore.filterSafetyCandidates(board, analysisSide, visibleCandidates, analysisCancelled)
            if quickCancelled or analysisCancelled() then
                return
            end
            screenGui:SetAttribute("LastQuickRejectedCount", #rejectedQuick)
            if #safeQuick == 0 then
                MobileSupport.analyzeButton.Text = "VERIFYING QUICK MOVE..."
                setStatus("Quick move withheld — tactical safety check is still running.", THEME.warning)
                return
            end
            progressInfo.quickSafe = true
            quickTextShown = true
            MobileSupport.analyzeButton.Text = "FAST PREVIEW • VERIFYING..."
            setStatus("Fast preview found; checking tactics before publishing a move.", THEME.warning)
            return
        end

        local depthText = (progressInfo.depth or 0) > 0 and (" • depth " .. tostring(progressInfo.depth)) or ""
        local nodeText = (progressInfo.nodes or 0) > 0 and (" • " .. tostring(progressInfo.nodes) .. " nodes") or ""
        MobileSupport.analyzeButton.Text = (progressInfo.provider or "CLAUDE 7.0") .. " THINKING..."
        setStatus((progressInfo.phase or "Searching for a stronger move") .. depthText .. nodeText, THEME.accent2)
    end

    local candidates, searchInfo = searchTopMoves(board, analysisSide, analysisMode, showSearchProgress, analysisCancelled)
    if analysisCancelled() or (searchInfo and searchInfo.cancelled) then
        return
    end

    local filteredCandidates = {}
    for _, candidate in ipairs(candidates) do
        if candidate.move and candidate.move.piece and candidate.move.piece.color == analysisSide then
            table.insert(filteredCandidates, candidate)
        end
    end
    if analysisCancelled() then
        return
    end

    local freshBoard, freshDiagnostics
    if analysisMode == "Instant" then
        freshBoard, freshDiagnostics = readBoard(tableData)
        if freshBoard and freshDiagnostics and freshDiagnostics.valid then
            freshDiagnostics.stable = true
        end
    else
        freshBoard, freshDiagnostics = BoardTracker.confirmBoard(tableData, board)
    end
    if analysisCancelled() then
        return
    end

    if not freshBoard
        or not freshDiagnostics
        or freshDiagnostics.valid == false
        or freshDiagnostics.stable == false
        or BoardTracker.pieceHash(freshBoard) ~= BoardTracker.pieceHash(board) then
        hideBoardEffects()
        setStatus("Position changed or became unstable — discarded the finished result.", THEME.warning)
        finishAnalysisButton(generation)
        return
    end

    BoardTracker.sampleClockTurn(tableData)
    local finalDetectedTurn = BoardTracker.getSideToMove(nil)
    if finalDetectedTurn and finalDetectedTurn ~= analysisSide then
        hideBoardEffects()
        setStatus("Turn changed before the result finished — discarded the old suggestion.", THEME.warning)
        finishAnalysisButton(generation)
        return
    end

    board = freshBoard
    local analysisClock = analysisSide == "white" and BoardTracker.lastWhiteClock or BoardTracker.lastBlackClock
    local analysisPly = (BoardTracker.history and type(BoardTracker.history.ucis) == "table") and #BoardTracker.history.ucis or 0

    if searchInfo and searchInfo.book then
        local bookSafeCandidates, bookRejectedCandidates, bookSafetyCancelled =
            EngineCore.filterSafetyCandidates(board, analysisSide, filteredCandidates, analysisCancelled)
        if bookSafetyCancelled or analysisCancelled() then
            return
        end

        if #bookSafeCandidates > 0 then
            local fpBookDelay = EngineCore.FairPlay and EngineCore.FairPlay.computeThinkDelay({
                isBook = true,
                ply = analysisPly,
                myClock = analysisClock,
                searchElapsed = tonumber(searchInfo.elapsed) or 0,
                moveCount = #bookSafeCandidates,
            }) or 0
            if fpBookDelay > 0.02 then
                MobileSupport.analyzeButton.Text = "FAIR PLAY PACING..."
                setStatus("Fair Play (" .. tostring(EngineCore.FairPlay.mode) .. ") pacing book move...", THEME.accent2)
                if not EngineCore.FairPlay.waitForPacing(fpBookDelay, analysisCancelled) or analysisCancelled() then
                    return
                end
                local pBook, dBook = BoardTracker.confirmBoard(tableData, board)
                if not pBook or not dBook or dBook.valid == false or BoardTracker.pieceHash(pBook) ~= BoardTracker.pieceHash(board) then
                    hideBoardEffects()
                    setStatus("Board changed during Fair Play pacing — discarded stale result.", THEME.warning)
                    finishAnalysisButton(generation)
                    return
                end
            end

            while #bookSafeCandidates > TOP_MOVE_COUNT do
                table.remove(bookSafeCandidates)
            end
            lastAnalyzedSignature = positionKey .. "|" .. analysisMode .. "|" .. analysisPreference .. "|" .. EngineCore.eloSkill .. "|book"
            searchInfo.visualPositionKey = positionKey
            searchInfo.analysisSide = analysisSide
            searchInfo.thinking = false
            searchInfo.quick = false
            searchInfo.verificationDepth = 0
            searchInfo.verificationNodes = 0

            local bookRejected = bookRejectedCandidates or {}
            screenGui:SetAttribute("LastOpeningBook", searchInfo.openingName or "book")
            screenGui:SetAttribute("LastSafetyRejectedCount", #bookRejected)
            screenGui:SetAttribute("LastSafetyReason", bookRejected[1] and bookRejected[1].reason or "none")

            displayCandidates(board, tableData, bookSafeCandidates, searchInfo)
            setStatus(
                "Opening repertoire hit: "
                    .. (searchInfo.openingName or OpeningBook.repertoireName)
                    .. (fpBookDelay > 0.02
                        and string.format(" (Fair Play %.1fs • depth %d • %d nodes).", fpBookDelay, tonumber(searchInfo.depth) or 0, tonumber(searchInfo.nodes) or 0)
                        or string.format(" • depth %d • %d nodes • %.2fs", tonumber(searchInfo.depth) or 0, tonumber(searchInfo.nodes) or 0, tonumber(searchInfo.elapsed) or 0)),
                THEME.success
            )
            finishAnalysisButton(generation)
            return
        end

        setStatus("Opening book move was rejected by safety check; running full local search.", THEME.warning)
        filteredCandidates = EngineCore.fallbackRootCandidates(board, analysisSide, {
            deadline = os.clock() + math.min(1.10, math.max(0.45, ENGINE_MODES[analysisMode].timeLimit * 0.16)),
            cancelCheck = analysisCancelled,
        })
        searchInfo.book = false
        searchInfo.provider = (filteredCandidates[1] and filteredCandidates[1].provider) or "Claude 7 Beast Edition"
    end

    local fastSafety = (analysisMode == "Instant") or (type(analysisClock) == "number" and analysisClock > 0 and analysisClock < 35)

    local safeCandidates, rejectedCandidates, safetyCancelled =
        EngineCore.filterSafetyCandidates(board, analysisSide, filteredCandidates, analysisCancelled, fastSafety)
    if safetyCancelled or analysisCancelled() then
        return
    end

    if #safeCandidates == 0 then
        MobileSupport.analyzeButton.Text = "RECOVERING SAFE MOVE..."
        setStatus("Top engine lines failed verification — checking additional legal moves.", THEME.warning)
        local recoveryCandidates = EngineCore.fallbackRootCandidates(board, analysisSide, {
            deadline = os.clock() + math.min(1.25, math.max(0.50, ENGINE_MODES[analysisMode].timeLimit * 0.18)),
            cancelCheck = analysisCancelled,
        })
        local recoverySafe, recoveryRejected, recoveryCancelled =
            EngineCore.filterSafetyCandidates(board, analysisSide, recoveryCandidates, analysisCancelled)
        if recoveryCancelled or analysisCancelled() then
            return
        end
        for _, rejected in ipairs(recoveryRejected) do
            table.insert(rejectedCandidates, rejected)
        end
        if #recoverySafe > 0 then
            safeCandidates = recoverySafe
            searchInfo = searchInfo or {}
            searchInfo.provider = (recoverySafe[1] and recoverySafe[1].provider) or "Claude 7 Beast Edition"
            searchInfo.recovered = true
        end
    end

    MobileSupport.analyzeButton.Text = "TACTICAL VERIFY..."
    setStatus("Cross-checking the final candidates for short tactical blunders...", THEME.accent2)

    local verifiedCandidates, verificationInfo, verificationCancelled =
        EngineCore.verifyCandidatePool(board, analysisSide, safeCandidates, analysisMode, analysisCancelled)
    if verificationCancelled or analysisCancelled() then
        return
    end

    if verifiedCandidates and #verifiedCandidates > 0 then
        local postVerifiedSafe, postVerifiedRejected, postVerifiedCancelled =
            EngineCore.filterSafetyCandidates(board, analysisSide, verifiedCandidates, analysisCancelled)
        if postVerifiedCancelled or analysisCancelled() then
            return
        end
        if #postVerifiedSafe > 0 then
            safeCandidates = postVerifiedSafe
        end
        for _, rejected in ipairs(postVerifiedRejected) do
            table.insert(rejectedCandidates, rejected)
        end
    end

    searchInfo = searchInfo or {}
    searchInfo.verificationDepth = verificationInfo and verificationInfo.depth or 0
    searchInfo.verificationNodes = verificationInfo and verificationInfo.nodes or 0
    searchInfo.tacticalVerified = true
    screenGui:SetAttribute("LastVerificationDepth", searchInfo.verificationDepth)
    screenGui:SetAttribute("LastVerificationNodes", searchInfo.verificationNodes)
    screenGui:SetAttribute("LastSafetyRejectedCount", #rejectedCandidates)
    screenGui:SetAttribute("LastSafetyReason", rejectedCandidates[1] and rejectedCandidates[1].reason or "none")

    if #safeCandidates == 0 then
        hideBoardEffects()
        clearMoveRows()
        lastCandidates = {}
        MobileSupport.bestMoveText.Text = "-- → --"
        MobileSupport.bestNotationText.Text = "--"
        MobileSupport.expectedReplyText.Text = "Expected reply: --"
        setEvaluationBar(0)
        MobileSupport.bestBadge.Text = "NO VERIFIED MOVE"
        MobileSupport.bestBadge.TextColor3 = THEME.danger
        lastAnalyzedSignature = positionKey .. "|" .. analysisMode .. "|" .. analysisPreference .. "|" .. EngineCore.eloSkill
        setStatus("No verified legal move was available. The position may be mate or still changing.", THEME.danger)
        finishAnalysisButton(generation)
        return
    end

    safeCandidates = EngineCore.applyEloSkill(board, analysisSide, safeCandidates)
    if EngineCore.FairPlay then
        safeCandidates = EngineCore.FairPlay.applyMoveHumanization(board, analysisSide, safeCandidates, searchInfo)
        local fpDelay = EngineCore.FairPlay.computeThinkDelay({
            isBook = false,
            ply = analysisPly,
            myClock = analysisClock,
            searchElapsed = searchInfo and tonumber(searchInfo.elapsed) or 0,
            moveCount = #safeCandidates,
        })
        if fpDelay > 0.02 then
            MobileSupport.analyzeButton.Text = "FAIR PLAY PACING..."
            setStatus("Fair Play (" .. tostring(EngineCore.FairPlay.mode) .. ") natural think pacing...", THEME.accent2)
            if not EngineCore.FairPlay.waitForPacing(fpDelay, analysisCancelled) or analysisCancelled() then
                return
            end
        end
    end

    screenGui:SetAttribute("LastEloSkill", EngineCore.eloSkill)
    screenGui:SetAttribute("LastEloMoveLoss", safeCandidates[1] and safeCandidates[1].eloLoss or 0)

    while #safeCandidates > TOP_MOVE_COUNT do
        table.remove(safeCandidates)
    end
    filteredCandidates = safeCandidates

    local publishBoard, publishDiagnostics = readBoard(tableData)
    if publishBoard and publishDiagnostics and publishDiagnostics.valid
        and BoardTracker.pieceHash(publishBoard) ~= BoardTracker.pieceHash(board) then
        hideBoardEffects()
        setStatus("Board changed during verification — discarded the stale result.", THEME.warning)
        finishAnalysisButton(generation)
        return
    end

    lastAnalyzedSignature = positionKey .. "|" .. analysisMode .. "|" .. analysisPreference .. "|" .. EngineCore.eloSkill
    searchInfo = searchInfo or {}
    searchInfo.visualPositionKey = positionKey
    searchInfo.analysisSide = analysisSide
    searchInfo.thinking = false
    searchInfo.quick = false
    displayCandidates(board, tableData, filteredCandidates, searchInfo)

    if #filteredCandidates > 0 then
        local boardTag = BoardTracker.live2DSourceLocked and "2D" or "3D"
        setStatus(
            string.format(
                "Table #%d (%s • %s) • %s • %d pieces • depth %d • %d nodes • %.2fs%s",
                tableData.index,
                boardTag,
                string.upper(analysisSide),
                searchInfo.planned
                    and "Pre-planned"
                    or (searchInfo.provider or (searchInfo.cloud and "Cloud" or "Local")),
                diagnostics.mappedPieces,
                tonumber(searchInfo.depth) or 0,
                tonumber(searchInfo.nodes) or 0,
                tonumber(searchInfo.elapsed) or 0,
                (searchInfo.opening and (" • " .. searchInfo.opening) or "")
                    .. (searchInfo.gambit and (" • GAMBIT: " .. searchInfo.gambit.name) or "")
            ),
            THEME.success
        )
    else
        if isKingInCheck(board, analysisSide) then
            setStatus(string.upper(analysisSide) .. " is checkmated.", THEME.danger)
        else
            setStatus("No legal move found for " .. analysisSide .. ".", THEME.warning)
        end
    end

    finishAnalysisButton(generation)
end

local function startAnalysis()
    if analyzing or not HUB.alive() then
        return
    end
    EngineCore.cancelPonder(true)
    EngineCore.analysisGeneration += 1
    local generation = EngineCore.analysisGeneration
    EngineCore.activeAnalysisPositionKey = nil
    analyzing = true

    task.spawn(function()
        local success, errorMessage = pcall(runAnalysis, generation)
        if not success and HUB.alive() and generation == EngineCore.analysisGeneration then
            analyzing = false
            MobileSupport.analyzeButton.Active = true
            MobileSupport.analyzeButton.Text = "ANALYZE NEAREST BOARD"
            setStatus("Script error: " .. tostring(errorMessage), THEME.danger)
            warn("[Claude 7 Beast]", errorMessage)
        end
    end)
end

local function toggleSelectedSide()
    EngineCore.abortActiveAnalysis(true)
    if EngineCore.spectateMode then
        EngineCore.spectateMode = false
        selectedSide = "white"
    elseif selectedSide == "white" then
        selectedSide = "black"
    else
        EngineCore.spectateMode = true
    end
    updateSideButtons()
    lastAnalyzedSignature = nil
    lastCandidates = {}
    MobileSupport.clearSuggestionWatch()
    clearMoveRows()
    hideBoardEffects()

    MobileSupport.bestMoveText.Text = "-- → --"
    MobileSupport.bestNotationText.Text = "--"
    MobileSupport.expectedReplyText.Text = "Expected reply: --"
    if EngineCore.spectateMode then
        setStatus("Spectate mode ON — analyzing BOTH sides (White & Black) on nearest board.", THEME.accent2)
    else
        setStatus("AI locked to " .. string.upper(selectedSide) .. " moves only.", THEME.success)
    end

    if EngineCore.DockedEvalBar then
        EngineCore.DockedEvalBar.syncGeometry()
    end
    if autoEnabled then
        startAnalysis()
    end
end

local function cycleEngineMode()
    EngineCore.abortActiveAnalysis(false)
    local currentIndex = table.find(ENGINE_MODE_ORDER, engineMode) or 2
    currentIndex += 1
    if currentIndex > #ENGINE_MODE_ORDER then
        currentIndex = 1
    end
    engineMode = ENGINE_MODE_ORDER[currentIndex]
    updateModeButtons()
    lastAnalyzedSignature = nil
    setStatus("Engine mode set to " .. engineMode .. ".", THEME.accent2)
end

local function cycleEnginePreference()
    EngineCore.abortActiveAnalysis(false)
    local order = EngineCore.enginePreferenceOrder
    local currentIndex = table.find(order, EngineCore.enginePreference) or 1
    currentIndex += 1
    if currentIndex > #order then
        currentIndex = 1
    end
    EngineCore.enginePreference = order[currentIndex]
    updateEnginePreferenceButton()
    lastAnalyzedSignature = nil
    local description = Claude1.STYLE_INFO[EngineCore.enginePreference] or "Claude 7 Beast Edition"
    setStatus("Engine set to " .. description, THEME.accent2)
end

local function cycleEloSkill()
    EngineCore.abortActiveAnalysis(false)
    local order = EngineCore.eloSkillOrder
    local currentIndex = table.find(order, EngineCore.eloSkill) or 1
    currentIndex += 1
    if currentIndex > #order then
        currentIndex = 1
    end
    EngineCore.eloSkill = order[currentIndex]
    updateEloSkillButton()
    lastAnalyzedSignature = nil
    lastCandidates = {}
    lastSearchInfo = nil
    MobileSupport.clearSuggestionWatch()
    clearMoveRows()
    hideBoardEffects()

    local profile = EngineCore.eloSkillProfiles[EngineCore.eloSkill]
    local description = EngineCore.eloSkill == "Full"
        and "maximum-strength recommendations restored."
        or ("estimated " .. tostring(profile and profile.estimated or "training") .. " safe move selection enabled.")
    setStatus("Elo Skill set to " .. string.upper(EngineCore.eloSkill) .. " — " .. description, THEME.accent2)

    if autoEnabled then
        startAnalysis()
    end
end

local function toggleAuto()
    autoEnabled = not autoEnabled
    updateAutoButtons()
    lastAnalyzedSignature = nil
    setStatus(
        autoEnabled and "Automatic board-change analysis enabled." or "Automatic analysis disabled.",
        autoEnabled and THEME.success or THEME.muted
    )
    if autoEnabled then
        startAnalysis()
    end
end

local function toggleAI()
    aiEnabled = not aiEnabled
    updateAIButton()
    if not aiEnabled then
        EngineCore.abortActiveAnalysis(true)
        EngineCore.cancelPonder(true)
        MobileSupport.clearSuggestionWatch()
        hideBoardEffects()
        setStatus("AI suggestions disabled.", THEME.warning)
    else
        setStatus("AI suggestions enabled.", THEME.success)
    end
end

MobileSupport.analyzeTab.Activated:Connect(function() selectTab("Analyze") end)
MobileSupport.threatsTab.Activated:Connect(function() selectTab("Threats") end)
MobileSupport.reviewTab.Activated:Connect(function() selectTab("Review") end)
MobileSupport.settingsTab.Activated:Connect(function() selectTab("Settings") end)

MobileSupport.analyzeButton.Activated:Connect(startAnalysis)
MobileSupport.aiButton.Activated:Connect(toggleAI)
MobileSupport.sideButton.Activated:Connect(toggleSelectedSide)
MobileSupport.settingsSideButton.Activated:Connect(toggleSelectedSide)
MobileSupport.modeButton.Activated:Connect(cycleEngineMode)
MobileSupport.settingsModeButton.Activated:Connect(cycleEngineMode)
MobileSupport.settingsPanel.EngineSwitch.Activated:Connect(cycleEnginePreference)
MobileSupport.settingsPanel.EloSkillSwitch.Activated:Connect(cycleEloSkill)
MobileSupport.autoButton.Activated:Connect(toggleAuto)
MobileSupport.settingsAutoButton.Activated:Connect(toggleAuto)

local function updateClaudeButtons()
    local panel = MobileSupport.settingsPanel
    panel.BestOnlySwitch.Text = EngineCore.bestMoveOnly and "BEST MOVE ONLY: ON" or "BEST MOVE ONLY: OFF"
    panel.BestOnlySwitch.BackgroundColor3 = EngineCore.bestMoveOnly and THEME.success or THEME.surface2
    panel.PonderSwitch.Text = EngineCore.ponderEnabled and "PONDER: ON" or "PONDER: OFF"
    panel.PonderSwitch.BackgroundColor3 = EngineCore.ponderEnabled and THEME.success or THEME.surface2
    local premoveOn = EngineCore.premoveEnabled and EngineCore.ponderEnabled
    panel.PremoveSwitch.Text = premoveOn and "PREMOVE: ON" or "PREMOVE: OFF"
    panel.PremoveSwitch.BackgroundColor3 = premoveOn and EngineCore.PREMOVE_COLOR or THEME.surface2
    panel.PremoveSwitch.TextTransparency = 0

    local fpMode = EngineCore.FairPlay and EngineCore.FairPlay.mode or "Off"
    panel.FairPlaySwitch.Text = "FAIR PLAY: " .. string.upper(fpMode)
    panel.FairPlaySwitch.BackgroundColor3 = fpMode == "Off" and THEME.surface2
        or (fpMode == "Balanced" and THEME.accent2 or THEME.warning)

    local gambitsAny = EngineCore.allowGambitsAnyStyle ~= false
    panel.GambitAnyStyleSwitch.Text = gambitsAny and "GAMBITS (ANY STYLE): ON" or "GAMBITS (ANY STYLE): OFF"
    panel.GambitAnyStyleSwitch.BackgroundColor3 = gambitsAny and THEME.success or THEME.surface2

    local rs = EngineCore.ReviewSystem
    local revSrc = rs and rs.sourceMode or "Auto"
    panel.ReviewSourceSwitch.Text = "REVIEW: " .. (rs and rs.sourceDisplayLabel(revSrc) or "AUTO (SF/LI)")
    panel.ReviewSourceSwitch.BackgroundColor3 = revSrc == "Local" and THEME.surface3 or THEME.accent2

    if panel:FindFirstChild("LiveReviewSwitch") then
        local liveOn = rs and rs.liveEnabled ~= false
        panel.LiveReviewSwitch.Text = liveOn and "LIVE REVIEW: ON" or "LIVE REVIEW: OFF"
        panel.LiveReviewSwitch.BackgroundColor3 = liveOn and THEME.success or THEME.surface2
    end

    if panel:FindFirstChild("DockedEvalBarSwitch") and EngineCore.DockedEvalBar then
        local evalOn = EngineCore.DockedEvalBar.enabled ~= false
        panel.DockedEvalBarSwitch.Text = evalOn and "BOARD EVAL BAR: ON" or "BOARD EVAL BAR: OFF"
        panel.DockedEvalBarSwitch.BackgroundColor3 = evalOn and THEME.success or THEME.surface2
    end

    if panel:FindFirstChild("RemoteEngineSwitch") then
        local remoteOn = EngineCore.remoteEngineEnabled == true
        panel.RemoteEngineSwitch.Text = remoteOn and "REMOTE ENGINE: ON" or "REMOTE ENGINE: OFF"
        panel.RemoteEngineSwitch.BackgroundColor3 = remoteOn and THEME.success or THEME.surface2
    end

    MobileSupport.updateHeaderPills()
    if rs and type(rs.onLiveUiRefresh) == "function" then
        rs.onLiveUiRefresh()
    end
end

local function cycleReviewSource()
    local rs = EngineCore.ReviewSystem
    local order = rs.sourceOrder or { "Auto", "Stockfish", "Lichess", "Local" }
    local idx = table.find(order, rs.sourceMode) or 1
    rs.sourceMode = order[(idx % #order) + 1]
    rs.sfCooldownUntil = 0
    rs.liCooldownUntil = 0
    updateClaudeButtons()
    refreshReviewUi()
    setStatus("Review engine set to " .. rs.sourceDisplayLabel(rs.sourceMode) .. ".", THEME.accent2)
end

local function toggleLiveReview()
    local rs = EngineCore.ReviewSystem
    rs.liveEnabled = not rs.liveEnabled
    if not rs.liveEnabled then
        rs.clearLiveVisuals(false)
    else
        rs.renderCurrentLiveAnnotation(false)
    end
    updateClaudeButtons()
    refreshReviewUi()
    setStatus(rs.liveEnabled and "Live game review enabled." or "Live game review paused.", THEME.accent2)
end

do
    local ui = MobileSupport.reviewUi
    if ui then
        ui.startBtn.Activated:Connect(function()
            if EngineCore.ReviewSystem.reviewing then
                EngineCore.ReviewSystem.stopReview()
                setStatus("Game review stopped.", THEME.warning)
            else
                local started = EngineCore.ReviewSystem.startReview(selectedSide)
                if started then
                    setStatus("Reviewing game with " .. EngineCore.ReviewSystem.sourceDisplayLabel() .. "...", THEME.accent2)
                else
                    setStatus(EngineCore.ReviewSystem.progressText, THEME.warning)
                end
            end
        end)
        ui.srcBtn.Activated:Connect(cycleReviewSource)
        if ui.liveBtn then
            ui.liveBtn.Activated:Connect(toggleLiveReview)
        end
        ui.firstBtn.Activated:Connect(function() EngineCore.ReviewSystem.stepToPly(0) end)
        ui.prevBtn.Activated:Connect(function() EngineCore.ReviewSystem.stepToPly((EngineCore.ReviewSystem.viewPly or 0) - 1) end)
        ui.nextBtn.Activated:Connect(function() EngineCore.ReviewSystem.stepToPly((EngineCore.ReviewSystem.viewPly or 0) + 1) end)
        ui.lastBtn.Activated:Connect(function() EngineCore.ReviewSystem.stepToPly(#EngineCore.ReviewSystem.moves) end)
    end
end

MobileSupport.settingsPanel.FairPlaySwitch.Activated:Connect(function()
    local order = EngineCore.FairPlay.modeOrder
    local idx = table.find(order, EngineCore.FairPlay.mode) or 1
    idx = (idx % #order) + 1
    EngineCore.FairPlay.mode = order[idx]
    updateClaudeButtons()
    setStatus(
        EngineCore.FairPlay.mode == "Off"
            and "Fair Play disabled — maximum engine strength & instant timing."
            or ("Fair Play " .. EngineCore.FairPlay.mode .. " enabled (advisory-only pacing + variance)."),
        THEME.accent2
    )
end)

MobileSupport.settingsPanel.GambitAnyStyleSwitch.Activated:Connect(function()
    EngineCore.allowGambitsAnyStyle = not (EngineCore.allowGambitsAnyStyle ~= false)
    lastAnalyzedSignature = nil
    updateClaudeButtons()
    setStatus(
        EngineCore.allowGambitsAnyStyle
            and "Universal gambits ON — Normal and all 13 styles can play gambits."
            or "Universal gambits OFF — only aggressive styles prioritize gambit lines.",
        EngineCore.allowGambitsAnyStyle and THEME.success or THEME.warning
    )
end)

MobileSupport.settingsPanel.ReviewSourceSwitch.Activated:Connect(cycleReviewSource)
MobileSupport.settingsPanel.LiveReviewSwitch.Activated:Connect(toggleLiveReview)

MobileSupport.settingsPanel.DockedEvalBarSwitch.Activated:Connect(function()
    if EngineCore.DockedEvalBar then
        EngineCore.DockedEvalBar.enabled = not (EngineCore.DockedEvalBar.enabled ~= false)
        EngineCore.DockedEvalBar.syncGeometry()
        updateClaudeButtons()
        setStatus(
            EngineCore.DockedEvalBar.enabled and "Docked 2D Eval Bar enabled." or "Docked 2D Eval Bar hidden.",
            THEME.accent2
        )
    end
end)

MobileSupport.settingsPanel.FairPlayTestSwitch.Activated:Connect(function()
    local res = EngineCore.FairPlay.runSelfTest()
    setStatus(res.summary, res.passed and THEME.success or THEME.danger)
    print("[Claude 7 FairPlay Test]", res.summary)
end)

if MobileSupport.remoteUrlBox then
    MobileSupport.remoteUrlBox.FocusLost:Connect(function()
        EngineCore.remoteEngineUrl = EngineCore.normalizeRemoteUrl(MobileSupport.remoteUrlBox.Text)
        MobileSupport.remoteUrlBox.Text = EngineCore.remoteEngineUrl
        EngineCore.remoteCooldownUntil = 0
        if EngineCore.remoteEngineUrl ~= "" then
            setStatus("Remote URL saved: " .. EngineCore.remoteEngineUrl, THEME.accent2)
        end
    end)
end

MobileSupport.settingsPanel.RemoteEngineSwitch.Activated:Connect(function()
    if MobileSupport.remoteUrlBox then
        local typed = EngineCore.normalizeRemoteUrl(MobileSupport.remoteUrlBox.Text)
        if typed ~= "" then
            EngineCore.remoteEngineUrl = typed
        end
    end
    if not EngineCore.remoteEngineEnabled and EngineCore.remoteEngineUrl == "" then
        setStatus("Paste your server URL into the Remote URL box first.", THEME.warning)
        return
    end
    EngineCore.remoteEngineEnabled = not EngineCore.remoteEngineEnabled
    EngineCore.remoteCooldownUntil = 0
    updateClaudeButtons()
    setStatus(
        EngineCore.remoteEngineEnabled
            and ("Remote engine ON (" .. EngineCore.remoteEngineUrl .. ") — zero client search lag.")
            or "Remote engine OFF — using local Luau search.",
        EngineCore.remoteEngineEnabled and THEME.success or THEME.warning
    )
end)

MobileSupport.settingsPanel.RemoteTestSwitch.Activated:Connect(function()
    if MobileSupport.remoteUrlBox then
        EngineCore.remoteEngineUrl = EngineCore.normalizeRemoteUrl(MobileSupport.remoteUrlBox.Text)
        MobileSupport.remoteUrlBox.Text = EngineCore.remoteEngineUrl
    end
    setStatus("Testing remote engine (/health + /api/search)...", THEME.accent2)
    task.spawn(function()
        local ok, msg = EngineCore.testRemoteEngine(EngineCore.remoteEngineUrl)
        if ok and HUB.alive() then
            EngineCore.remoteEngineEnabled = true
            EngineCore.remoteCooldownUntil = 0
            updateClaudeButtons()
            setStatus(msg .. " — Remote ON", THEME.success)
        else
            setStatus(msg, THEME.danger)
        end
    end)
end)

local function redisplayCandidates()
    local list = EngineCore.fullCandidates or lastCandidates
    if lastBoard and lastTableData and list and #list > 0 then
        displayCandidates(lastBoard, lastTableData, list, lastSearchInfo)
    elseif lastTableData then
        EngineCore.refreshPremoveArrow()
    end
end

MobileSupport.settingsPanel.BestOnlySwitch.Activated:Connect(function()
    EngineCore.bestMoveOnly = not EngineCore.bestMoveOnly
    updateClaudeButtons()
    updateEffectButtons()
    redisplayCandidates()
    setStatus(EngineCore.bestMoveOnly and "Showing only the best move." or "Showing the top 3 moves.", THEME.accent2)
end)

MobileSupport.settingsPanel.PonderSwitch.Activated:Connect(function()
    EngineCore.ponderEnabled = not EngineCore.ponderEnabled
    if not EngineCore.ponderEnabled then
        EngineCore.premoveEnabled = false
        EngineCore.cancelPonder(true)
    end
    updateClaudeButtons()
    setStatus(
        EngineCore.ponderEnabled and "Pondering on: Claude keeps thinking on the opponent's turn."
            or "Pondering off (premove switched off too).",
        THEME.accent2
    )
end)

MobileSupport.settingsPanel.PremoveSwitch.Activated:Connect(function()
    EngineCore.premoveEnabled = not EngineCore.premoveEnabled
    local autoPondered = false
    if EngineCore.premoveEnabled then
        if not EngineCore.ponderEnabled then
            EngineCore.ponderEnabled = true
            EngineCore.ponderPositionKey = nil
            autoPondered = true
        end
    else
        EngineCore.clearPremove()
    end
    updateClaudeButtons()
    if EngineCore.premoveEnabled then
        setStatus(
            autoPondered
                and "Premove ON (Ponder auto-enabled): red dashed arrow shows the move to prepare."
                or "Premove ON: red dashed arrow shows the move to prepare.",
            THEME.accent2
        )
        local tData = EngineCore.premove.tableData or lastTableData or findNearestChessTable()
        if tData and aiEnabled and not EngineCore.spectateMode and not analyzing
            and BoardTracker.lastSnapshot and BoardTracker.confirmedTurn and BoardTracker.confirmedTurn ~= selectedSide then
            local b = readBoard(tData)
            if b then
                local pKey = EngineCore.positionKey(tData, b, BoardTracker.confirmedTurn)
                EngineCore.ponderPositionKey = nil
                EngineCore.onOpponentTurn(tData, b, pKey, selectedSide, engineMode)
            end
        end
    else
        setStatus("Premove OFF.", THEME.accent2)
    end
end)

MobileSupport.settingsPanel.NewGameSwitch.Activated:Connect(function()
    EngineCore.abortActiveAnalysis(true)
    EngineCore.cancelPonder(true)
    EngineCore.ponderPlans, EngineCore.ponderPlanOrder = {}, {}
    EngineCore.analysisPlanCache, EngineCore.analysisPlanOrder = {}, {}
    EngineCore.gameSeed = (EngineCore.gameSeed or 1) + 1
    lastAnalyzedSignature = nil
    if EngineCore.ReviewSystem then
        EngineCore.ReviewSystem.clearLiveVisuals(true)
    end
    if not Claude1.isRunning() then
        Claude1.clearHash()
    end
    setStatus("Claude 7 Beast Edition memory cleared for a new game.", THEME.accent2)
end)

MobileSupport.settingsPanel.CopyLogSwitch.Activated:Connect(function()
    local copied, lines = EngineCore.copyGameLog()
    if lines == 0 then
        setStatus("The game log is empty — analyze a position first.", THEME.warning)
    elseif copied then
        setStatus("Copied " .. lines .. " log lines. Paste them to get a move-by-move analysis.", THEME.success)
    else
        setStatus("Could not reach the clipboard on this device.", THEME.danger)
    end
end)

MobileSupport.settingsPanel.ClearLogSwitch.Activated:Connect(function()
    EngineCore.gameLog, EngineCore.gameLogCount = {}, 0
    setStatus("Game log cleared.", THEME.accent2)
end)

MobileSupport.settingsPanel.RankedArrowSwitch.Activated:Connect(function()
    EngineCore.multiArrowEnabled = not EngineCore.multiArrowEnabled
    updateEffectButtons()
    if lastCandidates[previewedCandidateIndex] and lastTableData then
        showMoveEffects(lastTableData, lastCandidates[previewedCandidateIndex].move)
        EngineCore.showRankedMoveArrows(lastTableData, lastCandidates)
    elseif EngineCore.premoveEnabled and EngineCore.ponderEnabled and EngineCore.premove.move and (EngineCore.premove.tableData or lastTableData) then
        hideBoardEffects()
        EngineCore.refreshPremoveArrow()
    else
        hideBoardEffects()
    end
    setStatus(
        EngineCore.multiArrowEnabled and "Color-coded top 3 arrows enabled." or "Color-coded top 3 arrows disabled.",
        EngineCore.multiArrowEnabled and THEME.success or THEME.muted
    )
end)

MobileSupport.moveRows[1].Activated:Connect(function() previewCandidate(1) end)
MobileSupport.moveRows[2].Activated:Connect(function() previewCandidate(2) end)
MobileSupport.moveRows[3].Activated:Connect(function() previewCandidate(3) end)

MobileSupport.highlightButton.Activated:Connect(function()
    highlightsEnabled = not highlightsEnabled
    updateEffectButtons()
    if lastCandidates[previewedCandidateIndex] and lastTableData then
        showMoveEffects(lastTableData, lastCandidates[previewedCandidateIndex].move)
        EngineCore.showRankedMoveArrows(lastTableData, lastCandidates)
    elseif EngineCore.premoveEnabled and EngineCore.ponderEnabled and EngineCore.premove.move and (EngineCore.premove.tableData or lastTableData) then
        hideBoardEffects()
        EngineCore.refreshPremoveArrow()
    else
        hideBoardEffects()
    end
end)

MobileSupport.arrowButton.Activated:Connect(function()
    arrowEnabled = not arrowEnabled
    updateEffectButtons()
    if lastCandidates[previewedCandidateIndex] and lastTableData then
        showMoveEffects(lastTableData, lastCandidates[previewedCandidateIndex].move)
        EngineCore.showRankedMoveArrows(lastTableData, lastCandidates)
    elseif EngineCore.premoveEnabled and EngineCore.ponderEnabled and EngineCore.premove.move and (EngineCore.premove.tableData or lastTableData) then
        hideBoardEffects()
        EngineCore.refreshPremoveArrow()
    else
        hideBoardEffects()
    end
end)

MobileSupport.resetPositionButton.Activated:Connect(function()
    resetWindowPosition()
    setStatus("Window position reset.", THEME.success)
end)

mainFrame.CopyLinkButton.Activated:Connect(function()
    if MobileSupport.tryCopyText("https://discord.gg/VPchXhCAvt") then
        mainFrame.CopyLinkButton.Text = "COPIED"
        setStatus("Discord link copied.", THEME.success)
        task.delay(1.1, function()
            if mainFrame.CopyLinkButton.Parent then
                mainFrame.CopyLinkButton.Text = "COPY LINK"
            end
        end)
        return
    end

    local copyBox = mainFrame:FindFirstChild("CopyLinkBox")
    if not copyBox then
        copyBox = Instance.new("TextBox")
        copyBox.Name = "CopyLinkBox"
        copyBox.Position = UDim2.new(1, -250, 0, MobileSupport.expandedFrameHeight - 48)
        copyBox.Size = UDim2.fromOffset(234, 35)
        copyBox.BackgroundColor3 = THEME.surface3
        copyBox.BorderSizePixel = 0
        copyBox.ClearTextOnFocus = false
        copyBox.MultiLine = false
        copyBox.Font = Enum.Font.GothamMedium
        copyBox.TextSize = 12
        copyBox.TextColor3 = THEME.text
        copyBox.TextXAlignment = Enum.TextXAlignment.Center
        copyBox.ZIndex = 7
        copyBox.Parent = mainFrame
        addCorner(copyBox, 10)
        addStroke(copyBox, THEME.accent2, 0.28, 1)

        copyBox.FocusLost:Connect(function()
            task.defer(function()
                if copyBox.Parent then
                    copyBox.Visible = false
                    mainFrame.CopyLinkButton.Visible = not collapsed
                    mainFrame.CopyLinkButton.Text = "COPY LINK"
                end
            end)
        end)
    end

    mainFrame.CopyLinkButton.Visible = false
    copyBox.Text = "https://discord.gg/VPchXhCAvt"
    copyBox.Visible = true
    setStatus(
        UserInputService.TouchEnabled
            and "Link selected — long-press it, then tap Copy."
            or "Link selected — press Ctrl+C to copy.",
        THEME.accent2
    )
    task.defer(function()
        if not copyBox.Parent or not copyBox.Visible then
            return
        end
        copyBox:CaptureFocus()
        copyBox.SelectionStart = 1
        copyBox.CursorPosition = #copyBox.Text + 1
    end)
end)

MobileSupport.minimizeButton.Activated:Connect(function() setCollapsed(not collapsed) end)
MobileSupport.closeButton.Activated:Connect(function() setMenuVisible(false) end)
MobileSupport.launcherButton.Activated:Connect(function() setMenuVisible(true) end)

HUB.trackConnection(UserInputService.InputBegan:Connect(function(input, processed)
    if processed or UserInputService:GetFocusedTextBox() then
        return
    end
    if input.KeyCode == Enum.KeyCode.H then
        setMenuVisible(not menuVisible)
    elseif input.KeyCode == Enum.KeyCode.G then
        startAnalysis()
    elseif activeTab == "Review" and menuVisible and EngineCore.ReviewSystem and #EngineCore.ReviewSystem.moves > 0 then
        if input.KeyCode == Enum.KeyCode.Left then
            EngineCore.ReviewSystem.stepToPly((EngineCore.ReviewSystem.viewPly or 0) - 1)
        elseif input.KeyCode == Enum.KeyCode.Right then
            EngineCore.ReviewSystem.stepToPly((EngineCore.ReviewSystem.viewPly or 0) + 1)
        elseif input.KeyCode == Enum.KeyCode.Home then
            EngineCore.ReviewSystem.stepToPly(0)
        elseif input.KeyCode == Enum.KeyCode.End then
            EngineCore.ReviewSystem.stepToPly(#EngineCore.ReviewSystem.moves)
        end
    end
end))

HUB.registerCleanup(function()
    EngineCore.analysisGeneration += 1
    EngineCore.cancelPonder(true)
    if EngineCore.ReviewSystem then
        EngineCore.ReviewSystem.stopReview()
        EngineCore.ReviewSystem.clearLiveVisuals(true)
    end
    if EngineCore.ReviewAnimator then
        EngineCore.ReviewAnimator.clearBoardVisuals()
        EngineCore.ReviewAnimator.clearLiveVisuals()
    end
    if EngineCore.DockedEvalBar then
        EngineCore.DockedEvalBar.destroy()
    end
    hideBoardEffects()
    if MobileSupport.responsiveViewportConnection then
        pcall(function() MobileSupport.responsiveViewportConnection:Disconnect() end)
        MobileSupport.responsiveViewportConnection = nil
    end
    local fx = EngineCore._fx
    if fx then
        for _, obj in ipairs({ fx.sourceHighlight, fx.destinationHighlight, fx.arrowStart, fx.arrowEnd }) do
            if obj then pcall(function() obj:Destroy() end) end
        end
    end
    for _, entry in pairs(EngineCore.rankedArrows) do
        if entry.start then pcall(function() entry.start:Destroy() end) end
        if entry.finish then pcall(function() entry.finish:Destroy() end) end
    end
    if EngineCore.ranked2DOverlay then
        pcall(function() EngineCore.ranked2DOverlay:Destroy() end)
        EngineCore.ranked2DOverlay = nil
    end
    if EngineCore.reviewOverlayGui then
        pcall(function() EngineCore.reviewOverlayGui:Destroy() end)
        EngineCore.reviewOverlayGui = nil
    end
    if EngineCore.liveReviewOverlayGui then
        pcall(function() EngineCore.liveReviewOverlayGui:Destroy() end)
        EngineCore.liveReviewOverlayGui = nil
    end
    if screenGui then
        pcall(function() screenGui:Destroy() end)
    end
end)

HUB.trackConnection(screenGui.Destroying:Connect(function()
    if type(GENV.__Claude5ChessClubShutdown) == "function" then
        GENV.__Claude5ChessClubShutdown()
    end
end))

task.spawn(function()
    while HUB.alive() and screenGui.Parent do
        task.wait(AUTO_SCAN_INTERVAL)

        MobileSupport.refreshDetectedSide(false)
        local boardBounds = EngineCore.get2DBoardGridBounds()
        if EngineCore.DockedEvalBar then
            EngineCore.DockedEvalBar.syncGeometry(boardBounds)
        end

        local geomSig = EngineCore.get2DBoardGeometrySignature(boardBounds)
        if geomSig ~= EngineCore.lastBoardGeomKey then
            EngineCore.lastBoardGeomKey = geomSig
            if EngineCore.ReviewSystem and EngineCore.ReviewSystem.active then
                EngineCore.ReviewSystem.syncBoardForCurrentPly()
            else
                if lastCandidates[previewedCandidateIndex] and lastTableData then
                    showMoveEffects(lastTableData, lastCandidates[previewedCandidateIndex].move)
                    EngineCore.showRankedMoveArrows(lastTableData, lastCandidates)
                elseif EngineCore.premove.move and lastTableData then
                    EngineCore.refreshPremoveArrow()
                end
                if EngineCore.ReviewSystem then
                    EngineCore.ReviewSystem.renderCurrentLiveAnnotation(false)
                end
            end
        end

        local watchActive = MobileSupport.suggestionWatchActive
            and not MobileSupport.suggestionResolved
            and not MobileSupport.staleSuggestionWarningShown
        local aiObserve = aiEnabled and (autoEnabled or analyzing or watchActive or EngineCore.ponderEnabled)
        local liveReviewObserve = EngineCore.ReviewSystem and EngineCore.ReviewSystem.liveEnabled == true
        local evalBarObserve = EngineCore.DockedEvalBar and EngineCore.DockedEvalBar.enabled == true

        if aiObserve or liveReviewObserve or evalBarObserve then
            local tableData = findNearestChessTable()
            local board, diagnostics
            if tableData then
                board, diagnostics = readBoard(tableData)
            else
                board, diagnostics = BoardTracker.read2DBoard()
            end

            if board and diagnostics and diagnostics.valid
                and diagnostics.mappedPieces > 0
                and hasBothKings(board) then
                local identityPrefix = tableData and EngineCore.getTableIdentity(tableData) or "2DBoard"
                local rawPositionKey = identityPrefix .. "|" .. BoardTracker.pieceHash(board)

                if rawPositionKey == EngineCore.pendingBoardPositionKey then
                    EngineCore.pendingBoardStableScans += 1
                else
                    local previousPending = EngineCore.pendingBoardPositionKey
                    EngineCore.pendingBoardPositionKey = rawPositionKey
                    EngineCore.pendingBoardStableScans = 1
                    lastAnalyzedSignature = nil

                    if previousPending and rawPositionKey ~= previousPending then
                        if EngineCore.activeAnalysisPositionKey then
                            EngineCore.abortActiveAnalysis(true)
                        else
                            hideBoardEffects()
                        end
                        EngineCore.committedVisualPositionKey = nil
                        EngineCore.committedVisualMoveKey = nil
                        lastCandidates = {}
                        lastSearchInfo = nil
                        local pendingPremove = EngineCore.premoveEnabled and EngineCore.premove.uci or nil
                        EngineCore.cancelPonder(true)
                        local clockHint = tableData and BoardTracker.sampleClockTurn(tableData) or nil
                        if pendingPremove and aiEnabled and clockHint ~= opposite(selectedSide) then
                            EngineCore.revalidatePremove(pendingPremove, board, selectedSide, function(text, color)
                                setStatus(text, color)
                            end)
                        end
                        MobileSupport.clearSuggestionWatch()
                        watchActive = false
                        if aiObserve then
                            setStatus("Board changed — validating the live GUI position...", THEME.warning)
                        end
                    end
                end

                local clockTurn = tableData and BoardTracker.sampleClockTurn(tableData) or nil
                if EngineCore.pendingBoardStableScans >= BoardTracker.getRequiredStableScans() then
                    BoardTracker.observeBoard(board, clockTurn, tableData and tableData.model or nil)

                    if EngineCore.ReviewSystem then
                        local liveSide = EngineCore.spectateMode and (BoardTracker.confirmedTurn or selectedSide) or selectedSide
                        EngineCore.ReviewSystem.onLiveSessionTick(BoardTracker.getSessionData(liveSide))
                    end

                    if aiObserve and tableData then
                        lastTableData = tableData
                        local observedTurn = BoardTracker.getSideToMove(selectedSide)
                        local positionKey = EngineCore.positionKey(tableData, board, observedTurn)

                        if EngineCore.lastObservedPositionKey and positionKey ~= EngineCore.lastObservedPositionKey then
                            EngineCore.lastObservedPositionKey = positionKey
                            lastAnalyzedSignature = nil
                        elseif not EngineCore.lastObservedPositionKey then
                            EngineCore.lastObservedPositionKey = positionKey
                        end

                        if watchActive and not analyzing then
                            MobileSupport.checkSuggestionBoardChange(board, tableData)
                        end

                        if not EngineCore.spectateMode
                            and EngineCore.ponderEnabled
                            and not analyzing
                            and BoardTracker.confirmedTurn
                            and BoardTracker.confirmedTurn ~= selectedSide then
                            EngineCore.onOpponentTurn(tableData, board, positionKey, selectedSide, engineMode)
                        elseif EngineCore.premove.move
                            and (EngineCore.spectateMode or not BoardTracker.confirmedTurn or BoardTracker.confirmedTurn == selectedSide) then
                            EngineCore.clearPremove()
                        end

                        if autoEnabled
                            and not analyzing
                            and (EngineCore.spectateMode or not BoardTracker.confirmedTurn or BoardTracker.confirmedTurn == selectedSide) then
                            local signature = positionKey
                                .. "|" .. engineMode
                                .. "|" .. EngineCore.enginePreference
                                .. "|" .. EngineCore.eloSkill
                            if signature ~= lastAnalyzedSignature then
                                startAnalysis()
                            end
                        end
                    end
                end
            end
        end
    end
end)

selectTab("Analyze")
updateSideButtons()
updateModeButtons()
updateEnginePreferenceButton()
updateEloSkillButton()
updateAutoButtons()
updateAIButton()
updateEffectButtons()
updateClaudeButtons()
if EngineCore.ReviewSystem and type(EngineCore.ReviewSystem.onLiveUiRefresh) == "function" then
    EngineCore.ReviewSystem.onLiveUiRefresh()
end
clearMoveRows()
setEvaluationBar(0)
setMenuVisible(true)

print(
    "[Claude 7 Beast Edition Chess Club] Initialized successfully —",
    "Engine:", Claude1.NAME .. " v" .. Claude1.VERSION,
    "| Mode:", engineMode,
    "| Style:", EngineCore.enginePreference,
    "| Elo Skill:", EngineCore.eloSkill,
    "| FairPlay:", EngineCore.FairPlay and EngineCore.FairPlay.mode or "Off",
    "| LiveReview:", EngineCore.ReviewSystem and tostring(EngineCore.ReviewSystem.liveEnabled ~= false) or "false",
    "| DockedEvalBar:", EngineCore.DockedEvalBar and tostring(EngineCore.DockedEvalBar.enabled ~= false) or "false",
    "| Gambits (Any Style):", tostring(EngineCore.allowGambitsAnyStyle ~= false),
    "| Hotkeys: H = menu, G = analyze, Left/Right = review"
)
