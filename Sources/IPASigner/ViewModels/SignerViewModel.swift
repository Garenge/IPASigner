import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SignerViewModel: ObservableObject {
    @Published var ipaInfo: IPAInfo?
    @Published var profileInfo: ProvisioningProfileInfo?

    @Published var certMode: CertificateSourceMode = .keychain
    @Published var keychainIdentities: [CertificateIdentity] = []
    @Published var selectedIdentitySHA1: String = ""

    @Published var p12URL: URL?
    @Published var p12Password: String = ""

    @Published var customBundleID: String = ""
    @Published var customOutputDirectory: URL?
    @Published var customOutputFileName: String = ""
    @Published var autoRevealInFinder: Bool = true {
        didSet {
            UserDefaults.standard.set(autoRevealInFinder, forKey: autoRevealKey)
        }
    }
    @Published var pendingOverwriteURL: URL?
    @Published var showOverwriteAlert: Bool = false
    @Published var lastSignedIPAURL: URL?

    @Published var devices: [ConnectedDevice] = []
    @Published var selectedDeviceID: String = ""

    @Published var isSigning: Bool = false
    @Published var isInstalling: Bool = false
    @Published var isLoadingIPA: Bool = false
    @Published var logs: [LogEntry] = []

    private let lastProfileKey = "IPASigner.lastProfilePath"
    private let lastP12Key = "IPASigner.lastP12Path"
    private let lastOutputDirKey = "IPASigner.lastOutputDirPath"
    private let autoRevealKey = "IPASigner.autoRevealInFinder"

    init() {
        if UserDefaults.standard.object(forKey: autoRevealKey) != nil {
            autoRevealInFinder = UserDefaults.standard.bool(forKey: autoRevealKey)
        }
        Task {
            await refreshIdentities()
            await refreshDevices()
            await restoreSavedPaths()
        }
    }

    var selectedIdentity: CertificateIdentity? {
        keychainIdentities.first(where: { $0.sha1 == selectedIdentitySHA1 })
    }

    var certificateMatchesProfile: Bool? {
        guard let profile = profileInfo else { return nil }
        guard certMode == .keychain, let identity = selectedIdentity else { return nil }
        return profile.certificateSHA1s.contains(identity.sha1)
    }

    var bundleIDMismatchWarning: String? {
        guard let profile = profileInfo, !profile.isWildcard, let expected = profile.explicitBundleID else {
            return nil
        }
        let target = effectiveBundleID
        guard !target.isEmpty, target != expected else { return nil }
        return "当前描述文件不是通配符，要求 Bundle ID 为 \(expected)，但目标为 \(target)"
    }

    var effectiveBundleID: String {
        let trimmed = customBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return ipaInfo?.bundleID ?? ""
    }

    var canSign: Bool {
        guard !isSigning, ipaInfo != nil, profileInfo != nil else { return false }
        switch certMode {
        case .keychain:
            return !selectedIdentitySHA1.isEmpty
        case .p12File:
            return p12URL != nil
        }
    }

    func appendLog(_ level: LogLevel, _ message: String) {
        logs.append(LogEntry(level: level, message: message))
    }

    func clearLogs() {
        logs.removeAll()
    }

    func refreshIdentities() async {
        do {
            let list = try await KeychainService.listCodeSigningIdentities()
            keychainIdentities = list
            autoSelectMatchingIdentity()
            if selectedIdentitySHA1.isEmpty, let first = list.first {
                selectedIdentitySHA1 = first.sha1
            }
        } catch {
            appendLog(.warning, "读取钥匙串证书失败: \(error.localizedDescription)")
        }
    }

    func refreshDevices() async {
        do {
            let list = try await DeviceService.listConnectedDevices()
            devices = list
            if !list.contains(where: { $0.id == selectedDeviceID }) {
                selectedDeviceID = list.first?.id ?? ""
            }
        } catch {
            // devicectl may fail if no Xcode or devices; keep quiet unless user clicks refresh
        }
    }

    func handleDroppedURLs(_ urls: [URL]) {
        for url in urls {
            switch url.pathExtension.lowercased() {
            case "ipa":
                Task { await loadIPA(from: url) }
            case "mobileprovision":
                Task { await loadProfile(from: url) }
            case "p12":
                loadP12(from: url)
            default:
                appendLog(.warning, "不支持的文件类型: \(url.lastPathComponent)")
            }
        }
    }

    func pickIPA() {
        if let url = openFilePanel(title: "选择原版 IPA 文件", allowedExtensions: ["ipa"]) {
            Task { await loadIPA(from: url) }
        }
    }

    func pickProfile() {
        if let url = openFilePanel(title: "选择描述文件 (.mobileprovision)", allowedExtensions: ["mobileprovision"]) {
            Task { await loadProfile(from: url) }
        }
    }

    func pickP12() {
        if let url = openFilePanel(title: "选择证书文件 (.p12)", allowedExtensions: ["p12"]) {
            loadP12(from: url)
        }
    }

    func loadP12(from url: URL) {
        p12URL = url
        certMode = .p12File
        UserDefaults.standard.set(url.path, forKey: lastP12Key)
        appendLog(.info, "已加载 P12 证书: \(url.lastPathComponent)")
    }

    func loadIPA(from url: URL) async {
        isLoadingIPA = true
        defer { isLoadingIPA = false }
        do {
            let info = try await IPASignerService.inspectIPA(at: url)
            ipaInfo = info
            lastSignedIPAURL = nil
            appendLog(.info, "已加载 IPA: \(info.appName) (\(info.bundleID), v\(info.version))，包含 \(info.plugins.count) 个扩展")
        } catch {
            appendLog(.error, "解析 IPA 失败: \(error.localizedDescription)")
        }
    }

    func loadProfile(from url: URL) async {
        do {
            let info = try await ProfileParser.parse(fileURL: url)
            profileInfo = info
            UserDefaults.standard.set(url.path, forKey: lastProfileKey)
            autoSelectMatchingIdentity()
            let kind = info.isWildcard ? "通配符 (\(info.applicationIdentifier))" : "固定 App ID (\(info.applicationIdentifier))"
            appendLog(.info, "已加载描述文件: \(info.name) · \(kind)")
            if info.isExpired {
                appendLog(.warning, "注意：该描述文件已过期！")
            }
        } catch {
            appendLog(.error, "解析描述文件失败: \(error.localizedDescription)")
        }
    }

    func applyProfileExplicitBundleID() {
        if let expected = profileInfo?.explicitBundleID {
            customBundleID = expected
        }
    }

    var resolvedOutputDirectory: URL? {
        customOutputDirectory ?? ipaInfo?.fileURL.deletingLastPathComponent()
    }

    var outputDirectoryDisplay: String {
        if let dir = customOutputDirectory {
            return dir.path
        }
        if let ipaDir = ipaInfo?.fileURL.deletingLastPathComponent() {
            return "\(ipaDir.path)（默认同目录）"
        }
        return "默认与原 IPA 同目录"
    }

    var outputFileNamePlaceholder: String {
        if let ipa = ipaInfo {
            return "留空自动生成: \(IPASignerService.defaultOutputFileName(for: ipa.fileURL))"
        }
        return "留空自动生成: <原名>_resigned_yyyyMMdd_HHmmss.ipa"
    }

    func pickOutputDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择输出目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            customOutputDirectory = url
            UserDefaults.standard.set(url.path, forKey: lastOutputDirKey)
            appendLog(.info, "已设置输出目录: \(url.path)")
        }
    }

    func resetOutputDirectory() {
        customOutputDirectory = nil
        UserDefaults.standard.removeObject(forKey: lastOutputDirKey)
    }

    func fillTimestampFileName() {
        guard let ipa = ipaInfo else { return }
        customOutputFileName = IPASignerService.defaultOutputFileName(for: ipa.fileURL)
    }

    func startSigning() async {
        guard let ipa = ipaInfo, let outputDir = resolvedOutputDirectory else { return }
        let fileName = IPASignerService.normalizedIPAFileName(customOutputFileName, for: ipa.fileURL)
        let outputURL = outputDir.appendingPathComponent(fileName)

        if FileManager.default.fileExists(atPath: outputURL.path) {
            pendingOverwriteURL = outputURL
            showOverwriteAlert = true
            return
        }

        await performSigning(outputURL: outputURL)
    }

    func confirmOverwriteAndSign() async {
        guard let outputURL = pendingOverwriteURL else { return }
        pendingOverwriteURL = nil
        showOverwriteAlert = false
        await performSigning(outputURL: outputURL)
    }

    func cancelOverwrite() {
        pendingOverwriteURL = nil
        showOverwriteAlert = false
        appendLog(.warning, "已取消覆盖输出文件")
    }

    private func performSigning(outputURL: URL) async {
        guard let ipa = ipaInfo, let profile = profileInfo else { return }

        let certInput: SigningCertificateInput
        switch certMode {
        case .keychain:
            guard !selectedIdentitySHA1.isEmpty else { return }
            certInput = .keychain(sha1: selectedIdentitySHA1)
        case .p12File:
            guard let p12URL else { return }
            certInput = .p12(url: p12URL, password: p12Password)
        }

        let request = SigningRequest(
            ipaURL: ipa.fileURL,
            profile: profile,
            certificate: certInput,
            customBundleID: customBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : customBundleID,
            outputURL: outputURL
        )

        isSigning = true
        lastSignedIPAURL = nil
        appendLog(.info, "开始重签 \(ipa.fileURL.lastPathComponent) -> \(outputURL.lastPathComponent)...")

        do {
            let signedURL = try await IPASignerService.sign(request: request) { [weak self] level, message in
                Task { @MainActor [weak self] in
                    self?.appendLog(level, message)
                }
            }
            lastSignedIPAURL = signedURL
            if autoRevealInFinder {
                revealSignedIPA()
            }
            await refreshDevices()
        } catch {
            appendLog(.error, "重签失败: \(error.localizedDescription)")
        }

        isSigning = false
    }

    func revealSignedIPA() {
        guard let url = lastSignedIPAURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func installSignedIPA() async {
        guard let ipaURL = lastSignedIPAURL,
              let device = devices.first(where: { $0.id == selectedDeviceID }) else { return }

        isInstalling = true
        appendLog(.info, "正在安装到 \(device.name)...")
        do {
            let output = try await DeviceService.install(ipaURL: ipaURL, to: device)
            appendLog(.success, "已安装到 \(device.name)")
            if !output.isEmpty {
                appendLog(.info, output)
            }
        } catch {
            appendLog(.error, "安装失败: \(error.localizedDescription)")
        }
        isInstalling = false
    }

    private func autoSelectMatchingIdentity() {
        guard let profile = profileInfo else { return }
        if let matched = keychainIdentities.first(where: { profile.certificateSHA1s.contains($0.sha1) }) {
            selectedIdentitySHA1 = matched.sha1
        }
    }

    private func restoreSavedPaths() async {
        if let profilePath = UserDefaults.standard.string(forKey: lastProfileKey),
           FileManager.default.fileExists(atPath: profilePath) {
            await loadProfile(from: URL(fileURLWithPath: profilePath))
        }
        if let p12Path = UserDefaults.standard.string(forKey: lastP12Key),
           FileManager.default.fileExists(atPath: p12Path) {
            p12URL = URL(fileURLWithPath: p12Path)
        }
        if let outDirPath = UserDefaults.standard.string(forKey: lastOutputDirKey) {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: outDirPath, isDirectory: &isDir), isDir.boolValue {
                customOutputDirectory = URL(fileURLWithPath: outDirPath)
            }
        }
    }

    private func openFilePanel(title: String, allowedExtensions: [String]) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = allowedExtensions.compactMap { UTType(filenameExtension: $0) }
        return panel.runModal() == .OK ? panel.url : nil
    }
}
