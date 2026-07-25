--[[
    OpenCommand - Core/Registry.lua

    Holds the candidate providers and the candidate cache. This is the seam
    between the pure ranking core and the game: everything below Providers/
    knows about WoW APIs, everything in Matcher/Ranker knows about strings, and
    this file is where one becomes the other.

    Providers
    ---------
    A provider is a table:

        {
            name      = "mounts",              -- unique
            category  = "mount",               -- default category for its candidates
            events    = { "NEW_MOUNT_ADDED" }, -- what makes its list stale
            enumerate = function() return { candidate, ... } end,
        }

    `enumerate` is called lazily -- never on login, only when the palette is
    about to need the list and the provider is dirty. Walking every bag slot and
    every mount at PLAYER_LOGIN is exactly the kind of thing that gives addons
    their reputation, and none of it is needed until someone presses the key.

    Staleness is per-provider. A BAG_UPDATE must not cost a rebuild of the
    settings tree, so each provider is invalidated only by its own events, and
    the rest of the cache survives.

    Actions
    -------
    Every candidate says how to fire itself, and WoW forces the distinction:

      candidate.run = function(candidate) ... end
          Ordinary Lua. Opening a panel, running a slash handler, showing a
          frame. Safe any time.

      candidate.secure = { type = "macro", macrotext = "/use item:6948" }
          A *protected* action -- casting, summoning, using an item. Lua cannot
          do these at all; only a click on a SecureActionButton can, and its
          attributes can only be written outside combat. UI/Palette.lua sets
          these on a secure button and lets the keypress click it.

      candidate.secure = function(candidate) return { type = ... } end
          The same, decided at selection time -- which hearthstone you own,
          whether the profession window is already open. Return nil for "no
          protected action after all".

          A resolver MUST BE FREE OF SIDE EFFECTS. It is called speculatively,
          on every row the palette can see, every time the results change: the
          user arrowing past a row is not a decision, and treating it as one
          produces an action nobody asked for, later, somewhere else.

    A candidate with neither is inert and providers shouldn't produce one.

    Choosing
    --------
      candidate.commit = function(candidate) ... end
          Optional, and the other half of the rule above: this is called once,
          only on the row the user actually fired, and it is where a candidate
          records that it was chosen. If a resolver wants to remember something,
          it belongs here instead.
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand

local Registry = {}
OpenCommand.Registry = Registry

Registry.providers = {}        -- name -> provider
Registry.order = {}            -- provider names, registration order (stable rebuilds)
Registry.cache = {}            -- name -> list of candidates
Registry.dirty = {}            -- name -> true when the cache is stale

-- Every provider's candidates in one array, and a counter that changes whenever
-- that array is rebuilt. The palette re-ranks on every keystroke, so flattening
-- ten thousand candidates each time is a cost paid per character typed; and the
-- counter is what lets a caller know its own derived list is still valid.
Registry.flat = nil
Registry.generation = 0

local eventFrame = CreateFrame("Frame")
local eventMap = {}            -- event -> { providerName = true }

eventFrame:SetScript("OnEvent", function(_, event)
    local subs = eventMap[event]
    if not subs then return end
    for name in pairs(subs) do
        Registry.dirty[name] = true
    end
end)

--- Register a candidate source. Registering the same name twice replaces it,
--- which is what you want while reloading a provider during development.
function Registry:RegisterProvider(provider)
    if not provider or not provider.name or not provider.enumerate then return end

    if not self.providers[provider.name] then
        self.order[#self.order + 1] = provider.name
    end
    self.providers[provider.name] = provider
    self.dirty[provider.name] = true

    for _, event in ipairs(provider.events or {}) do
        if not eventMap[event] then
            eventMap[event] = {}
            -- Not every event exists on every client build; an unknown event
            -- name would error out of RegisterEvent and take the provider with
            -- it, so failing to subscribe is treated as "this list just won't
            -- auto-refresh" rather than a load failure.
            pcall(eventFrame.RegisterEvent, eventFrame, event)
        end
        eventMap[event][provider.name] = true
    end
end

--- Mark one provider (or all of them) stale, so the next Candidates() rebuilds.
function Registry:Invalidate(name)
    if name then
        self.dirty[name] = true
    else
        for providerName in pairs(self.providers) do
            self.dirty[providerName] = true
        end
    end
end

--- Every candidate from every provider, rebuilding only the stale ones.
--
-- A provider that errors is emptied and skipped rather than allowed to break
-- the palette: one bad API call in the profession scanner should not stop you
-- finding your hearthstone. The same goes for a provider that returns anything
-- other than a list -- that's a bug in the provider, and the cost of it should
-- land on its own rows, not on the search box.
--
-- @return the shared candidate array -- callers must treat it as read-only --
--         and the generation it belongs to.
function Registry:Candidates()
    local rebuilt = false

    for _, name in ipairs(self.order) do
        local provider = self.providers[name]
        if provider and (self.dirty[name] or not self.cache[name]) then
            local ok, list = pcall(provider.enumerate)
            if not ok then
                OpenCommand:Print(("provider '%s' failed: %s"):format(name, tostring(list)))
                list = {}
            elseif type(list) ~= "table" then
                OpenCommand:Print(("provider '%s' returned %s, not a list of candidates.")
                    :format(name, type(list)))
                list = {}
            end
            -- Stamp the provider's defaults so individual providers don't have
            -- to repeat themselves on every row.
            for _, candidate in ipairs(list) do
                candidate.category = candidate.category or provider.category
                candidate.provider = name
            end
            self.cache[name] = list
            self.dirty[name] = false
            rebuilt = true
        end
    end

    if rebuilt or not self.flat then
        local all = {}
        for _, name in ipairs(self.order) do
            local list = self.cache[name]
            if list then
                for _, candidate in ipairs(list) do
                    all[#all + 1] = candidate
                end
            end
        end
        self.flat = all
        self.generation = self.generation + 1
    end

    return self.flat, self.generation
end

--- Count of cached candidates per provider, for `/oc status`.
function Registry:Stats()
    local stats, total = {}, 0
    for _, name in ipairs(self.order) do
        local n = self.cache[name] and #self.cache[name] or 0
        stats[#stats + 1] = { name = name, count = n, dirty = self.dirty[name] and true or false }
        total = total + n
    end
    return stats, total
end
