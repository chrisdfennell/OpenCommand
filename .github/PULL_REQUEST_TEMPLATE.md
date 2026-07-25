## What this changes

<!-- One or two sentences. If it fixes an issue, "Fixes #123". -->

## Why

<!-- The reasoning, especially if the obvious approach was wrong. This is the
     part that ends up as a comment in the code. -->

## Testing

- [ ] `pwsh -File tools\run-tests.ps1 -Check` passes
- [ ] New behaviour in `Core/Matcher.lua` or `Core/Ranker.lua` has assertions in `Dev/InGameTests.lua`
- [ ] Tested in a live client — flavour and build: <!-- e.g. retail 11.2.0 -->

"Not tested in-game" is a fine answer. It just tells the reviewer what to check.

## Checklist

- [ ] `Core/Matcher.lua` and `Core/Ranker.lua` still touch no WoW API
- [ ] Any `secure` resolver added or changed is free of side effects
- [ ] `CHANGELOG.md` updated under `Unreleased`
- [ ] A new provider is registered in `OpenCommand.toc`
