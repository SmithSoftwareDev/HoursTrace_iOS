import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Local JSON persistence. Writes serialize within the process, and ordinary edits
/// compare the current on-disk bytes before atomically replacing the working file.
public enum DiskStore {
    private static let writeLock = NSLock()
    #if os(iOS)
    private static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtection]
    #else
    private static let writeOptions: Data.WritingOptions = .atomic
    #endif

    public static func workingFile(in directory: URL) -> URL {
        directory.appendingPathComponent("timesheet.json")
    }

    public static func previousFile(in directory: URL) -> URL {
        directory.appendingPathComponent("previous-timesheet.json")
    }

    static func stagedSnapshot(in directory: URL) -> URL {
        directory.appendingPathComponent(".pending-previous-timesheet.json")
    }

    public static func previousExists(in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: previousFile(in: directory).path) ||
            FileManager.default.fileExists(atPath: stagedSnapshot(in: directory).path)
    }

    public static func bootstrap(in directory: URL, calendar: Calendar = .current) throws -> (document: TimesheetDocument, bytes: Data) {
        writeLock.lock()
        defer { writeLock.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        // Include files from older installs without moving or re-encoding them.
        for url in [workingFile(in: directory), previousFile(in: directory), stagedSnapshot(in: directory)]
            where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        }
        #endif
        try finishSnapshot(in: directory)
        let url = workingFile(in: directory)
        if let bytes = try readIfPresent(url) {
            return try loadWorking(bytes, at: url, calendar: calendar)
        }
        // A missing primary with an existing snapshot requires explicit recovery.
        guard try readIfPresent(previousFile(in: directory)) == nil,
              try readIfPresent(stagedSnapshot(in: directory)) == nil else {
            throw TimesheetError.invalid("The working file is missing. Recover the previous local version or restore a backup.")
        }
        let initial = TimesheetDocument(timeZone: calendar.timeZone)
        let bytes = try JSONCodec.encode(initial)
        try bytes.write(to: url, options: writeOptions)
        return (initial, bytes)
    }

    public static func load(in directory: URL, calendar: Calendar = .current) throws -> (document: TimesheetDocument, bytes: Data) {
        writeLock.lock()
        defer { writeLock.unlock() }
        try finishSnapshot(in: directory)
        let url = workingFile(in: directory)
        return try loadWorking(JSONCodec.readFile(url), at: url, calendar: calendar)
    }

    private static func loadWorking(_ bytes: Data, at url: URL, calendar: Calendar) throws
        -> (document: TimesheetDocument, bytes: Data) {
        let (document, upgraded) = try JSONCodec.decodeForStorage(bytes, calendar: calendar)
        guard upgraded else { return (document, bytes) }
        // Pin migration assumptions at first open. Leave existing recovery files
        // in place and write no changes if the old file cannot be fully migrated.
        let next = try JSONCodec.encode(document)
        guard try JSONCodec.readFile(url) == bytes else {
            throw TimesheetError.invalid("The working file changed while upgrading. Reopen it before saving.")
        }
        try next.write(to: url, options: writeOptions)
        return (document, next)
    }

    @discardableResult
    public static func save(_ candidate: TimesheetDocument, in directory: URL,
                            expectedBytes: Data?, allowReplacement: Bool = false) throws -> Data {
        try write(candidate, in: directory, expectedBytes: expectedBytes, allowReplacement: allowReplacement)
    }

    /// Bind the destructive confirmation to the exact files reviewed by the user.
    struct Replacement: Sendable {
        let document: TimesheetDocument
        let working: Data?
        fileprivate let recovery: Data?
        var isRecovery: Bool { recovery != nil }
    }

    static func preview(in directory: URL, backup: TimesheetDocument?, calendar: Calendar) throws -> Replacement {
        writeLock.lock()
        defer { writeLock.unlock() }
        try finishSnapshot(in: directory)
        let working = try readIfPresent(workingFile(in: directory))
        if let backup {
            try TimeMath.validate(backup)
            return Replacement(document: backup, working: working, recovery: nil)
        }
        let bytes = try JSONCodec.readFile(previousFile(in: directory))
        return Replacement(document: try JSONCodec.decode(bytes, calendar: calendar),
                           working: working, recovery: bytes)
    }

    static func replace(_ preview: Replacement, in directory: URL) throws -> Data {
        try write(preview.document, in: directory, expectedBytes: preview.working,
                  allowReplacement: true, reviewed: preview)
    }

    private static func write(_ candidate: TimesheetDocument, in directory: URL, expectedBytes: Data?,
                              allowReplacement: Bool, reviewed: Replacement? = nil) throws -> Data {
        let next = try JSONCodec.encode(candidate)
        writeLock.lock()
        defer { writeLock.unlock() }

        try finishSnapshot(in: directory)
        let working = workingFile(in: directory)
        let actual = try readIfPresent(working)
        if let reviewed {
            guard actual == reviewed.working else {
                throw TimesheetError.invalid("The ledger changed. Review it before replacing records.")
            }
            if let recovery = reviewed.recovery, try readIfPresent(previousFile(in: directory)) != recovery {
                throw TimesheetError.invalid("The previous version changed. Review it again before recovery.")
            }
        }
        if !allowReplacement {
            guard let expectedBytes else {
                throw TimesheetError.invalid("No verified working data is loaded.")
            }
            guard actual == expectedBytes else {
                throw TimesheetError.invalid("The working file changed outside the app. Reload it before saving.")
            }
        }
        guard next != actual else { return next }
        // Keep the old recovery copy until the working file has committed. A crash
        // on either side of that write can be resolved by comparing the two files.
        let staged = stagedSnapshot(in: directory)
        if let actual, (try? JSONCodec.decode(actual)) != nil {
            try actual.write(to: staged, options: writeOptions)
            guard try JSONCodec.readFile(working) == actual else {
                throw TimesheetError.invalid("The working file changed while saving. Reload it before saving.")
            }
            try next.write(to: working, options: writeOptions)
            // The primary is committed. A deferred rename can be finished on the
            // next load, save or recovery without replaying the user's edit.
            _ = rename(staged.path, previousFile(in: directory).path)
        } else {
            guard allowReplacement else { throw TimesheetError.incompatibleBackup }
            try next.write(to: working, options: writeOptions)
        }
        return next
    }

    public static func previousVersion(in directory: URL, calendar: Calendar = .current) throws -> TimesheetDocument {
        writeLock.lock()
        defer { writeLock.unlock() }
        try finishSnapshot(in: directory)
        return try JSONCodec.decode(JSONCodec.readFile(previousFile(in: directory)), calendar: calendar)
    }

    private static func finishSnapshot(in directory: URL) throws {
        let staged = stagedSnapshot(in: directory)
        guard let bytes = try readIfPresent(staged) else { return }
        if try readIfPresent(workingFile(in: directory)) == bytes {
            // The primary write never happened. Preserve the prior recovery copy.
            try FileManager.default.removeItem(at: staged)
            return
        }
        // A corrupt temporary copy must neither displace nor block a good snapshot.
        guard (try? JSONCodec.decode(bytes)) != nil else { return }
        guard rename(staged.path, previousFile(in: directory).path) == 0 else {
            throw TimesheetError.invalid("Could not finalize the previous local version.")
        }
    }

    private static func readIfPresent(_ url: URL) throws -> Data? {
        do {
            // Retain the actual internal bytes for comparison even if corruption
            // makes them too large to decode. Recovery must still be possible.
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }
}
