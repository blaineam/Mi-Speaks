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
//  Whole-library mirroring: `mirrorAll(texts:)` bulk-upserts every body whose
//  content hash isn't recorded as already mirrored (UserDefaults map), in
//  batches. The phone calls it on launch and on library change, so the watch
//  can cold-load any speech without the user opening it on iPhone first.
//

import CloudKit
import CryptoKit
import Foundation

/// The slice of `CKDatabase` the mirror uses — a seam so tests can stand in
/// for CloudKit and drive operations' completion blocks.
protocol SpeechCloudDatabase: AnyObject, Sendable {
    func add(_ operation: CKDatabaseOperation)
    func record(for recordID: CKRecord.ID) async throws -> CKRecord
}

extension CKDatabase: SpeechCloudDatabase {}

@MainActor
final class SpeechCloudStore {
    static let shared = SpeechCloudStore()

    static let containerIdentifier = "iCloud.com.blaineam.Mi-Speaks"
    static let recordType = "MiSpeaksSpeech"
    static let textField = "text"
    static let modifiedField = "clientModifiedAt"

    /// UserDefaults key for the id → content-hash map of bodies known to be
    /// mirrored. `mirrorAll` skips entries whose hash matches (incremental);
    /// an empty map naturally performs the one-shot whole-library migration.
    static let mirrorStateDefaultsKey = "MiSpeaks.CloudMirrorState.v1"
    /// Records per CKModifyRecordsOperation. Bodies can be long reads, so
    /// stay far below CloudKit's 400-record / request-size ceilings.
    static let mirrorBatchSize = 20

    /// Lazy so simply touching the singleton never spins up CloudKit.
    private lazy var database: SpeechCloudDatabase = injectedDatabase
        ?? CKContainer(identifier: Self.containerIdentifier).privateCloudDatabase
    private let injectedDatabase: SpeechCloudDatabase?
    private let defaults: UserDefaults

    /// Allows tests / previews to disable network traffic entirely.
    /// Defaults off under XCTest so unit tests stay hermetic.
    var isEnabled: Bool

    static var isRunningTests: Bool {
        return NSClassFromString("XCTestCase") != nil
    }

    init(database: SpeechCloudDatabase? = nil, isEnabled: Bool? = nil, defaults: UserDefaults = .standard) {
        self.injectedDatabase = database
        self.isEnabled = isEnabled ?? !Self.isRunningTests
        self.defaults = defaults
    }

    static func recordID(for id: UUID) -> CKRecord.ID {
        return CKRecord.ID(recordName: "speech-\(id.uuidString)")
    }

    // MARK: - Mirror bookkeeping (pure, hermetic-testable)

    /// Stable content hash (SHA-256 hex). Swift's `hashValue` is seeded per
    /// launch, so it can't be persisted across runs.
    static func contentHash(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Which bodies still need an upsert: everything whose current hash
    /// differs from the recorded mirrored hash (or has none). Order preserved.
    static func pendingUpserts(
        texts: [(id: UUID, text: String)],
        mirrored: [String: String]
    ) -> [(id: UUID, text: String)] {
        return texts.filter { mirrored[$0.id.uuidString] != contentHash($0.text) }
    }

    /// Chunk pending upserts into CloudKit-operation-sized batches.
    static func batches(
        _ items: [(id: UUID, text: String)],
        size: Int = mirrorBatchSize
    ) -> [[(id: UUID, text: String)]] {
        guard size > 0, !items.isEmpty else { return [] }
        return stride(from: 0, to: items.count, by: size).map {
            Array(items[$0..<min($0 + size, items.count)])
        }
    }

    private func mirroredHashes() -> [String: String] {
        return (defaults.dictionary(forKey: Self.mirrorStateDefaultsKey) as? [String: String]) ?? [:]
    }

    /// Main-queue only (all callers hop there) to avoid racing the map.
    private func setMirroredHash(_ hash: String?, for id: UUID) {
        var map = mirroredHashes()
        map[id.uuidString] = hash
        defaults.set(map, forKey: Self.mirrorStateDefaultsKey)
    }

    private func makeRecord(id: UUID, text: String) -> CKRecord {
        let record = CKRecord(recordType: Self.recordType, recordID: Self.recordID(for: id))
        record[Self.textField] = text as CKRecordValue
        record[Self.modifiedField] = Date() as CKRecordValue
        return record
    }

    // MARK: - Writes (phone side)

    /// Create or overwrite the CloudKit mirror of one speech body.
    /// Fire-and-forget: offline/iCloud failures are logged; the unrecorded
    /// mirror hash means the next `mirrorAll` pass retries automatically.
    func upsert(id: UUID, text: String) {
        guard isEnabled else { return }
        let hash = Self.contentHash(text)
        let operation = CKModifyRecordsOperation(recordsToSave: [makeRecord(id: id, text: text)], recordIDsToDelete: nil)
        operation.savePolicy = .allKeys
        operation.qualityOfService = .utility
        operation.modifyRecordsResultBlock = { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    self?.setMirroredHash(hash, for: id)
                case .failure(let error):
                    Swift.print("CloudKit upsert failed for \(id): \(error.localizedDescription)")
                }
            }
        }
        database.add(operation)
    }

    /// Bulk-upsert every body not already mirrored at its current content,
    /// in batches. Successful records mark their hash mirrored so subsequent
    /// passes are incremental no-ops; failures stay pending and retry on the
    /// next pass (launch or library change).
    func mirrorAll(texts: [(id: UUID, text: String)]) {
        guard isEnabled else { return }
        let pending = Self.pendingUpserts(texts: texts, mirrored: mirroredHashes())
        guard !pending.isEmpty else { return }
        for batch in Self.batches(pending) {
            let hashesByRecordName = Dictionary(uniqueKeysWithValues: batch.map {
                (Self.recordID(for: $0.id).recordName, (id: $0.id, hash: Self.contentHash($0.text)))
            })
            let operation = CKModifyRecordsOperation(
                recordsToSave: batch.map { makeRecord(id: $0.id, text: $0.text) },
                recordIDsToDelete: nil
            )
            operation.savePolicy = .allKeys
            operation.qualityOfService = .utility
            operation.perRecordSaveBlock = { [weak self] recordID, result in
                guard let entry = hashesByRecordName[recordID.recordName] else { return }
                DispatchQueue.main.async {
                    switch result {
                    case .success:
                        self?.setMirroredHash(entry.hash, for: entry.id)
                    case .failure(let error):
                        Swift.print("CloudKit mirror failed for \(entry.id): \(error.localizedDescription)")
                    }
                }
            }
            database.add(operation)
        }
    }

    func delete(id: UUID) {
        guard isEnabled else { return }
        let operation = CKModifyRecordsOperation(recordsToSave: nil, recordIDsToDelete: [Self.recordID(for: id)])
        operation.qualityOfService = .utility
        operation.modifyRecordsResultBlock = { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    self?.setMirroredHash(nil, for: id)
                case .failure(let error):
                    Swift.print("CloudKit delete failed for \(id): \(error.localizedDescription)")
                }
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
