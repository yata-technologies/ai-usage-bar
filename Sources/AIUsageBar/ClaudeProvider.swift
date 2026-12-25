import CryptoKit
import Foundation

enum ClaudeProvider {
    private struct Limits: Codable {
        let fiveHour: Window?
        let sevenDay: Window?

        enum CodingKeys: String, CodingKey {
            case fiveHour = "five_hour"
            case sevenDay = "seven_day"
        }

        var windows: [UsageWindow] {
            [fiveHour?.usage(duration: 18_000), sevenDay?.usage(duration: 604_800)].compactMap { $0 }
        }
    }

    private struct Window: Codable {
        let usedPercentage: Double?
        let resetsAt: Double?

        enum CodingKeys: String, CodingKey {
            case usedPercentage = "used_percentage"
            case resetsAt = "resets_at"
        }

        func usage(duration: TimeInterval) -> UsageWindow? {
            guard let usedPercentage, (0...100).contains(usedPercentage),
                  let resetsAt, resetsAt.isFinite, resetsAt > 0 else { return nil }
            return UsageWindow(label: windowLabel(seconds: duration), percent: usedPercentage,
                               resetsAt: Date(timeIntervalSince1970: resetsAt), duration: duration)
        }
    }

    private struct StatusLineInput: Decodable {
        let rateLimits: Limits?

        enum CodingKeys: String, CodingKey {
            case rateLimits = "rate_limits"
        }
    }

    private struct Snapshot: Codable {
        let profile: String?
        let capturedAt: Date
        let limits: Limits
    }

    private static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AIUsageBar/ClaudeUsage", isDirectory: true)
    }

    /// Claude Code が公式ステータスラインに渡す JSON から、上限枠だけを保存する。
    static func recordUsage() throws {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard let limits = try JSONDecoder().decode(StatusLineInput.self, from: input).rateLimits,
              !limits.windows.isEmpty else { return }

        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        let configuredPath = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]
        let config = configuredPath.flatMap { path in
            path.isEmpty ? nil : URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        } ?? home
        let canonical = config.standardizedFileURL.resolvingSymlinksInPath()
        let isDefault = canonical.path == home.standardizedFileURL.resolvingSymlinksInPath().path
        let key = isDefault ? "default" : SHA256.hash(data: Data(canonical.path.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let snapshot = Snapshot(profile: isDefault ? nil : canonical.lastPathComponent,
                                capturedAt: Date(), limits: limits)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent(key).appendingPathExtension("json")
        try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
    }

    static func fetchAll() async -> [ProviderUsage] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,
                     includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let usages = files.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { file -> ProviderUsage? in
                guard let data = try? Data(contentsOf: file),
                      let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return nil }
                let windows = snapshot.limits.windows
                guard !windows.isEmpty else { return nil }
                let key = file.deletingPathExtension().lastPathComponent
                var usage = ProviderUsage(id: key == "default" ? "claude" : "claude:\(key)",
                                          name: "Claude", short: "C")
                usage.profile = snapshot.profile
                usage.windows = windows
                usage.fetchedAt = snapshot.capturedAt
                usage.source = L("Claude Code のステータスライン", "Claude Code status line")
                return usage
            }
        if !usages.isEmpty { return usages }

        var usage = ProviderUsage(id: "claude", name: "Claude", short: "C")
        usage.error = L("Claude Code のステータスラインの記録を待っています",
                        "Waiting for a Claude Code status line snapshot")
        return [usage]
    }
}
