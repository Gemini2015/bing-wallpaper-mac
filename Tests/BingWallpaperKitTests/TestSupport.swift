import Foundation
import XCTest
@testable import BingWallpaperKit

// MARK: - Temporary directories

/// Isolated `AppPaths` rooted in a unique temporary directory. Both the support
/// directory *and* the LaunchAgents directory are redirected, so no test can
/// write into the real `~/Library`.
final class TestEnvironment {
    let root: URL
    let paths: AppPaths

    init(prefix: String = "bingwallpaper-tests") {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        self.root = root
        self.paths = AppPaths(
            supportDirectory: root.appendingPathComponent("support", isDirectory: true),
            launchAgentsDirectory: root.appendingPathComponent("LaunchAgents", isDirectory: true)
        )
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    func write(_ data: Data, to url: URL) throws -> URL {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
        return url
    }

    func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}

extension XCTestCase {
    /// Creates a disposable test environment that is always removed again,
    /// even when the test fails.
    func makeTestEnvironment(prefix: String = "bingwallpaper-tests") -> TestEnvironment {
        let environment = TestEnvironment(prefix: prefix)
        addTeardownBlock {
            environment.remove()
        }
        return environment
    }
}

// MARK: - Fixtures

enum TestData {
    /// A JPEG-looking payload large enough to pass `ImageDataValidator.isValidWallpaper`.
    static func jpegPayload(byteCount: Int = 40 * 1024) -> Data {
        var data = Data([0xFF, 0xD8, 0xFF, 0xE0])
        if byteCount > data.count {
            data.append(Data(repeating: 0x2A, count: byteCount - data.count))
        }
        return data
    }

    /// Has the JPEG magic bytes but is far too small to be a wallpaper.
    static var tinyJPEG: Data { Data([0xFF, 0xD8, 0xFF]) }

    static var notJPEG: Data { Data("this is not a jpeg".utf8) }
}

/// A representative image of the day.
func makeTestImage(
    dayKey: String = "20261208",
    copyright: String = "Test copyright (© Test)",
    title: String = "Test title",
    link: String? = "https://www.bing.com/search?q=test"
) -> BingImage {
    BingImage(
        url: URL(string: "https://www.bing.com/th?id=OHR.Test_EN-US123")!,
        fallbackURL: URL(string: "https://www.bing.com/th?id=OHR.Test_EN-US123_1920x1080.jpg"),
        urlBase: "/th?id=OHR.Test_EN-US123",
        copyright: copyright,
        copyrightLink: link.flatMap(URL.init(string:)),
        title: title,
        startDate: dayKey,
        endDate: "20261209"
    )
}

/// Builds a Bing `HPImageArchive` response body.
func makeArchiveJSON(
    url: String? = "/th?id=OHR.Test_EN-US123",
    urlbase: String? = "/th?id=OHR.Test_EN-US123",
    startdate: String? = "20261208",
    fullstartdate: String? = "202612081830",
    enddate: String? = "20261209",
    copyright: String? = "Test copyright (© Test)",
    copyrightlink: String? = "/search?q=test",
    title: String? = "Test title"
) -> Data {
    var entry: [String: Any] = [:]
    let values: [String: String?] = [
        "url": url,
        "urlbase": urlbase,
        "startdate": startdate,
        "fullstartdate": fullstartdate,
        "enddate": enddate,
        "copyright": copyright,
        "copyrightlink": copyrightlink,
        "title": title
    ]
    for (key, value) in values {
        if let value {
            entry[key] = value
        }
    }
    let payload: [String: Any] = ["images": [entry]]
    // JSONSerialization cannot fail for this dictionary.
    return try! JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
}

/// Reads an XML/binary property list as a dictionary.
func readPropertyList(at url: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: url)
    let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
    let dictionary = try XCTUnwrap(object as? [String: Any], "Expected a dictionary property list at \(url.path)")
    return dictionary
}

/// Recursively lists regular files below `directory` as relative paths.
func relativeFilePaths(in directory: URL) -> [String] {
    // NSTemporaryDirectory() lives under /var, while the file system enumeration
    // reports /private/var; resolve both sides so the prefix comparison works.
    let rootPath = directory.standardizedFileURL.resolvingSymlinksInPath().path
    guard let enumerator = FileManager.default.enumerator(
        at: directory,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
    ) else {
        return []
    }
    var paths: [String] = []
    for case let url as URL in enumerator {
        let isRegular = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
        guard isRegular else { continue }
        let resolvedPath = url.standardizedFileURL.resolvingSymlinksInPath().path
        let relative = resolvedPath.hasPrefix(rootPath + "/")
            ? String(resolvedPath.dropFirst(rootPath.count + 1))
            : url.lastPathComponent
        paths.append(relative)
    }
    return paths.sorted()
}

// MARK: - URLProtocol stub (no real network in the test suite)

/// Intercepts every request of a dedicated `URLSession` and answers it from an
/// in-memory stub. Unit tests therefore never touch the network.
final class StubURLProtocol: URLProtocol {
    struct Stub {
        var statusCode: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data()
        var error: Error?
        /// Set to return a response that is not an `HTTPURLResponse`.
        var urlResponse: URLResponse?

        static func json(_ data: Data, statusCode: Int = 200) -> Stub {
            Stub(statusCode: statusCode, headers: ["Content-Type": "application/json"], body: data)
        }

        static func jpeg(_ data: Data, statusCode: Int = 200) -> Stub {
            Stub(statusCode: statusCode, headers: ["Content-Type": "image/jpeg"], body: data)
        }

        static func failure(_ error: Error) -> Stub {
            Stub(error: error)
        }
    }

    typealias Handler = (URLRequest) throws -> Stub

    private static let stateLock = NSLock()
    private static var handler: Handler?
    private static var recorded: [URLRequest] = []

    static func reset() {
        stateLock.lock()
        defer { stateLock.unlock() }
        handler = nil
        recorded = []
    }

    static func install(_ handler: @escaping Handler) {
        stateLock.lock()
        defer { stateLock.unlock() }
        Self.handler = handler
        recorded = []
    }

    static func recordedRequests() -> [URLRequest] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return recorded
    }

    private static func takeHandler(for request: URLRequest) -> Handler? {
        stateLock.lock()
        defer { stateLock.unlock() }
        recorded.append(request)
        return handler
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = StubURLProtocol.takeHandler(for: request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }

        let stub: Stub
        do {
            stub = try handler(request)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }

        if let error = stub.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }

        let response: URLResponse
        if let urlResponse = stub.urlResponse {
            response = urlResponse
        } else {
            guard let url = request.url,
                  let httpResponse = HTTPURLResponse(
                      url: url,
                      statusCode: stub.statusCode,
                      httpVersion: "HTTP/1.1",
                      headerFields: stub.headers
                  ) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            response = httpResponse
        }

        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !stub.body.isEmpty {
            client?.urlProtocol(self, didLoad: stub.body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension XCTestCase {
    /// A `BingClient` whose session is backed by `StubURLProtocol` only.
    func makeStubbedClient(logger: Logging = NullLogger()) -> BingClient {
        StubURLProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 5
        let session = URLSession(configuration: configuration)
        addTeardownBlock {
            session.invalidateAndCancel()
            StubURLProtocol.reset()
        }
        return BingClient(session: session, logger: logger)
    }
}

// MARK: - Async test gate

/// Lets a test keep an async fake suspended until it explicitly opens the gate.
/// Used to reproduce the "Update Now clicked while another update is running"
/// race deterministically.
actor TestGate {
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let pending = continuations
        continuations.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }
}

// MARK: - Recording logger

/// Captures log lines so tests can assert that a failure was logged.
final class RecordingLogger: Logging, @unchecked Sendable {
    struct Entry: Equatable {
        let level: LogLevel
        let message: String
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    func log(_ level: LogLevel, _ message: String) {
        lock.lock()
        defer { lock.unlock() }
        entries.append(Entry(level: level, message: message))
    }

    var recorded: [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    func contains(_ level: LogLevel, _ fragment: String) -> Bool {
        recorded.contains { $0.level == level && $0.message.contains(fragment) }
    }
}

// MARK: - Fakes for the AppController update flow

final class FakeImageProvider: ImageProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _fetchCallCount = 0
    private var _downloadCallCount = 0
    private var _fetchedMarkets: [String] = []
    private var _requestedResolutions: [ImageResolution] = []
    private var _downloadedImages: [BingImage] = []

    var image = makeTestImage()
    var imageData = TestData.jpegPayload()
    var fetchError: Error?
    var downloadError: Error?
    /// Optional gate used by concurrency tests to keep a fetch in flight.
    var gate: TestGate?

    var fetchCallCount: Int { lock.read { _fetchCallCount } }
    var downloadCallCount: Int { lock.read { _downloadCallCount } }
    var fetchedMarkets: [String] { lock.read { _fetchedMarkets } }
    var requestedResolutions: [ImageResolution] { lock.read { _requestedResolutions } }
    var downloadedImages: [BingImage] { lock.read { _downloadedImages } }

    func fetchLatestImage(market: String, resolution: ImageResolution) async throws -> BingImage {
        recordFetch(market: market, resolution: resolution)
        await gate?.wait()
        if let fetchError { throw fetchError }
        return image
    }

    func downloadImageData(for image: BingImage) async throws -> Data {
        recordDownload(image)
        if let downloadError { throw downloadError }
        return imageData
    }

    private func recordFetch(market: String, resolution: ImageResolution) {
        lock.lock()
        _fetchCallCount += 1
        _fetchedMarkets.append(market)
        _requestedResolutions.append(resolution)
        lock.unlock()
    }

    private func recordDownload(_ image: BingImage) {
        lock.lock()
        _downloadCallCount += 1
        _downloadedImages.append(image)
        lock.unlock()
    }
}

final class FakeWallpaperApplier: WallpaperApplying, @unchecked Sendable {
    private let lock = NSLock()
    private var _appliedURLs: [URL] = []

    /// Paths reported as the current desktop picture.
    var currentPaths: [String] = []
    var result = WallpaperApplyResult(screenCount: 1, verified: true, appliedPaths: [])
    var error: Error?
    /// Errors for specific 1-based apply calls. Used by the AppController tests
    /// to make the "re-apply cached wallpaper" attempt fail while the later
    /// download-then-apply succeeds.
    var errorsByCall: [Int: Error] = [:]

    var appliedURLs: [URL] { lock.read { _appliedURLs } }

    func applyAllScreens(imageURL: URL) throws -> WallpaperApplyResult {
        let callIndex: Int = lock.read {
            _appliedURLs.append(imageURL)
            return _appliedURLs.count
        }
        if let callError = errorsByCall[callIndex] { throw callError }
        if let error { throw error }
        return result
    }

    func currentWallpaperPaths() -> [String] { currentPaths }
}

final class FakeLoginItem: LoginItemControlling, @unchecked Sendable {
    var isEnabled = false
    var error: Error?
    private(set) var calls: [Bool] = []

    func setEnabled(_ enabled: Bool) throws {
        calls.append(enabled)
        if let error { throw error }
        isEnabled = enabled
    }
}

final class FakeLockScreen: LockScreenSyncing, @unchecked Sendable {
    private let lock = NSLock()
    private var _syncCallCount = 0
    private var _lastImageData: Data?
    private var _lastImage: BingImage?

    var outcome: LockScreenSyncOutcome = .mirroredBySystem("Lock screen mirrors the desktop wallpaper.")
    /// Called (on the caller's executor) whenever a sync happens; used to
    /// synchronise async expectations in tests.
    var onSync: (() -> Void)?

    var syncCallCount: Int { lock.read { _syncCallCount } }
    var lastImageData: Data? { lock.read { _lastImageData } }
    var lastImage: BingImage? { lock.read { _lastImage } }

    func sync(imageData: Data, image: BingImage) async -> LockScreenSyncOutcome {
        recordSync(imageData: imageData, image: image)
        onSync?()
        return outcome
    }

    private func recordSync(imageData: Data, image: BingImage) {
        lock.lock()
        _syncCallCount += 1
        _lastImageData = imageData
        _lastImage = image
        lock.unlock()
    }
}

@MainActor
final class FakeNotifier: Notifying {
    struct Notice: Equatable {
        enum Kind: String {
            case success, failure, info
        }

        let kind: Kind
        let title: String
        let message: String
    }

    private(set) var notices: [Notice] = []

    func show(_ kind: NoticeKind, title: String, message: String) {
        let mapped: Notice.Kind
        switch kind {
        case .success: mapped = .success
        case .failure: mapped = .failure
        case .info: mapped = .info
        }
        notices.append(Notice(kind: mapped, title: title, message: message))
    }

    var failures: [Notice] { notices.filter { $0.kind == .failure } }
    var successes: [Notice] { notices.filter { $0.kind == .success } }
    var infos: [Notice] { notices.filter { $0.kind == .info } }
}

@MainActor
final class FakeMenu: MenuBarControlling {
    private(set) var states: [MenuState] = []

    func update(_ state: MenuState) {
        states.append(state)
    }

    var lastState: MenuState? { states.last }

    func debugMenuDescription() -> String {
        guard let lastState else { return "" }
        return MenuBuilder.describe(MenuBuilder.items(for: lastState))
    }
}

@MainActor
final class FakeSaver: WallpaperSaving {
    struct Call {
        let sourceURL: URL
        let suggestedName: String
    }

    private(set) var calls: [Call] = []
    /// Result handed back to the controller. The user-cancelled result is the
    /// default so tests never trigger NSWorkspace/Finder side effects.
    var result: Result<URL, Error> = .failure(CocoaError(.userCancelled))

    func saveWallpaper(
        from sourceURL: URL,
        suggestedName: String,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        calls.append(Call(sourceURL: sourceURL, suggestedName: suggestedName))
        completion(result)
    }
}

// MARK: - Async polling

@MainActor
extension XCTestCase {
    /// Polls `condition` from the main actor until it is true or the timeout
    /// expires. Keeps UI-flow tests free of fixed sleeps.
    func waitUntil(
        _ description: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @escaping () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("Timed out waiting for \(description)", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}

// MARK: - Lock helper

extension NSLock {
    func read<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
