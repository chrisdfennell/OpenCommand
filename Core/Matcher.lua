--[[
    OpenCommand - Core/Matcher.lua

    PURE Lua. This file must not reference any WoW global (no C_*, no GetTime,
    no frames). It takes strings and returns numbers, so the thing the whole
    addon lives or dies by -- "did the right row land at the top?" -- is
    unit-testable outside the game.

    What this does
    --------------
    Scores how well a query matches one piece of text. The model is a
    subsequence match: every character of the query must appear in the text, in
    order, but not necessarily adjacently. "coin" matches "Coinsmith", "flfm"
    matches "Flight Form", "nmpl" matches "Nameplates".

    Not every subsequence match is equal, and the difference is the whole
    product. Two rules drive the scoring:

      1. WHERE a character lands matters more than how many landed. A character
         at the start of a word carries real information ("fm" -> "Flight
         Macro"); a character in the middle of one is mostly noise ("fm" ->
         "Buff Remover"). So each position in the text gets a bonus computed
         once from its neighbours, and matching there collects it.

      2. CONSECUTIVE characters are the strongest signal there is. A run of
         adjacent matches is someone typing the actual word, and it must beat
         any amount of scattered coincidence.

    Greedy left-to-right matching gets both rules wrong. Match "pl" against
    "Peddlefeet's Lovely Hearthstone": greedy grabs the P, then the first l it
    trips over -- the one buried in "Peddle" -- and scores it as noise. The
    reading a human would pick is P + the L that starts "Lovely". Finding that
    means considering alignments the greedy scan has already walked past, so
    this is a proper dynamic program over (query x text) that evaluates every
    alignment and returns the best one -- the same shape as fzy's algorithm,
    retuned for WoW's text (slash commands, CamelCase panel names, "Item Name
    (Rank 3)").

    Cost
    ----
    The DP is O(#query * #text). That is far too expensive to run over ten
    thousand candidates on every keystroke, so `score` first runs a linear
    subsequence test and bails on the ~95% of candidates that cannot match at
    all. Text longer than MAX_TEXT is truncated rather than scored in full --
    an item name past 96 characters is a suffix nobody types.

    Everything inside the DP works on BYTES, not on strings. The obvious way to
    read text[j] in Lua is `text:sub(j, j)`, and in a double loop that is a
    fresh one-character string per cell -- the dominant cost of the whole
    addon, ahead of the arithmetic it exists to perform. `s:byte(1, n)` gets
    the same information in one call, and comparing two numbers is free.
    Measured over a realistic candidate list this is worth ~2x.

    For the same reason the DP rows, the bonus table and the query's bytes are
    module-level scratch reused between calls rather than allocated per
    candidate. This is safe precisely because nothing here is reentrant: the
    matcher never calls out, never yields, and Lua gives us one thread.

    Score range
    -----------
    `score` returns 0..1, where 1.0 is "the query is the text" -- an exact hit.
    Normalizing here (rather than returning fzy's raw open-ended score) is what
    lets Ranker compare a match against a 6-character macro name with a match
    against a 40-character recipe name, and mix the result with usage data on a
    known scale.
]]

local Matcher = {}

-- ---------------------------------------------------------------------------
-- Tuning
--
-- All of these are in "one consecutive character" units: BONUS_CONSECUTIVE is
-- 1.0 by definition and everything else is expressed relative to it.
-- ---------------------------------------------------------------------------
Matcher.BONUS_START       = 1.20   -- first character of the text
Matcher.BONUS_WORD        = 1.00   -- first character of a word ("Flight |F|orm")
Matcher.BONUS_CAMEL       = 0.85   -- lower->upper transition ("Name|P|lates")
Matcher.BONUS_SEPARATOR   = 0.90   -- after / \ . _ - : ( [ , ' -- slash commands
Matcher.BONUS_CONSECUTIVE = 1.00   -- adjacent to the previous matched character
Matcher.BONUS_NONE        = 0.00   -- middle of a word: the character is noise

Matcher.GAP_LEADING  = -0.030      -- per character skipped before the first match
Matcher.GAP_INNER    = -0.060      -- per character skipped between matches
Matcher.GAP_TRAILING = -0.008      -- per character after the last match

Matcher.MAX_TEXT  = 96             -- characters of text considered
Matcher.MAX_QUERY = 32             -- characters of query considered

-- "Impossible", kept finite so that adding a bonus to it can't produce a NaN.
-- Anything at or below IMPOSSIBLE is treated as no-match; the gap keeps values
-- that drifted upward by a few bonus points from ever reading as real.
local NEG = -1e9
local IMPOSSIBLE = -1e6

-- Characters that end a word. Slash and backslash are in here because half of
-- what this addon searches is "/cs shop" and "Interface\Icons\...".
--
-- Kept as a character set because `shape` below works on strings, where a
-- one-character sub() per *matched* candidate is not worth optimizing away.
-- SEPARATOR_BYTE is the same set for the byte-level hot path.
local SEPARATORS = {
    [" "] = true, ["-"] = true, ["_"] = true, ["/"] = true, ["\\"] = true,
    ["."] = true, [":"] = true, [","] = true, ["("] = true, ["["] = true,
    ["'"] = true, ["|"] = true, ["+"] = true,
}

local byte = string.byte

local SEPARATOR_BYTE = {}
for character in pairs(SEPARATORS) do SEPARATOR_BYTE[byte(character)] = true end

local BYTE_A, BYTE_Z = byte("A"), byte("Z")
local BYTE_a, BYTE_z = byte("a"), byte("z")
local BYTE_0, BYTE_9 = byte("0"), byte("9")
local BYTE_SPACE     = byte(" ")

local function isUpper(c) return c >= "A" and c <= "Z" end
local function isLower(c) return c >= "a" and c <= "z" end

-- ---------------------------------------------------------------------------
-- Scratch
--
-- Reused between calls; see the header. `bonus` and the DP rows are filled
-- index by index over 1..n and only ever read over the same range, so a longer
-- previous call leaves nothing behind that a shorter one can see.
-- ---------------------------------------------------------------------------
local bonus = {}
local prevD, prevM = {}, {}
local currD, currM = {}, {}
local prevFrom, currFrom = {}, {}

-- The query is the same string for every candidate in a ranking pass, so its
-- lowercase form and its bytes are worth computing once. Lua interns short
-- strings, which makes the guard a pointer comparison.
local cachedQuery, cachedLowQuery, cachedQueryBytes

local function queryBytes(query)
    if query ~= cachedQuery then
        cachedQuery = query
        cachedLowQuery = query:lower()
        cachedQueryBytes = { cachedLowQuery:byte(1, #cachedLowQuery) }
    end
    return cachedLowQuery, cachedQueryBytes
end

-- ---------------------------------------------------------------------------
-- Position bonuses
--
-- Computed once per text from the character before each position, then reused
-- for every character of the query. This is the "where it landed" half of the
-- model and it never depends on the query, which is why it can be cached.
--
-- Reads the ORIGINAL case, not the lowercased copy: "NamePlates" only has a
-- camel boundary while it still has its capitals.
-- ---------------------------------------------------------------------------
local function positionBonuses(raw, n)
    local prev
    for i = 1, n do
        local c = raw[i]
        local b
        if i == 1 then
            b = Matcher.BONUS_START
        elseif SEPARATOR_BYTE[prev] then
            b = (prev == BYTE_SPACE) and Matcher.BONUS_WORD or Matcher.BONUS_SEPARATOR
        elseif c >= BYTE_A and c <= BYTE_Z and prev >= BYTE_a and prev <= BYTE_z then
            b = Matcher.BONUS_CAMEL
        elseif c >= BYTE_0 and c <= BYTE_9 and not (prev >= BYTE_0 and prev <= BYTE_9) then
            b = Matcher.BONUS_CAMEL      -- "Rank |3|", "Bag |4|"
        else
            b = Matcher.BONUS_NONE
        end
        bonus[i] = b
        prev = c
    end
    return bonus
end

--- Cheap rejection test: are all of `query`'s characters present in `text`, in
--- order? Both arguments must already be lowercase. Linear in #text.
-- This is the gate that makes scoring a large candidate list affordable.
function Matcher.isSubsequence(text, query)
    local qn = #query
    if qn == 0 then return true end
    local tn = #text
    if qn > tn then return false end
    local qi = 1
    local want = byte(query, 1)
    for i = 1, tn do
        if byte(text, i) == want then
            qi = qi + 1
            if qi > qn then return true end
            want = byte(query, qi)
        end
    end
    return false
end

-- The best score any query of this length could possibly achieve: land the
-- first character at the start of the text and every other one immediately
-- after it, with no trailing text. Dividing by this is what puts the result on
-- a 0..1 scale that is comparable across candidates of different lengths.
local function idealScore(qn)
    return Matcher.BONUS_START + (qn - 1) * Matcher.BONUS_CONSECUTIVE
end

-- ---------------------------------------------------------------------------
-- The dynamic program
--
--   D[i][j] = best score of a match in which query[i] is matched AT text[j]
--   M[i][j] = best score of matching query[1..i] anywhere within text[1..j]
--
-- D is the one that knows about adjacency: extending a match that ended at
-- j-1 collects BONUS_CONSECUTIVE, while starting a fresh run at j collects
-- only that position's own bonus. M carries the "or skip this character"
-- branch and therefore the inner gap penalties.
--
-- Only two rows of each are live at once, so the scoring path allocates four
-- arrays regardless of query length. The traceback path (used only for rows
-- actually drawn on screen) additionally keeps one small table per query
-- character so highlight positions can be recovered.
-- ---------------------------------------------------------------------------
local function computeRows(lowText, lowQuery, tn, qn, trace)
    -- Pulled into locals: these are read once per DP cell, and a table lookup
    -- through the module every time is measurable at this loop count.
    local GAP_LEADING = Matcher.GAP_LEADING
    local GAP_INNER   = Matcher.GAP_INNER
    local CONSECUTIVE = Matcher.BONUS_CONSECUTIVE

    -- Row 0: nothing of the query matched yet, so every text character consumed
    -- is a leading gap.
    for j = 1, tn do
        prevD[j] = NEG
        prevM[j] = j * GAP_LEADING
        prevFrom[j] = 0
    end

    for i = 1, qn do
        local qc = lowQuery[i]
        local rowChoice = trace and {} or nil

        for j = 1, tn do
            local d = NEG
            if lowText[j] == qc then
                if i == 1 then
                    -- The first query character has no run to extend; reaching
                    -- text[j] costs (j-1) leading gaps.
                    d = (j - 1) * GAP_LEADING + bonus[j]
                    if rowChoice then rowChoice[j] = "fresh" end
                elseif j > 1 then
                    local m, dd = prevM[j - 1], prevD[j - 1]
                    local fresh  = (m > IMPOSSIBLE) and (m + bonus[j]) or NEG
                    local extend = (dd > IMPOSSIBLE) and (dd + CONSECUTIVE) or NEG
                    if extend >= fresh then
                        d = extend
                        if rowChoice then rowChoice[j] = "extend" end
                    else
                        d = fresh
                        if rowChoice then rowChoice[j] = "fresh" end
                    end
                end
                -- i > 1 and j == 1 stays NEG: a later query character cannot
                -- match at the first text character.
            end
            currD[j] = d

            -- M: either query[i] matched here, or we skip text[j] and pay an
            -- inner gap. Trailing gaps are charged once, after the last row.
            local previous = (j > 1) and currM[j - 1] or NEG
            local skip = (previous > IMPOSSIBLE) and (previous + GAP_INNER) or NEG
            if d >= skip then
                currM[j] = d
                currFrom[j] = j
            else
                currM[j] = skip
                currFrom[j] = currFrom[j - 1]
            end
        end

        if trace then
            trace.choice[i] = rowChoice
            local snapshot = {}
            for j = 1, tn do snapshot[j] = currFrom[j] end
            trace.from[i] = snapshot
        end

        prevD, currD = currD, prevD
        prevM, currM = currM, prevM
        prevFrom, currFrom = currFrom, prevFrom
    end

    -- prevD now holds row qn.
    return prevD
end

-- Where the query as a whole ends: the position that maximizes "this is the
-- last matched character, everything after it is trailing text". Doing the
-- trailing charge here rather than folding it into M is what keeps a long
-- suffix ("Hearthstone (Toy)") from costing as much as a gap in the middle of
-- the word the user actually typed.
local function bestEnd(D, tn)
    local best, bestJ = NEG, nil
    for j = 1, tn do
        if D[j] > IMPOSSIBLE then
            local total = D[j] + (tn - j) * Matcher.GAP_TRAILING
            if bestJ == nil or total > best then
                best, bestJ = total, j
            end
        end
    end
    return best, bestJ
end

-- Walk the DP backwards to recover which text indices the query landed on.
-- Only called for the handful of rows actually drawn on screen.
local function tracePositions(trace, qn, endJ)
    local positions = {}
    local j = endJ
    for i = qn, 1, -1 do
        positions[i] = j
        if i > 1 then
            local choice = trace.choice[i] and trace.choice[i][j]
            if choice == "extend" then
                j = j - 1                                  -- previous char was adjacent
            else
                j = trace.from[i - 1][j - 1] or (j - 1)    -- ...or wherever M's best was
            end
            if j < 1 then j = 1 end
        end
    end
    return positions
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

--- Score a single-token query (no whitespace) against one piece of text.
-- @param text  the candidate text (any case)
-- @param query the typed token (any case)
-- @param wantPositions if true, also return the matched indices for highlighting
-- @return score in 0..1, or nil when the query is not a subsequence of text.
--         An empty query scores 0 -- a match, but a worthless one, so callers
--         showing everything on an empty box fall back to usage order.
-- @return positions: list of 1-based text indices, or nil when not requested
-- @return lastIndex: index of the final matched character (always returned, so
--         callers can reason about ordering without paying for a traceback)
function Matcher.scoreToken(text, query, wantPositions)
    if not text or not query then return nil end
    if query == "" then return 0, wantPositions and {} or nil, 0 end
    if text == "" then return nil end

    if #text > Matcher.MAX_TEXT then text = text:sub(1, Matcher.MAX_TEXT) end
    if #query > Matcher.MAX_QUERY then query = query:sub(1, Matcher.MAX_QUERY) end

    local lowQuery, queryB = queryBytes(query)
    local lowText = text:lower()
    local tn, qn = #lowText, #lowQuery
    if qn > tn then return nil end

    -- The rejection gate stays on strings, deliberately. It is the path ~95% of
    -- candidates take, and the string form walks the text without allocating
    -- anything at all; unpacking into byte arrays first would mean paying for
    -- two tables per candidate to reject most of them.
    if not Matcher.isSubsequence(lowText, lowQuery) then return nil end

    -- Whole-string equality is worth short-circuiting: it is both the most
    -- common case (people type short exact names) and the one where an
    -- approximate answer would be most embarrassing.
    if lowText == lowQuery then
        local p
        if wantPositions then
            p = {}
            for i = 1, qn do p[i] = i end
        end
        return 1, p, qn
    end

    -- Survivors get unpacked: one call each, rather than a sub() per cell of
    -- the DP below. `rawB` keeps the original case, because the position
    -- bonuses are computed from it.
    local rawB = { text:byte(1, tn) }
    local lowB = { lowText:byte(1, tn) }

    positionBonuses(rawB, tn)
    local trace = wantPositions and { choice = {}, from = {} } or nil
    local D = computeRows(lowB, queryB, tn, qn, trace)

    local raw, endJ = bestEnd(D, tn)
    if not endJ then return nil end   -- unreachable given isSubsequence, but cheap

    local norm = raw / idealScore(qn)
    if norm < 0 then norm = 0 end
    if norm > 1 then norm = 1 end

    if wantPositions then
        return norm, tracePositions(trace, qn, endJ), endJ
    end
    return norm, nil, endJ
end

--- Split a query into whitespace-separated tokens.
-- Public because Ranker parses queries too, and both sides must agree on what
-- a token is.
function Matcher.tokenize(query)
    local tokens = {}
    if not query then return tokens end
    for word in query:gmatch("%S+") do
        tokens[#tokens + 1] = word
    end
    return tokens
end

--- Score a possibly multi-word query against one piece of text.
--
-- Every token must match, but tokens are matched INDEPENDENTLY and in any
-- order: "nameplate names" finds "Names > Nameplates". Requiring the typed
-- order would be the wrong trade -- people remember the words in a panel
-- title, not their sequence.
--
-- The result is the mean of the token scores, so one weak token drags the row
-- down rather than a strong one carrying it. Tokens that do land in the typed
-- order get a small nudge, enough to break ties in favour of the reading the
-- user probably meant and never enough to outrank a genuinely better match.
--
-- @return score 0..1 or nil, positions (when requested), lastIndex
function Matcher.score(text, query, wantPositions)
    if not text or not query then return nil end

    local tokens = Matcher.tokenize(query)
    if #tokens == 0 then return 0, wantPositions and {} or nil, 0 end
    if #tokens == 1 then return Matcher.scoreToken(text, tokens[1], wantPositions) end

    local total, inOrder = 0, true
    local prevEnd, maxEnd = 0, 0
    local seen = wantPositions and {} or nil

    for _, token in ipairs(tokens) do
        local s, pos, last = Matcher.scoreToken(text, token, wantPositions)
        if not s then return nil end
        total = total + s

        last = last or 0
        if last <= prevEnd then inOrder = false end
        prevEnd = last
        if last > maxEnd then maxEnd = last end

        if seen and pos then
            for _, p in ipairs(pos) do seen[p] = true end
        end
    end

    local score = total / #tokens
    if inOrder then
        score = score + (1 - score) * 0.15
    end
    if score > 1 then score = 1 end

    if seen then
        local positions = {}
        for i = 1, #text do
            if seen[i] then positions[#positions + 1] = i end
        end
        return score, positions, maxEnd
    end
    return score, nil, maxEnd
end

-- ---------------------------------------------------------------------------
-- Match shape
--
-- The score alone can't answer "is this an exact hit or a lucky scatter?", and
-- Ranker needs that distinction to keep the top row predictable. These are the
-- structural facts about a match, independent of its score.
-- ---------------------------------------------------------------------------

--- Does every character of `query` land on a word boundary in `text`?
-- This is the acronym test: "cs" over "Coin Smith", "gf" over "Group Finder".
local function isAcronym(text, query)
    local qn = #query
    if qn == 0 then return false end
    local lowText, lowQuery = text:lower(), query:lower()
    local qi = 1
    for i = 1, #lowText do
        local prev = (i > 1) and text:sub(i - 1, i - 1) or nil
        local atBoundary = (i == 1) or SEPARATORS[prev]
            or (isUpper(text:sub(i, i)) and isLower(prev))
        if atBoundary and lowText:sub(i, i) == lowQuery:sub(qi, qi) then
            qi = qi + 1
            if qi > qn then return true end
        end
    end
    return false
end

local SHAPE_RANK = { exact = 4, prefix = 3, word = 2, fuzzy = 1 }
local SHAPE_NAME = { "fuzzy", "word", "prefix", "exact" }

--- Classify how `query` matches `text`, ignoring score.
-- @return one of "exact", "prefix", "word", "fuzzy", or nil for no match.
--
--   exact  - the text IS the query
--   prefix - the text starts with the query, contiguously
--   word   - the query appears contiguously at the start of some word, or every
--            character lands on a word start (an acronym)
--   fuzzy  - a subsequence match with no structure to speak of
--
-- Multi-token queries are classified by their weakest token: "name plate" over
-- "Nameplates" is only as good as its worst piece.
function Matcher.shape(text, query)
    if not text or not query then return nil end
    local tokens = Matcher.tokenize(query)
    if #tokens == 0 then return nil end

    local lowText = text:lower()
    local worst = SHAPE_RANK.exact

    for _, token in ipairs(tokens) do
        local q = token:lower()
        local rank
        if lowText == q then
            rank = SHAPE_RANK.exact
        elseif lowText:sub(1, #q) == q then
            rank = SHAPE_RANK.prefix
        else
            -- A contiguous run starting at a word boundary.
            local atWord = false
            local from = 1
            while true do
                local s = lowText:find(q, from, true)
                if not s then break end
                local prev = (s > 1) and text:sub(s - 1, s - 1) or nil
                if prev == nil or SEPARATORS[prev]
                    or (isUpper(text:sub(s, s)) and isLower(prev)) then
                    atWord = true
                    break
                end
                from = s + 1
            end
            if atWord or isAcronym(text, q) then
                rank = SHAPE_RANK.word
            elseif Matcher.isSubsequence(lowText, q) then
                rank = SHAPE_RANK.fuzzy
            else
                return nil
            end
        end
        if rank < worst then worst = rank end
    end

    return SHAPE_NAME[worst]
end

--- Score and classify in one pass, which is what Ranker actually wants.
-- @return score (0..1) or nil, shape string, positions (when requested)
function Matcher.match(text, query, wantPositions)
    local score, positions = Matcher.score(text, query, wantPositions)
    if not score then return nil end
    return score, Matcher.shape(text, query) or "fuzzy", positions
end

-- Expose. In-game this hangs off the OpenCommand table; the standalone test
-- harness pulls the module straight out of the return value.
local OpenCommand = _G and _G.OpenCommand or {}
OpenCommand.Matcher = Matcher
if _G then _G.OpenCommand = OpenCommand end

return Matcher
