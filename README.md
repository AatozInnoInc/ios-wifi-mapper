# Glowfield

A native app for iPhone, iPad and Mac that maps a building's Wi-Fi and helps you track down a wireless device by its signal. Mapping works in three steps:

- Walk through the building with the camera. A LiDAR iPhone or iPad scans a 3D model and floor plan as you go. Other devices trace the outline by tapping corners, or use an imported floor-plan image. The Mac works from an image, or from a project scanned on an iPhone or iPad.
- Choose **Test Here** to log Wi-Fi telemetry at that spot:
  - signal in dBm and bars;
  - download, upload and latency;
  - jitter, latency under load, and the router's response time.
- Review the results:
  - heatmaps on the plan, in the 3D model, and laid on the floor in AR, where each test leaves a pin with its result;
  - room-by-room grades;
  - recommendations, including where to move the router or add a mesh node.

## Layout

| Path | What |
|---|---|
| `Packages/WiFiMapperCore` | Pure Swift package, builds and tests on Linux: geometry, RoomPlan projection, heatmaps, propagation model, placement optimizer, recommendations, scoring, CSV/SVG/DXF/JSON exporters, and device finding (hardware addresses, maker registries, candidate matching, signal smoothing, location estimates). `scripts/update-registries.sh` refreshes the maker registries. |
| `App/` | The SwiftUI app: ARKit/RoomPlan/RealityKit survey, Cloudflare speed test, router ping, Shortcuts signal bridge, SwiftData persistence, PDF reports. |
| `App/Debug/` | Sample data and screenshot support, in Debug builds only. |
| `AppTests/` | XCTest suite, run on the simulator and on the Mac. |
| `project.yml` | XcodeGen spec; the Xcode project is generated from it and not committed. |
| `docs/` | `handoff.md` (status and next steps), `design.md` (full v1 design), `architecture.md` (decisions as built), `shortcut.md` (the Glowfield Signal shortcut). |

## Develop

- **Core tests:** `./scripts/test-core.sh` runs on a Mac, or on Linux via podman.
- **App:** on a Mac with Xcode 27, `brew install xcodegen && xcodegen generate && open WiFiMapper.xcodeproj`.
- **One screen on sample data:** launch a Debug build with `SCREENSHOT_ROUTE` set to a screen name from `App/Debug/ScreenshotMode.swift`, such as `floor`.
- **Pull requests from forks** are built and tested on GitHub's runners once a maintainer approves the run. See `docs/architecture.md`, ADR-7.
