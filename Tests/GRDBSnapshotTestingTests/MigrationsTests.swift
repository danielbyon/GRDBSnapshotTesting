import GRDB
import GRDBSnapshotTesting
import InlineSnapshotTesting
import SnapshotTesting
import XCTest

// Test that users can use fixture in order to test their migrations,
// as documented.
final class MigrationsTests: XCTestCase {
    private var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        
        migrator.registerMigration("v1") { db in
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
        }
        
        migrator.registerMigration("v2") { db in
            try db.alter(table: "player") { t in
                t.add(column: "score", .integer).notNull().defaults(to: 0)
            }
        }
        
        return migrator
    }
    
    func test_migrate_empty_v1_to_v2() throws {
        // Given a copy of the database_v1_empty.sqlite fixture
        let path = try XCTUnwrap(Bundle.module.path(
            forResource: "database_v1_empty",
            ofType: "sqlite",
            inDirectory: "Fixtures"))
        let dbQueue = try DatabaseQueue.inMemoryCopy(fromPath: path)
        
        // When it is migrated to v2,
        try migrator.migrate(dbQueue, upTo: "v2")
        
        // Then it contains the expected content.
        let content = try dbQueue.captureDumpContent()
        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            sqlite_master
            CREATE TABLE "player" ("id" INTEGER PRIMARY KEY AUTOINCREMENT, "teamId" TEXT REFERENCES "team"("id"), "name" TEXT NOT NULL, "score" INTEGER NOT NULL DEFAULT 0);
            CREATE INDEX "player_on_teamId" ON "player"("teamId");
            CREATE TABLE "team" ("id" TEXT PRIMARY KEY NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL);

            player

            team

            """
        }
    }


    func test_migrate_populated_v1_to_v2() throws {
        // Given a copy of the database_v1_populated.sqlite fixture
        let path = try XCTUnwrap(Bundle.module.path(
            forResource: "database_v1_populated",
            ofType: "sqlite",
            inDirectory: "Fixtures"))
        let dbQueue = try DatabaseQueue.inMemoryCopy(fromPath: path)
        
        // When it is migrated to v2,
        try migrator.migrate(dbQueue, upTo: "v2")
        
        // Then it contains the expected content.
        let content = try dbQueue.captureDumpContent()
        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            sqlite_master
            CREATE TABLE "player" ("id" INTEGER PRIMARY KEY AUTOINCREMENT, "teamId" TEXT REFERENCES "team"("id"), "name" TEXT NOT NULL, "score" INTEGER NOT NULL DEFAULT 0);
            CREATE INDEX "player_on_teamId" ON "player"("teamId");
            CREATE TABLE "team" ("id" TEXT PRIMARY KEY NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL);

            player
            - id: 1
              teamId: 'FRA'
              name: 'Antoine Dupond'
              score: 0
            - id: 2
              teamId: 'ENG'
              name: 'Owen Farrell'
              score: 0
            - id: 3
              teamId: NULL
              name: 'Tartempion'
              score: 0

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
    
    func test_that_migration_v1_is_never_modified() throws {
        let dbQueue = try DatabaseQueue()
        try migrator.migrate(dbQueue, upTo: "v1")
        let content = try dbQueue.captureDumpContent()
        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            sqlite_master
            CREATE TABLE "player" ("id" INTEGER PRIMARY KEY AUTOINCREMENT, "teamId" TEXT REFERENCES "team"("id"), "name" TEXT NOT NULL);
            CREATE INDEX "player_on_teamId" ON "player"("teamId");
            CREATE TABLE "team" ("id" TEXT PRIMARY KEY NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL);

            player

            team

            """
        }
    }
    
    func test_schema_dump_includes_schema_objects_without_rows() throws {
        let dbQueue = try DatabaseQueue()
        try dbQueue.write { db in
            try db.execute(sql: "CREATE TABLE item (id INTEGER PRIMARY KEY, value TEXT NOT NULL)")
            try db.execute(sql: "CREATE INDEX item_on_value ON item(value)")
            try db.execute(sql: "CREATE VIEW item_view AS SELECT id, value FROM item")
            try db.execute(sql: """
                CREATE TRIGGER item_after_insert
                AFTER INSERT ON item
                BEGIN
                    SELECT NEW.id;
                END;
                """)
            try db.execute(sql: "INSERT INTO item (value) VALUES ('row-only marker')")
        }

        let schema = try dbQueue.captureDumpSchema()

        XCTAssertTrue(schema.contains("CREATE TABLE item"))
        XCTAssertTrue(schema.contains("CREATE INDEX item_on_value"))
        XCTAssertTrue(schema.contains("CREATE VIEW item_view"))
        XCTAssertTrue(schema.contains("CREATE TRIGGER item_after_insert"))
        XCTAssertFalse(schema.contains("row-only marker"))
    }

    func test_schema_dump_is_unchanged_by_table_rows() throws {
        let emptySchema = try migratedSchema(fromFixture: "database_v1_empty")
        let populatedSchema = try migratedSchema(fromFixture: "database_v1_populated")

        XCTAssertEqual(Array(emptySchema.utf8), Array(populatedSchema.utf8))
    }

    func test_schema_dump_detects_migration_ddl_changes() throws {
        let dbQueue = try DatabaseQueue()
        try migrator.migrate(dbQueue, upTo: "v1")
        let v1Schema = try dbQueue.captureDumpSchema()

        try migrator.migrate(dbQueue, upTo: "v2")
        let v2Schema = try dbQueue.captureDumpSchema()

        XCTAssertNotNil(
            Snapshotting<String, String>.grdbDump.diffing.diffV2(v1Schema, v2Schema))
    }

    func test_schema_dump_uses_uncommitted_caller_transaction() throws {
        let dbQueue = try DatabaseQueue()

        try dbQueue.write { db in
            try db.execute(sql: "CREATE TABLE pending_schema (id INTEGER PRIMARY KEY)")
            let schema = try db.captureDumpSchema()
            XCTAssertTrue(schema.contains("CREATE TABLE pending_schema"))
        }
    }

    private func migratedSchema(fromFixture fixtureName: String) throws -> String {
        let path = try XCTUnwrap(Bundle.module.path(
            forResource: fixtureName,
            ofType: "sqlite",
            inDirectory: "Fixtures"))
        let dbQueue = try DatabaseQueue.inMemoryCopy(fromPath: path)
        try migrator.migrate(dbQueue, upTo: "v2")
        return try dbQueue.captureDumpSchema()
    }

    func test_that_migration_v2_is_never_modified() throws {
        let dbQueue = try DatabaseQueue()
        try migrator.migrate(dbQueue, upTo: "v2")
        let content = try dbQueue.captureDumpContent()
        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            sqlite_master
            CREATE TABLE "player" ("id" INTEGER PRIMARY KEY AUTOINCREMENT, "teamId" TEXT REFERENCES "team"("id"), "name" TEXT NOT NULL, "score" INTEGER NOT NULL DEFAULT 0);
            CREATE INDEX "player_on_teamId" ON "player"("teamId");
            CREATE TABLE "team" ("id" TEXT PRIMARY KEY NOT NULL, "name" TEXT NOT NULL, "color" TEXT NOT NULL);

            player

            team

            """
        }
    }
}
