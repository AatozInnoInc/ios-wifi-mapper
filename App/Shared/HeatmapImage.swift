import CoreGraphics
import SwiftUI
import WiFiMapperCore

/// Turns Core heatmap grids into images. One pixel per cell; views scale them up with smoothing.
enum HeatmapImage {
    static func make(_ grid: HeatmapGrid<Double>, metric: Metric, alpha: UInt8 = 210) -> CGImage? {
        cgImage(HeatmapRaster.rgba(grid, alpha: alpha) { metric.normalized($0) }, width: grid.columns, height: grid.rows)
    }

    /// Differences: ±`span` maps to the ends of the blue–grey–green ramp.
    static func makeDifference(_ grid: HeatmapGrid<Double>, metric: Metric, span: Double) -> CGImage? {
        let sign = metric.higherIsBetter ? 1.0 : -1.0
        return cgImage(HeatmapRaster.rgba(grid, ramp: .difference, alpha: 220) { 0.5 + sign * $0 / (2 * span) },
                       width: grid.columns, height: grid.rows)
    }

    static func makeCategorical(_ grid: HeatmapGrid<String>, palette: [String: RGBA]) -> CGImage? {
        cgImage(HeatmapRaster.rgba(grid, palette: palette), width: grid.columns, height: grid.rows)
    }

    /// Straight RGBA bytes → premultiplied CGImage.
    static func cgImage(_ rgba: [UInt8], width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, rgba.count == width * height * 4 else { return nil }
        var bytes = rgba
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let a = UInt16(bytes[i + 3])
            bytes[i] = UInt8(UInt16(bytes[i]) * a / 255)
            bytes[i + 1] = UInt8(UInt16(bytes[i + 1]) * a / 255)
            bytes[i + 2] = UInt8(UInt16(bytes[i + 2]) * a / 255)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

extension RGBA {
    var color: Color { Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255) }
}

extension Metric {
    func color(for value: Double) -> Color { ColorRamp.quality.color(at: normalized(value)).color }
}

/// Wi-Fi bars like the status bar's, with an "est." tag when the value is estimated.
struct SignalBarsView: View {
    var bars: Int
    var estimated: Bool = false
    var size: CGFloat = 22

    var body: some View {
        HStack(alignment: .bottom, spacing: size * 0.12) {
            ForEach(1...4, id: \.self) { i in
                RoundedRectangle(cornerRadius: size * 0.06)
                    .fill(i <= bars ? barColor : Color.secondary.opacity(0.25))
                    .frame(width: size * 0.18, height: size * CGFloat(i) / 4)
            }
            if estimated {
                Text("est.")
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(bars) of 4 bars\(estimated ? ", estimated" : "")")
    }

    private var barColor: Color {
        switch bars {
        case 4: .green
        case 3: Color(red: 0.55, green: 0.8, blue: 0.3)
        case 2: .yellow
        case 1: .orange
        default: .red
        }
    }
}

/// A colour legend for a metric's ramp.
struct HeatmapLegend: View {
    var metric: Metric

    var body: some View {
        let (worst, best) = metric.colorRange
        VStack(alignment: .leading, spacing: 4) {
            LinearGradient(stops: stride(from: 0.0, through: 1.0, by: 0.1).map {
                .init(color: ColorRamp.quality.color(at: $0).color, location: $0)
            }, startPoint: .leading, endPoint: .trailing)
                .frame(height: 10)
                .clipShape(Capsule())
            HStack {
                Text(metric.format(worst))
                Spacer()
                Text(metric.displayName).fontWeight(.semibold)
                Spacer()
                Text(metric.format(best))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }
}

extension SignalReading {
    /// "-61 dBm" when measured; "Estimated" otherwise.
    var strengthText: String {
        if let rssi { return "\(rssi) dBm" }
        return "Estimated"
    }
}
