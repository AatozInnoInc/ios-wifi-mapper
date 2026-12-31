import SwiftData
import SwiftUI
import WiFiMapperCore
#if os(iOS)
import ARKit
#endif

/// Following one device: the meter, and where the device probably is, on a floor plan or in AR.
struct FindView: View {
    @Environment(AppSettings.self) private var settings
    @Query(sort: \FloorRecord.createdAt) private var floors: [FloorRecord]
    @State private var finder: Finder
    @State private var floor: FloorRecord?
    @State private var image: PlatformImage?
    @State private var plan = FloorPlan()
    @State private var showsAR = false

    init(_ emitter: Emitter, on floor: FloorRecord? = nil) {
        _finder = State(initialValue: Finder(emitter))
        _floor = State(initialValue: floor)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let problem = finder.problem {
                    Text(problem).font(.callout).foregroundStyle(Theme.orange).neonCard()
                }
                FindMeter(finder: finder)
                Text(finder.advice.hint)
                    .font(.callout).multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                whereItIs
                if !about.isEmpty { Text(about).font(.footnote).foregroundStyle(.white.opacity(0.55)) }
            }
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .synthwave()
        .navigationTitle(finder.emitter.name ?? "Unnamed device")
        .inlineTitle()
        .toolbar {
            Button(finder.sound ? "Mute" : "Unmute", systemImage: finder.sound ? "speaker.wave.2" : "speaker.slash") {
                finder.sound.toggle()
            }
        }
        .task { await finder.run() }
        .task(id: floor?.id) { choose(floor) }
        #if os(iOS)
        .fullScreenCover(isPresented: $showsAR, onDismiss: { choose(floor) }) { FindARView(finder: finder) }
        #endif
    }

    @ViewBuilder
    private var whereItIs: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Side by side when the floor's name fits on one line, otherwise below.
            ViewThatFits(in: .horizontal) {
                HStack {
                    heading
                    Spacer()
                    floorPicker.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    heading
                    floorPicker
                }
            }
            #if os(iOS)
            if ARWorldTrackingConfiguration.isSupported {
                Button("Show It in AR", systemImage: "arkit") { showsAR = true }.buttonStyle(.borderedProminent)
            }
            #endif
            if floor == nil {
                Text(plans.isEmpty ? "Add a floor plan under Projects to mark where you are as you search." : "Choose a floor plan to mark where you are as you search.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.65))
            } else {
                FloorPlanCanvas(plan: plan,
                                overlay: PlanOverlay(backgroundImage: image, visited: finder.spots,
                                                     target: finder.estimate.map { ($0.position, $0.uncertainty) }),
                                style: .blueprint, units: settings.units, showDimensions: false, rotateToWalls: image == nil,
                                onTap: { finder.markHere($0) })
                    .frame(height: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Text(progress).font(.footnote).foregroundStyle(.white.opacity(0.75))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .neonCard()
    }

    private var heading: some View { Text("Where it is").font(.headline).foregroundStyle(.white) }

    @ViewBuilder
    private var floorPicker: some View {
        if !plans.isEmpty {
            Picker("Floor plan", selection: $floor) {
                Text("No plan").tag(FloorRecord?.none)
                ForEach(plans) { Text(name(of: $0)).tag(Optional($0)) }
            }
            .labelsHidden()
        }
    }

    private var plans: [FloorRecord] { floors.filter { $0.planKind != .none } }

    private func name(of f: FloorRecord) -> String { [f.project?.name, f.name].compactMap { $0 }.joined(separator: " · ") }

    private var progress: String {
        if let e = finder.estimate {
            return "Probably inside the ring, within about \(settings.units.length(e.uncertainty)). Mark more spots to narrow it down."
        }
        return switch finder.spots.count {
        case 0: "\(PlatformText.tap) where you're standing, then walk somewhere else and do it again."
        case 1..<4: "\(finder.spots.count) marked. It takes at least four, spread around the room."
        default: "Not enough difference between the spots yet. Mark some closer to it and some further away."
        }
    }

    private var about: String {
        [finder.emitter.kind.displayName, finder.emitter.maker(), finder.emitter.address?.description].compactMap { $0 }.joined(separator: " · ")
    }

    private func choose(_ floor: FloorRecord?) {
        plan = floor?.plan ?? FloorPlan()
        image = floor.flatMap { f in
            plan.background.flatMap { PlatformImage(contentsOfFile: FileStore.fileURL(f.id, $0.filename).path()) }
        }
        #if DEBUG
        if ScreenshotMode.isOn { return } // The finder has already walked its sample path.
        #endif
        finder.use(plan)
    }
}
