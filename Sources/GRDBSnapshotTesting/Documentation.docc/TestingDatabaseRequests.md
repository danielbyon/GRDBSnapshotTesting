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
    assertSnapshot(of: requestContent, as: .lines)

    let sqlRequest: SQLRequest<Player> = "SELECT * FROM player ORDER BY id"
    let sqlContent = try dbQueue.read { db in
        try db.captureDump(request: sqlRequest)
    }
    assertSnapshot(of: sqlContent, as: .lines)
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

Raw [`SQL`](https://swiftpackageindex.com/groue/grdb.swift/documentation/grdb/sql) literals are also supported:

```swift
func test_sql() throws {
    let dbQueue = try makeMyDatabase()
    let content = try dbQueue.read { db in
        try db.captureDump(sql: "SELECT * FROM player ORDER BY id")
    }
    assertSnapshot(of: content, as: .lines)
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
    assertSnapshot(of: content, as: .lines)
}
```

Reliable snapshots need a well-defined row order. GRDB query-interface requests that conform to `OrderedRequest` receive stable ordering from `captureDump(request:)`. For SQL requests, add an explicit order:

```swift
let unordered: SQLRequest<Player> = "SELECT * FROM player"
let unorderedContent = try dbQueue.read { db in
    try db.captureDump(request: unordered)
}
assertSnapshot(of: unorderedContent, as: .lines)

let ordered: SQLRequest<Player> = "SELECT * FROM player ORDER BY id"
let orderedContent = try dbQueue.read { db in
    try db.captureDump(request: ordered)
}
assertSnapshot(of: orderedContent, as: .lines)
```

## Topics

### Request testing

- ``GRDB/Database/captureDump(request:format:)``
- ``GRDB/Database/captureDump(sql:format:)``
