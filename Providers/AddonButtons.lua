--[[
    OpenCommand - Providers/AddonButtons.lua

    Every addon button you'd otherwise have to click on the minimap.

    This is the provider that makes the minimap-clutter problem go away rather
    than fighting it. The usual answers -- a button bag, a bar, a nicer ring --
    all still assume you find things by looking for a 16-pixel icon you half
    recognise. If you can type the addon's name instead, the icons stop being
    the interface and become decoration you can hide.

    Two sources, in preference order:

      1. LibDataBroker objects. Most addons publish their launcher as an LDB
         object and LibDBIcon draws the minimap button from it. Going to the
         source gets a clean name, an icon, and the real OnClick, without
         caring whether the button is currently shown.

      2. Actual minimap button frames, for the addons that never adopted LDB
         and just parented a button to the minimap. Found by walking the
         minimap's children for clickable, named frames.

    Deduplicated by display name, LDB winning, so an addon with both doesn't
    appear twice.

    Clicking these is ordinary insecure Lua -- an addon's own launcher isn't
    protected -- so unlike mounts and macros these keep working in combat.
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand
local Util = OpenCommand.Util

-- LDB OnClick handlers expect a frame as `self`: they anchor tooltips to it,
-- read its name, position menus off it. Giving them a real (if invisible)
-- frame pinned to the minimap means dropdowns open roughly where the user
-- would expect them to, rather than at the screen origin.
local proxy = CreateFrame("Button", "OpenCommandLauncherProxy", Minimap)
proxy:SetSize(1, 1)
proxy:SetPoint("CENTER", Minimap, "CENTER")
proxy:Hide()

-- Blizzard's own minimap furniture. Clickable, named, and not what anyone is
-- searching for.
local BLIZZARD_BUTTONS = {
    MinimapZoomIn = true, MinimapZoomOut = true, MiniMapTracking = true,
    MiniMapTrackingButton = true, MinimapCluster = true, MiniMapMailFrame = true,
    GameTimeFrame = true, MiniMapWorldMapButton = true, QueueStatusMinimapButton = true,
    MinimapBackdrop = true, MiniMapBattlefieldFrame = true, ExpansionLandingPageMinimapButton = true,
    GarrisonLandingPageMinimapButton = true, MiniMapInstanceDifficulty = true,
    MinimapCompassTexture = true,
}

local function fromDataBroker(seen)
    local candidates = {}
    local LDB = _G.LibStub and _G.LibStub("LibDataBroker-1.1", true)
    if not LDB or type(LDB.DataObjectIterator) ~= "function" then return candidates end

    for name, obj in LDB:DataObjectIterator() do
        if type(obj) == "table" and type(obj.OnClick) == "function" then
            local title = Util.PrettyName(obj.label or name) or name
            local key = title:lower()
            if not seen[key] then
                seen[key] = true
                candidates[#candidates + 1] = {
                    id       = "launcher:" .. name,
                    title    = title,
                    subtitle = "Addon",
                    keywords = { "addon", "minimap", "button", "launcher", name },
                    icon     = obj.icon,
                    run      = function()
                        -- An addon's OnClick is arbitrary third-party code; a
                        -- broken one shouldn't take the palette down with it.
                        pcall(obj.OnClick, proxy, "LeftButton")
                    end,
                }
            end
        end
    end

    return candidates
end

local function fromMinimapFrames(seen)
    local candidates = {}

    local parents = { Minimap, _G.MinimapBackdrop, _G.MinimapCluster }
    for _, parent in ipairs(parents) do
        if parent and parent.GetChildren then
            for _, child in ipairs({ parent:GetChildren() }) do
                local frameName = child.GetName and child:GetName()
                if frameName
                    and not BLIZZARD_BUTTONS[frameName]
                    and child.HasScript and child:HasScript("OnClick")
                    and child:GetScript("OnClick")
                then
                    local title = Util.PrettyName(frameName)
                    local key = title and title:lower()
                    if title and not seen[key] then
                        seen[key] = true
                        candidates[#candidates + 1] = {
                            id       = "minimap:" .. frameName,
                            title    = title,
                            subtitle = "Addon",
                            keywords = { "addon", "minimap", "button", frameName },
                            icon     = nil,
                            run      = function()
                                -- Some of these are secure buttons; clicking
                                -- one in combat is refused, not fatal.
                                pcall(child.Click, child, "LeftButton")
                            end,
                        }
                    end
                end
            end
        end
    end

    return candidates
end

local function enumerate()
    local seen = {}
    local candidates = fromDataBroker(seen)
    for _, candidate in ipairs(fromMinimapFrames(seen)) do
        candidates[#candidates + 1] = candidate
    end
    return candidates
end

OpenCommand.Registry:RegisterProvider({
    name      = "launchers",
    category  = "addon",
    -- Addons create their launchers as they load; nothing else adds one.
    events    = { "ADDON_LOADED" },
    enumerate = enumerate,
})
