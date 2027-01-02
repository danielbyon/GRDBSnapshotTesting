import GRDB

/// An error raised while capturing a database dump.
public enum GRDBSnapshotTestingError: Error, Equatable {
    /// SQLite did not return a value for the formatter's `QUOTE(?)` query.
    case missingQuotedValue
}

/// Captures complete database dumps for snapshot assertions.
///
/// Capture the string before calling SnapshotTesting so database errors reach
/// the test and no snapshot is recorded for a failed capture.
public extension DatabaseReader {
    /// Returns the database schema, including view definitions, and table rows.
    /// To capture a view's rows, pass its name to `captureDumpTables(_:format:)`.
    ///
    /// This method performs one isolated read. Call it outside an existing
    /// database access. Inside a caller-owned read or write closure, use the
    /// `Database` overload instead.
    ///
    /// - Parameter format: The GRDB format used to print database values.
    /// - Throws: An error from GRDB or the dump format.
    func captureDumpContent(format: some DumpFormat = .snapshot) throws -> String {
        try read { db in
            try db.captureDumpContent(format: format)
        }
    }

    /// Captures the database schema without reading table rows.
    ///
    /// This method performs one isolated read. Call it outside an existing
    /// database access. Inside a caller-owned read or write closure, use the
    /// `Database` overload to include that transaction's schema changes.
    ///
    /// - Throws: An error raised while GRDB dumps the schema.
    func captureDumpSchema() throws -> String {
        try read { db in
            try db.captureDumpSchema()
        }
    }

    /// Returns the contents of the requested tables or views.
    ///
    /// Tables and views appear in the order you specify. Each has a header
    /// followed by rows in a stable order.
    ///
    /// This method performs one isolated read. Call it outside an existing
    /// database access. Inside a caller-owned read or write closure, use the
    /// `Database` overload instead.
    ///
    /// - Parameters:
    ///   - tables: The table or view names to dump.
    ///   - format: The GRDB format used to print database values.
    /// - Throws: An error from GRDB or the dump format.
    func captureDumpTables(
        _ tables: [String],
        format: some DumpFormat = .snapshot
    ) throws -> String {
        try read { db in
            try db.captureDumpTables(tables, format: format)
        }
    }
}

/// Captures database dumps from an existing GRDB connection.
///
/// Call these methods on the `Database` supplied to an existing read or write
/// closure. They use that closure's connection and transaction. Capture the
/// returned string before making a snapshot assertion.
public extension Database {
    /// Returns the database schema, including view definitions, and table rows.
    /// To capture a view's rows, pass its name to `captureDumpTables(_:format:)`.
    ///
    /// - Parameter format: The GRDB format used to print database values.
    /// - Throws: An error from GRDB or the dump format.
    func captureDumpContent(format: some DumpFormat = .snapshot) throws -> String {
        let stream = SnapshotStream()
        try dumpContent(format: format, to: stream)
        return stream.output
    }

    /// Captures the database schema from this connection without reading table rows.
    ///
    /// Call this method from an existing read or write closure to include the
    /// schema visible in that transaction.
    ///
    /// - Throws: An error raised by GRDB while dumping the schema.
    func captureDumpSchema() throws -> String {
        let stream = SnapshotStream()
        try dumpSchema(to: stream)
        return stream.output
    }

    /// Returns the contents of the requested tables or views.
    ///
    /// Tables and views appear in the order you specify. Each has a header
    /// followed by rows in a stable order.
    ///
    /// - Parameters:
    ///   - tables: The table or view names to dump.
    ///   - format: The GRDB format used to print database values.
    /// - Throws: An error from GRDB or the dump format.
    func captureDumpTables(
        _ tables: [String],
        format: some DumpFormat = .snapshot
    ) throws -> String {
        let stream = SnapshotStream()
        try dumpTables(tables, format: format, tableHeader: .always, stableOrder: true, to: stream)
        return stream.output
    }

    /// Returns the rows produced by SQL.
    ///
    /// The SQL may contain multiple statements. Their order and any database
    /// changes remain part of the caller's transaction.
    ///
    /// - Parameters:
    ///   - sql: The SQL to execute and capture.
    ///   - format: The GRDB format used to print database values.
    /// - Throws: An error from GRDB or the dump format.
    func captureDump(
        sql: SQL,
        format: some DumpFormat = .snapshot
    ) throws -> String {
        let stream = SnapshotStream()
        try dumpSQL(sql, format: format, to: stream)
        return stream.output
    }

    /// Returns the rows produced by a fetch request.
    ///
    /// The request's existing ordering behavior is preserved.
    ///
    /// - Parameters:
    ///   - request: The fetch request to execute and capture.
    ///   - format: The GRDB format used to print database values.
    /// - Throws: An error from GRDB or the dump format.
    func captureDump<Request: FetchRequest>(
        request: Request,
        format: some DumpFormat = .snapshot
    ) throws -> String {
        let stream = SnapshotStream()
        try dumpRequest(request, format: format, to: stream)
        return stream.output
    }

    /// Returns the rows produced by an ordered fetch request.
    ///
    /// GRDB's stable ordering is applied before the request is captured.
    ///
    /// - Parameters:
    ///   - request: The ordered fetch request to execute and capture.
    ///   - format: The GRDB format used to print database values.
    /// - Throws: An error from GRDB or the dump format.
    func captureDump<Request: FetchRequest & OrderedRequest>(
        request: Request,
        format: some DumpFormat = .snapshot
    ) throws -> String {
        let stream = SnapshotStream()
        try dumpRequest(request.withStableOrder(), format: format, to: stream)
        return stream.output
    }
}
