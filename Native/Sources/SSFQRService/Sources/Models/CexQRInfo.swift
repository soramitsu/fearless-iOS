import Foundation

public struct CexQRInfo: QRInfo, Equatable {
    public let address: String

    public init(address: String) {
        self.address = address
    }
}
