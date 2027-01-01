# Handoff

Status as of 2027-01-01.

## Where things stand

| Area | State |
|---|---|
| `Packages/WiFiMapperCore` | Tested: 132 tests in 31 suites. Includes the building blocks for Find mode (`Emitters/`). |
| `App/` on iPhone and iPad | On TestFlight. Builds on Xcode 27.3 with no warnings, and every screen draws on sample data in the simulator. The AR screens draw in the chosen theme (ADR-10), checked in a made-up room. Build 24 was tried on an iPhone 16 Pro: pins work. Fixes for a stutter, for brightness in the dark and for ripples drawn over walls still need a try on a device. |
| `App/` on the Mac | On TestFlight (ADR-8). A live measurement in the sandboxed app gave dBm, band, router ping and speeds. Nobody has walked a building with it yet. |
| `AppTests/` | 29 tests pass on the simulator, 18 on the Mac. |
| Find mode | Built: the Devices tab lists network devices, Bluetooth and Wi-Fi access points, and Find a Device follows one with a meter, a floor plan and (iPhone and iPad) a beacon in AR. An iPhone can also follow the access point it's on. Only tried on sample data so far, never with real radios or a camera. |
| Release | Through a shared private pipeline (ADR-7). |
| Glowfield Signal shortcut | Comes with the app, signed by Apple, and feeds it in the background (see `shortcut.md`). Proven in the simulator with made-up numbers; not yet on a device. |
| App icon and themes | The Space Cow icon, and 25 dark themes to choose from: the standard one, Space Cow, and 23 from the owner's other apps (ADR-9). |

## Next steps, in order

1. **Device spikes (owner, LiDAR iPhone via TestFlight):** the checks in `architecture.md`, To confirm on a device. The first one, that live signal arrives, gates everything signal-related on iPhone.
2. **Find mode on real devices (owner):** walk to a known Bluetooth device with the iPhone, on a plan and in AR, and to a known access point with the Mac. Then add Topology Observation to the Mac app for hardware addresses (ADR-6).
3. Work through the device end-to-end list in `design.md`, Verification.

## Docs

- `design.md`: the full v1 design and milestones, plus Find mode and platforms.
- `architecture.md`: decisions as built (ADRs), build setup, and open device questions.
- `shortcut.md`: how the Glowfield Signal shortcut works, and how to make it again.
