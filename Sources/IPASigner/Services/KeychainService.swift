import Foundation

public enum KeychainService {
    public struct CertificateMetadata: Sendable {
        public let sha1: String
        public let commonName: String
        public let organization: String
        public let teamID: String
        public let expirationDate: Date?
    }

    public static func listCodeSigningIdentities() async throws -> [CertificateIdentity] {
        let result = try await ShellRunner.runChecked(
            "/usr/bin/security",
            arguments: ["find-identity", "-v", "-p", "codesigning"]
        )
        let baseIdentities = parseIdentities(from: result.stdoutString)
        guard !baseIdentities.isEmpty else { return [] }

        let targetHashes = Set(baseIdentities.map(\.sha1))
        let metadataByHash = (try? await loadCertificateMetadata(matching: targetHashes)) ?? [:]

        return baseIdentities.map { item in
            guard let meta = metadataByHash[item.sha1] else { return item }
            return buildEnrichedIdentity(sha1: item.sha1, fallbackName: item.name, metadata: meta)
        }
    }

    public static func parseIdentities(from output: String) -> [CertificateIdentity] {
        // Matches lines like: 1) 7092967F9C5D6DAC8E3960EFC81827245223B8F2 "Apple Development: Name (ID)"
        let pattern = #"^\s*\d+\)\s+([A-F0-9]{40})\s+"([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else {
            return []
        }

        let nsString = output as NSString
        let matches = regex.matches(in: output, range: NSRange(location: 0, length: nsString.length))
        var seen = Set<String>()
        var identities: [CertificateIdentity] = []

        for match in matches where match.numberOfRanges == 3 {
            let sha1 = nsString.substring(with: match.range(at: 1)).uppercased()
            let name = nsString.substring(with: match.range(at: 2))
            if seen.insert(sha1).inserted {
                identities.append(CertificateIdentity(sha1: sha1, name: name))
            }
        }
        return identities
    }

    public static func parseCertificateMetadata(from opensslOutput: String) -> CertificateMetadata? {
        var sha1 = ""
        var cn = ""
        var org = ""
        var ou = ""
        var notAfterRaw = ""

        for rawLine in opensslOutput.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("sha1 Fingerprint=") || line.hasPrefix("SHA1 Fingerprint=") {
                if let idx = line.firstIndex(of: "=") {
                    sha1 = line[line.index(after: idx)...]
                        .replacingOccurrences(of: ":", with: "")
                        .trimmingCharacters(in: .whitespaces)
                        .uppercased()
                }
            } else if line.hasPrefix("CN=") {
                cn = String(line.dropFirst(3))
            } else if line.hasPrefix("O=") {
                org = String(line.dropFirst(2))
            } else if line.hasPrefix("OU=") {
                ou = String(line.dropFirst(3))
            } else if line.hasPrefix("notAfter=") {
                notAfterRaw = String(line.dropFirst(9))
            }
        }

        guard !sha1.isEmpty else { return nil }
        return CertificateMetadata(
            sha1: sha1,
            commonName: cn,
            organization: org,
            teamID: ou,
            expirationDate: parseOpenSSLDate(notAfterRaw)
        )
    }

    public static func buildEnrichedIdentity(
        sha1: String,
        fallbackName: String,
        metadata: CertificateMetadata
    ) -> CertificateIdentity {
        let cn = metadata.commonName.isEmpty ? fallbackName : metadata.commonName
        let (certType, holderName) = splitCommonName(cn)
        let org = metadata.organization
        let isPersonal: Bool
        if org.isEmpty || holderName.isEmpty {
            isPersonal = true
        } else {
            isPersonal = org.caseInsensitiveCompare(holderName) == .orderedSame
        }

        return CertificateIdentity(
            sha1: sha1,
            name: cn,
            organization: org,
            teamID: metadata.teamID,
            certType: certType,
            isPersonal: isPersonal,
            expirationDate: metadata.expirationDate
        )
    }

    private static func splitCommonName(_ cn: String) -> (certType: String, holderName: String) {
        // e.g. "Apple Development: ZHANGPENG LIU (UQZMWUB6BY)"
        guard let colonRange = cn.range(of: ": ") else {
            return ("", cn)
        }
        let certType = String(cn[..<colonRange.lowerBound])
        var rest = String(cn[colonRange.upperBound...])
        if let parenRange = rest.range(of: " (", options: .backwards), rest.hasSuffix(")") {
            rest = String(rest[..<parenRange.lowerBound])
        }
        return (certType, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func loadCertificateMetadata(matching hashes: Set<String>) async throws -> [String: CertificateMetadata] {
        let pemResult = try await ShellRunner.runChecked(
            "/usr/bin/security",
            arguments: ["find-certificate", "-a", "-p"]
        )
        let pemText = pemResult.stdoutString
        let blocks = extractPEMBlocks(from: pemText)

        var map: [String: CertificateMetadata] = [:]
        for pem in blocks {
            guard let pemData = pem.data(using: .utf8) else { continue }
            guard let out = try? await ShellRunner.runChecked(
                "/usr/bin/openssl",
                arguments: ["x509", "-noout", "-fingerprint", "-sha1", "-subject", "-enddate", "-nameopt", "sep_multiline,utf8"],
                stdinData: pemData
            ) else { continue }

            if let meta = parseCertificateMetadata(from: out.stdoutString), hashes.contains(meta.sha1) {
                map[meta.sha1] = meta
                if map.count == hashes.count {
                    break
                }
            }
        }
        return map
    }

    private static func extractPEMBlocks(from text: String) -> [String] {
        let begin = "-----BEGIN CERTIFICATE-----"
        let end = "-----END CERTIFICATE-----"
        var blocks: [String] = []
        var searchStart = text.startIndex

        while let bRange = text.range(of: begin, range: searchStart..<text.endIndex),
              let eRange = text.range(of: end, range: bRange.upperBound..<text.endIndex) {
            blocks.append(String(text[bRange.lowerBound..<eRange.upperBound]))
            searchStart = eRange.upperBound
        }
        return blocks
    }

    private static func parseOpenSSLDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["MMM dd HH:mm:ss yyyy zzz", "MMM  d HH:mm:ss yyyy zzz", "MMM d HH:mm:ss yyyy zzz"] {
            df.dateFormat = format
            if let date = df.date(from: trimmed) {
                return date
            }
        }
        return nil
    }
}
