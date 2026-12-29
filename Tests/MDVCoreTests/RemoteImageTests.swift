import AppKit
import Network
import XCTest
@testable import MDVCore

final class RemoteImageTests: XCTestCase {
    /// Serves one PNG at /ok.png, 404s otherwise, and counts requests.
    private final class Server {
        private(set) var requests: [String] = []
        private let listener: NWListener
        var port: UInt16 { listener.port!.rawValue }

        init(png: Data) throws {
            listener = try NWListener(using: .tcp, on: .any)
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .global())
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                    let path = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? ""
                    DispatchQueue.main.async { self?.requests.append(path) }
                    let found = path.hasPrefix("/ok.png")
                    let body = found ? png : Data()
                    let head = "HTTP/1.1 \(found ? "200 OK" : "404 Not Found")\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
            listener.start(queue: .global())
            XCTAssertEqual(ready.wait(timeout: .now() + 5), .success)
        }
        deinit { listener.cancel() }
    }

    private var server: Server!
    private var view: MarkdownView!
    private var window: NSWindow!

    override func setUpWithError() throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4,
                                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        server = try Server(png: try XCTUnwrap(rep.representation(using: .png, properties: [:])))
        view = MarkdownView(frame: NSRect(x: 0, y: 0, width: 700, height: 600))
        window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.layoutIfNeeded()
    }
    override func tearDown() { window.close(); view = nil; server = nil }

    /// Unique per call, as loaded images are cached for the whole process.
    private func url(_ path: String) -> String { "http://127.0.0.1:\(server.port)/\(path)?\(UUID().uuidString)" }
    private func pump(_ time: TimeInterval = 0.3) { RunLoop.main.run(until: Date() + time) }
    private var buttons: [ImageButton] { view.textView.subviews.compactMap { $0 as? ImageButton }.filter { !$0.isHidden } }
    private var images: [ImageAttachment] {
        var found: [ImageAttachment] = []
        let storage = view.textView.textStorage!
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            (value as? ImageAttachment).map { found.append($0) }
        }
        return found
    }

    func testRemoteImagesWaitForAClick() {
        let one = url("ok.png"), two = url("ok.png")
        view.load("a ![x](\(one)) b\n\n[![y](\(two))](https://x.dev)\n\n![again](\(one))", baseURL: nil)
        pump()
        XCTAssertEqual(server.requests, [])
        XCTAssertEqual(buttons.count, 3)
        XCTAssertTrue(buttons.allSatisfy { $0.frame.height == 40 && view.textView.bounds.contains($0.frame) })

        buttons.first { $0.attachment === images[0] }?.performClick(nil)
        pump()
        XCTAssertEqual(server.requests.count, 1, "both uses of the image share a request")
        XCTAssertEqual(images.map { $0.placeholder }, [nil, .blocked, nil])
        XCTAssertEqual(images[0].image?.size, NSSize(width: 80, height: 60))
        XCTAssertEqual(buttons.count, 1)
    }

    func testAutomaticLoading() {
        view.loadsRemoteImages = true
        view.load("![x](\(url("ok.png")))", baseURL: nil)
        pump()
        XCTAssertEqual(server.requests.count, 1)
        XCTAssertNil(images[0].placeholder)
        XCTAssertEqual(buttons.count, 0)
    }

    func testTurningOnAutomaticLoadingLoadsWhatIsOnScreen() {
        view.load("![x](\(url("ok.png")))", baseURL: nil)
        pump()
        view.loadsRemoteImages = true
        pump()
        XCTAssertNil(images[0].placeholder)
    }

    func testFailuresOfferARetryButDoNotRepeatOnEveryRender() {
        let missing = url("missing.png")
        view.loadsRemoteImages = true
        view.load("![x](\(missing))", baseURL: nil)
        pump()
        XCTAssertEqual(images[0].placeholder, .failed)
        view.load("![x](\(missing)) edited", baseURL: nil)
        pump()
        XCTAssertEqual(server.requests.count, 1)
        buttons.first?.performClick(nil)
        pump()
        XCTAssertEqual(server.requests.count, 2)
    }

    func testLocalImagesLoadWithoutAsking() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try XCTUnwrap(NSBitmapImageRep(data: NSImage(size: NSSize(width: 8, height: 8), flipped: false) { $0.fill(); return true }.tiffRepresentation!)?
            .representation(using: .png, properties: [:])).write(to: file)
        view.load("![x](\(file.lastPathComponent))", baseURL: file.deletingLastPathComponent().appendingPathComponent("a.md"))
        pump()
        XCTAssertNil(images[0].placeholder)
        XCTAssertEqual(images[0].image?.size, NSSize(width: 8, height: 8))
    }
}
