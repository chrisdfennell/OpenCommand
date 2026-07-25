--[[
    OpenCommand - Providers/Professions.lua

    Your professions, and every recipe you know in them.

    The awkward part
    ----------------
    C_TradeSkillUI only answers while a profession window is actually open. You
    cannot ask "what can this character craft" from a standing start -- the API
    returns nothing until the client has the trade skill loaded. So recipes are
    CACHED: every time you open a profession, we record what's in it against
    this character, and the palette searches that record afterwards.

    Which means a freshly installed OpenCommand knows no recipes until you've
    opened each profession once. That's stated in the row's subtitle rather
    than hidden, and it's a one-time cost per profession per character.

    The cache is per-character (OpenCommandCharDB) because recipes are. An
    account-wide cache would offer your alchemist's flasks to your warrior.

    Acting on a recipe
    ------------------
    If the profession window is already open, jumping to a recipe is ordinary
    Lua. If it isn't, the window has to be opened by casting the profession --
    which is protected, so it goes through the secure button, and the recipe we
    wanted is remembered and opened as soon as the list arrives. Two paths, one
    row, and the user never has to know which one they got.

    The remembering happens in `commit`, not in the secure resolver, and that
    distinction is load-bearing: the palette arms every row it can see on every
    keystroke, so a resolver that wrote down "the user wants this recipe" would
    be writing down the tenth row of whatever was last typed. You would then
    open a profession hours later and be thrown at a recipe you never picked.
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand

local Professions = {}
OpenCommand.Professions = Professions

-- ---------------------------------------------------------------------------
-- Scanning
-- ---------------------------------------------------------------------------

local function currentProfession()
    if C_TradeSkillUI and C_TradeSkillUI.GetBaseProfessionInfo then
        local ok, info = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
        if ok and type(info) == "table" and info.professionName then
            return info.professionName, info.professionID or info.skillLineID
        end
    end
    if C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillLine then
        local ok, skillLineID, name = pcall(C_TradeSkillUI.GetTradeSkillLine)
        if ok and name then return name, skillLineID end
    end
    return nil
end

--- Record everything the currently open profession knows.
-- @return profession name and recipe count, or nil when nothing was readable
function Professions:Scan()
    if not C_TradeSkillUI or not C_TradeSkillUI.GetAllRecipeIDs then return nil end
    if C_TradeSkillUI.IsTradeSkillReady and not C_TradeSkillUI.IsTradeSkillReady() then
        return nil
    end
    -- Linked and guild profession windows show someone else's book.
    if C_TradeSkillUI.IsTradeSkillLinked and C_TradeSkillUI.IsTradeSkillLinked() then
        return nil
    end
    if C_TradeSkillUI.IsTradeSkillGuild and C_TradeSkillUI.IsTradeSkillGuild() then
        return nil
    end

    local name, skillLineID = currentProfession()
    if not name then return nil end

    local ok, recipeIDs = pcall(C_TradeSkillUI.GetAllRecipeIDs)
    if not ok or type(recipeIDs) ~= "table" then return nil end

    local recipes = {}
    local count = 0
    for _, recipeID in ipairs(recipeIDs) do
        local info = C_TradeSkillUI.GetRecipeInfo(recipeID)
        if info and info.learned and info.name then
            recipes[tostring(recipeID)] = info.name
            count = count + 1
        end
    end

    local store = OpenCommand.charDB and OpenCommand.charDB.recipes
    if not store then return nil end
    store[name] = { skillLineID = skillLineID, recipes = recipes, count = count }

    OpenCommand.Registry:Invalidate("professions")
    return name, count
end

-- ---------------------------------------------------------------------------
-- Opening a recipe, possibly via a profession we have to cast first
-- ---------------------------------------------------------------------------
local pendingRecipe = nil

local function tradeSkillReady()
    return C_TradeSkillUI and C_TradeSkillUI.IsTradeSkillReady
        and C_TradeSkillUI.IsTradeSkillReady()
end

local function openRecipe(recipeID)
    if C_TradeSkillUI and C_TradeSkillUI.OpenRecipe then
        pcall(C_TradeSkillUI.OpenRecipe, recipeID)
    end
end

local watcher = CreateFrame("Frame")
watcher:RegisterEvent("TRADE_SKILL_LIST_UPDATE")
watcher:RegisterEvent("TRADE_SKILL_SHOW")
watcher:SetScript("OnEvent", function()
    Professions:Scan()
    if pendingRecipe and tradeSkillReady() then
        openRecipe(pendingRecipe)
        pendingRecipe = nil
    end
end)

-- ---------------------------------------------------------------------------
-- Candidates
-- ---------------------------------------------------------------------------
local function enumerate()
    local store = OpenCommand.charDB and OpenCommand.charDB.recipes
    if not store then return {} end

    local candidates = {}

    for professionName, data in pairs(store) do
        -- The profession itself: the fastest way to open the window.
        candidates[#candidates + 1] = {
            id       = "profession:" .. professionName,
            title    = professionName,
            subtitle = ("Profession - %d recipes"):format(data.count or 0),
            keywords = { "profession", "craft", "crafting", "tradeskill" },
            icon     = "Interface\\Icons\\Trade_BlackSmithing",
            weight   = 0.8,
            secure   = { type = "macro", macrotext = "/cast " .. professionName },
        }

        for recipeIDText, recipeName in pairs(data.recipes or {}) do
            local recipeID = tonumber(recipeIDText)
            candidates[#candidates + 1] = {
                id       = "recipe:" .. recipeIDText,
                title    = recipeName,
                subtitle = professionName,
                keywords = { "recipe", "craft", professionName },
                icon     = "Interface\\Icons\\INV_Scroll_03",
                -- Already open? Then there's nothing to cast, and `run` below
                -- just jumps to the recipe. Otherwise the profession has to be
                -- cast first, which is protected.
                --
                -- This only reports what the row would do. Merely being looked
                -- at is not a decision -- see Core/Registry.lua.
                secure   = function()
                    if tradeSkillReady() then return nil end
                    return { type = "macro", macrotext = "/cast " .. professionName }
                end,
                -- Chosen for real. The cast is already on its way, so leave a
                -- note for the watcher above to find when the list arrives.
                commit   = function()
                    if not tradeSkillReady() then pendingRecipe = recipeID end
                end,
                run      = function()
                    if tradeSkillReady() then
                        openRecipe(recipeID)
                    else
                        OpenCommand:Print(("open %s to jump to %s."):format(professionName, recipeName))
                    end
                end,
            }
        end
    end

    return candidates
end

OpenCommand.Registry:RegisterProvider({
    name      = "professions",
    category  = "recipe",
    -- Rebuilt explicitly by Scan(); no event subscription needed.
    events    = {},
    enumerate = enumerate,
})
