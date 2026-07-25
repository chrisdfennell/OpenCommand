--[[
    OpenCommand - UI/Palette.lua

    The box. Ctrl+Space, type, Enter.

    Built from bare frames and colour textures rather than Blizzard's XML
    templates, for the same reason Coinsmith's window is: the templates churn
    every expansion, and a panel drawn from SetColorTexture edges keeps working
    across patches. The only template used is SecureActionButtonTemplate, which
    cannot be avoided -- and that's the interesting part of this file.

    THE SECURE PROBLEM
    ==================
    Half of what a WoW command palette wants to do is protected: summoning a
    mount, using a toy, running a macro, casting a profession. Lua may not do
    any of it. The only thing that can is a *click on a secure button*, and the
    button's attributes -- which say what the click does -- may only be written
    outside combat.

    So every row here is a SecureActionButton, and selecting a row writes the
    selected candidate's attributes onto it. A mouse click on a row is then a
    real click on a real secure button, which is unambiguously allowed.

    The keyboard path is the awkward one. While an EditBox has focus it eats
    every keystroke, so a keybinding cannot fire -- which is exactly why you
    can't cast spells while typing in chat. Both plausible routes are therefore
    wired up at once:

      1. An override binding maps ENTER to a click on the hidden "go" button.
         If the client lets that through, the palette gets a genuine hardware
         click and every protected action works.

      2. The EditBox's own OnEnterPressed, which definitely fires, and which
         runs the insecure half of the candidate and attempts the secure click.

    `activate` is idempotent within a frame (see RECENT_WINDOW) so that if BOTH
    routes fire, the action happens once. Which of the two actually carries the
    protected case is the one thing in this addon that must be confirmed
    against a live client -- see CLAUDE.md.

    In combat, attributes are frozen. Rows that need them are dimmed and say
    so, rather than silently doing nothing.
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand
local Ranker  = OpenCommand.Ranker
local Matcher = OpenCommand.Matcher

local UI = {}
OpenCommand.UI = UI

local FRAME_WIDTH  = 620
local ROW_HEIGHT   = 30
local ROW_COUNT    = 10
local PAD          = 10
local INPUT_HEIGHT = 36
local FOOTER_H     = 20
local TOP_OFFSET   = -140      -- from the top of the screen: high, but not in the way

-- Two activations closer together than this are the same keypress arriving by
-- two routes (see the header). The window is deliberately shorter than any
-- plausible double-tap.
local RECENT_WINDOW = 0.2

local HIGHLIGHT = "|cff5bc0ff"   -- matched characters
local DIM       = 0.55

-- ---------------------------------------------------------------------------
-- Skinning helpers
-- ---------------------------------------------------------------------------
local function fill(frame, layer, r, g, b, a)
    local t = frame:CreateTexture(nil, layer or "BACKGROUND")
    t:SetAllPoints()
    t:SetColorTexture(r, g, b, a)
    return t
end

local function outline(frame, r, g, b, a)
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local t = frame:CreateTexture(nil, "BORDER")
        t:SetColorTexture(r, g, b, a)
        if side == "TOP" or side == "BOTTOM" then
            t:SetHeight(1)
            t:SetPoint(side .. "LEFT")
            t:SetPoint(side .. "RIGHT")
        else
            t:SetWidth(1)
            t:SetPoint("TOP" .. side)
            t:SetPoint("BOTTOM" .. side)
        end
    end
end

--- Wrap the matched characters of `text` in colour codes.
-- Positions come from the matcher, so what lights up is exactly what the score
-- was earned on -- if a row looks like a poor match, the highlight shows why it
-- was picked.
local function highlight(text, positions)
    if not positions or #positions == 0 then return text end

    local isMatch = {}
    for _, p in ipairs(positions) do isMatch[p] = true end

    local out, inRun = {}, false
    for i = 1, #text do
        if isMatch[i] and not inRun then
            out[#out + 1] = HIGHLIGHT
            inRun = true
        elseif not isMatch[i] and inRun then
            out[#out + 1] = "|r"
            inRun = false
        end
        out[#out + 1] = text:sub(i, i)
    end
    if inRun then out[#out + 1] = "|r" end
    return table.concat(out)
end

-- ---------------------------------------------------------------------------
-- Secure wiring
-- ---------------------------------------------------------------------------

-- Attributes we might have set last time. Cleared before each new assignment
-- so a leftover "macrotext" can't ride along with a new "type".
local SECURE_ATTRIBUTES = { "type", "macro", "macrotext", "spell", "item", "toy", "unit" }

--- Point a secure button at a candidate.
-- @return true when the button now carries a protected action
local function applySecure(button, candidate)
    if InCombatLockdown() then return false end

    for _, attribute in ipairs(SECURE_ATTRIBUTES) do
        button:SetAttribute(attribute, nil)
    end
    button.candidate = candidate
    button.hasSecure = false

    local secure = candidate and candidate.secure
    if type(secure) == "function" then
        -- Resolved at selection time: this is how "Hearthstone" picks one, and
        -- how a recipe decides whether the profession still needs casting.
        --
        -- Note what this costs: every visible row is armed on every keystroke,
        -- so a resolver runs dozens of times for every one time the user picks
        -- something. Resolvers answer "what would this row do"; they must not
        -- do any of it. Anything a candidate wants to remember about being
        -- chosen goes in `commit`, which only the fired row gets.
        local ok, resolved = pcall(secure, candidate)
        secure = ok and resolved or nil
    end
    if type(secure) ~= "table" then return false end

    for attribute, value in pairs(secure) do
        button:SetAttribute(attribute, value)
    end
    button.hasSecure = true
    return true
end

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------
UI.results  = {}
UI.selected = 1
UI.lastFire = 0

local palette, input, rows, goButton, footer, emptyText

-- The previous search, kept so the next one can start from it. See the
-- narrowing block below UI.Refresh for what makes that sound.
local narrowed = { input = nil, text = nil, candidates = nil, generation = nil }

--- Do the insecure half of a candidate and record that it was used.
-- Called from a PostClick, i.e. after any protected action has already fired.
local function activate(candidate, firedSecure)
    if not candidate then return end

    local now = GetTime()
    if now - UI.lastFire < RECENT_WINDOW then return end
    UI.lastFire = now

    OpenCommand:RecordUse(candidate.id)

    -- The one moment a candidate can be sure it was chosen. Anything a row
    -- wants to remember about being fired happens here and nowhere earlier --
    -- see the note in applySecure. Runs before the insecure half, and after
    -- any protected action, which is as early as this can possibly be.
    if type(candidate.commit) == "function" then
        local ok, err = pcall(candidate.commit, candidate)
        if not ok then
            OpenCommand:Print(("'%s' failed: %s"):format(tostring(candidate.title), tostring(err)))
        end
    end

    -- `run` is the insecure action. Skip it when the secure attributes already
    -- did the job, or a command would run twice.
    if not firedSecure and type(candidate.run) == "function" then
        local ok, err = pcall(candidate.run, candidate)
        if not ok then
            OpenCommand:Print(("'%s' failed: %s"):format(tostring(candidate.title), tostring(err)))
        end
    elseif not firedSecure and candidate.secure and InCombatLockdown() then
        OpenCommand:Print("that one needs to wait until you're out of combat.")
    end

    UI.Close()
end

-- ---------------------------------------------------------------------------
-- Diagnostics
--
-- The secure path cannot be exercised outside the game, and when it fails it
-- fails silently. Three completely different faults look identical from the
-- outside -- nothing happens:
--
--   1. the click never reached the button at all
--   2. it reached an unarmed button (no attributes, or the wrong ones)
--   3. it reached an armed button and the game refused the protected call
--
-- `/oc debug` tells them apart. Nothing printing at all is case 1. A line with
-- `armed=false` is case 2. A correct-looking line with nothing happening in
-- the world is case 3, and that one is taint -- look for "Interface action
-- failed because of an AddOn" in the default error frame.
-- ---------------------------------------------------------------------------
local function describeSecure(button)
    local kind = button:GetAttribute("type")
    if not kind then return "no |cffff5555type|r attribute -- never armed" end
    local detail = button:GetAttribute("macrotext")
        or button:GetAttribute("spell")
        or button:GetAttribute("item")
        or button:GetAttribute("toy")
        or button:GetAttribute("macro")
    return ("type=%s  %s"):format(tostring(kind), tostring(detail))
end

local function logClick(button, mouseButton)
    if not OpenCommand.debug then return end
    OpenCommand:Print(("click %s (%s) armed=%s combat=%s -- %s"):format(
        button:GetName() or "?",
        tostring(mouseButton),
        tostring(button.hasSecure),
        tostring(InCombatLockdown()),
        describeSecure(button)))
end

-- ---------------------------------------------------------------------------
-- Rows
-- ---------------------------------------------------------------------------
local function createRow(parent, index)
    local row = CreateFrame("Button", "OpenCommandRow" .. index, parent, "SecureActionButtonTemplate")
    row:SetHeight(ROW_HEIGHT)
    row:RegisterForClicks("AnyUp")

    row.bg = fill(row, "BACKGROUND", 1, 1, 1, 0.06)
    row.bg:Hide()

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(20, 20)
    row.icon:SetPoint("LEFT", 6, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.title = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.title:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
    row.title:SetJustifyH("LEFT")

    row.subtitle = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.subtitle:SetPoint("RIGHT", -8, 0)
    row.subtitle:SetJustifyH("RIGHT")

    -- The title must not run into the subtitle on a long recipe name.
    row.title:SetPoint("RIGHT", row.subtitle, "LEFT", -8, 0)
    row.title:SetWordWrap(false)

    row:SetScript("PostClick", function(self, mouseButton)
        logClick(self, mouseButton)
        activate(self.candidate, self.hasSecure)
    end)
    row:SetScript("OnEnter", function(self)
        if self.index and UI.results[self.index] then
            UI.Select(self.index)
        end
    end)

    row.index = index
    return row
end

local function paintRow(row, result, isSelected, query)
    local candidate = result.candidate
    row.candidate = candidate

    if candidate.icon then
        row.icon:SetTexture(candidate.icon)
        row.icon:Show()
    else
        row.icon:Hide()
    end

    local title = candidate.title or ""
    if query ~= "" then
        local _, positions = Matcher.score(title, query, true)
        title = highlight(title, positions)
    end
    row.title:SetText(title)
    row.subtitle:SetText(candidate.subtitle or "")

    -- A protected row we can't arm right now is shown, but honestly.
    local blocked = candidate.secure and InCombatLockdown()
    if blocked then
        row.title:SetAlpha(DIM)
        row.subtitle:SetText("in combat")
    else
        row.title:SetAlpha(1)
    end

    if isSelected then
        row.bg:Show()
    else
        row.bg:Hide()
    end
    row:Show()
end

-- ---------------------------------------------------------------------------
-- Building the frame
-- ---------------------------------------------------------------------------
local function build()
    palette = CreateFrame("Frame", "OpenCommandPalette", UIParent)
    palette:SetSize(FRAME_WIDTH, INPUT_HEIGHT + ROW_COUNT * ROW_HEIGHT + FOOTER_H + PAD * 2)
    palette:SetPoint("TOP", UIParent, "TOP", 0, TOP_OFFSET)
    palette:SetFrameStrata("DIALOG")
    palette:SetToplevel(true)
    palette:Hide()

    fill(palette, "BACKGROUND", 0.04, 0.05, 0.07, 0.94)
    outline(palette, 0.35, 0.55, 0.70, 0.85)

    -- Escape closes it, the same as every other WoW window.
    tinsert(UISpecialFrames, "OpenCommandPalette")

    -- Search box -------------------------------------------------------------
    local inputBG = CreateFrame("Frame", nil, palette)
    inputBG:SetPoint("TOPLEFT", PAD, -PAD)
    inputBG:SetPoint("TOPRIGHT", -PAD, -PAD)
    inputBG:SetHeight(INPUT_HEIGHT - 6)
    fill(inputBG, "BACKGROUND", 1, 1, 1, 0.05)

    local prompt = inputBG:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    prompt:SetPoint("LEFT", 8, 0)
    prompt:SetText("|cff5bc0ff>|r")

    input = CreateFrame("EditBox", "OpenCommandInput", inputBG)
    input:SetPoint("LEFT", prompt, "RIGHT", 8, 0)
    input:SetPoint("RIGHT", -8, 0)
    input:SetHeight(INPUT_HEIGHT - 10)
    input:SetAutoFocus(false)
    input:SetFontObject("GameFontHighlightLarge")
    input:SetMaxLetters(64)
    -- Arrow keys belong to the result list, not to the cursor.
    input:SetAltArrowKeyMode(false)

    -- Rows -------------------------------------------------------------------
    -- Anchored by their two TOP corners, which with SetHeight fully determines
    -- each row. Anchoring LEFT and RIGHT instead would look equivalent and is
    -- not: LEFT and RIGHT are mid-height points, so pinning both of those AND
    -- the TOP over-constrains the row vertically -- the frame's height stops
    -- coming from SetHeight and starts being derived from the palette's own
    -- centre, which makes rows tall enough to overlap each other.
    rows = {}
    for i = 1, ROW_COUNT do
        local row = createRow(palette, i)
        local anchor = (i == 1) and inputBG or rows[i - 1]
        local gap = (i == 1) and -4 or 0
        row:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, gap)
        row:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, gap)
        rows[i] = row
    end

    emptyText = palette:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("TOP", rows[1], "TOP", 0, -8)
    emptyText:Hide()

    -- Footer -----------------------------------------------------------------
    footer = palette:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    footer:SetPoint("BOTTOMLEFT", PAD + 2, PAD - 4)
    footer:SetPoint("BOTTOMRIGHT", -PAD - 2, PAD - 4)
    footer:SetJustifyH("LEFT")

    -- The hidden button that ENTER clicks ------------------------------------
    goButton = CreateFrame("Button", "OpenCommandGo", palette, "SecureActionButtonTemplate")
    goButton:SetSize(1, 1)
    goButton:SetPoint("BOTTOMRIGHT")
    goButton:RegisterForClicks("AnyUp")
    goButton:SetScript("PostClick", function(self, mouseButton)
        logClick(self, mouseButton)
        activate(self.candidate, self.hasSecure)
    end)

    -- Typing ------------------------------------------------------------------
    input:SetScript("OnTextChanged", function() UI.Refresh() end)
    input:SetScript("OnEscapePressed", function() UI.Close() end)
    input:SetScript("OnEnterPressed", function()
        -- Route 2 from the header. If the override binding already fired,
        -- `activate`'s RECENT_WINDOW makes this a no-op.
        local result = UI.results[UI.selected]
        if not result then return end
        if goButton.hasSecure and not InCombatLockdown() then
            goButton:Click("LeftButton")
        else
            activate(result.candidate, false)
        end
    end)
    input:SetScript("OnKeyDown", function(_, key)
        if key == "UP" then
            UI.Select(UI.selected - 1)
        elseif key == "DOWN" then
            UI.Select(UI.selected + 1)
        elseif key == "TAB" then
            -- Complete to the selected row, so you can keep narrowing from it.
            local result = UI.results[UI.selected]
            if result then
                input:SetText(result.candidate.title or "")
                input:SetCursorPosition(#(result.candidate.title or ""))
            end
        end
    end)

    palette:SetScript("OnShow", function()
        -- Route 1 from the header: ENTER becomes a click on the secure button
        -- for as long as the palette is up. Harmless if the client doesn't
        -- deliver it while the EditBox holds focus.
        if not InCombatLockdown() then
            SetOverrideBindingClick(palette, true, "ENTER", "OpenCommandGo", "LeftButton")
            SetOverrideBindingClick(palette, true, "NUMPADENTER", "OpenCommandGo", "LeftButton")
        end
    end)
    palette:SetScript("OnHide", function()
        ClearOverrideBindings(palette)
        input:ClearFocus()
        -- Nothing here survives being closed: the next search starts from the
        -- whole list, and holding a few thousand references until then buys
        -- nothing.
        narrowed.candidates = nil
    end)
end

-- ---------------------------------------------------------------------------
-- Behaviour
-- ---------------------------------------------------------------------------

--- A synthetic row for literal slash input: "/cs shop" should be runnable as
--- typed, arguments and all, without a provider having to have predicted it.
local function literalCommand(text)
    if text:sub(1, 1) ~= "/" or not text:find("%s") then return nil end
    return {
        id       = "literal:" .. text,
        title    = text,
        subtitle = "Run as typed",
        category = "command",
        weight   = 1,
        secure   = { type = "macro", macrotext = text },
        run      = function() OpenCommand.Util.RunSlash(text) end,
    }
end

-- ---------------------------------------------------------------------------
-- Narrowing
--
-- Matching is a subsequence test, and subsequence tests only ever get harder:
-- if "flas" doesn't match a row, no query beginning with "flas" ever will, and
-- adding a whole new word only adds another thing that has to match. So when
-- the user types a character onto the end of what they already had, the answer
-- is guaranteed to be a subset of the answer we just computed -- and there is
-- no reason to walk the other ten thousand rows again to find that out.
--
-- Typing "flask" therefore costs one full pass and four small ones, instead of
-- five full passes. This is the difference between a palette that keeps up with
-- typing and one that doesn't.
--
-- Three things invalidate the shortcut, and all three are checked:
--
--   * the new input isn't an extension of the old one (backspace, or a paste)
--   * the candidate list itself was rebuilt underneath us -- a bag update mid
--     word -- which the Registry's generation counter reports
--   * the previous query was EMPTY, which isn't a search at all: an empty box
--     is filtered by usage rather than by text, so its results are not a
--     superset of anything.
-- ---------------------------------------------------------------------------

local function narrowingPool(raw, all, generation)
    if narrowed.candidates
        and narrowed.generation == generation
        and narrowed.text ~= ""
        and #raw > #narrowed.input
        and raw:sub(1, #narrowed.input) == narrowed.input
    then
        return narrowed.candidates
    end
    return all
end

local function rememberNarrowing(raw, text, matches, generation)
    local candidates = {}
    for i = 1, #matches do candidates[i] = matches[i].candidate end
    narrowed.input      = raw
    narrowed.text       = text
    narrowed.candidates = candidates
    narrowed.generation = generation
end

function UI.Refresh()
    if not palette or not palette:IsShown() then return end

    local raw = input:GetText() or ""
    local parsed = Ranker.parse(raw)
    local all, generation = OpenCommand.Registry:Candidates()
    local pool = narrowingPool(raw, all, generation)

    -- Ranked in full rather than to ROW_COUNT, because the rows past the tenth
    -- are exactly what the next keystroke wants to search. The scoring and the
    -- sort are unchanged by this -- a limit only ever discarded the tail after
    -- the work was already done -- so what it actually costs is the one array
    -- copy in rememberNarrowing, against four skipped passes over everything.
    local matches = Ranker.rank(pool, raw, OpenCommand:Usage(), OpenCommand:Now(), {
        limit = 0,
    })
    rememberNarrowing(raw, parsed.text, matches, generation)

    local results = {}
    for i = 1, math.min(#matches, ROW_COUNT) do results[i] = matches[i] end

    local literal = literalCommand(parsed.text)
    if literal then
        table.insert(results, 1, {
            candidate = literal, score = 1, tier = Ranker.TIER.exact,
            shape = "exact", frecency = 0, weight = 1,
        })
        results[ROW_COUNT + 1] = nil
    end

    UI.results = results
    UI.Select(1)

    for i, row in ipairs(rows) do
        if results[i] then
            paintRow(row, results[i], i == UI.selected, parsed.text)
        else
            row:Hide()
            row.candidate = nil
        end
    end

    if #results == 0 then
        emptyText:SetText(raw == ""
            and "Start typing. Anything you use often will show up here first."
            or ("Nothing matches |cffffffff%s|r."):format(raw))
        emptyText:Show()
    else
        emptyText:Hide()
    end

    local _, total = OpenCommand.Registry:Stats()
    footer:SetText(("|cff808080%d of %d  -  up/down select  -  enter run  -  tab complete  -  esc close|r")
        :format(#results, total))
end

--- Move the selection (wrapping at both ends) and re-arm the secure buttons.
--
-- Every visible row is armed, not just the selected one, because a row can be
-- fired with the mouse without ever being selected. `goButton` carries the
-- selected row for the keyboard path.
function UI.Select(index)
    local count = #UI.results
    if count == 0 then
        UI.selected = 1
        applySecure(goButton, nil)
        return
    end

    if index < 1 then index = count end
    if index > count then index = 1 end
    UI.selected = index

    applySecure(goButton, UI.results[index].candidate)
    for i, row in ipairs(rows) do
        if UI.results[i] then
            applySecure(row, UI.results[i].candidate)
            row.bg:SetShown(i == index)
        end
    end
end

function UI.Open(text)
    if not palette then build() end

    if InCombatLockdown() then
        OpenCommand:Print("protected actions (mounts, macros, items) can't be armed in combat -- "
            .. "everything else still works.")
    end

    palette:Show()
    input:SetText(text or "")
    input:SetCursorPosition(#(text or ""))
    input:SetFocus()
    UI.Refresh()
end

function UI.Close()
    if palette then palette:Hide() end
end

function UI.Toggle()
    if palette and palette:IsShown() then
        UI.Close()
    else
        UI.Open()
    end
end

-- Entry points used by the bootstrap, the slash command and Bindings.xml.
OpenCommand.Open   = UI.Open
OpenCommand.Close  = UI.Close
OpenCommand.Toggle = UI.Toggle

function OpenCommand_Toggle()
    UI.Toggle()
end
