import Foundation
import SnapshotTesting

extension Snapshotting where Value == String, Format == String {
    /// A snapshot strategy for database dumps that compares their UTF-8 bytes.
    ///
    /// Ordinary text differences use SnapshotTesting's native line diff. When
    /// Swift considers two strings equal but their UTF-8 bytes differ, the
    /// failure reports the first differing byte.
    public static var grdbDump: Self {
        var snapshotting = Self.lines
        let lineDiff = snapshotting.diffing.diffV2
        snapshotting.diffing.diffV2 = { expected, actual in
            guard !expected.utf8.elementsEqual(actual.utf8) else { return nil }
            if let difference = lineDiff(expected, actual) {
                return difference
            }

            let expectedBytes = Array(expected.utf8)
            let actualBytes = Array(actual.utf8)
            let limit = min(expectedBytes.count, actualBytes.count)
            var offset = 0
            while offset < limit && expectedBytes[offset] == actualBytes[offset] {
                offset += 1
            }

            let expectedByte = offset < expectedBytes.count
                ? String(format: "0x%02X", Int(expectedBytes[offset]))
                : "EOF"
            let actualByte = offset < actualBytes.count
                ? String(format: "0x%02X", Int(actualBytes[offset]))
                : "EOF"
            return (
                "UTF-8 differs at byte \(offset) (expected \(expectedBytes.count) bytes, actual \(actualBytes.count) bytes): expected \(expectedByte), actual \(actualByte).",
                [])
        }
        return snapshotting
    }
}
