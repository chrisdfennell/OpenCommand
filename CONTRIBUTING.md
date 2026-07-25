# Contributing to OpenCommand

Thanks for looking. This is a small addon with a deliberately small set of
rules; almost everything else is negotiable.

## The two rules

**1. `Core/Matcher.lua` and `Core/Ranker.lua` stay pure.** No `C_*`, no
`GetTime`, no frames, no `require` of anything WoW-facing. They take strings
and tables and return numbers and order. That purity is the only reason the
ranking is testable outside the game, and it is worth more than any
convenience it costs.

**2. A `secure` resolver must not do anything.** The palette arms every visible
row on every keystroke, so a resolver runs dozens of times for each time a user
actually picks something. It answers *"what would this row do?"* — it does not
do it, and it does not write anything down. Anything a candidate wants to
remember about being chosen goes in `commit`, which only the fired row gets.

Everything below is detail.

## Running the tests

Three ways, in increasing order of authority.

```powershell
# 1. Fast loop. Finds lua-language-server (sumneko Lua extension) or any lua on PATH.
pwsh -File tools\run-tests.ps1
pwsh -File tools\run-tests.ps1 -Suite matcher
pwsh -File tools\run-tests.ps1 -Detailed     # every assertion, not just failures
pwsh -File tools\run-tests.ps1 -Check        # also static-check the whole addon
pwsh -File tools\run-tests.ps1 -CheckOnly    # static check alone
```

```sh
# 2. Any platform with a Lua interpreter.
OC_ROOT="$PWD/" lua tools/harness.lua
OC_ROOT="$PWD/" OC_SUITE=ranker OC_VERBOSE=1 lua tools/harness.lua
```

```
# 3. The authority. WoW runs Lua 5.1; the local loop probably doesn't.
/oc test
/oc test -v
/oc test matcher
```

CI runs #2 on Lua 5.1 and 5.4 for every push and pull request. A green CI means
the logic holds; it does not mean the addon loads, and it cannot tell you
whether a protected action fired. Anything touching `UI/Palette.lua`, a
provider, or the secure path needs a live client before it's done.

### Where the assertions live

`Dev/InGameTests.lua`, and nowhere else. Two copies drift, and the copy that
drifts is always the one you weren't looking at.

Most assertions are **relational** — "this match must beat that one" — rather
than exact numbers. The tuning constants are meant to be adjustable; what must
not change is the ordering they produce. A test pinning `0.8254` would fail the
next time someone nudges `BONUS_WORD` and would tell you nothing about whether
the palette got worse.

## Adding a provider

This is the main extension point, and it is meant to be boring: one new file
under `Providers/`, one new line in `OpenCommand.toc`. Nothing else changes.

```lua
local _, ns = ...
local OpenCommand = ns.OpenCommand
local Util = OpenCommand.Util

local function enumerate()
    -- Never assume an API exists. A missing one should cost this category,
    -- not the whole palette.
    if not Util.Has("C_Something", "GetThings") then return {} end

    local candidates = {}
    for _, thing in ipairs(C_Something.GetThings()) do
        candidates[#candidates + 1] = {
            id       = "thing:" .. thing.id,   -- stable across reloads and patches
            title    = thing.name,
            subtitle = "Thing",
            keywords = { "thing", "widget" },
            icon     = thing.icon,
            run      = function() DoTheThing(thing.id) end,
        }
    end
    return candidates
end

OpenCommand.Registry:RegisterProvider({
    name      = "things",              -- unique
    category  = "thing",               -- default category for its rows
    events    = { "THINGS_UPDATED" },  -- what makes this list stale
    enumerate = enumerate,
})
```

Then add `Providers\Things.lua` to the providers block of `OpenCommand.toc`.

### The candidate contract

| Field | |
| --- | --- |
| `id` | **Required.** Stable and unique. Usage is filed under it, so it has to survive a reload and a patch: `mount:1234` is fine, `mount:7` (an index into a list that reorders) is not. |
| `title` | **Required.** The primary text — what the user is typing at. |
| `subtitle` | Source or category label. Matchable at a discount and one tier down. |
| `keywords` | Extra searchable words. Same discount. This is where "what people actually call it" goes. |
| `category` | For sigil filtering. Defaults to the provider's. Not itself matched. |
| `weight` | Static priority, tie-break only. Default `0.5`. |
| `icon` | Texture path or file ID. |
| `run` | Ordinary Lua: opening a panel, calling a handler. Safe any time, including combat. |
| `secure` | A table of secure-button attributes, or a function returning one. The **only** way protected actions (casting, summoning, using an item) can fire. |
| `commit` | Optional. Called once, on the row the user actually fired. Where a candidate records that it was chosen. |

A candidate with neither `run` nor `secure` is inert; don't produce one.

### Things that will bite you

- **`enumerate` is called lazily** — never on login, only when the palette is
  about to need the list and the provider is dirty. Don't move work earlier.
- **Return a table, always.** A provider that throws is emptied and skipped
  with a message; one that returns a non-table is too, but it's still a bug in
  the provider.
- **Events are per-provider.** A `BAG_UPDATE` must not cost a rebuild of the
  settings tree. Subscribe to what actually makes *your* list stale.
- **Prefer the coalesced event.** `BAG_UPDATE_DELAYED`, not `BAG_UPDATE`.
- **Item data is asynchronous.** A `nil` name means "ask again later", not "no
  such item". Skip the row; the next rebuild picks it up.

## Style

The code is heavily commented, and not in the usual way: comments explain
**why a decision was made**, especially where the obvious approach is wrong.
`-- increment i` is noise; *"greedy matching gets this wrong, here's the case"*
is the point. If you find yourself writing something subtle, the reason it's
subtle is the thing to write down.

Otherwise: 4 spaces, no tabs. `local` everything. Lua **5.1** — no `goto`, no
integer division, no bitwise operators, no `table.move`. Follow the file you're
editing.

## Pull requests

- One concern per PR.
- `pwsh -File tools\run-tests.ps1 -Check` passes.
- New behaviour in the pure modules comes with assertions in
  `Dev/InGameTests.lua`.
- Say whether you tested it in a live client, and on which flavour. "Not tested
  in-game" is a perfectly acceptable answer — it just tells the reviewer what
  to check.
- Update `CHANGELOG.md` under `Unreleased`.

## Cutting a release

Maintainers only.

1. Bump `## Version:` in `OpenCommand.toc`.
2. Move the `Unreleased` block in `CHANGELOG.md` under a `## [X.Y.Z] - DATE`
   heading and update the link definitions at the bottom.
3. Tag and push:

   ```sh
   git tag -a vX.Y.Z -m "X.Y.Z"
   git push origin vX.Y.Z
   ```

The `Release` workflow verifies the tag matches the TOC version *before*
publishing anything — a mismatch ships an addon that reports the wrong version
in-game and nothing downstream notices — then builds the zip, attaches it to a
GitHub release, and uploads to whichever of CurseForge, Wago and WoWInterface
you have added a token for. A missing token silently skips that site.

To check a package without publishing, run the workflow manually from the
Actions tab and leave **dry run** ticked. It attaches the zip to the run and
prints its contents in the job summary.

What ships is decided by `.pkgmeta`, not by the workflow: `Dev/`, `tools/`,
`docs/` and the repository furniture are stripped, and the `.toc` line loading
the test suite goes with them via the `#@do-not-package@` markers. If you add a
folder that shouldn't ship, add it to `ignore` there.

## Reporting a bug

`/oc status` and the output of `/oc test` are worth ten paragraphs. Include
your client flavour and build, and whether you're running any addon that also
touches the minimap or the settings panel.
