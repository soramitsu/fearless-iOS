import FearlessWalletConnect
import Foundation

/// ERC-4361 binds the sign-in message to the origin WalletConnect Verify authenticated.
enum EthereumSignIn {
    static func validate(_ text: String, context: VerifyContext, address: String, chainID: String, now: Date = Date()) throws {
        let marker = " wants you to sign in with your Ethereum account"
        guard text.range(of: marker.dropFirst(), options: .caseInsensitive) != nil else { return }
        let invalid = JSONRPCError(code: -32602, message: "The website requested a malformed Sign-In with Ethereum message.")
        var lines = text.components(separatedBy: "\n")[...]
        guard let header = lines.popFirst(), header.hasSuffix(marker + ":") else { throw invalid }
        let origin = String(header.dropLast(marker.count + 1))
        guard !origin.isEmpty, let declared = webOrigin(origin.contains("://") ? origin : "https://" + origin) else { throw invalid }
        guard context.validation == .valid, !context.isScam, let verified = webOrigin(context.origin),
              declared.host == verified.host, declared.port == verified.port else {
            throw JSONRPCError(code: 4100, message: "The sign-in domain must match the website verified by WalletConnect.")
        }
        // Live EVM accounts are returned by the engine in EIP-55 form.
        guard let messageAddress = lines.popFirst(), messageAddress.wholeMatch(of: #/0x[0-9a-fA-F]{40}/#) != nil,
              messageAddress == address || messageAddress == address.lowercased() else {
            throw JSONRPCError(code: 4100, message: "The sign-in address must match the connected Ethereum account.")
        }
        guard lines.popFirst() == "" else { throw invalid }
        if lines.dropFirst().first == "" {
            guard let statement = lines.popFirst(), statement.wholeMatch(of: #/[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;= ]*/#) != nil else { throw invalid }
        }
        guard lines.popFirst() == "",
              let uri = field("URI", in: &lines), isURI(uri),
              lines.popFirst() == "Version: 1" else { throw invalid }
        guard let chain = field("Chain ID", in: &lines), chain == chainID else {
            throw JSONRPCError(code: 4100, message: "The sign-in chain must match the wallet connection.")
        }
        guard let nonce = field("Nonce", in: &lines), nonce.wholeMatch(of: #/[A-Za-z0-9]{8,}/#) != nil,
              let issued = field("Issued At", in: &lines), timestamp(issued) != nil else { throw invalid }
        if let expiry = field("Expiration Time", in: &lines) {
            guard let date = timestamp(expiry) else { throw invalid }
            guard now < date else { throw JSONRPCError(code: 4100, message: "This sign-in request has expired.") }
        }
        if let starts = field("Not Before", in: &lines) {
            guard let date = timestamp(starts) else { throw invalid }
            guard now >= date else { throw JSONRPCError(code: 4100, message: "This sign-in request is not valid yet.") }
        }
        if let id = field("Request ID", in: &lines) {
            guard id.wholeMatch(of: #/(?:[A-Za-z0-9\-._~!$&'()*+,;=:@]|%[A-Fa-f0-9]{2})*/#) != nil else { throw invalid }
        }
        if lines.first == "Resources:" {
            lines.removeFirst()
            for line in lines {
                guard line.hasPrefix("- "), isURI(String(line.dropFirst(2))) else { throw invalid }
            }
        } else if !lines.isEmpty { throw invalid }
    }

    private static func webOrigin(_ value: String) -> (host: String, port: Int)? {
        guard let url = URLComponents(string: value, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.path.isEmpty, url.query == nil, url.fragment == nil,
              let encodedHost = url.percentEncodedHost, !encodedHost.contains("%") else { return nil }
        // Foundation also returns a nil port when the supplied decimal overflows Int.
        if url.port == nil, value.lowercased() != "https://" + encodedHost.lowercased() { return nil }
        let port = url.port ?? 443
        guard (1...65535).contains(port) else { return nil }
        return (host.lowercased(), port)
    }

    private static func field(_ name: String, in lines: inout ArraySlice<String>) -> String? {
        let prefix = name + ": "
        guard let line = lines.first, line.hasPrefix(prefix) else { return nil }
        lines.removeFirst()
        return String(line.dropFirst(prefix.count))
    }

    private static func isURI(_ value: String) -> Bool {
        guard value.utf8.allSatisfy({ (33...126).contains($0) }),
              let url = URL(string: value, encodingInvalidCharacters: false) else { return false }
        return url.scheme != nil
    }

    private static func timestamp(_ value: String) -> Date? {
        guard value.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}[Tt][0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:[Zz]|[+-][0-9]{2}:[0-9]{2})/#) != nil else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = value.contains(".") ? "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX" : "yyyy-MM-dd'T'HH:mm:ssXXXXX"
        formatter.isLenient = false
        return formatter.date(from: value.uppercased())
    }
}
