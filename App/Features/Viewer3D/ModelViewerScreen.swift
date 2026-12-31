import SceneKit
import SwiftUI
import WiFiMapperCore

/// The scanned 3D model with the heatmap on the floor and a pin for each test point.
struct ModelViewerScreen: View {
    @Environment(AppSettings.self) private var settings
    let floor: FloorRecord
    let samples: [SurveySample]
    @State private var metric: Metric = .rssi
    @State private var layer: MapLayer?

    var body: some View {
        VStack(spacing: 0) {
            ModelSceneView(modelURL: FileStore.modelURL(floor.id), floorY: floor.floorY ?? 0, layer: layer,
                           samples: samples, accessPoints: floor.accessPoints, metric: metric)
                .ignoresSafeArea(edges: .bottom)
            VStack(spacing: 8) {
                Picker("Metric", selection: $metric) {
                    ForEach(Metric.allCases) { Text($0.displayName).tag($0) }
                }
                HeatmapLegend(metric: metric)
            }
            .padding()
            .background(.bar)
        }
        .navigationTitle("3D Model")
        .inlineTitle()
        .toolbar {
            if FileStore.exists(FileStore.modelURL(floor.id)) {
                ShareLink(item: FileStore.modelURL(floor.id)) { Image(systemName: "square.and.arrow.up") }
            }
        }
        .task(id: metric) {
            layer = await MapLayerBuilder.build(mode: .metric(metric), plan: floor.plan, samples: samples,
                                                cellSize: settings.heatmapCellSize)
        }
    }
}

struct ModelSceneView {
    let modelURL: URL
    let floorY: Double
    let layer: MapLayer?
    let samples: [SurveySample]
    let accessPoints: [AccessPoint]
    let metric: Metric

    private func makeView() -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.backgroundColor = PlatformColor(red: 0.07, green: 0.12, blue: 0.2, alpha: 1)
        let scene = (try? SCNScene(url: modelURL, options: nil)) ?? SCNScene()
        let overlay = SCNNode()
        overlay.name = "overlay"
        scene.rootNode.addChildNode(overlay)
        view.scene = scene
        view.pointOfView = nil
        return view
    }

    private func update(_ view: SCNView) {
        guard let overlay = view.scene?.rootNode.childNode(withName: "overlay", recursively: false) else { return }
        overlay.childNodes.forEach { $0.removeFromParentNode() }

        if let layer {
            let plane = SCNPlane(width: CGFloat(layer.bounds.width), height: CGFloat(layer.bounds.height))
            let m = SCNMaterial()
            m.diffuse.contents = layer.image
            m.lightingModel = .constant
            m.isDoubleSided = true
            m.transparency = 0.8
            plane.materials = [m]
            let node = SCNNode(geometry: plane)
            // SCNPlane stands in XY; tipping it back makes its top edge face −Z, matching image row 0 = min Z.
            node.eulerAngles.x = -.pi / 2
            node.simdPosition = [Float(layer.bounds.center.x), Float(floorY) + 0.02, Float(layer.bounds.center.y)]
            overlay.addChildNode(node)
        }

        for s in samples where s.kind == .point {
            let value = metric.value(of: s)
            let color = value.map { PlatformColor(ColorRamp.quality.color(at: metric.normalized($0))) } ?? .gray
            let sphere = SCNSphere(radius: 0.08)
            sphere.firstMaterial?.diffuse.contents = color
            sphere.firstMaterial?.lightingModel = .constant
            let node = SCNNode(geometry: sphere)
            node.simdPosition = [Float(s.position.x), Float(s.position.y), Float(s.position.z)]
            overlay.addChildNode(node)
            let h = max(0.02, s.position.y - floorY)
            let pole = SCNCylinder(radius: 0.01, height: CGFloat(h))
            pole.firstMaterial?.diffuse.contents = color.withAlphaComponent(0.6)
            let poleNode = SCNNode(geometry: pole)
            poleNode.simdPosition = [Float(s.position.x), Float(floorY + h / 2), Float(s.position.z)]
            overlay.addChildNode(poleNode)
        }

        for ap in accessPoints {
            let box = SCNBox(width: 0.3, height: 0.08, length: 0.2, chamferRadius: 0.02)
            box.firstMaterial?.diffuse.contents = ap.kind == .router ? PlatformColor.systemOrange : PlatformColor.systemPurple
            let node = SCNNode(geometry: box)
            node.simdPosition = [Float(ap.position.x), Float(ap.position.y), Float(ap.position.z)]
            overlay.addChildNode(node)
        }
    }
}

#if os(macOS)
extension ModelSceneView: NSViewRepresentable {
    func makeNSView(context: Context) -> SCNView { makeView() }
    func updateNSView(_ view: SCNView, context: Context) { update(view) }
}
#else
extension ModelSceneView: UIViewRepresentable {
    func makeUIView(context: Context) -> SCNView { makeView() }
    func updateUIView(_ view: SCNView, context: Context) { update(view) }
}
#endif
