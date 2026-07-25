# Addon listing copy

Paste-ready description for CurseForge, Wago, WoWInterface or a release post.
Keep it in sync with `README.md` when the feature list changes.

---

## Short description (one line)

> A command palette for WoW. Ctrl+Space, type, act — mounts, macros, settings
> pages, slash commands, bag items and addon buttons in one search box.

## Tagline alternatives

- Everything in the game, four keystrokes away.
- Stop hunting the minimap ring.
- Ctrl+Space. Type. Done.

---

## Full description

**OpenCommand puts every mount, macro, settings page, slash command, bag item
and addon button in the game behind one keystroke and four characters.**

Press `Ctrl+Space`, type a few letters, hit Enter. That's the whole addon.

### It finds things by how you actually remember them

The matching is fuzzy in the way a good editor's file finder is fuzzy — not
"contains the letters somewhere", but a real scoring model that knows the
difference between a character at the start of a word and one buried in the
middle of it:

- `nmpl` → **Nameplates**
- `gf` → **Group Finder**
- `flfm` → **Flight Form**
- `cs` → **/cs**, your Coinsmith command

The matched characters light up in the row, so when something unexpected comes
back you can see exactly what it thought you meant.

### It never moves the target

Every "smart" launcher eventually learns its way into being useless: you type
four characters on Tuesday and get one thing, type the same four on Friday and
get something else, because the ranking drifted underneath you.

OpenCommand never adds usage into the score. Ranking is strictly tiered —
exact beats prefix beats word beats fuzzy — and no amount of history moves a
row across a tier. Your habits only break ties *inside* a tier, which is where
"the mount you actually ride" wins over the four hundred you don't.

Type four characters, hit Enter, get the thing you got yesterday.

### What it searches

- **Addon buttons** — every LibDataBroker launcher and stray minimap button, by
  name. Once you can type "Details", you can hide the ring entirely.
- **Settings pages** — Blizzard calls the panel "Names"; you call it
  nameplates, health bars, enemy names. All of them work.
- **Mounts, battle pets and toys** — several thousand rows, four keystrokes.
- **Macros** — searched by their *contents*, not just their name. Typing
  "flight" finds the macro you called "Druid 2".
- **Slash commands** — every one registered by the game or any addon you have
  loaded. `/cs shop` runs exactly as typed, arguments and all.
- **Bag items** — deduplicated with a stack count, and searchable by item type,
  so "potion" finds your potions.
- **Professions and recipes** — every recipe you know, cached per character.
  Pick one with the window closed and it casts the profession, then jumps
  straight to the recipe.
- **Hearthstones** — one row that fires whichever of your hearth toys you own.
- **Group Finder** — tabs, random slots and specific dungeons. It opens the
  panel with the dungeon picked; the Join click stays yours, because queueing
  from addon code taints Blizzard's frames and you'd pay for it later.

### Scoping

A leading sigil narrows the search when the name alone is too generic:

- `>` commands
- `@` settings — `@raid` finds Raid Frames, not forty raid-flagged items
- `#` items
- `!` macros
- `/` commands, with the slash kept

### Built to stay out of the way

- **Nothing runs at login.** Sources are enumerated the first time you open the
  palette, then cached, and rebuilt only by the events that actually affect
  them. A bag update doesn't rebuild the settings tree.
- **Protected actions genuinely work.** Mounts, toys, items and macros are
  things addons may not do directly — every row is a secure button, armed
  before you press Enter.
- **Honest in combat.** Rows that can't be armed are dimmed and labelled
  instead of silently doing nothing. Addon buttons and settings keep working.
- **Never steals your keybind.** Ctrl+Space is claimed on first login only if
  nothing else holds it.
- **Tested.** 128 assertions, runnable in-game with `/oc test`.

### Commands

| | |
| --- | --- |
| `Ctrl+Space` | Open the palette |
| `/oc` | Same, from a macro or chat |
| `/oc flight` | Opens pre-filled |
| `/oc help` | Every subcommand |
| `/oc status` | What got indexed |
| `/oc refresh` | Rebuild every list |
| `/oc test` | Run the self-tests |

No dependencies. No configuration required.

Source, issues and pull requests:
https://github.com/chrisdfennell/OpenCommand

---

## Release notes template

```
## OpenCommand X.Y.Z

<one line on the headline change>

**Fixed**
- ...

**Changed**
- ...

**Added**
- ...

Full changelog: https://github.com/chrisdfennell/OpenCommand/blob/main/CHANGELOG.md
```
