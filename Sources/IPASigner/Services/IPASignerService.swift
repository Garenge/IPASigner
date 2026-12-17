import Foundation

public enum IPASignerError: LocalizedError {
    case appBundleNotFound
    case invalidInfoPlist(String)
    case p12CertificateNotFound
    case invalidProfileEntitlements

    public var errorDescription: String? {
        switch self {
        case .appBundleNotFound:
            return "未在 IPA 的 Payload 目录中找到 .app 包"
        case let .invalidInfoPlist(path):
            return "无法读取 Info.plist: \(path)"
        case .p12CertificateNotFound:
            return "从 P12 文件中未找到有效的代码签名证书（请检查密码是否正确）"
        case .invalidProfileEntitlements:
            return "描述文件中缺少有效的 Entitlements"
        }
    }
}

public enum IPASignerService {
    private static let outputTimestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd_HHmmss"
        return df
    }()

    public static func defaultOutputFileName(for ipaURL: URL, date: Date = Date()) -> String {
        let base = ipaURL.deletingPathExtension().lastPathComponent
        let stamp = outputTimestampFormatter.string(from: date)
        return "\(base)_resigned_\(stamp).ipa"
    }

    public static func normalizedIPAFileName(_ raw: String, for ipaURL: URL, date: Date = Date()) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return defaultOutputFileName(for: ipaURL, date: date)
        }
        if trimmed.lowercased().hasSuffix(".ipa") {
            return trimmed
        }
        return "\(trimmed).ipa"
    }

    /// Expands wildcard `application-identifier` and `keychain-access-groups` for a concrete Bundle ID.
    public static func expandEntitlements(
        profileEntitlements: [String: Any],
        teamID: String,
        bundleID: String
    ) -> [String: Any] {
        var result = profileEntitlements
        let wildcard = "\(teamID).*"
        let concrete = "\(teamID).\(bundleID)"

        if let appID = result["application-identifier"] as? String, appID.hasSuffix(".*") {
            result["application-identifier"] = concrete
        }

        if let groups = result["keychain-access-groups"] as? [String] {
            let expanded = groups
                .filter { $0 != "com.apple.token" }
                .map { $0 == wildcard ? concrete : $0 }
            result["keychain-access-groups"] = expanded
        }

        return result
    }

    /// Rewrites an extension Bundle ID when the main app Bundle ID is changed.
    public static func rebasedExtensionBundleID(
        extensionBundleID: String,
        oldMainBundleID: String,
        newMainBundleID: String
    ) -> String {
        let oldPrefix = "\(oldMainBundleID)."
        if extensionBundleID.hasPrefix(oldPrefix) {
            let suffix = String(extensionBundleID.dropFirst(oldPrefix.count))
            return "\(newMainBundleID).\(suffix)"
        }
        let fallbackSuffix = extensionBundleID.split(separator: ".").last.map(String.init) ?? "Extension"
        return "\(newMainBundleID).\(fallbackSuffix)"
    }

    public static func inspectIPA(at ipaURL: URL) async throws -> IPAInfo {
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPASigner_Inspect_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        try await ShellRunner.runChecked("/usr/bin/unzip", arguments: ["-q", ipaURL.path, "-d", workDir.path])
        let appURL = try findAppBundle(in: workDir)
        let infoPlist = try loadPlistDictionary(at: appURL.appendingPathComponent("Info.plist"))

        let appName = (infoPlist["CFBundleDisplayName"] as? String)
            ?? (infoPlist["CFBundleName"] as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        let bundleID = infoPlist["CFBundleIdentifier"] as? String ?? ""
        let version = infoPlist["CFBundleShortVersionString"] as? String ?? "-"
        let build = infoPlist["CFBundleVersion"] as? String ?? "-"

        var plugins: [IPAPluginInfo] = []
        let pluginsDir = appURL.appendingPathComponent("PlugIns")
        if let items = try? FileManager.default.contentsOfDirectory(at: pluginsDir, includingPropertiesForKeys: nil) {
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where item.pathExtension == "appex" {
                let extPlist = try? loadPlistDictionary(at: item.appendingPathComponent("Info.plist"))
                let extBid = extPlist?["CFBundleIdentifier"] as? String ?? "-"
                plugins.append(IPAPluginInfo(name: item.lastPathComponent, bundleID: extBid))
            }
        }

        var frameworks: [String] = []
        let frameworksDir = appURL.appendingPathComponent("Frameworks")
        if let items = try? FileManager.default.contentsOfDirectory(at: frameworksDir, includingPropertiesForKeys: nil) {
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where item.pathExtension == "framework" || item.pathExtension == "dylib" {
                frameworks.append(item.lastPathComponent)
            }
        }

        return IPAInfo(
            fileURL: ipaURL,
            appName: appName,
            bundleID: bundleID,
            version: version,
            build: build,
            plugins: plugins,
            frameworks: frameworks
        )
    }

    public static func sign(
        request: SigningRequest,
        onLog: @escaping @Sendable (LogLevel, String) -> Void
    ) async throws -> URL {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("IPASigner_Sign_\(UUID().uuidString)")
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        // 1. Resolve signing certificate (Keychain or temporary keychain from .p12)
        let certID: String
        let keychainArgs: [String]

        switch request.certificate {
        case let .keychain(sha1):
            certID = sha1
            keychainArgs = []
            onLog(.info, "使用钥匙串证书: \(sha1)")

        case let .p12(p12URL, password):
            onLog(.info, "正在导入 P12 到临时钥匙串: \(p12URL.lastPathComponent)")
            let tmpKeychain = workDir.appendingPathComponent("tmp.keychain-db")
            let kcPass = "tmp_\(UUID().uuidString)"

            try await ShellRunner.runChecked("/usr/bin/security", arguments: ["create-keychain", "-p", kcPass, tmpKeychain.path])
            try await ShellRunner.runChecked("/usr/bin/security", arguments: ["set-keychain-settings", "-lut", "3600", tmpKeychain.path])
            try await ShellRunner.runChecked("/usr/bin/security", arguments: ["unlock-keychain", "-p", kcPass, tmpKeychain.path])
            try await ShellRunner.runChecked(
                "/usr/bin/security",
                arguments: ["import", p12URL.path, "-k", tmpKeychain.path, "-P", password, "-T", "/usr/bin/codesign", "-A"]
            )
            try await ShellRunner.runChecked(
                "/usr/bin/security",
                arguments: ["set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", kcPass, tmpKeychain.path]
            )

            let idResult = try await ShellRunner.runChecked(
                "/usr/bin/security",
                arguments: ["find-identity", "-p", "codesigning", tmpKeychain.path]
            )
            let identities = KeychainService.parseIdentities(from: idResult.stdoutString)
            guard let first = identities.first else {
                throw IPASignerError.p12CertificateNotFound
            }
            certID = first.sha1
            keychainArgs = ["--keychain", tmpKeychain.path]
            onLog(.info, "已从 P12 读取证书: \(first.name) (\(first.sha1))")
        }

        // 2. Extract profile entitlements dictionary
        guard let profileRoot = try PropertyListSerialization.propertyList(
            from: request.profile.rawPlistData,
            options: [],
            format: nil
        ) as? [String: Any],
              let baseEntitlements = profileRoot["Entitlements"] as? [String: Any] else {
            throw IPASignerError.invalidProfileEntitlements
        }

        // 3. Unpack IPA
        onLog(.info, "正在解压 \(request.ipaURL.lastPathComponent)...")
        try await ShellRunner.runChecked("/usr/bin/unzip", arguments: ["-q", request.ipaURL.path, "-d", workDir.path])
        let appURL = try findAppBundle(in: workDir)
        let appInfoURL = appURL.appendingPathComponent("Info.plist")
        var appInfo = try loadPlistDictionary(at: appInfoURL)
        guard let originalMainBundleID = appInfo["CFBundleIdentifier"] as? String else {
            throw IPASignerError.invalidInfoPlist(appInfoURL.path)
        }

        let effectiveMainBundleID: String
        if let custom = request.customBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty, custom != originalMainBundleID {
            effectiveMainBundleID = custom
            appInfo["CFBundleIdentifier"] = custom
            try savePlistDictionary(appInfo, to: appInfoURL)
            onLog(.info, "已修改主 App Bundle ID: \(originalMainBundleID) -> \(custom)")
        } else {
            effectiveMainBundleID = originalMainBundleID
        }

        // 4. Sign Frameworks & dylibs
        let frameworksDir = appURL.appendingPathComponent("Frameworks")
        if let items = try? fm.contentsOfDirectory(at: frameworksDir, includingPropertiesForKeys: nil) {
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where item.pathExtension == "dylib" || item.pathExtension == "framework" {
                onLog(.info, "正在签名组件: \(item.lastPathComponent)")
                try await ShellRunner.runChecked(
                    "/usr/bin/codesign",
                    arguments: ["-f", "-s", certID] + keychainArgs + [item.path]
                )
            }
        }

        // 5. Sign PlugIns (*.appex)
        let pluginsDir = appURL.appendingPathComponent("PlugIns")
        if let items = try? fm.contentsOfDirectory(at: pluginsDir, includingPropertiesForKeys: nil) {
            for appex in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where appex.pathExtension == "appex" {
                let extInfoURL = appex.appendingPathComponent("Info.plist")
                var extInfo = try loadPlistDictionary(at: extInfoURL)
                let origExtBid = extInfo["CFBundleIdentifier"] as? String ?? "\(effectiveMainBundleID).Extension"
                let effectiveExtBid: String
                if effectiveMainBundleID != originalMainBundleID {
                    effectiveExtBid = rebasedExtensionBundleID(
                        extensionBundleID: origExtBid,
                        oldMainBundleID: originalMainBundleID,
                        newMainBundleID: effectiveMainBundleID
                    )
                    extInfo["CFBundleIdentifier"] = effectiveExtBid
                    try savePlistDictionary(extInfo, to: extInfoURL)
                } else {
                    effectiveExtBid = origExtBid
                }

                let extProfileDst = appex.appendingPathComponent("embedded.mobileprovision")
                try? fm.removeItem(at: extProfileDst)
                try fm.copyItem(at: request.profile.fileURL, to: extProfileDst)

                let extEnt = expandEntitlements(
                    profileEntitlements: baseEntitlements,
                    teamID: request.profile.teamIdentifier,
                    bundleID: effectiveExtBid
                )
                let extEntURL = workDir.appendingPathComponent("ent_\(appex.lastPathComponent).plist")
                try savePlistDictionary(extEnt, to: extEntURL)

                onLog(.info, "正在签名扩展: \(appex.lastPathComponent) (\(request.profile.teamIdentifier).\(effectiveExtBid))")
                try await ShellRunner.runChecked(
                    "/usr/bin/codesign",
                    arguments: ["-f", "-s", certID] + keychainArgs + [
                        "--entitlements", extEntURL.path,
                        "--generate-entitlement-der",
                        appex.path
                    ]
                )
            }
        }

        // 6. Sign main .app
        let appProfileDst = appURL.appendingPathComponent("embedded.mobileprovision")
        try? fm.removeItem(at: appProfileDst)
        try fm.copyItem(at: request.profile.fileURL, to: appProfileDst)

        let appEnt = expandEntitlements(
            profileEntitlements: baseEntitlements,
            teamID: request.profile.teamIdentifier,
            bundleID: effectiveMainBundleID
        )
        let appEntURL = workDir.appendingPathComponent("ent_app.plist")
        try savePlistDictionary(appEnt, to: appEntURL)

        onLog(.info, "正在签名主程序: \(appURL.lastPathComponent) (\(request.profile.teamIdentifier).\(effectiveMainBundleID))")
        try await ShellRunner.runChecked(
            "/usr/bin/codesign",
            arguments: ["-f", "-s", certID] + keychainArgs + [
                "--entitlements", appEntURL.path,
                "--generate-entitlement-der",
                appURL.path
            ]
        )

        // 7. Verify signature
        onLog(.info, "正在校验签名完整性 (codesign --verify --deep --strict)...")
        try await ShellRunner.runChecked(
            "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", appURL.path]
        )
        onLog(.success, "签名校验通过")

        // 8. Repack IPA
        onLog(.info, "正在重新打包 IPA...")
        try? fm.removeItem(at: request.outputURL)
        try await ShellRunner.runChecked(
            "/usr/bin/zip",
            arguments: ["-qr", request.outputURL.path, "Payload"],
            currentDirectory: workDir
        )
        onLog(.success, "打包完成: \(request.outputURL.path)")
        return request.outputURL
    }

    private static func findAppBundle(in workDir: URL) throws -> URL {
        let payloadDir = workDir.appendingPathComponent("Payload")
        let items = try FileManager.default.contentsOfDirectory(at: payloadDir, includingPropertiesForKeys: nil)
        guard let appURL = items.first(where: { $0.pathExtension == "app" }) else {
            throw IPASignerError.appBundleNotFound
        }
        return appURL
    }

    private static func loadPlistDictionary(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        guard let dict = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) as? [String: Any] else {
            throw IPASignerError.invalidInfoPlist(url.path)
        }
        return dict
    }

    private static func savePlistDictionary(_ dict: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
    }
}
