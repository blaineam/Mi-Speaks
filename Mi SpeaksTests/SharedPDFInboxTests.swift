//
//  SharedPDFInboxTests.swift
//  Mi SpeaksTests
//
//  A PDF shared from another app used to arrive as extracted text only — no
//  page view, highlighting or chapters, cut off at 500,000 characters — and on
//  a cold launch it didn't arrive at all.
//

import XCTest
@testable import Mi_Speaks

final class SharedPDFInboxTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var inbox: URL!

    override func setUpWithError() throws {
        suiteName = "shared-pdf-tests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        inbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("inbox-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: inbox)
    }

    private func drop(_ name: String) {
        FileManager.default.createFile(atPath: inbox.appendingPathComponent(name).path, contents: Data("%PDF".utf8))
    }

    func testQueuedFilesAreTakenAndTheQueueCleared() {
        drop("a.pdf"); drop("b.pdf")
        defaults.set(["a.pdf", "b.pdf"], forKey: SharedPDFInbox.queueKey)

        let taken = SharedPDFInbox.take(defaults: defaults, from: inbox)

        XCTAssertEqual(taken.map(\.lastPathComponent), ["a.pdf", "b.pdf"])
        XCTAssertNil(defaults.stringArray(forKey: SharedPDFInbox.queueKey))
        XCTAssertTrue(SharedPDFInbox.take(defaults: defaults, from: inbox).isEmpty, "taken twice")
    }

    /// The queue is written by another process: it may only name files in
    /// the inbox itself.
    func testTheQueueCannotNameAPathOutsideTheInbox() {
        drop("ok.pdf")
        defaults.set(["../escape.pdf", "sub/dir.pdf", "notes.txt", "ok.pdf", "/etc/passwd.pdf"],
                     forKey: SharedPDFInbox.queueKey)
        XCTAssertEqual(SharedPDFInbox.take(defaults: defaults, from: inbox).map(\.lastPathComponent), ["ok.pdf"])
    }

    func testAMissingFileIsSkipped() {
        defaults.set(["gone.pdf"], forKey: SharedPDFInbox.queueKey)
        XCTAssertTrue(SharedPDFInbox.take(defaults: defaults, from: inbox).isEmpty)
    }

    func testDiscardRemovesTheSharedCopy() {
        drop("done.pdf")
        let url = inbox.appendingPathComponent("done.pdf")
        SharedPDFInbox.discard(url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// The data-loss bug: creating the reader's engine drained the share
    /// queue and threw the result away, so on a cold launch a share vanished
    /// before the reader looked for it.
    @MainActor
    func testStartingUpLeavesSharedTextForTheReader() throws {
        let group = try XCTUnwrap(UserDefaults(suiteName: "group.com.blaineam.Mi-Speaks"))
        let key = "Mi-Speaks-Speech-Queue"
        let saved = group.stringArray(forKey: key)
        defer { group.set(saved, forKey: key) }

        group.set(["Shared while the app was closed."], forKey: key)
        _ = SpeakEasy()

        XCTAssertEqual(group.stringArray(forKey: key), ["Shared while the app was closed."])
    }
}

/// iCloud announces library changes from its own background queue. The
/// handler was main-actor isolated and received it directly, so Swift 6's
/// runtime isolation check trapped: the app crashed whenever a change arrived
/// from another device.
final class CloudLibraryChangeTests: XCTestCase {

    func testAChangeAnnouncedOffTheMainThreadIsHandledOnIt() async throws {
        _ = await MainActor.run { SpeechesManager.shared }   // make sure it is observing

        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                XCTAssertFalse(Thread.isMainThread)
                NotificationCenter.default.post(
                    name: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil
                )
                done.resume()
            }
        }
        // Let the main queue deliver it. Before the fix, the test host
        // crashed at the post above.
        try await Task.sleep(for: .milliseconds(300))
        await MainActor.run { XCTAssertNotNil(SpeechesManager.shared) }
    }
}
