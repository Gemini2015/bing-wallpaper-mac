import Foundation

// OWNER: core-fetch task.

/// Talks to Bing's image archive and downloads the image of the day.
///
/// The archive endpoint (`HPImageArchive.aspx`) tells us which image Bing
/// published today, but it only advertises the 1920x1080 variant. The actual
/// wallpaper is served from `/th?id=<id><suffix>.jpg`, where the suffix selects
/// the resolution (`_UHD` for 3840x2160, `_1920x1080` for Full HD). The URL
/// advertised by the archive is kept as a fallback so that a resolution that is
/// not published for today's image (or a transient failure of the constructed
/// URL) still yields a wallpaper.
///
/// All URLs use HTTPS; the market is always the one passed in by the caller
/// (already resolved from the user's locale or settings).
public final class BingClient: ImageProviding {
    // MARK: - Constants

    /// Host that serves both the archive and the images.
    public static let baseURLString = "https://www.bing.com"
    /// Path of the "image of the day" JSON endpoint.
    public static let archivePath = "/HPImageArchive.aspx"
    /// Descriptive User-Agent; Bing serves the archive to plain clients but a
    /// real product string is polite and avoids "generic library" blocking.
    public static let userAgent =
        "BingWallpaperMac/\(AppInfo.version) (macOS; +https://github.com/kompiuter/bing-wallpaper)"
    /// Upper bound for a single request (metadata or image bytes).
    public static let requestTimeout: TimeInterval = 30
    /// Upper bound for a complete resource, including a slow image body.
    public static let resourceTimeout: TimeInterval = 30

    // MARK: - Init

    /// - Parameters:
    ///   - session: URLSession to use. Defaults to a dedicated session with
    ///     30 second request and resource timeouts.
    ///   - logger: Destination for diagnostic messages.
    public init(session: URLSession = BingClient.makeSession(), logger: Logging = NullLogger()) {
        self.session = session
        self.logger = logger
    }

    private let session: URLSession
    private let logger: Logging

    // MARK: - ImageProviding

    public func fetchLatestImage(market: String, resolution: ImageResolution) async throws -> BingImage {
        let resolvedMarket = market.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveMarket: String
        if resolvedMarket.isEmpty {
            effectiveMarket = BingMarket.fallback
            logger.warn("No Bing market was provided; using \(BingMarket.fallback)")
        } else {
            effectiveMarket = resolvedMarket
        }

        let archiveURL = try archiveRequestURL(market: effectiveMarket)
        logger.info("Fetching Bing's image of the day (market: \(effectiveMarket), resolution: \(resolution.rawValue))")
        logger.debug("GET \(archiveURL.absoluteString)")

        let body: Data
        do {
            (body, _) = try await performRequest(url: archiveURL, accept: "application/json")
        } catch {
            logger.error("Could not reach Bing's image archive", error: error)
            throw error
        }

        let entry = try parseArchiveEntry(from: body)
        return try makeImage(from: entry, resolution: resolution, market: effectiveMarket)
    }

    public func downloadImageData(for image: BingImage) async throws -> Data {
        var candidates: [URL] = [image.url]
        if let fallbackURL = image.fallbackURL, fallbackURL != image.url {
            candidates.append(fallbackURL)
        }

        var lastError: Error?
        for (index, candidate) in candidates.enumerated() {
            let attempt = index + 1
            do {
                let data = try await downloadImage(at: candidate)
                logger.info("Downloaded \(data.count) bytes from Bing (\(attempt)/\(candidates.count))")
                return data
            } catch {
                if Self.isCancellation(error) {
                    throw CancellationError()
                }
                lastError = error
                if attempt < candidates.count {
                    logger.warn(
                        "Download failed for \(candidate.absoluteString) (\(error.localizedDescription)); trying the fallback URL"
                    )
                } else {
                    logger.error("Could not download the Bing image", error: error)
                }
            }
        }
        throw lastError ?? BingError.transport("Bing image download failed.")
    }

    // MARK: - Session

    /// Dedicated session with the timeouts this client promises. It is
    /// `public` because it is the default argument of the initializer.
    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        return URLSession(configuration: configuration)
    }

    // MARK: - Requests

    private func archiveRequestURL(market: String) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.bing.com"
        components.path = BingClient.archivePath
        components.queryItems = [
            URLQueryItem(name: "format", value: "js"),
            URLQueryItem(name: "idx", value: "0"),
            URLQueryItem(name: "n", value: "1"),
            URLQueryItem(name: "mkt", value: market)
        ]
        guard let url = components.url else {
            throw BingError.invalidURL("https://www.bing.com\(BingClient.archivePath)?mkt=\(market)")
        }
        return url
    }

    private func downloadImage(at url: URL) async throws -> Data {
        logger.debug("GET \(url.absoluteString)")
        let (data, response) = try await performRequest(url: url, accept: "image/jpeg, image/*;q=0.9")

        let contentType = (response.value(forHTTPHeaderField: "Content-Type") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard contentType.hasPrefix("image/") else {
            throw BingError.unexpectedContentType(contentType.isEmpty ? "(none)" : contentType)
        }
        guard !data.isEmpty else {
            throw BingError.emptyImageData
        }
        guard ImageDataValidator.looksLikeJPEG(data) else {
            throw BingError.unsupportedImage("downloaded data is not a JPEG (\(data.count) bytes)")
        }
        return data
    }

    /// Performs a GET request and returns the body of a HTTP 200 response.
    private func performRequest(url: URL, accept: String?) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: BingClient.requestTimeout
        )
        request.httpMethod = "GET"
        request.setValue(BingClient.userAgent, forHTTPHeaderField: "User-Agent")
        if let accept {
            request.setValue(accept, forHTTPHeaderField: "Accept")
        }

        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw BingError.transport("Bing returned a non-HTTP response.")
            }
            guard httpResponse.statusCode == 200 else {
                throw BingError.badStatus(httpResponse.statusCode)
            }
            return (data, httpResponse)
        } catch let error as BingError {
            throw error
        } catch {
            if Self.isCancellation(error) {
                throw CancellationError()
            }
            throw BingError.transport(Self.describe(error))
        }
    }

    // MARK: - JSON parsing

    private func parseArchiveEntry(from data: Data) throws -> ArchiveEntry {
        let response: ArchiveResponse
        do {
            response = try JSONDecoder().decode(ArchiveResponse.self, from: data)
        } catch {
            logger.error("Bing's archive response could not be decoded")
            throw BingError.malformedPayload(error.localizedDescription)
        }
        guard let entry = response.images?.first else {
            throw BingError.noImages
        }
        return entry
    }

    private func makeImage(from entry: ArchiveEntry, resolution: ImageResolution, market: String) throws -> BingImage {
        let advertisedURL = Self.absoluteURL(from: entry.url)
        let urlBase = (entry.urlbase ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let fullHDVariant = Self.variantURL(urlBase: urlBase, suffix: ImageResolution.fullHD.urlSuffix ?? "")
        let uhdVariant = Self.variantURL(urlBase: urlBase, suffix: ImageResolution.uhd.urlSuffix ?? "")

        let primaryURL: URL
        let fallbackCandidate: URL?
        switch resolution {
        case .auto:
            // Prefer exactly the URL Bing advertised; the constructed Full HD
            // variant is the safe retry when the archive URL is broken.
            if let advertisedURL {
                primaryURL = advertisedURL
                fallbackCandidate = fullHDVariant ?? uhdVariant
            } else if let fullHDVariant {
                primaryURL = fullHDVariant
                fallbackCandidate = uhdVariant
            } else if let uhdVariant {
                primaryURL = uhdVariant
                fallbackCandidate = nil
            } else {
                throw BingError.malformedPayload("Bing's response did not include an image URL.")
            }
        case .uhd, .fullHD:
            let requestedVariant = resolution == .uhd ? uhdVariant : fullHDVariant
            if let requestedVariant {
                primaryURL = requestedVariant
                fallbackCandidate = advertisedURL
            } else if let advertisedURL {
                // The archive did not expose a `urlbase`; download what Bing
                // advertised instead of failing the whole update.
                logger.warn("Bing did not expose a urlbase for \(market); using the advertised image URL")
                primaryURL = advertisedURL
                fallbackCandidate = nil
            } else {
                throw BingError.malformedPayload("Bing's response did not include an image URL.")
            }
        }

        let fallbackURL = fallbackCandidate.flatMap { $0 == primaryURL ? nil : $0 }
        let startDate = Self.dayKey(from: entry, logger: logger)
        let endDate = Self.nonEmpty(entry.enddate)
        let title = Self.nonEmpty(entry.title) ?? ""
        let copyright = Self.nonEmpty(entry.copyright) ?? ""
        let copyrightLink = Self.absoluteURL(from: entry.copyrightlink)

        logger.info("Bing's image of the day is \(startDate) ('\(title)', market: \(market))")
        logger.debug("Primary image URL: \(primaryURL.absoluteString)")
        if let fallbackURL {
            logger.debug("Fallback image URL: \(fallbackURL.absoluteString)")
        }

        return BingImage(
            url: primaryURL,
            fallbackURL: fallbackURL,
            urlBase: urlBase,
            copyright: copyright,
            copyrightLink: copyrightLink,
            title: title,
            startDate: startDate,
            endDate: endDate
        )
    }

    // MARK: - URL helpers

    /// Turn a Bing reference (`/th?id=...`, a full https URL, or a protocol
    /// relative URL) into an absolute HTTPS URL. Plain HTTP is upgraded.
    static func absoluteURL(from reference: String?) -> URL? {
        guard let reference else { return nil }
        let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lowercased = trimmed.lowercased()
        if lowercased.hasPrefix("https://") {
            return URL(string: trimmed)
        }
        if lowercased.hasPrefix("http://") {
            return URL(string: "https://" + trimmed.dropFirst("http://".count))
        }
        if trimmed.hasPrefix("//") {
            return URL(string: "https:" + trimmed)
        }
        let path = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        return URL(string: BingClient.baseURLString + path)
    }

    /// Build `https://www.bing.com` + `urlBase` + `suffix` + `.jpg`.
    ///
    /// Verified against Bing: without the `.jpg` extension `/th?id=...` replies
    /// with HTTP 404 (an error JPEG), with it the UHD variant is a 3840x2160
    /// JPEG. The extension is added only once, so a urlbase that already ends
    /// in `.jpg` does not produce `....jpg_UHD.jpg`.
    static func variantURL(urlBase: String, suffix: String) -> URL? {
        guard !urlBase.isEmpty else { return nil }
        var base = urlBase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return nil }
        if base.lowercased().hasSuffix(".jpg") {
            base.removeLast(4)
        }
        return absoluteURL(from: base + suffix + ".jpg")
    }

    // MARK: - Value helpers

    static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// `startdate` identifies the image of the day. It is also used as the file
    /// name, so fall back to `fullstartdate` and finally to today's date and
    /// only accept an eight digit key.
    static func dayKey(from entry: ArchiveEntry, logger: Logging) -> String {
        if let startDate = nonEmpty(entry.startdate), isDayKey(startDate) {
            return startDate
        }
        if let fullStartDate = nonEmpty(entry.fullstartdate) {
            let candidate = String(fullStartDate.prefix(8))
            if isDayKey(candidate) {
                logger.warn("Bing's response had no usable startdate; using fullstartdate \(candidate)")
                return candidate
            }
        }
        let todaysKey = currentDayKey()
        logger.warn("Bing's response had no usable date; using today's date \(todaysKey)")
        return todaysKey
    }

    private static func isDayKey(_ value: String) -> Bool {
        value.count >= 6 && value.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func currentDayKey() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: Date())
    }

    // MARK: - Error helpers

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    private static func describe(_ error: Error) -> String {
        if let urlError = error as? URLError {
            return "\(urlError.localizedDescription) (code \(urlError.code.rawValue))"
        }
        return error.localizedDescription
    }

    // MARK: - Archive payload

    /// The subset of Bing's archive response that the app needs.
    struct ArchiveResponse: Decodable {
        let images: [ArchiveEntry]?
    }

    struct ArchiveEntry: Decodable {
        let startdate: String?
        let fullstartdate: String?
        let enddate: String?
        let url: String?
        let urlbase: String?
        let copyright: String?
        let copyrightlink: String?
        let title: String?
    }
}
