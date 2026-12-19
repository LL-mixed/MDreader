import AppKit
import Foundation

struct LibraryPathCommandResult: Equatable {
    let exitCode: Int32
    let output: String
    let writesToStandardError: Bool
}

enum LibraryPathCommand: Equatable {
    case copyPath(String)
    case openLocation(String)
    case openITerm(String)
    case pdfName(String)
    case help
    case invalid(String)

    static let usage = """
    Usage:
      MDreader --find KEYWORD PATH
      MDreader --edit PATH
      MDreader --stats PATH [--viewport WIDTHxHEIGHT] [--zoom FACTOR]
      MDreader --copy-path PATH
      MDreader --open-location PATH
      MDreader --open-iterm PATH
      MDreader --pdf-name PATH
    """

    static func parse(arguments: [String]) -> LibraryPathCommand? {
        guard let option = arguments.first else { return nil }
        let action: (String) -> LibraryPathCommand
        switch option {
        case "--copy-path": action = Self.copyPath
        case "--open-location": action = Self.openLocation
        case "--open-iterm": action = Self.openITerm
        case "--pdf-name": action = Self.pdfName
        case "--help", "-h":
            guard arguments.count == 1 else {
                return .invalid("--help does not accept additional arguments")
            }
            return .help
        default:
            return nil
        }
        guard arguments.count == 2 else {
            return .invalid("\(option) requires exactly one PATH")
        }
        return action(arguments[1])
    }

    @MainActor
    func execute(
        currentDirectory: String,
        writePath: (String) -> Bool,
        fileExists: (String) -> Bool,
        reveal: ([URL]) -> Void,
        launchITerm: (URL) async throws -> Void = LibraryPathActions.launchITerm
    ) async -> LibraryPathCommandResult {
        switch self {
        case .copyPath(let argument):
            guard let path = Self.absolutePath(argument, currentDirectory: currentDirectory) else {
                return Self.invalidPathResult(argument)
            }
            return Self.result(
                from: LibraryPathActions.copyPath(for: path, write: writePath),
                success: { $0 }
            )
        case .openLocation(let argument):
            guard let path = Self.absolutePath(argument, currentDirectory: currentDirectory) else {
                return Self.invalidPathResult(argument)
            }
            return Self.result(
                from: LibraryPathActions.openLocation(
                    for: path,
                    fileExists: fileExists,
                    reveal: reveal
                ),
                success: { $0.path }
            )
        case .openITerm(let argument):
            guard let path = Self.absolutePath(argument, currentDirectory: currentDirectory) else {
                return Self.invalidPathResult(argument)
            }
            return Self.result(
                from: await LibraryPathActions.openInITerm(for: path, launch: launchITerm),
                success: { $0.path }
            )
        case .pdfName(let argument):
            guard let path = Self.absolutePath(argument, currentDirectory: currentDirectory) else {
                return Self.invalidPathResult(argument)
            }
            return LibraryPathCommandResult(
                exitCode: 0,
                output: ReaderModel.pdfFilename(sourceURL: URL(fileURLWithPath: path), title: ""),
                writesToStandardError: false
            )
        case .help:
            return LibraryPathCommandResult(
                exitCode: 0,
                output: Self.usage,
                writesToStandardError: false
            )
        case .invalid(let message):
            return LibraryPathCommandResult(
                exitCode: 2,
                output: "\(message)\n\n\(Self.usage)",
                writesToStandardError: true
            )
        }
    }

    @MainActor
    func run() async -> Int32 {
        let result = await execute(
            currentDirectory: FileManager.default.currentDirectoryPath,
            writePath: { path in
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                return pasteboard.setString(path, forType: .string)
            },
            fileExists: { FileManager.default.fileExists(atPath: $0) },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting($0) }
        )
        let data = Data("\(result.output)\n".utf8)
        let output = result.writesToStandardError
            ? FileHandle.standardError
            : FileHandle.standardOutput
        try? output.write(contentsOf: data)
        return result.exitCode
    }

    private static func absolutePath(
        _ argument: String,
        currentDirectory: String
    ) -> String? {
        let value = argument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if let path = LibraryPathActions.displayPath(for: value) { return path }
        let base = URL(fileURLWithPath: currentDirectory, isDirectory: true)
        return URL(fileURLWithPath: value, relativeTo: base).standardizedFileURL.path
    }

    private static func invalidPathResult(_ path: String) -> LibraryPathCommandResult {
        LibraryPathCommandResult(
            exitCode: 2,
            output: "Invalid path: \(path)",
            writesToStandardError: true
        )
    }

    private static func result<Success>(
        from result: Result<Success, LibrarySourcePathError>,
        success: (Success) -> String
    ) -> LibraryPathCommandResult {
        switch result {
        case .success(let value):
            return LibraryPathCommandResult(
                exitCode: 0,
                output: success(value),
                writesToStandardError: false
            )
        case .failure(let error):
            return LibraryPathCommandResult(
                exitCode: 1,
                output: error.localizedDescription,
                writesToStandardError: true
            )
        }
    }
}
