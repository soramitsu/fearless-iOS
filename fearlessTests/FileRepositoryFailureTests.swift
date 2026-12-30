import XCTest
import RobinHood
@testable import fearless

final class FileRepositoryFailureTests: XCTestCase {
    private var directory: URL!
    private let repository = FileRepository()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testWriteFailsWhenParentDirectoryIsMissing() {
        let path = directory.appendingPathComponent("missing/file").path
        XCTAssertThrowsError(try execute(repository.writeOperation(dataClosure: { Data([1]) }, at: path)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testWriteFailsWhenDestinationIsADirectory() {
        XCTAssertThrowsError(try execute(repository.writeOperation(dataClosure: { Data([1]) }, at: directory.path)))
    }

    func testProducerFailurePreservesExistingFile() throws {
        let path = directory.appendingPathComponent("file")
        try Data([1, 2]).write(to: path)
        let failure = NSError(domain: "producer", code: 42)
        XCTAssertThrowsError(try execute(repository.writeOperation(dataClosure: { throw failure }, at: path.path))) {
            XCTAssertEqual($0 as NSError, failure)
        }
        XCTAssertEqual(try Data(contentsOf: path), Data([1, 2]))
    }

    func testOverwriteRemovesThePreviousLongerContents() throws {
        let path = directory.appendingPathComponent("file")
        try Data([1, 2, 3, 4]).write(to: path)
        try execute(repository.writeOperation(dataClosure: { Data([5]) }, at: path.path))
        XCTAssertEqual(try Data(contentsOf: path), Data([5]))
    }

    func testEmptyDataCreatesAReadableEmptyFile() throws {
        let path = directory.appendingPathComponent("empty").path
        try execute(repository.writeOperation(dataClosure: { Data() }, at: path))
        XCTAssertEqual(try execute(repository.fileExistsOperation(at: path)), .file)
        XCTAssertEqual(try execute(repository.readOperation(at: path)), Data())
    }

    func testCancelledWriteDoesNotCallProducerOrCreateFile() {
        let path = directory.appendingPathComponent("cancelled").path
        var calls = 0
        let operation = repository.writeOperation(dataClosure: { calls += 1; return Data([1]) }, at: path)
        operation.cancel()
        XCTAssertThrowsError(try execute(operation))
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testCopyCannotOverwriteAnExistingDestination() throws {
        let source = directory.appendingPathComponent("source")
        let target = directory.appendingPathComponent("target")
        try Data([1]).write(to: source)
        try Data([2]).write(to: target)
        XCTAssertThrowsError(try execute(repository.copyOperation(from: source.path, to: target.path)))
        XCTAssertEqual(try Data(contentsOf: source), Data([1]))
        XCTAssertEqual(try Data(contentsOf: target), Data([2]))
    }

    func testCreatingDirectoryCannotReplaceAFile() throws {
        let path = directory.appendingPathComponent("file")
        try Data([1]).write(to: path)
        XCTAssertThrowsError(try execute(repository.createDirectoryIfNeededOperation(at: path.path)))
        XCTAssertEqual(try Data(contentsOf: path), Data([1]))
    }

    func testMissingFileCanBeReadAndRemoved() throws {
        let path = directory.appendingPathComponent("missing").path
        XCTAssertNil(try execute(repository.readOperation(at: path)))
        try execute(repository.removeOperation(at: path))
        XCTAssertEqual(try execute(repository.fileExistsOperation(at: path)), .notExists)
    }

    private func execute<T>(_ operation: BaseOperation<T>) throws -> T {
        OperationQueue().addOperations([operation], waitUntilFinished: true)
        return try operation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)
    }
}
