# GRDBSnapshotTesting

**The snapshot testing library for GRDB**

**Requirements**: iOS 13.0+ / macOS 10.15+ / tvOS 13.0+ / watchOS 7.0+ • Swift 6.1+ / Xcode 16.4+

📖 **[Documentation]**

---

This package captures GRDB database content and request results for snapshot tests.

Capture a dump before calling SnapshotTesting. Database and format errors then propagate from the capture call, before a recording mode can write a reference.

Set SnapshotTesting's `record:` parameter on the assertion to choose how references are recorded. Capture methods return strings and do not take a recording parameter.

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
        assertInlineSnapshot(of: content, as: .lines) {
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
        assertSnapshot(of: content, as: .lines)
    }

    func test_request() throws {
        let dbQueue = try makeMyDatabase()
        let content = try dbQueue.read { db in
            try db.captureDump(request: Player.all())
        }
        assertSnapshot(of: content, as: .lines)
    }

    func test_sql() throws {
        let dbQueue = try makeMyDatabase()
        let content = try dbQueue.read { db in
            try db.captureDump(sql: "SELECT * FROM player ORDER BY id")
        }
        assertSnapshot(of: content, as: .lines)
    }
}
```

[GRDB]: http://github.com/groue/GRDB.swift
[SnapshotTesting]: https://github.com/pointfreeco/swift-snapshot-testing
[Documentation]: https://swiftpackageindex.com/groue/GRDBSnapshotTesting/documentation
