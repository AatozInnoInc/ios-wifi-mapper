import ARKit
import Foundation
import NetworkExtension
import Observation
import RealityKit
import RoomPlan
import SwiftData
import WiFiMapperCore

/// One AR session on one floor: scan rooms (LiDAR) or trace the outline (no LiDAR), then take test points
/// that land on the plan. A single ARSession is shared by every RoomPlan capture, so all rooms and samples
/// share one coordinate frame, and its world map is saved so a later visit can relocalize into it.
@MainActor
@Observable
final class SurveySession: NSObject {
    /// How to begin on a floor that has no plan yet.
    enum StartMode {
        /// Scan with LiDAR when available, otherwise trace.
        case auto
        /// Trace the outline by tapping corners, even with LiDAR.
        case trace
        /// No plan: just place test points.
        case free
    }

    enum Phase: Equatable {
        case starting
        case scanning
        case processing
        case relocalizing
        case tracing
        case surveying
    }

    let floor: FloorRecord
    let survey: SurveyRecord
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let arSession = ARSession()
    @ObservationIgnored private weak var arView: ARView?
    @ObservationIgnored private var stage: ARStage?
    @ObservationIgnored private var renderer: ARSceneRenderer?
    /// Until a scan or a trace has found the floor, ARKit's own idea of where it is.
    @ObservationIgnored private var seenFloorY: Double?
    @ObservationIgnored private var roomSession: RoomCaptureSession?
    @ObservationIgnored private var capturedRooms: [CapturedRoom] = []
    @ObservationIgnored private let measurement = MeasurementService()
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var walkTask: Task<Void, Never>?
    @ObservationIgnored private var heatTask: Task<Void, Never>?
    @ObservationIgnored private var relocalizingSince: Date?
    @ObservationIgnored private let startMode: StartMode

    private(set) var phase: Phase = .starting
    private(set) var trackingMessage: String?
    private(set) var isTrackingNormal = false
    private(set) var plan: FloorPlan
    private(set) var livePlan: FloorPlan?
    private(set) var floorY: Double?
    private(set) var samples: [SurveySample]
    private(set) var accessPoints: [AccessPoint]
    private(set) var cameraPlanPoint: PlanPoint?
    private(set) var cameraHeading: Double = 0
    private(set) var isMeasuring = false
    private(set) var progress: SpeedTestProgress?
    private(set) var lastSample: SurveySample?
    private(set) var tracePoints: [SIMD3<Float>] = []
    private(set) var suggestedNext: PlanPoint?
    private(set) var roomsScanned = 0
    var statusMessage: String?
    var metric: Metric = .rssi { didSet { refreshVisuals() } }
    var showHeatFloor = true { didSet { refreshVisuals() } }
    var walkMode = false {
        didSet {
            if walkMode { startWalk() } else { stopWalk() }
        }
    }
    /// A suggested router or node position to show as a ghost router.
    var ghost: PlanPoint? { didSet { refreshVisuals() } }

    static var supportsLiDARScan: Bool { RoomCaptureSession.isSupported }

    init(floor: FloorRecord, survey: SurveyRecord, context: ModelContext, settings: AppSettings = .shared,
         startMode: StartMode = .auto, ghost: PlanPoint? = nil) {
        self.startMode = startMode
        self.floor = floor
        self.survey = survey
        self.context = context
        self.settings = settings
        self.plan = floor.plan
        self.floorY = floor.floorY
        self.samples = survey.samples
        self.accessPoints = floor.accessPoints
        self.ghost = ghost
        super.init()
    }

    /// The plan to draw: the finished one, or the live one while scanning.
    var displayPlan: FloorPlan { livePlan ?? plan }

    var canTest: Bool {
        !isMeasuring && isTrackingNormal && (phase == .surveying || phase == .scanning)
    }

    // MARK: Lifecycle

    /// Makes the camera's view and starts.
    func makeView(_ colors: ARColors) -> ARView {
        let view = ARStage.makeView()
        #if DEBUG
        if !ScreenshotMode.isOn { view.session = arSession }
        #else
        view.session = arSession
        #endif
        let stage = ARStage(view: view)
        arView = view
        self.stage = stage
        renderer = ARSceneRenderer(stage: stage, colors: colors)
        stage.onTick = { [weak self] in self?.renderer?.updateLabels() }
        #if DEBUG
        if ScreenshotMode.isOn {
            pose()
            return view
        }
        #endif
        arSession.delegate = self
        start()
        startPolling()
        return view
    }

    #if DEBUG
    /// Midway through a survey, for a picture.
    private func pose() {
        phase = .surveying
        isTrackingNormal = true
        lastSample = samples.last
        cameraPlanPoint = PictureRoom.eye
        cameraHeading = PictureRoom.heading
        renderer?.showPlan(plan, floorY: floorY ?? 0)
        refreshVisuals()
    }
    #endif

    /// The floor things are drawn on. Only `floorY` is saved.
    private var drawnFloorY: Double? { floorY ?? seenFloorY }

    private func start() {
        if floor.hasWorldMap, let map = loadWorldMap() {
            runWorldTracking(initialMap: map)
            phase = .relocalizing
            relocalizingSince = Date()
            if !plan.walls.isEmpty { renderer?.showPlan(plan, floorY: floorY ?? 0) }
        } else if floor.planKind == .none {
            switch startMode {
            case .auto where Self.supportsLiDARScan:
                startRoomScan()
            case .auto, .trace:
                runWorldTracking(initialMap: nil)
                phase = .tracing
            case .free:
                runWorldTracking(initialMap: nil)
                phase = .surveying
                statusMessage = "No plan: test points are placed relative to where you started."
            }
        } else {
            // A plan exists but there's no world map (e.g. imported): survey in a fresh frame. Positions
            // won't line up with the old plan, so say so.
            runWorldTracking(initialMap: nil)
            phase = .surveying
            statusMessage = "This floor has no saved AR map, so new points may not line up with the plan."
        }
        refreshVisuals()
    }

    func stop() {
        pollTask?.cancel()
        walkTask?.cancel()
        heatTask?.cancel()
        if let roomSession, phase == .scanning { roomSession.stop(pauseARSession: true) }
        arSession.pause()
        stage?.stop()
        persistSamples()
    }

    private func runWorldTracking(initialMap: ARWorldMap?) {
        let c = ARWorldTrackingConfiguration()
        c.planeDetection = [.horizontal]
        c.initialWorldMap = initialMap
        arSession.run(c, options: initialMap == nil ? [] : [.resetTracking, .removeExistingAnchors])
    }

    /// 10 Hz camera polling. Polling (rather than the session delegate's per-frame callback) keeps working
    /// while RoomPlan owns the session.
    private func startPolling() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.pollCamera()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func pollCamera() {
        guard let frame = arSession.currentFrame else { return }
        let t = frame.camera.transform
        cameraPlanPoint = PlanPoint(Double(t.columns.3.x), Double(t.columns.3.z))
        let forward = -t.columns.2
        cameraHeading = atan2(Double(forward.z), Double(forward.x))
        updateTracking(frame.camera.trackingState)
        if floorY == nil, let y = FloorLevel.find(in: frame), abs(y - (seenFloorY ?? .infinity)) > 0.05 {
            seenFloorY = y
            refreshVisuals()
        }
        if phase == .relocalizing, case .normal = frame.camera.trackingState {
            phase = .surveying
            statusMessage = "Back in place: the saved plan lines up."
            refreshVisuals()
        }
        if phase == .relocalizing, let since = relocalizingSince, Date().timeIntervalSince(since) > 20 {
            trackingMessage = "Still looking for the scanned area. Walk to where you started the scan and point at walls and furniture."
        }
    }

    private func updateTracking(_ state: ARCamera.TrackingState) {
        switch state {
        case .normal:
            isTrackingNormal = true
            if phase != .relocalizing { trackingMessage = nil }
        case .notAvailable:
            isTrackingNormal = false
            trackingMessage = "AR tracking isn't available."
        case .limited(let reason):
            isTrackingNormal = false
            switch reason {
            case .initializing: trackingMessage = "Move the phone slowly to start tracking."
            case .relocalizing: trackingMessage = "Point at a scanned area to line up with the saved plan."
            case .excessiveMotion: trackingMessage = "Slow down."
            case .insufficientFeatures: trackingMessage = "Too little detail here. Point at furniture or textured walls."
            @unknown default: trackingMessage = "Tracking is limited."
            }
        }
    }

    // MARK: Room scanning (LiDAR)

    func startRoomScan() {
        guard Self.supportsLiDARScan else { return }
        let rs = RoomCaptureSession(arSession: arSession)
        rs.delegate = self
        roomSession = rs
        rs.run(configuration: RoomCaptureSession.Configuration())
        phase = .scanning
        statusMessage = capturedRooms.isEmpty
            ? "Walk the room slowly, pointing at every wall. Tap Finish Room when it's outlined."
            : "Scanning room \(capturedRooms.count + 1). Start from the doorway you came through."
    }

    /// Ends the current room. RoomPlan finishes processing and calls back with the room's data.
    func finishRoom() {
        guard phase == .scanning else { return }
        phase = .processing
        roomSession?.stop(pauseARSession: false)
    }

    private func handleScanEnded(_ data: CapturedRoomData, error: Error?) async {
        renderer?.clearLiveRoom()
        do {
            let room = try await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
            capturedRooms.append(room)
            roomsScanned = capturedRooms.count
            try await saveScan()
            livePlan = nil
            renderer?.showPlan(plan, floorY: floorY ?? 0)
            phase = .surveying
            statusMessage = "Room \(roomsScanned) added. Scan another room, or start testing."
            arSession.delegate = self
            saveWorldMap()
        } catch {
            livePlan = nil
            phase = capturedRooms.isEmpty ? .starting : .surveying
            statusMessage = "Couldn't build the room: \(error.localizedDescription)"
            if !plan.walls.isEmpty { renderer?.showPlan(plan, floorY: floorY ?? 0) }
            if capturedRooms.isEmpty { startRoomScan() }
        }
        refreshVisuals()
    }

    /// Merges every captured room into one structure, projects it to the plan, and saves the files.
    private func saveScan() async throws {
        let url = FileStore.modelURL(floor.id)
        var newPlan: FloorPlan
        var y: Double?
        if capturedRooms.count == 1, let room = capturedRooms.first {
            newPlan = CapturedRoomConverter.plan(room)
            y = CapturedRoomConverter.floorY(room.floors)
            try room.export(to: url)
            try JSONEncoder().encode(room).write(to: FileStore.structureURL(floor.id))
        } else {
            let structure = try await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: capturedRooms)
            newPlan = CapturedRoomConverter.plan(structure)
            y = CapturedRoomConverter.floorY(structure.floors)
            try structure.export(to: url)
            try JSONEncoder().encode(structure).write(to: FileStore.structureURL(floor.id))
        }
        // Keep wall materials the user set on the previous projection, matched by wall ID.
        let oldMaterials = Dictionary(plan.walls.map { ($0.id, $0.material) }, uniquingKeysWith: { a, _ in a })
        for i in newPlan.walls.indices { newPlan.walls[i].material = oldMaterials[newPlan.walls[i].id] ?? .drywall }
        plan = newPlan
        floorY = y ?? floorY
        floor.plan = newPlan
        floor.floorY = floorY
        floor.hasScan = true
        try? context.save()
    }

    // MARK: Tracing (no LiDAR)

    /// Adds a corner where the screen centre meets the floor.
    func addTraceCorner() {
        guard let view = arView else { return }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        guard let hit = view.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal).first else {
            statusMessage = "Point at the floor where a wall meets it."
            return
        }
        let p = hit.worldTransform.columns.3
        tracePoints.append(SIMD3(p.x, p.y, p.z))
        renderer?.showTrace(tracePoints, closed: false)
    }

    func undoTraceCorner() {
        guard !tracePoints.isEmpty else { return }
        tracePoints.removeLast()
        renderer?.showTrace(tracePoints, closed: false)
    }

    func finishTrace() {
        guard tracePoints.count >= 3 else {
            statusMessage = "Add at least three corners."
            return
        }
        let outline = tracePoints.map { PlanPoint(Double($0.x), Double($0.z)) }
        plan = FloorPlan.traced(outline: outline, roomName: floor.name)
        floorY = Double(tracePoints.map(\.y).reduce(0, +)) / Double(tracePoints.count)
        floor.plan = plan
        floor.floorY = floorY
        try? context.save()
        renderer?.showTrace(tracePoints, closed: true)
        renderer?.showPlan(plan, floorY: floorY ?? 0)
        phase = .surveying
        statusMessage = "Outline saved. Walk around and tap Test Here."
        saveWorldMap()
        refreshVisuals()
    }

    // MARK: Testing

    private var cameraWorldPosition: WorldPoint? {
        guard let t = arSession.currentFrame?.camera.transform else { return nil }
        return WorldPoint(Double(t.columns.3.x), Double(t.columns.3.y), Double(t.columns.3.z))
    }

    /// Runs a full measurement at the phone's current position.
    func testHere() async {
        guard canTest, let position = cameraWorldPosition else { return }
        isMeasuring = true
        statusMessage = nil
        renderer?.showMeasuring(at: position, floorY: drawnFloorY)
        defer {
            isMeasuring = false
            progress = nil
            renderer?.showMeasuring(at: nil, floorY: nil)
        }
        let (m, outcome) = await measurement.measure(profile: settings.surveyProfile) { [weak self] p in
            self?.progress = p
        }
        let sample = SurveySample(position: position, signal: m.signal, speed: m.speed)
        samples.append(sample)
        lastSample = sample
        if survey.ssid == nil { survey.ssid = m.signal?.ssid }
        persistSamples()
        if case .noReading = outcome {
            statusMessage = "No live signal, so bars are estimated. Check Settings › Live Signal."
        }
        refreshVisuals()
    }

    func deleteSample(_ id: UUID) {
        samples.removeAll { $0.id == id }
        persistSamples()
        refreshVisuals()
    }

    /// Records a router or mesh node where the phone is now. The user holds the phone next to it.
    func markAccessPoint(kind: AccessPoint.Kind) async {
        guard let position = cameraWorldPosition else { return }
        var bssids: [String] = []
        if let b = SignalBridge.shared.fresh(within: 30)?.bssid { bssids.append(b) }
        if let b = await NetworkInfo.currentWiFi().bssid { bssids.append(BSSID.normalize(b)) }
        let count = accessPoints.filter { $0.kind == kind }.count
        let ap = AccessPoint(name: count == 0 ? kind.displayName : "\(kind.displayName) \(count + 1)", kind: kind,
                             position: position, bssids: Array(Set(bssids)))
        accessPoints.append(ap)
        floor.accessPoints = accessPoints
        try? context.save()
        statusMessage = "\(ap.name) marked."
        refreshVisuals()
    }

    // MARK: Walk mode

    private func startWalk() {
        walkTask?.cancel()
        walkTask = Task { [weak self] in
            var last: WorldPoint?
            while !Task.isCancelled {
                guard let self else { return }
                let interval = self.settings.walkInterval
                if self.isTrackingNormal, !self.isMeasuring, let p = self.cameraWorldPosition,
                   last.map({ ($0 - p).planPoint.length >= 0.75 }) ?? true {
                    let result = await self.measurement.walkProbe()
                    let s = SurveySample(kind: .walk, position: p, signal: SignalBridge.shared.fresh(within: 1.5), speed: result)
                    self.samples.append(s)
                    last = p
                    self.persistSamples()
                    self.refreshVisuals()
                }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func stopWalk() {
        walkTask?.cancel()
        walkTask = nil
    }

    // MARK: Visuals

    func refreshVisuals() {
        guard let renderer else { return }
        let floorY = drawnFloorY
        // Only tests taken on this visit land; earlier ones are already standing.
        renderer.showSamples(samples, metric: metric, floorY: floorY, landing: lastSample != nil)
        renderer.showAccessPoints(accessPoints, ghost: ghost, floorY: floorY)
        let currentPlan = plan
        suggestedNext = currentPlan.isEmpty ? nil
            : Heatmap.nextSuggestedPoint(plan: currentPlan, sampled: samples.filter { $0.kind == .point }.map(\.planPoint))

        heatTask?.cancel()
        guard showHeatFloor, phase == .surveying || phase == .scanning else {
            renderer.showHeatmap(nil, bounds: nil, floorY: nil)
            return
        }
        let metric = self.metric
        let points = samples.compactMap { s in metric.value(of: s).map { (point: s.planPoint, value: $0) } }
        let options = HeatmapOptions(cellSize: max(settings.heatmapCellSize, 0.2))
        let y = floorY
        heatTask = Task { [weak self] in
            let grid = await Task.detached(priority: .utility) {
                Heatmap.interpolate(points, plan: currentPlan, options: options)
            }.value
            guard !Task.isCancelled, let self else { return }
            let image = grid.flatMap { HeatmapImage.make($0, metric: metric) }
            self.renderer?.showHeatmap(image, bounds: grid?.bounds, floorY: y)
        }
    }

    // MARK: Persistence

    private func persistSamples() {
        survey.samples = samples
        try? context.save()
    }

    private func saveWorldMap() {
        let floorID = floor.id
        arSession.getCurrentWorldMap { [weak self] map, _ in
            guard let map,
                  let data = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true) else { return }
            try? data.write(to: FileStore.worldMapURL(floorID), options: .atomic)
            Task { @MainActor in
                self?.floor.hasWorldMap = true
                try? self?.context.save()
            }
        }
    }

    /// Saves the map again before leaving, so the extra areas walked during the survey are included.
    func saveWorldMapOnExit() {
        if phase == .surveying, isTrackingNormal { saveWorldMap() }
    }

    private func loadWorldMap() -> ARWorldMap? {
        guard let data = try? Data(contentsOf: FileStore.worldMapURL(floor.id)) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
    }
}

// MARK: - RoomPlan

extension SurveySession: RoomCaptureSessionDelegate {
    nonisolated func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        Task { @MainActor in
            guard self.phase == .scanning else { return }
            self.renderer?.showLiveRoom(room)
            var live = CapturedRoomConverter.plan(room)
            // Show earlier rooms too, so the minimap grows into the whole floor.
            if !self.plan.isEmpty {
                live.walls = self.plan.walls + live.walls
                live.openings = self.plan.openings + live.openings
                live.rooms = self.plan.rooms + live.rooms
                live.objects = self.plan.objects + live.objects
            }
            self.livePlan = live
            if self.floorY == nil { self.floorY = CapturedRoomConverter.floorY(room.floors) }
        }
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: (any Error)?) {
        Task { @MainActor in await self.handleScanEnded(data, error: error) }
    }
}

// MARK: - ARKit

extension SurveySession: ARSessionDelegate {
    /// Lets ARKit restore the original coordinate frame after an interruption, such as a visit to
    /// another app, so later samples still line up with earlier ones.
    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        Task { @MainActor in self.trackingMessage = "AR paused." }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        Task { @MainActor in self.trackingMessage = "Resuming: point at an area you've already seen." }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: any Error) {
        Task { @MainActor in self.statusMessage = "AR error: \(error.localizedDescription)" }
    }
}

extension SurveySession: Identifiable {}
