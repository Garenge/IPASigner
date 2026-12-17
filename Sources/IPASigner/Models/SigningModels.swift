import Foundation

public enum CertificateSourceMode: String, CaseIterable, Identifiable, Sendable {
    case keychain = "钥匙串证书"
    case p12File = "P12 文件"

    public var id: String { rawValue }
}

public struct CertificateIdentity: Identifiable, Hashable, Sendable {
    public let sha1: String
    public let name: String
    public let organization: String
    public let teamID: String
    public let certType: String
    public let isPersonal: Bool
    public let expirationDate: Date?

    public var id: String { sha1 }

    public init(
        sha1: String,
        name: String,
        organization: String = "",
        teamID: String = "",
        certType: String = "",
        isPersonal: Bool = true,
        expirationDate: Date? = nil
    ) {
        self.sha1 = sha1
        self.name = name
        self.organization = organization
        self.teamID = teamID
        self.certType = certType
        self.isPersonal = isPersonal
        self.expirationDate = expirationDate
    }

    public var displayLabel: String {
        if organization.isEmpty {
            return isPersonal ? "\(name) (个人)" : name
        }
        if isPersonal {
            return "\(name) (\(organization) · 个人)"
        }
        return "\(name) (\(organization))"
    }
}

public struct ProvisioningProfileInfo: Sendable {
    public let fileURL: URL
    public let name: String
    public let appIDName: String
    public let teamName: String
    public let teamIdentifier: String
    public let applicationIdentifier: String
    public let isWildcard: Bool
    public let explicitBundleID: String?
    public let getTaskAllow: Bool
    public let creationDate: Date?
    public let expirationDate: Date?
    public let certificateSHA1s: Set<String>
    public let rawPlistData: Data

    public var isExpired: Bool {
        guard let expirationDate else { return false }
        return expirationDate < Date()
    }
}

public struct IPAPluginInfo: Identifiable, Hashable, Sendable {
    public let name: String
    public let bundleID: String

    public var id: String { "\(name)-\(bundleID)" }
}

public struct IPAInfo: Sendable {
    public let fileURL: URL
    public let appName: String
    public let bundleID: String
    public let version: String
    public let build: String
    public let plugins: [IPAPluginInfo]
    public let frameworks: [String]
}

public struct ConnectedDevice: Identifiable, Hashable, Sendable {
    public let identifier: String
    public let name: String
    public let model: String
    public let osVersion: String

    public var id: String { identifier }

    public var displayTitle: String {
        if osVersion.isEmpty {
            return "\(name) (\(model))"
        }
        return "\(name) · \(model) (iOS \(osVersion))"
    }
}

public enum SigningCertificateInput: Sendable {
    case keychain(sha1: String)
    case p12(url: URL, password: String)
}

public struct SigningRequest: Sendable {
    public let ipaURL: URL
    public let profile: ProvisioningProfileInfo
    public let certificate: SigningCertificateInput
    public let customBundleID: String?
    public let outputURL: URL
}

public enum LogLevel: Sendable {
    case info
    case success
    case warning
    case error
}

public struct LogEntry: Identifiable, Sendable {
    public let id = UUID()
    public let timestamp: Date
    public let level: LogLevel
    public let message: String

    public init(level: LogLevel = .info, message: String, timestamp: Date = Date()) {
        self.level = level
        self.message = message
        self.timestamp = timestamp
    }
}
