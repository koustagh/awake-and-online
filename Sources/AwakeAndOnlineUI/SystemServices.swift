import AwakeAndOnlineCore
import Foundation
import Security
import UserNotifications

/// Local notifications through UserNotifications. Only available when running
/// from an .app bundle (not `swift run`); otherwise it does nothing.
@MainActor
public final class SystemNotifier: Notifying {
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
    }

    public init() {}

    public func requestAuthorization() {
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    public func post(title: String, body: String) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

/// Which code identity macOS sees for this process. Accessibility (TCC)
/// authorization belongs to that identity: an ad hoc signature changes with
/// every build, and another copy of the app is a separate entry.
public enum AppIdentity {
    public static var bundlePath: String { Bundle.main.bundlePath }
    public static var isAppBundle: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    public static let signing: String = {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return "unknown" }
        let flags = (dict[kSecCodeInfoFlags as String] as? UInt32) ?? 0
        let hash = (dict[kSecCodeInfoUnique as String] as? Data)?.prefix(6).map { String(format: "%02x", $0) }.joined()
        let suffix = hash.map { " (cdhash \($0)…)" } ?? ""
        if flags & 0x2 != 0 { return "ad hoc" + suffix }  // kSecCodeSignatureAdhoc
        if let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certs.first,
           let name = SecCertificateCopySubjectSummary(leaf) as String? {
            return name + suffix
        }
        return dict[kSecCodeInfoIdentifier as String] == nil ? "unsigned" : "signed" + suffix
    }()
}

public extension AppIdentity {
    /// Marketing version from the bundle; nil under `swift run`.
    static var version: String? {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }
}
