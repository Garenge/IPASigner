import Foundation

public enum ProfileParserError: LocalizedError {
    case invalidFormat(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidFormat(reason):
            return "无法解析描述文件: \(reason)"
        }
    }
}

public enum ProfileParser {
    public static func parse(fileURL: URL) async throws -> ProvisioningProfileInfo {
        let cmsResult = try await ShellRunner.runChecked(
            "/usr/bin/security",
            arguments: ["cms", "-D", "-i", fileURL.path]
        )

        let plistData = cmsResult.stdout
        guard let root = try PropertyListSerialization.propertyList(
            from: plistData,
            options: [],
            format: nil
        ) as? [String: Any] else {
            throw ProfileParserError.invalidFormat("顶层不是字典结构")
        }

        let name = root["Name"] as? String ?? fileURL.deletingPathExtension().lastPathComponent
        let appIDName = root["AppIDName"] as? String ?? "-"
        let teamName = root["TeamName"] as? String ?? "-"
        let teamIDs = root["TeamIdentifier"] as? [String] ?? []
        guard let teamID = teamIDs.first, !teamID.isEmpty else {
            throw ProfileParserError.invalidFormat("缺少 TeamIdentifier")
        }

        guard let entitlements = root["Entitlements"] as? [String: Any],
              let appID = entitlements["application-identifier"] as? String else {
            throw ProfileParserError.invalidFormat("缺少 Entitlements 或 application-identifier")
        }

        let isWildcard = appID.hasSuffix(".*")
        let explicitBundleID: String?
        if isWildcard {
            explicitBundleID = nil
        } else {
            let prefix = "\(teamID)."
            explicitBundleID = appID.hasPrefix(prefix) ? String(appID.dropFirst(prefix.count)) : appID
        }

        let getTaskAllow = entitlements["get-task-allow"] as? Bool ?? false
        let creationDate = root["CreationDate"] as? Date
        let expirationDate = root["ExpirationDate"] as? Date

        var sha1Set = Set<String>()
        if let certs = root["DeveloperCertificates"] as? [Data] {
            for certDER in certs {
                if let sha1 = try? await extractSHA1(fromDER: certDER) {
                    sha1Set.insert(sha1)
                }
            }
        }

        return ProvisioningProfileInfo(
            fileURL: fileURL,
            name: name,
            appIDName: appIDName,
            teamName: teamName,
            teamIdentifier: teamID,
            applicationIdentifier: appID,
            isWildcard: isWildcard,
            explicitBundleID: explicitBundleID,
            getTaskAllow: getTaskAllow,
            creationDate: creationDate,
            expirationDate: expirationDate,
            certificateSHA1s: sha1Set,
            rawPlistData: plistData
        )
    }

    private static func extractSHA1(fromDER der: Data) async throws -> String? {
        let result = try await ShellRunner.runChecked(
            "/usr/bin/openssl",
            arguments: ["x509", "-inform", "DER", "-noout", "-fingerprint", "-sha1"],
            stdinData: der
        )
        let output = result.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let eqIndex = output.firstIndex(of: "=") else { return nil }
        let raw = output[output.index(after: eqIndex)...]
        return raw.replacingOccurrences(of: ":", with: "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}
