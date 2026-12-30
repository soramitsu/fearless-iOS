import UIKit
import Kingfisher
import XCTest
@testable import fearless

@MainActor
final class HistoryPaneCellBindingTests: XCTestCase {
    func testRebindingWithoutAnIconClearsThePreviousTransactionsAccountImage() throws {
        let cell = WalletTransactionHistoryCell(style: .default, reuseIdentifier: "History reuse contract")
        let previousIcon = try XCTUnwrap(UIImage(systemName: "circle.fill"))
        cell.bind(to: HistoryPaneModels.row("previous", icon: previousIcon))
        XCTAssertTrue(cell.accountIconImageView.image === previousIcon)
        cell.prepareForReuse()
        cell.bind(to: HistoryPaneModels.row("replacement"))
        XCTAssertNil(cell.accountIconImageView.image)
        XCTAssertEqual(cell.addressLabel.text, "Address replacement")
        XCTAssertEqual(cell.transactionAmountLabel.text, "replacement DOT")
        XCTAssertEqual(cell.transactionTypeLabel.text, "Transfer replacement")
        XCTAssertEqual(cell.transactionTimeLabel.text, "Time replacement")
    }

    func testSuccessRingOnlyAppearsForTheSameVisiblePendingTransaction() {
        let cell = WalletTransactionHistoryCell(style: .default, reuseIdentifier: nil)
        cell.bind(to: HistoryPaneModels.row("old", status: .pending))
        cell.bind(to: HistoryPaneModels.row("settled"))
        cell.bind(to: HistoryPaneModels.row("settled"))
        XCTAssertTrue(cell.statusRing.isHidden)

        cell.bind(to: HistoryPaneModels.row("live", status: .pending))
        cell.bind(to: HistoryPaneModels.row("live"))
        XCTAssertFalse(cell.statusRing.isHidden)
        XCTAssertEqual(cell.statusRing.status, .success)

        cell.bind(to: HistoryPaneModels.row("reused", status: .pending))
        cell.prepareForReuse()
        cell.bind(to: HistoryPaneModels.row("reused"))
        XCTAssertTrue(cell.statusRing.isHidden)
    }

    func testRebindingFromFailureToSuccessClearsStatusIconAndRestoresDirectionColor() throws {
        let cell = WalletTransactionHistoryCell(style: .default, reuseIdentifier: "History status contract")
        let failureIcon = try XCTUnwrap(UIImage(systemName: "xmark.circle"))
        cell.bind(to: HistoryPaneModels.row("failed", status: .rejected, statusIcon: failureIcon))
        XCTAssertFalse(cell.statusRing.isHidden)
        XCTAssertEqual(cell.statusRing.status, .failed)
        XCTAssertTrue(cell.transactionStatusIconImageView.isHidden)
        XCTAssertTrue(cell.transactionStatusIconImageView.image === failureIcon)
        XCTAssertEqual(cell.transactionAmountLabel.textColor, R.color.colorWhite16())
        cell.bind(to: HistoryPaneModels.row("outgoing", incoming: false))
        XCTAssertTrue(cell.transactionStatusIconImageView.isHidden)
        XCTAssertNil(cell.transactionStatusIconImageView.image)
        XCTAssertTrue(cell.statusRing.isHidden)
        XCTAssertEqual(cell.transactionAmountLabel.textColor, R.color.colorWhite())
        cell.bind(to: HistoryPaneModels.row("incoming"))
        XCTAssertEqual(cell.transactionAmountLabel.textColor, R.color.colorGreen())
    }
}

@MainActor
final class HistoryPaneImageReuseTests: XCTestCase {
    func testDirectRebindingWithoutAnIconClearsThePreviousImage() throws {
        let cell = WalletTransactionHistoryCell(style: .default, reuseIdentifier: "Direct history rebind")
        let icon = try XCTUnwrap(UIImage(systemName: "circle.fill"))
        cell.bind(to: HistoryPaneModels.row("old", icon: icon))
        XCTAssertTrue(cell.accountIconImageView.image === icon)
        cell.bind(to: HistoryPaneModels.row("new"))
        XCTAssertNil(cell.accountIconImageView.image)
        XCTAssertEqual(cell.addressLabel.text, "Address new")
    }

    func testPreparingForReuseClearsThePreviousImageBeforeAnotherBinding() throws {
        let cell = WalletTransactionHistoryCell(style: .default, reuseIdentifier: "History cleared reuse")
        let icon = try XCTUnwrap(UIImage(systemName: "circle.fill"))
        cell.bind(to: HistoryPaneModels.row("old", icon: icon))
        XCTAssertTrue(cell.accountIconImageView.image === icon)
        cell.prepareForReuse()
        XCTAssertNil(cell.accountIconImageView.image)
    }

    func testDelayedProviderCannotOverwriteAReboundOrReusedCell() async throws {
        let size = CGSize(width: 2, height: 2)
        let bitmap = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let data = try XCTUnwrap(bitmap.pngData())
        for action in 0 ... 2 {
            let cell = WalletTransactionHistoryCell(style: .default, reuseIdentifier: "Held history image")
            let provider = HeldHistoryImageProvider()
            let completed = expectation(description: "Held image provider completed for action \(action)")
            cell.accountIconImageView.kf.setImage(
                with: provider,
                options: [.forceRefresh, .cacheMemoryOnly, .processingQueue(.untouch)],
                completionHandler: { result in
                    if action == 0 {
                        do {
                            _ = try result.get()
                        } catch {
                            XCTFail("Current provider must decode the valid image: \(error)")
                        }
                    } else if case .success = result {
                        XCTFail("Obsolete provider must not own the cell's image")
                    }
                    completed.fulfill()
                }
            )
            XCTAssertNotNil(cell.accountIconImageView.kf.taskIdentifier)
            if action == 1 { cell.bind(to: HistoryPaneModels.row("replacement")) }
            if action == 2 { cell.prepareForReuse() }
            if action != 0 { XCTAssertNil(cell.accountIconImageView.kf.taskIdentifier) }
            try provider.finish(data)
            await fulfillment(of: [completed], timeout: 3)
            if action == 0 {
                XCTAssertNotNil(cell.accountIconImageView.image)
            } else {
                XCTAssertNil(cell.accountIconImageView.image)
            }
        }
    }
}

private final class HeldHistoryImageProvider: ImageDataProvider {
    let cacheKey = UUID().uuidString
    private var completion: ((Result<Data, Error>) -> Void)?

    func data(handler: @escaping (Result<Data, Error>) -> Void) {
        completion = handler
    }

    func finish(_ data: Data) throws {
        let reply = try XCTUnwrap(completion)
        completion = nil
        reply(.success(data))
    }
}
