import XCTest
import GRDB
@testable import YuNian

/// 本机自动备份（BACKLOG B9）。
///
/// ## 守什么
/// 1. 备份真的落盘、滚动保留份数正确；
/// 2. **写进去的口令能解回来**（自动备份的随机口令语义，用固定口令模拟）；
/// 3. 错口令必须失败，而不是"恢复成一份空库"；
/// 4. 到期判定（打开 App 时补做的核心逻辑）。
///
/// ⚠️ 测试宿主未签名 → Keychain 不可用，所以服务提供了
/// `passwordOverride` 与 `directoryOverride`（仅测试用）。
final class AutoBackupTests: XCTestCase {

    private var dir: URL!
    private var backupDir: URL!
    private var db: YuNianDatabase!
    private var repo: ApiConfigRepository!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
        dir = base.appendingPathComponent("autobk_\(UUID().uuidString)", isDirectory: true)
        backupDir = dir.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        db = try YuNianDatabase(databaseURL: dir.appendingPathComponent("yunian_database"))
        repo = ApiConfigRepository(database: db)
        AutoBackupService.directoryOverride = backupDir
    }

    override func tearDownWithError() throws {
        AutoBackupService.directoryOverride = nil
        if let dir { try? FileManager.default.removeItem(at: dir) }
        db = nil
        repo = nil
        try super.tearDownWithError()
    }

    private func seedCompanion(_ name: String, id: Int64 = 1) throws {
        try db.pool.write { d in
            try d.execute(sql: """
                INSERT INTO companions
                  (id, name, age, personality, tags, intimacy, lorebookIdsJson, createdAt, updatedAt)
                VALUES (?, ?, 20, '温柔', '[]', 0, '[]', 1000, 2000)
                """, arguments: [id, name])
        }
    }

    // MARK: - 备份

    func testBackupNowWritesFileAndPrunes() throws {
        try seedCompanion("小念")
        try repo.setMetaValue("2", forKey: AutoBackupService.keepKey)

        var entries: [AutoBackupService.Entry] = []
        for _ in 0..<3 {
            entries.append(try AutoBackupService.backupNow(
                database: db, repo: repo, passwordOverride: "test-pass"
            ))
        }

        XCTAssertGreaterThan(entries[0].bytes, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: entries[2].url.path),
                      "最新一份必须在")
        XCTAssertFalse(FileManager.default.fileExists(atPath: entries[0].url.path),
                       "keep=2 时应删掉最旧的一份")
        XCTAssertEqual(AutoBackupService.list().count, 2)
        XCTAssertNotNil(AutoBackupService.lastBackupDate(repo: repo))
        XCTAssertNil(AutoBackupService.lastError(repo: repo))
    }

    func testBackupFilesAreDistinctWithinSameSecond() throws {
        try seedCompanion("小念")
        let a = try AutoBackupService.backupNow(database: db, repo: repo, passwordOverride: "p")
        let b = try AutoBackupService.backupNow(database: db, repo: repo, passwordOverride: "p")
        XCTAssertNotEqual(a.fileName, b.fileName, "同一秒内两次备份不能互相覆盖")
        XCTAssertEqual(AutoBackupService.list().count, 2)
    }

    // MARK: - 恢复

    func testRestoreRoundTrip() throws {
        try seedCompanion("备份里的名字", id: 1)
        let entry = try AutoBackupService.backupNow(
            database: db, repo: repo, passwordOverride: "correct"
        )

        // 破坏当前数据，再从自动备份恢复
        try db.pool.write { d in
            try d.execute(sql: "DELETE FROM companions")
            try d.execute(sql: """
                INSERT INTO companions
                  (id, name, age, personality, tags, intimacy, lorebookIdsJson, createdAt, updatedAt)
                VALUES (9, '将被覆盖', 20, 'p', '[]', 0, '[]', 1, 2)
                """)
        }

        let outcome = try AutoBackupService.restore(
            entry: entry, database: db, passwordOverride: "correct"
        )
        XCTAssertEqual(outcome.totalRestored, 1)
        let name = try db.pool.read { d in
            try String.fetchOne(d, sql: "SELECT name FROM companions WHERE id = 1")
        }
        XCTAssertEqual(name, "备份里的名字")
    }

    func testRestoreWithWrongPasswordFails() throws {
        try seedCompanion("小念")
        let entry = try AutoBackupService.backupNow(
            database: db, repo: repo, passwordOverride: "correct"
        )
        XCTAssertThrowsError(
            try AutoBackupService.restore(
                entry: entry, database: db, passwordOverride: "wrong"
            )
        )
    }

    // MARK: - 到期判定

    func testIsDue() throws {
        XCTAssertTrue(AutoBackupService.isDue(repo: repo), "没有记录时应当备份")

        let now = Date()
        try repo.setMetaValue(String(Int64(now.timeIntervalSince1970 * 1000)),
                              forKey: AutoBackupService.lastAtKey)
        XCTAssertFalse(AutoBackupService.isDue(repo: repo, now: now.addingTimeInterval(3600)),
                       "1 小时内不应重复备份")
        XCTAssertTrue(AutoBackupService.isDue(repo: repo, now: now.addingTimeInterval(25 * 3600)),
                      "超过默认 24 小时应当补做")
    }

    func testIntervalIsConfigurable() throws {
        let now = Date()
        try repo.setMetaValue("1", forKey: AutoBackupService.intervalHoursKey)
        try repo.setMetaValue(String(Int64(now.timeIntervalSince1970 * 1000)),
                              forKey: AutoBackupService.lastAtKey)
        XCTAssertFalse(AutoBackupService.isDue(repo: repo, now: now.addingTimeInterval(1800)))
        XCTAssertTrue(AutoBackupService.isDue(repo: repo, now: now.addingTimeInterval(3700)))
    }
}
