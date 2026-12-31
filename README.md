# WiFi Mapper

A native iOS app that maps a building's Wi-Fi. It works in three steps:

- Walk through the building with the camera. A LiDAR iPhone or iPad scans a 3D model and floor plan as you go. Other devices trace the outline by tapping corners, or use an imported floor-plan image.
- Tap **Test Here** to log Wi-Fi telemetry at that spot:
  - signal in dBm and bars;
  - download, upload and latency;
  - jitter, latency under load, and the router's response time.
- Review the results:
  - heatmaps on the plan, in the 3D model, and laid on the floor in AR;
  - room-by-room grades;
  - recommendations, including where to move the router or add a mesh node.

## Layout

| Path | What |
|---|---|
| `Packages/WiFiMapperCore` | Pure Swift package, builds and tests on Linux: geometry, RoomPlan projection, heatmaps, propagation model, placement optimizer, recommendations, scoring, CSV/SVG/DXF/JSON exporters, and device finding (hardware addresses, maker registries, candidate matching, signal smoothing, location estimates). `scripts/update-registries.sh` refreshes the maker registries. |
| `App/` | The SwiftUI app: ARKit/RoomPlan/RealityKit survey, Cloudflare speed test, router ping, Shortcuts signal bridge, SwiftData persistence, PDF reports. |
| `AppTests/` | XCTest suite run on the simulator in CI. |
| `project.yml` | XcodeGen spec; the Xcode project is generated from it and not committed. |
| `docs/` | `handoff.md` (status and next steps), `design.md` (full v1 design), `architecture.md` (decisions as built), `shortcut.md` (the companion Shortcut). |

## Develop

There's no Xcode on the dev machine; builds run on GitHub's macOS runners.

- **Core tests:** `./scripts/test-core.sh` runs locally on Linux via podman, or with `swift` if installed.
- **App:** push to `main` or open a pull request to get a simulator build and test run (`.github/workflows/ios.yml`). On `main`, the workflow also uploads to TestFlight once the signing secrets exist. See `docs/architecture.md` › Build and release.
- **On a Mac:** `brew install xcodegen && xcodegen generate && open WiFiMapper.xcodeproj`.
