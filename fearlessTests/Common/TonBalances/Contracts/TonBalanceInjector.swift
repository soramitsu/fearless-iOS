import Foundation
import SSFModels
import XCTest
@testable import fearless

actor TonBalanceInjector: TonJettonInjector {
    private(set) var native: [(String, [PriceData])] = []
    private(set) var jettons: [(String, [TonJettonBalance])] = []
    private var pendingJettonAcknowledgements: [XCTestExpectation] = []

    func expectJettons() -> XCTestExpectation {
        let acknowledgement = XCTestExpectation(description: "Actual TON jetton injector callback")
        pendingJettonAcknowledgements.append(acknowledgement)
        return acknowledgement
    }

    func inject(jettonItems: [TonJettonBalance]) async { await inject(jettonItems: jettonItems, chainId: "unscoped") }
    func inject(tonPriceData: [PriceData]) async { await inject(tonPriceData: tonPriceData, chainId: "unscoped") }

    func inject(jettonItems: [TonJettonBalance], chainId: ChainModel.Id) async {
        jettons.append((chainId, jettonItems))
        if !pendingJettonAcknowledgements.isEmpty {
            pendingJettonAcknowledgements.removeFirst().fulfill()
        }
    }

    func inject(tonPriceData: [PriceData], chainId: ChainModel.Id) async { native.append((chainId, tonPriceData)) }
}
