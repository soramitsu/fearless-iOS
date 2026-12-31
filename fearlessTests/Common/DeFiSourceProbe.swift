import XCTest
@testable import fearless

enum DeFiProbeError: Error { case offline }

actor DeFiResponseGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    func wait() async {
        guard !released else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

actor DeFiSourceProbe: DeFiPositionSourceLoading {
    nonisolated let feature: DeFiFeature
    nonisolated let title: String
    private var responses: [Result<[DeFiHubPositionRow], Error>]
    private var gates: [DeFiResponseGate?]
    private var callbacks: [(() -> Void)?]
    private(set) var calls = 0

    init(
        feature: DeFiFeature = .farming, title: String = "Farm",
        responses: [Result<[DeFiHubPositionRow], Error>],
        gates: [DeFiResponseGate?] = [], callbacks: [(() -> Void)?] = []
    ) {
        self.feature = feature; self.title = title; self.responses = responses
        self.gates = gates; self.callbacks = callbacks
    }

    func loadPositions() async throws -> [DeFiHubPositionRow] {
        let index = calls; calls += 1
        let result = responses.indices.contains(index) ? responses[index] : .success([])
        let gate = gates.indices.contains(index) ? gates[index] : nil
        if callbacks.indices.contains(index) { callbacks[index]?() }
        await gate?.wait()
        return try result.get()
    }

    nonisolated static func row(
        _ id: String, title: String? = nil, feature: DeFiFeature? = .farming,
        kind: DeFiHubPositionRowKind = .position
    ) -> DeFiHubPositionRow {
        DeFiHubPositionRow(
            id: id, feature: feature, kind: kind, title: title ?? id,
            subtitle: "Balance \(id)"
        )
    }
}
