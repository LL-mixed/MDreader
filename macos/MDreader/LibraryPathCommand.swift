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
    case help
    case invalid(String)

    static let usage = """
    Usage:
      MDreader --find KEYWORD PATH
      MDreader --stats PATH [--viewport WIDTHxHEIGHT] [--zoom FACTOR]
      MDreader --copy-path PATH
      MDreader --open-location PATH
    """

    static func parse(arguments: [String]) -> LibraryPathCommand? {
        guard let option = arguments.first else { return nil }
        switch option {
        case "--copy-path":
            guard arguments.count == 2 else {
                return .invalid("--copy-path requires exactly one PATH")
            }
            return .copyPath(arguments[1])
        case "--open-location":
            guard arguments.count == 2 else {
                return .invalid("--open-location requires exactly one PATH")
            }
            return .openLocation(arguments[1])
        case "--help", "-h":
            guard arguments.count == 1 else {
                return .invalid("--help does not accept additional arguments")
            }
            return .help
        default:
            return nil
        }
    }

    func execute(
        currentDirectory: String,
        writePath: (String) -> Bool,
        fileExists: (String) -> Bool,
        reveal: ([URL]) -> Void
    ) -> LibraryPathCommandResult {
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

    func run() -> Int32 {
        let result = execute(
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
