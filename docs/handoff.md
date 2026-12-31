# Handoff

Status as of 2026-12-30.

## Where things stand

| Area | State |
|---|---|
| `Packages/WiFiMapperCore` | Tested: 114 tests in 27 suites. Includes the building blocks for Find mode (`Emitters/`). |
| `App/` on iPhone and iPad | Builds on Xcode 27.3 with no warnings, and every screen draws on sample data in the simulator. The camera screens (scan, AR survey) have never run on a device. |
| `AppTests/` | 9 tests pass. |
| Mac app, Find mode | Designed (`design.md`, Find mode and platforms), not started. |
| Release | Through a shared private pipeline (ADR-7). First TestFlight build pending. |
| Companion Shortcut | Not built. `ShortcutRunner.installURL` is `nil` until it is (see `shortcut.md`). |
| App icon | Generated placeholder. |

## Next steps, in order

1. First iPhone and iPad build on TestFlight.
2. **Device spikes (owner, LiDAR iPhone via TestFlight):** the checks in `architecture.md`, To confirm on a device. The first one, that Get Network Details still returns RSSI, gates everything signal-related on iPhone.
3. Mac app, then Find mode.
4. Build the Shortcut on the device, share it via iCloud, and put the link in `ShortcutRunner.installURL`.
5. Work through the device end-to-end list in `design.md`, Verification.

## Docs

- `design.md`: the full v1 design and milestones, plus Find mode and platforms.
- `architecture.md`: decisions as built (ADRs), build setup, and open device questions.
- `shortcut.md`: how to build the companion Shortcut.
