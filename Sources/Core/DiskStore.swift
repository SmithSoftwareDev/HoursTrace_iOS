import Foundation

/// Local JSON persistence. Writes serialize within the process, and ordinary edits
/// compare the current on-disk bytes before atomically replacing the working file.
public enum DiskStore {
    private static let writeLock = NSLock()

    public static func workingFile(in directory: URL) -> URL {
        directory.appendingPathComponent("timesheet.json")
    }

    public static func previousFile(in directory: URL) -> URL {
        directory.appendingPathComponent("previous-timesheet.json")
    }

    public static func previousExists(in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: previousFile(in: directory).path)
    }

    public static func bootstrap(in directory: URL) throws -> (document: TimesheetDocument, bytes: Data) {
        writeLock.lock()
        defer { writeLock.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = workingFile(in: directory)
        if let bytes = try readIfPresent(url) {
            return (try JSONCodec.decode(bytes), bytes)
        }
        // A missing primary with an existing snapshot requires explicit recovery.
        guard try readIfPresent(previousFile(in: directory)) == nil else {
            throw TimesheetError.invalid("The working file is missing. Recover the previous local version or restore a backup.")
        }
        let initial = TimesheetDocument()
        let bytes = try JSONCodec.encode(initial)
        try bytes.write(to: url, options: .atomic)
        return (initial, bytes)
    }

    public static func load(in directory: URL) throws -> (document: TimesheetDocument, bytes: Data) {
        let bytes = try Data(contentsOf: workingFile(in: directory))
        return (try JSONCodec.decode(bytes), bytes)
    }

    @discardableResult
    public static func save(_ candidate: TimesheetDocument, in directory: URL,
                            expectedBytes: Data?, allowReplacement: Bool = false) throws -> Data {
        let next = try JSONCodec.encode(candidate)
        writeLock.lock()
        defer { writeLock.unlock() }

        let working = workingFile(in: directory)
        let actual = try readIfPresent(working)
        if !allowReplacement {
            guard let expectedBytes else {
                throw TimesheetError.invalid("No verified working data is loaded.")
            }
            guard actual == expectedBytes else {
                throw TimesheetError.invalid("The working file changed outside the app. Reload it before saving.")
            }
        }
        // Snapshot the actual working file, including edits made since it was loaded.
        // An invalid or missing primary must never replace the previous-good snapshot.
        if let actual, (try? JSONCodec.decode(actual)) != nil {
            try actual.write(to: previousFile(in: directory), options: .atomic)
        }
        try next.write(to: working, options: .atomic)
        return next
    }

    public static func previousVersion(in directory: URL) throws -> TimesheetDocument {
        try JSONCodec.decode(Data(contentsOf: previousFile(in: directory)))
    }

    private static func readIfPresent(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }
}
