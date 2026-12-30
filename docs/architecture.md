# Architecture

## ADR-1: Signal strength comes from a companion Shortcut, or is estimated

- **Problem:** iOS has no public API that gives an app Wi-Fi RSSI.
  - `NEHotspotNetwork.fetchCurrent()` returns SSID and BSSID, but its `signalStrength` is always 0. Apple DTS has confirmed this on the developer forums.
  - Private frameworks (`MobileWiFi`) would get the app rejected from the App Store.
- **Choice:** Shortcuts' **Get Network Details** action (iOS 17+) can read RSSI, noise, channel, TX/RX rate, standard and BSSID. A companion Shortcut passes those values to `LogWiFiReadingIntent`, an App Intent that runs in-process without opening the app, which delivers them to `SignalBridge`.
  - **Run Shortcut automatically:** the app opens `shortcuts://x-callback-url/run-shortcut`; x-success brings it back. AR is interrupted for a moment; the session delegate allows relocalization, so the world frame survives.
  - **Back Tap / Action Button:** the user triggers the Shortcut, and the app never leaves the screen.
  - **Estimate:** without the Shortcut, `SignalEstimator` derives bars from router round trip, jitter, loss and throughput. Estimated readings never show a dBm number and are labelled "est." everywhere.
- **Why:** this is App Store-safe, and comparable apps (nOversight, WiFi Prober) use the same method. Every sample stores its `SignalSource`, so measured and estimated data never mix silently.
- **Risk:** Apple could change or restrict the Shortcuts action. The M0 device spike confirms it on the current iOS before anything depends on it.

## ADR-2: Core logic in a Linux-testable Swift package

- **Choice:** `Packages/WiFiMapperCore` imports only Foundation. The app converts RoomPlan, ARKit and SwiftData types to and from Core's value types (`ScanInput`, `FloorPlan`, `SurveySample`).
- **Why:**
  - The dev machine runs Linux, and every app build costs a macOS CI run.
  - All the maths runs and is tested locally: wall projection, wall-aware interpolation, path-loss fitting, AP location, placement search, rules and exporters.
- **Conventions:**
  - Plan coordinates are the AR world's X and Z in metres (`PlanPoint`).
  - Heatmap row 0 is minimum Z, so drawing rows top-down gives an unmirrored top view.

## ADR-3: One ARSession shared by every RoomPlan capture

- **Choice:** `SurveySession` owns one `ARSession`. Each room is captured with `RoomCaptureSession(arSession:)` (iOS 17) and stopped with `stop(pauseARSession: false)`, so the session keeps running between rooms.
  - `StructureBuilder` merges the rooms into a `CapturedStructure`.
  - Test points are camera positions in the same frame, so they land on the plan with no alignment step.
- **Persistence:** after scanning or tracing, the `ARWorldMap` is saved; a later visit relocalizes into it before accepting test points. The app also saves:
  - the RoomPlan capture (JSON);
  - the USDZ model;
  - the projected `FloorPlan`.
- **Camera pose:** read by polling `currentFrame` at 10 Hz rather than through the per-frame delegate, which RoomPlan may take over.

## ADR-4: Heatmaps and placement advice use a wall-aware model

- **Interpolation:** inverse-distance weighting, where each wall between a cell and a sample multiplies that sample's weight by `wallFactor`. Doors and openings don't count. This stops a strong reading in one room colouring the next room through a wall.
  - Cells off the floor are blank.
  - So are cells more than 6 m from any sample: they stay unmapped rather than guessed.
- **Propagation model:** `RSSI = P₀ − 10·n·log₁₀(d) − L_w·W`, fitted by least squares to measured samples around the router. Both `n` and `L_w` are kept within physical ranges.
  - If the router isn't marked, a grid search finds the position whose fit has the lowest error.
  - The fitted model drives three features: the what-if simulator, the "move the router" search, and the "add a mesh node" search. The node search requires backhaul of −65 dBm or better.

## ADR-5: Speed tests against Cloudflare

- **Choice:** `speed.cloudflare.com` endpoints, following Cloudflare's own method:
  - **Endpoints:** `__down?bytes=N`, `__up`, `meta`.
  - **Idle latency:** from empty downloads, using `URLSessionTaskMetrics` timings minus the `Server-Timing` server duration.
  - **Throughput:** growing parallel transfers, reported as the 90th percentile.
  - **Loaded latency:** probes on a separate connection while downloading.
- **Wi-Fi only:** sessions set `allowsCellularAccess = false`.
- **Router round trips:** ICMP echo over a datagram socket, with TCP-connect timing as a fallback. These separate Wi-Fi problems from ISP problems.
- **Risk:** the endpoints are undocumented, so every URL lives in `CloudflareSpeedServer`.

## Build and release

- **Project generation:** `project.yml` is turned into the Xcode project by XcodeGen. The generated `.xcodeproj`, `Info.plist` and entitlements are ignored by git.
- **CI:**
  - `.github/workflows/core.yml` runs the Core tests on Ubuntu for every push and PR.
  - `.github/workflows/ios.yml` runs on app changes. It builds and tests on a simulator with no signing. On `main`, it then archives and uploads to TestFlight, using the pipeline proven in `ai-project-management`.
- **Setup (once):**
  1. Register the App ID `com.aatozinnovations.com.wifimapper` with the **Access WiFi Information** capability.
  2. Create the App Store Connect app.
  3. Make an App Store provisioning profile. It must include Access WiFi Information; the workflow checks this.
  4. Add the repo secrets: `BUILD_CERTIFICATE_BASE64`, `CERTIFICATE_PASSWORD`, `KEYCHAIN_PASSWORD`, `PROVISIONING_PROFILE_APPSTORE_BASE64`, `APP_STORE_CONNECT_API_KEY_ID`, `APP_STORE_CONNECT_API_ISSUER_ID` and `APP_STORE_CONNECT_API_KEY_CONTENT`.
  5. Build the companion Shortcut on a device and put its iCloud link in `ShortcutRunner.installURL` (see `shortcut.md`).

## To confirm on a device (M0 spike)

The code makes these assumptions; each needs a real LiDAR iPhone to check:

1. Get Network Details still returns RSSI and noise, and `LogWiFiReadingIntent` receives them both from the x-callback route and from Back Tap while AR runs.
2. After the Shortcut round trip, ARKit relocalizes into the same frame. Check that a test point taken right after lands where expected.
3. Two rooms captured in one `ARSession` merge with `StructureBuilder` in the session's world frame, so earlier samples still line up.
4. RoomPlan floor surfaces: `ScanProjection.floorPolygon` accepts corners in local XY or XZ. Check that room outlines match the walls.
5. The heatmap texture's orientation on the AR floor plane (RealityKit) and in the SceneKit 3D viewer.
6. The ICMP reply format on Darwin datagram sockets, i.e. whether the reply includes the IP header. The code handles both cases.
