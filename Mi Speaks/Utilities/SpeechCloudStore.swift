//
//  SpeechCloudStore.swift
//  Mi Speaks
//
//  Mirrors speech text content into the app's CloudKit private database.
//
//  Why: speech text lives as plist files in the iCloud Drive ubiquity
//  container, which watchOS cannot access. The speech *list* and *progress*
//  sync over NSUbiquitousKeyValueStore (available on watchOS), and this store
//  mirrors the text bodies so the watch can download and read them.
//
//  The phone is the writer (watch is read-only), so a simple
//  overwrite-on-save policy is safe.
//

import CloudKit
import Foundation

final class SpeechCloudStore {
    static let shared = SpeechCloudStore()

    static let containerIdentifier = "iCloud.com.blaineam.Mi-Speaks"
    static let recordType = "MiSpeaksSpeech"
    static let textField = "text"
    static let modifiedField = "clientModifiedAt"

    /// Lazy so simply touching the singleton never spins up CloudKit.
    private lazy var database: CKDatabase = injectedDatabase
        ?? CKContainer(identifier: Self.containerIdentifier).privateCloudDatabase
    private let injectedDatabase: CKDatabase?

    /// Allows tests / previews to disable network traffic entirely.
    /// Defaults off under XCTest so unit tests stay hermetic.
    var isEnabled: Bool

    static var isRunningTests: Bool {
        return NSClassFromString("XCTestCase") != nil
    }

    init(database: CKDatabase? = nil, isEnabled: Bool? = nil) {
        self.injectedDatabase = database
        self.isEnabled = isEnabled ?? !Self.isRunningTests
    }

    static func recordID(for id: UUID) -> CKRecord.ID {
        return CKRecord.ID(recordName: "speech-\(id.uuidString)")
    }

    /// Create or overwrite the CloudKit mirror of one speech body.
    /// Fire-and-forget: offline/iCloud failures are logged and retried on the
    /// next save of the same speech.
    func upsert(id: UUID, text: String) {
        guard isEnabled else { return }
        let record = CKRecord(recordType: Self.recordType, recordID: Self.recordID(for: id))
        record[Self.textField] = text as CKRecordValue
        record[Self.modifiedField] = Date() as CKRecordValue
        let operation = CKModifyRecordsOperation(recordsToSave: [record], recordIDsToDelete: nil)
        operation.savePolicy = .allKeys
        operation.qualityOfService = .utility
        operation.modifyRecordsResultBlock = { result in
            if case .failure(let error) = result {
                Swift.print("CloudKit upsert failed for \(id): \(error.localizedDescription)")
            }
        }
        database.add(operation)
    }

    func delete(id: UUID) {
        guard isEnabled else { return }
        let operation = CKModifyRecordsOperation(recordsToSave: nil, recordIDsToDelete: [Self.recordID(for: id)])
        operation.qualityOfService = .utility
        operation.modifyRecordsResultBlock = { result in
            if case .failure(let error) = result {
                Swift.print("CloudKit delete failed for \(id): \(error.localizedDescription)")
            }
        }
        database.add(operation)
    }

    /// Fetch one speech body (used by the watch).
    func fetchText(id: UUID) async throws -> String? {
        guard isEnabled else { return nil }
        do {
            let record = try await database.record(for: Self.recordID(for: id))
            return record[Self.textField] as? String
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }
}
