--[[
    OpenCommand - Providers/Hearthstones.lua

    This provider is deliberately small, because most of the work is already
    done: every hearthstone toy you own is a toy, and Providers/Collections.lua
    already indexes those under their own names. Typing "greatfather" finds
    Greatfather Winter's Hearthstone without any help from this file.

    What's actually missing is the two things a name-based list can't give you:

      1. The ORIGINAL Hearthstone (item 6948) is an item in your bags, not a
         toy, so nothing else here would surface it. Same for the handful of
         hearth items that never became toys.

      2. "Hearthstone" as a CONCEPT. People with twenty hearth toys don't want
         to remember which one they collected -- they want to type "hs" and go
         home. So there's one aggregate row that fires whichever hearthstone
         you own, chosen when the row is selected.

    Detection is by name rather than by a table of item IDs, so a hearthstone
    added in a future patch works the day it ships instead of the day someone
    updates a list. The named exceptions below exist because Blizzard shipped
    several hearthstones without the word "hearth" anywhere in them.
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand
local Util = OpenCommand.Util

local HEARTHSTONE_ITEM = 6948   -- the original

-- Hearthstones whose names give nothing away.
local ALIASES = {
    ["Venthyr Sinstone"]            = true,
    ["Broker Translocation Matrix"] = true,
    ["Dark Portal"]                 = true,
    ["Scroll of Town Portal"]       = true,
}

local function looksLikeHearthstone(name)
    if not name then return false end
    if ALIASES[name] then return true end
    return name:lower():find("hearth", 1, true) ~= nil
end

--- Every hearthstone the character can actually use right now, as macro lines.
local function ownedHearthstones()
    local lines = {}

    if GetItemCount and GetItemCount(HEARTHSTONE_ITEM) > 0 then
        lines[#lines + 1] = ("/use item:%d"):format(HEARTHSTONE_ITEM)
    end

    if Util.Has("C_ToyBox", "GetToyFromIndex") and PlayerHasToy then
        local count = (C_ToyBox.GetNumFilteredToys and C_ToyBox.GetNumFilteredToys()) or 0
        for i = 1, count do
            local itemID = C_ToyBox.GetToyFromIndex(i)
            if itemID and itemID > 0 and PlayerHasToy(itemID) then
                local _, name = C_ToyBox.GetToyInfo(itemID)
                if looksLikeHearthstone(name) then
                    lines[#lines + 1] = ("/use item:%d"):format(itemID)
                end
            end
        end
    end

    return lines
end

local function enumerate()
    local candidates = {}
    local owned = ownedHearthstones()
    if #owned == 0 then return candidates end

    -- The plain Hearthstone, if it's in the bags. Its own row, because "the
    -- hearthstone" is a specific thing people mean.
    if GetItemCount and GetItemCount(HEARTHSTONE_ITEM) > 0 then
        candidates[#candidates + 1] = {
            id       = "item:" .. HEARTHSTONE_ITEM,
            title    = Util.ItemName(HEARTHSTONE_ITEM) or "Hearthstone",
            subtitle = "Hearthstone",
            keywords = { "hearth", "hs", "home", "inn" },
            icon     = Util.ItemIcon(HEARTHSTONE_ITEM),
            weight   = 0.8,
            secure   = { type = "macro", macrotext = ("/use item:%d"):format(HEARTHSTONE_ITEM) },
        }
    end

    -- The concept row. `secure` is a function rather than a table because the
    -- choice is made when the row is selected -- which is the only reason a
    -- function-valued secure exists at all.
    candidates[#candidates + 1] = {
        id       = "hearth:any",
        title    = "Hearthstone",
        subtitle = ("Any of %d"):format(#owned),
        keywords = { "hearth", "hs", "home", "inn", "teleport", "random" },
        icon     = "Interface\\Icons\\INV_Misc_Rune_01",
        weight   = 0.95,
        secure   = function()
            local pick = owned[math.random(#owned)]
            return { type = "macro", macrotext = pick }
        end,
    }

    return candidates
end

OpenCommand.Registry:RegisterProvider({
    name      = "hearthstones",
    category  = "toy",
    events    = { "BAG_UPDATE_DELAYED", "TOYS_UPDATED", "NEW_TOY_ADDED" },
    enumerate = enumerate,
})
