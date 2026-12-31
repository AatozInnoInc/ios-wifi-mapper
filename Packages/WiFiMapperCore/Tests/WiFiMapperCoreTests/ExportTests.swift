import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import Testing
@testable import WiFiMapperCore

@Suite struct CSVTests {
    @Test func headerAndRow() {
        let plan = Fixtures.twoRoomPlan()
        var s = Fixtures.sample([1, 1], rssi: -61, bssid: "aa:bb:cc:dd:ee:ff", channel: 36, download: 123.456, latency: 12)
        s.note = "by the \"big\" window, east side"
        let csv = CSVExporter.csv(surveys: [SurveyArchive(name: "Before", samples: [s])], plan: plan)
        let lines = csv.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.count == 3) // header, row, trailing newline
        #expect(lines[0].split(separator: ",").count == CSVExporter.header.count)
        #expect(lines[1].hasPrefix("Before,"))
        #expect(lines[1].contains(",Bedroom 1,measured,-61,"))
        #expect(lines[1].contains(",5 GHz,"))
        #expect(lines[1].contains(",123.46,"))
        #expect(lines[1].hasSuffix(#""by the ""big"" window, east side""#))
    }

    @Test func formulaInjectionIsDefused() {
        #expect(CSVExporter.escape("=HYPERLINK(\"x\")").hasPrefix("\"'="))
        #expect(CSVExporter.escape("-61") == "-61")
        #expect(CSVExporter.escape("@SUM") == "'@SUM")
    }
}

@Suite struct SVGTests {
    final class Collector: NSObject, XMLParserDelegate {
        var counts: [String: Int] = [:]
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            counts[name, default: 0] += 1
        }
    }

    @Test func wellFormedBlueprint() throws {
        let plan = Fixtures.twoRoomPlan()
        let samples = [Fixtures.sample([1, 1], rssi: -50), Fixtures.sample([6, 3], rssi: -75)]
        let grid = Heatmap.interpolate(samples.map { ($0.planPoint, Double($0.signal!.rssi!)) }, plan: plan)
        let svg = SVGExporter.svg(plan: plan, heatmap: grid, metric: .rssi, samples: samples,
                                  accessPoints: [AccessPoint(name: "R & D", position: [2, 1, 2])], suggested: [[6, 2]])
        let parser = XMLParser(data: Data(svg.utf8))
        let c = Collector()
        parser.delegate = c
        #expect(parser.parse(), "SVG should be well-formed XML")
        #expect(c.counts["svg"] == 1)
        // 5 walls + door cut + 2 window strokes (none here)
        #expect(c.counts["line", default: 0] == 6)
        #expect(c.counts["path"] == 1) // door swing
        #expect(c.counts["polygon", default: 0] == 3) // 2 rooms + 1 TV
        #expect(c.counts["circle", default: 0] == 4) // 2 samples, 1 AP, 1 suggestion
        #expect(c.counts["rect", default: 0] > 2) // background + heatmap runs
        #expect(svg.contains("Bedroom 1"))
        #expect(svg.contains("16.0 m²"))
        #expect(svg.contains("-50 dBm"))
    }

    @Test func imperialLabels() {
        let svg = SVGExporter.svg(plan: Fixtures.twoRoomPlan(), style: .clean, units: .imperial)
        #expect(svg.contains("172 ft²"))
        #expect(svg.contains("26' 3&quot;"))
    }
}

@Suite struct DXFTests {
    @Test func goldenSingleWall() {
        let plan = FloorPlan(walls: [Wall(segment: Segment([0, 0], [2, 1]))])
        let dxf = DXFExporter.dxf(plan: plan)
        let entities = dxf.components(separatedBy: "2\nENTITIES\n")[1]
        #expect(entities == """
        0
        LINE
        8
        WALLS
        10
        0.0000
        20
        -0.0000
        30
        0.0
        11
        2.0000
        21
        -1.0000
        31
        0.0
        0
        ENDSEC
        0
        EOF

        """)
    }

    @Test func structure() {
        let plan = Fixtures.twoRoomPlan()
        let dxf = DXFExporter.dxf(plan: plan, samples: [Fixtures.sample([1, 1], rssi: -50)],
                                  accessPoints: [AccessPoint(name: "Router", position: [2, 1, 2])])
        let lines = dxf.split(separator: "\n").map(String.init)
        #expect(lines.count % 2 == 0, "group codes and values come in pairs")
        #expect(lines.first == "0" && lines[1] == "SECTION")
        #expect(lines.suffix(2) == ["0", "EOF"])
        let pairs = stride(from: 0, to: lines.count, by: 2).map { (lines[$0], lines[$0 + 1]) }
        #expect(pairs.filter { $0 == ("0", "LINE") }.count == 5 + 1 + 4) // walls, door, TV edges
        #expect(pairs.filter { $0 == ("0", "CIRCLE") }.count == 2)
        #expect(pairs.contains { $0 == ("1", "Bedroom 2") })
    }
}

@Suite struct ArchiveTests {
    @Test func roundTrip() throws {
        let survey = SurveyArchive(name: "Before", createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                                   samples: [Fixtures.sample([1, 1], rssi: -60, download: 100)])
        let floor = FloorArchive(name: "Ground", plan: Fixtures.twoRoomPlan(), floorY: 0,
                                 accessPoints: [AccessPoint(name: "R", position: [1, 1, 1])], surveys: [survey])
        var p = ProjectArchive(name: "Home", address: "1 Main St", createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                               exportedAt: Date(timeIntervalSince1970: 1_700_000_100), floors: [floor])
        // ISO 8601 drops sub-second precision; keep the sample timestamp whole for an exact comparison.
        p.floors[0].surveys[0].samples[0].timestamp = Date(timeIntervalSince1970: 1_700_000_050)
        p.floors[0].surveys[0].samples[0].signal?.timestamp = Date(timeIntervalSince1970: 1_700_000_050)
        p.floors[0].surveys[0].samples[0].speed?.timestamp = Date(timeIntervalSince1970: 1_700_000_050)
        let back = try ProjectArchive.decode(try p.encoded())
        #expect(back == p)
    }

    @Test func rejectsNewerFormat() throws {
        var p = ProjectArchive(name: "Future")
        p.formatVersion = ProjectArchive.currentFormatVersion + 1
        #expect(throws: ProjectArchive.ImportError.newerFormat(p.formatVersion)) { try ProjectArchive.decode(try p.encoded()) }
    }

    @Test func comparisonShowsImprovement() throws {
        let plan = Fixtures.rectanglePlan()
        let before = [Fixtures.sample([1, 1], rssi: -60, download: 100), Fixtures.sample([9, 5], rssi: -85, download: 5)]
        let after = [Fixtures.sample([1, 1], rssi: -58, download: 110), Fixtures.sample([9, 5], rssi: -65, download: 80)]
        let c = SurveyComparison.compare(before: before, after: after, plan: plan, options: HeatmapOptions(maxDistance: 20))
        let rssi = try #require(c.deltas.first { $0.metric == .rssi })
        #expect(rssi.improved == true)
        #expect(SurveyComparison.Delta(metric: .noise, before: -94, after: -94).improved == nil)
        #expect(SurveyComparison.Delta(metric: .latency, before: 20, after: 30).improved == false)
        #expect(try #require(c.coverageAfter) > (c.coverageBefore ?? 1))
        #expect(c.difference != nil)
        #expect(!c.deltas.contains { $0.metric == .upload })
    }
}

@Suite struct UnitTests {
    @Test func lengths() {
        #expect(UnitSystem.metric.length(0.45) == "45 cm")
        #expect(UnitSystem.metric.length(3.21) == "3.2 m")
        #expect(UnitSystem.imperial.length(3.048) == "10'")
        #expect(UnitSystem.imperial.length(0.2) == "8\"")
        #expect(UnitSystem.imperial.length(1) == "3' 3\"")
    }

    @Test func areas() {
        #expect(UnitSystem.metric.area(12.34) == "12.3 m²")
        #expect(UnitSystem.imperial.area(10) == "108 ft²")
    }
}
