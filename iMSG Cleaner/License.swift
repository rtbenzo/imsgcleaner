import AppKit
import CryptoKit
import Foundation

enum LicenseCenter {
    /// P-256 public key. The private key stays on the owner's Mac and is not in the app.
    private static let publicKeyBase64 = "xrwyMeXVAGxL0y7h4pX/tc94qmWv097bi+cPspMm8RBvv25JBfEebCMafj40shraZ19kxO6X2qjBYzgk7ccEfQ=="
    private static let defaultsKey = "licenseCode"

    static let trialLength: TimeInterval = 24 * 60 * 60

    static var isLicensed: Bool {
        guard let code = UserDefaults.standard.string(forKey: defaultsKey) else { return false }
        return verify(code)
    }

    /// Search and cleanup run for 24 hours from the first launch. After that they stop until a code is entered.
    static var canUse: Bool {
        #if IMSG_ISSUER
        if canIssue { return true }
        #endif
        if isLicensed { return true }
        return Date().timeIntervalSince(trialStart) < trialLength
    }

    static var trialRemaining: TimeInterval {
        max(0, trialLength - Date().timeIntervalSince(trialStart))
    }

    static var trialStart: Date {
        let key = "trialStarted"
        if let date = UserDefaults.standard.object(forKey: key) as? Date { return date }
        let now = Date()
        UserDefaults.standard.set(now, forKey: key)
        return now
    }

    static func activate(_ code: String) -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard verify(trimmed) else { return false }
        UserDefaults.standard.set(trimmed, forKey: defaultsKey)
        return true
    }

    static func verify(_ code: String) -> Bool {
        let parts = code.split(separator: ".").map(String.init)
        guard parts.count == 4, parts[0] == "IMSGCLEANER", parts[1] == "1",
              let payload = Data(base64URL: parts[2]),
              let signature = Data(base64URL: parts[3]),
              let keyData = Data(base64Encoded: publicKeyBase64),
              let key = try? P256.Signing.PublicKey(rawRepresentation: keyData),
              let sig = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
              key.isValidSignature(sig, for: payload),
              let text = String(data: payload, encoding: .utf8),
              text.hasPrefix("iMSGCleaner|1|")
        else { return false }
        return true
    }

    #if IMSG_ISSUER
    static var canIssue: Bool {
        FileManager.default.isReadableFile(atPath: issuerURL.path)
    }

    static func issue(note: String) throws -> String {
        let raw = try Data(contentsOf: issuerURL)
        let key = try P256.Signing.PrivateKey(rawRepresentation: raw)
        let clean = String(note.replacingOccurrences(of: "|", with: " ").prefix(80))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let payloadText = "iMSGCleaner|1|\(UUID().uuidString.lowercased())|\(clean)"
        let payload = Data(payloadText.utf8)
        let signature = try key.signature(for: payload)
        let code = "IMSGCLEANER.1.\(payload.base64URLEncodedString()).\(signature.rawRepresentation.base64URLEncodedString())"
        var issued = (try? Data(contentsOf: issuedURL)).flatMap { try? JSONDecoder().decode([IssuedLicense].self, from: $0) } ?? []
        issued.insert(IssuedLicense(note: clean, code: code, created: ISO8601DateFormatter().string(from: Date())), at: 0)
        let folder = issuerURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(issued).write(to: issuedURL)
        return code
    }
    #else
    static var canIssue: Bool { false }
    #endif

    private static var supportURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/iMSG Cleaner", isDirectory: true)
    }

    private static var issuerURL: URL { supportURL.appendingPathComponent("issuer.key") }
    private static var issuedURL: URL { supportURL.appendingPathComponent("issued.json") }
}

private struct IssuedLicense: Codable {
    var note: String
    var code: String
    var created: String
}

#if IMSG_ISSUER
enum LicenseIssuerPanel {
    private static var controller: IssuerController?

    static func show() {
        let controller = controller ?? IssuerController()
        self.controller = controller
        controller.show()
    }
}

private final class IssuerController: NSObject {
    private let window: NSWindow
    private let note = NSTextField()
    private let result = NSTextView()

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = "Issue an iMSG Cleaner license"
        window.appearance = NSAppearance(named: .darkAqua)
        let label = NSTextField(labelWithString: "Who is this for")
        note.placeholderString = "Name or email"
        note.bezelStyle = .roundedBezel
        let create = NSButton(title: "Create license code", target: self, action: #selector(create))
        create.bezelStyle = .rounded
        create.keyEquivalent = "\r"
        let copy = NSButton(title: "Copy", target: self, action: #selector(copyCode))
        copy.bezelStyle = .rounded
        result.isEditable = false
        result.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        result.string = "The code is signed on this Mac. Email it to the buyer. Paste it into iMSG Cleaner on their Mac."
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = result
        let root = NSView()
        [label, note, create, copy, scroll].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview($0)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            label.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            note.leadingAnchor.constraint(equalTo: label.leadingAnchor),
            note.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            note.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 6),
            create.leadingAnchor.constraint(equalTo: label.leadingAnchor),
            create.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 12),
            copy.leadingAnchor.constraint(equalTo: create.trailingAnchor, constant: 8),
            copy.centerYAnchor.constraint(equalTo: create.centerYAnchor),
            scroll.leadingAnchor.constraint(equalTo: label.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: note.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: create.bottomAnchor, constant: 12),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
        ])
        window.contentView = root
    }

    func show() {
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc private func create() {
        do {
            result.string = try LicenseCenter.issue(note: note.stringValue)
        } catch {
            result.string = error.localizedDescription
        }
    }

    @objc private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result.string, forType: .string)
    }
}
#endif

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL string: String) {
        var value = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = value.count % 4
        if remainder > 0 { value += String(repeating: "=", count: 4 - remainder) }
        self.init(base64Encoded: value)
    }
}
