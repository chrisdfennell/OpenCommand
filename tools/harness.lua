--[[
    OpenCommand - tools/harness.lua

    Runs Dev/InGameTests.lua outside WoW. Driven by tools/run-tests.ps1, which
    finds a Lua runtime and sets the environment variables below; you shouldn't
    need to invoke this directly.

        OC_ROOT     project root, with a trailing slash (required)
        OC_SUITE    "matcher" | "ranker" | "all"  (default all)
        OC_VERBOSE  "1" to print every passing assertion

    Why this can work at all
    ------------------------
    Core/Matcher.lua and Core/Ranker.lua are deliberately pure -- they touch no
    WoW global -- so the only things standing between them and a plain Lua
    interpreter are the three stubs below: a chat frame to print into, and the
    two OpenCommand methods that Dev/InGameTests.lua calls (Print, to report the
    summary, and RegisterCommand, to hang /oc test off).

    This is a fast feedback loop, NOT the authority. The runtime here is
    whatever the driver found (currently Lua 5.5, via the sumneko language
    server); WoW's is 5.1. Confirm with `/oc test` in-game before calling a
    matcher or ranker change done.
]]

local ROOT = os.getenv("OC_ROOT")
if not ROOT or ROOT == "" then
    io.stderr:write("harness: OC_ROOT is not set\n")
    os.exit(2)
end

-- ---------------------------------------------------------------------------
-- WoW stubs
-- ---------------------------------------------------------------------------

--- Strip WoW colour escapes; a terminal renders them as noise.
local function decolour(s)
    s = tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    return s
end

DEFAULT_CHAT_FRAME = {
    AddMessage = function(_, msg) print(decolour(msg)) end,
}

local OpenCommand = {}
_G.OpenCommand = OpenCommand

-- Mirrors Core/OpenCommand.lua's signature: space-separated tostring of everything.
function OpenCommand:Print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    print("OpenCommand " .. decolour(table.concat(parts, " ")))
end

OpenCommand.commands = {}
function OpenCommand:RegisterCommand(name, help, handler)
    self.commands[name] = { help = help, handler = handler }
end

-- ---------------------------------------------------------------------------
-- Load the modules under test
--
-- Order matters exactly as it does in the .toc: Ranker looks for
-- _G.OpenCommand.Matcher at load time. Each file is called with the (addonName,
-- ns) varargs WoW hands every addon file.
-- ---------------------------------------------------------------------------
local FILES = { "Core/Matcher.lua", "Core/Ranker.lua", "Dev/InGameTests.lua" }

for _, path in ipairs(FILES) do
    local chunk, err = loadfile(ROOT .. path)
    if not chunk then
        io.stderr:write(("harness: could not load %s: %s\n"):format(path, tostring(err)))
        os.exit(2)
    end
    local ok, loadErr = pcall(chunk, "OpenCommand", {})
    if not ok then
        io.stderr:write(("harness: error running %s: %s\n"):format(path, tostring(loadErr)))
        os.exit(2)
    end
end

if not OpenCommand.RunTests then
    io.stderr:write("harness: Dev/InGameTests.lua did not expose RunTests\n")
    os.exit(2)
end

-- ---------------------------------------------------------------------------
-- Go
-- ---------------------------------------------------------------------------
local suite = os.getenv("OC_SUITE")
if suite == "" then suite = nil end

local _, failed = OpenCommand.RunTests(suite, os.getenv("OC_VERBOSE") == "1")
os.exit(failed == 0 and 0 or 1)
