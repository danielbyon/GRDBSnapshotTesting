# Testing Database Requests

Test the results of database requests.

## Overview

Requests are values that conform to [`GRDB.FetchRequest`](https://swiftpackageindex.com/groue/grdb.swift/documentation/grdb/fetchrequest), such as [`QueryInterfaceRequest`](https://swiftpackageindex.com/groue/grdb.swift/documentation/grdb/queryinterfacerequest) and [`SQLRequest`](https://swiftpackageindex.com/groue/grdb.swift/documentation/grdb/fetchrequest).

Capture request results inside a database read, then assert on the returned string:

```swift
func test_specific_request_content() throws {
    let dbQueue = try makeMyDatabase()

    let request = Player.all()
    let requestContent = try dbQueue.read { db in
        try db.captureDump(request: request)
    }
    assertSnapshot(of: requestContent, as: .grdbDump)

    let sqlRequest: SQLRequest<Player> = "SELECT * FROM player ORDER BY id"
    let sqlContent = try dbQueue.read { db in
        try db.captureDump(request: sqlRequest)
    }
    assertSnapshot(of: sqlContent, as: .grdbDump)
}
```

Both requests above could produce:

```
- id: 1
  name: 'Arthur'
  score: 500
- id: 2
  name: 'Barbara'
  score: 1000
```

## Unicode SQL literals and statement caching

On GRDB 7.12.1, SQL strings with canonically equivalent but byte-distinct Unicode can map to the same statement-cache key. If you pass those strings in `SQLRequest` values, keep the requests `cached: false`, which is the default. Bind changing values as arguments so the SQL text stays the same:

```swift
let name = "O'Reilly"
let request = SQLRequest<Player>(
    sql: "SELECT * FROM player WHERE name = ?",
    arguments: [name],
    cached: false)
```

Set `cached: false` when creating the `SQLRequest`, before adapting it or passing it through a type-erasing wrapper. `captureDump(request:)` passes the request to GRDB without changing its cache setting. The `.grdbDump` comparator cannot correct a row selected incorrectly by GRDB's statement cache.

This limitation is tracked in [GRDBSnapshotTesting issue #10](https://github.com/danielbyon/GRDBSnapshotTesting/issues/10). The proposed upstream fix is tracked in [GRDB PR #1935](https://github.com/groue/GRDB.swift/pull/1935).

The `.grdbDump` strategy compares request dumps by UTF-8 bytes and keeps SnapshotTesting's native line diff for ordinary text changes.

Raw [`SQL`](https://swiftpackageindex.com/groue/grdb.swift/documentation/grdb/sql) literals are also supported:

```swift
func test_sql() throws {
    let dbQueue = try makeMyDatabase()
    let content = try dbQueue.read { db in
        try db.captureDump(sql: "SELECT * FROM player ORDER BY id")
    }
    assertSnapshot(of: content, as: .grdbDump)
}
```

A SQL literal can contain multiple statements separated by semicolons. The capture runs on the connection supplied by the caller, so any writes remain part of the caller's transaction:

```swift
func test_sql() throws {
    let dbQueue = try DatabaseQueue()
    let sql: SQL = """
        CREATE TABLE player(id, name, score);
        INSERT INTO player VALUES (1, 'Arthur', 1000);
        INSERT INTO player VALUES (2, 'Barbara', 500);
        SELECT * FROM player ORDER BY name;
        SELECT MAX(score) AS maxScore FROM player;
        """
    let content = try dbQueue.write { db in
        try db.captureDump(sql: sql)
    }
    assertSnapshot(of: content, as: .grdbDump)
}
```

Reliable snapshots need a well-defined row order. GRDB query-interface requests that conform to `OrderedRequest` receive stable ordering from `captureDump(request:)`. For SQL requests, add an explicit order:

```swift
let unordered: SQLRequest<Player> = "SELECT * FROM player"
let unorderedContent = try dbQueue.read { db in
    try db.captureDump(request: unordered)
}
assertSnapshot(of: unorderedContent, as: .grdbDump)

let ordered: SQLRequest<Player> = "SELECT * FROM player ORDER BY id"
let orderedContent = try dbQueue.read { db in
    try db.captureDump(request: ordered)
}
assertSnapshot(of: orderedContent, as: .grdbDump)
```

## Topics

### Request testing

- ``GRDB/Database/captureDump(request:format:)``
- ``GRDB/Database/captureDump(sql:format:)``
