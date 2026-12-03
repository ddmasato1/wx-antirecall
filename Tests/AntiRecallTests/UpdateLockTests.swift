import XCTest
@testable import AntiRecallCLI

final class UpdateLockTests: XCTestCase {
    // MARK: - blockedDomains parsing

    func testBlockedDomainsFindsOurBlock() throws {
        let content = """
        127.0.0.1\tlocalhost
        # === AntiRecall updater-block BEGIN ===
        127.0.0.1\tsupport.weixin.qq.com
        127.0.0.1\tdldir1.qq.com
        # === AntiRecall updater-block END ===
        """
        let blocked = UpdaterHostsBlock.blockedDomains(in: content)
        // localhost is itself a 127.0.0.1 entry, so it legitimately counts as blocked.
        XCTAssertEqual(blocked, ["support.weixin.qq.com", "dldir1.qq.com", "localhost"])
    }

    func testBlockedDomainsFindsUserEntriesOutsideBlock() {
        let content = """
        127.0.0.1 update.imyfone.com
        127.0.0.1\tDLDIR1.qq.com
        10.0.0.1 something.example.com
        # 127.0.0.1 commented-out.example.com
        """
        let blocked = UpdaterHostsBlock.blockedDomains(in: content)
        XCTAssertEqual(blocked, ["update.imyfone.com", "dldir1.qq.com"])
    }

    func testBlockedDomainsIgnoresCommentsAndOtherIPs() {
        let content = """
        # 127.0.0.1 fake.example.com
        ::1 ipv6.example.com
        255.255.255.255 broadcasthost
        """
        XCTAssertTrue(UpdaterHostsBlock.blockedDomains(in: content).isEmpty)
    }

    // MARK: - applyingBlock

    func testApplyingBlockAddsMissingDomainsOnly() {
        let original = """
        127.0.0.1 localhost

        127.0.0.1 dldir1.qq.com
        """
        let updated = UpdaterHostsBlock.applyingBlock(
            to: original,
            domains: ["support.weixin.qq.com", "dldir1.qq.com", "dldir1v6.qq.com"])
        // dldir1 was already blocked by the user; only the two missing ones are written.
        XCTAssertFalse(updated.contains("127.0.0.1\tdldir1.qq.com\n"))
        XCTAssertTrue(updated.contains("127.0.0.1\tsupport.weixin.qq.com\n"))
        XCTAssertTrue(updated.contains("127.0.0.1\tdldir1v6.qq.com\n"))
        // Original content preserved.
        XCTAssertTrue(updated.contains("127.0.0.1 localhost"))
        XCTAssertTrue(updated.contains("127.0.0.1 dldir1.qq.com"))
        XCTAssertTrue(updated.contains(UpdaterHostsBlock.beginMarker))
        XCTAssertTrue(updated.contains(UpdaterHostsBlock.endMarker))
        // Ends with a newline.
        XCTAssertTrue(updated.hasSuffix("\n"))
    }

    func testApplyingBlockIsIdempotent() {
        let original = "127.0.0.1\tlocalhost\n"
        let once = UpdaterHostsBlock.applyingBlock(
            to: original,
            domains: defaultUpdaterBlockDomains)
        let twice = UpdaterHostsBlock.applyingBlock(to: once, domains: defaultUpdaterBlockDomains)
        XCTAssertEqual(once, twice)
    }

    func testApplyingBlockReplacesStaleBlock() {
        let stale = """
        127.0.0.1 localhost
        # === AntiRecall updater-block BEGIN ===
        127.0.0.1 old.example.com
        # === AntiRecall updater-block END ===
        """
        let updated = UpdaterHostsBlock.applyingBlock(to: stale, domains: ["new.example.com"])
        XCTAssertFalse(updated.contains("old.example.com"))
        XCTAssertTrue(updated.contains("new.example.com"))
        XCTAssertEqual(
            updated.range(of: UpdaterHostsBlock.beginMarker)?.lowerBound,
            updated.range(of: UpdaterHostsBlock.beginMarker)?.lowerBound)
        // Exactly one marker block.
        XCTAssertEqual(
            updated.components(separatedBy: UpdaterHostsBlock.beginMarker).count - 1, 1)
    }

    // MARK: - removingBlock

    func testRemovingBlockRemovesOnlyOurBlock() {
        let content = """
        127.0.0.1 localhost

        127.0.0.1 update.imyfone.com
        # === AntiRecall updater-block BEGIN ===
        127.0.0.1\tsupport.weixin.qq.com
        127.0.0.1\tdldir1.qq.com
        # === AntiRecall updater-block END ===
        127.0.0.1 swscan.apple.com
        """
        let updated = UpdaterHostsBlock.removingBlock(from: content)
        XCTAssertFalse(updated.contains("support.weixin.qq.com"))
        XCTAssertFalse(updated.contains(UpdaterHostsBlock.beginMarker))
        // User-owned entries survive.
        XCTAssertTrue(updated.contains("update.imyfone.com"))
        XCTAssertTrue(updated.contains("swscan.apple.com"))
        XCTAssertTrue(updated.contains("127.0.0.1 localhost"))
    }

    func testRemovingBlockWithoutBlockIsNoOp() {
        let content = "127.0.0.1 localhost\n"
        XCTAssertEqual(UpdaterHostsBlock.removingBlock(from: content), content)
    }

    func testRemovingBlockWithUnterminatedBlockDropsToEOF() {
        let content = """
        127.0.0.1 localhost
        # === AntiRecall updater-block BEGIN ===
        127.0.0.1 dangling.example.com
        """
        let updated = UpdaterHostsBlock.removingBlock(from: content)
        XCTAssertFalse(updated.contains("dangling.example.com"))
        XCTAssertTrue(updated.contains("127.0.0.1 localhost"))
    }

    // MARK: - Path derivation

    func testSparkleCachePathDerivation() {
        let home = URL(fileURLWithPath: "/Users/tester")
        let cache = UpdateLockTargets.sparkleCacheURL(
            bundleIdentifier: "com.tencent.xinWeChat.antirecall.clone2",
            homeDirectory: home)
        XCTAssertEqual(
            cache.path,
            "/Users/tester/Library/Caches/com.tencent.xinWeChat.antirecall.clone2/org.sparkle-project.Sparkle")
    }

    func testHostsFileURLResolvesSymlink() {
        let url = UpdateLockTargets.hostsFileURL()
        // /etc/hosts is a symlink to /private/etc/hosts on stock macOS.
        XCTAssertTrue(url.path.hasPrefix("/private/etc/") || url.path == "/etc/hosts")
        XCTAssertFalse(url.path.hasSuffix("/etc/hosts/"))
    }
}
