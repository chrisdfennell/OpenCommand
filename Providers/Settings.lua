--[[
    OpenCommand - Providers/Settings.lua

    Blizzard's settings categories, and every addon options page registered
    alongside them.

    This is the row that justifies the addon. Nobody has ever found the
    nameplate options by navigating to them; they've found them by remembering
    roughly where they were last expansion and clicking through four panels.
    Typing "nameplate" should end that.

    Enumeration
    -----------
    There is no stable, documented way to list the settings categories -- the
    options window has been rewritten twice and the entry points moved each
    time. So this tries the known shapes in order and takes the first that
    answers, then walks each category's subcategories, which is where the
    buried pages live.

    If none of them answer, we fall back to a curated list of category names.
    That fallback is deliberately last: a name that doesn't exist on this
    client would be a row that opens nothing, which is worse than a missing
    row.

    The curated data is not a parallel list of rows. It's a KEYWORD dictionary,
    merged into whatever the client actually reported. Blizzard names the
    category "Names"; people call it nameplates, health bars, enemy names,
    friendly names. Mapping human words onto Blizzard's nouns is most of what
    makes this searchable, and it can't come from an API.
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand
local Util = OpenCommand.Util

-- ---------------------------------------------------------------------------
-- What people actually call these panels. Keyed by lowercased category name.
-- ---------------------------------------------------------------------------
local KEYWORDS = {
    ["names"] = { "nameplate", "nameplates", "health bar", "healthbars", "enemy names",
                  "friendly names", "titles", "guild names", "unit names" },
    ["combat"] = { "floating combat text", "damage numbers", "target of target",
                   "auto loot", "self highlight", "aoe" },
    ["controls"] = { "auto loot", "interact key", "sticky targeting", "click to move",
                     "loot", "keybind" },
    ["actionbars"] = { "action bars", "bars", "hotbar", "cooldown", "range indicator",
                       "empty buttons", "pickup action" },
    ["action bars"] = { "actionbars", "bars", "hotbar", "cooldown", "range indicator" },
    ["accessibility"] = { "colorblind", "color blind", "motion sickness", "text to speech",
                          "cursor size", "subtitles", "photosensitivity" },
    ["graphics"] = { "resolution", "fps", "render scale", "shadows", "view distance",
                     "anti aliasing", "vsync", "quality" },
    ["advanced"] = { "render scale", "triple buffering", "gpu", "latency", "vsync",
                     "graphics api", "dx12" },
    ["sound"] = { "audio", "volume", "music", "sfx", "ambience", "output device",
                  "dialog", "mute" },
    ["voice chat"] = { "microphone", "push to talk", "voice", "mic" },
    ["network"] = { "latency", "world server", "optimize network", "ipv6", "lag" },
    ["social"] = { "chat", "chat bubbles", "profanity filter", "guild", "who",
                   "spam filter", "whisper", "block" },
    ["gameplay"] = { "quest", "quests", "loot", "objective tracker", "map", "instance",
                     "interface", "tooltips", "tooltip" },
    ["mouse and keyboard"] = { "mouse", "keyboard", "sensitivity", "invert", "look",
                               "keybind", "bindings" },
    ["camera"] = { "camera distance", "follow", "shake", "head bob", "zoom" },
    ["language"] = { "locale", "text language", "audio language" },
    ["addons"] = { "addon", "addons", "interface options" },
}

local function keywordsFor(name)
    local base = { "setting", "settings", "options", "option", "config", "preferences" }
    local extra = KEYWORDS[(name or ""):lower()]
    if extra then
        for _, word in ipairs(extra) do base[#base + 1] = word end
    end
    return base
end

-- ---------------------------------------------------------------------------
-- Opening
-- ---------------------------------------------------------------------------
local function openCategory(target)
    if Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(target)
        return
    end
    if InterfaceOptionsFrame_OpenToCategory then
        -- The pre-Dragonflight entry point needed calling twice to actually
        -- land on the right panel. Kept for classic-flavour clients.
        InterfaceOptionsFrame_OpenToCategory(target)
        InterfaceOptionsFrame_OpenToCategory(target)
    end
end

-- ---------------------------------------------------------------------------
-- Enumeration
-- ---------------------------------------------------------------------------

-- A category object is anything answering GetName/GetID. Different client
-- builds hand back different shapes, including plain tables with .name/.ID.
local function categoryName(category)
    if type(category) ~= "table" then return nil end
    if type(category.GetName) == "function" then
        local ok, name = pcall(category.GetName, category)
        if ok and type(name) == "string" then return name end
    end
    return type(category.name) == "string" and category.name or nil
end

local function categoryID(category)
    if type(category) ~= "table" then return nil end
    if type(category.GetID) == "function" then
        local ok, id = pcall(category.GetID, category)
        if ok and id then return id end
    end
    return category.ID or category.id
end

--- Try each known way of listing categories; first non-empty answer wins.
local function liveCategories()
    local attempts = {
        function()
            if Settings and type(Settings.GetCategoryList) == "function" then
                return Settings.GetCategoryList()
            end
        end,
        function()
            if SettingsPanel and type(SettingsPanel.GetCategoryList) == "function" then
                return SettingsPanel:GetCategoryList()
            end
        end,
        function()
            if SettingsPanel and type(SettingsPanel.GetAllCategories) == "function" then
                return SettingsPanel:GetAllCategories()
            end
        end,
    }

    for _, attempt in ipairs(attempts) do
        local ok, list = pcall(attempt)
        if ok and type(list) == "table" and #list > 0 then
            return list
        end
    end
    return nil
end

--- Subcategories of a category, or an empty list. This is where "Nameplates"
--- actually lives on clients that nest it.
local function subcategories(category)
    if type(category) ~= "table" then return {} end
    if type(category.GetSubcategories) == "function" then
        local ok, subs = pcall(category.GetSubcategories, category)
        if ok and type(subs) == "table" then return subs end
    end
    if type(category.subcategories) == "table" then return category.subcategories end
    return {}
end

-- Used only when nothing above answered. These are top-level names that have
-- existed across several expansions; `Settings.OpenToCategory` accepts a name.
local FALLBACK = {
    "Gameplay", "Social", "ActionBars", "Names", "Combat", "Controls",
    "Camera", "Mouse and Keyboard", "Accessibility", "Language",
    "Graphics", "Advanced", "Network", "Sound", "Voice Chat", "AddOns",
}

local function enumerate()
    local candidates = {
        {
            -- Always present, even if enumeration fails entirely, so the
            -- palette can always at least get you to the window.
            id       = "setting:open",
            title    = "Settings",
            subtitle = "Open the options window",
            keywords = { "options", "preferences", "config", "interface", "menu" },
            icon     = "Interface\\Icons\\Trade_Engineering",
            weight   = 0.8,
            run      = function()
                if SettingsPanel and SettingsPanel.Open then
                    SettingsPanel:Open()
                elseif ShowUIPanel and SettingsPanel then
                    ShowUIPanel(SettingsPanel)
                end
            end,
        },
    }

    local seen = { ["settings"] = true }

    local function add(category, parentName)
        local name = categoryName(category)
        if not name or name == "" then return end
        local key = name:lower()
        if seen[key] then return end
        seen[key] = true

        local id = categoryID(category)
        local target = id or name

        candidates[#candidates + 1] = {
            id       = "setting:" .. tostring(target),
            title    = name,
            subtitle = parentName and ("Settings > " .. parentName) or "Settings",
            keywords = keywordsFor(name),
            icon     = "Interface\\Icons\\Trade_Engineering",
            run      = function() openCategory(target) end,
        }
    end

    local live = liveCategories()
    if live then
        for _, category in ipairs(live) do
            add(category, nil)
            local parent = categoryName(category)
            for _, sub in ipairs(subcategories(category)) do
                add(sub, parent)
            end
        end
    else
        for _, name in ipairs(FALLBACK) do
            add({ name = name }, nil)
        end
    end

    return candidates
end

OpenCommand.Registry:RegisterProvider({
    name      = "settings",
    category  = "setting",
    -- Addons register their options pages as they load, so a new addon means
    -- a new category.
    events    = { "ADDON_LOADED" },
    enumerate = enumerate,
})
