import Foundation

// One-click updater lockdown: physically block WeChat's built-in Sparkle updater from
// probing, downloading, and installing new builds that would wipe the anti-recall patch.
//
// Three independent layers (verified in the field on 2026-12-03 — WeChat ignores the
// Sparkle defaults switches and force-downloads the newest build via a privileged
// installer path):
//   1. hosts block   — updater endpoints resolve to 127.0.0.1 so probe/download requests die
//   2. cache lock    — uchg (immutable) on ~/Library/Caches/<bundleID>/org.sparkle-project.Sparkle
//                      so a downloaded update payload can never be written to disk
//   3. bundle lock   — recursive uchg on the WeChat .app so no installer can replace files
//
// All layer targets are derived at runtime (app path → bundle ID → cache path; domains are
// configurable) so the feature works on any host layout, not just /Applications/WeChat.app.

// MARK: - Blocked domains

/// WeChat macOS 4.2.x updater endpoints, extracted from the shipped wechat.dylib:
/// `support.weixin.qq.com/update/` (Sparkle appcast / forced-update checks) and the
/// dldir download CDNs that delivered the observed 4.2.1.12 (270604) payload.
let defaultUpdaterBlockDomains = [
    "support.weixin.qq.com",
    "dldir1.qq.com",
    "dldir1v6.qq.com",
]

// MARK: - hosts editing (pure, unit-tested)

enum UpdaterHostsBlock {
    static let beginMarker = "# === AntiRecall updater-block BEGIN ==="
    static let endMarker = "# === AntiRecall updater-block END ==="

    /// Domains currently mapped to 127.0.0.1 anywhere in the hosts file. Matching any
    /// entry (not just our marker block) means a domain the user blocked manually is
    /// still reported — and never duplicated — as blocked.
    static func blockedDomains(in hostsContent: String) -> Set<String> {
        var blocked = Set<String>()
        for rawLine in hostsContent.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#") else { continue }
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard fields.count >= 2, fields[0] == "127.0.0.1" else { continue }
            blocked.formUnion(fields.dropFirst().map { $0.lowercased() })
        }
        return blocked
    }

    /// Idempotently appends our marker block with `127.0.0.1` entries for every requested
    /// domain that is not already blocked. Existing content (including unrelated user
    /// entries) is preserved verbatim.
    static func applyingBlock(to hostsContent: String, domains: [String]) -> String {
        var content = removingBlock(from: hostsContent)
        let alreadyBlocked = blockedDomains(in: content)
        let pending = domains.filter { !alreadyBlocked.contains($0.lowercased()) }
        guard !pending.isEmpty else { return content }

        var block = beginMarker + "\n"
        block += "# 屏蔽微信内置更新器（检查更新 + 更新包下载 CDN）。如需恢复更新，删除本区块或使用 AntiRecall 的「更新封锁」解锁。\n"
        for domain in pending {
            block += "127.0.0.1\t\(domain)\n"
        }
        block += endMarker + "\n"

        if !content.isEmpty && !content.hasSuffix("\n") {
            content += "\n"
        }
        return content + block
    }

    /// Removes only our marker block (an unterminated block — begin without end — is
    /// treated as running to EOF). The user's own entries are never touched.
    static func removingBlock(from hostsContent: String) -> String {
        guard let beginRange = hostsContent.range(of: beginMarker) else {
            return hostsContent
        }
        let tail: Substring
        if let endRange = hostsContent.range(of: endMarker, range: beginRange.upperBound..<hostsContent.endIndex) {
            tail = hostsContent[endRange.upperBound...]
        } else {
            tail = ""
        }
        var content = String(hostsContent[..<beginRange.lowerBound]) + String(tail)
        while content.hasSuffix("\n\n") {
            content.removeLast()
        }
        return content.hasSuffix("\n") || content.isEmpty ? content : content + "\n"
    }
}

// MARK: - Lock state inspection

enum UpdateLockFlags {
    /// True when the file or directory carries the macOS `uchg` (immutable, UF_IMMUTABLE)
    /// flag. Foundation's URL resource values do not expose user flags, so this reads
    /// `lstat`'s `st_flags`. Note: `lstat` is used instead of `stat` because Swift's
    /// `stat` type shadows the C `stat()` function; callers pass real directories, and
    /// symlinked paths are resolved by `UpdateLockTargets.resolve` beforehand.
    static func isImmutable(_ path: String) -> Bool {
        var status = stat()
        guard lstat(path, &status) == 0 else { return false }
        return status.st_flags & UInt32(UF_IMMUTABLE) != 0
    }
}

// MARK: - Targets (host-layout aware)

struct UpdateLockTargets {
    let appPath: String
    let appExists: Bool
    let bundleIdentifier: String?
    /// `~/Library/Caches/<bundleID>/org.sparkle-project.Sparkle` — derived from the
    /// selected app's own bundle ID, so clones (different bundle IDs) and non-default
    /// install locations are handled naturally.
    let sparkleCacheURL: URL
    /// The real file behind `/etc/hosts` (usually `/private/etc/hosts`); writes must
    /// target this path so the symlink is not replaced by a regular file.
    let hostsURL: URL
    let domains: [String]

    static func sparkleCacheURL(
        bundleIdentifier: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory
            .appendingPathComponent("Library/Caches/\(bundleIdentifier)", isDirectory: true)
            .appendingPathComponent("org.sparkle-project.Sparkle", isDirectory: true)
    }

    static func hostsFileURL() -> URL {
        URL(fileURLWithPath: "/etc/hosts").resolvingSymlinksInPath()
    }

    static func resolve(
        appPath: String,
        domains: [String],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> UpdateLockTargets {
        let fm = FileManager.default
        let appExists = fm.fileExists(atPath: appPath)
        var bundleID: String?
        if appExists,
           let data = try? Data(contentsOf: URL(fileURLWithPath: appPath).appendingPathComponent("Contents/Info.plist")),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            bundleID = plist["CFBundleIdentifier"] as? String
        }
        let cache = bundleID.map { sparkleCacheURL(bundleIdentifier: $0, homeDirectory: homeDirectory) }
            ?? homeDirectory.appendingPathComponent("Library/Caches/com.tencent.xinWeChat/org.sparkle-project.Sparkle", isDirectory: true)
        return UpdateLockTargets(
            appPath: appPath,
            appExists: appExists,
            bundleIdentifier: bundleID,
            sparkleCacheURL: cache,
            hostsURL: hostsFileURL(),
            domains: domains
        )
    }
}

// MARK: - Report DTO

struct UpdateLockReport: Encodable {
    let schemaVersion: Int
    let command: String   // lock.on | lock.off | lock.status
    let appPath: String
    let bundleIdentifier: String?
    let appLocked: Bool
    let sparkleCachePath: String
    let sparkleCacheExists: Bool
    let sparkleCacheLocked: Bool
    let requestedDomains: [String]
    let blockedDomains: [String]
    let unblockedDomains: [String]
    let hostsPath: String
    let locked: Bool
    let overall: String   // locked | partial | unlocked

    init(command: String, targets: UpdateLockTargets, hostsContent: String) {
        schemaVersion = jsonSchemaVersion
        self.command = command
        appPath = targets.appPath
        bundleIdentifier = targets.bundleIdentifier
        appLocked = targets.appExists && UpdateLockFlags.isImmutable(targets.appPath)

        let fm = FileManager.default
        sparkleCachePath = targets.sparkleCacheURL.path
        sparkleCacheExists = fm.fileExists(atPath: targets.sparkleCacheURL.path)
        sparkleCacheLocked = sparkleCacheExists && UpdateLockFlags.isImmutable(targets.sparkleCacheURL.path)

        requestedDomains = targets.domains
        let blocked = UpdaterHostsBlock.blockedDomains(in: hostsContent)
        blockedDomains = targets.domains.filter { blocked.contains($0.lowercased()) }
        unblockedDomains = targets.domains.filter { !blocked.contains($0.lowercased()) }
        hostsPath = targets.hostsURL.path

        locked = appLocked && sparkleCacheLocked && unblockedDomains.isEmpty
        if locked {
            overall = "locked"
        } else if appLocked || sparkleCacheLocked || !blockedDomains.isEmpty {
            overall = "partial"
        } else {
            overall = "unlocked"
        }
    }
}

// MARK: - Actions

enum UpdateLock {
    /// Reads the current lockdown state without touching anything.
    static func status(command: String = "lock.status", appPath: String, domains: [String]) throws -> UpdateLockReport {
        let targets = UpdateLockTargets.resolve(appPath: appPath, domains: domains)
        let hostsContent = (try? String(contentsOf: targets.hostsURL, encoding: .utf8)) ?? ""
        return UpdateLockReport(command: command, targets: targets, hostsContent: hostsContent)
    }

    /// Applies all three lockdown layers and returns the fresh post-action state.
    static func apply(appPath: String, domains: [String], skipHosts: Bool = false) throws -> UpdateLockReport {
        let fm = FileManager.default
        let targets = UpdateLockTargets.resolve(appPath: appPath, domains: domains)

        // Layer 3: make the entire app bundle immutable (also blocks deletion, which is
        // exactly the "delete old → place new" installer pattern).
        if targets.appExists {
            try runTool("/usr/bin/chflags", ["-R", "uchg", targets.appPath])
        }

        // Layer 2: guarantee the Sparkle cache directory exists, is user-owned, and is
        // immutable. Sparkle writes downloaded payloads here before installing.
        try lockSparkleCache(targets: targets, fileManager: fm)

        // Layer 1: point the updater endpoints at 127.0.0.1.
        if !skipHosts {
            try writeHosts { UpdaterHostsBlock.applyingBlock(to: $0, domains: domains) }
        }

        return try status(command: "lock.on", appPath: appPath, domains: domains)
    }

    /// Removes the lockdown. Only AntiRecall's own hosts block is removed; user entries
    /// and unrelated flags are left untouched.
    static func remove(appPath: String, domains: [String], skipHosts: Bool = false) throws -> UpdateLockReport {
        let targets = UpdateLockTargets.resolve(appPath: appPath, domains: domains)
        if targets.appExists {
            try runTool("/usr/bin/chflags", ["-R", "nouchg", targets.appPath])
        }
        if FileManager.default.fileExists(atPath: targets.sparkleCacheURL.path) {
            try runTool("/usr/bin/chflags", ["nouchg", targets.sparkleCacheURL.path])
        }
        if !skipHosts {
            try writeHosts { UpdaterHostsBlock.removingBlock(from: $0) }
        }
        return try status(command: "lock.off", appPath: appPath, domains: domains)
    }

    // MARK: Private

    private static func lockSparkleCache(targets: UpdateLockTargets, fileManager: FileManager) throws {
        let bundleCacheDir = targets.sparkleCacheURL.deletingLastPathComponent()
        let cacheDir = targets.sparkleCacheURL

        let uid: String
        if let owner = try? fileManager.attributesOfItem(atPath: bundleCacheDir.path)[.ownerAccountID] as? NSNumber {
            uid = owner.uint32Value.description
        } else if let owner = try? fileManager.attributesOfItem(
            atPath: fileManager.homeDirectoryForCurrentUser.path)[.ownerAccountID] as? NSNumber {
            uid = owner.uint32Value.description
        } else {
            uid = String(getuid())
        }

        // When the cache tree does not exist yet (fresh install, other user layout),
        // create it and hand ownership back to the real user — running as root, every
        // created directory would otherwise be root-owned and break the app's own caches.
        if !fileManager.fileExists(atPath: bundleCacheDir.path) {
            try fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            try runTool("/usr/sbin/chown", ["-R", uid, bundleCacheDir.path])
        } else if !fileManager.fileExists(atPath: cacheDir.path) {
            try fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            try runTool("/usr/sbin/chown", [uid, cacheDir.path])
        }
        try runTool("/usr/bin/chflags", ["uchg", cacheDir.path])
    }

    private static func writeHosts(transform: (String) -> String) throws {
        let url = UpdateLockTargets.hostsFileURL()
        let current = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let updated = transform(current)
        guard updated != current else { return }
        try updated.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func runTool(_ launchPath: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            throw ToolError.fileOperationFailed(operation: "启动 \(launchPath)", path: arguments.joined(separator: " "), underlying: error.localizedDescription)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ToolError.commandFailed("\(launchPath) \(arguments.joined(separator: " "))", process.terminationStatus)
        }
    }
}

// MARK: - CLI option parsing

struct UpdateLockOptions {
    var appPath = defaultAppPath
    var domains = defaultUpdaterBlockDomains
    var skipHosts = false
    var json = false

    init(_ arguments: [String]) throws {
        var parser = ArgumentCursor(arguments)
        while let argument = parser.next() {
            switch argument {
            case "--app":
                appPath = try parser.requiredValue(after: argument)
            case "--domains":
                let raw = try parser.requiredValue(after: argument)
                let parsed = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                guard !parsed.isEmpty else {
                    throw ToolError.usage("--domains 需要至少一个域名，例如 --domains support.weixin.qq.com,dldir1.qq.com")
                }
                domains = parsed
            case "--no-hosts":
                skipHosts = true
            case "--json":
                json = true
            default:
                throw ToolError.usage("未知参数：\(argument)")
            }
        }
    }
}
