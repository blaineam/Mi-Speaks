//
//  PDFStore.swift
//  Mi Speaks
//
//  Keeps imported PDFs, so a speech can be shown on its original page.
//
//  Import used to read the text and drop the document, which is why page view
//  was impossible: rendering a page needs the actual PDF. This copies the file
//  into the app's own storage keyed by speech id, because the URL the user
//  picked is a security-scoped reference that will not be readable later.
//
//  In Application Support rather than Caches — the user imported this
//  deliberately and the app would be unable to show their book if the system
//  evicted it — and excluded from backup, since a 30 MB book per speech would
//  otherwise bloat every iCloud backup for something re-importable.
//

import Foundation
import PDFKit

enum PDFStore {

    static var root: URL {
        #if DEBUG
        if UITestMode.isActive { return UITestMode.pdfDirectory }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ImportedPDFs", isDirectory: true)
    }

    static func documentURL(for speechID: UUID) -> URL {
        root.appendingPathComponent("\(speechID.uuidString).pdf")
    }

    static func structureURL(for speechID: UUID) -> URL {
        root.appendingPathComponent("\(speechID.uuidString).json")
    }

    static func hasDocument(for speechID: UUID) -> Bool {
        let size = (try? documentURL(for: speechID)
            .resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return size > 0
    }

    /// Copy the picked file in and record its structure.
    ///
    /// Copying rather than referencing is deliberate: the picker hands back a
    /// security-scoped URL that stops being readable once the import returns,
    /// and a file the user may move or delete is not a basis for a reader that
    /// has to work next week.
    static func save(
        source: URL,
        structure: PDFStructure,
        for speechID: UUID
    ) throws {
        try prepare()
        let destination = documentURL(for: speechID)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: source, to: destination)
        try saveStructure(structure, for: speechID)
    }

    /// Copy from already-read data, for the share extension and intents paths
    /// where the bytes arrive without a file.
    static func save(
        data: Data,
        structure: PDFStructure,
        for speechID: UUID
    ) throws {
        try prepare()
        try data.write(to: documentURL(for: speechID), options: .atomic)
        try saveStructure(structure, for: speechID)
    }

    static func saveStructure(_ structure: PDFStructure, for speechID: UUID) throws {
        try prepare()
        let encoded = try JSONEncoder().encode(structure)
        try encoded.write(to: structureURL(for: speechID), options: .atomic)
    }

    static func structure(for speechID: UUID) -> PDFStructure? {
        guard let data = try? Data(contentsOf: structureURL(for: speechID)) else { return nil }
        return (try? JSONDecoder().decode(PDFStructure.self, from: data))?.normalized
    }

    /// The document, or nil when this speech was not imported from a PDF.
    static func document(for speechID: UUID) -> PDFDocument? {
        guard hasDocument(for: speechID) else { return nil }
        return PDFDocument(url: documentURL(for: speechID))
    }

    static func remove(for speechID: UUID) {
        try? FileManager.default.removeItem(at: documentURL(for: speechID))
        try? FileManager.default.removeItem(at: structureURL(for: speechID))
    }

    /// Delete documents whose speech is gone, so removing a speech does not
    /// silently leave its book behind forever.
    static func prune(keeping liveIDs: Set<UUID>) {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil
        ) else { return }
        for file in contents {
            let name = file.deletingPathExtension().lastPathComponent
            guard let id = UUID(uuidString: name), !liveIDs.contains(id) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// The size of one document's kept PDF, 0 when there is none.
    static func bytes(for speechID: UUID) -> Int64 {
        Int64((try? documentURL(for: speechID).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    /// Bytes held, for a settings row that can offer to reclaim it.
    static var totalBytes: Int64 {
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    private static func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var url = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

/// PDFs shared from other apps, handed over by the share extension as files.
///
/// The extension copies each into the app group and queues its filename; the
/// reader imports them exactly as it imports a PDF opened from Files. Keep the
/// names in step with ShareViewController.
enum SharedPDFInbox {
    static let queueKey = "Mi-Speaks-PDF-Queue"
    static let directoryName = "SharedPDFs"
    static let appGroup = "group.com.blaineam.Mi-Speaks"

    static var directory: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    /// Take everything waiting, clearing the queue. Only names that resolve to
    /// a file in the inbox are returned — the queue is written by another
    /// process, so it is not trusted to name a path.
    static var appGroupDefaults: UserDefaults? {
        #if DEBUG
        if UITestMode.isActive { return UITestMode.defaults }
        #endif
        return UserDefaults(suiteName: appGroup)
    }

    static func take(
        defaults: UserDefaults? = appGroupDefaults,
        from inbox: URL? = directory
    ) -> [URL] {
        guard let defaults, let directory = inbox else { return [] }
        let names = defaults.stringArray(forKey: queueKey) ?? []
        guard !names.isEmpty else { return [] }
        defaults.removeObject(forKey: queueKey)
        return names.compactMap { name in
            guard name == (name as NSString).lastPathComponent, name.hasSuffix(".pdf") else { return nil }
            let url = directory.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    /// Drop a shared file once it has been imported.
    static func discard(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
