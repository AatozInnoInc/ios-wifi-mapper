# Glowfield: design plan

> The original v1 design, agreed before any code was written. Where the code has since moved on, `architecture.md` records the decisions as built. Status and next steps are in `handoff.md`.

## Context

We want a native iOS app that, while walking a building in AR:
1. builds a blueprint (3D model and 2D floor plan) of the building, and
2. logs Wi-Fi telemetry at points the user picks: signal in dBm and bars, download, upload, latency.

The data then feeds heatmaps, 2D/3D views, and advice on improving coverage. Scope is the **full feature set** in v1. Speed tests use **Cloudflare's endpoints**.

The project folder is empty and the dev machine is Fedora with no Xcode. Builds follow the sibling project's "build host" pattern (`../ai-project-management/.github/workflows/ios.yml`): GitHub Actions `macos-latest` signs and archives the app, then uploads it to TestFlight. Team `KLZJM4HJLT`, bundle IDs `com.aatozinnovations.com.*`.

### The dBm constraint (decided: Shortcuts bridge plus a labelled estimate)

iOS has no public API that gives a third-party app Wi-Fi RSSI:
- `NEHotspotNetwork.fetchCurrent` always returns `signalStrength = 0`. Apple DTS has confirmed this.
- The private `MobileWiFi` framework would get the app rejected from the App Store.

Apps that show real dBm, such as nOversight and WiFi Prober, use the Shortcuts **"Get Network Details"** action (iOS 17+). It returns RSSI, noise, channel, TX/RX rate, Wi-Fi standard and BSSID. Other apps, such as CoverageKit, *estimate* signal from latency. iWifi doesn't say which method it uses.

We do both, behind one `SignalProvider` interface:
- **Measured:** a companion Shortcut reads Get Network Details and passes the values to our App Intent.
- **Estimated:** bars derived from gateway latency, jitter and throughput, always labelled "est." with no dBm number shown.

The Phase 0 spike checks that the Shortcut still returns these fields on the current iOS before anything is built on top of it.

## Repo layout

```
ios-wifi-mapper/
  project.yml                      # XcodeGen spec (no .xcodeproj in git; generated on the build host)
  App/                             # iOS app target, SwiftUI, iOS 17.0+
    WiFiMapperApp.swift, Info.plist, WiFiMapper.entitlements
    Features/{Projects,Scan,Survey,Plan,Viewer3D,Insights,Signal,Devices,Export,Settings,Onboarding}/
    Services/{Signal,SpeedTest,Network,Spatial}/
    Persistence/                   # SwiftData models + file store (USDZ, ARWorldMap, CapturedRoom JSON)
  Packages/WiFiMapperCore/         # pure Swift, no Apple-only frameworks → builds & tests on Linux
    Sources/WiFiMapperCore/{Models,Signal,SpeedTest,Geometry,Heatmap,Propagation,Recommendations,Export}/
    Tests/WiFiMapperCoreTests/
  AppTests/                        # XCTest on simulator (non-AR logic, view models)
  .github/workflows/core.yml       # ubuntu: swift test on Packages/WiFiMapperCore (cheap, every push/PR)
  .github/workflows/outside-prs.yml  # macOS: build and test forks' pull requests (architecture.md, ADR-7)
  docs/architecture.md             # ADRs, same style as ai-project-management/docs/architecture.md
```

**Core/App split:** everything except framework glue lives in `WiFiMapperCore`: math, geometry, heatmaps, propagation, recommendations, stats and exporters. It runs and tests on Fedora (`dnf install swift-lang`, or swiftly), which keeps the slow TestFlight loop for device-only work. Core uses only stdlib `SIMD`, Foundation and Codable value types. The App target maps its SwiftData models to and from these types.

## Platform and capabilities

- **Minimum iOS 17.** That release added RoomPlan multi-room (`StructureBuilder`), `RoomCaptureSession(arSession:)`, RoomPlan sections (room labels), SwiftData, Observation, and RSSI in Get Network Details.
- **Device requirements:** a LiDAR device gets the full experience. Non-LiDAR devices get the fallback floor-plan modes (M3).
- **Entitlements:**
  - `com.apple.developer.networking.wifi-info` (SSID/BSSID).
  - The App ID must have Access WiFi Information enabled, and the provisioning profile must include it.
- **Info.plist:**
  - Usage strings: `NSCameraUsageDescription`, `NSLocationWhenInUseUsageDescription` (required for SSID/BSSID), `NSLocalNetworkUsageDescription`.
  - `NSBonjourServices`; `LSApplicationQueriesSchemes: [shortcuts]`.
  - URL scheme `glowfield`; `UIRequiredDeviceCapabilities: [arkit]`.
- **No third-party Swift dependencies.** XcodeGen is installed only on the CI runner (`brew install xcodegen`).

## Feature design

### Signal (Services/Signal + Core/Signal)
- `protocol SignalProvider { func reading() async throws -> SignalReading }`.
  - `SignalReading` fields: rssi, noise, snr, channel, band, txRate, rxRate, standard, bssid, ssid, `source: .measured/.estimated`.
- **ShortcutsSignalProvider** has two triggers:
  - **Tap "Measure":** the app opens `shortcuts://x-callback-url/run-shortcut?name=Glowfield%20Reading&x-success=glowfield://reading`. The shortcut runs Get Network Details, then our `LogWiFiReadingIntent`, then returns to the app. ARKit relocalizes after the short interruption.
  - **Hands-free:** the same shortcut is bound to Back Tap or the Action Button, so the app never leaves the foreground.
  - Both paths deliver through `LogWiFiReadingIntent: AppIntent` (`openAppWhenRun = false`) to a `SignalBridge` actor. The survey session awaits that actor with a timeout.
- **EstimatedSignalProvider:** grades from gateway RTT, jitter and throughput. Shows bars only, labelled "est."
- **Core `SignalGrade`:** maps dBm to bars and a label, with configurable thresholds. Defaults: ≥-55 Excellent (4), ≥-67 Good (3), ≥-75 Fair (2), ≥-85 Weak (1), else none. Also maps channel to band (2.4/5/6 GHz) and computes SNR quality.
- **Onboarding:** an iCloud share link installs the companion Shortcut, plus manual build steps as a fallback. Shortcuts can't be authored on Linux, so it is built once on device and the link is embedded in the app. A setup check confirms a reading arrives.

### Speed test (Services/SpeedTest + Core/SpeedTest)
- `protocol SpeedTestProvider`; the default is `CloudflareSpeedTest`. Endpoints, isolated in one file because they're undocumented:
  - `speed.cloudflare.com/__down?bytes=N`
  - `/__up` (POST)
  - `/meta` (ISP, colo, public IP)
- **URLSession:** ephemeral, no cache, `allowsCellularAccess = false`, so only Wi-Fi is measured.
- **Phases:**
  - **Idle latency:** about 20 `bytes=0` requests, timed from requestStart to responseStart via `URLSessionTaskMetrics`. Report the median, plus jitter as the mean absolute difference between consecutive samples.
  - **Download:** parallel streams with ramping sizes (100 kB → 25 MB). Throughput is the 90th percentile of per-request rates, as Cloudflare computes it. Latency is sampled during the download to get **loaded latency** (bufferbloat).
  - **Upload:** the same scheme with POST bodies.
- **Gateway RTT:** ICMP echo over a `SOCK_DGRAM` ICMP socket (SimplePing-style) to the router. The router IP defaults to `.1` of the subnet from `getifaddrs` and the user can override it. This separates Wi-Fi problems from ISP problems.
- **Profiles:** Quick (about 6 s, for survey points), Full (about 20 s), and Walk mode (continuous gateway and idle latency only, logged with position while walking).
- **Core stats:** median, percentile, jitter, and throughput from (bytes, duration) with a minimum-duration filter. All unit-tested.

### Network info (Services/Network)
- SSID and BSSID via `NEHotspotNetwork.fetchCurrent`; local IP via `getifaddrs`; interface via `NWPathMonitor`; ISP and public IP via `/meta`.
- BSSID is stored with every sample to drive the AP association and roaming map.

### Blueprint capture (Features/Scan + Services/Spatial)
- **One app-owned `ARSession`,** shared by consecutive `RoomCaptureSession(arSession:)` captures, so every room lands in one world frame. `StructureBuilder` merges the rooms into a `CapturedStructure`, which is the building.
- **Live 2D minimap:** `captureSession(_:didUpdate:)` updates a blueprint overlay during the scan (the "actively create a blueprint" requirement). Survey points can be taken during the scan, not only after it.
- **Persistence per floor:**
  - `CapturedStructure` / `CapturedRoom` as JSON (Codable) and a USDZ export.
  - An `ARWorldMap` saved after the scan, used to resume or extend a survey later. The app shows a relocalization UI and waits for `.normal` tracking before accepting samples.
- **Core/Geometry projection:**
  - Wall `transform` + `dimensions` → 2D segments on XZ, i.e. center ± column0 × width/2.
  - Doors, windows and openings attach to their walls; objects become footprints; the floor polygon comes from `polygonCorners`; sections become room labels.
  - The plan is auto-rotated to its dominant wall axis.
  - Wall lengths and room areas (m²/ft²) are computed here.
- **Non-LiDAR / no-scan fallbacks:**
  - (a) Trace walls by tapping corners on an ARKit-detected floor plane.
  - (b) Import a floor-plan image or PDF and calibrate scale by tapping two points of known distance. Samples are placed by tapping "I am here" on the image, the classic NetSpot-style survey with no AR.
- **Multi-floor:** each floor is its own scan, world map and plan, with a level index. The project has an ordered list of floors.

### AR survey (Features/Survey)
- **HUD:**
  - Live bars with dBm or "est.", SSID/BSSID/band, the last test results, and a progress ring during a test.
  - A minimap with "you are here", sample dots, and coverage gaps that suggest where to test next.
- **"Test here":** captures the camera pose and floor-projected point, then the signal reading, then the speed test. It stores a `Sample` and drops a RealityKit marker colored by the selected metric.
- **Data:** samples hold their 3D position, so device height is kept for the 3D views.
- **Notes and photos:** optional per sample.
- **Dense sampling:** Walk mode logs latency and position along the walked path.
- **Thermal and battery:** the app watches `ProcessInfo.thermalState` and pauses LiDAR scene reconstruction during long surveys if it gets hot.

### Visualization (Features/Plan, Features/Viewer3D + Core/Heatmap)
- **Blueprint renderer:** SwiftUI `Canvas` showing walls, door swings, windows, dimension labels, room names and areas. Styles: blueprint (white on blue) and clean (dark on white).
- **Heatmap (Core):**
  - Grid at 0.25 m over the plan bounds, masked to the floor polygon.
  - **Wall-aware IDW:** weight is 1/dᵖ × k^(walls crossed), so signal doesn't "leak" through walls.
  - Color ramps per metric, with a legend.
  - Metrics: RSSI, SNR/noise, download, upload, latency, jitter, loaded latency, gateway RTT, TX rate, AP association (categorical by BSSID), and band.
- **Per-room stats and grades (A–F)**, plus an overall home Wi-Fi score.
- **3D:**
  - A RealityKit viewer for the USDZ model, with the heatmap textured onto the floor and sample pins.
  - **AR overlay mode:** the heatmap drawn as a semi-transparent floor plane in the live AR session, plus colored "signal pillars" at each sample.
- **Before/after:** compare two surveys of the same floor with a difference heatmap and stat deltas.

### Insights and recommendations (Features/Insights + Core/Propagation, Core/Recommendations)
- **AP model:**
  - The user marks routers and mesh nodes in AR ("this is my router"), which records the 3D position and its BSSID(s).
  - If an AP isn't marked, the app estimates its location by grid search over the floor. Each candidate gets a closed-form least-squares fit of RSSI = P₀ − 10·n·log₁₀(d) − L_w·walls, and the lowest-residual candidate wins.
- **Predictive what-if:** drag the router on the plan, or add a mesh node, to see a predicted heatmap from the calibrated multi-wall model.
- **Optimal placement:**
  - **Router:** a grid search for the AP spot that maximizes the % of area at ≥ -67 dBm.
  - **Second node:** if coverage is still below 90%, the best spot for a second node, constrained to keep backhaul at ≥ -65 dBm from the primary.
  - Both are shown on the plan and as a **ghost router in AR**.
- **Rule engine:** explainable rules in Core. Each produces severity, title, a reason with numbers, an action, and the plan regions to highlight.
  - dead zones (by room);
  - router off-center or near an exterior wall;
  - router low (from its AR height) or enclosed (RoomPlan objects nearby: storage, TV, refrigerator);
  - mesh or extender needed;
  - ISP bottleneck: strong signal and good gateway RTT, but slow internet everywhere;
  - interference or congestion: high noise, or high gateway jitter at good RSSI;
  - bufferbloat: loaded minus idle latency above 100 ms → enable SQM/QoS;
  - band advice: 2.4 GHz where 5/6 GHz is viable;
  - sticky-client roaming: associated to a weaker BSSID while a stronger one is nearby.

### Projects, signal tab, devices, export, settings
- **SwiftData:** `Project` → `Floor` (plan, files, APs) → `Survey` (date, network, notes) → `Sample`. Large blobs (USDZ, world map, images) are stored as files under `Documents/Projects/<id>/`.
- **Signal tab:** a stand-alone live view (as in iWifi): gauge, network details, a speed-test history chart, and a continuous latency/jitter sparkline.
- **Devices tab:** LAN discovery via Bonjour `NWBrowser` over common service types, plus a TCP-probe subnet sweep.
- **Export** (Core writes the formats; App wraps them in a share sheet):
  - PDF report: blueprint, heatmaps per metric, room grades, recommendations, test summary.
  - PNG heatmaps; CSV and JSON of samples; full project JSON for backup and import.
  - USDZ model; SVG and DXF blueprint.
- **Settings:** units (metric/imperial), signal thresholds, test profile durations, router IP override, and Shortcut setup and check.

## Find mode and platforms

Added after v1. The platform limits are in `architecture.md`, ADR-6.

- **Platforms:** iPhone, iPad and a native Mac app (macOS 14+) under one App Store listing. AR survey and room scanning stay on iPhone and iPad. The Mac measures real dBm itself, so it can survey a floor by tapping a plan, without the Shortcut.
- **Pick a target:** by address, by name, or from the Devices tab. Candidates are ranked, each with its reasons.
- **Follow it:** a warmer/colder meter with clicks and haptics. On iPhone, the likely spot appears as a pin in AR with an uncertainty ring. Without AR, tap where you are on a plan.
- **Network devices:** alerts when one goes offline or comes back, for unplugging things one at a time, and a "located" mark.
- **Look:** new screens use a synthwave theme. Restyling the existing ones is separate work.
- **Later:** a Linux command-line tool, a plug-in radio receiver, and Vision Pro.

## Milestones (execution order)

| # | Deliverable | Runs/tests on |
|---|---|---|
| M0 | `git init`, XcodeGen `project.yml`, app shell, `core.yml` + `ios.yml` (adapted from `../ai-project-management/.github/workflows/ios.yml` with an added `xcodegen generate` step and a test step), `docs/architecture.md`. **Spikes on device via TestFlight:** (1) the Shortcut returns RSSI to `LogWiFiReadingIntent` through both triggers while AR keeps running; (2) a shared ARSession across two RoomPlan captures, then StructureBuilder. | Linux + CI + device |
| M1 | Core: models, SignalGrade, speed-test stats, geometry projection, heatmap (wall-aware IDW), propagation fit and AP estimate, placement optimizer, rule engine, CSV/JSON/SVG/DXF writers, with tests | Linux (`swift test`) |
| M2 | Services: Cloudflare speed test, gateway ICMP, network info, Signal providers and bridge, Signal tab | Simulator + device |
| M3 | Scan: multi-room RoomPlan, live minimap, world-map save and relocalize, fallbacks (AR tracing, image calibration), multi-floor | Device |
| M4 | AR survey: HUD, Test here, markers, walk mode, notes and photos, thermal handling | Device |
| M5 | Plan and heatmap views, room grades, 3D viewer, AR heatmap overlay, before/after | Device |
| M6 | Insights: AP marking, what-if simulator, optimal placement, ghost router in AR, recommendations UI | Device |
| M7 | Persistence polish, export (PDF etc.), Devices tab, settings, onboarding, accessibility, App Store privacy labels | Device |

**One-time Apple setup (user):**
- Register the App ID `com.aatozinnovations.com.glowfield` with Access Wi-Fi Information and Network Topology Observation.
- Create the App Store Connect app, for iOS and macOS.
- Signing secrets go in the private pipeline, never in this repo (`architecture.md`, ADR-7).

## Verification

- **Core:** `swift test` in `Packages/WiFiMapperCore` locally on Fedora and in `core.yml`. Tests cover:
  - dBm→bars boundaries;
  - percentile and jitter math;
  - wall projection on a hand-built `CapturedRoom`-shaped fixture;
  - IDW masking and wall attenuation;
  - the propagation fit recovering a known AP position and exponent from synthetic samples;
  - rule-engine cases (ISP bottleneck, bufferbloat, dead zone);
  - DXF/SVG golden files.
- **App:** `xcodebuild test` on an iOS simulator covers view models, persistence round-trips, and the speed-test parser against a stubbed `URLProtocol`.
- **Device end-to-end (TestFlight build, LiDAR iPhone):**
  1. Install the Shortcut; the setup check shows a measured dBm.
  2. Scan two adjacent rooms in one session and check the merged 2D blueprint against tape-measured wall lengths (target within about 5%).
  3. Take 10 or more samples while walking away from the router. dBm should fall and markers should change color.
  4. Mark the router and confirm the heatmap, room grades and recommendations appear.
  5. Kill the app, reopen the project, relocalize, and add samples.
  6. Export the PDF and CSV and inspect them.
  7. Check speed-test results against speed.cloudflare.com in Safari at the same spot (within about 15%).
