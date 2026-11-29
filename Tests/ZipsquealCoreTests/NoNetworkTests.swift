import XCTest

/// The app must never send audio or anything else off the machine. This scans
/// every Swift source for networking APIs. `scripts/check-no-network.sh`
/// does the same for the built binaries' imported symbols.
final class NoNetworkTests: XCTestCase {
    static let forbidden = [
        "URLSession", "NSURLConnection", "URLRequest", "import Network", "NWConnection",
        "NWListener", "CFStream", "CFSocket", "getaddrinfo", "socket(", "http://", "https://",
        "import FoundationNetworking", "WebSocket",
    ]

    func testNoNetworkingAPIsInSources() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 3, "scan found no sources; the path is wrong and the test is vacuous")

        var hits: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (n, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                for word in Self.forbidden where line.contains(word) {
                    hits.append("\(file.lastPathComponent):\(n + 1): \(word)")
                }
            }
        }
        XCTAssertEqual(hits, [], "networking API in app sources")
    }

    func testScannerCatchesAPlantedCall() {
        let planted = "let t = URLSession.shared.dataTask(with: u)"
        XCTAssertTrue(Self.forbidden.contains { planted.contains($0) })
    }
}
