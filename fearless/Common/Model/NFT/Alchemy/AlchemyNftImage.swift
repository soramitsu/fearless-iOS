import Foundation

struct AlchemyNftImage: Decodable {
    let cachedUrl: String?
    let thumbnailUrl: String?
    let originalUrl: String?
    let contentType: String?

    var media: NFTMedia {
        NFTMedia(
            thumbnail: thumbnailUrl ?? cachedUrl,
            mediaPath: originalUrl ?? cachedUrl,
            format: contentType?.split(separator: "/").last.map { String($0) }
        )
    }
}
