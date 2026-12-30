import BigInt
import Foundation
import SSFCrypto
import WalletCore

extension EVMPermit2Allowance {
    /// Permit2's deployed PermitHash and EIP712 contracts define these exact type strings.
    func signingPreimage() throws -> Data {
        func hash(_ text: String) throws -> Data { try Data(text.utf8).keccak256() }
        func addressWord(_ value: String) throws -> Data {
            try Data(repeating: 0, count: 12) + EVMWebsiteCall.address(value)
        }
        func uint(_ text: String, _ width: Int) throws -> Data {
            guard !text.isEmpty, text.utf8.count <= 78, text.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = BigUInt(text), number.bitWidth <= width else {
                throw WalletError.transferRejected("Invalid Permit2 allowance value.")
            }
            let bytes = number.serialize()
            return Data(repeating: 0, count: 32 - bytes.count) + bytes
        }
        let domainType = "EIP712Domain(string name,uint256 chainId,address verifyingContract)"
        let detailsType = "PermitDetails(address token,uint160 amount,uint48 expiration,uint48 nonce)"
        let permitType = "PermitSingle(PermitDetails details,address spender,uint256 sigDeadline)" + detailsType
        let domain = try hash(domainType) + hash("Permit2") + uint(String(chainID), 256) + addressWord(Self.verifyingContract)
        let details = try hash(detailsType) + addressWord(token) + uint(amount, 160) + uint(expiration, 48) + uint(nonce, 48)
        let permit = try hash(permitType) + details.keccak256() + addressWord(spender) + uint(sigDeadline, 256)
        return try Data([0x19, 0x01]) + domain.keccak256() + permit.keccak256()
    }
}
