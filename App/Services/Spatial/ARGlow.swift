import RealityKit
import SwiftUI
import UIKit
import WiFiMapperCore

/// The chosen theme's colors, for drawing over the camera. The screens there are always dark, so these are the theme's
/// own whatever the device is set to. Signal colors aren't among them: green to red means the same in every theme.
struct ARColors: Equatable {
    /// Stems, rings and doors. The Find screens have an accent of their own.
    let accent, findAccent: UIColor
    let wall, window, opening: UIColor
    /// Far to near.
    let cool, mild, warm, hot: UIColor
    /// Labels.
    let card, text: UIColor

    init(_ palette: Palette) {
        func dark(_ c: Color) -> UIColor { UIColor(c).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)) }
        accent = dark(palette.accent ?? Color(.accent))
        findAccent = dark(palette.find.warm)
        wall = dark(palette.plan.wall)
        window = dark(palette.plan.window)
        opening = dark(palette.find.mild)
        (cool, mild, warm, hot) = (dark(palette.find.cool), dark(palette.find.mild), dark(palette.find.warm), dark(palette.find.hot))
        card = dark(palette.overCamera)
        text = dark(palette.plan.text)
    }

    func heat(at closeness: Double) -> UIColor { .blend([cool, mild, warm, hot], at: closeness) }
}

extension FindColors {
    /// Like the meter's scale, but without steps.
    func blend(at closeness: Double) -> UIColor { .blend([cool, mild, warm, hot].map { UIColor($0) }, at: closeness) }
}

extension UIColor {
    /// `t` is 0 at the first color and 1 at the last.
    static func blend(_ stops: [UIColor], at t: Double) -> UIColor {
        let x = max(0, min(1, t)) * Double(stops.count - 1)
        let i = min(stops.count - 2, Int(x))
        return stops[i].mixed(with: stops[i + 1], x - Double(i))
    }

    func mixed(with other: UIColor, _ share: Double) -> UIColor {
        var a = (r: CGFloat(0), g: CGFloat(0), b: CGFloat(0), a: CGFloat(0)), b = a
        getRed(&a.r, green: &a.g, blue: &a.b, alpha: &a.a)
        other.getRed(&b.r, green: &b.g, blue: &b.b, alpha: &b.a)
        let t = CGFloat(share)
        return UIColor(red: a.r + (b.r - a.r) * t, green: a.g + (b.g - a.g) * t, blue: a.b + (b.b - a.b) * t, alpha: a.a + (b.a - a.a) * t)
    }

    /// The bright middle of a neon tube in this color.
    var core: UIColor { mixed(with: .white, 0.55) }
}

/// Soft shapes of light. Each is one small picture of how see-through it is, shared by every color and size, on a flat
/// piece of geometry. RealityKit's own bloom needs iOS 27 and its particles iOS 18; this looks the same everywhere.
@MainActor
enum Glow {
    enum Shape: CaseIterable {
        case halo, ring, wave, beam, line, star, arcSmall, arcMiddle, arcLarge, fade
    }

    // MARK: Pieces

    // One square each, stretched to size: making a shape for every pin of a long survey took a second.
    private static let standing = MeshResource.generatePlane(width: 1, height: 1)
    private static let lying = MeshResource.generatePlane(width: 1, depth: 1)

    /// Upright, facing +Z.
    static func panel(_ shape: Shape, _ width: Float, _ height: Float, _ color: UIColor, _ opacity: Float = 1) -> ModelEntity {
        let e = ModelEntity(mesh: standing, materials: [material(shape, color, opacity)])
        e.scale = [width, height, 1]
        return e
    }

    /// Flat on the floor, facing up.
    static func disc(_ shape: Shape, _ diameter: Float, _ color: UIColor, _ opacity: Float = 1) -> ModelEntity {
        let e = ModelEntity(mesh: lying, materials: [material(shape, color, opacity)])
        e.scale = [diameter, 1, diameter]
        return e
    }

    /// Neon tubes: a wide glow with a bright, thin middle. They're flat, and face along `normal`.
    static func tubes(_ segments: [(SIMD3<Float>, SIMD3<Float>)], facing normal: SIMD3<Float>, width: Float, _ color: UIColor,
                      _ opacity: Float = 1) -> Entity {
        let out = Entity()
        for (w, c, o, lift) in [(width, color, opacity * 0.8, Float(0)), (width * 0.3, color.core, opacity, 0.002)] {
            guard let mesh = strips(segments.map { ($0.0 + normal * lift, $0.1 + normal * lift) }, facing: normal, width: w) else { continue }
            out.addChild(ModelEntity(mesh: mesh, materials: [material(.line, c, o)]))
        }
        return out
    }

    /// A tube bent into a circle on the floor.
    static func circle(radius: Float, width: Float, _ color: UIColor, _ opacity: Float = 1) -> Entity {
        let points = (0...72).map { i -> SIMD3<Float> in
            let a = Float(i) / 72 * 2 * .pi
            return [cos(a) * radius, 0, sin(a) * radius]
        }
        return tubes(Array(zip(points, points.dropFirst())), facing: [0, 1, 0], width: width, color, opacity)
    }

    /// Solid, in exactly this color.
    static func ball(_ radius: Float, _ color: UIColor) -> ModelEntity {
        let mesh = balls[radius] ?? .generateSphere(radius: radius)
        balls[radius] = mesh
        return ModelEntity(mesh: mesh, materials: [plain(color)])
    }

    private static var balls: [Float: MeshResource] = [:]

    // MARK: Materials

    private struct Recipe: Hashable {
        /// Nil is solid.
        var shape: Shape?
        var color: UIColor
        var opacity: Float
    }

    /// Kept, because making one takes milliseconds and a long survey needs a thousand, of a few dozen kinds.
    private static var materials: [Recipe: UnlitMaterial] = [:]

    private static func kept(_ recipe: Recipe, make: () -> UnlitMaterial) -> UnlitMaterial {
        if let m = materials[recipe] { return m }
        let m = make()
        materials[recipe] = m
        return m
    }

    static func material(_ shape: Shape, _ color: UIColor, _ opacity: Float) -> UnlitMaterial {
        kept(Recipe(shape: shape, color: color, opacity: opacity)) { seeThrough(plain(color), opacity, mask(shape)) }
    }

    private static func seeThrough(_ material: UnlitMaterial, _ opacity: Float, _ mask: TextureResource?) -> UnlitMaterial {
        var m = material
        m.blending = .transparent(opacity: .init(scale: opacity, texture: mask.map { .init($0) }))
        // Light doesn't hide the light behind it.
        if #available(iOS 18.0, *) { m.writesDepth = false }
        return m
    }

    /// Without RealityKit's film-like adjustment, where it can be turned off, so a theme's colors stay its own.
    private static let blank: UnlitMaterial = {
        if #available(iOS 18.0, *) { UnlitMaterial(applyPostProcessToneMap: false) } else { UnlitMaterial() }
    }()

    static func plain(_ color: UIColor = .white) -> UnlitMaterial {
        kept(Recipe(shape: nil, color: color, opacity: 1)) {
            var m = blank
            m.color = .init(tint: color)
            return m
        }
    }

    /// A picture with see-through parts, such as a label or a heatmap.
    static func picture(_ image: CGImage, width: Float, height: Float, opacity: Float = 1) -> ModelEntity? {
        guard let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color, mipmapsMode: .allocateAndGenerateAll)),
              let clear = transparency(of: image).flatMap(texture(mask:)) else { return nil }
        var m = plain()
        m.color = .init(tint: .white, texture: .init(texture))
        return ModelEntity(mesh: .generatePlane(width: width, height: height), materials: [seeThrough(m, opacity, clear)])
    }

    /// How see-through each part of a picture is, as shades of gray. A material reads that from brightness.
    private static func transparency(of image: CGImage) -> CGImage? {
        let (w, h) = (image.width, image.height)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return gray((0..<w * h).map { data[$0 * 4 + 3] }, width: w, height: h)
    }

    private static func gray(_ values: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(values.flatMap { [$0, $0, $0, 255] }) as CFData) else { return nil }
        // Opaque: RealityKit divides by transparency, which would undo every soft edge.
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.linearSRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func texture(mask image: CGImage) -> TextureResource? {
        try? .generate(from: image, options: .init(semantic: .raw, mipmapsMode: .allocateAndGenerateAll))
    }

    // MARK: Meshes

    /// A flat strip along each segment, seen from both sides.
    private static func strips(_ segments: [(SIMD3<Float>, SIMD3<Float>)], facing normal: SIMD3<Float>, width: Float) -> MeshResource? {
        var positions: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = [], triangles: [UInt32] = []
        for (a, b) in segments where simd_distance(a, b) > 0.001 {
            let along = simd_normalize(b - a)
            let side = simd_normalize(simd_cross(normal, along)) * width / 2
            let n = UInt32(positions.count)
            positions += [a - side, b - side, b + side, a + side]
            uvs += [[0, 0], [1, 0], [1, 1], [0, 1]]
            triangles += [n, n + 1, n + 2, n, n + 2, n + 3, n, n + 2, n + 1, n, n + 3, n + 2]
        }
        guard !triangles.isEmpty else { return nil }
        var d = MeshDescriptor(name: "strips")
        d.positions = MeshBuffers.Positions(positions)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uvs)
        d.primitives = .triangles(triangles)
        return try? .generate(from: [d])
    }

    /// A standing rectangle seen from both sides, centered, fading from the bottom up.
    static func sheet(_ width: Float, _ height: Float, _ color: UIColor, _ opacity: Float) -> ModelEntity? {
        let (w, h) = (width / 2, height / 2)
        var d = MeshDescriptor(name: "sheet")
        d.positions = MeshBuffers.Positions([[-w, -h, 0], [w, -h, 0], [w, h, 0], [-w, h, 0]])
        d.textureCoordinates = MeshBuffers.TextureCoordinates([[0, 0], [1, 0], [1, 1], [0, 1]])
        d.primitives = .triangles([0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2])
        guard let mesh = try? MeshResource.generate(from: [d]) else { return nil }
        return ModelEntity(mesh: mesh, materials: [material(.fade, color, opacity)])
    }

    // MARK: Masks

    private static var masks: [Shape: TextureResource] = [:]

    static func mask(_ shape: Shape) -> TextureResource? {
        if let done = masks[shape] { return done }
        let made = maskImage(shape).flatMap(texture(mask:))
        masks[shape] = made
        return made
    }

    static func maskImage(_ shape: Shape) -> CGImage? {
        let size = shape == .wave ? 512 : 256
        var values: [UInt8] = []
        values.reserveCapacity(size * size)
        for y in 0..<size {
            for x in 0..<size {
                // −1 to 1 across, and up.
                let u = (Float(x) + 0.5) / Float(size) * 2 - 1, v = 1 - (Float(y) + 0.5) / Float(size) * 2
                values.append(UInt8((max(0, min(1, light(shape, u, v))) * 255).rounded()))
            }
        }
        return gray(values, width: size, height: size)
    }

    private static func light(_ shape: Shape, _ u: Float, _ v: Float) -> Float {
        func bell(_ x: Float, _ width: Float) -> Float { exp(-(x / width) * (x / width)) }
        /// 1 until `from`, then down to nothing at 1, so no picture shows its edge.
        func edge(_ x: Float, _ from: Float) -> Float { 1 - simd_smoothstep(from, 1, abs(x)) }
        let r = (u * u + v * v).squareRoot()
        switch shape {
        case .halo:
            return bell(r, 0.42) * edge(r, 0.6)
        case .ring:
            return (bell(r - 0.84, 0.035) + bell(r - 0.84, 0.1) * 0.45) * edge(r, 0.9)
        case .wave:
            // Thinner, because it's drawn much larger.
            return (bell(r - 0.9, 0.009) + bell(r - 0.9, 0.035) * 0.45) * edge(r, 0.95)
        case .line:
            return bell(v, 0.45) * edge(v, 0.5)
        case .beam:
            // Strong near the floor and gone by the top.
            let up = (v + 1) / 2
            return (bell(u, 0.1) + bell(u, 0.4) * 0.45) * edge(u, 0.6) * (1 - simd_smoothstep(0.35, 1, up)) * simd_smoothstep(0, 0.03, up)
        case .star:
            // Four points, like the ones on the icon.
            let arms = max(0, 1 - (abs(u).squareRoot() + abs(v).squareRoot()) / 0.98)
            return min(1, arms * 3.2 + bell(r, 0.16) * 0.9) * edge(r, 0.7)
        case .arcSmall, .arcMiddle, .arcLarge:
            // Around the bottom center, 64° wide, with round ends.
            let radius: Float = shape == .arcSmall ? 0.62 : shape == .arcMiddle ? 1.09 : 1.56
            let (x, y) = (u, v + 1)
            let angle = max(-0.56, min(0.56, atan2(x, y)))
            let d = ((x - sin(angle) * radius) * (x - sin(angle) * radius) + (y - cos(angle) * radius) * (y - cos(angle) * radius)).squareRoot()
            return max(1 - simd_smoothstep(0.125, 0.155, d), bell(d - 0.12, 0.09) * 0.5) * edge(u, 0.9)
        case .fade:
            return 1 - simd_smoothstep(-1, 1, v) * 0.85
        }
    }
}

extension ModelEntity {
    /// How strongly it glows. (`OpacityComponent` needs iOS 18.)
    func setGlow(_ opacity: Float) {
        guard var m = model?.materials.first as? UnlitMaterial, case .transparent(let old) = m.blending, abs(old.scale - opacity) > 0.004 else { return }
        m.blending = .transparent(opacity: .init(scale: opacity, texture: old.texture))
        model?.materials = [m]
    }

    func recolor(_ color: UIColor) {
        guard var m = model?.materials.first as? UnlitMaterial, m.color.tint != color else { return }
        m.color.tint = color
        model?.materials = [m]
    }
}

/// A caption that hangs in the air. Drawn once, as a picture.
struct ARLabel: View {
    enum Content: Hashable {
        case text(String)
        /// Estimated signal, which has no number.
        case bars(Int)
    }

    let content: Content
    let colors: ARColors
    /// A picture is drawn without the app's surroundings, so this is a fixed size, in points.
    static let height = 34.0

    var body: some View {
        Group {
            switch content {
            case .text(let text): Text(text).font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
            case .bars(let bars): SignalBarsView(bars: bars, estimated: true, size: 18)
            }
        }
        .foregroundStyle(Color(uiColor: colors.text))
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .background(Color(uiColor: colors.card), in: Capsule())
        .overlay { Capsule().strokeBorder(Color(uiColor: colors.accent), lineWidth: 1.5) }
        .padding(2)
        .environment(\.colorScheme, .dark)
    }

    /// `height` is the label's, in metres.
    @MainActor
    func entity(height: Float) -> ModelEntity? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 4
        guard let image = renderer.cgImage else { return nil }
        let tall = height * Float(image.height) / Float(Self.height * 4)
        return Glow.picture(image, width: tall * Float(image.width) / Float(image.height), height: tall)
    }
}
