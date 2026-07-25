# Working notes

Context for anyone — human or agent — changing this addon. Conventions live in
[CONTRIBUTING.md](CONTRIBUTING.md); this file is the shorter, sharper list of
what will surprise you.

## The shape of it

```
Core/Matcher.lua    PURE. No WoW globals. Strings in, 0..1 out.
Core/Ranker.lua     PURE. No WoW globals. Candidates + query in, order out.
Core/Registry.lua   The seam. Everything above knows strings; everything below knows WoW.
Providers/*.lua     WoW APIs. One file per source, self-registering.
UI/Palette.lua      The box, and the secure wiring that lets it act.
```

Load order is set by `OpenCommand.toc` and it matters: `Ranker` looks for
`Matcher` at load time, providers need `Registry` and `Util`, `UI` needs all of
it. Adding a provider means adding a file **and** a `.toc` line.

## What must be confirmed in a live client

Everything in `Core/` is covered by `/oc test` and by CI. These are not, and no
amount of local green tells you anything about them:

1. **Which Enter route actually carries a protected action.** While an EditBox
   has focus it eats every keystroke, so a keybinding cannot fire — which is
   why you can't cast while typing in chat. `UI/Palette.lua` wires up both
   plausible routes at once: an override binding mapping ENTER to a click on a
   hidden secure button, and the EditBox's own `OnEnterPressed`. `activate` is
   idempotent within `RECENT_WINDOW` so that if both fire, the action happens
   once. **Which one delivers the protected case is unverified.** If mounts and
   toys fire but macros don't, or the reverse, start here.

2. **That the addon loads at all.** A syntax error in a provider means the
   client refuses the folder. `tools\run-tests.ps1 -Check` and the `static` CI
   job catch this; the test suite does not.

3. **Anything a provider enumerates.** The APIs differ across flavours and
   move between expansions. `Util.Has` exists so a missing API costs one
   category instead of the whole palette — use it rather than assuming.

## Traps

- **`secure` resolvers run constantly.** Every visible row is armed on every
  keystroke, so a function-valued `secure` is called dozens of times per real
  selection. It must be free of side effects. Use `commit` — called once, on
  the fired row — for anything a candidate wants to remember. This was a real
  bug: a recipe row recorded "the user wants this" while merely being armed,
  and you would open a profession hours later and be thrown at it.

- **Lua 5.1.** WoW's runtime. No `goto`, no `//`, no bitwise operators, no
  `table.move`, no integer/float distinction. The local test loop probably runs
  5.5 via `lua-language-server`, which will happily accept things the client
  won't; CI runs 5.1 for exactly this reason.

- **The matcher is hot.** It runs across every candidate on every keystroke.
  It works on byte arrays and reuses module-level scratch tables rather than
  allocating per call — safe only because nothing in it is reentrant. Keep it
  that way.

- **Narrowing assumes monotonicity.** `UI.Refresh` searches only what matched
  the previous keystroke. That is sound because extending a query can never add
  a match — asserted in `Dev/InGameTests.lua` under "extending a query only
  narrows" and "rank: narrowing". If matching ever stops being a pure
  subsequence test, that optimization has to go with it.

- **`Registry:Candidates()` returns a shared array.** Callers must not mutate
  it. It also returns a generation counter; anything deriving a list from it
  has to check that counter before trusting the derived list.

- **Ids are persisted.** Usage is filed under `candidate.id` and lives in
  SavedVariables, so an id has to survive a reload and a patch. Changing an
  id format silently orphans everyone's history.

## Testing

```powershell
pwsh -File tools\run-tests.ps1           # fast loop
pwsh -File tools\run-tests.ps1 -Check    # + static check (catches load failures)
```

```
/oc test          # the authority: WoW's own 5.1 runtime
/oc status        # what actually got indexed
```

Assertions live only in `Dev/InGameTests.lua`. They are deliberately
**relational** — "this must beat that" — because the tuning constants are meant
to be adjustable and the ordering is what must not change. Don't pin exact
scores.
