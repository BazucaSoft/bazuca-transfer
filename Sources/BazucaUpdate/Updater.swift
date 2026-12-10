// Updater.swift · Bazuca Soft
// Updates an app from its latest GitHub release: checks, downloads the zip, checks it, swaps the
// bundle in place and relaunches. Shared by the Bazuca apps; each one only says where it lives.
import AppKit
import Observation

@MainActor
@Observable
public final class Updater {
    public struct Release: Equatable, Sendable {
        public let version: String
        public let notesURL: URL
        let zipURL: URL
        let zipSize: Int64
    }

    public enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case downloading(Release, fraction: Double)
        case installing(Release)
        case failed(String)
    }

    /// "owner/repo" on GitHub and the zip attached to each release.
    public let repository: String
    public let assetName: String
    public private(set) var state = State.idle
    /// Hides the card until something new happens (Later, or after "up to date").
    public var dismissed = false

    public var checksAutomatically: Bool {
        get { UserDefaults.standard.object(forKey: "updatesCheckAutomatically") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "updatesCheckAutomatically") }
    }

    public private(set) var lastCheck: Date? {
        get { UserDefaults.standard.object(forKey: "updatesLastCheck") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "updatesLastCheck") }
    }

    public var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// "Version 1.3", or what a build without an Info.plist (swift run) is.
    public var currentVersionText: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] == nil ? "Development build" : "Version \(currentVersion)"
    }

    /// Debug builds can point at another releases/latest JSON (a file:// URL works).
    private let feedOverride = ProcessInfo.processInfo.environment["BZ_UPDATE_FEED"].flatMap(URL.init(string:))

    public init(repository: String, assetName: String) {
        self.repository = repository
        self.assetName = assetName
    }

    // MARK: Checking

    /// At launch: once a day at most, and only shows something when there is a new version.
    public func checkInBackground() {
        guard checksAutomatically, Bundle.main.bundleURL.pathExtension == "app" || feedOverride != nil else { return }
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 24 * 3600 { return }
        Task { await check(userInitiated: false) }
    }

    public func check(userInitiated: Bool) async {
        switch state {
        case .checking, .downloading, .installing: return
        default: break
        }
        state = .checking
        dismissed = !userInitiated
        do {
            let release = try await fetchLatest()
            lastCheck = Date()
            if Self.isVersion(release.version, newerThan: currentVersion) {
                state = .available(release)
                dismissed = false
            } else {
                state = .upToDate
            }
        } catch {
            state = userInitiated ? .failed("Couldn’t check for updates: \(error.localizedDescription)") : .idle
        }
    }

    private func fetchLatest() async throws -> Release {
        let feed = feedOverride ?? URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
        var request = URLRequest(url: feed, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw UpdateError("GitHub answered \(http.statusCode).")
        }
        return try Self.parseRelease(data, assetName: assetName)
    }

    /// Reads GitHub's releases/latest answer: tag "v1.3" → "1.3", and the zip asset.
    nonisolated static func parseRelease(_ data: Data, assetName: String) throws -> Release {
        struct Payload: Decodable {
            struct Asset: Decodable {
                let name: String
                let size: Int64
                let browser_download_url: URL
            }
            let tag_name: String
            let html_url: URL
            let assets: [Asset]
        }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard let asset = payload.assets.first(where: { $0.name == assetName }) else {
            throw UpdateError("The latest release has no \(assetName).")
        }
        let version = payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name
        return Release(version: version, notesURL: payload.html_url, zipURL: asset.browser_download_url, zipSize: asset.size)
    }

    /// "1.10" is newer than "1.9"; missing parts count as 0 ("1.3" == "1.3.0").
    nonisolated static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: Installing

    /// Why the app can't replace itself where it is, if it can't.
    public var installProblem: String? {
        let bundle = Bundle.main.bundleURL
        if bundle.path.contains("/AppTranslocation/") {
            return "Move \(appName) to the Applications folder first, then update."
        }
        if !FileManager.default.isWritableFile(atPath: bundle.deletingLastPathComponent().path) {
            return "\(appName) can’t write to \(bundle.deletingLastPathComponent().path)."
        }
        return nil
    }

    private var appName: String {
        Bundle.main.infoDictionary?["CFBundleName"] as? String ?? Bundle.main.bundleURL.deletingPathExtension().lastPathComponent
    }

    /// Downloads, checks and swaps in the new version, then relaunches. The app should have
    /// asked about running work first: this quits it.
    public func install(_ release: Release) async {
        if let problem = installProblem {
            state = .failed(problem)
            return
        }
        let current = Bundle.main.bundleURL
        do {
            // A folder on the same volume as the app, so the swap is a rename.
            let staging = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                      appropriateFor: current, create: true)
            defer { try? FileManager.default.removeItem(at: staging) }

            state = .downloading(release, fraction: 0)
            let zip = staging.appendingPathComponent(assetName)
            try await download(release.zipURL, to: zip) { [weak self] fraction in
                self?.state = .downloading(release, fraction: fraction)
            }
            state = .installing(release)
            let size = (try? FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? Int64) ?? -1
            guard size == release.zipSize else { throw UpdateError("The download was incomplete.") }

            let unpacked = staging.appendingPathComponent("unpacked", isDirectory: true)
            try await Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
            let candidates = try FileManager.default.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
            guard let app = candidates.first(where: { $0.pathExtension == "app" }), let bundle = Bundle(url: app) else {
                throw UpdateError("The download doesn’t contain the app.")
            }
            try check(bundle, isVersion: release.version)
            try await Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])

            // Swap the bundles; the running copy keeps working from the old files until it quits.
            _ = try FileManager.default.replaceItemAt(current, withItemAt: app)
            relaunch(current)
        } catch {
            state = .failed("The update didn’t install: \(error.localizedDescription)")
        }
    }

    private func check(_ bundle: Bundle, isVersion version: String) throws {
        guard bundle.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw UpdateError("The download is a different app.")
        }
        guard bundle.infoDictionary?["CFBundleShortVersionString"] as? String == version else {
            throw UpdateError("The download isn’t version \(version).")
        }
    }

    private func download(_ url: URL, to destination: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var observation: NSKeyValueObservation?
            let task = URLSession.shared.downloadTask(with: url) { location, response, error in
                observation?.invalidate()
                if let error { return continuation.resume(throwing: error) }
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    return continuation.resume(throwing: UpdateError("The download failed (\(http.statusCode))."))
                }
                guard let location else { return continuation.resume(throwing: UpdateError("The download failed.")) }
                do {
                    try FileManager.default.moveItem(at: location, to: destination)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            observation = task.progress.observe(\.fractionCompleted) { value, _ in
                let fraction = value.fractionCompleted
                Task { @MainActor in progress(fraction) }
            }
            task.resume()
        }
    }

    /// Opens the new copy once this process has gone.
    private func relaunch(_ app: URL) {
        let script = "while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$1\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh", app.path]
        try? process.run()
        NSApp.terminate(nil)
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { process in
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    let name = (tool as NSString).lastPathComponent
                    continuation.resume(throwing: UpdateError("\(name) failed (\(process.terminationStatus))."))
                }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }
}

struct UpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
