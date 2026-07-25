--[[
    OpenCommand - Providers/Bags.lua

    Everything currently in your bags, including the reagent bag.

    Indexed by item ID and deduplicated, so twelve stacks of the same flask are
    one row rather than twelve. The stack count goes in the subtitle instead,
    which is usually the thing you wanted to know anyway.

    Item type and subtype become keywords when the client has them cached, so
    "potion" finds your potions even though none of them are called that. Item
    data loads asynchronously the first time you ask; a row that comes back
    without a type simply doesn't get those keywords, and the next rebuild
    (any bag change) picks them up.

    Using an item is protected, so these are secure-only rows.
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand
local Util = OpenCommand.Util

-- Backpack (0) through the last bag slot, plus the reagent bag on clients that
-- have one. Enum.BagIndex.ReagentBag is 5 in retail; asking the enum rather
-- than hardcoding keeps this correct if it moves.
local function bagRange()
    local last = 4
    if Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag then
        last = Enum.BagIndex.ReagentBag
    end
    return 0, last
end

local function enumerate()
    if not Util.Has("C_Container", "GetContainerNumSlots") then return {} end

    local byItem = {}   -- itemID -> { count = n }
    local first, last = bagRange()

    for bag = first, last do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local itemID = info and info.itemID
            if itemID then
                local entry = byItem[itemID]
                if not entry then
                    entry = { count = 0, icon = info.iconFileID }
                    byItem[itemID] = entry
                end
                entry.count = entry.count + (info.stackCount or 1)
            end
        end
    end

    local candidates = {}
    for itemID, entry in pairs(byItem) do
        local name = Util.ItemName(itemID)
        if name then
            local keywords = { "item", "bag" }
            if C_Item and C_Item.GetItemInfo then
                local _, _, _, _, _, itemType, itemSubType = C_Item.GetItemInfo(itemID)
                if itemType then keywords[#keywords + 1] = itemType end
                if itemSubType and itemSubType ~= itemType then
                    keywords[#keywords + 1] = itemSubType
                end
            end

            candidates[#candidates + 1] = {
                id       = "item:" .. itemID,
                title    = name,
                subtitle = (entry.count > 1) and ("Item x%d"):format(entry.count) or "Item",
                keywords = keywords,
                icon     = entry.icon or Util.ItemIcon(itemID),
                secure   = { type = "macro", macrotext = ("/use item:%d"):format(itemID) },
            }
        end
    end

    return candidates
end

OpenCommand.Registry:RegisterProvider({
    name      = "bags",
    category  = "item",
    -- BAG_UPDATE fires per bag per change and would rebuild several times for
    -- one loot; the DELAYED version is the coalesced one.
    events    = { "BAG_UPDATE_DELAYED" },
    enumerate = enumerate,
})
