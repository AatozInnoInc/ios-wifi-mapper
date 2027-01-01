#if DEBUG
import AppKit

/// The Mac's version of FullPageCapture: the app draws its own window into a picture, so nothing else on screen can end
/// up in it. The window first grows to the height of its scrolling content.
@MainActor
enum FullPageCapture {
    static let maxHeight: CGFloat = 4000

    private static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    /// The script writes a name into Documents/capture-now; the picture is saved as Documents/<name>.png.
    static func serve() async {
        let trigger = documents.appendingPathComponent("capture-now")
        while !Task.isCancelled {
            if let name = try? String(contentsOf: trigger, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, !name.contains("/") {
                try? FileManager.default.removeItem(at: trigger)
                await capture(as: name)
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private static func capture(as name: String) async {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }),
              let frameView = window.contentView?.superview else { return }
        // Pictures shouldn't depend on this Mac's appearance, its display's height, or the size the window last had.
        NSApp.appearance = NSAppearance(named: ScreenshotMode.isDark ? .darkAqua : .aqua)
        allowAnyHeight(window)
        window.setContentSize(NSSize(width: 1080, height: 720))
        try? await Task.sleep(for: .milliseconds(300))
        for _ in 0..<4 {
            guard let scroll = mainScrollView(in: frameView), let content = scroll.documentView else { break }
            let hidden = content.frame.height + scroll.contentInsets.top + scroll.contentInsets.bottom - scroll.frame.height
            guard hidden > 1, window.frame.height < maxHeight else { break }
            window.setContentSize(NSSize(width: window.contentLayoutRect.width,
                                         height: min(window.contentLayoutRect.height + hidden.rounded(.up), maxHeight)))
            window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(500))
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard let picture = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return }
        frameView.cacheDisplay(in: frameView.bounds, to: picture)
        drawSidebar(of: frameView, into: picture)
        try? picture.representation(using: .png, properties: [:])?
            .write(to: documents.appendingPathComponent("\(name).png"), options: .atomic)
    }

    /// macOS keeps titled windows no taller than the display.
    private static func allowAnyHeight(_ window: NSWindow) {
        let unconstrained: @convention(block) (NSWindow, NSRect, NSScreen?) -> NSRect = { _, frame, _ in frame }
        class_replaceMethod(type(of: window), #selector(NSWindow.constrainFrameRect(_:to:)),
                            imp_implementationWithBlock(unconstrained), "{CGRect={CGPoint=dd}{CGSize=dd}}@:{CGRect={CGPoint=dd}{CGSize=dd}}@")
    }

    /// The system draws a sidebar's glass outside the app, and drops its rows from the picture along with it.
    private static func drawSidebar(of frameView: NSView, into picture: NSBitmapImageRep) {
        guard let table = first(NSTableView.self, in: frameView, where: { $0.effectiveStyle == .sourceList }),
              let rows = table.bitmapImageRepForCachingDisplay(in: table.bounds) else { return }
        // The highlight is glass too, and would come out black.
        let selected = table.selectedRow
        table.selectionHighlightStyle = .none
        table.cacheDisplay(in: table.bounds, to: rows)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        var place = table.convert(table.bounds, to: frameView)
        if frameView.isFlipped { place.origin.y = frameView.bounds.height - place.maxY }
        // What's left where the glass was is black on macOS 26 and see-through on macOS 27. Keep only the window's buttons.
        let column = sidebarWidth(around: table), height = frameView.bounds.height
        NSColor(white: 0.97, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: column, height: height - 48).fill()
        NSRect(x: 0, y: height - 48, width: 12, height: 48).fill()
        NSRect(x: 0, y: height - 8, width: column, height: 8).fill()
        if selected >= 0 {
            var row = table.rect(ofRow: selected)
            if table.isFlipped { row.origin.y = table.bounds.height - row.maxY }
            NSColor(white: 0.88, alpha: 1).setFill()
            NSBezierPath(roundedRect: row.offsetBy(dx: place.minX, dy: place.minY).insetBy(dx: 10, dy: 0), xRadius: 7, yRadius: 7).fill()
        }
        rows.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func sidebarWidth(around view: NSView) -> CGFloat {
        var view = view
        while let parent = view.superview {
            if parent is NSSplitView { return view.frame.width }
            view = parent
        }
        return view.frame.width
    }

    private static func first<V: NSView>(_: V.Type, in view: NSView, where matches: (V) -> Bool) -> V? {
        if let v = view as? V, matches(v) { return v }
        for sub in view.subviews { if let found = first(V.self, in: sub, where: matches) { return found } }
        return nil
    }

    /// The largest vertical one, so the sidebar doesn't count.
    private static func mainScrollView(in view: NSView) -> NSScrollView? {
        var best: NSScrollView?
        func visit(_ view: NSView) {
            guard !view.isHidden else { return }
            if let scroll = view as? NSScrollView, scroll.frame.width * scroll.frame.height > (best.map { $0.frame.width * $0.frame.height } ?? 0) {
                best = scroll
            }
            view.subviews.forEach(visit)
        }
        visit(view)
        return best
    }
}
#endif
