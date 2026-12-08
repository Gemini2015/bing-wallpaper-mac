import AppKit
import Foundation

/// Non-GUI end-to-end check of the wallpaper pipeline. Prints one JSON object
/// to stdout so shell scripts can assert on it, and returns a process exit code.
public enum SelfTest {
    public static func runBlocking(options: SelfTestOptions, paths: AppPaths, logger: Logging) -> Int32 {
        let semaphore = DispatchSemaphore(value: 0)
        var exitCode: Int32 = 2
        Task.detached {
            exitCode = await run(options: options, paths: paths, logger: logger)
            semaphore.signal()
        }
        semaphore.wait()
        return exitCode
    }

    public static func run(options: SelfTestOptions, paths: AppPaths, logger: Logging) async -> Int32 {
        var payload: [String: Any] = [:]
        // Command line flags win; otherwise use the persisted settings so a
        // configured market/resolution is honoured by the smoke test too.
        let settings = SettingsStore(paths: paths).settings
        let market = BingMarket.resolve(options.market ?? settings.market)
        let resolution = ImageResolution.resolve(options.resolution ?? settings.resolution, screenPixelWidth: widestScreenPixelWidth())

        do {
            try paths.prepareDirectories()
            let provider = BingClient(logger: logger)
            let store = ImageStore(paths: paths)
            logger.info("Self-test: fetching image (market: \(market), resolution: \(resolution.rawValue))")

            let image: BingImage
            do {
                image = try await provider.fetchLatestImage(market: market, resolution: resolution)
            } catch {
                return fail(stage: "fetch", error: error, payload: &payload)
            }
            payload["dayKey"] = image.dayKey
            payload["title"] = image.title
            payload["copyright"] = image.copyright
            payload["copyrightLink"] = image.copyrightLink?.absoluteString ?? ""
            payload["market"] = market
            payload["resolution"] = resolution.rawValue

            let data: Data
            do {
                data = try await provider.downloadImageData(for: image)
            } catch {
                return fail(stage: "download", error: error, payload: &payload)
            }
            payload["bytes"] = data.count
            guard ImageDataValidator.looksLikeJPEG(data), data.count >= ImageDataValidator.minimumReasonableSize else {
                return fail(
                    stage: "validate",
                    message: "downloaded data is not a usable JPEG (\(data.count) bytes)",
                    payload: &payload
                )
            }

            let fileURL: URL
            do {
                fileURL = try store.saveImageData(data, for: image)
                store.pruneSavedImages(keeping: fileURL, maximumCount: AppInfo.wallpaperCacheLimit)
            } catch {
                return fail(stage: "store", error: error, payload: &payload)
            }
            payload["file"] = fileURL.path

            if options.applyWallpaper {
                do {
                    let result = try WallpaperService().applyAllScreens(imageURL: fileURL)
                    payload["screens"] = result.screenCount
                    payload["verified"] = result.verified
                    payload["appliedPaths"] = result.appliedPaths
                } catch {
                    return fail(stage: "apply", error: error, payload: &payload)
                }
            }

            payload["ok"] = true
            printJSON(payload)
            logger.info("Self-test succeeded: \(fileURL.path)")
            return 0
        } catch {
            return fail(stage: "setup", error: error, payload: &payload)
        }
    }

    // MARK: - Helpers

    private static func widestScreenPixelWidth() -> Int {
        let widths = NSScreen.screens.map { Int(($0.frame.width * $0.backingScaleFactor).rounded()) }
        return widths.max() ?? 1920
    }

    private static func fail(stage: String, error: Error, payload: inout [String: Any]) -> Int32 {
        fail(stage: stage, message: error.localizedDescription, payload: &payload)
    }

    private static func fail(stage: String, message: String, payload: inout [String: Any]) -> Int32 {
        payload["ok"] = false
        payload["stage"] = stage
        payload["error"] = message
        printJSON(payload)
        FileHandle.standardError.write(Data("[self-test] \(stage): \(message)\n".utf8))
        switch stage {
        case "fetch": return 2
        case "download", "validate": return 3
        case "store": return 4
        case "apply": return 5
        default: return 2
        }
    }

    private static func printJSON(_ payload: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let line = String(data: data, encoding: .utf8) {
            print(line)
        } else {
            print("{\"ok\":false,\"error\":\"could not encode self-test result\"}")
        }
    }
}
