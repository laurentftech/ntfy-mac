import Foundation
@preconcurrency import UserNotifications
import AppKit

final class NotificationManager: NSObject, @unchecked Sendable {
    static let shared = NotificationManager()

    private let centerOverride: NotificationCenterClient?
    private lazy var center: NotificationCenterClient = {
        if let centerOverride { return centerOverride }
        dispatchPrecondition(condition: .onQueue(.main))
        return SystemNotificationCenter(delegate: self)
    }()

    private let lock = NSLock()
    private var _scriptRunner: (any ScriptRunnerProtocol)?
    private let openURL: @Sendable (URL) -> Void
    private let urlSession: URLSession

    /// - Parameters:
    ///   - center: notification center to use; nil means the system one, created on first use
    ///   - openURL: opens a URL that passed the server's URL policy
    ///   - urlSession: session for ntfy `http` actions
    init(
        center: NotificationCenterClient? = nil,
        openURL: @escaping @Sendable (URL) -> Void = { url in
            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        },
        urlSession: URLSession = .shared
    ) {
        self.centerOverride = center
        self.openURL = openURL
        self.urlSession = urlSession
        super.init()
        // Don't call clearCategories() here - it accesses UNUserNotificationCenter
        // which requires the run loop to be active
    }

    /// Clears all notification categories to remove stale actions
    func clearCategories() {
        center.setNotificationCategories([])
        Log.info("Cleared notification categories")
    }

    /// Sets the script runner - accepts protocol for DI/testing
    func setScriptRunner(_ runner: any ScriptRunnerProtocol) {
        lock.lock()
        defer { lock.unlock() }
        self._scriptRunner = runner
    }

    private var scriptRunner: (any ScriptRunnerProtocol)? {
        lock.lock()
        defer { lock.unlock() }
        return _scriptRunner
    }

    /// Requests notification permissions from the user
    func requestAuthorization(completion: @escaping @Sendable (Bool, Error?) -> Void) {
        // Check current authorization status first
        center.authorizationStatus { status in
            if status == .notDetermined {
                // Permission not requested yet - request directly without blocking alert
                print("📱 Requesting notification permissions...")
                print("   A system dialog will appear - please click 'Allow'")

                DispatchQueue.main.async {
                    NSApplication.shared.activate(ignoringOtherApps: true)

                    // Request authorization directly - this will show the system dialog
                    self.center.requestAuthorization { granted, error in
                        if granted {
                            print("✅ Notification permission granted!")
                        } else {
                            print("")
                            print("⚠️  Notification permission was denied or the dialog didn't appear")
                            print("")
                            print("💡 The app is now registered in System Settings.")
                            print("   To enable notifications manually:")
                            print("   1. Open System Settings → Notifications")
                            print("   2. Scroll down and find 'ntfy-macos'")
                            print("   3. Toggle on 'Allow Notifications'")
                            print("")
                            print("   Then restart ntfy-macos")
                        }
                        completion(granted, error)
                    }
                }
            } else if status == .authorized {
                print("✅ Notification permissions already granted")
                completion(true, nil)
            } else {
                print("")
                print("⚠️  Notification permissions are currently denied or restricted")
                print("")
                print("💡 To enable notifications:")
                print("   1. Open System Settings → Notifications")
                print("   2. Scroll down and find 'ntfy-macos' in the list")
                print("   3. Toggle on 'Allow Notifications'")
                print("")
                print("   Then restart ntfy-macos")
                completion(false, nil)
            }
        }
    }

    func getAuthorizationStatus(completion: @escaping @Sendable (UNAuthorizationStatus) -> Void) {
        center.authorizationStatus(completion: completion)
    }

    /// Displays a notification based on an ntfy message and topic configuration
    func showNotification(for message: NtfyMessage, topicConfig: TopicConfig?) {
        guard let topicConfig = topicConfig else {
            showBasicNotification(for: message)
            return
        }

        // Skip notification if silent mode is enabled
        if topicConfig.silent == true {
            print("Silent notification for topic \(message.topic) - skipping display")
            return
        }

        let serverConfig = ConfigManager.shared.config?.serverConfig(forTopic: message.topic)
        let payload = NotificationPayload.make(message: message, topicConfig: topicConfig, serverConfig: serverConfig)

        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        applyStyle(for: message.priority, to: content)

        if let attachment = createIconAttachment(from: topicConfig) {
            content.attachments = [attachment]
        }

        switch payload.category {
        case .none:
            break
        case .config(let categoryId, let actions):
            registerCategory(categoryId: categoryId, actions: actions.prefix(NotificationPayload.maxActions).map {
                (NotificationPayload.configActionIdentifier(forTitle: $0.title), $0.title)
            })
            Log.info("Using \(actions.count) actions from config for topic \(message.topic)")
        case .message(let categoryId, let actions):
            registerCategory(categoryId: categoryId, actions: actions.prefix(NotificationPayload.maxActions).enumerated().map {
                (NotificationPayload.messageActionIdentifier(at: $0.offset), $0.element.label)
            })
            Log.info("Using \(actions.count) actions from message for topic \(message.topic)")
        }
        if let categoryId = payload.category.identifier {
            content.categoryIdentifier = categoryId
        }
        content.userInfo = payload.userInfo

        post(content, failureMessage: "Failed to show notification")
    }

    /// Adds a notification request for immediate delivery
    private func post(_ content: UNNotificationContent, identifier: String = UUID().uuidString, failureMessage: String) {
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        center.add(request) { error in
            if let error = error {
                Log.error("\(failureMessage): \(error)")
            }
        }
    }

    /// Shows a basic notification without topic configuration
    private func showBasicNotification(for message: NtfyMessage) {
        let payload = NotificationPayload.basic(message: message)
        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        applyStyle(for: message.priority, to: content)
        post(content, failureMessage: "Failed to show notification")
    }

    /// Sets interruption level and sound from the ntfy priority and the configured sounds
    private func applyStyle(for priority: Int?, to content: UNMutableNotificationContent) {
        let config = ConfigManager.shared.config
        let style = NotificationStyle.resolve(
            priority: priority,
            routineSound: config?.effectiveNotificationSound ?? .glass,
            highSound: config?.effectiveNotificationSoundHigh ?? .critical
        )
        content.interruptionLevel = style.interruptionLevel
        switch style.sound {
        case .silent:
            content.sound = nil
        case .setting(let setting):
            content.sound = Self.notificationSound(for: setting)
        }
    }

    private static func notificationSound(for setting: NotificationSoundSetting) -> UNNotificationSound? {
        switch setting {
        case .systemDefault:
            return .default
        case .critical:
            return .defaultCritical
        case .none:
            return nil
        default:
            if let soundName = setting.systemSoundName,
               Bundle.main.url(forResource: soundName, withExtension: "aiff") != nil {
                return UNNotificationSound(named: UNNotificationSoundName("\(soundName).aiff"))
            }
            // Builds run directly by SwiftPM don't contain an app bundle resource directory.
            return .default
        }
    }

    /// Creates an icon attachment from the topic configuration
    private func createIconAttachment(from topicConfig: TopicConfig) -> UNNotificationAttachment? {
        // Try SF Symbol first
        if let symbolName = topicConfig.iconSymbol {
            if let symbolImage = createSFSymbolImage(named: symbolName) {
                return createAttachment(from: symbolImage)
            }
        }

        // Try local file path
        if let iconPath = topicConfig.iconPath {
            let url = URL(fileURLWithPath: iconPath)
            if FileManager.default.fileExists(atPath: iconPath) {
                do {
                    return try UNNotificationAttachment(identifier: UUID().uuidString, url: url, options: nil)
                } catch {
                    Log.error("Failed to create icon attachment from path \(iconPath): \(error)")
                }
            }
        }

        return nil
    }

    /// Creates an NSImage from an SF Symbol
    private func createSFSymbolImage(named symbolName: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 64, weight: .regular)
        return NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
    }

    /// Converts an NSImage to a notification attachment. Internal for testing.
    func createAttachment(from image: NSImage) -> UNNotificationAttachment? {
        guard let tiffData = image.tiffRepresentation,
              let bitmapImage = NSBitmapImageRep(data: tiffData),
              let pngData = bitmapImage.representation(using: .png, properties: [:]) else {
            return nil
        }

        let tempDir = FileManager.default.temporaryDirectory
        let fileName = "\(UUID().uuidString).png"
        let fileURL = tempDir.appendingPathComponent(fileName)

        do {
            try pngData.write(to: fileURL)
            // The notification center moves this file into its own store when the
            // notification is added, not here: deleting it now breaks delivery
            // ("Failed to move attachment file into data store")
            return try UNNotificationAttachment(identifier: UUID().uuidString, url: fileURL, options: nil)
        } catch {
            Log.error("Failed to write SF Symbol attachment: \(error)")
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
    }

    /// Registers (or replaces) a notification category with the given (identifier, title) actions
    private func registerCategory(categoryId: String, actions: [(identifier: String, title: String)]) {
        let unActions = actions.map { action in
            UNNotificationAction(identifier: action.identifier, title: action.title, options: [.foreground])
        }

        let category = UNNotificationCategory(
            identifier: categoryId,
            actions: unActions,
            intentIdentifiers: [],
            options: []
        )

        center.notificationCategories { existingCategories in
            // Remove any existing category with the same ID before inserting
            // (Set.insert won't replace, so we must remove first)
            var categories = existingCategories.filter { $0.identifier != categoryId }
            categories.insert(category)
            self.center.setNotificationCategories(categories)
        }
    }

    /// Sends the request of an ntfy `http` action
    private func executeHttpAction(_ request: URLRequest) {
        Log.info("Executing HTTP \(request.httpMethod ?? "POST") action: \(request.url?.absoluteString ?? "")")

        urlSession.dataTask(with: request) { _, response, error in
            if let error = error {
                Log.error("HTTP action failed: \(error.localizedDescription)")
            } else if let httpResponse = response as? HTTPURLResponse {
                Log.info("HTTP action completed with status: \(httpResponse.statusCode)")
            }
        }.resume()
    }

    /// Opens a URL if the topic's server allows its scheme and domain
    private func openUrlSecurely(_ url: URL, forTopic topic: String?) {
        let serverConfig = topic.flatMap { ConfigManager.shared.config?.serverConfig(forTopic: $0) }

        switch URLOpenPolicy.evaluate(url, serverConfig: serverConfig) {
        case .schemeRefused(let allowed):
            Log.info("Refusing to open URL with untrusted scheme: \(url.scheme ?? "nil") (\(url.absoluteString)). Allowed schemes: \(allowed)")
        case .domainRefused(let allowed):
            Log.info("Refusing to open URL with untrusted domain: \(url.host ?? "nil") (\(url.absoluteString)). Allowed domains: \(allowed)")
        case .allowed:
            Log.info("Opening URL: \(url.absoluteString)")
            openURL(url)
        }
    }

    func showUpdateNotification(version: String) {
        let content = UNMutableNotificationContent()
        content.title = "ntfy-macos \(version) is available"
        content.body = "You have \(AppConstants.effectiveVersion). Click to see how to update."
        content.sound = .default
        content.userInfo = ["updateAvailable": true]

        post(content, identifier: "update-\(version)", failureMessage: "Failed to show update notification")
    }

    func showTestNotification(topic: String) {
        let content = UNMutableNotificationContent()
        content.title = "Test Notification"
        content.body = "This is a test notification for topic: \(topic)"
        content.sound = .default

        // The app icon on the left side of the notification is automatically
        // taken from the app bundle's CFBundleIconFile by macOS

        post(content, failureMessage: "Failed to show test notification")
    }
}

extension NotificationManager: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(NotificationStyle.presentationOptions(for: notification.request.content.interruptionLevel))
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        handleResponse(actionIdentifier: response.actionIdentifier, userInfo: response.notification.request.content.userInfo)
        completionHandler()
    }

    /// Handles a click on a notification or one of its actions. Internal for testing:
    /// `UNNotificationResponse` can't be created outside the system.
    func handleResponse(actionIdentifier: String, userInfo: [AnyHashable: Any]) {
        let topic = userInfo["topic"] as? String ?? ""

        if userInfo["updateAvailable"] as? Bool == true {
            if actionIdentifier == UNNotificationDefaultActionIdentifier {
                Task { @MainActor in
                    StatusBarController.shared.showUpdateInstructions()
                }
            }
        } else if actionIdentifier == UNNotificationDefaultActionIdentifier {
            // User clicked on the notification itself - open web view
            perform(NotificationResponseAction.forDefaultAction(userInfo: userInfo), topic: topic)
        } else if actionIdentifier != UNNotificationDismissActionIdentifier {
            let action = NotificationResponseAction.forAction(
                identifier: actionIdentifier,
                userInfo: userInfo,
                topicConfig: ConfigManager.shared.topicConfig(for: topic)
            )
            perform(action, topic: topic)
        }

        // Clear badge when user interacts with a notification
        center.clearBadge()
    }

    /// Carries out a resolved response action. Internal for testing.
    func perform(_ action: NotificationResponseAction, topic: String) {
        switch action {
        case .none:
            break
        case .openURL(let url):
            openUrlSecurely(url, forTopic: topic)
        case .http(let request):
            executeHttpAction(request)
        case .script(let path, let argument):
            Log.info("Executing action script: \(path)")
            scriptRunner?.runScript(at: path, withArgument: argument, extraEnv: nil)
        case .shortcut(let name, let input):
            Log.info("Running shortcut from config action: \(name)")
            scriptRunner?.runShortcut(named: name, withInput: input)
        case .appleScript(let source):
            Log.info("Running inline AppleScript from config action")
            scriptRunner?.runAppleScript(source: source)
        case .appleScriptFile(let path):
            Log.info("Running AppleScript file from config action: \(path)")
            scriptRunner?.runAppleScriptFile(at: path)
        }
    }
}

/// The parts of `UNUserNotificationCenter` that `NotificationManager` uses.
/// The real center only works inside an app bundle, so tests substitute a fake.
protocol NotificationCenterClient: AnyObject, Sendable {
    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable (Error?) -> Void)
    func notificationCategories(completion: @escaping @Sendable (Set<UNNotificationCategory>) -> Void)
    func setNotificationCategories(_ categories: Set<UNNotificationCategory>)
    func authorizationStatus(completion: @escaping @Sendable (UNAuthorizationStatus) -> Void)
    func requestAuthorization(completion: @escaping @Sendable (Bool, Error?) -> Void)
    func clearBadge()
}

/// `NotificationCenterClient` backed by the system notification center.
final class SystemNotificationCenter: NotificationCenterClient, @unchecked Sendable {
    private let center: UNUserNotificationCenter

    /// - Parameter delegate: becomes the center's delegate; leave nil to keep the current one.
    init(delegate: UNUserNotificationCenterDelegate? = nil) {
        center = UNUserNotificationCenter.current()
        if let delegate {
            center.delegate = delegate
        }
    }

    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable (Error?) -> Void) {
        center.add(request, withCompletionHandler: completion)
    }

    func notificationCategories(completion: @escaping @Sendable (Set<UNNotificationCategory>) -> Void) {
        center.getNotificationCategories(completionHandler: completion)
    }

    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        center.setNotificationCategories(categories)
    }

    func authorizationStatus(completion: @escaping @Sendable (UNAuthorizationStatus) -> Void) {
        center.getNotificationSettings { completion($0.authorizationStatus) }
    }

    func requestAuthorization(completion: @escaping @Sendable (Bool, Error?) -> Void) {
        center.requestAuthorization(options: [.alert, .sound, .badge], completionHandler: completion)
    }

    func clearBadge() {
        center.setBadgeCount(0) { _ in }
    }
}

/// How a message interrupts the user, derived from its ntfy priority.
/// ntfy priorities: 1 = min, 2 = low, 3 = default, 4 = high, 5 = max/urgent.
struct NotificationStyle: Equatable {
    enum Sound: Equatable {
        case silent
        case setting(NotificationSoundSetting)
    }

    let interruptionLevel: UNNotificationInterruptionLevel
    let sound: Sound

    /// - Parameters:
    ///   - routineSound: `notification_sound`, used for priority 3 and unset priority
    ///   - highSound: `notification_sound_high`, used for priority 4-5
    static func resolve(
        priority: Int?,
        routineSound: NotificationSoundSetting,
        highSound: NotificationSoundSetting
    ) -> NotificationStyle {
        switch priority {
        case 1, 2:
            return NotificationStyle(interruptionLevel: .passive, sound: .silent)
        case 4:
            return NotificationStyle(interruptionLevel: .timeSensitive, sound: .setting(highSound))
        case 5:
            return NotificationStyle(interruptionLevel: .critical, sound: .setting(highSound))
        default:
            return NotificationStyle(interruptionLevel: .active, sound: .setting(routineSound))
        }
    }

    /// Presentation options while the app is frontmost: passive messages go to Notification Center only
    static func presentationOptions(for level: UNNotificationInterruptionLevel) -> UNNotificationPresentationOptions {
        level == .passive ? [.list] : [.banner, .sound, .badge]
    }
}
