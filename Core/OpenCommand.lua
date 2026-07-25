--[[
    OpenCommand - Core/OpenCommand.lua  (bootstrap)

    Sets up the shared addon namespace, SavedVariables, chat output, the
    slash-command dispatcher, and the default keybinding. Other files register
    subcommands onto OpenCommand.commands and candidate sources onto the
    Registry, so features can be added without touching this file.

    This is the WoW-facing boot layer. Keep logic thin here and push the
    matching and ranking into Core/Matcher.lua and Core/Ranker.lua, which stay
    pure.
]]

local addonName, ns = ...

-- Global namespace so power users can poke at it from /run, and so the pure
-- modules (which self-register here) have a stable home. `ns` is the private
-- per-addon table WoW hands every file; we alias the two together.
local OpenCommand = _G.OpenCommand or {}
_G.OpenCommand = OpenCommand
ns.OpenCommand = OpenCommand

OpenCommand.name = addonName
OpenCommand.version = C_AddOns and C_AddOns.GetAddOnMetadata(addonName, "Version") or "dev"

-- SavedVariables shape version. Bump when the stored shape changes and extend
-- Migrate() below; never silently reinterpret an old shape.
OpenCommand.SCHEMA = 1

-- ---------------------------------------------------------------------------
-- Chat output
-- ---------------------------------------------------------------------------
local PREFIX = "|cff5bc0ffOpenCommand|r "

function OpenCommand:Print(...)
    local msg = ""
    for i = 1, select("#", ...) do
        msg = msg .. tostring((select(i, ...)))
        if i < select("#", ...) then msg = msg .. " " end
    end
    DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. msg)
end

--- Current time, as the pure modules want it: seconds, comparable across
--- sessions. `time()` (epoch) rather than `GetTime()` (uptime), because usage
--- data is persisted and must still mean something after a relog.
function OpenCommand:Now()
    return time()
end

-- ---------------------------------------------------------------------------
-- Slash-command dispatch
-- ---------------------------------------------------------------------------
-- Registry: name -> { help = string, handler = function(argString) }
OpenCommand.commands = OpenCommand.commands or {}

function OpenCommand:RegisterCommand(name, help, handler)
    self.commands[name] = { help = help, handler = handler }
end

local function dispatch(msg)
    msg = msg or ""
    local cmd, rest = msg:match("^%s*(%S*)%s*(.-)%s*$")
    cmd = (cmd or ""):lower()

    -- Bare `/oc` opens the palette; `/oc <text>` opens it pre-filled, which is
    -- how you get at it from another addon's macro.
    if cmd == "" then
        if OpenCommand.Toggle then OpenCommand.Toggle() end
        return
    end

    local entry = OpenCommand.commands[cmd]
    if entry then
        entry.handler(rest)
        return
    end

    if cmd == "help" then
        OpenCommand:Print("commands:")
        local names = {}
        for n in pairs(OpenCommand.commands) do names[#names + 1] = n end
        table.sort(names)
        for _, n in ipairs(names) do
            DEFAULT_CHAT_FRAME:AddMessage(
                ("  |cff00ff00/oc %s|r - %s"):format(n, OpenCommand.commands[n].help or ""))
        end
        return
    end

    -- Anything else is treated as a search: `/oc flight` opens the palette with
    -- "flight" already typed.
    if OpenCommand.Open then OpenCommand.Open(msg:match("^%s*(.-)%s*$")) end
end

SLASH_OPENCOMMAND1 = "/opencommand"
SLASH_OPENCOMMAND2 = "/oc"
SlashCmdList["OPENCOMMAND"] = dispatch

-- ---------------------------------------------------------------------------
-- Keybinding
--
-- Bindings.xml declares OPENCOMMAND_TOGGLE; these globals are what the Key
-- Bindings options panel displays for it.
-- ---------------------------------------------------------------------------
BINDING_HEADER_OPENCOMMAND = "OpenCommand"
BINDING_NAME_OPENCOMMAND_TOGGLE = "Open the command palette"

--- Claim CTRL-SPACE the first time we ever load, and only if nothing else has
--- it. Grabbing a key out from under an existing binding would be rude, and
--- re-claiming it every login would fight a user who deliberately unbound us.
local function claimDefaultBinding()
    local db = OpenCommand.db
    if not db or db.settings.bindPrompted then return end
    db.settings.bindPrompted = true

    if InCombatLockdown() then
        db.settings.bindPrompted = false   -- try again next login, out of combat
        return
    end

    if GetBindingKey("OPENCOMMAND_TOGGLE") then return end   -- user already bound it

    local existing = GetBindingAction("CTRL-SPACE")
    if existing and existing ~= "" then
        OpenCommand:Print(("CTRL-SPACE is already bound to %s -- bind OpenCommand yourself in "
            .. "Key Bindings, or use |cff00ff00/oc|r."):format(existing))
        return
    end

    SetBinding("CTRL-SPACE", "OPENCOMMAND_TOGGLE")
    SaveBindings(GetCurrentBindingSet())
    OpenCommand:Print("bound to |cff00ff00CTRL-SPACE|r. Change it in Key Bindings > OpenCommand.")
end

-- ---------------------------------------------------------------------------
-- SavedVariables
--
-- Split across two files on purpose:
--
--   OpenCommandDB      (account) - preferences. Shared, because "how the
--                                  palette behaves" is a decision you make
--                                  once.
--   OpenCommandCharDB  (character) - usage history and cached recipes. Both
--                                  are character-specific facts: a druid's
--                                  most-used rows are not a warrior's, and
--                                  offering an alt's recipes would produce
--                                  rows that can't fire.
-- ---------------------------------------------------------------------------
local function initDB()
    OpenCommandDB = OpenCommandDB or {}
    local db = OpenCommandDB
    db.schema   = db.schema or OpenCommand.SCHEMA
    db.settings = db.settings or {}

    OpenCommandCharDB = OpenCommandCharDB or {}
    local charDB = OpenCommandCharDB
    charDB.schema  = charDB.schema or OpenCommand.SCHEMA
    charDB.usage   = charDB.usage or {}     -- candidate id -> { count, last }
    charDB.recipes = charDB.recipes or {}   -- see Providers/Professions.lua

    -- Migration hook. Nothing to do at schema 1; when the shape changes, walk
    -- the old data forward here rather than dropping it.
    if db.schema < OpenCommand.SCHEMA then db.schema = OpenCommand.SCHEMA end
    if charDB.schema < OpenCommand.SCHEMA then charDB.schema = OpenCommand.SCHEMA end

    OpenCommand.db = db
    OpenCommand.charDB = charDB
end

-- ---------------------------------------------------------------------------
-- Usage
--
-- Thin wrapper over the pure Ranker functions so callers don't have to know
-- where the table lives or what "now" is.
-- ---------------------------------------------------------------------------
function OpenCommand:RecordUse(id)
    if not id or not self.charDB then return end
    local Ranker = self.Ranker
    if not Ranker then return end
    local now = self:Now()
    Ranker.touch(self.charDB.usage, id, now)
    Ranker.prune(self.charDB.usage, now, Ranker.MAX_USAGE_ENTRIES)
end

--- The usage table the ranker should consult. Safe before ADDON_LOADED.
function OpenCommand:Usage()
    return self.charDB and self.charDB.usage or {}
end

-- ---------------------------------------------------------------------------
-- Diagnostics
--
-- What to ask for first in a bug report. `status` answers "did the thing you
-- searched for ever get indexed?", which is the question behind most reports
-- of the palette not finding something.
-- ---------------------------------------------------------------------------
OpenCommand:RegisterCommand("status", "what's indexed, and what's gone stale", function()
    local Registry = OpenCommand.Registry
    if not Registry then
        OpenCommand:Print("registry isn't loaded.")
        return
    end

    local stats, total = Registry:Stats()
    OpenCommand:Print(("%s -- %d candidates from %d providers"):format(
        OpenCommand.version or "dev", total, #stats))

    for _, entry in ipairs(stats) do
        -- A provider showing 0 and "stale" hasn't been built yet, which is
        -- normal until the palette is first opened. 0 and NOT stale means it
        -- was built and genuinely found nothing.
        DEFAULT_CHAT_FRAME:AddMessage(("  |cff00ff00%-14s|r %5d %s"):format(
            entry.name, entry.count, entry.dirty and "|cff808080stale|r" or ""))
    end

    local remembered = 0
    for _ in pairs(OpenCommand:Usage()) do remembered = remembered + 1 end
    DEFAULT_CHAT_FRAME:AddMessage(("  |cff808080%d rows remembered on this character|r")
        :format(remembered))
end)

OpenCommand:RegisterCommand("debug", "log what a click on a row actually does", function()
    OpenCommand.debug = not OpenCommand.debug
    if not OpenCommand.debug then
        OpenCommand:Print("debug off.")
        return
    end
    OpenCommand:Print("debug on. Open the palette and click a row.")
    DEFAULT_CHAT_FRAME:AddMessage("  |cff808080nothing printed|r  the click never reached the button")
    DEFAULT_CHAT_FRAME:AddMessage("  |cff808080armed=false|r     the button had no action on it")
    DEFAULT_CHAT_FRAME:AddMessage("  |cff808080looks right|r     the game refused it -- check for "
        .. "\"Interface action failed because of an AddOn\"")
end)

OpenCommand:RegisterCommand("refresh", "rebuild every candidate list now", function()
    local Registry = OpenCommand.Registry
    if not Registry then return end
    Registry:Invalidate()
    OpenCommand:Print("everything marked stale; the next search rebuilds it.")
end)

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == addonName then
        initDB()
    elseif event == "PLAYER_LOGIN" then
        claimDefaultBinding()
        if OpenCommand.Registry then OpenCommand.Registry:Invalidate() end
    end
end)
