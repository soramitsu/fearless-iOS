import Foundation
import Web3

final class EthereumTransferEmptyResponseProvider: Web3Provider {
    let probe: EthereumTransferProvider

    init(probe: EthereumTransferProvider) {
        self.probe = probe
    }

    func send<Params, Result>(
        request: RPCRequest<Params>,
        response: @escaping Web3ResponseCompletion<Result>
    ) {
        // The probe only records requests and supplies synthetic values; it has no network transport.
        probe.send(request: request) { (original: Web3Response<Result>) in
            guard request.method == "eth_sendRawTransaction" else {
                response(original)
                return
            }
            do {
                let data = Data(#"{"jsonrpc":"2.0","id":1,"result":null}"#.utf8)
                let empty = try JSONDecoder().decode(RPCResponse<Result>.self, from: data)
                response(Web3Response(rpcResponse: empty))
            } catch {
                response(Web3Response(error: error))
            }
        }
    }
}
