--[[
    OpenCommand - Core/Ranker.lua

    PURE Lua. Like Matcher, this file must not reference any WoW global. It
    takes a list of plain candidate tables and a query string, and returns them
    ordered. Nothing in here knows what a mount is.

    Candidate contract
    ------------------
    Providers (the WoW-facing half of the addon) hand us tables shaped like:

        {
            id       = "mount:1234",     -- stable, unique; the key usage is filed under
            title    = "Swift Flight",   -- the primary text, what the user is typing
            subtitle = "Mount",          -- source/category label, matchable at a discount
            keywords = { "flying" },     -- extra searchable words, matchable at a discount
            category = "mount",          -- for sigil filtering; not itself matched
            weight   = 0.5,              -- static priority, tie-break only (default 0.5)
            ...                          -- whatever payload the provider needs to act
        }

    `id` matters more than it looks. It's what usage is recorded against, so it
    must survive a reload and a patch: "mount:1234" is fine, "mount:7" (an index
    into a list that reorders) is not.

    What ordering means here
    ------------------------
    The one thing a command palette must never do is move the target after the
    user has learned where it is. Type four characters, hit Enter, get the thing
    you got yesterday. That makes it a keyboard shortcut rather than a search
    engine, and it's the entire value of the tool.

    So usage does NOT get added into the score. Scores are additive and additive
    scores drift: a mount summoned forty times would eventually outrank an exact
    title match, and the day it does, muscle memory breaks silently.

    Instead ranking is TIERED. Match quality is the primary key, and it is
    strictly ordered:

        exact  > prefix > word > fuzzy

    A fuzzy match can never overtake a prefix match no matter how often it's
    been used. Within a tier -- where the matches are genuinely comparable --
    frecency decides, and that's where "the mount you always summon" wins over
    the four hundred you don't.

    Below that the comparator keeps going all the way down to `id`, so the
    ordering is a total order. Two runs over the same data produce the same
    list, which is what makes the tests meaningful and stops rows shuffling
    under the cursor between keystrokes.
]]

local Matcher = _G and _G.OpenCommand and _G.OpenCommand.Matcher
if not Matcher then
    -- Standalone test harness path: Core/ is on package.path.
    Matcher = require("Matcher")
end

local Ranker = {}

-- ---------------------------------------------------------------------------
-- Tuning
-- ---------------------------------------------------------------------------

-- How much a match on a secondary field is worth relative to the title. A
-- keyword hit is real information ("flying" -> your flight-form macro) but it
-- is not what the row is called, so it scores lower AND drops a tier: a keyword
-- can pull a row into the list, never to the top of it over a title match.
Ranker.SUBTITLE_FACTOR = 0.75
Ranker.KEYWORD_FACTOR  = 0.70

-- Two scores closer than this are the same match as far as a human eye is
-- concerned; let usage break the tie instead of a third decimal place. Set it
-- to 0 and frecency would almost never get a say.
Ranker.SCORE_EPSILON = 0.02

-- Frecency: half the weight of a use is gone after this long.
Ranker.HALF_LIFE = 7 * 86400

-- Use count at which the count half of frecency reaches 0.5. Saturating rather
-- than linear, so a thing used 200 times doesn't become permanently unbeatable
-- by a thing used 20 times.
Ranker.COUNT_SATURATION = 4

Ranker.COUNT_SHARE   = 0.55   -- how much of frecency is "often"
Ranker.RECENCY_SHARE = 0.45   -- ...and how much is "lately"

Ranker.DEFAULT_WEIGHT = 0.5
Ranker.DEFAULT_LIMIT  = 12

-- How many ids we're willing to remember. Usage is persisted, and a palette
-- that indexes every item in your bags would otherwise grow SavedVariables
-- forever off the back of things you clicked once in 2024.
Ranker.MAX_USAGE_ENTRIES = 300

local TIER = { exact = 4, prefix = 3, word = 2, fuzzy = 1 }
Ranker.TIER = TIER

-- ---------------------------------------------------------------------------
-- Query parsing
--
-- A leading sigil scopes the search to one category. This is for the case where
-- you know what KIND of thing you want and the name is generic -- "@ raid"
-- finds the Raid Frames options page instead of forty raid-flagged items.
--
-- "/" is deliberately not stripped: slash commands are literally named "/cs",
-- so the character is part of the thing being matched as well as a scope hint.
-- ---------------------------------------------------------------------------
Ranker.SIGILS = {
    [">"] = "command",
    ["@"] = "setting",
    ["#"] = "item",
    ["!"] = "macro",
}

--- Split a raw input box string into a category filter and the text to match.
-- @return { text = string, category = string|nil }
function Ranker.parse(input)
    input = input or ""
    -- Trim.
    input = input:match("^%s*(.-)%s*$") or ""

    local first = input:sub(1, 1)
    local category = Ranker.SIGILS[first]
    if category then
        local rest = input:sub(2):match("^%s*(.-)%s*$") or ""
        return { text = rest, category = category }
    end
    if first == "/" then
        -- Scope to commands but keep the slash: it's part of every command name.
        return { text = input, category = "command" }
    end
    return { text = input, category = nil }
end

-- ---------------------------------------------------------------------------
-- Frecency
--
-- usage[id] = { count = number, last = timestamp }
-- ---------------------------------------------------------------------------

--- How strongly the user's history argues for this id, 0 (never) .. 1 (constantly).
function Ranker.frecency(entry, now)
    if not entry then return 0 end
    local count = entry.count or 0
    if count <= 0 then return 0 end

    local countScore = count / (count + Ranker.COUNT_SATURATION)

    local recencyScore = 0
    if entry.last and now then
        local age = now - entry.last
        if age < 0 then age = 0 end          -- clock skew is not "used in the future"
        recencyScore = 0.5 ^ (age / Ranker.HALF_LIFE)
    end

    local score = Ranker.COUNT_SHARE * countScore + Ranker.RECENCY_SHARE * recencyScore
    if score < 0 then return 0 end
    if score > 1 then return 1 end
    return score
end

--- Record that `id` was just used. Mutates and returns the usage table.
function Ranker.touch(usage, id, now)
    if not usage or not id then return usage end
    local entry = usage[id]
    if not entry then
        entry = { count = 0 }
        usage[id] = entry
    end
    entry.count = (entry.count or 0) + 1
    entry.last = now
    return usage
end

--- Drop the least useful entries once the table outgrows `max`.
-- Returns the number removed. Ties are broken by id so pruning is deterministic.
function Ranker.prune(usage, now, max)
    if not usage then return 0 end
    max = max or Ranker.MAX_USAGE_ENTRIES

    local ids = {}
    for id in pairs(usage) do ids[#ids + 1] = id end
    if #ids <= max then return 0 end

    local score = {}
    for _, id in ipairs(ids) do score[id] = Ranker.frecency(usage[id], now) end
    table.sort(ids, function(a, b)
        if score[a] ~= score[b] then return score[a] > score[b] end
        return a < b
    end)

    local removed = 0
    for i = max + 1, #ids do
        usage[ids[i]] = nil
        removed = removed + 1
    end
    return removed
end

-- ---------------------------------------------------------------------------
-- Scoring one candidate
-- ---------------------------------------------------------------------------

-- Demote a shape by one step: what a match on a secondary field is worth.
local DEMOTE = { exact = "prefix", prefix = "word", word = "fuzzy", fuzzy = "fuzzy" }

local function considerField(best, text, query, factor, demote, wantPositions, isTitle)
    if not text or text == "" then return best end
    local score, shape, positions = Matcher.match(text, query, wantPositions and isTitle)
    if not score then return best end

    score = score * factor
    if demote then shape = DEMOTE[shape] end
    local tier = TIER[shape] or TIER.fuzzy

    if not best or tier > best.tier or (tier == best.tier and score > best.score) then
        return {
            tier = tier,
            score = score,
            shape = shape,
            -- Highlights are only ever drawn on the title, so we only keep
            -- positions from there; a keyword hit shows as an unhighlighted row,
            -- which is honest -- the reason it matched isn't on screen.
            positions = isTitle and positions or nil,
        }
    end
    return best
end

--- Best match between a candidate and a query, across all of its fields.
-- @return { tier, score, shape, positions } or nil when nothing matched
function Ranker.scoreCandidate(candidate, query, wantPositions)
    if not candidate then return nil end
    if not query or query == "" then
        return { tier = 0, score = 0, shape = "none", positions = nil }
    end

    local best = nil
    best = considerField(best, candidate.title, query, 1, false, wantPositions, true)
    best = considerField(best, candidate.subtitle, query, Ranker.SUBTITLE_FACTOR, true, wantPositions, false)

    if candidate.keywords then
        for _, kw in ipairs(candidate.keywords) do
            best = considerField(best, kw, query, Ranker.KEYWORD_FACTOR, true, wantPositions, false)
        end
    end

    return best
end

-- ---------------------------------------------------------------------------
-- Ordering
-- ---------------------------------------------------------------------------

-- The full comparator, in priority order. Every step is a strict comparison and
-- the last one is on `id`, so this is a total order: no two distinct rows can
-- compare equal, and the sort result never depends on the input order.
local function makeComparator()
    return function(a, b)
        if a.tier ~= b.tier then return a.tier > b.tier end

        local ds = a.score - b.score
        if ds > Ranker.SCORE_EPSILON then return true end
        if ds < -Ranker.SCORE_EPSILON then return false end

        if math.abs(a.frecency - b.frecency) > 1e-9 then
            return a.frecency > b.frecency
        end

        if a.weight ~= b.weight then return a.weight > b.weight end

        -- Shorter is better: with everything else equal, "Cook" is more likely
        -- the thing you meant than "Cooking Fire (Rank 2)".
        local la, lb = #(a.candidate.title or ""), #(b.candidate.title or "")
        if la ~= lb then return la < lb end

        local ta = (a.candidate.title or ""):lower()
        local tb = (b.candidate.title or ""):lower()
        if ta ~= tb then return ta < tb end

        return tostring(a.candidate.id) < tostring(b.candidate.id)
    end
end

--- Rank candidates against a raw input string.
--
-- @param candidates list of candidate tables
-- @param input      the raw contents of the search box (sigils and all)
-- @param usage      id -> { count, last }, or nil
-- @param now        current timestamp, for recency
-- @param opts       {
--                     limit          = number (default DEFAULT_LIMIT, 0 = all),
--                     wantPositions  = bool,   -- compute highlight indices
--                     includeUnused  = bool,   -- on an empty query, list
--                                              -- everything instead of only
--                                              -- things you've used
--                   }
-- @return list of { candidate, score, tier, shape, frecency, positions },
--         best first, at most `limit` long
function Ranker.rank(candidates, input, usage, now, opts)
    opts = opts or {}
    usage = usage or {}

    local parsed = Ranker.parse(input)
    local query = parsed.text
    local emptyQuery = (query == "")

    local results = {}
    for _, candidate in ipairs(candidates or {}) do
        local ok = true
        if parsed.category and candidate.category ~= parsed.category then
            ok = false
        end

        if ok then
            local entry = usage[candidate.id]
            local frecency = Ranker.frecency(entry, now)

            -- An empty box is not a search, it's a history. Listing ten
            -- thousand bag items nobody asked for would bury the four things
            -- the user actually opens the palette to do.
            if emptyQuery and not opts.includeUnused and frecency <= 0 then
                ok = false
            end

            if ok then
                local m = Ranker.scoreCandidate(candidate, query, opts.wantPositions)
                if m then
                    results[#results + 1] = {
                        candidate = candidate,
                        score     = m.score,
                        tier      = m.tier,
                        shape     = m.shape,
                        positions = m.positions,
                        frecency  = frecency,
                        weight    = candidate.weight or Ranker.DEFAULT_WEIGHT,
                    }
                end
            end
        end
    end

    table.sort(results, makeComparator())

    local limit = opts.limit or Ranker.DEFAULT_LIMIT
    if limit and limit > 0 and #results > limit then
        for i = #results, limit + 1, -1 do results[i] = nil end
    end
    return results
end

-- Expose. In-game this hangs off the OpenCommand table; the standalone test
-- harness pulls the module straight out of the return value.
local OpenCommand = _G and _G.OpenCommand or {}
OpenCommand.Ranker = Ranker
if _G then _G.OpenCommand = OpenCommand end

return Ranker
