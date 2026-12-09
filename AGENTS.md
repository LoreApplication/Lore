# Instructions for coding agents working on Lore

These rules apply to every AI coding agent on this repo: Claude Code, Cursor / Grok Build agents, the Slack "Build" bot, and anyone's personal agents.

## Testing rules (required on every PR)

1. **Every feature PR adds tests** for its new logic. **Every bug fix adds a regression test** that fails before the fix and passes after.
2. **Run the full test suite before marking a PR ready**, and put the result (pass count) in the PR description.
3. **Red means stop.** A failing test blocks the merge. Never delete, skip, or loosen a test just to get green. Fix the code, or explain in the PR why the test itself was wrong.
4. **Keep tests offline and secret-free.** No network calls, no live Supabase, no real user data, no credentials, keys, or tokens in test files.
5. **Tests touch only test files** unless a small change is needed to make code testable. Call that out in the PR.
6. **Keep tests fast.** Prefer plain XCTest unit tests of logic over UI tests. The whole suite should run in about a minute.

## How to run the tests

Tests live in `LoreAppTests/` and run in CI (`.github/workflows/swift.yml`) on every PR. To run them locally, use Xcode (Product > Test, or Cmd+U) or:

```sh
xcodebuild test \
  -project LoreApp.xcodeproj \
  -scheme LoreApp \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  CODE_SIGNING_ALLOWED=NO
```

(Use any installed iPhone simulator name.)

## Other repo rules

- Work on a feature branch and open a PR. Never push to `main` or force-push shared branches.
- Database changes go in `supabase/migrations/` as a new timestamped file. Never edit an applied migration, and never apply SQL to the live database from an agent run.
- LoreAppTests is a synchronized folder: just drop new test files in it, no project file edits.
