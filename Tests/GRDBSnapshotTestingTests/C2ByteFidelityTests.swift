import Foundation
import GRDB
import GRDBSnapshotTesting
import SnapshotTesting
import XCTest

final class C2ByteFidelityTests: XCTestCase {
    func testEmbeddedNULTextKeepsItsBytesAndItsSQLiteType() throws {
        let dbQueue = try DatabaseQueue()
        let lookalike = "TEXT(X'6162630078')"
        let values = ["abc", "abc\0x", "abc\0y", lookalike]
        try dbQueue.write { db in
            try db.execute(sql: "CREATE TABLE nul_values (text_value TEXT NOT NULL, blob_value BLOB NOT NULL)")
            for value in values {
                try db.execute(
                    sql: "INSERT INTO nul_values (text_value, blob_value) VALUES (?, ?)",
                    arguments: [value, Data(value.utf8)])
            }
        }

        // This reproduces the former formatter's value step, which sent each TEXT value to SQLite QUOTE.
        let oldQuotedValues = try dbQueue.read { db -> [String?] in
            let statement = try db.makeStatement(sql: "SELECT QUOTE(?)")
            return try values.map { value in
                try String.fetchOne(statement, arguments: [value])
            }
        }
        let content = try dbQueue.read { db in
            try db.captureDump(sql: "SELECT text_value, blob_value FROM nul_values ORDER BY rowid")
        }

        XCTAssertEqual(oldQuotedValues, [
            "'abc'",
            "'abc'",
            "'abc'",
            "'TEXT(X''6162630078'')'",
        ])
        XCTAssertTrue(content.contains("- text_value: 'abc'\n  blob_value: X'616263'"))
        let nulTextDump = "- text_value: TEXT(X'6162630078')\n  blob_value: X'6162630078'"
        let lookalikeDump = "- text_value: 'TEXT(X''6162630078'')'\n  blob_value: X'54455854285827363136323633303037382729'"
        XCTAssertTrue(content.contains(nulTextDump))
        XCTAssertTrue(content.contains(lookalikeDump))
        XCTAssertNotEqual(nulTextDump, lookalikeDump)
        XCTAssertTrue(content.contains("- text_value: TEXT(X'6162630079')\n  blob_value: X'6162630079'"))
    }

    func testEmptyValuesNullAndNumericStorageTypesKeepDistinctDumpForms() throws {
        let dbQueue = try DatabaseQueue()
        let content = try dbQueue.read { db in
            try db.captureDump(sql: """
                SELECT
                    '' AS empty_text,
                    X'' AS empty_blob,
                    NULL AS null_value,
                    1 AS integer_value,
                    1.0 AS real_value,
                    1.7976931348623157e308 AS positive_extreme,
                    -1.7976931348623157e308 AS negative_extreme,
                    typeof('') AS empty_text_type,
                    typeof(X'') AS empty_blob_type,
                    typeof(NULL) AS null_type,
                    typeof(1) AS integer_type,
                    typeof(1.0) AS real_type,
                    typeof(1.7976931348623157e308) AS positive_extreme_type,
                    typeof(-1.7976931348623157e308) AS negative_extreme_type
                """)
        }
        let extremeQuotes = try dbQueue.read { db in
            (
                try XCTUnwrap(String.fetchOne(db, sql: "SELECT QUOTE(1.7976931348623157e308)")),
                try XCTUnwrap(String.fetchOne(db, sql: "SELECT QUOTE(-1.7976931348623157e308)")))
        }

        for expectedLine in [
            "- empty_text: ''",
            "  empty_blob: X''",
            "  null_value: NULL",
            "  integer_value: 1",
            "  real_value: 1.0",
            "  empty_text_type: 'text'",
            "  empty_blob_type: 'blob'",
            "  null_type: 'null'",
            "  integer_type: 'integer'",
            "  real_type: 'real'",
            "  positive_extreme: \(extremeQuotes.0)",
            "  negative_extreme: \(extremeQuotes.1)",
            "  positive_extreme_type: 'real'",
            "  negative_extreme_type: 'real'",
        ] {
            XCTAssertTrue(content.contains(expectedLine), "Missing dump line: \(expectedLine)")
        }
    }

    func testExceptionalColumnLabelsCannotCollideWithAdjacentLines() throws {
        let dbQueue = try DatabaseQueue()
        let simple = try capture(dbQueue, sql: "SELECT 'x' AS a, 'y' AS b")
        let multiline = try capture(dbQueue, sql: "SELECT 'y' AS [a: 'x'\n  b]")
        let reserved = try capture(
            dbQueue,
            sql: "SELECT 'value' AS \"@{label}\"")
        let lineSeparatorLabel = "line\u{2028}break"
        let lineSeparator = try capture(
            dbQueue,
            sql: "SELECT 'value' AS \"\(lineSeparatorLabel)\"")
        let multilineLabel = encodedLabel("a: 'x'\n  b")
        let reservedLabel = encodedLabel("@{label}")
        let encodedLineSeparatorLabel = encodedLabel(lineSeparatorLabel)
        let legacyLabel = "a: 'x'\n  b"
        // The former format wrote raw labels before the quoted value, so these queries had identical output.
        let legacySimple = "- a: 'x'\n  b: 'y'\n"
        let legacyMultiline = "- \(legacyLabel): 'y'\n"
        let hiddenAliases = try capture(
            dbQueue,
            sql: "SELECT 1 AS grdb_one, 2 AS grdb_two, 3 AS Grdb_visible")
        let changedHiddenAliases = try capture(
            dbQueue,
            sql: "SELECT 99 AS grdb_one, -8 AS grdb_two, 3 AS Grdb_visible")

        XCTAssertEqual(simple, legacySimple)
        XCTAssertEqual(legacySimple, legacyMultiline)
        XCTAssertNotEqual(simple, multiline)
        XCTAssertTrue(multiline.contains("- \(multilineLabel): 'y'"))
        XCTAssertTrue(reserved.contains("- \(reservedLabel): 'value'"))
        XCTAssertTrue(lineSeparator.contains("- \(encodedLineSeparatorLabel): 'value'"))
        XCTAssertEqual(hiddenAliases, "- Grdb_visible: 3\n")
        XCTAssertEqual(changedHiddenAliases, hiddenAliases)
    }

    func testCanonicalUnicodeDifferencesReachTheByteAwareDiff() throws {
        let ordinaryExpected = "first\nsecond\n"
        let ordinaryActual = "first\nchanged\n"
        let nativeDifference = try XCTUnwrap(
            Snapshotting<String, String>.lines.diffing.diffV2(ordinaryExpected, ordinaryActual))
        let dumpDifference = try XCTUnwrap(
            Snapshotting<String, String>.grdbDump.diffing.diffV2(ordinaryExpected, ordinaryActual))
        XCTAssertEqual(dumpDifference.0, nativeDifference.0)
        XCTAssertEqual(dumpDifference.1.count, nativeDifference.1.count)

        let composed = String(decoding: [0xC3, 0xA9], as: UTF8.self)
        let decomposed = String(decoding: [0x65, 0xCC, 0x81], as: UTF8.self)
        XCTAssertEqual(composed, decomposed)
        XCTAssertNotEqual(Array(composed.utf8), Array(decomposed.utf8))

        let dbQueue = try DatabaseQueue()
        try dbQueue.write { db in
            try db.execute(sql: "CREATE TABLE item (id INTEGER PRIMARY KEY, value TEXT NOT NULL COLLATE BINARY)")
            try db.execute(sql: "INSERT INTO item (value) VALUES (?)", arguments: [composed])
            try db.execute(sql: "INSERT INTO item (value) VALUES (?)", arguments: [decomposed])
        }
        let first = try capture(dbQueue, sql: "SELECT value FROM item WHERE id = 1")
        let second = try capture(dbQueue, sql: "SELECT value FROM item WHERE id = 2")

        XCTAssertEqual(first, second)
        XCTAssertNil(Snapshotting<String, String>.lines.diffing.diffV2(first, second))
        let difference = try XCTUnwrap(
            Snapshotting<String, String>.grdbDump.diffing.diffV2(first, second))
        XCTAssertTrue(difference.0.contains("UTF-8 differs at byte"))
        XCTAssertTrue(difference.0.contains("expected 0xC3, actual 0x65"))

        let composedSchema = try schemaDump(defaultValue: composed)
        let decomposedSchema = try schemaDump(defaultValue: decomposed)
        XCTAssertEqual(composedSchema, decomposedSchema)
        XCTAssertNil(Snapshotting<String, String>.lines.diffing.diffV2(composedSchema, decomposedSchema))
        XCTAssertNotNil(Snapshotting<String, String>.grdbDump.diffing.diffV2(composedSchema, decomposedSchema))
    }

    func testByteOnlyDifferencesFollowEveryFileRecordingMode() throws {
        let composed = String(decoding: [0xC3, 0xA9], as: UTF8.self)
        let decomposed = String(decoding: [0x65, 0xCC, 0x81], as: UTF8.self)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let modes: [(String, SnapshotTestingConfiguration.Record)] = [
            ("never", .never),
            ("missing", .missing),
            ("failed", .failed),
            ("all", .all),
        ]

        for (name, mode) in modes {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            let testName = "byteOnlyDifference_\(name)_\(UUID().uuidString)"
            _ = verifySnapshot(
                of: composed,
                as: .grdbDump,
                named: "database",
                record: .all,
                snapshotDirectory: directory.path,
                testName: testName)
            let files = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil)
            let reference = try XCTUnwrap(files.first)
            let originalData = try Data(contentsOf: reference)
            XCTAssertEqual(originalData, Data(composed.utf8))

            let diagnostic = try XCTUnwrap(verifySnapshot(
                of: decomposed,
                as: .grdbDump,
                named: "database",
                record: mode,
                snapshotDirectory: directory.path,
                testName: testName))
            if name == "all" {
                XCTAssertTrue(diagnostic.contains("Record mode is on"))
            } else if name == "failed" {
                XCTAssertTrue(diagnostic.contains("automatically recorded"))
            } else {
                XCTAssertTrue(diagnostic.contains("does not match reference"), "\(name): \(diagnostic)")
            }

            let expectedData = (name == "all" || name == "failed")
                ? Data(decomposed.utf8)
                : originalData
            XCTAssertEqual(try Data(contentsOf: reference), expectedData)
        }
    }

    func testUncachedByteDistinctLiteralRequestsPreserveComposedFirstOrder() throws {
        let composed = String(decoding: [0xC3, 0xA9], as: UTF8.self)
        let decomposed = String(decoding: [0x65, 0xCC, 0x81], as: UTF8.self)
        let dbQueue = try makeCacheDatabase(composed: composed, decomposed: decomposed)
        let dumps = try captureUncachedLiteralRequests(
            dbQueue,
            values: [composed, decomposed, composed])

        XCTAssertEqual(dumps, ["- id: 1\n", "- id: 2\n", "- id: 1\n"])
        XCTAssertEqual(dumps[0], dumps[2])
    }

    func testUncachedByteDistinctLiteralRequestsPreserveDecomposedFirstOrder() throws {
        let composed = String(decoding: [0xC3, 0xA9], as: UTF8.self)
        let decomposed = String(decoding: [0x65, 0xCC, 0x81], as: UTF8.self)
        let dbQueue = try makeCacheDatabase(composed: composed, decomposed: decomposed)
        let dumps = try captureUncachedLiteralRequests(
            dbQueue,
            values: [decomposed, composed, decomposed])

        XCTAssertEqual(dumps, ["- id: 2\n", "- id: 1\n", "- id: 2\n"])
        XCTAssertEqual(dumps[0], dumps[2])
    }

    func testBoundUnicodeArgumentsPreserveRowsAndReachByteAwareComparator() throws {
        let composed = String(decoding: [0xC3, 0xA9], as: UTF8.self)
        let decomposed = String(decoding: [0x65, 0xCC, 0x81], as: UTF8.self)
        let dbQueue = try makeCacheDatabase(composed: composed, decomposed: decomposed)
        let values = [composed, decomposed, composed]

        let idDumps = try dbQueue.read { db in
            try values.map { value in
                try db.captureDump(request: SQLRequest<Int>(
                    sql: "SELECT id FROM item WHERE value = ? COLLATE BINARY",
                    arguments: [value],
                    cached: true))
            }
        }
        XCTAssertEqual(idDumps, ["- id: 1\n", "- id: 2\n", "- id: 1\n"])

        let valueDumps = try dbQueue.read { db in
            try values.map { value in
                try db.captureDump(request: SQLRequest<String>(
                    sql: "SELECT value FROM item WHERE value = ? COLLATE BINARY",
                    arguments: [value],
                    cached: true))
            }
        }
        XCTAssertEqual(valueDumps[0], valueDumps[1])
        XCTAssertEqual(valueDumps[0], valueDumps[2])
        XCTAssertNotEqual(Array(valueDumps[0].utf8), Array(valueDumps[1].utf8))
        XCTAssertNil(Snapshotting<String, String>.lines.diffing.diffV2(valueDumps[0], valueDumps[1]))
        let difference = try XCTUnwrap(
            Snapshotting<String, String>.grdbDump.diffing.diffV2(valueDumps[0], valueDumps[1]))
        XCTAssertTrue(difference.0.contains("UTF-8 differs at byte"))
    }

    private func captureUncachedLiteralRequests(
        _ dbQueue: DatabaseQueue,
        values: [String]
    ) throws -> [String] {
        try dbQueue.read { db in
            try values.map { value in
                try db.captureDump(request: SQLRequest<Int>(
                    sql: rowIDSQL(value),
                    cached: false))
            }
        }
    }

    func testSchemaOnlyUnicodeDifferencesReachTheByteAwareDiff() throws {
        let composed = String(decoding: [0xC3, 0xA9], as: UTF8.self)
        let decomposed = String(decoding: [0x65, 0xCC, 0x81], as: UTF8.self)

        let expected = try schemaOnlyDump(defaultValue: composed)
        let actual = try schemaOnlyDump(defaultValue: decomposed)

        XCTAssertEqual(expected, actual)
        XCTAssertNotEqual(Array(expected.utf8), Array(actual.utf8))
        XCTAssertNil(Snapshotting<String, String>.grdbDump.diffing.diffV2(expected, expected))
        XCTAssertNil(Snapshotting<String, String>.lines.diffing.diffV2(expected, actual))

        let difference = try XCTUnwrap(
            Snapshotting<String, String>.grdbDump.diffing.diffV2(expected, actual))
        XCTAssertTrue(difference.0.contains("UTF-8 differs at byte"))
        XCTAssertTrue(difference.0.contains("expected 0xC3, actual 0x65"))
    }

    private func capture(_ dbQueue: DatabaseQueue, sql: String) throws -> String {
        try dbQueue.read { db in try db.captureDump(sql: SQL(sql: sql)) }
    }

    private func encodedLabel(_ label: String) -> String {
        "@{" + label.utf8.map { String(format: "%02X", Int($0)) }.joined() + "}"
    }

    private func schemaDump(defaultValue: String) throws -> String {
        let dbQueue = try DatabaseQueue()
        try dbQueue.write { db in
            try db.execute(sql: "CREATE TABLE sample (value TEXT DEFAULT '\(defaultValue)')")
        }
        return try dbQueue.captureDumpContent()
    }

    private func schemaOnlyDump(defaultValue: String) throws -> String {
        let dbQueue = try DatabaseQueue()
        try dbQueue.write { db in
            try db.execute(sql: "CREATE TABLE sample (value TEXT DEFAULT '\(defaultValue)')")
        }
        return try dbQueue.captureDumpSchema()
    }

    private func makeCacheDatabase(composed: String, decomposed: String) throws -> DatabaseQueue {
        let dbQueue = try DatabaseQueue()
        try dbQueue.write { db in
            try db.execute(sql: "CREATE TABLE item (id INTEGER PRIMARY KEY, value TEXT NOT NULL COLLATE BINARY)")
            try db.execute(sql: "INSERT INTO item (value) VALUES (?)", arguments: [composed])
            try db.execute(sql: "INSERT INTO item (value) VALUES (?)", arguments: [decomposed])
        }
        return dbQueue
    }

    private func rowIDSQL(_ value: String) -> String {
        "SELECT id FROM item WHERE value = '\(value)' COLLATE BINARY"
    }

    private func parsedRowIDs(_ content: String) -> [Int] {
        content.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("- id: ") else { return nil }
            return Int(line.dropFirst("- id: ".count))
        }
    }
}
