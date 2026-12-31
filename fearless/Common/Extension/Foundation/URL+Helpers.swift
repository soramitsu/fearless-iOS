import Foundation

extension URL {
    /// The host as it is shown: letters, digits, dots and hyphens, an international name in its `xn--` form. A host
    /// with any other character stays percent-encoded.
    var shownHost: String? {
        if let host, !host.isEmpty, host.utf8.allSatisfy({ byte in
            (97 ... 122).contains(byte) || (65 ... 90).contains(byte) || (48 ... 57).contains(byte) || byte == 45 || byte == 46
        }) {
            return host
        }
        let encoded = URLComponents(url: self, resolvingAgainstBaseURL: true)?.percentEncodedHost
        return encoded?.isEmpty == false ? encoded : nil
    }

    static func twitterAddress(for account: String) -> URL? {
        URL(string: "https://twitter.com/\(account)")
    }

    static func riotAddress(for name: String) -> URL? {
        URL(string: "https://matrix.to/#/\(name)")
    }
}
