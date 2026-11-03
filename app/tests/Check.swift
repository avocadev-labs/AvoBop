import Foundation

/// A minimal assert collector (XCTest is not available with the Command Line Tools): prints failures and one
/// summary line per suite, like tests/check.js.
final class Check {
    private(set) var passed = 0
    private(set) var failed = 0

    /// Compares two values; prints a failure with both sides.
    func eq<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
        if actual == expected { passed += 1; return }
        failed += 1
        print("FAIL \(label)\n  got      \(actual)\n  expected \(expected)")
    }

    /// Fails with a message unless the condition holds.
    func ok(_ condition: Bool, _ label: String) { eq(condition, true, label) }

    /// Prints "<suite>: ALL PASS (n)" or the failure count.
    func summary(_ suite: String) {
        print(failed == 0 ? "\(suite): ALL PASS (\(passed))" : "\(suite): \(failed) FAIL, \(passed) pass")
    }
}

/// Hex text of bytes, as the docs write them ("F0 00 01").
func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02X", $0) }.joined(separator: " ") }
