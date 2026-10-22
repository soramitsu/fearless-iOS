import Foundation
import SSFModels
import WalletConnectSign

struct WalletConnectConfirmationInputData {
    let signingRequest: WalletConnectSigningRequest
    let session: Session
    let verification: WalletConnectVerification
}
