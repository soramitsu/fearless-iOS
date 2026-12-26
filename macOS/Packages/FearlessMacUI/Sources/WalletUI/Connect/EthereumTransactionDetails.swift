import SolanaConnect
import SwiftUI
import WalletCore

struct EthereumTransactionDetails: View {
    let transaction: EVMWebsiteTransactionReview
    let call: EthereumCallReview
    let broadcast: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: call.title).font(.headline)
            if transaction.data != "0x" && !call.isOpaque {
                Text("These arguments come from the calldata. The destination contract controls execution.").font(.callout).foregroundStyle(.secondary)
            }
            if let warning = call.caution {
                Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            ForEach(call.fields.indices, id: \.self) { index in
                let field = call.fields[index]
                EthereumReviewField(label: field.label, value: field.label == "Deadline" ? ethereumDate(field.value) : field.value)
            }
            EthereumReviewField(label: transaction.data == "0x" ? "Destination" : "Contract", value: transaction.to)
            EthereumReviewField(label: "Native value", value: native(transaction.valueWei))
            EthereumReviewField(label: "Maximum network fee", value: native(transaction.maxNetworkFeeWei))
            Text(broadcast ? "Fearless will broadcast this transaction when you approve." : "The website will receive a signed transaction that it can broadcast later.")
                .font(.callout).foregroundStyle(.secondary)
            DisclosureGroup("Transaction details") {
                VStack(alignment: .leading, spacing: 6) {
                    EthereumReviewField(label: "Chain", value: transaction.chainID.rawValue)
                    EthereumReviewField(label: "Nonce", value: transaction.nonce)
                    EthereumReviewField(label: "Gas limit", value: transaction.gasLimit)
                    EthereumReviewField(label: "Maximum price per gas (wei)", value: transaction.maxFeePerGasWei)
                    if let tip = transaction.maxPriorityFeePerGasWei { EthereumReviewField(label: "Maximum priority fee per gas (wei)", value: tip) }
                    EthereumReviewField(label: "Calldata", value: transaction.data)
                }
            }
        }
    }

    private func native(_ wei: String) -> String {
        (TokenAmount(units: wei, decimals: transaction.nativeDecimals)?.plainString ?? wei) + " " + transaction.nativeSymbol
    }
}

struct EthereumPermitDetails: View {
    let permit: EVMPermit2Allowance
    let amount: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Authorize token spending with Permit2").font(.headline)
            Text("The spender can use this signature to spend tokens within the allowance. Signing itself costs no network fee.")
            EthereumReviewField(label: "Token contract", value: permit.token)
            EthereumReviewField(label: "Spender", value: permit.spender)
            EthereumReviewField(label: "Allowance", value: permit.amount == "1461501637330902918203684832716283019655932542975" ? "Unlimited" : amount)
            EthereumReviewField(label: "Allowance expires", value: permit.expiration == "0" ? "In the block where it is granted" : ethereumDate(permit.expiration))
            EthereumReviewField(label: "Signature usable until", value: ethereumDate(permit.sigDeadline))
            EthereumReviewField(label: "Permit2 contract", value: EVMPermit2Allowance.verifyingContract)
            EthereumReviewField(label: "Permit nonce", value: permit.nonce)
        }
    }
}

private struct EthereumReviewField: View {
    let label, value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: label).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value).font(.callout.monospaced()).textSelection(.enabled)
        }
    }
}

private func ethereumDate(_ seconds: String) -> String {
    guard let n = UInt64(seconds), n < 253_402_300_800 else { return seconds + " (Unix timestamp)" }
    return Date(timeIntervalSince1970: Double(n)).formatted(date: .abbreviated, time: .standard)
}
