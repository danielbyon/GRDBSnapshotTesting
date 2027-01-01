import GRDB
import GRDBSnapshotTesting
import InlineSnapshotTesting
import Testing
import XCTest

private struct Player: Codable, MutablePersistableRecord {
    static let team = belongsTo(Team.self)
    var id: Int64?
    var name: String
    var teamId: String?
    
    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

private struct Team: Codable, PersistableRecord {
    static let players = hasMany(Player.self)
    var id: String
    var name: String
    var color: String
}

private enum CaptureTestError: Error, Equatable {
    case expected
    case cachedQuoteStatementCollision
}

private struct ThrowingDumpFormat: DumpFormat {
    mutating func writeRow(
        _ db: Database,
        statement: Statement,
        to stream: inout DumpStream
    ) throws {
        stream.write("partial output")
        throw CaptureTestError.expected
    }

    mutating func finalize(_ db: Database, statement: Statement, to stream: inout DumpStream) { }
}

private struct CachedQuoteCollisionProbeFormat: DumpFormat {
    mutating func writeRow(
        _ db: Database,
        statement: Statement,
        to stream: inout DumpStream
    ) throws {
        let cachedStatement = try db.cachedStatement(sql: "SELECT QUOTE(?)")
        guard cachedStatement === statement else { return }
        throw CaptureTestError.cachedQuoteStatementCollision
    }

    mutating func finalize(_ db: Database, statement: Statement, to stream: inout DumpStream) { }
}

final class GRDBSnapshotTestingTests: XCTestCase {
    func test_DatabaseReader_dumpContent() throws {
        let dbQueue = try makeRugbyDatabase()
        let content = try dbQueue.captureDumpContent()
        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            sqlite_master
            CREATE TABLE "player" ("id" INTEGER PRIMARY KEY AUTOINCREMENT, "teamId" TEXT REFERENCES "team"("id"), "name" TEXT NOT NULL);
            CREATE INDEX "player_on_teamId" ON "player"("teamId");
            CREATE VIEW "playerAndTeam" AS SELECT player.*, team.name AS teamName
            FROM player
            LEFT JOIN team ON team.id = player.teamId;
            CREATE TABLE "team" ("id" TEXT PRIMARY KEY NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL);

            player
            - id: 1
              teamId: 'FRA'
              name: 'Antoine Dupond'
            - id: 2
              teamId: 'ENG'
              name: 'Owen Farrell'
            - id: 3
              teamId: NULL
              name: 'Tartempion'

            team
            - id: 'ENG'
              name: 'England Rugby'
              color: 'white'
            - id: 'FRA'
              name: 'XV de France'
              color: 'blue'

            """
        }
    }
    
    func test_DatabaseReader_dumpContent_custom_format() throws {
        let dbQueue = try makeRugbyDatabase()
        let content = try dbQueue.captureDumpContent(format: .json())
        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            sqlite_master
            CREATE TABLE "player" ("id" INTEGER PRIMARY KEY AUTOINCREMENT, "teamId" TEXT REFERENCES "team"("id"), "name" TEXT NOT NULL);
            CREATE INDEX "player_on_teamId" ON "player"("teamId");
            CREATE VIEW "playerAndTeam" AS SELECT player.*, team.name AS teamName
            FROM player
            LEFT JOIN team ON team.id = player.teamId;
            CREATE TABLE "team" ("id" TEXT PRIMARY KEY NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL);

            player
            [{"id":1,"teamId":"FRA","name":"Antoine Dupond"},
            {"id":2,"teamId":"ENG","name":"Owen Farrell"},
            {"id":3,"teamId":null,"name":"Tartempion"}]

            team
            [{"id":"ENG","name":"England Rugby","color":"white"},
            {"id":"FRA","name":"XV de France","color":"blue"}]

            """
        }
    }
    
    func test_DatabaseReader_dump_single_table() throws {
        let dbQueue = try makeRugbyDatabase()
        let content = try dbQueue.captureDumpTables(["player"])
        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            player
            - id: 1
              teamId: 'FRA'
              name: 'Antoine Dupond'
            - id: 2
              teamId: 'ENG'
              name: 'Owen Farrell'
            - id: 3
              teamId: NULL
              name: 'Tartempion'

            """
        }
    }
    
    func test_DatabaseReader_dump_single_view() throws {
        let dbQueue = try makeRugbyDatabase()
        let content = try dbQueue.captureDumpTables(["playerAndTeam"])
        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            playerAndTeam
            - id: 1
              teamId: 'FRA'
              name: 'Antoine Dupond'
              teamName: 'XV de France'
            - id: 2
              teamId: 'ENG'
              name: 'Owen Farrell'
              teamName: 'England Rugby'
            - id: 3
              teamId: NULL
              name: 'Tartempion'
              teamName: NULL

            """
        }
    }
    
    func test_DatabaseReader_dump_multiple_tables() throws {
        let dbQueue = try makeRugbyDatabase()
        
        // player then team
        let playerTeamContent = try dbQueue.captureDumpTables(["player", "team"])
        assertInlineSnapshot(of: playerTeamContent, as: .grdbDump) {
            """
            player
            - id: 1
              teamId: 'FRA'
              name: 'Antoine Dupond'
            - id: 2
              teamId: 'ENG'
              name: 'Owen Farrell'
            - id: 3
              teamId: NULL
              name: 'Tartempion'

            team
            - id: 'ENG'
              name: 'England Rugby'
              color: 'white'
            - id: 'FRA'
              name: 'XV de France'
              color: 'blue'

            """
        }
        
        // team then player
        let teamPlayerContent = try dbQueue.captureDumpTables(["team", "player"])
        assertInlineSnapshot(of: teamPlayerContent, as: .grdbDump) {
            """
            team
            - id: 'ENG'
              name: 'England Rugby'
              color: 'white'
            - id: 'FRA'
              name: 'XV de France'
              color: 'blue'

            player
            - id: 1
              teamId: 'FRA'
              name: 'Antoine Dupond'
            - id: 2
              teamId: 'ENG'
              name: 'Owen Farrell'
            - id: 3
              teamId: NULL
              name: 'Tartempion'

            """
        }
    }
    
    func test_DatabaseReader_dumpTables_custom_format() throws {
        let dbQueue = try makeRugbyDatabase()
        let content = try dbQueue.captureDumpTables(["player", "team"], format: .list(header: true))
        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            player
            id|teamId|name
            1|FRA|Antoine Dupond
            2|ENG|Owen Farrell
            3||Tartempion

            team
            id|name|color
            ENG|England Rugby|white
            FRA|XV de France|blue

            """
        }
    }
    
    func test_SQL() throws {
        let dbQueue = try makeRugbyDatabase()
        let content = try dbQueue.read { db in
            try db.captureDump(sql: "SELECT * FROM player ORDER BY id")
        }
        assertInlineSnapshot(of: content, as: .grdbDump) {
                """
                - id: 1
                  teamId: 'FRA'
                  name: 'Antoine Dupond'
                - id: 2
                  teamId: 'ENG'
                  name: 'Owen Farrell'
                - id: 3
                  teamId: NULL
                  name: 'Tartempion'

                """
            }
    }
    
    func test_SQL_custom_format() throws {
        let dbQueue = try makeRugbyDatabase()
        let content = try dbQueue.read { db in
            try db.captureDump(sql: "SELECT * FROM player ORDER BY id", format: .quote())
        }
        assertInlineSnapshot(of: content, as: .grdbDump) {
                """
                1,'FRA','Antoine Dupond'
                2,'ENG','Owen Farrell'
                3,NULL,'Tartempion'

                """
            }
    }
    
    func test_SQL_interpolation() throws {
        let dbQueue = try makeRugbyDatabase()
        let name = "Antoine Dupond"
        let content = try dbQueue.read { db in
            try db.captureDump(sql: "SELECT * FROM player WHERE name = \(name)")
        }
        assertInlineSnapshot(of: content, as: .grdbDump) {
                """
                - id: 1
                  teamId: 'FRA'
                  name: 'Antoine Dupond'

                """
            }
    }
    
    func test_SQL_multiple_statements() throws {
        let sql: SQL = """
            CREATE TABLE player(id, name, score);
            INSERT INTO player VALUES (1, 'Arthur', 1000);
            INSERT INTO player VALUES (2, 'Barbara', 500);
            SELECT * FROM player ORDER BY name;
            SELECT MAX(score) AS maxScore FROM player;
            """
        let dbQueue = try DatabaseQueue()
        let content = try dbQueue.write { db in
            try db.captureDump(sql: sql)
        }
        assertInlineSnapshot(of: content, as: .grdbDump) {
                """
                - id: 1
                  name: 'Arthur'
                  score: 1000
                - id: 2
                  name: 'Barbara'
                  score: 500

                - maxScore: 1000

                """
            }
    }
    
    func test_FetchRequest() throws {
        let dbQueue = try makeRugbyDatabase()
        let request: SQLRequest<Player> = """
            SELECT * FROM player ORDER BY id
            """
        let content = try dbQueue.read { db in
            try db.captureDump(request: request)
        }
        assertInlineSnapshot(of: content, as: .grdbDump) {
                """
                - id: 1
                  teamId: 'FRA'
                  name: 'Antoine Dupond'
                - id: 2
                  teamId: 'ENG'
                  name: 'Owen Farrell'
                - id: 3
                  teamId: NULL
                  name: 'Tartempion'

                """
            }
    }
    
    func test_FetchRequest_custom_format() throws {
        let dbQueue = try makeRugbyDatabase()
        let request: SQLRequest<Player> = """
            SELECT * FROM player ORDER BY id
            """
        let content = try dbQueue.read { db in
            try db.captureDump(request: request, format: .line(nullValue: "<null>"))
        }
        assertInlineSnapshot(of: content, as: .grdbDump) {
                """
                    id = 1
                teamId = FRA
                  name = Antoine Dupond

                    id = 2
                teamId = ENG
                  name = Owen Farrell

                    id = 3
                teamId = <null>
                  name = Tartempion

                """
            }
    }
    
    func test_QueryInterfaceRequest() throws {
        let dbQueue = try makeRugbyDatabase()
        let request = Player.all()
        let content = try dbQueue.read { db in
            try db.captureDump(request: request)
        }
        assertInlineSnapshot(of: content, as: .grdbDump) {
                """
                - id: 1
                  teamId: 'FRA'
                  name: 'Antoine Dupond'
                - id: 2
                  teamId: 'ENG'
                  name: 'Owen Farrell'
                - id: 3
                  teamId: NULL
                  name: 'Tartempion'

                """
            }
    }
    
    func test_QueryInterfaceRequest_association_to_one() throws {
        let dbQueue = try makeRugbyDatabase()
        let request = Player.including(required: Player.team)
        let content = try dbQueue.read { db in
            try db.captureDump(request: request)
        }
        assertInlineSnapshot(of: content, as: .grdbDump) {
                """
                - id: 1
                  teamId: 'FRA'
                  name: 'Antoine Dupond'
                  id: 'FRA'
                  name: 'XV de France'
                  color: 'blue'
                - id: 2
                  teamId: 'ENG'
                  name: 'Owen Farrell'
                  id: 'ENG'
                  name: 'England Rugby'
                  color: 'white'

                """
            }
    }
    
    func test_QueryInterfaceRequest_association_to_many() throws {
        let dbQueue = try makeRugbyDatabase()
        let request = Team.including(all: Team.players)
        let content = try dbQueue.read { db in
            try db.captureDump(request: request)
        }
        assertInlineSnapshot(of: content, as: .grdbDump) {
                """
                - id: 'ENG'
                  name: 'England Rugby'
                  color: 'white'
                - id: 'FRA'
                  name: 'XV de France'
                  color: 'blue'

                players
                - id: 1
                  teamId: 'FRA'
                  name: 'Antoine Dupond'
                - id: 2
                  teamId: 'ENG'
                  name: 'Owen Farrell'

                """
            }
    }

    func test_QueryInterfaceRequest_association_to_many_custom_format() throws {
        let dbQueue = try makeRugbyDatabase()
        let request = Team.including(all: Team.players)
        let content = try dbQueue.read { db in
            try db.captureDump(request: request, format: .json())
        }
        assertInlineSnapshot(of: content, as: .grdbDump) {
                """
                [{"id":"ENG","name":"England Rugby","color":"white"},
                {"id":"FRA","name":"XV de France","color":"blue"}]

                players
                [{"id":1,"teamId":"FRA","name":"Antoine Dupond"},
                {"id":2,"teamId":"ENG","name":"Owen Farrell"}]

                """
            }
    }

    func test_customDumpFormatErrorPropagates() throws {
        let dbQueue = try makeRugbyDatabase()

        XCTAssertThrowsError(try dbQueue.captureDumpContent(format: ThrowingDumpFormat())) { error in
            XCTAssertEqual(error as? CaptureTestError, .expected)
        }
    }

    func test_invalidSQLCaptureErrorPropagates() throws {
        let dbQueue = try DatabaseQueue()

        XCTAssertThrowsError(try dbQueue.read { db in
            try db.captureDump(sql: "SELECT FROM")
        }) { error in
            XCTAssertTrue(error is DatabaseError)
        }
    }

    func test_closedReaderCaptureErrorPropagates() throws {
        let dbQueue = try DatabaseQueue()
        try dbQueue.close()

        XCTAssertThrowsError(try dbQueue.captureDumpContent()) { error in
            XCTAssertTrue(error is DatabaseError)
        }
    }

    func test_captureDoesNotMutateCachedQuoteStatement() throws {
        let dbQueue = try makeRugbyDatabase()
        let request = SQLRequest<String>(
            sql: "SELECT QUOTE(?)",
            arguments: ["caller-value"],
            cached: true)
        let result = try dbQueue.read { db -> (String?, String, String?) in
            let statement = try db.cachedStatement(sql: "SELECT QUOTE(?)")
            try statement.setArguments(["caller-value"])
            let before = try String.fetchOne(statement)
            let content = try db.captureDump(request: request)
            let after = try String.fetchOne(statement)
            return (before, content, after)
        }

        XCTAssertEqual(result.0, "'caller-value'")
        XCTAssertTrue(result.1.contains("'''caller-value'''"))
        XCTAssertEqual(result.2, "'caller-value'")
    }

    func test_legacyCachedQuotePathCollidesWithActiveOuterRequest() throws {
        let dbQueue = try DatabaseQueue()
        let request = SQLRequest<String>(
            sql: "SELECT QUOTE(?)",
            arguments: ["outer-value"],
            cached: true)

        XCTAssertThrowsError(try dbQueue.read { db in
            try db.captureDump(request: request, format: CachedQuoteCollisionProbeFormat())
        }) { error in
            XCTAssertEqual(error as? CaptureTestError, .cachedQuoteStatementCollision)
        }
    }

    func test_captureFailurePrecedesEveryRecordingMode() throws {
        let dbQueue = try makeRugbyDatabase()
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let modes: [(String, SnapshotTestingConfiguration.Record)] = [
            ("all", .all),
            ("failed", .failed),
            ("missing", .missing),
            ("never", .never),
        ]

        for (name, record) in modes {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            XCTAssertThrowsError(try captureAndVerify(
                dbQueue,
                record: record,
                directory: directory,
                testName: "captureFailurePrecedesEveryRecordingMode")) { error in
                XCTAssertEqual(error as? CaptureTestError, .expected)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        }
    }

    func test_snapshotRecordingModesWithExistingReferences() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let original = "original reference"
        let replacement = "replacement reference"
        let modes: [(String, SnapshotTestingConfiguration.Record)] = [
            ("all", .all),
            ("failed", .failed),
            ("missing", .missing),
            ("never", .never),
        ]

        for (name, record) in modes {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            let testName = "existingReference_\(name)_\(UUID().uuidString)"
            let initialDiagnostic = verifySnapshot(
                of: original,
                as: .grdbDump,
                named: "database",
                record: .all,
                snapshotDirectory: directory.path,
                testName: testName)
            XCTAssertTrue(initialDiagnostic?.contains("Record mode is on") == true)

            let files = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil)
            let reference = try XCTUnwrap(files.first)
            XCTAssertEqual(files.count, 1)
            let originalData = try Data(contentsOf: reference)

            let matchingDiagnostic = verifySnapshot(
                of: original,
                as: .grdbDump,
                named: "database",
                record: record,
                snapshotDirectory: directory.path,
                testName: testName)
            if name == "all" {
                XCTAssertTrue(matchingDiagnostic?.contains("Record mode is on") == true)
            } else {
                XCTAssertNil(matchingDiagnostic)
            }
            XCTAssertEqual(try Data(contentsOf: reference), originalData)

            let mismatchDiagnostic = try XCTUnwrap(verifySnapshot(
                of: replacement,
                as: .grdbDump,
                named: "database",
                record: record,
                snapshotDirectory: directory.path,
                testName: testName))

            if name == "all" {
                XCTAssertTrue(mismatchDiagnostic.contains("Record mode is on"))
                XCTAssertEqual(try String(contentsOf: reference, encoding: .utf8), replacement)
            } else if name == "failed" {
                XCTAssertTrue(mismatchDiagnostic.contains("automatically recorded"))
                XCTAssertEqual(try String(contentsOf: reference, encoding: .utf8), replacement)
            } else {
                XCTAssertTrue(mismatchDiagnostic.contains("does not match reference"))
                XCTAssertEqual(try Data(contentsOf: reference), originalData)
            }
        }
    }

    func test_captureFailurePreservesExistingReferenceForEveryRecordingMode() throws {
        let dbQueue = try makeRugbyDatabase()
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let existing = "existing reference"
        let modes: [(String, SnapshotTestingConfiguration.Record)] = [
            ("all", .all),
            ("failed", .failed),
            ("missing", .missing),
            ("never", .never),
        ]

        for (name, record) in modes {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            let testName = "captureFailureExistingReference_\(name)_\(UUID().uuidString)"
            _ = verifySnapshot(
                of: existing,
                as: .grdbDump,
                named: "database",
                record: .all,
                snapshotDirectory: directory.path,
                testName: testName)

            let files = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil)
            let reference = try XCTUnwrap(files.first)
            XCTAssertEqual(files.count, 1)
            let originalData = try Data(contentsOf: reference)

            XCTAssertThrowsError(try captureAndVerify(
                dbQueue,
                record: record,
                directory: directory,
                testName: testName)) { error in
                XCTAssertEqual(error as? CaptureTestError, .expected)
            }
            XCTAssertEqual(try Data(contentsOf: reference), originalData)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil).count, 1)
        }
    }

    @MainActor
    func test_snapshotRecordingModesReportTheirFileEffects() throws {
        let dbQueue = try makeRugbyDatabase()
        let content = try dbQueue.captureDumpContent()
        if ProcessInfo.processInfo.environment.keys.contains("__XCODE_BUILT_PRODUCTS_DIR_PATHS") {
            let attachment = XCTAttachment(string: content)
            attachment.name = "capturedDatabase.txt"
            attachment.lifetime = .keepAlways
            XCTContext.runActivity(named: "Captured database dump") { activity in
                activity.add(attachment)
            }
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let modes: [(String, SnapshotTestingConfiguration.Record, Bool)] = [
            ("all", .all, true),
            ("failed", .failed, true),
            ("missing", .missing, true),
            ("never", .never, false),
        ]

        for (name, record, writesReference) in modes {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            let diagnostic = try XCTUnwrap(verifySnapshot(
                of: content,
                as: .grdbDump,
                named: "capturedDatabase",
                record: record,
                snapshotDirectory: directory.path,
                testName: "snapshotRecordingModesReportTheirFileEffects"))

            if name == "all" {
                XCTAssertTrue(diagnostic.contains("Record mode is on"))
            } else if writesReference {
                XCTAssertTrue(diagnostic.contains("Automatically recorded snapshot"))
            } else {
                XCTAssertTrue(diagnostic.contains("recording is disabled"))
            }

            let files = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil)
            XCTAssertEqual(files.count, writesReference ? 1 : 0)
            if writesReference {
                XCTAssertEqual(files.first?.pathExtension, "txt")
            }
        }
    }

    func test_uncaughtCaptureErrorRollsBackCallerTransaction() throws {
        let dbQueue = try makeCaptureTransactionDatabase()

        XCTAssertThrowsError(try dbQueue.write { db in
            try db.execute(sql: "INSERT INTO item (value) VALUES ('rolled back')")
            _ = try db.captureDump(sql: "SELECT * FROM missing_table")
        })

        let count = try dbQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM item")
        }
        XCTAssertEqual(count, 0)
    }

    func test_caughtCaptureErrorKeepsCallerTransactionActive() throws {
        let dbQueue = try makeCaptureTransactionDatabase()
        let didThrow = try dbQueue.write { db -> Bool in
            try db.execute(sql: "INSERT INTO item (value) VALUES ('committed')")
            do {
                _ = try db.captureDump(sql: "SELECT * FROM missing_table")
                return false
            } catch {
                return true
            }
        }

        XCTAssertTrue(didThrow)
        let count = try dbQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM item")
        }
        XCTAssertEqual(count, 1)
    }

    private func captureAndVerify(
        _ dbQueue: DatabaseQueue,
        record: SnapshotTestingConfiguration.Record,
        directory: URL,
        testName: String
    ) throws -> String? {
        let content = try dbQueue.captureDumpContent(format: ThrowingDumpFormat())
        return verifySnapshot(
            of: content,
            as: .grdbDump,
            record: record,
            snapshotDirectory: directory.path,
            testName: testName)
    }

    private func makeRugbyDatabase() throws -> DatabaseQueue {
        let dbQueue = try DatabaseQueue()
        try dbQueue.write { db in
            try db.create(table: "team") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("color", .text).notNull()
            }
            
            try db.create(table: "player") { t in
                t.autoIncrementedPrimaryKey("id")
                t.belongsTo("team")
                t.column("name", .text).notNull()
            }
            
            try db.create(view: "playerAndTeam", asLiteral: """
                SELECT player.*, team.name AS teamName
                FROM player
                LEFT JOIN team ON team.id = player.teamId
                """)
            
            let england = Team(id: "ENG", name: "England Rugby", color: "white")
            let france = Team(id: "FRA", name: "XV de France", color: "blue")
            
            try england.insert(db)
            try france.insert(db)

            _ = try Player(name: "Antoine Dupond", teamId: france.id).inserted(db)
            _ = try Player(name: "Owen Farrell", teamId: england.id).inserted(db)
            _ = try Player(name: "Tartempion", teamId: nil).inserted(db)
        }
        return dbQueue
    }

    private func makeCaptureTransactionDatabase() throws -> DatabaseQueue {
        let dbQueue = try DatabaseQueue()
        try dbQueue.write { db in
            try db.execute(sql: "CREATE TABLE item (value TEXT NOT NULL)")
        }
        return dbQueue
    }
}

@Suite
struct GRDBSnapshotTestingAsyncTests {
    @Test
    func asyncReaderCaptureUsesAnIsolatedRead() async throws {
        let dbQueue = try DatabaseQueue()
        try await dbQueue.write { db in
            try db.execute(sql: "CREATE TABLE item (value TEXT NOT NULL)")
            try db.execute(sql: "INSERT INTO item (value) VALUES ('async read')")
        }

        let content = try await dbQueue.read { db in
            try db.captureDumpContent()
        }

        #expect(content.contains("async read"))
    }
}
