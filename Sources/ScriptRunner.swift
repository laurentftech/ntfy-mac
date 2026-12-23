// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import Foundation

/// Protocol for script execution - enables dependency injection and mocking for tests
protocol ScriptRunnerProtocol: Sendable {
    /// Runs a shell script asynchronously with the message body as an argument
    func runScript(at path: String, withArgument argument: String?, extraEnv: [String: String]?)

    /// Validates that a script exists and is executable
    func validateScript(at path: String) -> Bool

    /// Runs a macOS Shortcut asynchronously
    func runShortcut(named shortcutName: String, withInput input: String?)

    /// Runs an AppleScript from an inline script string
    func runAppleScript(source: String)

    /// Runs an AppleScript from a file path
    func runAppleScriptFile(at path: String)
}

final class ScriptRunner: ScriptRunnerProtocol, @unchecked Sendable {
    /// Enhanced PATH for script execution including common Homebrew and system directories
    private let enhancedPATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    private let shortcutsPath: String
    private let osascriptPath: String
    private let runInBackground: @Sendable (@escaping @Sendable () -> Void) -> Void

    /// - Parameters:
    ///   - shortcutsPath: the `shortcuts` command
    ///   - osascriptPath: the `osascript` command
    ///   - runInBackground: runs the work of `runScript`, `runShortcut` and the AppleScript runs;
    ///     tests pass one that runs it at once
    init(
        shortcutsPath: String = "/usr/bin/shortcuts",
        osascriptPath: String = "/usr/bin/osascript",
        runInBackground: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { work in
            DispatchQueue.global(qos: .utility).async(execute: work)
        }
    ) {
        self.shortcutsPath = shortcutsPath
        self.osascriptPath = osascriptPath
        self.runInBackground = runInBackground
    }

    /// Extracts the executable path from a config string that may include embedded arguments.
    /// e.g. "/path/to/script.sh --flag value" → "/path/to/script.sh"
    private func extractScriptPath(from pathWithArgs: String) -> String? {
        guard !pathWithArgs.isEmpty else { return nil }
        return String(pathWithArgs.split(separator: " ", maxSplits: 1)[0])
    }

    /// Builds the shell command string, appending the message argument with safe single-quote escaping.
    private func buildShellCommand(_ pathWithArgs: String, argument: String?) -> String {
        guard let argument = argument else { return pathWithArgs }
        let escaped = argument.replacingOccurrences(of: "'", with: "'\\''")
        return "\(pathWithArgs) '\(escaped)'"
    }

    /// Runs a shell script asynchronously with the message body as an argument
    /// Additional message context can be passed via environment variables
    func runScript(at path: String, withArgument argument: String? = nil, extraEnv: [String: String]? = nil) {
        runInBackground { [enhancedPATH = self.enhancedPATH] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            // Use -c so shell parses embedded arguments in path (e.g. "script.sh --flag value")
            let shellCommand = self.buildShellCommand(path, argument: argument)
            process.arguments = ["-c", shellCommand]

            // Set up environment with enhanced PATH
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = enhancedPATH
            if let extraEnv = extraEnv {
                for (key, value) in extraEnv {
                    environment[key] = value
                }
            }
            process.environment = environment

            // Capture output
            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            do {
                print("Executing script: \(path)")
                if let argument = argument {
                    print("With argument: \(argument)")
                }

                try process.run()

                // Read output asynchronously
                let outputHandle = outputPipe.fileHandleForReading
                let errorHandle = errorPipe.fileHandleForReading

                outputHandle.readabilityHandler = { handle in
                    let data = handle.availableData
                    if !data.isEmpty, let output = String(data: data, encoding: .utf8) {
                        print("Script output: \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
                    }
                }

                errorHandle.readabilityHandler = { handle in
                    let data = handle.availableData
                    if !data.isEmpty, let error = String(data: data, encoding: .utf8) {
                        print("Script error: \(error.trimmingCharacters(in: .whitespacesAndNewlines))")
                    }
                }

                process.waitUntilExit()

                outputHandle.readabilityHandler = nil
                errorHandle.readabilityHandler = nil

                let exitCode = process.terminationStatus
                if exitCode == 0 {
                    print("Script completed successfully")
                } else {
                    print("Script exited with code: \(exitCode)")
                }

            } catch {
                print("Failed to execute script: \(error)")
            }
        }
    }

    /// Validates that a script exists and is executable
    func validateScript(at path: String) -> Bool {
        guard let scriptPath = extractScriptPath(from: path) else {
            print("Script path is empty")
            return false
        }
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false

        guard fileManager.fileExists(atPath: scriptPath, isDirectory: &isDirectory),
            !isDirectory.boolValue
        else {
            print("Script not found or is a directory: \(scriptPath)")
            return false
        }

        guard fileManager.isExecutableFile(atPath: scriptPath) else {
            print("Script is not executable: \(scriptPath)")
            return false
        }

        return true
    }

    /// Writes Shortcut input text to a private temporary file. `shortcuts run -i` takes
    /// file paths, not text: passing the message itself would read whatever file it names.
    /// The caller removes the file's parent directory. Internal for testing.
    func writeShortcutInput(_ input: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ntfy-macos-shortcut-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        let fileURL = directory.appendingPathComponent("input.txt")
        guard
            FileManager.default.createFile(
                atPath: fileURL.path, contents: Data(input.utf8),
                attributes: [.posixPermissions: 0o600])
        else {
            try? FileManager.default.removeItem(at: directory)
            throw CocoaError(.fileWriteUnknown)
        }
        return fileURL
    }

    /// Runs a macOS Shortcut asynchronously with an optional input string
    func runShortcut(named shortcutName: String, withInput input: String? = nil) {
        runInBackground {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: self.shortcutsPath)
            var args = ["run", shortcutName]
            var inputDirectory: URL?
            if let input = input {
                do {
                    let inputFile = try self.writeShortcutInput(input)
                    inputDirectory = inputFile.deletingLastPathComponent()
                    args.append(contentsOf: ["-i", inputFile.path])
                } catch {
                    Log.error("Failed to write input for shortcut '\(shortcutName)': \(error)")
                    return
                }
            }
            defer {
                if let inputDirectory = inputDirectory {
                    try? FileManager.default.removeItem(at: inputDirectory)
                }
            }
            process.arguments = args

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            do {
                Log.info("Running shortcut: \(shortcutName)")
                try process.run()
                process.waitUntilExit()

                let exitCode = process.terminationStatus
                if exitCode == 0 {
                    Log.success("Shortcut '\(shortcutName)' completed successfully")
                } else {
                    let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                    let errorStr = String(data: errorData, encoding: .utf8) ?? ""
                    Log.error("Shortcut '\(shortcutName)' exited with code \(exitCode): \(errorStr)")
                }
            } catch {
                Log.error("Failed to run shortcut '\(shortcutName)': \(error)")
            }
        }
    }

    /// Runs an AppleScript from an inline script string
    func runAppleScript(source: String) {
        runInBackground {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: self.osascriptPath)
            process.arguments = ["-e", source]

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            do {
                Log.info("Running AppleScript (inline)")
                try process.run()
                process.waitUntilExit()

                let exitCode = process.terminationStatus
                if exitCode == 0 {
                    let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
                    if let output = String(data: outputData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                        !output.isEmpty
                    {
                        Log.info("AppleScript output: \(output)")
                    }
                    Log.success("AppleScript completed successfully")
                } else {
                    let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                    let errorStr = String(data: errorData, encoding: .utf8) ?? ""
                    Log.error("AppleScript exited with code \(exitCode): \(errorStr)")
                }
            } catch {
                Log.error("Failed to run AppleScript: \(error)")
            }
        }
    }

    /// Runs an AppleScript from a file path
    func runAppleScriptFile(at path: String) {
        runInBackground {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: self.osascriptPath)
            process.arguments = [path]

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            do {
                Log.info("Running AppleScript file: \(path)")
                try process.run()
                process.waitUntilExit()

                let exitCode = process.terminationStatus
                if exitCode == 0 {
                    Log.success("AppleScript file completed successfully")
                } else {
                    let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                    let errorStr = String(data: errorData, encoding: .utf8) ?? ""
                    Log.error("AppleScript file exited with code \(exitCode): \(errorStr)")
                }
            } catch {
                Log.error("Failed to run AppleScript file: \(error)")
            }
        }
    }

    /// Runs a script synchronously and returns the output (useful for testing)
    func runScriptSynchronously(at path: String, withArgument argument: String? = nil, extraEnv: [String: String]? = nil) -> (
        exitCode: Int32, output: String, error: String
    ) {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false

        guard let scriptPath = extractScriptPath(from: path) else {
            return (-1, "", "Failed to execute: Script path is empty")
        }
        guard fileManager.fileExists(atPath: scriptPath, isDirectory: &isDirectory),
            !isDirectory.boolValue
        else {
            return (-1, "", "Failed to execute: Script not found or is a directory")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        let shellCommand = buildShellCommand(path, argument: argument)
        process.arguments = ["-c", shellCommand]

        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = enhancedPATH
        if let extraEnv = extraEnv {
            for (key, value) in extraEnv {
                environment[key] = value
            }
        }
        process.environment = environment

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
            process.waitUntilExit()

            let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()

            let output = String(data: outputData, encoding: .utf8) ?? ""
            let error = String(data: errorData, encoding: .utf8) ?? ""

            return (process.terminationStatus, output, error)
        } catch {
            return (-1, "", "Failed to execute: \(error.localizedDescription)")
        }
    }
}
