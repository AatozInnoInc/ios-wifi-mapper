import Foundation

/// Large per-floor files live outside SwiftData, under Documents/Floors/<floor id>/.
enum FileStore {
    static var root: URL {
        URL.documentsDirectory.appending(path: "Floors", directoryHint: .isDirectory)
    }

    static func directory(for floorID: UUID) -> URL {
        let url = root.appending(path: floorID.uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The 3D model exported from RoomPlan.
    static func modelURL(_ floorID: UUID) -> URL { directory(for: floorID).appending(path: "model.usdz") }
    /// The RoomPlan capture as JSON (`CapturedStructure` is Codable), kept so plans can be re-projected.
    static func structureURL(_ floorID: UUID) -> URL { directory(for: floorID).appending(path: "structure.json") }
    /// The ARWorldMap that lets a later session relocalize into the scan's coordinates.
    static func worldMapURL(_ floorID: UUID) -> URL { directory(for: floorID).appending(path: "world.arworldmap") }
    static func fileURL(_ floorID: UUID, _ name: String) -> URL { directory(for: floorID).appending(path: name) }

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path()) }

    static func deleteFiles(for floorID: UUID) {
        try? FileManager.default.removeItem(at: root.appending(path: floorID.uuidString, directoryHint: .isDirectory))
    }

    /// A fresh folder in the temporary directory for an export.
    static func exportDirectory(named name: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "Export-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
            .appending(path: name, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Makes a string safe to use as a file name.
    static func safeName(_ s: String) -> String {
        let cleaned = s.map { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" ? $0 : "_" }
        let out = String(cleaned).trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? "WiFi Mapper" : out
    }
}
