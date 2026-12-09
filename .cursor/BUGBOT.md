# Bugbot & Autofix Instructions

## Regression Tests for Fixes
- Whenever Bugbot Autofix fixes a bug in `Sources/Toolbox/**`, it must also add or update a unit test in the corresponding `Tests/ToolboxTests/*Tests.swift` file that reproduces the bug and verifies the fix.
- If a fix changes existing behavior covered by a test, update or replace the conflicting test in the same commit rather than leaving broken tests behind.
- When reviewing a PR that fixes a bug or adds non-trivial logic in `Sources/Toolbox/**` with no matching test changes in `Tests/ToolboxTests/**`, flag the missing test coverage.

## Toolbox Test Rules (SwiftLint-enforced)
Every test added or edited under `Tests/ToolboxTests/**` must follow these rules:
- Never force-unwrap (`!`) — use `try XCTUnwrap(...)`.
- Never use literal integer subscripts (`array[0]`) — use `try XCTUnwrap(array.first)` or `try array.element(at: index)`.
- Never touch `NSPasteboard.general` — inject `makeScratchPasteboard()` from `TestSupport.swift`.
- Never call `Task.sleep` — use `waitUntil` or `pause(for:because:)` from `TestSupport.swift`.
- Never call `UserDefaults(suiteName:)` — use `makeScratchDefaults()` from `TestSupport.swift`.
- Never write into `~/Downloads` or the real Vault — use temporary directories and `lockAfterTest(model)` / `makeDoor` / `makeOpenDoor` from `VaultTestDoors.swift`.
- Keep lines under 200 characters and files under 750 lines.
