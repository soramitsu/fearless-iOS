import BigInt
import CryptoKit
import Foundation
import TonSwift

/// Deterministic single-root BOC serialization.
///
/// TonSwift's current topological sort selects the next cell from an unordered `Set`, which
/// makes multi-cell state-init BOCs process-seed dependent. This deliberately mirrors
/// `@ton/core`'s insertion-ordered breadth-first discovery and reverse-reference DFS so the
/// signed payload is deterministic and interoperable with the reference implementation.
enum TonCanonicalBoc {
    private struct CellEntry {
        let cell: Cell
        let referenceHashes: [String]
    }

    static func serialize(root: Cell) throws -> Data {
        let cells = try sortedCells(root: root)
        let sizeBytes = byteWidth(UInt64(cells.count))
        let indexes = Dictionary(
            uniqueKeysWithValues: cells.enumerated().map { index, entry in
                (entry.cell.hash().tonHexString, UInt64(index))
            }
        )

        var cellData = Data()
        for entry in cells {
            guard entry.cell.refs.count <= RefsPerCell,
                  entry.cell.levelMask <= 7
            else {
                throw TonTransferTransactionBuilderError.serializationFailed
            }

            let descriptorOne = UInt8(entry.cell.refs.count) +
                (entry.cell.isExotic ? 8 : 0) +
                UInt8(entry.cell.levelMask) * 32
            let bitLength = entry.cell.bits.length
            let descriptorTwo = Int(ceil(Double(bitLength) / 8)) + bitLength / 8
            guard descriptorTwo <= Int(UInt8.max) else {
                throw TonTransferTransactionBuilderError.serializationFailed
            }

            cellData.append(descriptorOne)
            cellData.append(UInt8(descriptorTwo))
            cellData.append(entry.cell.bits.bitsToPaddedBuffer())
            for referenceHash in entry.referenceHashes {
                guard let referenceIndex = indexes[referenceHash] else {
                    throw TonTransferTransactionBuilderError.serializationFailed
                }
                cellData.append(encode(referenceIndex, byteCount: sizeBytes))
            }
        }

        let offsetBytes = byteWidth(UInt64(cellData.count))
        guard sizeBytes <= 7, offsetBytes <= Int(UInt8.max) else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }

        var result = Data([0xB5, 0xEE, 0x9C, 0x72])
        result.append(0x40 | UInt8(sizeBytes)) // CRC32C, no index/cache/flags.
        result.append(UInt8(offsetBytes))
        result.append(encode(UInt64(cells.count), byteCount: sizeBytes))
        result.append(encode(1, byteCount: sizeBytes))
        result.append(encode(0, byteCount: sizeBytes))
        result.append(encode(UInt64(cellData.count), byteCount: offsetBytes))
        result.append(encode(0, byteCount: sizeBytes)) // The root is always index zero.
        result.append(cellData)
        result.append(crc32c(result))
        return result
    }

    private static func sortedCells(root: Cell) throws -> [CellEntry] {
        var pending = [root]
        var entries: [String: CellEntry] = [:]
        var insertionOrder: [String] = []
        var notPermanent: Set<String> = []

        while !pending.isEmpty {
            let current = pending
            pending.removeAll(keepingCapacity: true)
            for cell in current {
                let hash = cell.hash().tonHexString
                guard entries[hash] == nil else {
                    continue
                }
                let references = cell.refs.map { $0.hash().tonHexString }
                entries[hash] = CellEntry(cell: cell, referenceHashes: references)
                insertionOrder.append(hash)
                notPermanent.insert(hash)
                pending.append(contentsOf: cell.refs)
            }
        }

        var temporary: Set<String> = []
        var sortedHashes: [String] = []

        func visit(_ hash: String) throws {
            guard notPermanent.contains(hash) else {
                return
            }
            guard !temporary.contains(hash), let entry = entries[hash] else {
                throw TonTransferTransactionBuilderError.serializationFailed
            }

            temporary.insert(hash)
            for reference in entry.referenceHashes.reversed() {
                try visit(reference)
            }
            sortedHashes.append(hash)
            temporary.remove(hash)
            notPermanent.remove(hash)
        }

        while let hash = insertionOrder.first(where: notPermanent.contains) {
            try visit(hash)
        }

        sortedHashes.reverse()
        guard sortedHashes.first == root.hash().tonHexString,
              sortedHashes.count == entries.count,
              notPermanent.isEmpty
        else {
            throw TonTransferTransactionBuilderError.serializationFailed
        }
        return try sortedHashes.map { hash in
            guard let entry = entries[hash] else {
                throw TonTransferTransactionBuilderError.serializationFailed
            }
            return entry
        }
    }

    private static func byteWidth(_ value: UInt64) -> Int {
        guard value > 0 else {
            return 1
        }
        return max(1, (UInt64.bitWidth - value.leadingZeroBitCount + 7) / 8)
    }

    private static func encode(_ value: UInt64, byteCount: Int) -> Data {
        Data((0 ..< byteCount).map { offset in
            let shift = (byteCount - offset - 1) * 8
            return UInt8(truncatingIfNeeded: value >> UInt64(shift))
        })
    }

    private static func crc32c(_ data: Data) -> Data {
        let polynomial: UInt32 = 0x82F6_3B78
        var crc = UInt32.max
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0 ..< 8 {
                crc = (crc & 1) == 0 ? crc >> 1 : (crc >> 1) ^ polynomial
            }
        }
        crc ^= UInt32.max
        return Data([
            UInt8(truncatingIfNeeded: crc),
            UInt8(truncatingIfNeeded: crc >> 8),
            UInt8(truncatingIfNeeded: crc >> 16),
            UInt8(truncatingIfNeeded: crc >> 24)
        ])
    }
}
