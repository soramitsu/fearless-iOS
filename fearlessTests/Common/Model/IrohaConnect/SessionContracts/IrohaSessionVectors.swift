import Foundation

enum IrohaSessionVectors {
    static var walletURI: String { IrohaConnectWebVectors.string("session", "uri") }

    static var appFrames: [Data] {
        IrohaConnectWebVectors.transcript.filter { $0.direction == "app-to-wallet" }.map(\.frame)
    }

    static var walletFrames: [Data] {
        IrohaConnectWebVectors.transcript.filter { $0.direction == "wallet-to-app" }.map(\.frame)
    }
}

extension IrohaSessionContractCase {
    var appFrames: [Data] { IrohaSessionVectors.appFrames }
    var walletFrames: [Data] { IrohaSessionVectors.walletFrames }
}
