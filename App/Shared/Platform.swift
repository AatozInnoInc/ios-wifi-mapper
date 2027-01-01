import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import WiFiMapperCore

// The few places where iPhone, iPad and Mac need different types or modifiers, so screens can share one source.

#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
typealias PlatformColor = NSColor
#else
import ARKit
import UIKit
typealias PlatformImage = UIImage
typealias PlatformColor = UIColor
#endif

extension Image {
    init(platformImage: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platformImage)
        #else
        self.init(uiImage: platformImage)
        #endif
    }
}

extension PlatformImage {
    /// Pixels, not points: floor plan images are calibrated in these.
    var pixelSize: CGSize {
        #if os(macOS)
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return size }
        return CGSize(width: cg.width, height: cg.height)
        #else
        return CGSize(width: size.width * scale, height: size.height * scale)
        #endif
    }

    #if os(macOS)
    func jpegData(compressionQuality: CGFloat) -> Data? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: compressionQuality])
    }
    #endif
}

extension PlatformColor {
    convenience init(_ c: RGBA) {
        self.init(red: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: CGFloat(c.a) / 255)
    }
}

extension CGImage {
    func pngData() -> Data? {
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, self, nil)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }
}

/// A page of sections: a list on iPhone and iPad, a grouped form on the Mac, whose lists cut footers off after a line.
struct PageList<Content: View>: View {
    @ViewBuilder var content: Content
    @ThemePalette private var palette

    var body: some View {
        #if os(macOS)
        Form { content }.formStyle(.grouped).themedPage()
        #else
        List { Group { content }.listRowBackground(palette.row) }.themedPage()
        #endif
    }
}

extension View {
    /// A small title in the bar; Mac windows only have the one kind.
    func inlineTitle() -> some View {
        #if os(macOS)
        self
        #else
        navigationBarTitleDisplayMode(.inline)
        #endif
    }

    func decimalKeyboard() -> some View {
        #if os(macOS)
        self
        #else
        keyboardType(.decimalPad)
        #endif
    }

    /// Covers the screen on iPhone and iPad; a large sheet on the Mac.
    func cover<Item: Identifiable, Content: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        #if os(macOS)
        sheet(item: item) { content($0).frame(minWidth: 860, minHeight: 640) }
        #else
        fullScreenCover(item: item, content: content)
        #endif
    }
}

enum Platform {
    /// Every iPhone and iPad we support has AR. Macs don't, and neither does the iPad app on Vision Pro, or a simulator.
    static var hasAR: Bool {
        #if os(macOS)
        false
        #else
        #if DEBUG
        // Pictures are taken in a simulator, and show what an iPhone has.
        if ScreenshotMode.isOn { return true }
        #endif
        return ARWorldTrackingConfiguration.isSupported
        #endif
    }
}

enum PlatformText {
    #if os(macOS)
    static let tap = "Click"
    #else
    static let tap = "Tap"
    #endif
}
