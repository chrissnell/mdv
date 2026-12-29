import XCTest
@testable import mdv_app

final class FileWatcherTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("a.md") }
    private var calls = 0

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write("one")
        calls = 0
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func write(_ s: String, atomically: Bool = false) throws { try s.write(to: file, atomically: atomically, encoding: .utf8) }
    private func pump(_ time: TimeInterval = 0.2) { RunLoop.main.run(until: Date() + time) }
    private func watcher() -> FileWatcher { FileWatcher(file) { [unowned self] in calls += 1 } }

    func testWritesAndReplacements() throws {
        let watcher = watcher()
        for (i, atomically) in [false, true, true, false].enumerated() {
            try write("version \(i)", atomically: atomically)
            pump()
            XCTAssertEqual(calls, i + 1)
        }
        _ = watcher
    }

    func testNoticesADeletedFileComingBack() throws {
        let watcher = watcher()
        try FileManager.default.removeItem(at: file)
        pump(1)
        XCTAssertEqual(calls, 0)
        try write("back")
        pump()
        XCTAssertGreaterThanOrEqual(calls, 1)
        calls = 0
        try write("and again")
        pump()
        XCTAssertEqual(calls, 1)
        _ = watcher
    }

    func testAConstantlyWrittenFileStillRefreshes() throws {
        let watcher = watcher()
        let handle = try FileHandle(forWritingTo: file)
        let end = Date() + 1
        while Date() < end { handle.write(Data("x".utf8)); pump(0.005) }
        XCTAssertGreaterThanOrEqual(calls, 2)
        _ = watcher
    }
}
