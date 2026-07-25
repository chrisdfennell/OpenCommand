--[[
    OpenCommand - Providers/Collections.lua

    Mounts, battle pets and toys you own.

    How each one fires
    ------------------
    Summoning a mount and using a toy are protected: Lua may not do either on
    its own, no matter how the call is dressed up. They only work as the
    consequence of a click on a secure button, which is what a click on a row
    and the palette's Enter key both drive. That is also why those rows go dark
    in combat -- the attributes telling the button what to do cannot be written
    while the lockdown is on.

    Two things follow that are easy to get wrong:

      * A mount is a SPELL, so the secure action is `/cast <mount name>` --
        the same thing dragging it to your action bar does. Scripting the
        summon inside a macro instead (`/run C_MountJournal.SummonByID(id)`)
        only looks equivalent: the macro system hands that text to RunScript,
        which runs it in the insecure environment, so the macro wrapper adds
        parsing and a 255-character limit without adding any privilege.

      * Companion pets are NOT protected. `C_PetJournal.SummonPetByGUID` is
        callable from ordinary Lua, so those rows use `run` and keep working
        in combat, which is what the game allows.

    Where a scripted summon is genuinely the only option -- "a random
    favourite" has no spell to cast -- the row carries both paths: the secure
    one for normal use, and `run` for when attributes are frozen. `activate`
    only calls `run` when the secure half didn't fire, so nothing doubles up.

    Size
    ----
    A well-stocked account is several hundred mounts, a thousand-odd pets and
    several hundred toys. That's most of the candidate list, and it's why the
    Registry never builds this until the palette is first opened, and why the
    matcher rejects non-matches with a linear subsequence test before it does
    anything expensive.
]]

local _, ns = ...
local OpenCommand = ns.OpenCommand
local Util = OpenCommand.Util

-- ---------------------------------------------------------------------------
-- Mounts
-- ---------------------------------------------------------------------------
local function enumerateMounts()
    if not Util.Has("C_MountJournal", "GetMountIDs") then return {} end

    local candidates = {
        {
            -- Worth its own row: the thing most people actually want is "a
            -- mount", not a particular one.
            id       = "mount:random",
            title    = "Random Favorite Mount",
            subtitle = "Mount",
            keywords = { "random", "mount", "ride", "summon" },
            icon     = "Interface\\Icons\\Ability_Mount_RidingHorse",
            weight   = 0.9,
            -- No spell to cast for "whichever one" -- summoning by ID 0 is the
            -- only way to ask for a random favourite, so this row keeps the
            -- scripted form.
            secure   = { type = "macro", macrotext = "/run C_MountJournal.SummonByID(0)" },
            run      = function()
                if C_MountJournal.SummonByID then C_MountJournal.SummonByID(0) end
            end,
        },
    }

    for _, mountID in ipairs(C_MountJournal.GetMountIDs()) do
        local name, _, icon, _, _, _, isFavorite, _, _, shouldHide, isCollected =
            C_MountJournal.GetMountInfoByID(mountID)

        if name and isCollected and not shouldHide then
            candidates[#candidates + 1] = {
                id       = "mount:" .. mountID,
                title    = name,
                subtitle = "Mount",
                keywords = { "mount" },
                icon     = icon,
                -- Favourites are the handful you actually ride; a static nudge
                -- so they win ties on the first keystroke, before there's any
                -- usage history to go on.
                weight   = isFavorite and 0.7 or 0.5,
                -- A mount IS a spell, and casting it is what dragging one to
                -- your action bar does. `/cast` is the proven path through the
                -- secure macro system; `/run C_MountJournal.SummonByID(id)`
                -- only looks equivalent -- the macro system hands that text to
                -- RunScript, which executes it in the INSECURE environment, so
                -- wrapping it in a macro buys nothing a plain `run` wouldn't
                -- and adds macro parsing and a 255-character limit on top.
                secure   = { type = "macro", macrotext = ("/cast %s"):format(name) },
                -- And the insecure path, for when attributes are frozen. The
                -- game refuses to mount in combat either way, but it says so
                -- itself rather than the click doing nothing.
                run      = function()
                    if C_MountJournal.SummonByID then C_MountJournal.SummonByID(mountID) end
                end,
            }
        end
    end

    return candidates
end

-- ---------------------------------------------------------------------------
-- Battle pets
-- ---------------------------------------------------------------------------
local function enumeratePets()
    if not Util.Has("C_PetJournal", "GetNumPets") then return {} end

    local candidates = {}
    local numPets = C_PetJournal.GetNumPets()
    local seenSpecies = {}

    for i = 1, (numPets or 0) do
        local petID, _, owned, customName, _, _, _, speciesName, icon = C_PetJournal.GetPetInfoByIndex(i)
        if owned and petID and speciesName then
            -- Duplicates of the same species are common and identical to type
            -- at; index the first of each, plus anything the user renamed
            -- (a custom name is a deliberate label and worth finding).
            local key = customName or speciesName
            if customName or not seenSpecies[speciesName] then
                seenSpecies[speciesName] = true
                candidates[#candidates + 1] = {
                    id       = "pet:" .. petID,
                    title    = key,
                    subtitle = "Pet",
                    keywords = customName and { "pet", "companion", speciesName }
                                          or { "pet", "companion" },
                    icon     = icon,
                    -- Companion pets are the one thing in this file that is
                    -- NOT protected: SummonPetByGUID is callable from ordinary
                    -- Lua. The macro this used to carry ran the same call via
                    -- /run, which the macro system executes insecurely anyway
                    -- -- so the secure wrapper cost a combat lockout and a
                    -- quoted GUID in exchange for nothing. Calling it directly
                    -- means pet rows also keep working in combat, which is
                    -- correct: the game allows that.
                    run      = function()
                        if C_PetJournal.SummonPetByGUID then
                            C_PetJournal.SummonPetByGUID(petID)
                        end
                    end,
                }
            end
        end
    end

    return candidates
end

-- ---------------------------------------------------------------------------
-- Toys
-- ---------------------------------------------------------------------------
local function enumerateToys()
    if not Util.Has("C_ToyBox", "GetToyFromIndex") then return {} end

    local candidates = {}

    -- GetToyFromIndex walks the FILTERED list -- whatever the Toy Box is
    -- currently showing. We don't touch the user's filters to widen it: a
    -- provider that silently rewrites another UI's settings is worse than one
    -- that occasionally misses a toy. `/oc refresh` after changing filters.
    local count = (C_ToyBox.GetNumFilteredToys and C_ToyBox.GetNumFilteredToys())
        or (C_ToyBox.GetNumToys and C_ToyBox.GetNumToys()) or 0

    for i = 1, count do
        local itemID = C_ToyBox.GetToyFromIndex(i)
        if itemID and itemID > 0 and PlayerHasToy and PlayerHasToy(itemID) then
            local _, name, icon = C_ToyBox.GetToyInfo(itemID)
            if name then
                candidates[#candidates + 1] = {
                    id       = "toy:" .. itemID,
                    title    = name,
                    subtitle = "Toy",
                    keywords = { "toy" },
                    icon     = icon,
                    secure   = { type = "macro",
                                 macrotext = ("/use item:%d"):format(itemID) },
                }
            end
        end
    end

    return candidates
end

OpenCommand.Registry:RegisterProvider({
    name      = "mounts",
    category  = "mount",
    events    = { "NEW_MOUNT_ADDED", "COMPANION_LEARNED" },
    enumerate = enumerateMounts,
})

OpenCommand.Registry:RegisterProvider({
    name      = "pets",
    category  = "pet",
    events    = { "NEW_PET_ADDED", "PET_JOURNAL_LIST_UPDATE" },
    enumerate = enumeratePets,
})

OpenCommand.Registry:RegisterProvider({
    name      = "toys",
    category  = "toy",
    events    = { "NEW_TOY_ADDED", "TOYS_UPDATED" },
    enumerate = enumerateToys,
})
