import Foundation

/// Foundation-only, testable persistence layer. Never silently ignores a corrupt or externally edited file.
public enum DiskStore {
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
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = workingFile(in: directory)
        if FileManager.default.fileExists(atPath: url.path) {
            let bytes = try Data(contentsOf: url)
            return (try JSONCodec.decode(bytes), bytes)
        }
        // If previous data existed, a missing primary may represent deletion/corruption.
        // Never treat that as a brand-new empty timesheet without user authorization.
        guard !previousExists(in: directory) else {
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
        let working = workingFile(in: directory)
        if !allowReplacement {
            guard let expectedBytes else {
                throw TimesheetError.invalid("No verified working data is loaded.")
            }
            let actual = try Data(contentsOf: working)
            guard actual == expectedBytes else {
                throw TimesheetError.invalid("The working file changed outside the app. Reload it before saving.")
            }
        }
        // Never replace the previous-good snapshot with unvalidated/unknown bytes.
        if let expectedBytes, (try? JSONCodec.decode(expectedBytes)) != nil {
            try expectedBytes.write(to: previousFile(in: directory), options: .atomic)
        }
        try next.write(to: working, options: .atomic)
        return next
    }

    public static func previousVersion(in directory: URL) throws -> TimesheetDocument {
        try JSONCodec.decode(Data(contentsOf: previousFile(in: directory)))
    }
}
