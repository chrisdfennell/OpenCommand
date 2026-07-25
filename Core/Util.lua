--[[
    OpenCommand - Core/Util.lua

    Small helpers shared by the providers. Everything here is WoW-facing on
    purpose: it exists so that providers can ask "what's this item called?"
    without each one re-deriving which of the three historical spellings of the
    API this client has.

    Nothing in Matcher/Ranker may require this file.
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand

local Util = {}
OpenCommand.Util = Util

--- Item name by ID, or nil while the client is still fetching it.
-- Item data arrives asynchronously the first time you ask, so a nil here means
-- "ask again later", not "no such item" -- we kick off the load and let the
-- next cache rebuild pick it up.
function Util.ItemName(itemID)
    if not itemID then return nil end
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
    if not name and C_Item and C_Item.RequestLoadItemDataByID then
        C_Item.RequestLoadItemDataByID(itemID)
    end
    return name
end

--- Item icon texture by ID, or nil.
function Util.ItemIcon(itemID)
    if not itemID then return nil end
    if C_Item and C_Item.GetItemIconByID then
        return C_Item.GetItemIconByID(itemID)
    end
    return nil
end

--- Strip WoW's colour escapes and texture inserts from a display string, so the
--- matcher scores the words rather than "|cffa335ee".
function Util.Plain(text)
    if not text then return nil end
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    text = text:gsub("|T.-|t", ""):gsub("|A.-|a", "")
    return (text:gsub("^%s*(.-)%s*$", "%1"))
end

--- Turn a frame or global name into something a human would type.
-- "LibDBIcon10_Coinsmith" -> "Coinsmith", "MyAddonMinimapButton" -> "My Addon".
function Util.PrettyName(name)
    if not name or name == "" then return nil end
    local pretty = name
    pretty = pretty:gsub("^LibDBIcon10_", "")
    pretty = pretty:gsub("MinimapButton$", ""):gsub("MiniMapButton$", "")
    pretty = pretty:gsub("MinimapIcon$", ""):gsub("MinimapFrame$", "")
    pretty = pretty:gsub("Button$", ""):gsub("Frame$", "")
    pretty = pretty:gsub("_", " ")
    -- Split CamelCase into words, but leave runs of capitals ("DBM") alone.
    pretty = pretty:gsub("(%l)(%u)", "%1 %2")
    pretty = pretty:gsub("^%s*(.-)%s*$", "%1")
    if pretty == "" then return nil end
    return pretty
end

--- Run a slash command through the real chat pipeline, so aliases and
--- Blizzard's own commands behave exactly as if typed.
-- This is the INSECURE path: it works for addon commands but the client will
-- refuse anything protected (/cast, /use) from it. Protected commands go
-- through the palette's secure button instead -- see Core/Registry.lua.
function Util.RunSlash(text)
    if not text or text == "" then return end
    local editBox = ChatEdit_ChooseBoxForSend and ChatEdit_ChooseBoxForSend(DEFAULT_CHAT_FRAME)
    if not editBox then return end
    ChatEdit_ActivateChat(editBox)
    editBox:SetText(text)
    ChatEdit_SendText(editBox, 0)
    ChatEdit_DeactivateChat(editBox)
end

--- Does this client have the given API path? `Util.Has("C_ToyBox", "GetToyInfo")`
-- Providers use this instead of assuming: the palette should lose one category
-- on an old or odd client, not fail to load.
function Util.Has(tableName, fieldName)
    local t = _G[tableName]
    if type(t) ~= "table" then return false end
    if not fieldName then return true end
    return type(t[fieldName]) == "function"
end
