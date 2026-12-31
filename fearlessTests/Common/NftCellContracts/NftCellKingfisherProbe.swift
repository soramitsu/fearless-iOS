import Foundation
import Kingfisher
import UIKit
import XCTest
@testable import fearless

private enum NftCellKingfisherProbeError: Error {
    case processingDidNotFinish
}

private final class NftCellDelayedDataProvider: ImageDataProvider {
    let cacheKey = "nft-cell-contract-\(UUID().uuidString)"
    private(set) var handler: ((Result<Data, Error>) -> Void)?

    func data(handler: @escaping (Result<Data, Error>) -> Void) {
        self.handler = handler
    }

    func takeHandler() throws -> (Result<Data, Error>) -> Void {
        let callback = try XCTUnwrap(handler)
        handler = nil
        return callback
    }
}

/// Uses the actual pinned Kingfisher provider/processing/cache/UI completion path.
/// Cancellation deliberately calls production RemoteImageViewModel.cancel, which
/// only cancels downloads; it must not silently suppress a provided result here.
final class NftCellKingfisherProbe: ImageViewModelProtocol {
    private let provider = NftCellDelayedDataProvider()
    private let cache = ImageCache(name: "nft-cell-contract-\(UUID().uuidString)")
    private let onResult: (Result<RetrieveImageResult, KingfisherError>) -> Void
    private(set) var cancellationCount = 0

    init(onResult: @escaping (Result<RetrieveImageResult, KingfisherError>) -> Void) {
        self.onResult = onResult
    }

    deinit {
        cache.clearMemoryCache()
        // This cache is uniquely owned and all options prohibit image disk writes.
        try? FileManager.default.removeItem(at: cache.diskStorage.directoryURL)
    }

    func loadImage(
        on imageView: UIImageView,
        targetSize _: CGSize,
        animated _: Bool,
        cornerRadius _: CGFloat,
        completionHandler: ((Result<RetrieveImageResult, KingfisherError>) -> Void)?
    ) {
        imageView.kf.setImage(
            with: provider,
            options: [
                .forceRefresh,
                .cacheMemoryOnly,
                .targetCache(cache),
                .processingQueue(.untouch),
                .callbackQueue(.untouch),
                .transition(.none)
            ]
        ) { [onResult] result in
            completionHandler?(result)
            onResult(result)
        }
    }

    func loadImage(on imageView: UIImageView, targetSize: CGSize, animated: Bool, cornerRadius: CGFloat) {
        loadImage(on: imageView, targetSize: targetSize, animated: animated, cornerRadius: cornerRadius, completionHandler: nil)
    }

    func loadImage(on imageView: UIImageView, targetSize: CGSize, animated: Bool) {
        loadImage(on: imageView, targetSize: targetSize, animated: animated, cornerRadius: 0)
    }

    func loadImage(on imageView: UIImageView, placholder _: Placeholder?, targetSize: CGSize, animated: Bool) {
        loadImage(on: imageView, targetSize: targetSize, animated: animated)
    }

    func cancel(on imageView: UIImageView) {
        cancellationCount += 1
        // The URL is only used to construct the real cancel implementation.
        // No RemoteImageViewModel.loadImage call is made, so it cannot access the network.
        RemoteImageViewModel(string: "https://nft-cell-contract.invalid/image")?.cancel(on: imageView)
    }

    func queueCompletedResult(_ data: Data) throws {
        XCTAssertTrue(Thread.isMainThread)
        let callback = try provider.takeHandler()
        let processed = DispatchSemaphore(value: 0)
        // A real background thread is essential: DispatchQueue.sync may execute
        // on the caller's main thread. Processing and cache callbacks are synchronous
        // here; Kingfisher then queues its final image-setting callback on main.
        DispatchQueue.global(qos: .userInitiated).async {
            callback(.success(data))
            processed.signal()
        }
        guard processed.wait(timeout: .now() + 3) == .success else {
            XCTFail("Provider processing did not finish within the bounded handoff")
            throw NftCellKingfisherProbeError.processingDidNotFinish
        }
    }
}
