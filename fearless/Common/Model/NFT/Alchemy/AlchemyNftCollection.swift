import Foundation

struct AlchemyNftCollectionsResponse: Decodable {
    let contracts: [AlchemyNftCollection]?
    let totalCount: UInt32
    let pageKey: String?
}

struct AlchemyNftCollection: Decodable {
    let address: String?
    let totalBalance: UInt32?
    let numDistinctTokensOwned: UInt32?
    let isSpam: Bool?
    let tokenId: String?
    let name: String?
    let title: String?
    let symbol: String?
    let totalSupply: String?
    let tokenType: NFTTokenType?
    let contractDeployer: String?
    let deployedBlockNumber: UInt64?
    let openSea: AlchemyNftOpenseaInfo?
    let media: [AlchemyNftMediaInfo]?

    private enum CodingKeys: String, CodingKey {
        case address, totalBalance, numDistinctTokensOwned, isSpam, tokenId, name, title, symbol, totalSupply
        case tokenType, contractDeployer, deployedBlockNumber, openSea, openSeaMetadata, openseaMetadata, media
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        address = try container.decodeIfPresent(String.self, forKey: .address)
        totalBalance = try container.decodeIfPresent(UInt32.self, forKey: .totalBalance)
        numDistinctTokensOwned = try container.decodeIfPresent(UInt32.self, forKey: .numDistinctTokensOwned)
        isSpam = (try? container.decode(Bool.self, forKey: .isSpam)) ??
            (try? container.decode(String.self, forKey: .isSpam)).flatMap { Bool($0) }
        tokenId = try container.decodeIfPresent(String.self, forKey: .tokenId)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
        totalSupply = try container.decodeIfPresent(String.self, forKey: .totalSupply)
        tokenType = try? container.decode(NFTTokenType.self, forKey: .tokenType)
        contractDeployer = try container.decodeIfPresent(String.self, forKey: .contractDeployer)
        deployedBlockNumber = try container.decodeIfPresent(UInt64.self, forKey: .deployedBlockNumber)
        openSea = (try? container.decode(AlchemyNftOpenseaInfo.self, forKey: .openSeaMetadata)) ??
            (try? container.decode(AlchemyNftOpenseaInfo.self, forKey: .openseaMetadata)) ??
            (try? container.decode(AlchemyNftOpenseaInfo.self, forKey: .openSea))
        media = try container.decodeIfPresent([AlchemyNftMediaInfo].self, forKey: .media)
    }
}
