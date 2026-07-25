--[[
    OpenCommand - Providers/Dungeons.lua

    The Group Finder: its tabs, the random dungeon and raid slots, and the
    specific dungeons the client will let us list.

    How far this goes, and why it stops there
    -----------------------------------------
    These rows OPEN the finder with the right thing selected. They do not press
    Join for you.

    That's a deliberate line, not a missing feature. Joining a queue from addon
    code either fails outright or taints Blizzard's queue frames, and a tainted
    queue frame produces "action blocked" errors later, in combat, somewhere
    that looks unrelated. Trading a confusing bug in an unrelated system for
    one saved keypress is a bad deal. So the palette gets you to the panel with
    the dungeon picked, and the last click is yours.

    Enumeration is best-effort. The specific-dungeon list is built by Blizzard's
    own Dungeon Finder UI, which loads on demand, so before you've opened the
    finder once in a session you may only get the random slots and the tabs.
    Everything here is guarded: a client that doesn't answer produces fewer
    rows, never an error.
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand

-- Blizzard's dungeon type IDs. TYPEID_RANDOM_DUNGEON is 6; a plain dungeon is 1.
local TYPEID_DUNGEON = 1
local TYPEID_RANDOM  = 6

local function showGroupFinder(tab)
    if type(PVEFrame_ShowFrame) == "function" then
        pcall(PVEFrame_ShowFrame, "GroupFinderFrame", tab)
    elseif type(TogglePVEFrame) == "function" then
        pcall(TogglePVEFrame)
    end
end

--- Open the Dungeon Finder with `dungeonID` selected, if the client's LFD UI
--- is loaded enough to accept the selection.
local function selectDungeon(dungeonID)
    showGroupFinder("LFDParentFrame")
    if type(LFDQueueFrame_SetType) == "function" then
        pcall(LFDQueueFrame_SetType, dungeonID)
    end
end

--- Dungeon IDs the client is willing to list. Empty until Blizzard's finder UI
--- has been opened at least once in this session.
local function dungeonIDs()
    if type(GetLFDChoiceOrder) == "function" then
        local ids = {}
        local ok = pcall(GetLFDChoiceOrder, ids)
        if ok and #ids > 0 then return ids end
    end
    if type(_G.LFDDungeonList) == "table" then return _G.LFDDungeonList end
    return {}
end

local function enumerate()
    local candidates = {}
    local seen = {}

    -- The tabs themselves. These always work, and "queue" or "lfg" reaching
    -- the right panel is most of what people want.
    local tabs = {
        { key = "dungeon", title = "Dungeon Finder", tab = "LFDParentFrame",
          words = { "lfd", "lfg", "queue", "random dungeon", "heroic", "group" } },
        { key = "raid",    title = "Raid Finder",    tab = "RaidFinderFrame",
          words = { "lfr", "queue", "raid", "group" } },
        { key = "premade", title = "Premade Groups", tab = "GroupFinderFrame",
          words = { "lfg", "custom", "listings", "mythic", "keystone", "group" } },
        { key = "pvp",     title = "Player vs Player", tab = "PVPUIFrame",
          words = { "pvp", "battleground", "bg", "arena", "queue", "rated" } },
    }
    for _, tab in ipairs(tabs) do
        candidates[#candidates + 1] = {
            id       = "queue:" .. tab.key,
            title    = tab.title,
            subtitle = "Group Finder",
            keywords = tab.words,
            icon     = "Interface\\Icons\\INV_Helmet_08",
            weight   = 0.8,
            run      = function() showGroupFinder(tab.tab) end,
        }
    end

    -- Random dungeon / raid slots -- "Random Battle for Azeroth Dungeon" and
    -- friends. These are the ones with a daily reward attached, so they're what
    -- most people are queueing for.
    if type(GetNumRandomDungeons) == "function" and type(GetLFGRandomDungeonInfo) == "function" then
        for i = 1, (GetNumRandomDungeons() or 0) do
            local ok, dungeonID, name = pcall(GetLFGRandomDungeonInfo, i)
            if ok and dungeonID and name and not seen[dungeonID] then
                seen[dungeonID] = true
                candidates[#candidates + 1] = {
                    id       = "dungeon:" .. dungeonID,
                    title    = name,
                    subtitle = "Random Dungeon",
                    keywords = { "queue", "random", "dungeon", "lfd", "lfg" },
                    icon     = "Interface\\Icons\\Achievement_Boss_Generic",
                    weight   = 0.7,
                    run      = function() selectDungeon(dungeonID) end,
                }
            end
        end
    end

    -- Specific dungeons, if the finder has been open this session.
    if type(GetLFGDungeonInfo) == "function" then
        for _, dungeonID in ipairs(dungeonIDs()) do
            if not seen[dungeonID] then
                local ok, name, typeID = pcall(GetLFGDungeonInfo, dungeonID)
                if ok and name and (typeID == TYPEID_DUNGEON or typeID == TYPEID_RANDOM) then
                    seen[dungeonID] = true
                    candidates[#candidates + 1] = {
                        id       = "dungeon:" .. dungeonID,
                        title    = name,
                        subtitle = "Dungeon",
                        keywords = { "queue", "dungeon", "lfd", "lfg", "instance" },
                        icon     = "Interface\\Icons\\Achievement_Boss_Generic",
                        run      = function() selectDungeon(dungeonID) end,
                    }
                end
            end
        end
    end

    return candidates
end

OpenCommand.Registry:RegisterProvider({
    name      = "dungeons",
    category  = "queue",
    -- The dungeon list grows once Blizzard's finder UI loads and again as you
    -- level; both show up as an LFG update.
    events    = { "LFG_UPDATE", "LFG_LIST_AVAILABILITY_UPDATE", "PLAYER_LEVEL_UP" },
    enumerate = enumerate,
})
