import UIKit
import XCTest
@testable import fearless

final class MnemonicDisplayRebindingContractTests: XCTestCase {
    func testTwelveWordsRenderOnceWithTheirExactIndices() {
        let view = MnemonicDisplayView()
        let words = syntheticWords(12, generation: "first")
        view.bind(words: words, columnsCount: 2)
        assertDisplayed(view, words: words)
    }

    func testTwentyFourWordsRenderOnceAcrossThreeColumns() {
        let view = MnemonicDisplayView()
        let words = syntheticWords(24, generation: "first")
        view.bind(words: words, columnsCount: 3)
        assertDisplayed(view, words: words)
    }

    func testSameLengthReplacementRemovesEveryPreviousWord() {
        let view = MnemonicDisplayView()
        view.bind(words: syntheticWords(12, generation: "old"), columnsCount: 2)
        let replacement = syntheticWords(12, generation: "new")
        view.bind(words: replacement, columnsCount: 2)
        assertDisplayed(view, words: replacement)
    }

    func testGrowingFromTwelveToTwentyFourWordsKeepsEveryNewWordVisible() {
        let view = MnemonicDisplayView()
        view.bind(words: syntheticWords(12, generation: "old"), columnsCount: 2)
        let replacement = syntheticWords(24, generation: "new")
        view.bind(words: replacement, columnsCount: 2)
        assertDisplayed(view, words: replacement)
    }

    func testShrinkingFromTwentyFourToTwelveWordsRemovesStaleLabels() {
        let view = MnemonicDisplayView()
        view.bind(words: syntheticWords(24, generation: "old"), columnsCount: 2)
        let replacement = syntheticWords(12, generation: "new")
        view.bind(words: replacement, columnsCount: 2)
        assertDisplayed(view, words: replacement)
    }

    func testClearingTheMnemonicRemovesAllWordsAndIndices() {
        let view = MnemonicDisplayView()
        view.bind(words: syntheticWords(24, generation: "old"), columnsCount: 2)
        view.bind(words: [], columnsCount: 2)
        assertDisplayed(view, words: [])
        XCTAssertEqual(view.subviews.count, 2)
        for column in view.subviews {
            XCTAssertEqual(column.intrinsicContentSize.height, 0)
            XCTAssertEqual(column.frame.height, 0)
        }
    }

    func testGrowingAfterShrinkingRestoresEveryRequiredLabel() {
        let view = MnemonicDisplayView()
        view.bind(words: syntheticWords(24, generation: "first"), columnsCount: 2)
        view.bind(words: syntheticWords(12, generation: "second"), columnsCount: 2)
        let replacement = syntheticWords(24, generation: "third")
        view.bind(words: replacement, columnsCount: 2)
        assertDisplayed(view, words: replacement)
    }

    func testReducingTwoColumnsToOneDoesNotLeaveADuplicateColumn() {
        let view = MnemonicDisplayView()
        view.bind(words: syntheticWords(12, generation: "old"), columnsCount: 2)
        let replacement = syntheticWords(12, generation: "new")
        view.bind(words: replacement, columnsCount: 1)
        assertDisplayed(view, words: replacement)
    }

    func testReducingThreeColumnsToTwoKeepsBothReplacementColumnsVisible() {
        let view = MnemonicDisplayView()
        view.bind(words: syntheticWords(24, generation: "old"), columnsCount: 3)
        let replacement = syntheticWords(24, generation: "new")
        view.bind(words: replacement, columnsCount: 2)
        assertDisplayed(view, words: replacement)
    }

    func testGrowingOneColumnToThreeRedistributesEveryWordExactlyOnce() {
        let view = MnemonicDisplayView()
        view.bind(words: syntheticWords(24, generation: "old"), columnsCount: 1)
        let replacement = syntheticWords(24, generation: "new")
        view.bind(words: replacement, columnsCount: 3)
        assertDisplayed(view, words: replacement)
    }

    func testRepeatedColumnChangesDoNotAccumulateOrLoseWordLabels() {
        let view = MnemonicDisplayView()
        for columns in [3, 1, 2, 3] {
            let words = syntheticWords(24, generation: "columns-\(columns)")
            view.bind(words: words, columnsCount: columns)
            assertDisplayed(view, words: words)
        }
    }

    func testRebindingAfterClearShowsOnlyTheNewMnemonic() {
        let view = MnemonicDisplayView()
        view.bind(words: syntheticWords(12, generation: "old"), columnsCount: 2)
        view.bind(words: [], columnsCount: 2)
        let replacement = syntheticWords(24, generation: "new")
        view.bind(words: replacement, columnsCount: 2)
        assertDisplayed(view, words: replacement)
    }

    private func syntheticWords(_ count: Int, generation: String) -> [String] {
        (1 ... count).map { "synthetic-\(generation)-\($0)" }
    }

    private func assertDisplayed(_ view: MnemonicDisplayView, words: [String], file: StaticString = #filePath, line: UInt = #line) {
        view.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        view.layoutIfNeeded()
        func labels(_ node: UIView) -> [UILabel] {
            (node as? UILabel).map { [$0] } ?? node.subviews.flatMap(labels)
        }
        let texts = labels(view).compactMap(\.text)
        XCTAssertEqual(texts.filter { $0.hasPrefix("synthetic-") }, words, file: file, line: line)
        let indices = texts.compactMap { Int($0) }.sorted()
        let expectedIndices = words.isEmpty ? [] : Array(1 ... words.count)
        XCTAssertEqual(indices, expectedIndices, file: file, line: line)
    }
}
