import Foundation

extension URL {
    var normalizedIpfsURL: URL? {
        guard scheme?.lowercased() == "ipfs" else {
            return self
        }

        var resource = String(absoluteString.dropFirst("ipfs:".count))
        while resource.hasPrefix("/") {
            resource.removeFirst()
        }
        if resource.hasPrefix("ipfs/") {
            resource.removeFirst("ipfs/".count)
        }
        guard !resource.isEmpty else {
            return nil
        }

        return URL(string: "https://ipfs.io/ipfs/\(resource)")
    }
}
