--[[
    OpenCommand - Providers/Macros.lua

    Your macros, account-wide and per-character.

    A macro is the one candidate type that is always protected -- the whole
    point of a macro is that it might /cast something -- so these are secure
    only, with no insecure fallback. In combat, when attributes are locked, a
    macro row still shows but can't be fired; the palette says so rather than
    silently doing nothing.

    The macro's BODY is indexed as a keyword, not just its name. Half the value
    here is finding "that macro with the flight form in it" when you never gave
    it a sensible name -- typing "flight" should reach a macro called "Druid 2".
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand
local Util = OpenCommand.Util

-- Global macros come first in the index space, then character ones. The two
-- counts come back from a single call.
local GLOBAL_MAX = 120   -- MAX_ACCOUNT_MACROS; hardcoded because the constant
                         -- global has moved around between expansions

local function bodyKeywords(body)
    if not body or body == "" then return nil end
    local words = {}
    local seen = {}
    -- Spell and item names inside the body are what people remember. Take the
    -- text of each command line, drop the command word itself, and keep the
    -- rest -- "/cast [nomod] Travel Form" contributes "Travel Form".
    for line in body:gmatch("[^\r\n]+") do
        local rest = line:match("^%s*/%S+%s+(.+)$")
        if rest then
            rest = rest:gsub("%b[]", " ")            -- strip macro conditionals
            rest = Util.Plain(rest) or rest
            for piece in rest:gmatch("[^;,]+") do
                piece = piece:gsub("^%s*(.-)%s*$", "%1")
                if #piece >= 3 and #piece <= 40 and not seen[piece] then
                    seen[piece] = true
                    words[#words + 1] = piece
                end
            end
        end
    end
    if #words == 0 then return nil end
    return words
end

local function enumerate()
    if type(GetNumMacros) ~= "function" then return {} end

    local numGlobal, numChar = GetNumMacros()
    local candidates = {}

    local function add(index)
        local name, icon, body = GetMacroInfo(index)
        if not name then return end
        candidates[#candidates + 1] = {
            id       = "macro:" .. name,     -- name, not index: indexes shuffle
            title    = name,
            subtitle = "Macro",
            keywords = bodyKeywords(body),
            icon     = icon,
            -- The `macro` attribute takes the macro's NAME, so the button keeps
            -- working if the user reorders their macro list.
            secure   = { type = "macro", macro = name },
        }
    end

    for i = 1, (numGlobal or 0) do add(i) end
    for i = 1, (numChar or 0) do add(GLOBAL_MAX + i) end

    return candidates
end

OpenCommand.Registry:RegisterProvider({
    name      = "macros",
    category  = "macro",
    events    = { "UPDATE_MACROS" },
    enumerate = enumerate,
})
