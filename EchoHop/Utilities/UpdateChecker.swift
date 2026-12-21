import AppKit
import Foundation
import Observation

struct GitHubReleaseInfo: Sendable {
    let version: String
    let tagName: String
    let releaseNotes: String
    let releasePageURL: URL
    let dmgURL: URL?
    let dmgName: String?
    let dmgSize: Int64?
}

@Observable
@MainActor
final class UpdateChecker {
    enum State {
        case idle
        case checking
        case upToDate(currentVersion: String)
        case updateAvailable(GitHubReleaseInfo)
        case downloading(GitHubReleaseInfo, progress: Double?, bytesReceived: Int64, totalBytes: Int64?)
        case openingInstaller(GitHubReleaseInfo)
        case error(String)
    }

    static let repoOwner = "p4cketw0lf"
    static let repoName = "EchoHop"
    static let releasesPageURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases")!
    private static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest")!

    var state: State = .idle
    var isSheetPresented: Bool = false

    private var activeTask: Task<Void, Never>?

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    var currentBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
    }

    func presentAndCheck() {
        isSheetPresented = true
        checkForUpdates()
    }

    func checkForUpdates() {
        activeTask?.cancel()
        state = .checking

        let installedVersion = currentVersion
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                var request = URLRequest(url: Self.latestReleaseAPIURL)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("EchoHop/\(installedVersion)", forHTTPHeaderField: "User-Agent")
                request.timeoutInterval = 15

                let (data, response) = try await URLSession.shared.data(for: request)
                try Task.checkCancellation()

                guard let httpResponse = response as? HTTPURLResponse else {
                    self.state = .error("Received an invalid response from GitHub.")
                    return
                }

                guard httpResponse.statusCode == 200 else {
                    if httpResponse.statusCode == 404 {
                        self.state = .error("No published release was found (HTTP 404). If the repository is private, releases cannot be checked without authentication.")
                    } else if httpResponse.statusCode == 403 {
                        self.state = .error("GitHub API rate limit reached (HTTP 403). Please try again later.")
                    } else {
                        self.state = .error("Update check failed with HTTP status \(httpResponse.statusCode).")
                    }
                    return
                }

                let decoded = try JSONDecoder().decode(GitHubReleaseResponse.self, from: data)
                let latestVersion = Self.normalizedVersion(decoded.tagName)
                let releasePage = URL(string: decoded.htmlUrl) ?? Self.releasesPageURL

                let dmgAsset = decoded.assets.first(where: {
                    $0.name.lowercased().hasSuffix(".dmg") && $0.name.lowercased().contains("arm64")
                }) ?? decoded.assets.first(where: {
                    $0.name.lowercased().hasSuffix(".dmg")
                })

                let releaseInfo = GitHubReleaseInfo(
                    version: latestVersion,
                    tagName: decoded.tagName,
                    releaseNotes: decoded.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    releasePageURL: releasePage,
                    dmgURL: dmgAsset.flatMap { URL(string: $0.browserDownloadUrl) },
                    dmgName: dmgAsset?.name,
                    dmgSize: dmgAsset?.size
                )

                if Self.isVersion(latestVersion, newerThan: installedVersion) {
                    self.state = .updateAvailable(releaseInfo)
                } else {
                    self.state = .upToDate(currentVersion: installedVersion)
                }
            } catch is CancellationError {
                // User dismissed or started a new check.
            } catch {
                self.state = .error("Could not check for updates: \(error.localizedDescription)")
            }
        }
    }

    func downloadAndInstallUpdate(_ release: GitHubReleaseInfo) {
        guard let dmgURL = release.dmgURL else {
            NSWorkspace.shared.open(release.releasePageURL)
            return
        }

        activeTask?.cancel()
        state = .downloading(release, progress: 0, bytesReceived: 0, totalBytes: release.dmgSize)

        let installedVersion = currentVersion
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                var request = URLRequest(url: dmgURL)
                request.setValue("EchoHop/\(installedVersion)", forHTTPHeaderField: "User-Agent")
                request.timeoutInterval = 300

                let (asyncBytes, response) = try await URLSession.shared.bytes(for: request)
                try Task.checkCancellation()

                guard let httpResponse = response as? HTTPURLResponse,
                      (200...299).contains(httpResponse.statusCode) else {
                    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                    self.state = .error("Download failed (HTTP \(code)). You can download the update manually from GitHub.")
                    return
                }

                let expectedBytes: Int64? = {
                    if response.expectedContentLength > 0 {
                        return response.expectedContentLength
                    }
                    return release.dmgSize
                }()

                let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                    ?? FileManager.default.temporaryDirectory
                let fileName = release.dmgName ?? "EchoHop-\(release.version).dmg"
                let destinationURL = downloadsDir.appendingPathComponent(fileName)

                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    try? FileManager.default.removeItem(at: destinationURL)
                }
                FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
                let fileHandle = try FileHandle(forWritingTo: destinationURL)

                var receivedBytes: Int64 = 0
                var buffer = Data()
                buffer.reserveCapacity(65_536)
                var lastProgressUpdate = Date.distantPast

                do {
                    for try await byte in asyncBytes {
                        try Task.checkCancellation()
                        buffer.append(byte)
                        receivedBytes += 1

                        if buffer.count >= 65_536 {
                            try fileHandle.write(contentsOf: buffer)
                            buffer.removeAll(keepingCapacity: true)

                            let now = Date()
                            if now.timeIntervalSince(lastProgressUpdate) >= 0.08 {
                                lastProgressUpdate = now
                                let fraction = expectedBytes.map { min(1.0, Double(receivedBytes) / Double($0)) }
                                self.state = .downloading(
                                    release,
                                    progress: fraction,
                                    bytesReceived: receivedBytes,
                                    totalBytes: expectedBytes
                                )
                            }
                        }
                    }

                    if !buffer.isEmpty {
                        try fileHandle.write(contentsOf: buffer)
                    }
                    try fileHandle.close()
                } catch {
                    try? fileHandle.close()
                    try? FileManager.default.removeItem(at: destinationURL)
                    throw error
                }

                self.state = .openingInstaller(release)

                // Mount and open the downloaded .dmg in Finder, then quit EchoHop
                // so the user can drag the updated app into Applications.
                let opened = NSWorkspace.shared.open(destinationURL)
                guard opened else {
                    self.state = .error("Downloaded \(fileName) to Downloads, but could not open it automatically.")
                    return
                }

                try? await Task.sleep(for: .milliseconds(800))
                NSApplication.shared.terminate(nil)
            } catch is CancellationError {
                self.state = .updateAvailable(release)
            } catch {
                self.state = .error("Download failed: \(error.localizedDescription)")
            }
        }
    }

    func cancelActiveOperation() {
        activeTask?.cancel()
        activeTask = nil
    }

    static func normalizedVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("v") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let candidateParts = versionComponents(candidate)
        let currentParts = versionComponents(current)
        let count = max(candidateParts.count, currentParts.count)

        for idx in 0..<count {
            let lhs = idx < candidateParts.count ? candidateParts[idx] : 0
            let rhs = idx < currentParts.count ? currentParts[idx] : 0
            if lhs != rhs {
                return lhs > rhs
            }
        }
        return false
    }

    private static func versionComponents(_ version: String) -> [Int] {
        let core = normalizedVersion(version).split(separator: "-", maxSplits: 1).first.map(String.init) ?? version
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }
}

private struct GitHubReleaseResponse: Decodable {
    let tagName: String
    let htmlUrl: String
    let body: String?
    let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlUrl = "html_url"
        case body
        case assets
    }
}

private struct GitHubReleaseAsset: Decodable {
    let name: String
    let size: Int64
    let browserDownloadUrl: String

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadUrl = "browser_download_url"
    }
}
