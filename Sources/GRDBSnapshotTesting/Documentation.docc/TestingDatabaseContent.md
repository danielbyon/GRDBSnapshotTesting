# Testing Database Content

Test the database schema, the content of database tables, and migrations.

## Overview

Testing the database content provides a few guarantees. For example:

- Test that a fresh installation of your application successfully creates a database in the expected format.
- Test that a specific migration performs the expected modifications on particular database fixtures.
- Test that migrations follow the golden rule of migrations, which is that they are never modified once they have been released on users' devices.

This article explores how GRDBSnapshotTesting helps addressing those use cases. 

If you are not familiar with migrations and how they help your application evolve its database schema over time, see the [Migrations] guide.

Use a `DatabaseReader` capture method when no database access is active; it performs one isolated read. Inside an existing read or write closure, call the matching `Database` method with its supplied connection so the capture uses that transaction, including its uncommitted changes.

Use `as: .grdbDump` for database dump snapshots. It compares UTF-8 bytes and keeps SnapshotTesting's native line diff for ordinary text changes. Embedded-NUL text is shown as `TEXT(X'...')`, while BLOB values keep their `X'...'` form. Labels containing `: ` or a newline, and labels starting with `@{`, are encoded as uppercase UTF-8 hex inside `@{...}` so they cannot be confused with neighboring dump lines.

Inline snapshot source updates use Swift string equality. They can skip a rewrite when two canonically equivalent strings have different UTF-8 bytes. For byte-only changes, review the reported difference and update the inline reference explicitly, or use a file-based snapshot.

### Testing a database schema

`captureDumpSchema()` returns GRDB's schema dump without reading table rows. It includes the table, index, view, and trigger definitions selected by GRDB.

```swift
let schema = try dbQueue.captureDumpSchema()
assertSnapshot(of: schema, as: .grdbDump)
```

The `DatabaseReader` method performs one isolated read. Inside an existing read or write closure, call `db.captureDumpSchema()` to use the supplied connection and its transaction.

### Testing a fresh install

On the fresh install of an application, the database is frequently created somewhere on disk, and populated with the needed database tables.

It is delicate to write tests that depend on a specific location on disk, because this shared location prevents tests from running independently, or in parallel. To avoid this problem, run tests on a temporary database, such as an in-memory database, as below:       

```swift
import XCTest
import GRDB
import GRDBSnapshotTesting
import SnapshotTesting

final class MyDatabaseTests: XCTestCase {
    var migrator: DatabaseMigrator { 
        // Return the DatabaseMigrator for your database
    }

    func test_migrate_empty_database_to_latest_version() throws {
        // Given an empty and temporary in-memory database,
        let dbQueue = try DatabaseQueue()

        // When it is migrated to the latest version,
        try migrator.migrate(dbQueue)
        
        // Then it contains the expected schema and content.
        let content = try dbQueue.captureDumpContent()
        assertSnapshot(of: content, as: .grdbDump)
    }
}
```

### Testing a specific migration

Some migrations create a strong need for a testing. They sometimes perform dangerous operations on user data, with a risk of data loss or corruption.

To tests a specific migration, you can test its effect on a database [fixture](https://en.wikipedia.org/wiki/Test_fixture), such as a resource in your test bundle, as below:

```swift
import XCTest
import GRDB
import GRDBSnapshotTesting
import SnapshotTesting

final class MyDatabaseMigrationsTests: XCTestCase {
    var migrator: DatabaseMigrator { 
        // Return the DatabaseMigrator for your database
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
        assertSnapshot(of: content, as: .grdbDump)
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
        assertSnapshot(of: content, as: .grdbDump)
    }
}
```

In the example above, fixtures are stored in a "MyPackage/Tests/MyDatabaseTests/Fixture" resource directory of a test target:

```swift
// Package.swift:
.testTarget(
    name: "MyDatabaseTests",
    dependencies: [
        "MyDatabase",
        .product(name: "GRDB", package: "GRDB.swift"),
        .product(name: "GRDBSnapshotTesting", package: "GRDBSnapshotTesting"),
        .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
    ],
    exclude: ["__Snapshots__"],
    resources: [.copy("Fixtures")]
)
```

### Testing the golden rule of migrations

The "golden rule of migrations" is that a migration is never modified once it has been released on users' devices. It is this rule that makes sure that any specific version of the database schema has a clear and unique meaning, and that no user device contains a variation that could break expectations.

This rule can be enforced with tests, as below:

```swift
import XCTest
import GRDB
import GRDBSnapshotTesting
import SnapshotTesting

final class MyDatabaseMigrationsTests: XCTestCase {
    var migrator: DatabaseMigrator { 
        // Return the DatabaseMigrator for your database
    }

    func test_that_migration_v1_is_never_modified() throws {
        let dbQueue = try DatabaseQueue()
        try migrator.migrate(dbQueue, upTo: "v1")
        let content = try dbQueue.captureDumpContent()
        assertSnapshot(of: content, as: .grdbDump)
    }
    
    func test_that_migration_v2_is_never_modified() throws {
        let dbQueue = try DatabaseQueue()
        try migrator.migrate(dbQueue, upTo: "v2")
        let content = try dbQueue.captureDumpContent()
        assertSnapshot(of: content, as: .grdbDump)
    }

    // Add below tests for future migrations.
}
```

### How to deal with modifications to the latest migration

The latest migration is frequently modified when you are developing an application feature. Those modifications will make some snapshot tests fail.

In this situation, the recommended technique is to use [`XCTExpectFailure`](https://developer.apple.com/documentation/xctest/3727245-xctexpectfailure).

At the moment of the release, you will look for expected failures in the Xcode test reports. Remove the `XCTExpectFailure` line, and record the definitive snapshots. From now on, all undesired modifications to the latest migration will be detected.

For example:

```swift
import XCTest
import GRDB
import GRDBSnapshotTesting
import SnapshotTesting

final class MyDatabaseTests: XCTestCase {
    var migrator: DatabaseMigrator { 
        // Return the DatabaseMigrator for your database
    }

    func test_migrate_empty_database_to_latest_version() throws {
        // TODO: remove this line when the latest migration is stabilized.
        XCTExpectFailure("Schema v3 is in development.")

        // Given an empty and temporary in-memory database,
        let dbQueue = try DatabaseQueue()

        // When it is migrated to the latest version,
        try migrator.migrate(dbQueue)
        
        // Then it contains the expected schema and content.
        let content = try dbQueue.captureDumpContent()
        assertSnapshot(of: content, as: .grdbDump)
    }
}

final class MyDatabaseMigrationsTests: XCTestCase {
    var migrator: DatabaseMigrator { 
        // Return the DatabaseMigrator for your database
    }

    func test_that_migration_v1_is_never_modified() throws { ... }
    
    func test_that_migration_v2_is_never_modified() throws { ... }

    func test_that_migration_v3_is_never_modified() throws {
        // TODO: remove this line when the latest migration is stabilized.
        XCTExpectFailure("Schema v3 is in development.")

        let dbQueue = try DatabaseQueue()
        try migrator.migrate(dbQueue, upTo: "v3")
        let content = try dbQueue.captureDumpContent()
        assertSnapshot(of: content, as: .grdbDump)
    }
```

## Topics

### Test the database content

- ``GRDB/DatabaseReader/captureDumpContent(format:)``
- ``GRDB/DatabaseReader/captureDumpSchema()``
- ``GRDB/DatabaseReader/captureDumpTables(_:format:)``
- ``GRDB/Database/captureDumpContent(format:)``
- ``GRDB/Database/captureDumpSchema()``
- ``GRDB/Database/captureDumpTables(_:format:)``

[Migrations]: https://swiftpackageindex.com/groue/grdb.swift/documentation/grdb/migrations
