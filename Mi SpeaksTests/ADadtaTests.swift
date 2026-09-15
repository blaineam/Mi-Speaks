//
//  ADadtaTests.swift
//  Mi SpeaksTests
//
//  Created by Claude Code on 12/29/24.
//

import XCTest
@testable import Mi_Speaks

@MainActor
final class ADadtaTests: XCTestCase {

    var testStorage: ADadta!
    var testDirectory: URL!

    override func setUp() async throws {
        // Create a unique test directory for each test
        testDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ADadtaTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: testDirectory, withIntermediateDirectories: true)

        testStorage = ADadta(destination: testDirectory)
    }

    override func tearDown() async throws {
        // Clean up test directory
        try? FileManager.default.removeItem(at: testDirectory)
        testStorage = nil
    }

    // MARK: - String Storage Tests

    func testStoreAndRetrieveString() {
        let key = "testString"
        let value = "Hello, World!"

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.string(key)

        XCTAssertEqual(retrieved, value)
    }

    func testStringNotFound() {
        let retrieved = testStorage.string("nonexistentKey")

        XCTAssertNil(retrieved)
    }

    func testStoreEmptyString() {
        let key = "emptyString"
        let value = ""

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.string(key)

        XCTAssertEqual(retrieved, value)
    }

    func testStoreLongString() {
        let key = "longString"
        let value = String(repeating: "Hello World. ", count: 10000)

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.string(key)

        XCTAssertEqual(retrieved, value)
    }

    func testStoreStringWithSpecialCharacters() {
        let key = "specialChars"
        let value = "Hello! @#$%^&*()_+-=[]{}|;':\",./<>? Test"

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.string(key)

        XCTAssertEqual(retrieved, value)
    }

    func testStoreStringWithUnicode() {
        let key = "unicode"
        let value = "Hello World"

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.string(key)

        XCTAssertEqual(retrieved, value)
    }

    func testStoreStringWithNewlines() {
        let key = "newlines"
        let value = "Line 1\nLine 2\nLine 3\n\nLine 5"

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.string(key)

        XCTAssertEqual(retrieved, value)
    }

    // MARK: - Bool Storage Tests

    func testStoreAndRetrieveBoolTrue() {
        let key = "boolTrue"

        testStorage.store(true, forKey: key)
        let retrieved = testStorage.bool(key)

        XCTAssertEqual(retrieved, true)
    }

    func testStoreAndRetrieveBoolFalse() {
        let key = "boolFalse"

        testStorage.store(false, forKey: key)
        let retrieved = testStorage.bool(key)

        XCTAssertEqual(retrieved, false)
    }

    func testBoolNotFound() {
        let retrieved = testStorage.bool("nonexistentBool")

        XCTAssertNil(retrieved)
    }

    // MARK: - Int Storage Tests

    func testStoreAndRetrieveInt() {
        let key = "testInt"
        let value = 42

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.int(key)

        XCTAssertEqual(retrieved, value)
    }

    func testStoreZeroInt() {
        let key = "zeroInt"

        testStorage.store(0, forKey: key)
        let retrieved = testStorage.int(key)

        XCTAssertEqual(retrieved, 0)
    }

    func testStoreNegativeInt() {
        let key = "negativeInt"
        let value = -100

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.int(key)

        XCTAssertEqual(retrieved, value)
    }

    func testStoreLargeInt() {
        let key = "largeInt"
        let value = Int.max - 1

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.int(key)

        XCTAssertEqual(retrieved, value)
    }

    func testIntNotFound() {
        let retrieved = testStorage.int("nonexistentInt")

        XCTAssertNil(retrieved)
    }

    // MARK: - Double Storage Tests

    func testStoreAndRetrieveDouble() {
        let key = "testDouble"
        let value = 3.14159

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.double(key)

        XCTAssertEqual(retrieved ?? 0.0, value, accuracy: 0.00001)
    }

    func testStoreZeroDouble() {
        let key = "zeroDouble"

        testStorage.store(0.0, forKey: key)
        let retrieved = testStorage.double(key)

        XCTAssertEqual(retrieved, 0.0)
    }

    func testStoreNegativeDouble() {
        let key = "negativeDouble"
        let value = -123.456

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.double(key)

        XCTAssertEqual(retrieved ?? 0.0, value, accuracy: 0.001)
    }

    func testDoubleNotFound() {
        let retrieved = testStorage.double("nonexistentDouble")

        XCTAssertNil(retrieved)
    }

    // MARK: - Array Storage Tests

    func testStoreAndRetrieveArray() {
        let key = "testArray"
        let value: [Any] = ["Hello", 42, true, 3.14]

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.array(key)

        XCTAssertNotNil(retrieved)
        XCTAssertEqual(retrieved?.count, 4)
        XCTAssertEqual(retrieved?[0] as? String, "Hello")
        XCTAssertEqual(retrieved?[1] as? Int, 42)
    }

    func testStoreEmptyArray() {
        let key = "emptyArray"
        let value: [Any] = []

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.array(key)

        XCTAssertNotNil(retrieved)
        XCTAssertEqual(retrieved?.count, 0)
    }

    func testArrayNotFound() {
        let retrieved = testStorage.array("nonexistentArray")

        XCTAssertNil(retrieved)
    }

    // MARK: - Remove Tests

    func testRemoveExistingKey() {
        let key = "toRemove"
        testStorage.store("Value", forKey: key)

        testStorage.remove(key)
        let retrieved = testStorage.string(key)

        XCTAssertNil(retrieved)
    }

    func testRemoveNonexistentKey() {
        // Should not crash
        testStorage.remove("nonexistentKey")
    }

    // MARK: - GetAll Tests

    func testGetAllWithMultipleKeys() {
        testStorage.store("Value1", forKey: "key1")
        testStorage.store("Value2", forKey: "key2")
        testStorage.store(42, forKey: "key3")

        let all = testStorage.getAll()

        XCTAssertNotNil(all)
        XCTAssertGreaterThanOrEqual(all?.count ?? 0, 3)
    }

    func testGetAllEmpty() {
        let all = testStorage.getAll()

        XCTAssertNotNil(all)
        XCTAssertEqual(all?.count, 0)
    }

    // MARK: - Overwrite Tests

    func testOverwriteExistingValue() {
        let key = "overwrite"

        testStorage.store("Original", forKey: key)
        testStorage.store("Updated", forKey: key)

        let retrieved = testStorage.string(key)
        XCTAssertEqual(retrieved, "Updated")
    }

    func testOverwriteWithDifferentType() {
        let key = "typeChange"

        testStorage.store("String value", forKey: key)
        testStorage.store(42, forKey: key)

        // After overwriting with int, string retrieval should return as string
        // based on how plist serialization works
        let intRetrieved = testStorage.int(key)
        XCTAssertEqual(intRetrieved, 42)
    }

    // MARK: - Key Format Tests

    func testKeyWithSpaces() {
        let key = "key with spaces"
        let value = "test value"

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.string(key)

        XCTAssertEqual(retrieved, value)
    }

    func testKeyWithSpecialCharacters() {
        let key = "key-with_special.chars"
        let value = "test value"

        testStorage.store(value, forKey: key)
        let retrieved = testStorage.string(key)

        XCTAssertEqual(retrieved, value)
    }

    // MARK: - Concurrent Access Tests

    func testConcurrentWrites() {
        let expectation = XCTestExpectation(description: "Concurrent writes")
        expectation.expectedFulfillmentCount = 10

        // This test exists to hammer one store from ten queues at once, so the
        // crossing is the point — carry it over deliberately rather than
        // capturing the main-actor test case itself.
        struct StorageBox: @unchecked Sendable { let storage: ADadta }
        let box = StorageBox(storage: testStorage)
        for i in 0..<10 {
            DispatchQueue.global().async {
                box.storage.store("Value \(i)", forKey: "concurrent_\(i)")
                expectation.fulfill()
            }
        }

        wait(for: [expectation], timeout: 5.0)

        // Verify all writes succeeded
        for i in 0..<10 {
            let value = testStorage.string("concurrent_\(i)")
            XCTAssertNotNil(value)
        }
    }

    // MARK: - File Persistence Tests

    func testDataPersistsAfterReload() {
        let key = "persistent"
        let value = "Persistent Value"

        testStorage.store(value, forKey: key)

        // Create new instance pointing to same directory
        let newStorage = ADadta(destination: testDirectory)
        let retrieved = newStorage.string(key)

        XCTAssertEqual(retrieved, value)
    }
}
