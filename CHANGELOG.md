# Changelog

All notable changes to OpenCommand are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- Selecting a recipe row no longer leaves a pending jump behind. The secure
  resolver in `Providers/Professions.lua` recorded "the user wants this recipe"
  while it was merely being *armed* — which happens for every visible row on
  every keystroke — so opening any profession window later could throw you at a
  recipe you never picked. Resolvers are now required to be free of side
  effects, and the new `commit` hook runs only on the row actually fired.
- A provider returning something other than a list no longer takes the whole
  palette down with it. `Registry:Candidates()` now treats it the same way it
  treats a provider that errors: empty that source, say so, carry on.

### Changed

- Matching runs on byte arrays rather than per-character string slicing, which
  is ~2x faster over a realistic candidate list and produces byte-identical
  scores, shapes and highlight positions.
- Each keystroke now searches only what matched the previous one. Subsequence
  matching is monotonic — extending a query can never *add* a match — so
  re-scanning the full candidate list on every character was work with a
  guaranteed empty result. Typing a five-letter word over ~5000 candidates went
  from ~222 ms to ~62 ms end to end.
- `Registry:Candidates()` caches the flattened candidate list and returns a
  generation counter alongside it, instead of rebuilding a several-thousand
  element array on every keystroke.

### Added

- `candidate.commit`, called once on the row the user actually fired.
- Assertions covering the monotonicity that incremental search depends on, at
  both the matcher and ranker level: 128 total, up from 112.
- Repository scaffolding — README, contributing guide, license, CI, issue and
  pull request templates.

## [0.1.0] - 2026-07-24

Initial version.

### Added

- Command palette bound to `Ctrl+Space`, with `/oc` and `/oc <text>` as
  equivalents.
- Fuzzy matching with a positional scoring model: word starts, CamelCase
  boundaries and separators are worth more than mid-word characters, and runs
  of adjacent characters beat scattered ones.
- Tiered ranking — exact, prefix, word, fuzzy — with frecency breaking ties
  only inside a tier, so usage can never move a row across a boundary.
- Category sigils: `>` commands, `@` settings, `#` items, `!` macros, and `/`
  for commands with the slash kept.
- Providers for slash commands, macros, mounts, battle pets, toys,
  hearthstones, bag items, settings pages, addon launchers, professions and
  recipes, and the Group Finder.
- Secure-button wiring so protected actions — mounts, toys, items, macros —
  actually fire, with in-combat rows dimmed and labelled rather than silently
  doing nothing.
- Per-character usage history and per-account preferences, with pruning.
- In-game self-tests via `/oc test`, and an out-of-game harness.

[Unreleased]: https://github.com/chrisdfennell/OpenCommand/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/chrisdfennell/OpenCommand/releases/tag/v0.1.0
