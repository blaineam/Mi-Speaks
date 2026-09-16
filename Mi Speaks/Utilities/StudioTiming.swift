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
//  Compiled only when STUDIO_TIMING is defined — on by default in Debug, and
//  switchable on for a local Release build, which is the only way to measure
//  the shipping configuration. That mattered: a Debug build renders 5.4x
//  slower than Release on identical work (measured, same machine), so every
//  latency number taken from a Debug install overstated the real cost by more
//  than five times.
//
//  Appends rather than truncating, so a session with several starts shows all
//  of them.
//

#if STUDIO_TIMING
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

    /// Resident footprint in MB, so a cost that grows across a session can be
    /// told apart from one that is constant. Kokoro peaks over a gigabyte per
    /// render, and memory pressure is the obvious candidate for a render that
    /// gets slower every time it runs.
    static var footprintMB: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return -1 }
        return Int(info.phys_footprint / (1024 * 1024))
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
