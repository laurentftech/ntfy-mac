// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit
@preconcurrency import UserNotifications
import XCTest

@testable import ntfy_macos

/// Holds a callback's result across the @Sendable boundary.
final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Bool?
    var value: Bool? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _value
        }
        set {
            lock.lock()
            _value = newValue
            lock.unlock()
        }
    }
}

@MainActor
final class PermissionHelperTests: XCTestCase {
    private var center: FakeNotificationCenter!
    private var opened: [URL] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        center = FakeNotificationCenter()
        opened = []
    }

    /// - Parameter resultDelay: how long the result stays shown; long enough to read it when a test checks the label
    private func helper(resultDelay: TimeInterval = 0.05) -> PermissionHelper {
        let center = center!
        return PermissionHelper(center: { center }, openURL: { [unowned self] in opened.append($0) }, resultDelay: resultDelay)
    }

    /// Runs the main run loop until `condition` holds.
    private func waitUntil(
        _ condition: @autoclosure () -> Bool, timeout: TimeInterval = 3, file: StaticString = #filePath, line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(condition(), "condition not met in time", file: file, line: line)
    }

    func testAlreadyAuthorizedSkipsWindow() {
        let helper = helper()
        let result = ResultBox()
        helper.requestPermissionsWithWindow { result.value = $0 }
        waitUntil(result.value != nil)
        XCTAssertEqual(result.value, true)
        XCTAssertNil(helper.window)
    }

    func testNotDeterminedThenGranted() {
        center.status = .notDetermined
        center.grant = true
        let helper = helper()
        let result = ResultBox()
        helper.requestPermissionsWithWindow { result.value = $0 }

        waitUntil(helper.button?.isEnabled == true)
        XCTAssertEqual(helper.window?.title, "ntfy-macos - Notification Setup")
        XCTAssertTrue(helper.label?.stringValue.hasPrefix("ntfy-macos needs permission") ?? false)

        helper.button?.performClick(nil)
        waitUntil(result.value != nil)
        XCTAssertEqual(result.value, true)
        XCTAssertNil(helper.window, "window closes when done")
    }

    func testNotDeterminedThenRefused() {
        center.status = .notDetermined
        center.grant = false
        // A busy runner can run past a 0.05 s result window between two checks, closing the window
        // before the label is read
        let helper = helper(resultDelay: 1)
        let result = ResultBox()
        helper.requestPermissionsWithWindow { result.value = $0 }
        waitUntil(helper.button?.isEnabled == true)

        helper.requestPermission()
        waitUntil(helper.label?.stringValue.hasPrefix("❌") == true)
        waitUntil(result.value != nil)
        XCTAssertEqual(result.value, false)
    }

    func testDeniedOffersSystemSettings() {
        center.status = .denied
        let helper = helper()
        let result = ResultBox()
        helper.requestPermissionsWithWindow { result.value = $0 }

        waitUntil(helper.button?.title == "Open System Settings")
        helper.button?.performClick(nil)
        waitUntil(result.value != nil)
        XCTAssertEqual(result.value, false)
        XCTAssertEqual(opened.first?.scheme, "x-apple.systempreferences")
    }

    func testOtherStatusGivesUp() {
        center.status = .provisional
        let helper = helper()
        let result = ResultBox()
        helper.requestPermissionsWithWindow { result.value = $0 }
        waitUntil(result.value != nil)
        XCTAssertEqual(result.value, false)
    }

    func testAuthorizedWhileWindowOpenFinishes() {
        center.status = .notDetermined
        let helper = helper()
        let result = ResultBox()
        helper.requestPermissionsWithWindow { result.value = $0 }
        waitUntil(helper.window != nil)
        center.status = .authorized  // granted elsewhere before the window checked again
        waitUntil(result.value != nil)
        XCTAssertEqual(result.value, true)
    }
}

/// Request failures are reported to the user.
@MainActor
final class PermissionHelperErrorTests: XCTestCase {
    final class FailingCenter: NotificationCenterClient, @unchecked Sendable {
        func add(_ request: UNNotificationRequest, completion: @escaping @Sendable (Error?) -> Void) { completion(nil) }
        func notificationCategories(completion: @escaping @Sendable (Set<UNNotificationCategory>) -> Void) { completion([]) }
        func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {}
        func authorizationStatus(completion: @escaping @Sendable (UNAuthorizationStatus) -> Void) { completion(.notDetermined) }
        func requestAuthorization(completion: @escaping @Sendable (Bool, Error?) -> Void) {
            completion(false, NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "boom"]))
        }
        func clearBadge() {}
    }

    func testRequestErrorIsShownThenFinishes() {
        _ = NSApplication.shared
        let helper = PermissionHelper(center: { FailingCenter() }, openURL: { _ in }, resultDelay: 0.05)
        let result = ResultBox()
        helper.requestPermissionsWithWindow { result.value = $0 }

        let deadline = Date().addingTimeInterval(3)
        while helper.button?.isEnabled != true, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        helper.requestPermission()
        while result.value == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(result.value, false)
    }
}
