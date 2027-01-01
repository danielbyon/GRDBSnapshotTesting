import Dispatch
import Foundation
import GRDB
import GRDBSnapshotTesting
import InlineSnapshotTesting
import XCTest

final class C3ReaderIsolationTests: XCTestCase {
    func test_readerDumpContentKeepsOneSnapshotDuringPoolWrite() throws {
        let (pool, directory) = try makePool()
        var cleanupDeferredToWriter = false
        defer {
            if !cleanupDeferredToWriter {
                try? pool.close()
                try? FileManager.default.removeItem(at: directory)
            }
        }

        let content = try captureAfterConcurrentWrite(
            pool,
            directory: directory,
            onWriterTimeout: { cleanupDeferredToWriter = true }
        ) { format in
            try pool.captureDumpContent(format: format)
        }

        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            sqlite_master
            CREATE TABLE "a_first" ("id" INTEGER PRIMARY KEY AUTOINCREMENT, "value" TEXT NOT NULL);
            CREATE TABLE "b_second" ("id" INTEGER PRIMARY KEY AUTOINCREMENT, "value" TEXT NOT NULL);

            a_first
            - id: 1
              value: 'old-a'

            b_second
            - id: 1
              value: 'old-b'

            """
        }
        XCTAssertEqual(try readValues(in: pool), ["new-a", "new-b"])
    }

    func test_readerDumpTablesKeepsOneSnapshotDuringPoolWrite() throws {
        let (pool, directory) = try makePool()
        var cleanupDeferredToWriter = false
        defer {
            if !cleanupDeferredToWriter {
                try? pool.close()
                try? FileManager.default.removeItem(at: directory)
            }
        }

        let content = try captureAfterConcurrentWrite(
            pool,
            directory: directory,
            onWriterTimeout: { cleanupDeferredToWriter = true }
        ) { format in
            try pool.captureDumpTables(["a_first", "b_second"], format: format)
        }

        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            a_first
            - id: 1
              value: 'old-a'

            b_second
            - id: 1
              value: 'old-b'

            """
        }
        XCTAssertEqual(try readValues(in: pool), ["new-a", "new-b"])
    }

    func test_unsafeReentrantReadControlCanObserveMixedTables() throws {
        let (pool, directory) = try makePool()
        var cleanupDeferredToWriter = false
        defer {
            if !cleanupDeferredToWriter {
                try? pool.close()
                try? FileManager.default.removeItem(at: directory)
            }
        }

        let content = try captureAfterConcurrentWrite(
            pool,
            directory: directory,
            onWriterTimeout: { cleanupDeferredToWriter = true }
        ) { format in
            try pool.unsafeReentrantRead { db in
                try db.captureDumpContent(format: format)
            }
        }

        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            sqlite_master
            CREATE TABLE "a_first" ("id" INTEGER PRIMARY KEY AUTOINCREMENT, "value" TEXT NOT NULL);
            CREATE TABLE "b_second" ("id" INTEGER PRIMARY KEY AUTOINCREMENT, "value" TEXT NOT NULL);

            a_first
            - id: 1
              value: 'old-a'

            b_second
            - id: 1
              value: 'new-b'

            """
        }
        XCTAssertEqual(try readValues(in: pool), ["new-a", "new-b"])
    }

    func test_readerCapturesAreStableAndDoNotMutateQueueOrPool() throws {
        let dbQueue = try DatabaseQueue()
        defer { try? dbQueue.close() }
        try createFixture(in: dbQueue)

        let (pool, directory) = try makePool()
        defer { try? FileManager.default.removeItem(at: directory) }
        defer { try? pool.close() }

        let readers: [any DatabaseReader] = [dbQueue, pool]
        for reader in readers {
            let first = try reader.captureDumpContent()
            let second = try reader.captureDumpContent()
            XCTAssertEqual(Data(first.utf8), Data(second.utf8))
            XCTAssertEqual(try readValues(in: reader), ["old-a", "old-b"])
        }
    }

    func test_databaseCaptureSeesUncommittedWriteAndErrorRollsBackCallerTransaction() throws {
        let dbQueue = try DatabaseQueue()
        defer { try? dbQueue.close() }
        try createFixture(in: dbQueue)

        let content = try dbQueue.write { db in
            try db.execute(sql: "INSERT INTO a_first (value) VALUES ('uncommitted')")
            return try db.captureDumpTables(["a_first"])
        }
        assertInlineSnapshot(of: content, as: .grdbDump) {
            """
            a_first
            - id: 1
              value: 'old-a'
            - id: 2
              value: 'uncommitted'

            """
        }

        XCTAssertThrowsError(try dbQueue.write { db in
            try db.execute(sql: "INSERT INTO a_first (value) VALUES ('rolled-back')")
            _ = try db.captureDumpTables(["missing_table"])
        })
        let count = try dbQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM a_first")
        }
        XCTAssertEqual(count, 2)
    }
}

private struct PausingDumpFormat: DumpFormat {
    private var base = SnapshotDumpFormat()
    private let gate: ConcurrentWriteGate
    private let checkpointTable: String
    private var hasPaused = false

    init(gate: ConcurrentWriteGate, checkpointTable: String = "a_first") {
        self.gate = gate
        self.checkpointTable = checkpointTable
    }

    mutating func writeRow(
        _ db: Database,
        statement: Statement,
        to stream: inout DumpStream
    ) throws {
        try base.writeRow(db, statement: statement, to: &stream)
    }

    mutating func finalize(
        _ db: Database,
        statement: Statement,
        to stream: inout DumpStream
    ) {
        base.finalize(db, statement: statement, to: &stream)
        guard !hasPaused, statement.sql.contains(checkpointTable) else { return }
        hasPaused = true
        gate.allowWriter()
        _ = gate.waitForWriter(timeout: .seconds(10))
    }
}

private final class ConcurrentWriteGate: @unchecked Sendable {
    private enum State {
        case waiting
        case allowed
        case cancelled
    }

    private let checkpoint = DispatchSemaphore(value: 0)
    private let writerFinished = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var state = State.waiting
    private var didFinishBeforeReaderResumed = false

    func allowWriter() {
        lock.lock()
        state = .allowed
        lock.unlock()
        checkpoint.signal()
    }

    func cancelIfWaiting() {
        lock.lock()
        let shouldSignal = state == .waiting
        if shouldSignal { state = .cancelled }
        lock.unlock()
        if shouldSignal { checkpoint.signal() }
    }

    func waitForWriterPermission(timeout: DispatchTimeInterval) -> Bool {
        guard checkpoint.wait(timeout: .now() + timeout) == .success else { return false }
        lock.lock()
        defer { lock.unlock() }
        return state == .allowed
    }

    func finishWriter() {
        writerFinished.signal()
    }

    func waitForWriter(timeout: DispatchTimeInterval) -> Bool {
        let didFinish = writerFinished.wait(timeout: .now() + timeout) == .success
        lock.lock()
        didFinishBeforeReaderResumed = didFinish
        lock.unlock()
        return didFinish
    }

    var writerFinishedBeforeReaderResumed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didFinishBeforeReaderResumed
    }
}

private final class WriterOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Void, Error>?

    func store(_ result: Result<Void, Error>) {
        lock.lock()
        self.result = result
        lock.unlock()
    }

    func load() -> Result<Void, Error>? {
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}

private enum ConcurrentWriteFailure: Error {
    case checkpointNotReached
    case writerDidNotFinishBeforeReaderResumed
}

private func captureAfterConcurrentWrite(
    _ pool: DatabasePool,
    directory: URL,
    onWriterTimeout: () -> Void,
    capture: (PausingDumpFormat) throws -> String
) throws -> String {
    let gate = ConcurrentWriteGate()
    let outcome = WriterOutcome()
    let writerGroup = DispatchGroup()
    let writerQueue = DispatchQueue(label: "GRDBSnapshotTesting.C3.writer")

    writerGroup.enter()
    writerQueue.async {
        defer { writerGroup.leave() }
        guard gate.waitForWriterPermission(timeout: .seconds(10)) else {
            outcome.store(.failure(ConcurrentWriteFailure.checkpointNotReached))
            return
        }
        defer { gate.finishWriter() }
        do {
            try pool.write { db in
                try db.execute(sql: "UPDATE a_first SET value = 'new-a'")
                try db.execute(sql: "UPDATE b_second SET value = 'new-b'")
            }
            outcome.store(.success(()))
        } catch {
            outcome.store(.failure(error))
        }
    }
    var writerJoined = false
    defer {
        gate.cancelIfWaiting()
        if !writerJoined {
            writerJoined = writerGroup.wait(timeout: .now() + .seconds(10)) == .success
            if !writerJoined {
                writerGroup.notify(queue: .global(qos: .utility)) {
                    try? pool.close()
                    try? FileManager.default.removeItem(at: directory)
                }
                onWriterTimeout()
            }
        }
    }

    let content = try capture(PausingDumpFormat(gate: gate))
    guard writerGroup.wait(timeout: .now() + .seconds(10)) == .success else {
        throw ConcurrentWriteFailure.writerDidNotFinishBeforeReaderResumed
    }
    writerJoined = true
    guard gate.writerFinishedBeforeReaderResumed else {
        throw ConcurrentWriteFailure.writerDidNotFinishBeforeReaderResumed
    }
    guard let result = outcome.load() else {
        throw ConcurrentWriteFailure.checkpointNotReached
    }
    try result.get()
    return content
}

private func makePool() throws -> (pool: DatabasePool, directory: URL) {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("GRDBSnapshotTesting-C3-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    do {
        let pool = try DatabasePool(path: directory.appendingPathComponent("database.sqlite").path)
        do {
            try createFixture(in: pool)
            return (pool, directory)
        } catch {
            try? pool.close()
            throw error
        }
    } catch {
        try? FileManager.default.removeItem(at: directory)
        throw error
    }
}

private func createFixture(in writer: some DatabaseWriter) throws {
    try writer.write { db in
        try db.create(table: "a_first") { table in
            table.autoIncrementedPrimaryKey("id")
            table.column("value", .text).notNull()
        }
        try db.create(table: "b_second") { table in
            table.autoIncrementedPrimaryKey("id")
            table.column("value", .text).notNull()
        }
        try db.execute(sql: "INSERT INTO a_first (value) VALUES ('old-a')")
        try db.execute(sql: "INSERT INTO b_second (value) VALUES ('old-b')")
    }
}

private func readValues(in reader: some DatabaseReader) throws -> [String] {
    try reader.read { db in
        [
            try XCTUnwrap(String.fetchOne(db, sql: "SELECT value FROM a_first")),
            try XCTUnwrap(String.fetchOne(db, sql: "SELECT value FROM b_second")),
        ]
    }
}
