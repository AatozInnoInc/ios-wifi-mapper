# Handoff

Status as of 2026-12-31.

## Where things stand

| Area | State |
|---|---|
| `Packages/WiFiMapperCore` | Tested: 115 tests in 27 suites. Includes the building blocks for Find mode (`Emitters/`). |
| `App/` on iPhone and iPad | On TestFlight. Builds on Xcode 27.3 with no warnings, and every screen draws on sample data in the simulator. The camera screens (scan, AR survey) have never run on a device. |
| `App/` on the Mac | Built and tested (ADR-8). A live measurement in the sandboxed app gave dBm, band, router ping and speeds. Nobody has walked a building with it yet. |
| `AppTests/` | 10 tests pass on the simulator, 11 on the Mac. |
| Find mode | Designed (`design.md`, Find mode and platforms), not started. |
| Release | Through a shared private pipeline (ADR-7). |
| Companion Shortcut | Not built. `ShortcutRunner.installURL` is `nil` until it is (see `shortcut.md`). |
| App icon | Generated placeholder. |

## Next steps, in order

1. First Mac build on TestFlight.
2. **Device spikes (owner, LiDAR iPhone via TestFlight):** the checks in `architecture.md`, To confirm on a device. The first one, that Get Network Details still returns RSSI, gates everything signal-related on iPhone.
3. Find mode.
4. Build the Shortcut on the device, share it via iCloud, and put the link in `ShortcutRunner.installURL`.
5. Work through the device end-to-end list in `design.md`, Verification.

## Docs

- `design.md`: the full v1 design and milestones, plus Find mode and platforms.
- `architecture.md`: decisions as built (ADRs), build setup, and open device questions.
- `shortcut.md`: how to build the companion Shortcut.
