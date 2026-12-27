# OpenCommand

[![Downloads, newest release, stars and license](https://chrisdfennell.github.io/img/badges/repo/OpenCommand.svg)](https://github.com/chrisdfennell/OpenCommand/releases)

[![tests](https://github.com/chrisdfennell/OpenCommand/actions/workflows/tests.yml/badge.svg)](https://github.com/chrisdfennell/OpenCommand/actions/workflows/tests.yml)
![interface 120007](https://chrisdfennell.github.io/img/badges/made/interface-120007.svg)

A command palette for World of Warcraft. **Ctrl+Space, type, act.**

Every mount, macro, settings page, slash command, bag item and addon button in
the game behind one keystroke and four characters — so you stop hunting the
minimap ring for a 16-pixel icon you half recognise.

```
┌────────────────────────────────────────────────────────────────┐
│  > nmpl                                                        │
├────────────────────────────────────────────────────────────────┤
│  ▣  Names                                Settings > Interface  │
│  ▣  Nameplates                                       Settings  │
│  ▣  Name and Guild                       Settings > Interface  │
│  ▣  Manipulate Time                                      Toy   │
│                                                                │
│  4 of 5231 · up/down select · enter run · tab complete · esc   │
└────────────────────────────────────────────────────────────────┘
```

The lit characters are exactly where the score was earned, so when a row looks
like a strange match, the highlight shows you what it thought you meant.

## What it searches

| Source | What you get |
| --- | --- |
| **Addon buttons** | Every LibDataBroker launcher and stray minimap button, by name. Hide the ring. |
| **Settings** | Blizzard calls it "Names"; you call it nameplates. Human words are mapped onto Blizzard's nouns by hand, because no API has them. |
| **Collections** | Mounts, battle pets and toys. Favourites get a nudge so they win ties before you have any history. |
| **Macros** | Indexed by their **body**, not just their name — "flight" finds the macro you called "Druid 2". |
| **Commands** | Every slash command registered by the game or any loaded addon, shortest alias first. |
| **Bags** | Deduplicated by item, with a stack count. Item type and subtype come along as keywords, so "potion" finds your potions. |
| **Professions** | Every recipe you know, cached per character. Picking one with the window shut casts the profession and jumps straight to it. |
| **Hearthstones** | One row that fires whichever of your hearth toys you own. Detected by name, so next expansion's works on day one. |
| **Group Finder** | Tabs, random slots and specific dungeons. Opens the panel with the dungeon picked — it does not press Join. |

## Install

No dependencies. Drop the folder in and restart the client:

```
Windows   World of Warcraft\_retail_\Interface\AddOns\OpenCommand\
macOS     /Applications/World of Warcraft/_retail_/Interface/AddOns/OpenCommand/
```

Or from a clone:

```sh
git clone https://github.com/chrisdfennell/OpenCommand.git
```

The folder must be named `OpenCommand` and contain `OpenCommand.toc`.

## Using it

| | |
| --- | --- |
| `Ctrl+Space` | Open the palette. Claimed on first login **only if nothing else holds it** — an existing binding is never taken. Rebind under Key Bindings → OpenCommand. |
| `/oc` | The same thing, from a macro or a chat line. |
| `/oc flight` | Opens with "flight" already typed. |
| `/oc help` | Every registered subcommand. |
| `/oc status` | What got indexed, per provider, and what's gone stale. |
| `/oc refresh` | Rebuild every candidate list — after changing your Toy Box filters, say. |
| `/oc test` | Run the self-tests in-game. |

Inside the box: **up/down** select, **enter** run, **tab** complete to the
selected row, **esc** close.

A leading sigil scopes the search when the name alone is too generic:

| Sigil | Scope | Example |
| --- | --- | --- |
| `>` | commands | `>reload` |
| `@` | settings | `@raid` finds Raid Frames, not raid-flagged items |
| `#` | items | `#flask` |
| `!` | macros | `!interrupt` |
| `/` | commands, slash kept | `/cs shop` also offers to run exactly that |

## Why the ranking works the way it does

The failure mode of every "smart" launcher is that it learns. You type four
characters on Tuesday and get one thing, type the same four on Friday and get
another, because something else got popular in between. The moment that
happens, muscle memory is worthless.

So usage is **never added into the score**. Ranking is tiered, and the tiers
are strict:

```
exact  >  prefix  >  word  >  fuzzy
```

No amount of history moves a fuzzy match above a prefix one. Frecency only
breaks ties *within* a tier — which is where it belongs, and where "the mount
you actually ride" wins over the four hundred you don't. Below that the
comparator keeps going all the way down to `id`, so the order is total: two
runs over the same data produce the same list, and rows never shuffle under the
cursor between keystrokes.

## Development

The matching and ranking are pure Lua that touch no WoW API, so the thing the
addon lives or dies by — *did the right row land on top?* — is testable outside
the game.

```powershell
pwsh -File tools\run-tests.ps1              # the whole suite
pwsh -File tools\run-tests.ps1 -Suite ranker
pwsh -File tools\run-tests.ps1 -Detailed    # print every assertion
pwsh -File tools\run-tests.ps1 -Check       # + static-check the whole addon
```

There is no `lua.exe` requirement: the runner finds the `lua-language-server`
binary that ships with the sumneko Lua extension and drives it as an
interpreter. If a real Lua is on `PATH` it prefers that, being closer to WoW's
5.1. On any platform with Lua installed you can skip the wrapper:

```sh
OC_ROOT="$PWD/" lua tools/harness.lua
```

CI runs the same assertions on Lua 5.1 and 5.4. The last word is still
`/oc test` in a live client — see [CONTRIBUTING.md](CONTRIBUTING.md).

### Layout

```
Core/
  OpenCommand.lua   bootstrap: namespace, SavedVariables, slash dispatch, binding
  Matcher.lua       PURE. scores a query against one string, 0..1
  Ranker.lua        PURE. orders candidates: tiers first, frecency inside a tier
  Registry.lua      the seam: providers, lazy per-provider cache, invalidation
  Util.lua          WoW-facing helpers shared by providers
Providers/          one file per candidate source; each registers itself
UI/Palette.lua      the box, and the secure-button wiring that makes it act
Dev/InGameTests.lua the assertions, runnable in-game via /oc test
tools/              test runner and the out-of-game harness
```

Adding a category means adding one file to `Providers/` and one line to the
`.toc`. Nothing else changes. The recipe is in
[CONTRIBUTING.md](CONTRIBUTING.md#adding-a-provider).

## Contributing

Issues and pull requests are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md)
for how to run the tests, what the candidate contract is, and the two rules
that matter (keep `Core/Matcher.lua` and `Core/Ranker.lua` pure; keep secure
resolvers free of side effects).

## License

[MIT](LICENSE) © Chris Fennell
