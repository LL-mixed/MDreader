import AppKit
import Darwin

struct InstallError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Keep both bundles on the same volume so upgrading and restoring each take one rename.
struct MacInstaller {
    static let bundleID = "com.mdreader.macos"
    let destination: URL
    let verify: (URL) throws -> Void
    let quit: () throws -> Void
    let launch: (URL) throws -> Void
    let recycle: (URL) throws -> Void

    func install(from source: URL) throws {
        let files = FileManager.default
        let replacing = files.fileExists(atPath: destination.path)
        if replacing {
            let type = try files.attributesOfItem(atPath: destination.path)[.type] as? FileAttributeType
            guard type == .typeDirectory, Bundle(url: destination)?.bundleIdentifier == Self.bundleID else {
                throw InstallError("目标不是 MDreader 应用，请先检查 \(destination.path)")
            }
        }

        let folder = destination.deletingLastPathComponent()
            .appendingPathComponent(".MDreader-install-\(UUID().uuidString)", isDirectory: true)
        let staged = folder.appendingPathComponent(destination.lastPathComponent, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        var oldVersionInStaging = false
        defer {
            if !oldVersionInStaging { try? files.removeItem(at: folder) }
        }
        try files.copyItem(at: source, to: staged)
        try verify(staged)
        try quit()

        var moved = false
        do {
            try Self.move(staged, to: destination, swap: replacing)
            moved = true
            oldVersionInStaging = replacing
            try launch(destination)
        } catch {
            let failure = error.localizedDescription
            if moved {
                do {
                    try quit()
                    try Self.move(destination, to: staged, swap: replacing)
                    oldVersionInStaging = false
                } catch {
                    let backup = replacing ? "旧版保留在 \(staged.path)。" : ""
                    throw InstallError("\(failure)\n回滚未完成：\(error.localizedDescription)。\(backup)")
                }
            }
            if replacing {
                do { try launch(destination) } catch {
                    throw InstallError("\(failure)\n旧版已保留，请手动打开 \(destination.path)")
                }
                throw InstallError("\(failure)\n已恢复并启动旧版。")
            }
            throw InstallError(failure)
        }

        if replacing {
            do {
                try recycle(staged)
                oldVersionInStaging = false
            } catch {
                print("无法移入废纸篓，旧版保留在 \(staged.path)")
            }
        }
    }

    private static func move(_ source: URL, to target: URL, swap: Bool) throws {
        let flags = UInt32(swap ? RENAME_SWAP : RENAME_EXCL)
        guard renameatx_np(AT_FDCWD, source.path, AT_FDCWD, target.path, flags) == 0 else {
            throw InstallError("无法更新 \(target.path)：\(String(cString: strerror(errno)))")
        }
    }
}

enum MacApplication {
    static func verify(_ url: URL) throws {
        guard let bundle = Bundle(url: url), bundle.bundleIdentifier == MacInstaller.bundleID,
              bundle.executableURL?.lastPathComponent == "MDreader",
              let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String,
              let build = bundle.infoDictionary?["CFBundleVersion"] as? String else {
            throw InstallError("构建产物缺少有效的应用标识、可执行文件或版本号，请检查构建日志。")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", url.path])
        print("▶ MDreader \(version)（构建 \(build)）已通过签名校验")
    }

    static func quit(at paths: Set<String>) throws {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: MacInstaller.bundleID)
        for app in apps {
            guard let path = app.bundleURL?.path, paths.contains(path), !app.isTerminated else { continue }
            print("▶ 正在退出 \(path)")
            guard app.terminate(), waitUntil({ app.isTerminated }) else {
                throw InstallError("MDreader 尚未退出。请保存草稿并关闭对话框后重试。")
            }
        }
    }

    static func launch(_ url: URL) throws {
        try run("/usr/bin/open", ["-n", url.path])
        let executable = url.appendingPathComponent("Contents/MacOS/MDreader")
        guard waitUntil({
            NSRunningApplication.runningApplications(withBundleIdentifier: MacInstaller.bundleID)
                .contains { $0.executableURL == executable && $0.isFinishedLaunching && !$0.isTerminated }
        }) else {
            throw InstallError("未能确认 \(url.path) 已正常启动。")
        }
    }

    private static func waitUntil(_ ready: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(15)
        repeat {
            if ready() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return ready()
    }

    private static func run(_ binary: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw InstallError("\(binary) 执行失败，退出码 \(process.terminationStatus)。")
        }
    }
}

#if INSTALL_CLI
@main
enum InstallCommand {
    static func main() {
        let files = FileManager.default
        let root = URL(fileURLWithPath: files.currentDirectoryPath, isDirectory: true)
        let products = root.appendingPathComponent("macos/build/Build/Products", isDirectory: true)
        let release = products.appendingPathComponent("Release/MDreader.app", isDirectory: true)
        let destination = URL(fileURLWithPath: "/Applications/MDreader.app", isDirectory: true)
        let paths: Set<String> = [
            destination.path, release.path, products.appendingPathComponent("Debug/MDreader.app").path,
            root.appendingPathComponent("macos/outputs/MDreader.app").path
        ]
        let installer = MacInstaller(
            destination: destination, verify: MacApplication.verify,
            quit: { try MacApplication.quit(at: paths) }, launch: MacApplication.launch,
            recycle: { try files.trashItem(at: $0, resultingItemURL: nil) }
        )
        do {
            try installer.install(from: release)
            print("✓ 已安装并启动 \(destination.path)")
        } catch {
            FileHandle.standardError.write(Data("安装失败：\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
#endif
