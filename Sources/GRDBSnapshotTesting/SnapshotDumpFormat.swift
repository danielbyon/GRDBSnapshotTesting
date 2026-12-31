import GRDB
import SQLite3

/// Prints one line per database value and formats values as SQL literals.
///
/// This is the default format for database dump captures.
public struct SnapshotDumpFormat {
    private var firstRow = true
    private var quoteStatement: Statement?

    public init() { }
}

extension SnapshotDumpFormat: DumpFormat {
    public mutating func writeRow(
        _ db: Database,
        statement: Statement,
        to stream: inout DumpStream
    ) throws {
        firstRow = false

        let sqliteStatement = statement.sqliteStatement
        var first = true
        for index in 0..<sqlite3_column_count(sqliteStatement) {
            // Don't log GRDB columns
            let column = String(cString: sqlite3_column_name(sqliteStatement, index))
            if column.starts(with: "grdb_") { continue }

            if first {
                first = false
                stream.write("- ")
            } else {
                stream.write("  ")
            }
            stream.write(column)
            stream.write(": ")
            try stream.write(formattedValue(db, sqliteStatement: sqliteStatement, index: index))
            stream.write("\n")
        }
    }

    public mutating func finalize(_ db: Database, statement: Statement, to stream: inout DumpStream) {
        if firstRow {
            firstRow = false
        } else {
            stream.margin()
        }
    }

    private mutating func formattedValue(
        _ db: Database,
        sqliteStatement: SQLiteStatement,
        index: CInt
    ) throws -> String {
        let dbValue = DatabaseValue(sqliteStatement: sqliteStatement, index: index)
        let statement: Statement
        if let quoteStatement {
            statement = quoteStatement
        } else {
            let newStatement = try db.makeStatement(sql: "SELECT QUOTE(?)")
            quoteStatement = newStatement
            statement = newStatement
        }

        guard let value = try String.fetchOne(statement, arguments: [dbValue]) else {
            throw GRDBSnapshotTestingError.missingQuotedValue
        }
        return value
    }
}

extension DumpFormat where Self == SnapshotDumpFormat {
    /// A dump format that prints one line per database value as an SQL literal.
    public static var snapshot: Self { SnapshotDumpFormat() }
}
