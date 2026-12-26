import XCTest
import CryptoSwift
@testable import EIP712

final class TypedDataV4Tests: XCTestCase {
    func testMetaMaskV4ArrayAndRecursiveStructVectors() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "vectors", withExtension: "json"))
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let vectors = try XCTUnwrap(document["vectors"] as? [[String: Any]])
        for vector in vectors {
            let name = try XCTUnwrap(vector["name"] as? String)
            let data = try XCTUnwrap(vector["data"] as? [String: AnyObject])
            let typesData = try JSONSerialization.data(withJSONObject: vector["types"]!)
            let types = try JSONDecoder().decode(MessageTypes.self, from: typesData)
            let primary = try XCTUnwrap(vector["primaryType"] as? String)
            let encoded = try encodeData(primaryType: primary, data: data, types: types, version: .v4)
            XCTAssertEqual(encoded.toHexString(), vector["encoded"] as? String, name)
            XCTAssertEqual(try hashStruct(primaryType: primary, data: data, types: types, version: .v4).toHexString(), vector["hash"] as? String, name)
        }
        XCTAssertGreaterThanOrEqual(vectors.count, 12)
    }

    func testV4RejectsScalarArrayAndMissingPrimitiveWhileV3KeepsLegacyOmission() throws {
        let arrays = ["Message": [MessageTypeProperty(name: "values", type: "uint256[]")]]
        XCTAssertThrowsError(try encodeData(primaryType: "Message", data: ["values": 1 as AnyObject], types: arrays, version: .v4))
        XCTAssertThrowsError(try encodeData(primaryType: "Message", data: ["values": [1] as AnyObject], types: arrays, version: .v3))
        let primitive = ["Message": [MessageTypeProperty(name: "value", type: "uint256")]]
        XCTAssertThrowsError(try encodeData(primaryType: "Message", data: [:], types: primitive, version: .v4))
        XCTAssertNoThrow(try encodeData(primaryType: "Message", data: [:], types: primitive, version: .v3))
        XCTAssertThrowsError(try encodeData(primaryType: "Absent", data: [:], types: primitive, version: .v4))
    }

    func testCanonicalEIP712MailSigningPreimage() throws {
        let json = #"{"types":{"EIP712Domain":[{"name":"name","type":"string"},{"name":"version","type":"string"},{"name":"chainId","type":"uint256"},{"name":"verifyingContract","type":"address"}],"Person":[{"name":"name","type":"string"},{"name":"wallet","type":"address"}],"Mail":[{"name":"from","type":"Person"},{"name":"to","type":"Person"},{"name":"contents","type":"string"}]},"primaryType":"Mail","domain":{"name":"Ether Mail","version":"1","chainId":1,"verifyingContract":"0xCcCCccccCCCCcCCCCCCcCcCccCcCCCcCcccccccC"},"message":{"from":{"name":"Cow","wallet":"0xCD2a3d9F938E13CD947Ec05AbC7FE734Df8DD826"},"to":{"name":"Bob","wallet":"0xbBbBBBBbbBBBbbbBbbBbbbbBBbBbbbbBbBbbBBbB"},"contents":"Hello, Bob!"}}"#
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        for version in [SignTypedDataVersion.v3, .v4] {
            let message = try TypedMessage(json: object, version: version)
            let preimage = try EIP712.hash(message: message, version: version)
            XCTAssertEqual(preimage.count, 66)
            XCTAssertEqual(preimage.sha3(.keccak256).toHexString(), "be609aee343fb3c4b28e1df9e632fca64fcfaede20f02e86244efddf30957bd2")
        }
    }
}
