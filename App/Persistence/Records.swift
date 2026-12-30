import Foundation
import SwiftData
import WiFiMapperCore

// SwiftData records. Core value types (plans, samples, APs) are stored as JSON blobs: they're read and
// written whole, and it keeps the Core package free of persistence concerns.

private let encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .iso8601
    return e
}()

private let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    return d
}()

private func jsonEncode<T: Encodable>(_ value: T) -> Data? { try? encoder.encode(value) }
private func jsonDecode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? { data.flatMap { try? decoder.decode(T.self, from: $0) } }

@Model
final class ProjectRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var address: String?
    var notes: String?
    var createdAt: Date
    /// What the user pays for, for the "ISP or Wi-Fi?" check.
    var subscribedDownloadMbps: Double?
    @Relationship(deleteRule: .cascade, inverse: \FloorRecord.project) var floors: [FloorRecord] = []

    init(id: UUID = UUID(), name: String, address: String? = nil, notes: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.address = address
        self.notes = notes
        self.createdAt = createdAt
    }

    var sortedFloors: [FloorRecord] { floors.sorted { ($0.level, $0.createdAt) < ($1.level, $1.createdAt) } }
}

@Model
final class FloorRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var level: Int
    var createdAt: Date
    @Attribute(.externalStorage) var planData: Data?
    var accessPointsData: Data?
    /// World Y of the floor surface in the scan's coordinate frame.
    var floorY: Double?
    /// The scan exists as files: model.usdz (3D model) and structure.json (RoomPlan capture).
    var hasScan: Bool = false
    /// world.arworldmap exists, so a later AR session can relocalize into the scan's frame.
    var hasWorldMap: Bool = false
    var project: ProjectRecord?
    @Relationship(deleteRule: .cascade, inverse: \SurveyRecord.floor) var surveys: [SurveyRecord] = []

    init(id: UUID = UUID(), name: String, level: Int = 0, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.level = level
        self.createdAt = createdAt
    }

    var plan: FloorPlan {
        get { jsonDecode(FloorPlan.self, planData) ?? FloorPlan() }
        set { planData = jsonEncode(newValue) }
    }

    var accessPoints: [AccessPoint] {
        get { jsonDecode([AccessPoint].self, accessPointsData) ?? [] }
        set { accessPointsData = jsonEncode(newValue) }
    }

    var sortedSurveys: [SurveyRecord] { surveys.sorted { $0.createdAt < $1.createdAt } }

    /// What kind of floor plan this floor has, for choosing how to survey it.
    var planKind: PlanKind {
        let p = plan
        if hasScan { return .scanned }
        if p.background != nil { return .image }
        if !p.walls.isEmpty { return .traced }
        return .none
    }

    enum PlanKind {
        case scanned, traced, image, none
    }
}

@Model
final class SurveyRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var ssid: String?
    var notes: String?
    @Attribute(.externalStorage) var samplesData: Data?
    var floor: FloorRecord?

    init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }

    var samples: [SurveySample] {
        get { jsonDecode([SurveySample].self, samplesData) ?? [] }
        set { samplesData = jsonEncode(newValue) }
    }

    var archive: SurveyArchive {
        SurveyArchive(id: id, name: name, createdAt: createdAt, ssid: ssid, notes: notes, samples: samples)
    }
}

extension ProjectRecord {
    var archive: ProjectArchive {
        ProjectArchive(id: id, name: name, address: address, notes: notes, createdAt: createdAt,
                       subscribedDownloadMbps: subscribedDownloadMbps,
                       floors: sortedFloors.map { f in
                           FloorArchive(id: f.id, name: f.name, level: f.level, plan: f.plan, floorY: f.floorY,
                                        accessPoints: f.accessPoints, surveys: f.sortedSurveys.map(\.archive))
                       })
    }

    /// Recreates a project from an archive, with fresh IDs so importing twice doesn't collide.
    @MainActor
    static func importArchive(_ a: ProjectArchive, into context: ModelContext) -> ProjectRecord {
        let p = ProjectRecord(name: a.name, address: a.address, notes: a.notes, createdAt: a.createdAt)
        p.subscribedDownloadMbps = a.subscribedDownloadMbps
        context.insert(p)
        for fa in a.floors {
            let f = FloorRecord(name: fa.name, level: fa.level)
            f.plan = fa.plan
            f.accessPoints = fa.accessPoints
            f.floorY = fa.floorY
            f.project = p
            context.insert(f)
            for sa in fa.surveys {
                let s = SurveyRecord(name: sa.name, createdAt: sa.createdAt)
                s.ssid = sa.ssid
                s.notes = sa.notes
                s.samples = sa.samples
                s.floor = f
                context.insert(s)
            }
        }
        return p
    }
}
