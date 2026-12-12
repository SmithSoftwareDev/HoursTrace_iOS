import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct LedgerExportFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    let contents: Data

    init(contents: Data) { self.contents = contents }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else {
            throw TimesheetError.invalid("The export file contains no readable data.")
        }
        self.contents = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: contents)
    }
}

// File providers may need to download a user-selected document. Coordinate
// the read on a worker and release the security scope before confirmation.
enum BackupReader {
    static func read(_ url: URL) throws -> TimesheetDocument {
        guard url.isFileURL else { throw TimesheetError.incompatibleBackup }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var contents: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { file in
            contents = Result { try JSONCodec.readFile(file) }
        }
        if let coordinationError { throw coordinationError }
        guard let contents else { throw TimesheetError.incompatibleBackup }
        return try JSONCodec.decode(contents.get())
    }
}
