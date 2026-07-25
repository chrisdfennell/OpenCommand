--[[
    OpenCommand - Dev/InGameTests.lua

    The self-test suite for the two pure modules, run inside WoW:

        /oc test            -- run everything, report failures and a summary
        /oc test -v         -- also print every passing assertion
        /oc test matcher    -- one suite only
        /oc test ranker

    Why this lives in-game rather than in a Tests/ folder
    ----------------------------------------------------
    Because the game is the runtime that counts. WoW runs Lua 5.1, and it is the
    only place that can tell you the addon actually loaded and the ranking still
    behaves. An assertion that only ever runs somewhere else reads as coverage
    without being it.

    These same assertions do run outside the game -- tools/harness.lua drives
    them from any Lua interpreter, and CI runs them on 5.1 and 5.4 for every
    push. That's the fast loop, not the authority. Matcher and Ranker are pure
    (no WoW globals), which is what makes both possible; nothing here needs a
    fixture beyond a table of made-up candidates.

    Keep this the ONLY copy of these assertions. Two copies drift, and the copy
    that drifts is always the one you weren't looking at.

    Most assertions here are RELATIONAL -- "this match must beat that one" --
    rather than exact numbers. The tuning constants in Matcher and Ranker are
    meant to be adjustable; what must never change is the ordering they produce.
    A test that pinned 0.8254 would fail the next time someone nudges BONUS_WORD
    and would tell us nothing about whether the palette got worse.

    This file is dev tooling. Strip it (and its .toc line) before public release.
]]

local addonName, ns = ...
local OpenCommand = _G.OpenCommand
if not OpenCommand then return end

-- ---------------------------------------------------------------------------
-- Output
--
-- Chat is the only console we have, and it is a scarce resource: a full run is
-- ~120 assertions and nobody wants that pasted over their combat log. So the
-- default is quiet -- failures and a summary -- and -v opts into the firehose.
-- ---------------------------------------------------------------------------
local GREEN  = "|cff00ff00"
local RED    = "|cffff5555"
local YELLOW = "|cffffcc00"
local GREY   = "|cff888888"
local STOP   = "|r"

local function emit(msg)
    DEFAULT_CHAT_FRAME:AddMessage(msg)
end

-- ---------------------------------------------------------------------------
-- Tiny test framework
-- ---------------------------------------------------------------------------
local Run = {}
Run.__index = Run

local function newRun(verbose)
    return setmetatable({
        passed = 0, failed = 0, verbose = verbose,
        group = nil, groupShown = false,
    }, Run)
end

--- Start a labelled block. In quiet mode the header is withheld until
--- something in the block actually fails, so a clean run stays silent.
function Run:Group(name)
    self.group = name
    self.groupShown = false
    if self.verbose then
        emit(("  %s%s%s"):format(YELLOW, name, STOP))
        self.groupShown = true
    end
end

function Run:Check(name, ok, detail)
    if ok then
        self.passed = self.passed + 1
        if self.verbose then
            emit(("    %sok%s   %s"):format(GREEN, STOP, name))
        end
    else
        self.failed = self.failed + 1
        if not self.groupShown then
            emit(("  %s%s%s"):format(YELLOW, self.group or "?", STOP))
            self.groupShown = true
        end
        emit(("    %sFAIL%s %s%s"):format(RED, STOP, name,
            detail and ("  %s->  %s%s"):format(GREY, detail, STOP) or ""))
    end
end

function Run:Eq(name, got, want)
    self:Check(name, got == want, ("got %s, want %s"):format(tostring(got), tostring(want)))
end

function Run:Near(name, got, want)
    self:Check(name, got and math.abs(got - want) <= 1e-6,
        ("got %s, want ~%s"):format(tostring(got), tostring(want)))
end

--- `a` must be strictly greater. The workhorse: nearly every ranking property
--- worth having is an inequality between two candidate scores.
function Run:Beats(name, a, b)
    self:Check(name, a ~= nil and b ~= nil and a > b,
        ("%s is not > %s"):format(tostring(a), tostring(b)))
end

-- ---------------------------------------------------------------------------
-- Matcher
-- ---------------------------------------------------------------------------
local function testMatcher(t)
    local M = OpenCommand.Matcher

    -- Only the first return value; the second is the positions table.
    local function score(text, query)
        return (M.score(text, query))
    end

    t:Group("isSubsequence")
    t:Eq("empty query matches anything", M.isSubsequence("coinsmith", ""), true)
    t:Eq("prefix is a subsequence", M.isSubsequence("coinsmith", "coin"), true)
    t:Eq("scattered is a subsequence", M.isSubsequence("coinsmith", "cst"), true)
    t:Eq("order matters", M.isSubsequence("coinsmith", "tsc"), false)
    t:Eq("missing character fails", M.isSubsequence("coinsmith", "coinz"), false)
    t:Eq("longer than text fails", M.isSubsequence("cs", "coinsmith"), false)

    t:Group("score basics")
    t:Eq("no match returns nil", score("Coinsmith", "zzz"), nil)
    t:Eq("query longer than text returns nil", score("cs", "coinsmith"), nil)
    t:Eq("empty query scores zero", score("Coinsmith", ""), 0)
    t:Near("exact match scores one", score("Coinsmith", "Coinsmith"), 1)
    t:Near("exact match is case-insensitive", score("Coinsmith", "coinsmith"), 1)
    do
        local s = score("Coinsmith", "coin")
        t:Check("a prefix match scores highly", s and s > 0.9, tostring(s))

        -- Nothing may exceed the normalized ceiling, or Ranker's epsilon
        -- comparisons stop meaning anything.
        for _, case in ipairs({ { "Coinsmith", "c" }, { "/cs", "/cs" }, { "Flight Form", "ff" } }) do
            local value = score(case[1], case[2])
            t:Check(("score stays within 0..1 (%s / %s)"):format(case[1], case[2]),
                value and value >= 0 and value <= 1, tostring(value))
        end
    end

    t:Group("where the match lands")
    -- Rule 1: position carries the information.
    t:Beats("start of string beats mid-word",
        score("Coinsmith", "coin"), score("Bitcoin", "coin"))
    t:Beats("start of a word beats mid-word",
        score("Flight Form", "ff"), score("Buff Remover", "ff"))
    t:Beats("CamelCase boundary beats mid-word",
        score("NamePlates", "np"), score("Manipulate", "np"))
    t:Beats("a separator starts a word too",
        score("/cs shop", "cs"), score("Discs", "cs"))
    -- Rule 2: adjacency beats scatter.
    t:Beats("consecutive beats scattered",
        score("Coin", "coin"), score("Cavernous Odd Iron Nugget", "coin"))
    do
        -- The case greedy matching gets wrong: the later, better-placed L wins.
        local _, positions = M.score("Peddlefeet's Lovely Hearthstone", "pl", true)
        t:Eq("prefers the word-start L over the earlier one", positions[2], 14)
    end

    t:Group("shorter is better")
    -- Same match, more trailing text: the shorter candidate must win, or every
    -- search would surface the most verbose row in the game.
    t:Beats("trailing text costs something",
        score("Cooking", "cook"), score("Cooking Fire (Rank 3)", "cook"))
    do
        -- ...but only a little. A long name must still be reachable.
        local long = score("Cooking Fire (Rank 3)", "cook")
        t:Check("a long name is still a strong match", long and long > 0.8, tostring(long))
    end

    t:Group("positions")
    do
        local s, positions = M.score("Coinsmith", "coin", true)
        t:Check("returns a score with positions", s ~= nil)
        t:Eq("one position per query character", #positions, 4)
        t:Eq("first position", positions[1], 1)
        t:Eq("last position", positions[4], 4)

        local _, acro = M.score("Group Finder", "gf", true)
        t:Eq("acronym highlights the G", acro[1], 1)
        t:Eq("acronym highlights the F", acro[2], 7)

        local _, exact = M.score("Coinsmith", "Coinsmith", true)
        t:Eq("exact match highlights everything", #exact, 9)
    end

    t:Group("tokenize")
    t:Eq("empty string has no tokens", #M.tokenize(""), 0)
    t:Eq("nil has no tokens", #M.tokenize(nil), 0)
    t:Eq("one word", #M.tokenize("nameplate"), 1)
    t:Eq("two words", #M.tokenize("  name   plate  "), 2)
    t:Eq("tokens are trimmed", M.tokenize("  name   plate  ")[1], "name")

    t:Group("multi-word queries")
    -- Every token has to land somewhere.
    t:Eq("all tokens must match", score("Nameplates", "nameplate zzz"), nil)
    t:Check("both tokens matching scores", score("Names and Nameplates", "names plates") ~= nil)
    -- Order is not required: people remember the words, not the sequence.
    t:Check("out of order still matches", score("Names > Nameplates", "nameplate names") ~= nil)
    -- ...but the typed order is a tiebreak in its favour.
    t:Beats("in-order beats out-of-order",
        score("Alpha Bravo", "alpha bravo"), score("Alpha Bravo", "bravo alpha"))
    -- A weak token drags the row down rather than a strong one carrying it.
    t:Beats("a weak token costs the whole row",
        score("Combat Text", "combat text"), score("Combat Text", "combat tx"))

    t:Group("extending a query only narrows")
    do
        -- The property the palette's incremental search rests on: if a query
        -- doesn't match a text, no query beginning with it can either. UI's
        -- narrowing skips straight past every row that failed a moment ago, so
        -- a single counterexample anywhere would make rows vanish that should
        -- have been found.
        --
        -- Checked in bulk and reported as one assertion, because what matters
        -- isn't any particular pair -- it's that there is no counterexample.
        local texts = { "Coinsmith", "Flight Form", "Nameplates", "/cs shop",
                        "Cooking Fire (Rank 3)", "Peddlefeet's Lovely Hearthstone" }
        local chains = { { "c", "co", "coi", "coin" },
                         { "f", "fl", "fli", "flight" },
                         { "n", "na", "nam", "name plate" } }

        local counterexample = nil
        for _, text in ipairs(texts) do
            for _, chain in ipairs(chains) do
                for i = 2, #chain do
                    if score(text, chain[i - 1]) == nil and score(text, chain[i]) ~= nil then
                        counterexample = counterexample or
                            ("%s: '%s' missed but '%s' matched"):format(text, chain[i - 1], chain[i])
                    end
                end
            end
        end
        t:Check("no extension of a failed query matches", counterexample == nil, counterexample)
    end

    t:Group("shape")
    t:Eq("identical text is exact", M.shape("Coinsmith", "coinsmith"), "exact")
    t:Eq("leading match is a prefix", M.shape("Coinsmith", "coin"), "prefix")
    t:Eq("word start is a word match", M.shape("Group Finder", "finder"), "word")
    t:Eq("initials are a word match", M.shape("Group Finder", "gf"), "word")
    t:Eq("CamelCase initials are a word match", M.shape("NamePlates", "np"), "word")
    t:Eq("mid-word substring is only fuzzy", M.shape("Bitcoin", "coin"), "fuzzy")
    t:Eq("scattered is fuzzy", M.shape("Nameplates", "np"), "fuzzy")
    t:Eq("no match has no shape", M.shape("Coinsmith", "zzz"), nil)
    t:Eq("empty query has no shape", M.shape("Coinsmith", ""), nil)
    -- Multi-token shape is the WEAKEST token, so one lucky exact word can't
    -- promote a row that only half matches.
    t:Eq("multi-token takes the worst token", M.shape("Combat Text", "combat txt"), "fuzzy")
    t:Eq("both tokens at word starts", M.shape("Combat Text", "combat text"), "word")

    t:Group("match")
    do
        local s, shape, positions = M.match("Coinsmith", "coin", true)
        t:Check("match returns a score", s ~= nil)
        t:Eq("match returns the shape", shape, "prefix")
        t:Eq("match returns positions", #positions, 4)
        t:Eq("no match returns nil", M.match("Coinsmith", "zzz"), nil)
    end
end

-- ---------------------------------------------------------------------------
-- Ranker
-- ---------------------------------------------------------------------------

-- A fixed clock, not time(). Recency is half the frecency model, so a run whose
-- results depended on when you typed /oc test would be no test at all.
local NOW = 1000000
local DAY = 86400

local function testRanker(t)
    local R = OpenCommand.Ranker

    --- The ids of a ranked result list, in order -- what nearly every assertion
    --- here is really about.
    local function ids(results)
        local out = {}
        for i, result in ipairs(results) do out[i] = result.candidate.id end
        return table.concat(out, ",")
    end

    t:Group("parse")
    do
        local p = R.parse("")
        t:Eq("empty input has no text", p.text, "")
        t:Eq("empty input has no category", p.category, nil)

        p = R.parse("  coin  ")
        t:Eq("input is trimmed", p.text, "coin")

        p = R.parse(">reload")
        t:Eq("angle sigil scopes to commands", p.category, "command")
        t:Eq("sigil is stripped", p.text, "reload")

        p = R.parse("> reload")
        t:Eq("space after the sigil is fine", p.text, "reload")

        p = R.parse("@nameplate")
        t:Eq("at sigil scopes to settings", p.category, "setting")

        p = R.parse("#flask")
        t:Eq("hash sigil scopes to items", p.category, "item")

        -- A slash scopes to commands but stays in the text: every command is
        -- literally named "/something".
        p = R.parse("/cs")
        t:Eq("slash scopes to commands", p.category, "command")
        t:Eq("slash is kept in the text", p.text, "/cs")
    end

    t:Group("frecency")
    do
        t:Eq("no entry scores zero", R.frecency(nil, NOW), 0)
        t:Eq("never used scores zero", R.frecency({ count = 0 }, NOW), 0)

        -- count = COUNT_SATURATION puts the count half at exactly 0.5.
        t:Near("fresh, moderately used", R.frecency({ count = 4, last = NOW }, NOW), 0.725)
        t:Near("same use count, one half-life old",
            R.frecency({ count = 4, last = NOW - R.HALF_LIFE }, NOW), 0.5)

        -- More uses is always better; more recent is always better.
        t:Check("more uses ranks higher",
            R.frecency({ count = 10, last = NOW }, NOW) > R.frecency({ count = 2, last = NOW }, NOW))
        t:Check("more recent ranks higher",
            R.frecency({ count = 4, last = NOW }, NOW)
            > R.frecency({ count = 4, last = NOW - 30 * DAY }, NOW))

        -- Saturating, not linear: each extra use is worth less than the last, so
        -- a row used 500 times can't become permanently unbeatable.
        local early = R.frecency({ count = 2, last = NOW }, NOW) - R.frecency({ count = 1, last = NOW }, NOW)
        local late  = R.frecency({ count = 100, last = NOW }, NOW) - R.frecency({ count = 50, last = NOW }, NOW)
        t:Check("use count saturates", late < early,
            ("late gain %s, early gain %s"):format(tostring(late), tostring(early)))

        -- A clock that went backwards is not evidence of future use.
        t:Near("future timestamps are clamped",
            R.frecency({ count = 4, last = NOW + 5000 }, NOW), 0.725)

        t:Check("never exceeds one", R.frecency({ count = 1e6, last = NOW }, NOW) <= 1)
    end

    t:Group("touch")
    do
        local usage = {}
        R.touch(usage, "a", NOW)
        t:Eq("first use counts once", usage.a.count, 1)
        t:Eq("first use is stamped", usage.a.last, NOW)

        R.touch(usage, "a", NOW + 60)
        t:Eq("second use increments", usage.a.count, 2)
        t:Eq("second use restamps", usage.a.last, NOW + 60)

        R.touch(usage, nil, NOW)
        t:Eq("a nil id is ignored", usage[nil], nil)
    end

    t:Group("prune")
    do
        local usage = {
            keep1 = { count = 50, last = NOW },
            keep2 = { count = 20, last = NOW },
            drop1 = { count = 1,  last = NOW - 90 * DAY },
            drop2 = { count = 1,  last = NOW - 60 * DAY },
        }
        t:Eq("nothing to do under the cap", R.prune(usage, NOW, 10), 0)

        local removed = R.prune(usage, NOW, 2)
        t:Eq("prunes down to the cap", removed, 2)
        t:Check("keeps the most used", usage.keep1 ~= nil and usage.keep2 ~= nil)
        t:Check("drops the stale ones", usage.drop1 == nil and usage.drop2 == nil)
    end

    t:Group("scoreCandidate")
    do
        local mount = { id = "m", title = "Swift Flight", subtitle = "Mount",
                        keywords = { "flying" } }

        local m = R.scoreCandidate(mount, "swift")
        t:Eq("a title prefix is the prefix tier", m.tier, R.TIER.prefix)

        -- A subtitle hit is real but demoted: it says what KIND of thing this
        -- is, not what it's called. "mount" is an exact hit on the subtitle, and
        -- still lands a tier below an exact title.
        m = R.scoreCandidate(mount, "mount")
        t:Eq("a subtitle match drops a tier", m.tier, R.TIER.prefix)
        t:Near("a subtitle match is discounted", m.score, R.SUBTITLE_FACTOR)

        m = R.scoreCandidate(mount, "flying")
        t:Near("a keyword match is discounted further", m.score, R.KEYWORD_FACTOR)

        t:Eq("no match anywhere", R.scoreCandidate(mount, "zzzz"), nil)

        -- The best field wins, not the first one tried.
        local both = { id = "b", title = "Mountain Pass", subtitle = "Mount" }
        t:Eq("the strongest field decides", R.scoreCandidate(both, "mount").tier, R.TIER.prefix)
        t:Check("the title beats the subtitle on score",
            R.scoreCandidate(both, "mount").score > R.SUBTITLE_FACTOR)
    end

    t:Group("rank: tiers beat usage")
    do
        -- THE test. "coin" is a prefix of Coinsmith and a mid-word scrap of
        -- Bitcoin. Bitcoin has been used fifty times today. Coinsmith has never
        -- been used. Coinsmith still wins, and must keep winning forever, or the
        -- palette stops being a keyboard shortcut and becomes a slot machine.
        local candidates = {
            { id = "bitcoin",   title = "Bitcoin" },
            { id = "coinsmith", title = "Coinsmith" },
        }
        local usage = { bitcoin = { count = 50, last = NOW } }

        t:Eq("a prefix match outranks a heavily used fuzzy one",
            ids(R.rank(candidates, "coin", usage, NOW)), "coinsmith,bitcoin")

        -- And it isn't a fluke of this particular count.
        usage.bitcoin.count = 100000
        t:Eq("no amount of usage crosses a tier",
            ids(R.rank(candidates, "coin", usage, NOW)), "coinsmith,bitcoin")
    end

    t:Group("rank: usage decides within a tier")
    do
        -- Same tier, identical scores (same length, same prefix): now history is
        -- the only thing left to go on, and it should decide.
        local candidates = {
            { id = "cooking", title = "Cooking" },
            { id = "coinage", title = "Coinage" },
        }
        t:Eq("equal matches fall back to a stable order",
            ids(R.rank(candidates, "co", {}, NOW)), "coinage,cooking")

        local usage = { cooking = { count = 5, last = NOW } }
        t:Eq("the one you use wins the tie",
            ids(R.rank(candidates, "co", usage, NOW)), "cooking,coinage")
    end

    t:Group("rank: ordering is total")
    do
        -- Nothing about the result may depend on the order candidates arrived
        -- in, or rows would shuffle under the cursor between keystrokes.
        local a = { id = "aaa", title = "Cook" }
        local b = { id = "bbb", title = "Cook" }

        t:Eq("identical rows order by id", ids(R.rank({ a, b }, "cook", {}, NOW)), "aaa,bbb")
        t:Eq("...regardless of input order", ids(R.rank({ b, a }, "cook", {}, NOW)), "aaa,bbb")

        -- An exact hit outranks a row that merely starts with the query.
        local exact  = { id = "s", title = "Cook" }
        local prefix = { id = "l", title = "Cook Something Enormous" }
        t:Eq("exact beats prefix", ids(R.rank({ prefix, exact }, "cook", {}, NOW)), "s,l")

        -- And within the prefix tier, the tighter match wins: less text the user
        -- didn't type means less guessing about what they meant.
        local tight = { id = "t", title = "Cooks" }
        t:Eq("a tighter prefix beats a wordier one",
            ids(R.rank({ prefix, tight }, "cook", {}, NOW)), "t,l")
    end

    t:Group("rank: filtering")
    do
        local candidates = {
            { id = "c1", title = "Cook", category = "command" },
            { id = "m1", title = "Cook", category = "mount" },
        }
        t:Eq("a sigil scopes the search", ids(R.rank(candidates, ">cook", {}, NOW)), "c1")
        t:Eq("no sigil searches everything", #R.rank(candidates, "cook", {}, NOW), 2)
        t:Eq("non-matches are dropped", #R.rank(candidates, "zzz", {}, NOW), 0)
    end

    t:Group("rank: the empty box")
    do
        -- An empty query is a history, not a search. Dumping ten thousand bag
        -- items would bury the four things people open the palette to do.
        local candidates = {
            { id = "used",   title = "Hearthstone" },
            { id = "unused", title = "Aardvark" },
        }
        local usage = { used = { count = 3, last = NOW } }

        t:Eq("only things you've used", ids(R.rank(candidates, "", usage, NOW)), "used")
        t:Eq("...unless asked otherwise",
            #R.rank(candidates, "", usage, NOW, { includeUnused = true }), 2)
        t:Eq("nothing used yet, nothing to show", #R.rank(candidates, "", {}, NOW), 0)
    end

    t:Group("rank: limit")
    do
        local candidates = {}
        for i = 1, 50 do
            candidates[i] = { id = "c" .. i, title = "Cook " .. i }
        end
        t:Eq("respects the limit", #R.rank(candidates, "cook", {}, NOW, { limit = 5 }), 5)
        t:Eq("zero means everything", #R.rank(candidates, "cook", {}, NOW, { limit = 0 }), 50)
        t:Eq("default limit applies", #R.rank(candidates, "cook", {}, NOW), R.DEFAULT_LIMIT)
    end

    t:Group("rank: narrowing")
    do
        -- The claim UI/Palette.lua actually leans on, one level up from the
        -- matcher property of the same name: ranking only the rows that
        -- survived the previous keystroke gives the SAME list, in the SAME
        -- order, as ranking everything. Not "close enough" -- identical, or the
        -- top row moves as you type and the palette stops being a shortcut.
        local candidates = {
            { id = "flask", title = "Flask of Power",  subtitle = "Item",
              keywords = { "consumable" } },
            { id = "flare", title = "Flare",           subtitle = "Item" },
            { id = "form",  title = "Flight Form",     subtitle = "Macro",
              keywords = { "flying" } },
            { id = "cook",  title = "Cooking Fire",    subtitle = "Recipe" },
            { id = "plate", title = "Nameplates",      subtitle = "Settings" },
            { id = "shop",  title = "/cs shop",        subtitle = "Command" },
        }

        local chains = { { "f", "fl", "fla", "flas", "flask" },
                         { "c", "co", "coo", "cook" },
                         { "n", "na", "nam", "name plate" } }

        for _, chain in ipairs(chains) do
            local pool = candidates
            for _, input in ipairs(chain) do
                local narrow = R.rank(pool, input, {}, NOW, { limit = 0 })
                local full   = R.rank(candidates, input, {}, NOW, { limit = 0 })
                t:Eq(("narrowed search agrees with a full one at '%s'"):format(input),
                    ids(narrow), ids(full))

                -- What the palette keeps for the next keystroke.
                pool = {}
                for i, result in ipairs(narrow) do pool[i] = result.candidate end
            end
        end

        -- The shortcut is only valid for a query that GREW. An empty box isn't
        -- a search at all -- it's filtered by usage, not by text -- so its
        -- results are not a superset of what a real query would find, and
        -- narrowing from one would hide everything unused.
        local usage = { cook = { count = 3, last = NOW } }
        t:Eq("an empty box shows only used rows", ids(R.rank(candidates, "", usage, NOW)), "cook")
        t:Check("...but a real query still reaches the rest",
            #R.rank(candidates, "f", usage, NOW, { limit = 0 }) > 1)
    end

    t:Group("rank: result shape")
    do
        local results = R.rank({ { id = "x", title = "Coinsmith" } }, "coin", {}, NOW)
        t:Eq("carries the candidate", results[1].candidate.id, "x")
        t:Eq("carries the tier", results[1].tier, R.TIER.prefix)
        t:Eq("carries the shape", results[1].shape, "prefix")
        t:Eq("carries the frecency", results[1].frecency, 0)
        t:Check("carries a score", results[1].score > 0.9)
    end
end

-- ---------------------------------------------------------------------------
-- Runner
-- ---------------------------------------------------------------------------
local SUITES = {
    { name = "matcher", module = "Matcher", run = testMatcher },
    { name = "ranker",  module = "Ranker",  run = testRanker },
}

--- Run one or all suites.
-- @param which   suite name, or nil/"all" for everything
-- @param verbose print passing assertions too
-- @return passed, failed
local function runTests(which, verbose)
    local t = newRun(verbose)
    local ran = 0

    for _, suite in ipairs(SUITES) do
        if not which or which == "all" or which == suite.name then
            if not OpenCommand[suite.module] then
                -- A missing module is a load-order or packaging failure, which
                -- is exactly the kind of thing a self-test should shout about
                -- rather than skip quietly.
                t:Group(suite.name)
                t:Check(("%s module is loaded"):format(suite.module), false,
                    ("OpenCommand.%s is nil"):format(suite.module))
            else
                if verbose then emit(("%s== %s ==%s"):format(GREY, suite.name, STOP)) end
                local ok, err = pcall(suite.run, t)
                if not ok then
                    -- An error mid-suite would otherwise abandon the run with no
                    -- summary at all; count it and carry on to the next suite.
                    t.group = suite.name
                    t.groupShown = false
                    t:Check(("%s suite completed without error"):format(suite.name), false,
                        tostring(err))
                end
            end
            ran = ran + 1
        end
    end

    if ran == 0 then
        OpenCommand:Print(("no such suite |cffffcc00%s|r -- try matcher, ranker, or all")
            :format(tostring(which)))
        return 0, 0
    end

    local total = t.passed + t.failed
    if t.failed == 0 then
        OpenCommand:Print(("%s%d passed%s, 0 failed (%d assertions)")
            :format(GREEN, t.passed, STOP, total))
    else
        OpenCommand:Print(("%d passed, %s%d FAILED%s (%d assertions)")
            :format(t.passed, RED, t.failed, STOP, total))
    end
    return t.passed, t.failed
end

OpenCommand:RegisterCommand("test", "run the self-tests (-v for every assertion)", function(args)
    local which, verbose = nil, false
    for word in tostring(args or ""):gmatch("%S+") do
        local lower = word:lower()
        if lower == "-v" or lower == "verbose" then
            verbose = true
        else
            which = lower
        end
    end
    runTests(which, verbose)
end)

-- Exposed so it can be driven from /run or another dev tool:
--     /run OpenCommand.RunTests("ranker", true)
OpenCommand.RunTests = runTests
