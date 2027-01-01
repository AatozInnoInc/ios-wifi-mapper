#if DEBUG
import UIKit

/// Full-length pictures. A simulator screenshot stops at the bottom of the display, so when the screenshot script
/// asks (through Documents/capture-now), the window grows to the height of the screen's scrolling content and draws
/// itself into a picture in Documents. Fixed bars end up where they'd be on a phone that tall: the navigation bar at
/// the top, the tab bar at the bottom. The status bar belongs to the system, not the app's window, so it isn't in
/// these pictures.
@MainActor
enum FullPageCapture {
    /// In points.
    static let maxHeight: CGFloat = 8000
    /// At the phone's 3x, a long screen makes a picture of tens of megabytes.
    static let scale: CGFloat = 2

    private static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    /// The script writes a name into Documents/capture-now; the picture is saved as Documents/<name>.png, so a slow
    /// capture can never be taken for the next screen's.
    static func serve() async {
        let trigger = documents.appendingPathComponent("capture-now")
        while !Task.isCancelled {
            if let name = try? String(contentsOf: trigger, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, !name.contains("/") {
                try? FileManager.default.removeItem(at: trigger)
                while !PictureRoom.isReady, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
                await capture(as: name)
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private static func capture(as name: String) async {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        let original = window.frame
        defer { window.frame = original }
        // iOS draws a snapshot at the display's scale and gives up (an all-black picture) past the GPU's largest image,
        // 8192 pixels; a taller screen is drawn in sections of at most this height, scrolling between them.
        let section = min(maxHeight, (8192 / window.traitCollection.displayScale).rounded(.down) - 16)

        // Content can grow once it has more room (lazy rows), so measure again after each step.
        for _ in 0..<4 {
            guard let scroll = mainScrollView(in: window) else { break }
            let hidden = scroll.contentSize.height + scroll.adjustedContentInset.top + scroll.adjustedContentInset.bottom - scroll.bounds.height
            guard hidden > 1, window.frame.height < section else { break }
            window.frame.size.height = min(window.frame.height + hidden.rounded(.up), section)
            window.setNeedsLayout()
            window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(700))
        }
        guard let scroll = mainScrollView(in: window) else {
            save(snapshot(window), as: name)
            return
        }

        let first = -scroll.adjustedContentInset.top
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: first), animated: false)
        try? await Task.sleep(for: .milliseconds(500))
        var pages = [page(window, scroll, shift: 0)]
        // Sections overlap, so a later one can start below a header that sticks to the top, and still miss nothing.
        let step = pages[0].bottom - pages[0].top - overlap
        var offset = first
        while step > 44, offset - first + window.bounds.height < maxHeight {
            // Rows can appear, and the content grow, as it scrolls: measure the end again each time.
            let last = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
            guard offset < last - 0.5 else { break }
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: min(offset + step, last)), animated: false)
            try? await Task.sleep(for: .milliseconds(500))
            guard scroll.contentOffset.y > offset + 0.5 else { break }
            offset = scroll.contentOffset.y
            pages.append(page(window, scroll, shift: offset - first))
        }
        guard pages.count > 1 else {
            save(pages[0].image, as: name)
            return
        }

        // The first section from the top, each later one's unobstructed middle where its content belongs, and the last
        // one's bottom bar at the end. Where sections overlap, the later one is drawn over the earlier.
        let width = window.bounds.width
        let height = window.bounds.height
        let total = height + (pages.last?.shift ?? 0)
        let joined = UIGraphicsImageRenderer(size: CGSize(width: width, height: total), format: format()).image { context in
            for (index, page) in pages.enumerated() {
                let from = index == 0 ? 0 : page.top
                let to = index == pages.count - 1 ? height : page.bottom
                context.cgContext.saveGState()
                context.cgContext.clip(to: CGRect(x: 0, y: from + page.shift, width: width, height: to - from))
                page.image.draw(at: CGPoint(x: 0, y: page.shift))
                context.cgContext.restoreGState()
            }
        }
        save(joined, as: name)
    }

    /// How far sections overlap, in points: room for a header that sticks to the top of a plain list.
    private static let overlap: CGFloat = 120

    /// One section: its picture, how far down the page it belongs, and the part of the window (in window points) where
    /// content shows unobstructed, between the bars and below a section header stuck to the top.
    private static func page(_ window: UIWindow, _ scroll: UIScrollView, shift: CGFloat) -> (image: UIImage, shift: CGFloat, top: CGFloat, bottom: CGFloat) {
        let frame = scroll.convert(scroll.bounds, to: window)
        var top = frame.minY + scroll.adjustedContentInset.top
        let bottom = frame.maxY - scroll.adjustedContentInset.bottom
        if shift > 0 {
            let barTop = top
            for view in scroll.subviews where view is UICollectionReusableView && !(view is UICollectionViewCell) && !view.isHidden {
                let header = view.convert(view.bounds, to: window)
                if abs(header.minY - barTop) < 2 { top = max(top, min(header.maxY, barTop + overlap)) }
            }
        }
        return (snapshot(window), shift, top, bottom)
    }

    private static func format() -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        // 8 bits a channel: the default on a wide-colour display is 16, which doubles the file for nothing visible.
        format.preferredRange = .standard
        return format
    }

    private static func snapshot(_ window: UIWindow) -> UIImage {
        UIGraphicsImageRenderer(bounds: window.bounds, format: format()).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    private static func save(_ image: UIImage, as name: String) {
        try? image.pngData()?.write(to: documents.appendingPathComponent("\(name).png"), options: .atomic)
    }

    /// The screen's own vertical scroll view: the largest visible one, so a row of chips or a tab that isn't showing
    /// doesn't count.
    private static func mainScrollView(in window: UIWindow) -> UIScrollView? {
        var best: UIScrollView?
        var bestArea: CGFloat = 0
        func visit(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let scroll = view as? UIScrollView, scroll.isScrollEnabled, scroll.contentSize.width <= scroll.bounds.width + 1 {
                let shown = scroll.convert(scroll.bounds, to: window).intersection(window.bounds)
                let area = shown.isNull ? 0 : shown.width * shown.height
                if area > bestArea {
                    best = scroll
                    bestArea = area
                }
            }
            view.subviews.forEach(visit)
        }
        visit(window)
        return best
    }
}
#endif
