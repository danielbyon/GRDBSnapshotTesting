import Foundation
import GRDB
import SQLite3

/// Prints one line per database value using stable SQL-like representations.
///
/// This is the default format for database dump captures.
public struct SnapshotDumpFormat {
    private static let uppercaseHexDigits = Array("0123456789ABCDEF".utf8)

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
            stream.write(formattedColumnName(column))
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
        if case let .string(value) = dbValue.storage, value.utf8.contains(0) {
            return "TEXT(X'\(uppercaseUTF8Hex(value))')"
        }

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

    private func formattedColumnName(_ column: String) -> String {
        let containsNewline = column.unicodeScalars.contains { CharacterSet.newlines.contains($0) }
        guard column.contains(": ") || containsNewline || column.hasPrefix("@{") else {
            return column
        }

        return "@{\(uppercaseUTF8Hex(column))}"
    }

    private func uppercaseUTF8Hex(_ string: String) -> String {
        var encodedBytes = [UInt8]()
        encodedBytes.reserveCapacity(string.utf8.count * 2)
        for byte in string.utf8 {
            encodedBytes.append(Self.uppercaseHexDigits[Int(byte >> 4)])
            encodedBytes.append(Self.uppercaseHexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: encodedBytes, as: UTF8.self)
    }
}

extension DumpFormat where Self == SnapshotDumpFormat {
    /// A dump format that prints one line per database value using stable SQL-like representations.
    public static var snapshot: Self { SnapshotDumpFormat() }
}
