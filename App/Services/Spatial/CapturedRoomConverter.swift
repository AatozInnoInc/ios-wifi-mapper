import Foundation
import RoomPlan
import simd
import WiFiMapperCore

/// Copies RoomPlan captures into Core's plain value types, which do the geometry.
enum CapturedRoomConverter {
    static func transform(_ m: simd_float4x4) -> Transform4 {
        func col(_ c: simd_float4) -> SIMD4<Double> { SIMD4(Double(c.x), Double(c.y), Double(c.z), Double(c.w)) }
        return Transform4(c0: col(m.columns.0), c1: col(m.columns.1), c2: col(m.columns.2), c3: col(m.columns.3))
    }

    static func point(_ v: simd_float3) -> WorldPoint { WorldPoint(Double(v.x), Double(v.y), Double(v.z)) }

    static func category(_ c: CapturedRoom.Surface.Category) -> ScanSurface.Category {
        switch c {
        case .wall: .wall
        case .door: .door
        case .window: .window
        case .opening: .opening
        case .floor: .floor
        @unknown default: .wall
        }
    }

    static func surface(_ s: CapturedRoom.Surface) -> ScanSurface {
        ScanSurface(id: s.identifier, category: category(s.category), transform: transform(s.transform),
                    dimensions: point(s.dimensions), polygonCorners: s.polygonCorners.map(point),
                    parentID: s.parentIdentifier)
    }

    static func object(_ o: CapturedRoom.Object) -> ScanObject {
        ScanObject(id: o.identifier, category: String(describing: o.category), transform: transform(o.transform),
                   dimensions: point(o.dimensions))
    }

    static func section(_ s: CapturedRoom.Section) -> ScanSection {
        ScanSection(label: String(describing: s.label), center: point(s.center))
    }

    static func input(_ room: CapturedRoom) -> ScanInput {
        let surfaces = room.walls + room.doors + room.windows + room.openings + room.floors
        return ScanInput(surfaces: surfaces.map(surface), objects: room.objects.map(object),
                         sections: room.sections.map(section))
    }

    static func input(_ structure: CapturedStructure) -> ScanInput {
        let surfaces = structure.walls + structure.doors + structure.windows + structure.openings + structure.floors
        return ScanInput(surfaces: surfaces.map(surface), objects: structure.objects.map(object),
                         sections: structure.sections.map(section))
    }

    /// The lowest floor surface's height, used to place heatmaps and judge router height.
    static func floorY(_ surfaces: [CapturedRoom.Surface]) -> Double? {
        surfaces.map { Double($0.transform.columns.3.y) }.min()
    }

    static func plan(_ room: CapturedRoom) -> FloorPlan { ScanProjection.project(input(room)) }
    static func plan(_ structure: CapturedStructure) -> FloorPlan { ScanProjection.project(input(structure)) }
}
