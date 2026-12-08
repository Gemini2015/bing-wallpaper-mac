import Foundation

// OWNER: core-fetch task. Replace the implementation below; keep the public
// initializer and protocol conformance stable so the rest of the app compiles.

/// Talks to Bing's image archive and downloads the image of the day.
public final class BingClient: ImageProviding {
    public init(session: URLSession = .shared, logger: Logging = NullLogger()) {
        self.session = session
        self.logger = logger
    }

    private let session: URLSession
    private let logger: Logging

    public func fetchLatestImage(market: String, resolution: ImageResolution) async throws -> BingImage {
        throw BingError.malformedPayload("BingClient is not implemented yet")
    }

    public func downloadImageData(for image: BingImage) async throws -> Data {
        throw BingError.transport("BingClient is not implemented yet")
    }
}
