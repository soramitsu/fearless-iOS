import Foundation

struct AlchemyNftSpamInfo: Decodable {
    let isSpam: String?
    let classifications: [String]?
}

struct AlchemyNftContractInfo: Decodable {
    let address: String?
}

struct AlchemyNftTokenMetadata: Decodable {
    let tokenType: NFTTokenType?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tokenType = try? container.decode(NFTTokenType.self, forKey: .tokenType)
    }

    private enum CodingKeys: String, CodingKey { case tokenType }
}

struct AlchemyNftId: Decodable {
    let tokenId: String?
    let tokenMetadata: AlchemyNftTokenMetadata?
}

struct AlchemyNftMetadata: Decodable {
    let name: String?
    let description: String?
    let backgroundColor: String?
    let poster: String?

    private enum CodingKeys: String, CodingKey { case name, description, backgroundColor, poster, image }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try? container.decode(String.self, forKey: .name)
        description = try? container.decode(String.self, forKey: .description)
        backgroundColor = try? container.decode(String.self, forKey: .backgroundColor)
        poster = (try? container.decode(String.self, forKey: .image)) ??
            (try? container.decode(String.self, forKey: .poster))
    }
}

struct AlchemyNftInfo: Decodable {
    private enum CodingKeys: String, CodingKey {
        case title, name, description, media, id, balance, contract, metadata, spamInfo, contractMetadata
        case tokenId, tokenType, image, raw
    }

    let title: String?
    let description: String?
    let media: [AlchemyNftMediaInfo]?
    let id: AlchemyNftId?
    let tokenId: String?
    let tokenType: NFTTokenType?
    let balance: String?
    let contract: AlchemyNftContractInfo?
    let metadata: AlchemyNftMetadata?
    let spamInfo: AlchemyNftSpamInfo?
    let contractMetadata: AlchemyNftCollection?
    let image: AlchemyNftImage?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? container.decode(String.self, forKey: .name)) ??
            (try? container.decode(String.self, forKey: .title))
        id = try? container.decode(AlchemyNftId.self, forKey: .id)
        tokenId = (try? container.decode(String.self, forKey: .tokenId)) ?? id?.tokenId
        tokenType = (try? container.decode(NFTTokenType.self, forKey: .tokenType)) ?? id?.tokenMetadata?.tokenType
        description = try? container.decode(String.self, forKey: .description)
        media = try? container.decode([AlchemyNftMediaInfo].self, forKey: .media)
        balance = try? container.decode(String.self, forKey: .balance)
        contract = try? container.decode(AlchemyNftContractInfo.self, forKey: .contract)
        let raw = try? container.decode(AlchemyNftRaw.self, forKey: .raw)
        metadata = raw?.metadata ?? (try? container.decode(AlchemyNftMetadata.self, forKey: .metadata))
        spamInfo = try? container.decode(AlchemyNftSpamInfo.self, forKey: .spamInfo)
        contractMetadata = (try? container.decode(AlchemyNftCollection.self, forKey: .contractMetadata)) ??
            (try? container.decode(AlchemyNftCollection.self, forKey: .contract))
        image = try? container.decode(AlchemyNftImage.self, forKey: .image)
    }
}

struct AlchemyNftRaw: Decodable {
    let metadata: AlchemyNftMetadata?
}

struct AlchemyOwnedNftsResponse: Decodable {
    let ownedNfts: [AlchemyNftInfo]?
    let pageKey: String?
}

struct AlchemyNftsResponse: Decodable {
    let nfts: [AlchemyNftInfo]?
    let nextToken: String?

    private enum CodingKeys: String, CodingKey { case nfts, nextToken, pageKey }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        nfts = try container.decodeIfPresent([AlchemyNftInfo].self, forKey: .nfts)
        nextToken = try container.decodeIfPresent(String.self, forKey: .pageKey) ??
            container.decodeIfPresent(String.self, forKey: .nextToken)
    }
}

struct AlchemyOwnersResponse: Decodable {
    let owners: [String]?
}
