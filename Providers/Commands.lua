--[[
    OpenCommand - Providers/Commands.lua

    Every registered slash command in the game, from Blizzard's and from every
    addon you have loaded.

    How they're found
    -----------------
    There is no registry to read. `SlashCmdList` maps a KEY ("COINSMITH") to a
    handler, and the command strings themselves live in loose globals named
    SLASH_<KEY><n> ("SLASH_COINSMITH1" = "/coinsmith", "SLASH_COINSMITH2" =
    "/cs"). So the only way to enumerate them is to walk _G looking for that
    pattern. That is a genuinely expensive scan -- tens of thousands of keys --
    which is exactly why Registry calls providers lazily and caches: this runs
    once, the first time the palette is opened, and again only when another
    addon loads.

    The shortest alias is the title, because it's what you'd type and what
    you'd want to see; the rest become keywords so the long form still finds it.

    Firing them
    -----------
    Both paths are provided. `secure` routes the command through a macro on the
    palette's secure button, which is the only way protected commands (/cast,
    /use, /target) can work at all. `run` is the insecure fallback used when
    we're in combat and attributes are locked -- fine for addon commands, which
    is the overwhelming majority of what people search for here.
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand
local Util = OpenCommand.Util

-- Commands that would be actively unhelpful to fire from a palette with no
-- arguments. /reload gets a pass because that IS the thing people want.
local NOISY = {
    ["/script"] = true, ["/run"] = true, ["/dump"] = true,
    ["/console"] = true, ["/macro"] = true,
}

local function enumerate()
    local byKey = {}   -- key -> sorted list of command strings

    for globalName, value in pairs(_G) do
        if type(globalName) == "string" and type(value) == "string" then
            local key = globalName:match("^SLASH_(.+)%d+$")
            if key and SlashCmdList[key] and value:sub(1, 1) == "/" then
                local list = byKey[key]
                if not list then
                    list = {}
                    byKey[key] = list
                end
                list[#list + 1] = value
            end
        end
    end

    local candidates = {}
    for key, aliases in pairs(byKey) do
        -- Shortest first: the alias is the one worth showing.
        table.sort(aliases, function(a, b)
            if #a ~= #b then return #a < #b end
            return a < b
        end)

        local primary = aliases[1]
        if primary and not NOISY[primary:lower()] then
            local keywords = {}
            for i = 2, #aliases do keywords[#keywords + 1] = aliases[i] end
            -- The registry key is often the addon's own name, which is what
            -- people actually remember: "coinsmith" finding "/cs".
            keywords[#keywords + 1] = key:lower()

            candidates[#candidates + 1] = {
                id       = "command:" .. key,
                title    = primary,
                subtitle = "Command",
                keywords = keywords,
                icon     = "Interface\\Icons\\INV_Misc_Note_01",
                secure   = { type = "macro", macrotext = primary },
                run      = function() Util.RunSlash(primary) end,
            }
        end
    end

    return candidates
end

OpenCommand.Registry:RegisterProvider({
    name      = "commands",
    category  = "command",
    -- A newly loaded addon brings new commands with it; nothing else changes
    -- this list.
    events    = { "ADDON_LOADED" },
    enumerate = enumerate,
})
