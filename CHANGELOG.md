# Changelog

All notable changes to OpenCommand are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

<!-- Add entries under Unreleased as you go. When cutting a release, move them
     under a "## [X.Y.Z] - YYYY-MM-DD" heading, add the link definition at the
     bottom, and bump "## Version:" in OpenCommand.toc to match the tag --
     the Release workflow refuses to publish if those two disagree.
     Headings, in order: Added, Changed, Deprecated, Removed, Fixed, Security.
     Only use the ones you need. -->

## [Unreleased]

### Fixed

- Mount rows now cast the mount's own spell (`/cast <name>`) rather than
  scripting the summon inside a macro. `/run C_MountJournal.SummonByID(id)`
  only looked equivalent: the macro system hands that text to `RunScript`,
  which executes it in the insecure environment, so the macro wrapper added
  parsing and a 255-character limit without adding the privilege the summon
  needs. Casting the spell is what dragging a mount to your action bar does.

### Changed

- Battle pet rows summon through `run` instead of a secure macro.
  `C_PetJournal.SummonPetByGUID` is callable from ordinary Lua, and the macro
  that wrapped it ran the same insecure call via `/run` — so the wrapper cost a
  combat lockout and a quoted GUID in exchange for nothing. Pet rows now also
  work in combat, which the game allows.
- The random-favourite mount row, which has no spell to cast, keeps its
  scripted summon but gains an insecure fallback for when attributes are
  frozen.

## [0.1.0] - 2026-07-25

First public release.

### Added

- Command palette bound to `Ctrl+Space`, with `/oc` and `/oc <text>` as
  equivalents. The binding is claimed on first login only if nothing else holds
  it — an existing binding is never taken.
- Fuzzy matching with a positional scoring model: word starts, CamelCase
  boundaries and separators are worth more than mid-word characters, and runs
  of adjacent characters beat scattered ones. Matched characters are
  highlighted at the exact positions the score was earned on.
- Tiered ranking — exact, prefix, word, fuzzy — with frecency breaking ties
  only inside a tier, so usage can never move a row across a boundary and the
  target never moves out from under muscle memory.
- Category sigils: `>` commands, `@` settings, `#` items, `!` macros, and `/`
  for commands with the slash kept.
- Providers for slash commands, macros, mounts, battle pets, toys,
  hearthstones, bag items, settings pages, addon launchers, professions and
  recipes, and the Group Finder. Each is enumerated lazily — nothing runs at
  login — and invalidated only by the events that affect it.
- Secure-button wiring so protected actions — mounts, toys, items, macros —
  actually fire, with in-combat rows dimmed and labelled rather than silently
  doing nothing.
- Per-character usage history and per-account preferences, with pruning.
- `/oc status` (what got indexed, per provider) and `/oc refresh` (rebuild every
  candidate list).
- 128 self-tests via `/oc test`, an out-of-game harness, and CI running the same
  assertions on Lua 5.1 and 5.4 alongside a static check.

### Notes

The matching core was reworked before this release rather than after it, so
there is no earlier version to compare against. For the record: scoring runs on
byte arrays rather than per-character string slicing, and each keystroke
searches only what matched the previous one — extending a query can never add a
match, which is asserted rather than assumed. Together those took typing a
five-letter word over ~5000 candidates from ~222 ms to ~62 ms.

[Unreleased]: https://github.com/chrisdfennell/OpenCommand/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/chrisdfennell/OpenCommand/releases/tag/v0.1.0
