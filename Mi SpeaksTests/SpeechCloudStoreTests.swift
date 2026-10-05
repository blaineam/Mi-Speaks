//
//  SpeechCloudStoreTests.swift
//  Mi SpeaksTests
//
//  The CloudKit text mirror the watch reads bodies from. A fake database
//  captures the CKModifyRecordsOperations the store hands to CloudKit and
//  completes them by hand, so the bookkeeping can be checked without iCloud:
//  what is sent, what is recorded as mirrored, what is retried, and what a
//  fetch returns.
//

import CloudKit
import XCTest
@testable import Mi_Speaks

final class FakeCloudDatabase: SpeechCloudDatabase, @unchecked Sendable {
    var operations: [CKModifyRecordsOperation] = []
    var records: [CKRecord.ID: CKRecord] = [:]
    var fetchError: Error?

    func add(_ operation: CKDatabaseOperation) {
        operations.append(operation as! CKModifyRecordsOperation)
    }

    func record(for recordID: CKRecord.ID) async throws -> CKRecord {
        if let fetchError { throw fetchError }
        guard let record = records[recordID] else { throw CKError(.unknownItem) }
        return record
    }
}

@MainActor
final class SpeechCloudStoreTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var database: FakeCloudDatabase!
    private var store: SpeechCloudStore!

    override func setUp() async throws {
        try await super.setUp()
        suiteName = "speech-cloud-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        database = FakeCloudDatabase()
        store = SpeechCloudStore(database: database, isEnabled: true, defaults: defaults)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try await super.tearDown()
    }

    private var mirrored: [String: String] {
        defaults.dictionary(forKey: SpeechCloudStore.mirrorStateDefaultsKey) as? [String: String] ?? [:]
    }

    /// Completion blocks hop to the main queue; let them land.
    private func drainMain() async {
        let done = expectation(description: "main drained")
        DispatchQueue.main.async { done.fulfill() }
        await fulfillment(of: [done], timeout: 5)
    }

    private func savedRecords(_ operation: CKModifyRecordsOperation) -> [CKRecord] {
        operation.recordsToSave ?? []
    }

    // MARK: upsert

    func testADisabledStoreNeverTouchesCloudKit() async throws {
        let off = SpeechCloudStore(database: database, isEnabled: false, defaults: defaults)
        off.upsert(id: UUID(), text: "x")
        off.delete(id: UUID())
        off.mirrorAll(texts: [(UUID(), "y")])
        let fetched = try await off.fetchText(id: UUID())
        XCTAssertNil(fetched)
        XCTAssertTrue(database.operations.isEmpty)
    }

    func testUpsertSavesTheBodyAndRecordsItsHashOnSuccess() async throws {
        let id = UUID()
        store.upsert(id: id, text: "The lighthouse keeper woke early.")

        let operation = try XCTUnwrap(database.operations.first)
        XCTAssertEqual(database.operations.count, 1)
        XCTAssertEqual(operation.savePolicy, .allKeys, "the phone is the writer; overwrite")
        let record = try XCTUnwrap(savedRecords(operation).first)
        XCTAssertEqual(record.recordType, SpeechCloudStore.recordType)
        XCTAssertEqual(record.recordID, SpeechCloudStore.recordID(for: id))
        XCTAssertEqual(record[SpeechCloudStore.textField] as? String, "The lighthouse keeper woke early.")
        XCTAssertNotNil(record[SpeechCloudStore.modifiedField] as? Date)
        XCTAssertTrue(mirrored.isEmpty, "nothing is recorded before CloudKit confirms")

        operation.modifyRecordsResultBlock?(.success(()))
        await drainMain()

        XCTAssertEqual(mirrored[id.uuidString], SpeechCloudStore.contentHash("The lighthouse keeper woke early."))

        // Already mirrored at this content: the whole-library pass is a no-op.
        store.mirrorAll(texts: [(id, "The lighthouse keeper woke early.")])
        XCTAssertEqual(database.operations.count, 1)
    }

    func testAFailedUpsertIsRetriedByTheNextLibraryPass() async throws {
        let id = UUID()
        store.upsert(id: id, text: "Offline save.")
        database.operations[0].modifyRecordsResultBlock?(.failure(CKError(.networkUnavailable)))
        await drainMain()
        XCTAssertNil(mirrored[id.uuidString])

        store.mirrorAll(texts: [(id, "Offline save.")])

        XCTAssertEqual(database.operations.count, 2)
        XCTAssertEqual(savedRecords(database.operations[1]).map(\.recordID), [SpeechCloudStore.recordID(for: id)])
    }

    // MARK: mirrorAll

    func testMirrorAllBatchesAndOnlyMarksWhatCloudKitSaved() async throws {
        let texts = (0..<45).map { (id: UUID(), text: "Body number \($0).") }
        store.mirrorAll(texts: texts)

        XCTAssertEqual(database.operations.map { savedRecords($0).count }, [20, 20, 5])

        // Every record saves except one in the second batch.
        let failedID = texts[25].id
        for operation in database.operations {
            for record in savedRecords(operation) {
                let result: Result<CKRecord, Error> = record.recordID == SpeechCloudStore.recordID(for: failedID)
                    ? .failure(CKError(.quotaExceeded)) : .success(record)
                operation.perRecordSaveBlock?(record.recordID, result)
            }
        }
        await drainMain()

        XCTAssertEqual(mirrored.count, 44)
        XCTAssertNil(mirrored[failedID.uuidString])

        // The next pass sends exactly the one that failed.
        store.mirrorAll(texts: texts)
        XCTAssertEqual(database.operations.count, 4)
        XCTAssertEqual(savedRecords(database.operations[3]).map(\.recordID), [SpeechCloudStore.recordID(for: failedID)])
    }

    func testAnEditedBodyIsSentAgain() async throws {
        let id = UUID()
        store.upsert(id: id, text: "Draft.")
        database.operations[0].modifyRecordsResultBlock?(.success(()))
        await drainMain()

        store.mirrorAll(texts: [(id, "Final text.")])

        XCTAssertEqual(database.operations.count, 2)
        XCTAssertEqual(savedRecords(database.operations[1]).first?[SpeechCloudStore.textField] as? String, "Final text.")
    }

    // MARK: delete

    func testDeleteRemovesTheRecordAndForgetsItsHash() async throws {
        let id = UUID()
        store.upsert(id: id, text: "Short-lived.")
        database.operations[0].modifyRecordsResultBlock?(.success(()))
        await drainMain()
        XCTAssertNotNil(mirrored[id.uuidString])

        store.delete(id: id)

        let deletion = try XCTUnwrap(database.operations.last)
        XCTAssertEqual(deletion.recordIDsToDelete, [SpeechCloudStore.recordID(for: id)])
        XCTAssertTrue(savedRecords(deletion).isEmpty)

        deletion.modifyRecordsResultBlock?(.success(()))
        await drainMain()
        XCTAssertNil(mirrored[id.uuidString])
    }

    func testAFailedDeleteKeepsTheHash() async throws {
        let id = UUID()
        store.upsert(id: id, text: "Still there.")
        database.operations[0].modifyRecordsResultBlock?(.success(()))
        await drainMain()

        store.delete(id: id)
        database.operations[1].modifyRecordsResultBlock?(.failure(CKError(.networkFailure)))
        await drainMain()

        XCTAssertNotNil(mirrored[id.uuidString])
    }

    // MARK: fetchText (the watch's read)

    func testFetchTextReturnsTheMirroredBody() async throws {
        let id = UUID()
        let record = CKRecord(recordType: SpeechCloudStore.recordType, recordID: SpeechCloudStore.recordID(for: id))
        record[SpeechCloudStore.textField] = "Read on the wrist." as CKRecordValue
        database.records[record.recordID] = record

        let text = try await store.fetchText(id: id)
        XCTAssertEqual(text, "Read on the wrist.")
    }

    func testFetchTextOfAnUnknownSpeechIsNil() async throws {
        let text = try await store.fetchText(id: UUID())
        XCTAssertNil(text)
    }

    func testFetchTextSurfacesOtherCloudKitErrors() async {
        database.fetchError = CKError(.notAuthenticated)
        do {
            _ = try await store.fetchText(id: UUID())
            XCTFail("a signed-out account must not look like a missing speech")
        } catch let error as CKError {
            XCTAssertEqual(error.code, .notAuthenticated)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testRecordIDsAreStablePerSpeech() {
        let id = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000001")!
        XCTAssertEqual(SpeechCloudStore.recordID(for: id).recordName, "speech-BBBBBBBB-0000-0000-0000-000000000001",
                       "the watch looks records up by this name")
    }
}
