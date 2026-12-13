import Foundation

/// Small process helpers. Everything here is synchronous: call from a background task.
enum Shell {

    struct Output {
        let status: Int32
        let stdout: String
        let stderr: String
        var ok: Bool { status == 0 }
        /// osascript reports a cancelled admin prompt as error -128.
        var cancelled: Bool { stderr.contains("-128") }
    }

    /// Runs a program and ignores its output; returns the exit status (-1 if it couldn't start).
    @discardableResult
    static func run(_ launchPath: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus }
        catch { return -1 }
    }

    /// Runs a program and captures stdout/stderr. Kills it after `timeout` seconds.
    static func capture(_ launchPath: String, _ args: [String],
                        env: [String: String]? = nil,
                        timeout: TimeInterval = 120) -> Output {
        guard FileManager.default.isExecutableFile(atPath: launchPath) else {
            return Output(status: -1, stdout: "", stderr: "\(launchPath) not found")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        if let env {
            p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
        }
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        do { try p.run() } catch {
            return Output(status: -1, stdout: "", stderr: error.localizedDescription)
        }

        // Drain both pipes concurrently so a chatty process can't fill a pipe and stall.
        final class Box: @unchecked Sendable { var data = Data() }
        let out = Box(), err = Box()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            out.data = outPipe.fileHandleForReading.readDataToEndOfFile(); group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            err.data = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(40_000) }
        if p.isRunning { p.terminate() }
        p.waitUntilExit()
        group.wait()

        return Output(status: p.terminationStatus,
                      stdout: String(decoding: out.data, as: UTF8.self),
                      stderr: String(decoding: err.data, as: UTF8.self))
    }

    /// Runs `script` with /bin/sh as root after a single macOS administrator prompt.
    static func runAsAdmin(_ script: String, prompt: String) -> Output {
        let escaped = script
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let safePrompt = prompt.replacingOccurrences(of: "\"", with: "'")
        let source = "do shell script \"\(escaped)\" with prompt \"\(safePrompt)\" with administrator privileges"
        return capture("/usr/bin/osascript", ["-e", source], timeout: 3600)
    }

    /// Single-quotes a string for /bin/sh.
    static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
