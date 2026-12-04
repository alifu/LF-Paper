//
//  LargeJSONPerformanceTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// Times the large-file viewer on generated files of two sizes. Each operation should scale
/// linearly with the file (index, search) or not at all (a page of children, a path lookup), and
/// the index should stay a small fraction of the file. Budgets are generous: tests run a Debug build.
/// For a real 1 GB check, run `scripts/make-large-json.sh` and open the file in the app.
@Suite(.serialized)
struct LargeJSONPerformanceTests {
    private static let smallRecords = 20_000
    private static let largeRecords = 80_000

    /// About 280 bytes per record, like an API export: 80,000 records ≈ 22 MB.
    private static func fixture(records: Int) -> Data {
        var text = "["
        text.reserveCapacity(records * 290)
        for index in 0..<records {
            if index > 0 { text += "," }
            text += #"{"id":\#(index),"name":"User \#(index)","email":"user\#(index)@example.com","active":\#(index % 3 == 0),"#
            text += #""score":\#(Double(index) * 1.5),"tags":["alpha","beta","gamma"],"#
            text += #""address":{"street":"\#(index) Main Street","city":"Springfield","zip":"\#(10_000 + index % 90_000)"},"#
            text += #""notes":"Lorem ipsum dolor sit amet, consectetur adipiscing elit."}"#
        }
        return Data((text + "]").utf8)
    }

    private static func document(records: Int) throws -> (LargeJSONDocument, Duration) {
        let file = MappedFile(url: URL(filePath: "/perf.json"), data: fixture(records: records))
        let clock = ContinuousClock()
        var index: LargeJSONIndex?
        let duration = try clock.measure {
            index = try file.withBytes { bytes throws(LargeJSONError) in try JSONStructuralIndexer.index(bytes) }
        }
        return (LargeJSONDocument(file: file, index: try #require(index)), duration)
    }

    private static func report(_ name: String, _ duration: Duration, budget: Duration) {
        let line = "\(name): \(duration.formatted(.units(allowed: [.seconds, .milliseconds], fractionalPart: .show(length: 0)))) (budget \(budget))"
        Attachment.record(line, named: "\(name).txt")
        #expect(duration < budget, "\(line)")
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    @Test func indexingIsLinearAndTheIndexIsSmall() throws {
        let (small, smallTime) = try Self.document(records: Self.smallRecords)
        let (large, largeTime) = try Self.document(records: Self.largeRecords)

        Self.report("large-json-index-\(large.file.count >> 20)MB", largeTime, budget: .seconds(60))
        // Four times the data should take about four times as long; allow plenty of noise.
        let ratio = Self.seconds(largeTime) / max(Self.seconds(smallTime), 0.001)
        Attachment.record("index time ratio for 4× the data: \(ratio)", named: "large-json-index-ratio.txt")
        #expect(ratio < 8, "indexing should be linear, not quadratic")

        // Three containers per record (the record, its tags and its address), plus the root: 32 bytes each.
        #expect(large.index.containers.count == Self.largeRecords * 3 + 1)
        let indexBytes = large.index.containers.count * MemoryLayout<ContainerEntry>.stride
        #expect(MemoryLayout<ContainerEntry>.stride == 32)
        #expect(Double(indexBytes) / Double(large.file.count) < 0.4, "the index should be a fraction of the file")
        #expect(small.index.stats.objects == Self.smallRecords * 2)
    }

    @Test func pagesAndPathsDoNotDependOnTheFileSize() throws {
        let (large, _) = try Self.document(records: Self.largeRecords)
        let clock = ContinuousClock()

        let pageTime = clock.measure { _ = large.children(of: large.root, in: 70_000..<70_100) }
        let path = JSONPath(components: [.index(79_999), .key("address"), .key("city")])
        var found: LargeJSONNode?
        let pathTime = clock.measure { found = large.node(at: path) }

        #expect(found?.summary == #""Springfield""#)
        Self.report("large-json-page-of-100", pageTime, budget: .milliseconds(500))
        Self.report("large-json-path-lookup", pathTime, budget: .milliseconds(500))
    }

    @Test func searchScansTheWholeFileOnce() throws {
        let (large, _) = try Self.document(records: Self.largeRecords)
        let clock = ContinuousClock()
        var hits: LargeJSONSearchHits?

        let duration = try clock.measure {
            hits = try large.file.withBytes { bytes throws(LargeJSONError) in
                try LargeJSONSearch.find("user79999@", isCaseSensitive: false, in: bytes)
            }
        }

        #expect(hits?.total == 1)
        Self.report("large-json-search", duration, budget: .seconds(30))
        let nodes = try LargeJSONSearch.nodes(holding: #require(hits), in: large)
        #expect(nodes.map(\.path.description) == ["$[79999].email"])
    }
}
