import Foundation

public enum UnitSystem: String, Codable, CaseIterable, Sendable {
    case metric, imperial

    public func length(_ metres: Double) -> String {
        switch self {
        case .metric:
            return metres < 1 ? "\(Int((metres * 100).rounded())) cm" : String(format: "%.1f m", metres)
        case .imperial:
            let totalInches = Int((metres / 0.0254).rounded())
            let feet = totalInches / 12, inches = totalInches % 12
            return feet == 0 ? "\(inches)\"" : inches == 0 ? "\(feet)'" : "\(feet)' \(inches)\""
        }
    }

    public func area(_ squareMetres: Double) -> String {
        switch self {
        case .metric: String(format: "%.1f m²", squareMetres)
        case .imperial: "\(Int((squareMetres * 10.7639).rounded())) ft²"
        }
    }
}

/// The portable form of a project: what "Export project" writes and "Import project" reads. Scan files
/// (USDZ, ARWorldMap) travel alongside it in the share bundle; this holds everything else.
public struct ProjectArchive: Codable, Hashable, Sendable {
    public static let currentFormatVersion = 1

    public var formatVersion: Int
    public var id: UUID
    public var name: String
    public var address: String?
    public var notes: String?
    public var createdAt: Date
    public var exportedAt: Date
    public var subscribedDownloadMbps: Double?
    public var floors: [FloorArchive]

    public init(id: UUID = UUID(), name: String, address: String? = nil, notes: String? = nil,
                createdAt: Date = Date(), exportedAt: Date = Date(), subscribedDownloadMbps: Double? = nil,
                floors: [FloorArchive] = []) {
        self.formatVersion = Self.currentFormatVersion
        self.id = id
        self.name = name
        self.address = address
        self.notes = notes
        self.createdAt = createdAt
        self.exportedAt = exportedAt
        self.subscribedDownloadMbps = subscribedDownloadMbps
        self.floors = floors
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(self)
    }

    public enum ImportError: Error, Equatable {
        case newerFormat(Int)
    }

    public static func decode(_ data: Data) throws -> ProjectArchive {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let archive = try d.decode(ProjectArchive.self, from: data)
        guard archive.formatVersion <= currentFormatVersion else { throw ImportError.newerFormat(archive.formatVersion) }
        return archive
    }
}

public struct FloorArchive: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// 0 = ground floor, negative for basements.
    public var level: Int
    public var plan: FloorPlan
    public var floorY: Double?
    public var accessPoints: [AccessPoint]
    public var surveys: [SurveyArchive]

    public init(id: UUID = UUID(), name: String, level: Int = 0, plan: FloorPlan = FloorPlan(), floorY: Double? = nil,
                accessPoints: [AccessPoint] = [], surveys: [SurveyArchive] = []) {
        self.id = id
        self.name = name
        self.level = level
        self.plan = plan
        self.floorY = floorY
        self.accessPoints = accessPoints
        self.surveys = surveys
    }
}

public struct SurveyArchive: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var ssid: String?
    public var notes: String?
    public var samples: [SurveySample]

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date(), ssid: String? = nil, notes: String? = nil,
                samples: [SurveySample] = []) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.ssid = ssid
        self.notes = notes
        self.samples = samples
    }
}

/// Before/after summary of two surveys of the same floor.
public struct SurveyComparison: Sendable {
    public struct Delta: Sendable {
        public var metric: Metric
        public var before: Double?
        public var after: Double?
        public var change: Double? {
            guard let before, let after else { return nil }
            return after - before
        }
        /// Whether the change is an improvement for this metric; nil when nothing changed.
        public var improved: Bool? {
            guard let change, change != 0 else { return nil }
            return (change > 0) == metric.higherIsBetter
        }
    }

    public var deltas: [Delta]
    public var coverageBefore: Double?
    public var coverageAfter: Double?
    /// `after − before` per cell, in the given metric.
    public var difference: HeatmapGrid<Double>?

    public static func compare(before: [SurveySample], after: [SurveySample], plan: FloorPlan, metric: Metric = .rssi,
                               grade: SignalGrade = .standard, options: HeatmapOptions = HeatmapOptions()) -> SurveyComparison {
        let deltas = Metric.allCases.compactMap { m -> Delta? in
            let b = Stats.median(before.compactMap { m.value(of: $0) })
            let a = Stats.median(after.compactMap { m.value(of: $0) })
            return b == nil && a == nil ? nil : Delta(metric: m, before: b, after: a)
        }
        func grid(_ s: [SurveySample]) -> HeatmapGrid<Double>? {
            Heatmap.interpolate(s.compactMap { x in metric.value(of: x).map { (x.planPoint, $0) } }, plan: plan, options: options)
        }
        let gb = grid(before), ga = grid(after)
        let threshold = metric == .rssi ? Double(grade.good) : nil
        return SurveyComparison(
            deltas: deltas,
            coverageBefore: threshold.flatMap { t in gb?.fraction(meeting: t) },
            coverageAfter: threshold.flatMap { t in ga?.fraction(meeting: t) },
            difference: (ga != nil && gb != nil) ? HeatmapGrid.difference(after: ga!, before: gb!) : nil)
    }
}
