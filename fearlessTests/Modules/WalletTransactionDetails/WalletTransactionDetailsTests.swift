import UIKit
import XCTest
@testable import fearless

final class WalletTransactionDetailsTests: XCTestCase {
    func testTransferDisplaysBothPartiesAmountFeeAndStatusAcrossAllStatuses() {
        let view = WalletTransactionDetailsViewLayout(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        for status in [AssetTransactionStatus.commited, .pending, .rejected] {
            for incoming in [true, false] {
                let model = transfer(status: status, incoming: incoming)
                view.bind(to: model)
                view.layoutIfNeeded()
                XCTAssertEqual(view.senderView.subtitleLabel?.text, "sender")
                XCTAssertEqual(view.receiverView.subtitleLabel?.text, "receiver")
                XCTAssertEqual(view.amountView.valueLabel.text, "12 DOT")
                XCTAssertEqual(view.feeView.valueLabel.text, "0.1 DOT")
                XCTAssertEqual(view.statusView.valueLabel.text, "Status")
                XCTAssertEqual(view.dateView.valueLabel.text, "Today")
                XCTAssertFalse(view.amountView.isHidden)
                XCTAssertFalse(view.senderView.isHidden)
                XCTAssertFalse(view.receiverView.isHidden)
                XCTAssertTrue(view.moduleView.isHidden)
                let color = status == .commited ? (incoming ? R.color.colorGreen() : R.color.colorWhite()) : R.color
                    .colorWhite16()
                XCTAssertEqual(view.amountView.valueLabel.textColor, color)
                XCTAssertGreaterThan(view.amountView.frame.height, 0)
            }
        }
    }

    func testTransferAfterRewardRestoresVisibleTransferRowsAndTitles() {
        let view = WalletTransactionDetailsViewLayout()
        view.bind(to: reward(validator: nil))
        view.bind(to: transfer())
        for row in [view.amountView, view.feeView, view.senderView, view.receiverView] {
            XCTAssertFalse(row.isHidden)
        }
        XCTAssertEqual(
            view.receiverView.titleLabel.text,
            R.string.localizable.walletSendReceiverTitle(preferredLanguages: view.locale.rLanguages)
        )
        XCTAssertEqual(
            view.extrinsicHashView.titleLabel.text,
            R.string.localizable.transactionDetailsHashTitle(preferredLanguages: view.locale.rLanguages)
        )
        XCTAssertTrue(view.rewardView.isHidden)
        XCTAssertTrue(view.eraView.isHidden)
    }

    func testRewardAfterTransferRestoresRewardAndEraRows() {
        let view = WalletTransactionDetailsViewLayout()
        view.bind(to: transfer())
        view.bind(to: reward(validator: "validator"))
        XCTAssertFalse(view.rewardView.isHidden)
        XCTAssertFalse(view.eraView.isHidden)
        XCTAssertEqual(view.rewardView.valueLabel.text, "2 DOT")
        XCTAssertEqual(view.eraView.valueLabel.text, "42")
        XCTAssertTrue(view.amountView.isHidden)
        XCTAssertTrue(view.feeView.isHidden)
        XCTAssertTrue(view.senderView.isHidden)
    }

    func testSlashHidesAbsentValidatorAndUnusedSenderForNilAndEmptyValues() {
        let view = WalletTransactionDetailsViewLayout()
        for validator in [nil, ""] as [String?] {
            view.bind(to: transfer())
            view.bind(to: slash(validator: validator))
            XCTAssertTrue(view.receiverView.isHidden)
            XCTAssertTrue(view.senderView.isHidden)
            XCTAssertFalse(view.slashView.isHidden)
            XCTAssertFalse(view.eraView.isHidden)
            XCTAssertEqual(view.slashView.valueLabel.text, "1 DOT")
        }
    }

    func testExtrinsicAfterRewardRestoresModuleCallAndFeeRows() {
        let view = WalletTransactionDetailsViewLayout()
        view.bind(to: reward(validator: "validator"))
        view.bind(to: extrinsic(sender: "sender"))
        XCTAssertFalse(view.moduleView.isHidden)
        XCTAssertFalse(view.callView.isHidden)
        XCTAssertFalse(view.feeView.isHidden)
        XCTAssertFalse(view.senderView.isHidden)
        XCTAssertEqual(view.moduleView.valueLabel.text, "Staking")
        XCTAssertEqual(view.callView.valueLabel.text, "bond")
        XCTAssertEqual(view.feeView.valueLabel.text, "0.1 DOT")
        view.bind(to: extrinsic(sender: nil))
        XCTAssertTrue(view.senderView.isHidden)
    }

    func testMissingHashAndOptionalDetailsClearPreviousValues() {
        let view = WalletTransactionDetailsViewLayout()
        view.bind(to: transfer())
        let empty = TransferTransactionDetailsViewModel(
            transaction: transaction(),
            transactionType: .outgoing,
            extrinsicHash: "",
            status: "Pending",
            dateString: nil,
            from: nil,
            to: nil,
            amount: nil,
            fee: nil,
            total: nil,
            statusIcon: nil
        )
        view.bind(to: empty)
        XCTAssertTrue(view.extrinsicHashView.isHidden)
        XCTAssertNil(view.senderView.subtitleLabel?.text)
        XCTAssertNil(view.receiverView.subtitleLabel?.text)
        XCTAssertNil(view.amountView.valueLabel.text)
        XCTAssertNil(view.feeView.valueLabel.text)
        XCTAssertNil(view.dateView.valueLabel.text)
        XCTAssertNil(view.statusView.imageView.image)
    }

    func testUnsupportedTransactionKindsDoNotShowStaleTransferRows() {
        let view = WalletTransactionDetailsViewLayout()
        for type in [TransactionType.swap, .unused, .bridge] {
            view.bind(to: transfer())
            view.bind(to: WalletTransactionDetailsViewModel(
                transaction: transaction(),
                transactionType: type,
                extrinsicHash: "hash",
                status: "Pending",
                dateString: nil,
                statusIcon: nil
            ))
            let rows: [UIView] = [
                view.senderView,
                view.receiverView,
                view.amountView,
                view.feeView,
                view.rewardView,
                view.slashView,
                view.moduleView,
                view.callView,
                view.eraView
            ]
            XCTAssertTrue(rows.allSatisfy(\.isHidden))
            XCTAssertEqual(view.statusView.valueLabel.text, "Pending")
        }
    }

    private func transaction(status: AssetTransactionStatus = .commited) -> AssetTransactionData {
        AssetTransactionData(
            transactionId: "id",
            status: status,
            assetId: "DOT",
            peerId: "peer",
            peerFirstName: nil,
            peerLastName: nil,
            peerName: nil,
            details: "",
            amount: AmountDecimal(value: 12),
            fees: [],
            timestamp: 1,
            type: "transfer",
            reason: nil,
            context: nil
        )
    }

    private func transfer(
        status: AssetTransactionStatus = .commited,
        incoming: Bool = true
    ) -> TransferTransactionDetailsViewModel {
        TransferTransactionDetailsViewModel(
            transaction: transaction(status: status),
            transactionType: incoming ? .incoming : .outgoing,
            extrinsicHash: "0xhash",
            status: "Status",
            dateString: "Today",
            from: "sender",
            to: "receiver",
            amount: "12 DOT",
            fee: "0.1 DOT",
            total: "12.1 DOT",
            statusIcon: R.image.iconWarning()
        )
    }

    private func reward(validator: String?) -> RewardTransactionDetailsViewModel {
        RewardTransactionDetailsViewModel(
            transaction: transaction(),
            transactionType: .reward,
            extrinsicHash: "event",
            status: "Success",
            dateString: "Today",
            era: "42",
            reward: "2 DOT",
            validator: validator,
            statusIcon: nil
        )
    }

    private func slash(validator: String?) -> SlashTransactionDetailsViewModel {
        SlashTransactionDetailsViewModel(
            transaction: transaction(),
            transactionType: .slash,
            extrinsicHash: "event",
            status: "Success",
            dateString: "Today",
            era: "42",
            slash: "1 DOT",
            validator: validator,
            statusIcon: nil
        )
    }

    private func extrinsic(sender: String?) -> ExtrinsicTransactionDetailsViewModel {
        ExtrinsicTransactionDetailsViewModel(
            transaction: transaction(),
            transactionType: .extrinsic,
            extrinsicHash: "0xhash",
            status: "Success",
            dateString: "Today",
            module: "Staking",
            call: "bond",
            statusIcon: nil,
            sender: sender,
            fee: "0.1 DOT"
        )
    }
}
