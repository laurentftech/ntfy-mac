// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import XCTest

@testable import ntfy_macos

final class ScriptRunnerTests: XCTestCase {
    var runner: ScriptRunner!
    var tempDir: URL!

    override func setUp() {
        super.setUp()
        runner = ScriptRunner()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("script-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let dir = tempDir {
            try? FileManager.default.removeItem(at: dir)
        }
        super.tearDown()
    }

    // MARK: - Script Validation

    func testValidateScriptNotFound() {
        let result = runner.validateScript(at: "/nonexistent/path/script.sh")
        XCTAssertFalse(result)
    }

    func testValidateScriptIsDirectory() {
        let result = runner.validateScript(at: tempDir.path)
        XCTAssertFalse(result)
    }

    func testValidateScriptNotExecutable() throws {
        let scriptPath = tempDir.appendingPathComponent("not-executable.sh")
        try "#!/bin/bash\necho hello".write(to: scriptPath, atomically: true, encoding: .utf8)

        // File exists but is not executable
        let result = runner.validateScript(at: scriptPath.path)
        XCTAssertFalse(result)
    }

    func testValidateScriptExecutable() throws {
        let scriptPath = tempDir.appendingPathComponent("executable.sh")
        try "#!/bin/bash\necho hello".write(to: scriptPath, atomically: true, encoding: .utf8)

        // Make it executable
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let result = runner.validateScript(at: scriptPath.path)
        XCTAssertTrue(result)
    }

    // MARK: - Script Execution

    func testRunScriptSynchronouslySimple() throws {
        let scriptPath = tempDir.appendingPathComponent("simple.sh")
        try "#!/bin/bash\necho 'Hello World'".write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let result = runner.runScriptSynchronously(at: scriptPath.path)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.output.contains("Hello World"))
        XCTAssertTrue(result.error.isEmpty)
    }

    func testRunScriptSynchronouslyWithArgument() throws {
        let scriptPath = tempDir.appendingPathComponent("with-arg.sh")
        try "#!/bin/bash\necho \"Received: $1\"".write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let result = runner.runScriptSynchronously(at: scriptPath.path, withArgument: "test-message")

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.output.contains("Received: test-message"))
    }

    func testRunScriptSynchronouslyExitCode() throws {
        let scriptPath = tempDir.appendingPathComponent("exit-code.sh")
        try "#!/bin/bash\nexit 42".write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let result = runner.runScriptSynchronously(at: scriptPath.path)

        XCTAssertEqual(result.exitCode, 42)
    }

    func testRunScriptSynchronouslyStderr() throws {
        let scriptPath = tempDir.appendingPathComponent("stderr.sh")
        try "#!/bin/bash\necho 'Error message' >&2".write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let result = runner.runScriptSynchronously(at: scriptPath.path)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.error.contains("Error message"))
    }

    func testRunScriptSynchronouslyNotFound() {
        let result = runner.runScriptSynchronously(at: "/nonexistent/script.sh")

        XCTAssertEqual(result.exitCode, -1)
        XCTAssertTrue(result.error.contains("Failed to execute"))
    }

    func testRunScriptWithEnvironmentPath() throws {
        // Test that the enhanced PATH is set
        let scriptPath = tempDir.appendingPathComponent("check-path.sh")
        try "#!/bin/bash\necho $PATH".write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let result = runner.runScriptSynchronously(at: scriptPath.path)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.output.contains("/opt/homebrew/bin"))
        XCTAssertTrue(result.output.contains("/usr/local/bin"))
    }

    // MARK: - Special Characters

    func testRunScriptWithSpecialCharactersInArgument() throws {
        let scriptPath = tempDir.appendingPathComponent("special-chars.sh")
        try "#!/bin/bash\necho \"Arg: $1\"".write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let specialArg = "Hello 'World' with \"quotes\" and $pecial chars!"
        let result = runner.runScriptSynchronously(at: scriptPath.path, withArgument: specialArg)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.output.contains("Hello"))
    }

    func testRunScriptWithUnicodeArgument() throws {
        let scriptPath = tempDir.appendingPathComponent("unicode.sh")
        try "#!/bin/bash\necho \"Message: $1\"".write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let unicodeArg = "🔔 Notification: été, naïve, 日本語"
        let result = runner.runScriptSynchronously(at: scriptPath.path, withArgument: unicodeArg)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.output.contains("🔔"))
    }

    // MARK: - Extra Environment Variables

    func testRunScriptWithExtraEnvVars() throws {
        let scriptPath = tempDir.appendingPathComponent("env-test.sh")
        try """
        #!/bin/bash
        echo "TOPIC:$NTFY_TOPIC"
        echo "TITLE:$NTFY_TITLE"
        echo "PRIORITY:$NTFY_PRIORITY"
        echo "TAGS:$NTFY_TAGS"
        """.write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let env: [String: String] = [
            "NTFY_TOPIC": "alerts",
            "NTFY_TITLE": "Test Alert",
            "NTFY_PRIORITY": "4",
            "NTFY_TAGS": "warning,fire",
        ]
        let result = runner.runScriptSynchronously(at: scriptPath.path, extraEnv: env)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.output.contains("TOPIC:alerts"))
        XCTAssertTrue(result.output.contains("TITLE:Test Alert"))
        XCTAssertTrue(result.output.contains("PRIORITY:4"))
        XCTAssertTrue(result.output.contains("TAGS:warning,fire"))
    }

    func testRunScriptWithExtraEnvAndArgument() throws {
        let scriptPath = tempDir.appendingPathComponent("env-arg-test.sh")
        try """
        #!/bin/bash
        echo "ARG:$1"
        echo "ID:$NTFY_ID"
        echo "MSG:$NTFY_MESSAGE"
        """.write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let env: [String: String] = [
            "NTFY_ID": "abc123",
            "NTFY_MESSAGE": "Hello World",
        ]
        let result = runner.runScriptSynchronously(at: scriptPath.path, withArgument: "Hello World", extraEnv: env)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.output.contains("ARG:Hello World"))
        XCTAssertTrue(result.output.contains("ID:abc123"))
        XCTAssertTrue(result.output.contains("MSG:Hello World"))
    }

    func testRunScriptWithNilExtraEnv() throws {
        let scriptPath = tempDir.appendingPathComponent("nil-env.sh")
        try "#!/bin/bash\necho 'OK'".write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let result = runner.runScriptSynchronously(at: scriptPath.path, extraEnv: nil)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.output.contains("OK"))
    }

    func testRunScriptExtraEnvDoesNotOverridePATH() throws {
        let scriptPath = tempDir.appendingPathComponent("path-env.sh")
        try "#!/bin/bash\necho $PATH".write(to: scriptPath, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let env: [String: String] = [
            "NTFY_TOPIC": "test"
        ]
        let result = runner.runScriptSynchronously(at: scriptPath.path, extraEnv: env)

        XCTAssertEqual(result.exitCode, 0)
        // PATH should still contain the enhanced paths
        XCTAssertTrue(result.output.contains("/opt/homebrew/bin"))
    }

    // MARK: - Shortcut Input

    /// `shortcuts run -i` takes file paths: the message must reach the Shortcut as text,
    /// never as the name of a file to read
    func testShortcutInputIsWrittenToPrivateFile() throws {
        let message = "/etc/hosts"
        let fileURL = try runner.writeShortcutInput(message)
        defer { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }

        XCTAssertNotEqual(fileURL.path, message)
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), message)
        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: fileURL.deletingLastPathComponent().path)
        XCTAssertEqual((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testShortcutInputFilesAreDistinct() throws {
        let first = try runner.writeShortcutInput("a")
        let second = try runner.writeShortcutInput("b")
        defer {
            try? FileManager.default.removeItem(at: first.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: second.deletingLastPathComponent())
        }
        XCTAssertNotEqual(first.deletingLastPathComponent(), second.deletingLastPathComponent())
    }

    // MARK: - Asynchronous runs

    /// Waits until `url` exists; the async runners report nothing back, so tests watch for a side effect.
    private func waitForFile(_ url: URL, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !FileManager.default.fileExists(atPath: url.path), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(url.lastPathComponent) was not created", file: file, line: line)
    }

    func testRunScriptAsyncPassesArgumentAndEnvironment() throws {
        let output = tempDir.appendingPathComponent("out.txt")
        let script = tempDir.appendingPathComponent("write.sh")
        try "#!/bin/sh\necho \"$1|$NTFY_TOPIC\" > \"$OUT.tmp\" && mv \"$OUT.tmp\" \"$OUT\"\n".write(
            to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        runner.runScript(at: script.path, withArgument: "it's here", extraEnv: ["NTFY_TOPIC": "alerts", "OUT": output.path])

        waitForFile(output)
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "it's here|alerts\n")
    }

    func testRunScriptAsyncToleratesFailingScript() throws {
        let marker = tempDir.appendingPathComponent("ran")
        let script = tempDir.appendingPathComponent("fail.sh")
        try "#!/bin/sh\ntouch \"$1\"\necho oops >&2\nexit 3\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        runner.runScript(at: script.path, withArgument: marker.path)
        waitForFile(marker)
    }

    func testRunAppleScriptInline() {
        let marker = tempDir.appendingPathComponent("inline")
        runner.runAppleScript(source: "do shell script \"touch \" & quoted form of \"\(marker.path)\"\nreturn \"done\"")
        waitForFile(marker)
    }

    func testRunAppleScriptFile() throws {
        let marker = tempDir.appendingPathComponent("from-file")
        let script = tempDir.appendingPathComponent("touch.applescript")
        try "do shell script \"touch \" & quoted form of \"\(marker.path)\"".write(to: script, atomically: true, encoding: .utf8)

        runner.runAppleScriptFile(at: script.path)
        waitForFile(marker)
    }

    func testRunAppleScriptFailuresAreHandled() throws {
        // Neither call may crash; there is no side effect to observe beyond the log
        let bad = tempDir.appendingPathComponent("bad.applescript")
        try "this is not applescript (".write(to: bad, atomically: true, encoding: .utf8)
        runner.runAppleScript(source: "error \"boom\" number 42")
        runner.runAppleScriptFile(at: bad.path)
        runner.runAppleScriptFile(at: tempDir.appendingPathComponent("missing.applescript").path)

        // Wait for a later inline script so the failing ones above have finished on the utility queue
        let marker = tempDir.appendingPathComponent("after")
        runner.runAppleScript(source: "do shell script \"sleep 0.5; touch \" & quoted form of \"\(marker.path)\"")
        waitForFile(marker)
    }
}

/// Runs the Shortcut and AppleScript paths inline, with stand-in `shortcuts` and
/// `osascript` commands that record how they were called.
final class ScriptRunnerToolTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("script-tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// An executable shell script in the test directory
    private func tool(_ name: String, _ body: String) throws -> String {
        let url = tempDir.appendingPathComponent(name)
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    private func runner(shortcuts: String = "/nonexistent/shortcuts", osascript: String = "/nonexistent/osascript") -> ScriptRunner {
        ScriptRunner(shortcutsPath: shortcuts, osascriptPath: osascript, runInBackground: { $0() })
    }

    private func recorded(_ name: String) throws -> String {
        try String(contentsOf: tempDir.appendingPathComponent(name), encoding: .utf8)
    }

    /// Records its arguments, one per line, and the content of the `-i` file
    private func recordingTool() throws -> String {
        let dir = tempDir.path
        return try tool(
            "recording",
            """
            printf '%s\\n' "$@" > '\(dir)/args'
            if [ "$3" = "-i" ]; then cat "$4" > '\(dir)/input'; fi
            echo done
            """)
    }

    /// Fails with output that isn't UTF-8
    private func failingTool() throws -> String {
        try tool("failing", "printf '\\377' >&2\nexit 3")
    }

    func testShortcutGetsItsInputAsAPrivateFileThatIsRemovedAfterwards() throws {
        runner(shortcuts: try recordingTool()).runShortcut(named: "Lights", withInput: "it's on")

        let args = try recorded("args").split(separator: "\n").map(String.init)
        XCTAssertEqual(Array(args.prefix(3)), ["run", "Lights", "-i"])
        XCTAssertEqual(try recorded("input"), "it's on")
        let inputPath = try XCTUnwrap(args.last)
        XCTAssertFalse(FileManager.default.fileExists(atPath: inputPath), "the input file is removed once the shortcut ends")
    }

    func testShortcutWithoutInput() throws {
        runner(shortcuts: try recordingTool()).runShortcut(named: "Lights", withInput: nil)
        XCTAssertEqual(try recorded("args"), "run\nLights\n")
    }

    func testShortcutFailuresAreLoggedNotThrown() throws {
        runner(shortcuts: try failingTool()).runShortcut(named: "Broken", withInput: nil)
        runner().runShortcut(named: "Missing tool", withInput: "x")
    }

    func testAppleScriptIsPassedToOsascript() throws {
        let runner = runner(osascript: try recordingTool())

        runner.runAppleScript(source: "beep")
        XCTAssertEqual(try recorded("args"), "-e\nbeep\n")

        runner.runAppleScriptFile(at: "/tmp/a.scpt")
        XCTAssertEqual(try recorded("args"), "/tmp/a.scpt\n")
    }

    func testAppleScriptFailuresAreLoggedNotThrown() throws {
        let failing = runner(osascript: try failingTool())
        failing.runAppleScript(source: "error")
        failing.runAppleScriptFile(at: "/tmp/missing.scpt")

        let missing = runner()
        missing.runAppleScript(source: "beep")
        missing.runAppleScriptFile(at: "/tmp/a.scpt")
    }

    func testEmptyScriptPathIsRejected() {
        let runner = runner()
        XCTAssertFalse(runner.validateScript(at: ""))
        let result = runner.runScriptSynchronously(at: "")
        XCTAssertEqual(result.exitCode, -1)
        XCTAssertTrue(result.error.contains("empty"))
    }

    func testOutputThatIsNotUTF8ReadsAsEmpty() throws {
        let script = try tool("binary.sh", "printf '\\377'\nprintf '\\377' >&2")
        let result = runner().runScriptSynchronously(at: script)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.output, "")
        XCTAssertEqual(result.error, "")
    }

    func testRunScriptInlinePassesArgumentAndEnvironment() throws {
        let dir = tempDir.path
        let script = try tool("env.sh", "printf '%s|%s' \"$1\" \"$NTFY_TOPIC\" > '\(dir)/out'\necho ok\necho warn >&2\nexit 2")
        runner().runScript(at: script, withArgument: "it's", extraEnv: ["NTFY_TOPIC": "alerts"])
        XCTAssertEqual(try recorded("out"), "it's|alerts")
    }
}
