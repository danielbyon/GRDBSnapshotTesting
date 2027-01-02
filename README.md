# GRDBSnapshotTesting

**The snapshot testing library for GRDB**

**Minimum dependencies**: GRDB 7.12.1 / SnapshotTesting 1.19.7

**CI-tested toolchains**: Swift 6.1 with Xcode 16.4 (SwiftPM) and Xcode 27.3 RC (native macOS).

**Declared deployment targets**: iOS 13.0+ / macOS 10.15+ / tvOS 13.0+ / watchOS 7.0+. CI runs on macOS only; iOS, tvOS and watchOS are not tested.

📖 **[Documentation]**

---

This package captures GRDB database schemas, table content, and request results for snapshot tests.

Capture a dump before calling SnapshotTesting. Database and format errors then propagate from the capture call, before a recording mode can write a reference.

Use `as: .grdbDump` for dump snapshots. It compares UTF-8 bytes and keeps SnapshotTesting's native line diff for ordinary text changes.

Set SnapshotTesting's `record:` parameter on the assertion to choose how references are recorded. Capture methods return strings and do not take a recording parameter.

On GRDB 7.12.1, byte-distinct but canonically equivalent SQL text can collide in the statement cache. Keep such `SQLRequest` values `cached: false` (the default) and bind changing values as arguments. Set `cached: false` before adapting or type-erasing a request. See the [request guide](Sources/GRDBSnapshotTesting/Documentation.docc/TestingDatabaseRequests.md#unicode-sql-literals-and-statement-caching), [issue #10](https://github.com/danielbyon/GRDBSnapshotTesting/issues/10), and [upstream GRDB PR #1935](https://github.com/groue/GRDB.swift/pull/1935).

## Usage

```swift
import GRDB
import GRDBSnapshotTesting
import InlineSnapshotTesting
import XCTest

class MyDatabaseTests: XCTestCase {
    func test_full_database_content() throws {
        let dbQueue = try makeMyDatabase()
        let content = try dbQueue.captureDumpContent()
        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            sqlite_master
            CREATE TABLE player (
              id INTEGER PRIMARY KEY,
              name TEXT NOT NULL,
              score INTEGER NOT NULL);

            player
            - id: 1
              name: 'Arthur'
              score: 500
            - id: 2
              name: 'Barbara'
              score: 1000
            """
        }
    }

    func test_tables() throws {
        let dbQueue = try makeMyDatabase()
        let content = try dbQueue.captureDumpTables(["player", "team"])
        assertSnapshot(of: content, as: .grdbDump)
    }

    func test_request() throws {
        let dbQueue = try makeMyDatabase()
        let content = try dbQueue.read { db in
            try db.captureDump(request: Player.all())
        }
        assertSnapshot(of: content, as: .grdbDump)
    }

    func test_sql() throws {
        let dbQueue = try makeMyDatabase()
        let content = try dbQueue.read { db in
            try db.captureDump(sql: "SELECT * FROM player ORDER BY id")
        }
        assertSnapshot(of: content, as: .grdbDump)
    }
}
```

[GRDB]: http://github.com/groue/GRDB.swift
[SnapshotTesting]: https://github.com/pointfreeco/swift-snapshot-testing
[Documentation]: https://swiftpackageindex.com/groue/GRDBSnapshotTesting/documentation
