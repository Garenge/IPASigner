import Foundation

public enum KeychainService {
    public static func listCodeSigningIdentities() async throws -> [CertificateIdentity] {
        let result = try await ShellRunner.runChecked(
            "/usr/bin/security",
            arguments: ["find-identity", "-v", "-p", "codesigning"]
        )
        return parseIdentities(from: result.stdoutString)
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
}
