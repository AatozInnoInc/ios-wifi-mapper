# Architecture

## ADR-1: Signal strength comes from a shortcut, or is estimated

- **Problem:** iOS has no public API that gives an app Wi-Fi RSSI.
  - `NEHotspotNetwork.fetchCurrent()` returns SSID and BSSID, but its `signalStrength` is always 0. Apple DTS has confirmed this on the developer forums.
  - Private frameworks (`MobileWiFi`) would get the app rejected from the App Store.
- **Choice:** Shortcuts' **Get Network Details** action (iOS 17+) can read RSSI, noise, channel, TX/RX rate, standard and BSSID. The Glowfield Signal shortcut comes with the app, loops in the background while the app is open, and passes those values to `SendWiFiSignalIntent`. That App Intent runs in-process without opening the app, and delivers them to `SignalBridge`. `shortcut.md` has the details.
  - **It never leaves the app.** An app can't run someone's shortcut without switching to Shortcuts, which is jarring and interrupts AR. An "app is opened" automation can, so that starts the loop.
  - **The person turns the automation on.** iOS 27 carries it inside the shortcut but switched off, and older versions need it made by hand.
  - **Estimate:** without the shortcut, `SignalEstimator` derives bars from router round trip, jitter, loss and throughput. Estimated readings never show a dBm number and are labelled "est." everywhere.
- **Why:** this is App Store-safe, and comparable apps (nOversight, WiFi Prober) use the same method. Every sample stores its `SignalSource`, so measured and estimated data never mix silently.
- **Risk:** Apple could change or restrict the Shortcuts action. The loop is proven in the simulator with made-up numbers, because a simulator has no radio to read.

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

## ADR-6: Find mode follows whatever each platform can really hear

- **Problem:** people need to find a device they know only by an address or a name. No Apple platform hears every radio, and each hides something.
- **Choice:** radio sources plug into one `Emitter` and `EmitterObservation` model in Core. `EmitterMatcher` ranks what was heard against the target and says why. The user narrows it down.

| Source | iPhone and iPad | Mac |
|---|---|---|
| Wi-Fi access points | Only the joined one, through the shortcut | All, with live dBm (CoreWLAN) |
| Bluetooth LE | Live signal; the address is hidden behind a per-app UUID | Same |
| Classic Bluetooth | No | Yes, with real addresses (IOBluetooth) |
| Devices on the network | IP address and name | Same, plus the hardware address and maker when macOS gives them out |
| Zigbee, Z-Wave, Thread and other radios | No | No, until a plug-in receiver is supported |

- **Rules:** never show a Bluetooth LE UUID as a hardware address, and never suggest the app can hear a radio it can't. Network devices have no signal to follow, so they get offline and online alerts instead.
- **Hardware addresses of network devices:** Mac only. Answers on Apple's developer forums say iOS 27 keeps them hidden whatever entitlement an app has, so the iPhone app doesn't ask for Topology Observation. On macOS 27, `NeighbourTable` gets them only with that entitlement, which the Mac app doesn't have yet. Until then it lists devices without them.
- **Finding:** `Finder` follows one device and feeds `FindSession`. Every reading drives the meter. Readings with a position (the AR camera, or a tap on a plan) also feed the location estimate, whose ring is never drawn tighter than 1.5 m. iPhone and iPad can follow Bluetooth LE and, once live signal is set up, the access point they've joined. A Mac can follow any access point, and connected classic Bluetooth.
- **Into AR:** the Devices tab opens the camera from each Bluetooth and Wi-Fi row, and from Find Your Router in AR. Network devices have no such button, because nothing measures their signal. With several access points, "your router" is the one the phone is on; if the phone changes over while walking, the screen says so, because it no longer hears the one being followed.
- **Structure:** each source is a `RadioScanner` that listens only while something reads its stream. `RadioModel` collects what they hear in an `EmitterCatalog` and refreshes the screen twice a second.

## ADR-7: Builds and secrets live outside this public repo

- **Problem:** releases are built on a self-hosted Mac. A fork's pull request can edit workflow files, so a runner or a secret attached to a public repo is within a stranger's reach.
- **Choice:** this repo has no self-hosted runner and no secrets. A separate private pipeline watches this repo's own branches, builds them, and reports back with a commit status and screenshots. Builds go to TestFlight only from `main`; a pull request's release build is signed and checked, then thrown away. It refuses commits that exist only in a fork.
- **Here:**
  - `core.yml` runs the Core tests on Ubuntu for every push to `main` and every pull request.
  - `outside-prs.yml` builds and tests forks' pull requests on GitHub's own runners, after a maintainer approves the run.
  - `mac.yml` runs the Mac app's tests on GitHub's runners and takes a picture of each screen (`scripts/mac-pictures.sh`). Mac apps need a signed-in desktop for both, which the pipeline's build account doesn't have. A second job, which never runs the app's code, commits the changed pictures to the pull request.

## ADR-8: The Mac app is a second target over the same screens

- **Problem:** a Mac can't scan a room or run AR, but it can do what an iPhone can't: read signal strength directly.
- **Choice:** the `WiFiMapperMac` target shares `App/` with the iPhone and iPad target and has the same bundle ID, so both are one App Store listing. Two targets rather than one multiplatform target, so that each gets exactly its own `Info.plist` keys and entitlements from `project.yml`.
- **Signal:** `MacSignal` reads CoreWLAN, and a test point uses the middle one of five readings taken over a second. The channel's band comes with it (`SignalReading.knownBand`), so 6 GHz isn't mistaken for 5 GHz.
- **Surveys:** every plan is surveyed by clicking where you are (`ManualSurveyView`). Tests need the Mac to be using Wi-Fi, because over Ethernet they'd measure the cable.
- **Router:** the system says where it is (`NWPath.gateways` for Wi-Fi) on every platform. The first address on the subnet is only a fallback.
- **Entitlements:** sandbox, outgoing connections, location (for the network's name) and files the user picks. Bluetooth is there for Find mode. Topology Observation will follow in its own change, because it affects signing (ADR-6).

## Build and release

- **Project generation:** `project.yml` is turned into the Xcode project by XcodeGen. The generated `.xcodeproj`, `Info.plist` and entitlements are ignored by git.
- **App ID:** `com.aatozinnovations.com.glowfield`, with Access Wi-Fi Information and Network Topology Observation (registered, not used yet).
- **Screenshots:** a Debug build launched with `SCREENSHOT_ROUTE` opens one screen on `SampleData`, held in memory. It never reads the real network, and Release builds contain none of it. The Mac app draws its own window, so nothing else on screen can end up in a picture.

## ADR-9: A theme is a set of colors, for dark mode only

- **Choice:** `DarkTheme.all` lists the themes and `Palette` holds one's colors (`App/Shared/Theme.swift`). Views ask for `@ThemePalette` and never for a theme by name, so adding one means adding its colors. The theme reaches every window, sheet and cover through the environment.
- **The owner's themes** (`ThemePresets.swift`) come from their other apps, which describe a theme with the same named colors. `ThemeColors.palette` turns any of them into a Glowfield palette with one rule. Only the colors come over: materials and motion have no counterpart here, so a theme that differs only in those is left out.
- **Text** outside floor plans stays the system's white. Setting a text color on a whole page also takes the accent color off its tappable rows.
- **Light mode** always has the plain look. So do reports and exported images, which are drawn in light mode. The Find screens are always dark, so they follow the theme in light mode too.
- **Signal colors** aren't part of a theme: a heatmap means the same thing in all of them.
- **Readability:** `ThemeTests` holds every theme to WCAG contrast. Over the camera, plain buttons are white, because no theme color can be counted on there.
- **Pictures:** `SCREENSHOT_ROUTE=floor-spaceCow` opens a screen in a theme.

## ADR-10: AR draws soft shapes in the theme's colors

- **Choice:** glows, rings, beams and arcs are gray pictures made in code (`Glow`), tinted with a theme color and put on flat squares that turn to face the camera. It works on iOS 17 and costs little. RealityKit's bloom needs iOS 27, its particles and fades need iOS 18, and custom shaders need an Xcode component the build Mac lacks.
- **Parts** (`App/Services/Spatial/`): `ARStage` owns the view and everything that changes per frame. `ARSceneRenderer` draws a survey and `FindScene` a hunt. Both take an `ARColors`, made from the theme's `Palette`, and hold no colors of their own.
- **Signal colors** stay green to red in every theme (ADR-9): a pin's tip and the heatmap. The rest of a pin follows the theme.
- **Masks are opaque gray, not see-through.** RealityKit reads opacity from brightness, and a see-through picture comes out with hard edges.
- **Pins** are kept by sample ID, so a new test adds one and leaves the rest alone. A test is taken where the phone is, so its pin lands only after you step back from it. An estimated signal shows bars on its label, never dBm.
- **Long surveys:** shapes and materials are made once and shared, which took opening 200 pins from 1.6 s to 0.1 s on a simulator. Only the 12 nearest pins within 6 m have labels.
- **The floor** comes from the scan, or else from ARKit: the largest surface it calls a floor, or one too low to be a table or bed. Find draws nothing until the floor is found, asks for the phone to be pointed at it, and after 8 seconds assumes the phone is 1.3 m up. A floor ARKit found is used for drawing but not saved.
- **Nothing hides behind real objects,** so a ring that passes through a wall seems to climb it. Find's ripples therefore stop at the nearest thing ahead (`FindScene.reach`, by raycast), and the beacon's rings stay close to it. Hiding things properly takes a live mesh of the room, which costs power.
- **Brightness:** Find glows less in a dark room, going by ARKit's light estimate, and the beacon gets slimmer as you walk up to it.
- **Nothing blurred is animated over the camera.** SwiftUI blurs again for every frame: the neon frame did that and cut Find to about 30 frames a second. `NeonFrame` is blurred once, as a picture, and Core Animation changes its colors.
- **Reduce Motion** keeps everything still.
- **Pictures:** the simulator has no camera, so `arFind` and `arSurvey` draw the real scene in a made-up room (`PictureRoom`), without motion, so that a picture changes only when the drawing does.

## To confirm on a device (M0 spike)

The code makes these assumptions; each needs a real LiDAR iPhone to check:

1. The Glowfield Signal shortcut returns RSSI and noise about once a second, including while AR runs. Opening Glowfield with Wi-Fi off doesn't bring up an "Automation failed" notice.
2. Following the joined access point in AR leads to it. The readings come once a second, about a metre's walk apart, and nobody has tried how well that locates a router.
3. After the app is interrupted (a call, or a visit to another app), ARKit relocalizes into the same frame. Check that a test point taken right after lands where expected.
4. Two rooms captured in one `ARSession` merge with `StructureBuilder` in the session's world frame, so earlier samples still line up.
5. RoomPlan floor surfaces: `ScanProjection.floorPolygon` accepts corners in local XY or XZ. Check that room outlines match the walls.
6. The heatmap texture's orientation on the AR floor plane (RealityKit) and in the SceneKit 3D viewer.
   Also that the floor is found at the right height, so pins, ripples and the beacon stand on it (ADR-10).
7. The ICMP reply format on Darwin datagram sockets, i.e. whether the reply includes the IP header. The code handles both cases.
8. The AR drawing over a real room: that glows show in daylight, and that a long survey doesn't make the phone hot or drop frames. Build 24 stuttered on an iPhone 16 Pro and was too bright in a dark room. Both are fixed in the simulator: 60 frames a second for 45 seconds with a changing signal, and with 200 pins. Also that ripples stop at walls, which needs a real camera.
