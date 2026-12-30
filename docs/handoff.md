# Handoff

Status as of 2026-12-30, when the first commit was pushed.

## Where things stand

| Area | State |
|---|---|
| `Packages/WiFiMapperCore` | Written and tested: 92 tests in 22 suites pass on Linux (`./scripts/test-core.sh`). |
| `App/` (SwiftUI, ARKit, RoomPlan, RealityKit) | All features in `design.md` have code, but **the app has never been compiled**. There is no Xcode on the dev machine, and the first macOS CI run happens with this push. Expect compile errors. |
| `AppTests/` | Written, never run. |
| CI | `core.yml` (Ubuntu, every push) and `ios.yml` (macOS: XcodeGen, simulator build and test, then TestFlight on `main`). The TestFlight steps skip themselves until the signing secrets exist. |
| Companion Shortcut | Not built. `ShortcutRunner.installURL` is `nil` until it is (see `shortcut.md`). |
| App icon | Generated placeholder. |

## Next steps, in order

1. **Get `ios.yml` green.** Read the `build-test` job log with `gh run view --log-failed`, fix the compile errors, push, repeat. Each macOS run is slow, so batch fixes rather than pushing one line at a time.
2. **Apple setup (owner, once):** the App ID, provisioning profile and seven repo secrets listed in `architecture.md` › Build and release.
3. **Device spikes (owner, LiDAR iPhone via TestFlight):** the six checks in `architecture.md` › To confirm on a device. The first one, that Get Network Details still returns RSSI, gates everything signal-related.
4. Build the Shortcut on the device, share it via iCloud, and put the link in `ShortcutRunner.installURL`.
5. Fix whatever the device checks turn up, then work through the device end-to-end list in `design.md` › Verification.

## Docs

- `design.md`: the full v1 design and milestones, as agreed at the start.
- `architecture.md`: decisions as built (ADRs), build setup, and open device questions.
- `shortcut.md`: how to build the companion Shortcut.
