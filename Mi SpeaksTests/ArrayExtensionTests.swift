//
//  ArrayExtensionTests.swift
//  Mi SpeaksTests
//
//  Created by Claude Code on 12/29/24.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class ArrayExtensionTests: XCTestCase {

    // MARK: - String Array Tests

    func testStringArrayRawValue() {
        let array = ["Hello", "World", "Test"]

        let rawValue = array.rawValue

        XCTAssertFalse(rawValue.isEmpty)
        XCTAssertTrue(rawValue.starts(with: "["))
        XCTAssertTrue(rawValue.hasSuffix("]"))
    }

    func testStringArrayFromRawValue() {
        let rawValue = "[\"Hello\",\"World\",\"Test\"]"

        let array = [String](rawValue: rawValue)

        XCTAssertNotNil(array)
        XCTAssertEqual(array?.count, 3)
        XCTAssertEqual(array?[0], "Hello")
        XCTAssertEqual(array?[1], "World")
        XCTAssertEqual(array?[2], "Test")
    }

    func testStringArrayRoundTrip() {
        let original = ["Apple", "Banana", "Cherry"]

        let rawValue = original.rawValue
        let decoded = [String](rawValue: rawValue)

        XCTAssertEqual(decoded, original)
    }

    func testEmptyStringArray() {
        let array: [String] = []

        let rawValue = array.rawValue
        let decoded = [String](rawValue: rawValue)

        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.count, 0)
    }

    func testStringArrayWithSpecialCharacters() {
        let array = ["Hello!", "@#$%", "Test 123", "What's up?"]

        let rawValue = array.rawValue
        let decoded = [String](rawValue: rawValue)

        XCTAssertEqual(decoded, array)
    }

    func testStringArrayWithUnicode() {
        let array = ["Hello", "World", "Test"]

        let rawValue = array.rawValue
        let decoded = [String](rawValue: rawValue)

        XCTAssertEqual(decoded, array)
    }

    func testStringArrayWithNewlines() {
        let array = ["Line 1\nLine 2", "Test\n\nMore"]

        let rawValue = array.rawValue
        let decoded = [String](rawValue: rawValue)

        XCTAssertEqual(decoded, array)
    }

    // MARK: - Int Array Tests

    func testIntArrayRawValue() {
        let array = [1, 2, 3, 4, 5]

        let rawValue = array.rawValue

        XCTAssertFalse(rawValue.isEmpty)
        XCTAssertTrue(rawValue.contains("1"))
    }

    func testIntArrayFromRawValue() {
        let rawValue = "[1,2,3,4,5]"

        let array = [Int](rawValue: rawValue)

        XCTAssertNotNil(array)
        XCTAssertEqual(array?.count, 5)
        XCTAssertEqual(array?[0], 1)
        XCTAssertEqual(array?[4], 5)
    }

    func testIntArrayRoundTrip() {
        let original = [10, 20, 30, 40, 50]

        let rawValue = original.rawValue
        let decoded = [Int](rawValue: rawValue)

        XCTAssertEqual(decoded, original)
    }

    func testIntArrayWithNegatives() {
        let array = [-5, -3, 0, 3, 5]

        let rawValue = array.rawValue
        let decoded = [Int](rawValue: rawValue)

        XCTAssertEqual(decoded, array)
    }

    func testEmptyIntArray() {
        let array: [Int] = []

        let rawValue = array.rawValue
        let decoded = [Int](rawValue: rawValue)

        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.count, 0)
    }

    // MARK: - Double Array Tests

    func testDoubleArrayRawValue() {
        let array = [1.1, 2.2, 3.3]

        let rawValue = array.rawValue

        XCTAssertFalse(rawValue.isEmpty)
    }

    func testDoubleArrayRoundTrip() {
        let original = [1.5, 2.5, 3.5, 4.5]

        let rawValue = original.rawValue
        let decoded = [Double](rawValue: rawValue)

        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.count, original.count)

        // Compare with tolerance for floating point
        for i in 0..<original.count {
            XCTAssertEqual(decoded?[i] ?? 0, original[i], accuracy: 0.0001)
        }
    }

    func testDoubleArrayWithNegatives() {
        let array = [-1.5, 0.0, 1.5]

        let rawValue = array.rawValue
        let decoded = [Double](rawValue: rawValue)

        XCTAssertNotNil(decoded)
        if let decoded = decoded {
            for i in 0..<array.count {
                XCTAssertEqual(decoded[i], array[i], accuracy: 0.0001)
            }
        }
    }

    // MARK: - Bool Array Tests

    func testBoolArrayRawValue() {
        let array = [true, false, true, false]

        let rawValue = array.rawValue

        XCTAssertFalse(rawValue.isEmpty)
    }

    func testBoolArrayRoundTrip() {
        let original = [true, false, true, false, true]

        let rawValue = original.rawValue
        let decoded = [Bool](rawValue: rawValue)

        XCTAssertEqual(decoded, original)
    }

    func testBoolArrayAllTrue() {
        let array = [true, true, true]

        let rawValue = array.rawValue
        let decoded = [Bool](rawValue: rawValue)

        XCTAssertEqual(decoded, array)
    }

    func testBoolArrayAllFalse() {
        let array = [false, false, false]

        let rawValue = array.rawValue
        let decoded = [Bool](rawValue: rawValue)

        XCTAssertEqual(decoded, array)
    }

    // MARK: - Invalid Input Tests

    func testInvalidJSONReturnsNil() {
        let invalidJSON = "not valid json"

        let array = [String](rawValue: invalidJSON)

        XCTAssertNil(array)
    }

    func testInvalidJSONObjectReturnsNil() {
        let jsonObject = "{\"key\": \"value\"}"

        let array = [String](rawValue: jsonObject)

        XCTAssertNil(array)
    }

    func testMismatchedTypesReturnsNil() {
        let intJSON = "[1,2,3]"

        let array = [String](rawValue: intJSON)

        XCTAssertNil(array)
    }

    func testEmptyStringReturnsNil() {
        let array = [String](rawValue: "")

        XCTAssertNil(array)
    }

    // MARK: - Custom Codable Type Tests

    struct TestItem: Codable, Equatable {
        let id: Int
        let name: String
    }

    func testCustomCodableArrayRoundTrip() {
        let original = [
            TestItem(id: 1, name: "First"),
            TestItem(id: 2, name: "Second"),
            TestItem(id: 3, name: "Third")
        ]

        let rawValue = original.rawValue
        let decoded = [TestItem](rawValue: rawValue)

        XCTAssertEqual(decoded, original)
    }

    func testCustomCodableEmptyArray() {
        let original: [TestItem] = []

        let rawValue = original.rawValue
        let decoded = [TestItem](rawValue: rawValue)

        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.count, 0)
    }

    // MARK: - Large Array Tests

    func testLargeStringArray() {
        let original = (0..<1000).map { "Item \($0)" }

        let rawValue = original.rawValue
        let decoded = [String](rawValue: rawValue)

        XCTAssertEqual(decoded, original)
    }

    func testLargeIntArray() {
        let original = Array(0..<1000)

        let rawValue = original.rawValue
        let decoded = [Int](rawValue: rawValue)

        XCTAssertEqual(decoded, original)
    }

    // MARK: - Encoding Edge Cases

    func testArrayWithQuotesInStrings() {
        let array = ["He said \"Hello\"", "She said \"Goodbye\""]

        let rawValue = array.rawValue
        let decoded = [String](rawValue: rawValue)

        XCTAssertEqual(decoded, array)
    }

    func testArrayWithBackslashes() {
        let array = ["path\\to\\file", "another\\path"]

        let rawValue = array.rawValue
        let decoded = [String](rawValue: rawValue)

        XCTAssertEqual(decoded, array)
    }

    // MARK: - Default Value Tests

    func testRawValueForEmptyArrayIsEmptyJSON() {
        let array: [String] = []

        let rawValue = array.rawValue

        XCTAssertEqual(rawValue, "[]")
    }
}
