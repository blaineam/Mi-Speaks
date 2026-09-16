//
//  StudioTiming.swift
//  Mi Speaks
//
//  A timing trace for the Studio voice start-up path, written to a file so it
//  can be pulled off a device after the fact.
//
//  It exists because "ten seconds to start playing, if it ever does" was
//  diagnosed three times from reading code and fixed three times without the
//  report changing. Guessing at which stage costs the time — weights, lexicon,
//  supplement, kernel compile, first render, or the buffer failing to make
//  progress at all — is what produced those wrong answers. This measures it.
//
//  DEBUG only, and appends rather than truncating so a session with several
//  starts shows all of them.
//

#if DEBUG
import Foundation

enum StudioTiming {

    private static let lock = NSLock()
    private static let start = Date()

    static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("studio-timing.log")
    }

    /// Record a stage. `detail` carries whatever makes the line useful — a
    /// sentence index, an accent, a duration measured by the caller.
    static func mark(_ stage: String, _ detail: String = "") {
        let line = String(
            format: "%8.3fs  %@%@\n",
            Date().timeIntervalSince(start),
            stage,
            detail.isEmpty ? "" : "  \(detail)"
        )
        lock.lock(); defer { lock.unlock() }
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: fileURL)
        }
    }

    /// Time a block and record how long it took.
    static func measure<T>(_ stage: String, _ detail: String = "", _ body: () throws -> T) rethrows -> T {
        let began = Date()
        defer {
            mark(stage, "\(detail.isEmpty ? "" : detail + " ")took \(Int(Date().timeIntervalSince(began) * 1000))ms")
        }
        return try body()
    }
}
#endif
