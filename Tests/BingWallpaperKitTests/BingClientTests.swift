import Foundation
import XCTest
@testable import BingWallpaperKit

/// Tests for `BingClient`. Every request is answered by `StubURLProtocol`, so
/// the suite never touches the network.
final class BingClientTests: XCTestCase {
    override func tearDown() {
        StubURLProtocol.reset()
        super.tearDown()
    }

    // MARK: - Archive request

    func testArchiveRequestUsesBingHTTPSAndPassesMarketThrough() async throws {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in .json(makeArchiveJSON()) }

        let image = try await client.fetchLatestImage(market: "zh-CN", resolution: .auto)
        XCTAssertEqual(image.dayKey, "20261208")

        let requests = StubURLProtocol.recordedRequests()
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "www.bing.com")
        XCTAssertEqual(url.path, "/HPImageArchive.aspx")

        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["format"], "js")
        XCTAssertEqual(query["idx"], "0")
        XCTAssertEqual(query["n"], "1")
        XCTAssertEqual(query["mkt"], "zh-CN")

        // The client identifies itself and asks for JSON.
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        let userAgent = try XCTUnwrap(request.value(forHTTPHeaderField: "User-Agent"))
        XCTAssertTrue(userAgent.hasPrefix("BingWallpaperMac/"), "unexpected User-Agent: \(userAgent)")
    }

    func testEmptyMarketFallsBackToEnglishUS() async throws {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in .json(makeArchiveJSON()) }

        _ = try await client.fetchLatestImage(market: "   ", resolution: .auto)
        let url = try XCTUnwrap(StubURLProtocol.recordedRequests().first?.url)
        XCTAssertEqual(queryValue("mkt", in: url), "en-US")
    }

    func testMarketIsTrimmedBeforeItIsSent() async throws {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in .json(makeArchiveJSON()) }

        _ = try await client.fetchLatestImage(market: "  en-GB ", resolution: .auto)
        let url = try XCTUnwrap(StubURLProtocol.recordedRequests().first?.url)
        XCTAssertEqual(queryValue("mkt", in: url), "en-GB")
    }

    // MARK: - Parsing and URL construction

    func testParsingMapsAllArchiveFields() async throws {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in
            .json(makeArchiveJSON(
                url: "/th?id=OHR.Parsed_EN-US1",
                urlbase: "/th?id=OHR.Parsed_EN-US1",
                startdate: "20261208",
                enddate: "20261209",
                copyright: "  Snow in Lapland (© Photographer)  ",
                copyrightlink: "/search?q=lapland",
                title: "  Dance of the Northern Lights  "
            ))
        }

        let image = try await client.fetchLatestImage(market: "en-US", resolution: .auto)
        XCTAssertEqual(image.startDate, "20261208")
        XCTAssertEqual(image.dayKey, "20261208")
        XCTAssertEqual(image.endDate, "20261209")
        XCTAssertEqual(image.copyright, "Snow in Lapland (© Photographer)")
        XCTAssertEqual(image.title, "Dance of the Northern Lights")
        XCTAssertEqual(image.urlBase, "/th?id=OHR.Parsed_EN-US1")
        XCTAssertEqual(image.copyrightLink?.absoluteString, "https://www.bing.com/search?q=lapland")
        // .auto prefers exactly the advertised URL ...
        XCTAssertEqual(image.url.absoluteString, "https://www.bing.com/th?id=OHR.Parsed_EN-US1")
        // ... and falls back to the constructed Full HD variant.
        XCTAssertEqual(
            image.fallbackURL?.absoluteString,
            "https://www.bing.com/th?id=OHR.Parsed_EN-US1_1920x1080.jpg"
        )
    }

    func testMissingOptionalFieldsBecomeEmptyValues() async throws {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in
            .json(makeArchiveJSON(
                url: "/th?id=OHR.Minimal",
                urlbase: "/th?id=OHR.Minimal",
                startdate: "20261208",
                fullstartdate: nil,
                enddate: nil,
                copyright: nil,
                copyrightlink: nil,
                title: nil
            ))
        }

        let image = try await client.fetchLatestImage(market: "en-US", resolution: .auto)
        XCTAssertEqual(image.copyright, "")
        XCTAssertEqual(image.title, "")
        XCTAssertNil(image.copyrightLink)
        XCTAssertNil(image.endDate)
    }

    func testUHDResolutionUsesUHDVariantWithAdvertisedFallback() async throws {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in .json(makeArchiveJSON()) }

        let image = try await client.fetchLatestImage(market: "en-US", resolution: .uhd)
        XCTAssertEqual(image.url.absoluteString, "https://www.bing.com/th?id=OHR.Test_EN-US123_UHD.jpg")
        XCTAssertEqual(image.fallbackURL?.absoluteString, "https://www.bing.com/th?id=OHR.Test_EN-US123")
    }

    func testFullHDResolutionUsesFullHDVariantWithAdvertisedFallback() async throws {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in .json(makeArchiveJSON()) }

        let image = try await client.fetchLatestImage(market: "en-US", resolution: .fullHD)
        XCTAssertEqual(image.url.absoluteString, "https://www.bing.com/th?id=OHR.Test_EN-US123_1920x1080.jpg")
        XCTAssertEqual(image.fallbackURL?.absoluteString, "https://www.bing.com/th?id=OHR.Test_EN-US123")
    }

    func testUrlBaseEndingInJPGExtensionIsNotDoubled() async throws {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in
            .json(makeArchiveJSON(url: "/th?id=OHR.Test.jpg", urlbase: "/th?id=OHR.Test.jpg"))
        }

        let image = try await client.fetchLatestImage(market: "en-US", resolution: .uhd)
        XCTAssertEqual(image.url.absoluteString, "https://www.bing.com/th?id=OHR.Test_UHD.jpg")
        XCTAssertFalse(image.url.absoluteString.contains(".jpg_UHD"))
    }

    func testMissingUrlBaseFallsBackToAdvertisedURL() async throws {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in
            .json(makeArchiveJSON(url: "/th?id=OHR.NoBase", urlbase: nil))
        }

        let image = try await client.fetchLatestImage(market: "en-US", resolution: .uhd)
        XCTAssertEqual(image.url.absoluteString, "https://www.bing.com/th?id=OHR.NoBase")
        XCTAssertNil(image.fallbackURL)
    }

    func testMissingURLAndUrlBaseIsMalformedPayload() async throws {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in
            .json(makeArchiveJSON(url: nil, urlbase: nil))
        }

        do {
            _ = try await client.fetchLatestImage(market: "en-US", resolution: .auto)
            XCTFail("expected a malformed payload error")
        } catch let error as BingError {
            guard case .malformedPayload(let reason) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertTrue(reason.contains("image URL"))
        }
    }

    func testDayKeyFallsBackToFullStartDateAndThenToday() {
        let logger = RecordingLogger()

        let withFullStart = BingClient.ArchiveEntry(
            startdate: nil,
            fullstartdate: "202612071830",
            enddate: nil,
            url: "/th?id=x",
            urlbase: "/th?id=x",
            copyright: nil,
            copyrightlink: nil,
            title: nil
        )
        XCTAssertEqual(BingClient.dayKey(from: withFullStart, logger: logger), "20261207")

        let withoutDates = BingClient.ArchiveEntry(
            startdate: "not-a-date",
            fullstartdate: nil,
            enddate: nil,
            url: "/th?id=x",
            urlbase: "/th?id=x",
            copyright: nil,
            copyrightlink: nil,
            title: nil
        )
        let key = BingClient.dayKey(from: withoutDates, logger: logger)
        XCTAssertEqual(key.count, 8)
        XCTAssertTrue(key.allSatisfy { $0.isNumber })
        XCTAssertTrue(logger.contains(.warn, "using today's date"))
    }

    // MARK: - URL helpers

    func testAbsoluteURLNormalisesReferences() {
        XCTAssertEqual(
            BingClient.absoluteURL(from: "https://example.com/a.jpg")?.absoluteString,
            "https://example.com/a.jpg"
        )
        XCTAssertEqual(
            BingClient.absoluteURL(from: "http://example.com/a.jpg")?.absoluteString,
            "https://example.com/a.jpg"
        )
        XCTAssertEqual(
            BingClient.absoluteURL(from: "//example.com/a.jpg")?.absoluteString,
            "https://example.com/a.jpg"
        )
        XCTAssertEqual(
            BingClient.absoluteURL(from: "/th?id=OHR.X")?.absoluteString,
            "https://www.bing.com/th?id=OHR.X"
        )
        XCTAssertEqual(
            BingClient.absoluteURL(from: "th?id=OHR.X")?.absoluteString,
            "https://www.bing.com/th?id=OHR.X"
        )
        XCTAssertNil(BingClient.absoluteURL(from: nil))
        XCTAssertNil(BingClient.absoluteURL(from: ""))
        XCTAssertNil(BingClient.absoluteURL(from: "   "))
    }

    func testVariantURLAppendsSuffixAndJPGExtensionExactlyOnce() {
        XCTAssertEqual(
            BingClient.variantURL(urlBase: "/th?id=OHR.X", suffix: "_UHD")?.absoluteString,
            "https://www.bing.com/th?id=OHR.X_UHD.jpg"
        )
        XCTAssertEqual(
            BingClient.variantURL(urlBase: "/th?id=OHR.X", suffix: "_1920x1080")?.absoluteString,
            "https://www.bing.com/th?id=OHR.X_1920x1080.jpg"
        )
        XCTAssertEqual(
            BingClient.variantURL(urlBase: "/th?id=OHR.X.jpg", suffix: "_UHD")?.absoluteString,
            "https://www.bing.com/th?id=OHR.X_UHD.jpg"
        )
        XCTAssertEqual(
            BingClient.variantURL(urlBase: "/th?id=OHR.X.JPG", suffix: "_UHD")?.absoluteString,
            "https://www.bing.com/th?id=OHR.X_UHD.jpg"
        )
        XCTAssertNil(BingClient.variantURL(urlBase: "", suffix: "_UHD"))
        XCTAssertNil(BingClient.variantURL(urlBase: "   ", suffix: "_UHD"))
    }

    // MARK: - Error mapping

    func testBadHTTPStatusMapsToBadStatus() async {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in .json(Data(), statusCode: 503) }

        do {
            _ = try await client.fetchLatestImage(market: "en-US", resolution: .auto)
            XCTFail("expected an error")
        } catch let error as BingError {
            XCTAssertEqual(error, .badStatus(503))
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
    }

    func testMalformedJSONMapsToMalformedPayload() async {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in .json(Data("this is not json".utf8)) }

        do {
            _ = try await client.fetchLatestImage(market: "en-US", resolution: .auto)
            XCTFail("expected an error")
        } catch let error as BingError {
            guard case .malformedPayload = error else {
                return XCTFail("unexpected error: \(error)")
            }
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
    }

    func testMissingImagesMapsToNoImages() async {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in .json(Data("{}".utf8)) }

        do {
            _ = try await client.fetchLatestImage(market: "en-US", resolution: .auto)
            XCTFail("expected an error")
        } catch let error as BingError {
            XCTAssertEqual(error, .noImages)
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
    }

    func testEmptyImagesArrayMapsToNoImages() async {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in .json(Data(#"{"images":[]}"#.utf8)) }

        do {
            _ = try await client.fetchLatestImage(market: "en-US", resolution: .auto)
            XCTFail("expected an error")
        } catch let error as BingError {
            XCTAssertEqual(error, .noImages)
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
    }

    func testTransportFailureMapsToTransportError() async {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in .failure(URLError(.notConnectedToInternet)) }

        do {
            _ = try await client.fetchLatestImage(market: "en-US", resolution: .auto)
            XCTFail("expected an error")
        } catch let error as BingError {
            guard case .transport(let message) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertFalse(message.isEmpty)
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
    }

    func testNonHTTPResponseMapsToTransportError() async {
        let client = makeStubbedClient()
        StubURLProtocol.install { request in
            var stub = StubURLProtocol.Stub(statusCode: 200)
            stub.urlResponse = URLResponse(
                url: request.url!,
                mimeType: nil,
                expectedContentLength: 0,
                textEncodingName: nil
            )
            return stub
        }

        do {
            _ = try await client.fetchLatestImage(market: "en-US", resolution: .auto)
            XCTFail("expected an error")
        } catch let error as BingError {
            XCTAssertEqual(error, .transport("Bing returned a non-HTTP response."))
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
    }

    // MARK: - Image download

    func testDownloadReturnsJPEGBytesAndSendsImageAcceptHeader() async throws {
        let client = makeStubbedClient()
        let data = TestData.jpegPayload(byteCount: 4096)
        StubURLProtocol.install { _ in .jpeg(data) }

        let downloaded = try await client.downloadImageData(for: makeTestImage())
        XCTAssertEqual(downloaded, data)

        let request = try XCTUnwrap(StubURLProtocol.recordedRequests().first)
        XCTAssertEqual(request.url, makeTestImage().url)
        let accept = try XCTUnwrap(request.value(forHTTPHeaderField: "Accept"))
        XCTAssertTrue(accept.hasPrefix("image/jpeg"), "unexpected Accept header: \(accept)")
    }

    func testContentTypeIsCheckedCaseInsensitively() async throws {
        let client = makeStubbedClient()
        let data = TestData.jpegPayload(byteCount: 4096)
        StubURLProtocol.install { _ in
            StubURLProtocol.Stub(statusCode: 200, headers: ["Content-Type": "IMAGE/JPEG"], body: data)
        }

        let downloaded = try await client.downloadImageData(for: makeTestImage())
        XCTAssertEqual(downloaded, data)
    }

    func testDownloadFallsBackToTheFallbackURL() async throws {
        let client = makeStubbedClient()
        let image = makeTestImage()
        let fallbackURL = try XCTUnwrap(image.fallbackURL)
        let data = TestData.jpegPayload(byteCount: 4096)
        StubURLProtocol.install { request in
            if request.url == image.url {
                return .json(Data(), statusCode: 404)
            }
            return .jpeg(data)
        }

        let downloaded = try await client.downloadImageData(for: image)
        XCTAssertEqual(downloaded, data)
        XCTAssertEqual(
            StubURLProtocol.recordedRequests().compactMap(\.url),
            [image.url, fallbackURL]
        )
    }

    func testDownloadThrowsLastErrorWhenEveryCandidateFails() async {
        let client = makeStubbedClient()
        let image = makeTestImage()
        StubURLProtocol.install { _ in .json(Data(), statusCode: 404) }

        do {
            _ = try await client.downloadImageData(for: image)
            XCTFail("expected an error")
        } catch let error as BingError {
            XCTAssertEqual(error, .badStatus(404))
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
        XCTAssertEqual(StubURLProtocol.recordedRequests().count, 2)
    }

    func testUnexpectedContentTypeIsRejected() async {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in
            StubURLProtocol.Stub(statusCode: 200, headers: ["Content-Type": "text/html"], body: TestData.jpegPayload(byteCount: 4096))
        }

        do {
            _ = try await client.downloadImageData(for: makeTestImage())
            XCTFail("expected an error")
        } catch let error as BingError {
            XCTAssertEqual(error, .unexpectedContentType("text/html"))
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
    }

    func testEmptyImageDataIsRejected() async {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in
            StubURLProtocol.Stub(statusCode: 200, headers: ["Content-Type": "image/jpeg"], body: Data())
        }

        do {
            _ = try await client.downloadImageData(for: makeTestImage())
            XCTFail("expected an error")
        } catch let error as BingError {
            XCTAssertEqual(error, .emptyImageData)
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
    }

    func testNonJPEGBodyIsRejected() async {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in
            StubURLProtocol.Stub(statusCode: 200, headers: ["Content-Type": "image/jpeg"], body: TestData.notJPEG)
        }

        do {
            _ = try await client.downloadImageData(for: makeTestImage())
            XCTFail("expected an error")
        } catch let error as BingError {
            guard case .unsupportedImage = error else {
                return XCTFail("unexpected error: \(error)")
            }
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
    }

    func testCancelledRequestSurfacesAsCancellationError() async {
        let client = makeStubbedClient()
        StubURLProtocol.install { _ in .failure(URLError(.cancelled)) }

        do {
            _ = try await client.downloadImageData(for: makeTestImage())
            XCTFail("expected a cancellation")
        } catch is CancellationError {
            // expected: a cancelled update must not look like a network failure
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
    }

    // MARK: - Helpers

    private func queryValue(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == name }?
            .value
    }
}
