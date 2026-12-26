import AuthenticationServices
import CryptoKit
import UIKit
import XCTest
@testable import fearless

@MainActor
final class GoogleDrivePasskeyGenerationStorageTests: XCTestCase {
    private let subject = "google-subject-123"
    private let fileID = "preallocated-drive-id"
    private let ownerNowUnixSeconds: Int64 = 1_700_000_000

    func testAllocatesExactlyOneAppDataIDWithScopedAuthorization() async throws {
        let fixture = try fixture()
        fixture.transport.responses = [.success(.init(statusCode: 200, body: Data(
            #"{"kind":"drive#generatedIds","space":"appDataFolder","ids":["preallocated-drive-id"]}"#.utf8
        )))]
        let identifier = try await fixture.store.allocateFileID()
        XCTAssertEqual(identifier, fileID)
        let request = try XCTUnwrap(fixture.transport.requests.first)
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.url.path, "/drive/v3/files/generateIds")
        XCTAssertEqual(Set(URLComponents(url: request.url, resolvingAgainstBaseURL: false)!.queryItems!), Set([
            URLQueryItem(name: "count", value: "1"), URLQueryItem(name: "space", value: "appDataFolder"),
            URLQueryItem(name: "type", value: "files")
        ]))
        XCTAssertEqual(request.headers["Authorization"], "Bearer fixture-token")
        XCTAssertEqual(request.headers["Cache-Control"], "no-store")
        XCTAssertNil(request.body)
        XCTAssertEqual(fixture.oauth.refreshes, 1)
    }

    func testAllocationRejectsDuplicateEscapedKeysAmbiguousIDsAndHostileJSON() async throws {
        let responses = [
            #"{"kind":"drive#generatedIds","space":"appDataFolder","ids":["id","other"]}"#,
            #"{"kind":"drive#generatedIds","space":"drive","ids":["id"]}"#,
            #"{"kind":"drive#generatedIds","space":"appDataFolder","ids":["../id"]}"#,
            #"{"kind":"drive#generatedIds","space":"appDataFolder","ids":["id"],"ids":["other"]}"#,
            #"{"kind":"drive#generatedIds","space":"appDataFolder","ids":["id"],"\u0069ds":["id"]}"#,
            #"{"kind":"drive#generatedIds","space":"appDataFolder","ids":["id"]}{}"#,
            #"{"kind":"drive#generatedIds","space":"appDataFolder","ids":[5]}"#,
            #"{"kind":"drive#generatedIds","space":"appDataFolder","ids":["id"],}"#,
            #"{"kind":"drive#generatedIds","space":"appDataFolder","ids":[[[]]]}"#,
            #"{"kind":"drive#generatedIds","space":"appDataFolder","ids":["\uD800"]}"#
        ]
        for response in responses {
            let fixture = try fixture()
            fixture.transport.responses = [.success(.init(statusCode: 200, body: Data(response.utf8)))]
            await assertFailure { _ = try await fixture.store.allocateFileID() }
            XCTAssertEqual(fixture.transport.requests.count, 1)
        }
    }

    func testImmutableCreateUsesPreallocatedIDAndExactCanonicalBundleOnlyOnce() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        fixture.transport.responses = [.success(.init(statusCode: 201, body: try metadata(candidate)))]
        let outcome = try await submit(candidate, fixture: fixture)
        XCTAssertEqual(outcome, .acknowledged)
        XCTAssertEqual(fixture.transport.requests.count, 1)
        let request = try XCTUnwrap(fixture.transport.requests.first)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/upload/drive/v3/files")
        XCTAssertEqual(URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems?.first {
            $0.name == "uploadType"
        }?.value, "multipart")
        let body = try XCTUnwrap(request.body)
        XCTAssertNotNil(body.range(of: candidate.bytes))
        let header = try XCTUnwrap(String(data: body.prefix(while: { $0 != 0 }), encoding: .utf8))
        XCTAssertTrue(header.contains("\"id\":\"\(fileID)\""))
        XCTAssertTrue(header.contains("\"parents\":[\"appDataFolder\"]"))
        XCTAssertTrue(header.contains("\"format\":\"FPBKGEN2\""))
        XCTAssertFalse(header.contains("fixture-token"))
        // Neither the uploaded file nor its Drive metadata names the Google account or the wallet.
        for secret in ["alice@example.com", "wallet-1234", "wallet-001"] {
            XCTAssertNil(body.range(of: Data(secret.utf8)), secret)
        }
        XCTAssertEqual(candidate.size, 527)
        XCTAssertEqual(candidate.sha256, "ca21af5ce35bba33ed6b523dfafc0b9b5f28a04391727c037c3f25773066b36b")
        XCTAssertEqual(String(reflecting: candidate), "DriveGenerationCandidate(<redacted>)")
        XCTAssertFalse(PasskeyBackupReleaseConfig.isPasskeyBackupEnabled)
    }

    func testDurableAttemptMarkerPreventsSecondPostOfTheSameCandidate() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: parent) }
        let journal = try PasskeyBackupGenerationJournal(parentDirectoryURL: parent)
        let scope = PasskeyBackupGenerationJournalScope(
            ownerSubject: candidate.context.ownerSubject,
            backupNamespace: candidate.context.backupNamespace,
            storageAccountBinding: candidate.context.storageAccountBinding
        )
        let operationID = String(repeating: "A", count: 43)
        fixture.transport.responses = [.success(.init(statusCode: 201, body: try metadata(candidate)))]
        let first = try await fixture.store.createCandidate(
            candidate, operationID: operationID, journal: journal, expectedScope: scope
        )
        XCTAssertEqual(first, .acknowledged)
        XCTAssertTrue(try journal.read(operationID: operationID, expectedScope: scope)?.createAttempted == true)
        let second = try await fixture.store.createCandidate(
            candidate, operationID: operationID, journal: journal, expectedScope: scope
        )
        XCTAssertEqual(second, .reconcileRequired)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["POST"])
    }

    func testLostResponseConflictRedirectAndMalformedAcknowledgementRequireReconciliationWithoutRetry() async throws {
        for result: Result<PasskeyBackupHTTPResponse, Error> in [
            .failure(URLError(.networkConnectionLost)), .success(.init(statusCode: 409)),
            .success(.init(statusCode: 302)), .success(.init(statusCode: 401)),
            .success(.init(statusCode: 500)), .success(.init(statusCode: 201, body: Data("{}".utf8)))
        ] {
            let fixture = try fixture()
            let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
            fixture.transport.responses = [result]
            let outcome = try await submit(candidate, fixture: fixture)
            XCTAssertEqual(outcome, .reconcileRequired)
            XCTAssertEqual(fixture.transport.requests.map(\.method), ["POST"])
            XCTAssertEqual(fixture.oauth.refreshes, 1)
        }
    }

    func testCancelledUploadThrowsAndNeverRetriesOrDeletes() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        fixture.transport.responses = [.failure(CancellationError())]
        do {
            _ = try await submit(candidate, fixture: fixture)
            XCTFail("Cancelled upload was treated as acknowledged")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["POST"])
    }

    func testExactReadSurvivesGoogleEmailRename() async throws {
        let fixture = try fixture()
        let original = try generation()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: original)
        fixture.oauth.current = try authorization(email: "renamed@example.com")
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                       .success(.init(statusCode: 200, body: candidate.bytes))]
        let read = try await fixture.store.readCandidate(
            fileID: fileID, expectedContext: candidate.context, expectedSha256: candidate.sha256,
            expectedWallet: try self.expectedWallet()
        )
        XCTAssertEqual(try PasskeyBackupGenerationV1Format.encode(XCTUnwrap(read)), candidate.bytes)
        // The file never held the email, so a rename cannot change what the reader binds.
        XCTAssertEqual(read?.envelope, original.envelope)
        XCTAssertEqual(fixture.oauth.refreshes, 2)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["GET", "GET"])
    }

    func testCommittedHeadSelectsOnlyExactAuthenticatedDriveGeneration() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let committed = try authenticatedHead(candidate)
        let selected = try committed.currentReadParameters()
        XCTAssertEqual(selected.fileID, fileID)
        XCTAssertEqual(selected.context, candidate.context)
        XCTAssertEqual(selected.sha256, candidate.sha256)
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                       .success(.init(statusCode: 200, body: candidate.bytes))]
        let read = try await fixture.store.readCurrentHead(committed, expectedWallet: try self.expectedWallet())
        XCTAssertEqual(try PasskeyBackupGenerationV1Format.encode(XCTUnwrap(read)), candidate.bytes)
        XCTAssertEqual(fixture.transport.requests.map(\.url.path), [
            "/drive/v3/files/\(fileID)", "/drive/v3/files/\(fileID)"
        ])
        XCTAssertEqual(String(reflecting: committed), "PasskeyBackupAuthenticatedHead(<redacted>)")
        XCTAssertEqual(String(reflecting: try XCTUnwrap(committed.head)), "PasskeyBackupHeadDescriptor(<redacted>)")
    }

    func testOwnerGenerationMetadataGrantCommitAndStatusUseExactAccountAndRequest() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let prepared = try ownerGenerationMetadata(candidate)
        let session = try ownerSession(candidate)
        let transport = GenerationTransportFixture()
        transport.responses = [
            .success(.init(statusCode: 200, body: try json([
                "token": "grant." + String(repeating: "E", count: 43),
                "expiresAt": ownerNowUnixSeconds + 60
            ]))),
            .success(.init(statusCode: 200, body: try committedOperation(candidate))),
            .success(.init(statusCode: 200, body: Data(#"{"status":"absent"}"#.utf8))),
            .success(.init(statusCode: 200, body: try committedOperation(candidate)))
        ]
        let client = try ownerGenerationClient(fixture, transport: transport, isReleaseEnabled: true)
        let grant = try await client.grant(session: session, metadata: prepared)
        let descriptor = try await client.commit(session: session, metadata: prepared, grant: grant)
        XCTAssertEqual(descriptor.headRevision, 7)
        let absent = try await client.operationStatus(session: session, metadata: prepared)
        let committed = try await client.operationStatus(session: session, metadata: prepared)
        XCTAssertEqual(absent, .absent)
        XCTAssertEqual(committed, .committed(descriptor))
        try assertOwnerGenerationRequests(transport.requests, session: session, grant: grant, candidate: candidate)
        XCTAssertEqual(String(reflecting: grant), "PasskeyBackupGenerationGrant(<redacted>)")
        XCTAssertFalse(PasskeyBackupReleaseConfig.isPasskeyBackupEnabled)
        XCTAssertEqual(fixture.oauth.refreshes, 8)

        let disabled = try ownerGenerationClient(fixture, transport: GenerationTransportFixture())
        do {
            _ = try await disabled.grant(session: session, metadata: prepared)
            XCTFail("The production-disabled candidate sent a request")
        } catch { XCTAssertEqual(error as? PasskeyBackupError, .passkeyBackupDisabled) }
    }

    func testOwnerOperationStatusReconcilesJournaledGenerationAfterHeadAdvances() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let entry = PasskeyBackupGenerationJournalEntry(
            operationID: coordinatorOperationID, fileID: candidate.fileID,
            context: candidate.context, bytes: candidate.bytes,
            sha256: candidate.sha256, createAttempted: true
        )
        let reference = try PasskeyBackupOperationReference(journalEntry: entry)
        let transport = GenerationTransportFixture()
        transport.responses = [.success(.init(statusCode: 200, body: try committedOperation(candidate)))]
        let result = try await ownerGenerationClient(
            fixture, transport: transport, isReleaseEnabled: true
        ).operationStatus(session: ownerSession(candidate), reference: reference)
        XCTAssertEqual(result, .committed(try XCTUnwrap(authenticatedHead(candidate).head)))
        XCTAssertEqual(transport.requests.map(\.url.path), [
            "/api/passkey-backup/v1/owner/backup/operation"
        ])
        XCTAssertEqual(String(reflecting: reference), "PasskeyBackupOperationReference(<redacted>)")
    }

    func testOwnerGenerationRejectsAccountSwitchExpiryAndGrantSubstitution() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let prepared = try ownerGenerationMetadata(candidate)
        let session = try ownerSession(candidate)
        let transport = GenerationTransportFixture()
        let grantBody = try json(["token": "grant." + String(repeating: "E", count: 43),
                                  "expiresAt": ownerNowUnixSeconds + 60])
        transport.responses = [.success(.init(statusCode: 200, body: grantBody))]
        let other = try authorization(subject: "another-google-subject")
        transport.afterRequest = { _ in fixture.oauth.current = other }
        let client = try ownerGenerationClient(fixture, transport: transport, isReleaseEnabled: true)
        await assertFailure { _ = try await client.grant(session: session, metadata: prepared) }
        XCTAssertEqual(transport.requests.count, 1)

        fixture.oauth.current = try authorization()
        transport.afterRequest = nil
        transport.responses = [.success(.init(statusCode: 200, body: grantBody))]
        let grant = try await client.grant(session: session, metadata: prepared)
        let substituted = try PasskeyBackupGenerationMetadata(
            operationID: String(repeating: "I", count: 43), candidate: candidate,
            authenticatedHead: parentHead(candidate)
        )
        do {
            _ = try await client.commit(session: session, metadata: substituted, grant: grant)
            XCTFail("Grant was usable for another operation")
        } catch { XCTAssertEqual(error as? PasskeyBackupOwnerGenerationHTTPError, .invalidGrant) }
        XCTAssertEqual(transport.requests.count, 2)

        let expiringTransport = GenerationTransportFixture()
        expiringTransport.responses = [.success(.init(statusCode: 200, body: grantBody))]
        var now = ownerNowUnixSeconds
        expiringTransport.afterRequest = { _ in now += 700 }
        let expiring = try ownerGenerationClient(
            fixture, transport: expiringTransport, nowUnixSeconds: { now }, isReleaseEnabled: true
        )
        do {
            _ = try await expiring.grant(session: session, metadata: prepared)
            XCTFail("Expired owner session accepted after network response")
        } catch { XCTAssertEqual(error as? PasskeyBackupOwnerHeadHTTPError, .invalidSession) }

        let afterRefreshTransport = GenerationTransportFixture()
        afterRefreshTransport.responses = [.success(.init(statusCode: 200, body: grantBody))]
        now = ownerNowUnixSeconds
        let refreshStart = fixture.oauth.refreshes
        fixture.oauth.afterRefresh = { if fixture.oauth.refreshes == refreshStart + 2 { now += 700 } }
        let afterRefresh = try ownerGenerationClient(
            fixture, transport: afterRefreshTransport, nowUnixSeconds: { now }, isReleaseEnabled: true
        )
        do {
            _ = try await afterRefresh.grant(session: session, metadata: prepared)
            XCTFail("Expired owner session accepted after selected-account recheck")
        } catch { XCTAssertEqual(error as? PasskeyBackupOwnerHeadHTTPError, .invalidSession) }
    }

    func testOwnerGenerationRejectsMalformedAndSubstitutedResponses() async throws {
        let candidate = try fixture().store.prepareCandidate(fileID: fileID, generation: generation())
        let prepared = try ownerGenerationMetadata(candidate)
        let session = try ownerSession(candidate)
        let grantCases = [
            #"{"token":"grant.EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE","expiresAt":"1700000060"}"#,
            #"{"token":"grant.EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE","expiresAt":1700000060,"expiresAt":2}"#,
            #"{"token":"grant.EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE","expiresAt":1700000060,"\u0065xpiresAt":2}"#,
            #"{"token":"grant.EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE","expiresAt":1700000060,"prf":"secret"}"#,
            #"{"token":"grant.EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE","expiresAt":1700000060}{}"#,
            #"{"token":"grant.EEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEEE","expiresAt":true}"#
        ]
        for invalid in grantCases {
            let fixture = try fixture()
            let transport = GenerationTransportFixture()
            transport.responses = [.success(.init(statusCode: 200, body: Data(invalid.utf8)))]
            let client = try ownerGenerationClient(fixture, transport: transport, isReleaseEnabled: true)
            await assertFailure { _ = try await client.grant(session: session, metadata: prepared) }
            XCTAssertEqual(transport.requests.count, 1)
        }
        let invalidStatus = [
            #"{"status":"absent","descriptor":null}"#,
            #"{"status":"absent","\u0073tatus":"committed"}"#,
            #"{"status":1}"#,
            #"{"status":"committed","descriptor":{}}"#,
            #"{"status":"committed","descriptor":{"keyEpoch":"7","\u006beyEpoch":"7"}}"#
        ]
        for invalid in invalidStatus {
            let fixture = try fixture()
            let transport = GenerationTransportFixture()
            transport.responses = [.success(.init(statusCode: 200, body: Data(invalid.utf8)))]
            let client = try ownerGenerationClient(fixture, transport: transport, isReleaseEnabled: true)
            await assertFailure { _ = try await client.operationStatus(session: session, metadata: prepared) }
        }
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: committedOperation(candidate)) as? [String: Any])
        let correctDescriptor = try XCTUnwrap(object["descriptor"] as? [String: Any])
        for (field, replacement) in [
            ("driveFileId", "substituted-drive-id"),
            ("bundleSha256", String(repeating: "f", count: 64)),
            ("keyEpoch", "8")
        ] {
            let fixture = try fixture()
            let transport = GenerationTransportFixture()
            var descriptor = correctDescriptor
            descriptor[field] = replacement
            object["descriptor"] = descriptor
            transport.responses = [.success(.init(statusCode: 200, body: try json(object)))]
            let client = try ownerGenerationClient(fixture, transport: transport, isReleaseEnabled: true)
            await assertFailure { _ = try await client.operationStatus(session: session, metadata: prepared) }
        }
    }

    func testOwnerGenerationRejectsAuthenticatedHeadOnDifferentStorageAccountBeforeHTTP() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let selected = try parentHead(candidate)
        let wrongBinding = try PasskeyBackupGenerationV1Format.storageAccountBinding(
            verifiedGoogleSubject: "another-google-subject"
        )
        func replacingBinding(_ descriptor: PasskeyBackupHeadDescriptor) throws -> PasskeyBackupHeadDescriptor {
            try PasskeyBackupHeadDescriptor(
                headRevision: descriptor.headRevision, parentHeadRevision: descriptor.parentHeadRevision,
                parentHeadSha256: descriptor.parentHeadSha256, generationId: descriptor.generationId,
                bundleSha256: descriptor.bundleSha256, keyEpoch: descriptor.keyEpoch,
                driveFileID: descriptor.driveFileID, storageAccountBinding: wrongBinding
            )
        }
        let wrong = try PasskeyBackupAuthenticatedHead(
            ownerSubject: selected.ownerSubject, backupNamespace: selected.backupNamespace,
            head: replacingBinding(XCTUnwrap(selected.head)),
            previous: replacingBinding(XCTUnwrap(selected.previous)),
            expectedOwnerSubject: selected.ownerSubject,
            expectedBackupNamespace: selected.backupNamespace,
            expectedStorageAccountBinding: wrongBinding
        )
        XCTAssertThrowsError(try PasskeyBackupGenerationMetadata(
            operationID: String(repeating: "A", count: 43), candidate: candidate, authenticatedHead: wrong
        )) { error in
            XCTAssertEqual(error as? PasskeyBackupOwnerGenerationHTTPError, .invalidMetadata)
        }
        XCTAssertFalse(PasskeyBackupReleaseConfig.isPasskeyBackupEnabled)
    }

    func testOwnerHeadHTTPRequiresExactSessionOwnerAccountAndClosedResponse() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let ownerTransport = GenerationTransportFixture()
        let source = try ownerHeadSource(fixture, transport: ownerTransport)
        let session = try ownerSession(candidate)
        ownerTransport.responses = [.success(.init(statusCode: 200, body: try ownerHeadBody(candidate)))]
        let head = try await source.readHead(session: session)
        XCTAssertEqual(try head.currentReadParameters().fileID, fileID)
        let request = try XCTUnwrap(ownerTransport.requests.first)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(
            request.url.absoluteString,
            "https://backup.fearlesswallet.io/api/passkey-backup/v1/owner/backup/head"
        )
        XCTAssertEqual(request.headers["Authorization"], "Bearer \(session.token)")
        XCTAssertEqual(request.headers["Cache-Control"], "no-store")
        XCTAssertFalse(request.headers.values.contains("fixture-token"))
        XCTAssertEqual(request.body, Data(#"{"schemaVersion":1}"#.utf8))
        XCTAssertFalse(try XCTUnwrap(String(data: XCTUnwrap(request.body), encoding: .utf8)).contains("prf"))
        XCTAssertEqual(String(reflecting: session), "PasskeyBackupOwnerSession(<redacted>)")
        XCTAssertEqual(Array(Mirror(reflecting: session).children).count, 0)
        XCTAssertEqual(fixture.oauth.refreshes, 2)

        XCTAssertThrowsError(try ownerHeadSource(
            fixture, transport: ownerTransport, baseURL: URL(string: "http://backup.fearlesswallet.io")!
        ))
        XCTAssertThrowsError(try PasskeyBackupOwnerSession(
            token: "session.bad", ownerSubject: candidate.context.ownerSubject,
            backupNamespace: candidate.context.backupNamespace,
            generation: 0, platform: "ios", expiresAtUnixSeconds: ownerNowUnixSeconds + 600
        ))
    }

    func testOwnerHeadHTTPRejectsExpiredSessionAndChangedSelectedGoogleAccount() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = [.success(.init(statusCode: 200, body: try ownerHeadBody(candidate)))]
        let source = try ownerHeadSource(fixture, transport: ownerTransport)
        let expired = try PasskeyBackupOwnerSession(
            token: "session." + String(repeating: "A", count: 43),
            ownerSubject: candidate.context.ownerSubject,
            backupNamespace: candidate.context.backupNamespace,
            generation: 0, platform: "ios", expiresAtUnixSeconds: ownerNowUnixSeconds
        )
        do {
            _ = try await source.readHead(session: expired)
            XCTFail("Expired owner session was accepted")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupOwnerHeadHTTPError, .invalidSession)
        }
        XCTAssertTrue(ownerTransport.requests.isEmpty)

        let differentAccount = try authorization(subject: "another-google-subject")
        fixture.oauth.current = differentAccount
        await assertFailure { _ = try await source.readHead(session: ownerSession(candidate)) }
        XCTAssertTrue(ownerTransport.requests.isEmpty)

        fixture.oauth.current = try authorization()
        ownerTransport.afterRequest = { _ in fixture.oauth.current = differentAccount }
        await assertFailure { _ = try await source.readHead(session: ownerSession(candidate)) }
        XCTAssertEqual(ownerTransport.requests.count, 1)
        XCTAssertFalse(ownerTransport.requests[0].headers.values.contains("fixture-token"))
    }

    func testOwnerHeadHTTPRechecksSessionExpiryAfterNetworkResponse() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = [.success(.init(statusCode: 200, body: try ownerHeadBody(candidate)))]
        var now = ownerNowUnixSeconds
        ownerTransport.afterRequest = { _ in now += 700 }
        let source = try ownerHeadSource(fixture, transport: ownerTransport, nowUnixSeconds: { now })
        do {
            _ = try await source.readHead(session: ownerSession(candidate))
            XCTFail("Session expired while the head request was pending")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupOwnerHeadHTTPError, .invalidSession)
        }
        XCTAssertEqual(ownerTransport.requests.count, 1)
    }

    func testOwnerHeadHTTPRejectsDuplicateCoercedAndSubstitutedFields() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let session = try ownerSession(candidate)
        let original = try String(decoding: ownerHeadBody(candidate), as: UTF8.self)
        let cases = [
            original.replacingOccurrences(of: #""schemaVersion":1"#, with: #""schemaVersion":"1""#),
            original.replacingOccurrences(of: #""schemaVersion":1"#, with: #""schemaVersion":1,"schemaVersion":1"#),
            original.replacingOccurrences(
                of: #""ownerSubject":"#, with: #""\u006fwnerSubject":"bogus","ownerSubject":"#
            ),
            original.replacingOccurrences(of: #""bundleSha256":"#, with: #""bundleSha256":"oops","bundleSha256":"#),
            original.replacingOccurrences(of: #""ownerSubject":"#, with: #""unexpected":null,"ownerSubject":"#),
            original.replacingOccurrences(of: candidate.context.ownerSubject, with: "owner:" + String(repeating: "A", count: 43)),
            original.replacingOccurrences(of: candidate.context.storageAccountBinding, with: String(repeating: "0", count: 64)),
            original + "{}"
        ]
        for body in cases {
            XCTAssertNotEqual(body, original)
            let ownerTransport = GenerationTransportFixture()
            ownerTransport.responses = [.success(.init(statusCode: 200, body: Data(body.utf8)))]
            let source = try ownerHeadSource(fixture, transport: ownerTransport)
            do {
                _ = try await source.readHead(session: session)
                XCTFail("Untrusted owner head was accepted")
            } catch {
                XCTAssertEqual(error as? PasskeyBackupOwnerHeadHTTPError, .malformedResponse)
            }
        }
    }

    @available(iOS 18.0, *)
    func testCurrentOwnerHeadReadbackRechecksHeadAfterLocalProof() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = [
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate)))
        ]
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                       .success(.init(statusCode: 200, body: candidate.bytes))]
        let ownerSource = try ownerHeadSource(fixture, transport: ownerTransport)
        let wallet = ReadbackWalletVerifierFixture()
        let result = try await PasskeyBackupHeadReadbackVerifier(
            storage: fixture.store,
            cryptographicVerifier: PasskeyBackupCryptoVerifier(walletVerifier: wallet),
            nowUnixSeconds: { self.ownerNowUnixSeconds }
        ).verifyCurrent(
            ownerHeadSource: ownerSource, ownerSession: ownerSession(candidate),
            verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet()
        )
        XCTAssertEqual(result.sha256, candidate.sha256)
        XCTAssertEqual(ownerTransport.requests.count, 2)
        XCTAssertEqual(fixture.transport.requests.count, 2)
        XCTAssertEqual(wallet.calls, 1)
        XCTAssertFalse(PasskeyBackupReleaseConfig.isPasskeyBackupEnabled)
    }

    @available(iOS 18.0, *)
    func testReadbackForAnotherWalletCannotReachTheWalletVerifier() async throws {
        // FPBKGEN2 names no wallet. A reader whose head names another wallet downloads and parses the
        // same bytes, and the passkey's unwrap refuses them before any plaintext exists.
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let wrongWallet = try PasskeyBackupExpectedWalletIdentity(
            storageKey: "wallet-1234", walletId: "wallet-009", publicIdentitySha256: String(repeating: "b", count: 64)
        )
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                       .success(.init(statusCode: 200, body: candidate.bytes))]
        let wallet = ReadbackWalletVerifierFixture()
        do {
            _ = try await PasskeyBackupHeadReadbackVerifier(
                storage: fixture.store,
                cryptographicVerifier: PasskeyBackupCryptoVerifier(walletVerifier: wallet),
                nowUnixSeconds: { self.ownerNowUnixSeconds }
            ).verify(
                authenticatedHead: authenticatedHead(candidate),
                verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: wrongWallet
            )
            XCTFail("A wallet the generation was not sealed for opened it")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupKeyWrapperError, .authenticationFailed)
        }
        XCTAssertEqual(fixture.transport.requests.count, 2)
        XCTAssertEqual(wallet.calls, 0)
    }

    @available(iOS 18.0, *)
    func testCurrentOwnerHeadReadbackRejectsExpiryDuringFinalGoogleCheck() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = [
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate)))
        ]
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                       .success(.init(statusCode: 200, body: candidate.bytes))]
        var now = ownerNowUnixSeconds
        fixture.oauth.afterRefresh = {
            if fixture.oauth.refreshes == 8 { now += 700 }
        }
        let ownerSource = try ownerHeadSource(fixture, transport: ownerTransport, nowUnixSeconds: { now })
        do {
            _ = try await PasskeyBackupHeadReadbackVerifier(
                storage: fixture.store,
                cryptographicVerifier: PasskeyBackupCryptoVerifier(
                    walletVerifier: ReadbackWalletVerifierFixture()
                ),
                nowUnixSeconds: { now }
            ).verifyCurrent(
                ownerHeadSource: ownerSource, ownerSession: ownerSession(candidate),
                verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet()
            )
            XCTFail("Expired owner session returned usable local evidence")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupOwnerHeadHTTPError, .invalidSession)
        }
        XCTAssertEqual(fixture.oauth.refreshes, 8)
        XCTAssertEqual(ownerTransport.requests.count, 2)
    }

    @available(iOS 18.0, *)
    func testCurrentOwnerHeadReadbackRejectsChangedHeadAfterLocalProof() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = [
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate, changedFileID: "replacement-generation-id")))
        ]
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                       .success(.init(statusCode: 200, body: candidate.bytes))]
        let ownerSource = try ownerHeadSource(fixture, transport: ownerTransport)
        do {
            _ = try await PasskeyBackupHeadReadbackVerifier(
                storage: fixture.store,
                cryptographicVerifier: PasskeyBackupCryptoVerifier(
                    walletVerifier: ReadbackWalletVerifierFixture()
                ),
                nowUnixSeconds: { self.ownerNowUnixSeconds }
            ).verifyCurrent(
                ownerHeadSource: ownerSource, ownerSession: ownerSession(candidate),
                verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet()
            )
            XCTFail("A changed owner head returned usable local evidence")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupAuthenticatedHeadError, .headChanged)
        }
        XCTAssertEqual(ownerTransport.requests.count, 2)
    }

    @available(iOS 18.0, *)
    func testCurrentOwnerHeadReadbackRejectsRevokedSessionAfterLocalProof() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = [
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate))),
            .success(.init(statusCode: 401))
        ]
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                       .success(.init(statusCode: 200, body: candidate.bytes))]
        let ownerSource = try ownerHeadSource(fixture, transport: ownerTransport)
        do {
            _ = try await PasskeyBackupHeadReadbackVerifier(
                storage: fixture.store,
                cryptographicVerifier: PasskeyBackupCryptoVerifier(
                    walletVerifier: ReadbackWalletVerifierFixture()
                ),
                nowUnixSeconds: { self.ownerNowUnixSeconds }
            ).verifyCurrent(
                ownerHeadSource: ownerSource, ownerSession: ownerSession(candidate),
                verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet()
            )
            XCTFail("A revoked owner session returned usable local evidence")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupOwnerHeadHTTPError, .httpStatus(401))
        }
        XCTAssertEqual(ownerTransport.requests.count, 2)
    }

    @available(iOS 18.0, *)
    func testHeadReadbackDecryptsExactCommittedGenerationAndReturnsOnlyLocalEvidence() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let wallet = ReadbackWalletVerifierFixture()
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                       .success(.init(statusCode: 200, body: candidate.bytes))]
        let result = try await PasskeyBackupHeadReadbackVerifier(
            storage: fixture.store,
            cryptographicVerifier: PasskeyBackupCryptoVerifier(walletVerifier: wallet)
        ).verify(
            authenticatedHead: authenticatedHead(candidate),
            verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet()
        )
        XCTAssertEqual(result.headRevision, 7)
        XCTAssertEqual(result.fileID, candidate.fileID)
        XCTAssertEqual(result.sha256, candidate.sha256)
        XCTAssertEqual(result.publicIdentitySha256, String(repeating: "b", count: 64))
        XCTAssertEqual(wallet.calls, 1)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["GET", "GET"])
        XCTAssertEqual(fixture.oauth.refreshes, 3)
        XCTAssertEqual(String(reflecting: result), "PasskeyBackupLocallyVerifiedHead(<redacted>)")
        XCTAssertFalse(PasskeyBackupReleaseConfig.isPasskeyBackupEnabled)
    }

    @available(iOS 18.0, *)
    func testHeadReadbackRejectsMissingGenerationBeforeLocalPRFUse() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let wallet = ReadbackWalletVerifierFixture()
        fixture.transport.responses = [.success(.init(statusCode: 404))]
        do {
            _ = try await PasskeyBackupHeadReadbackVerifier(
                storage: fixture.store,
                cryptographicVerifier: PasskeyBackupCryptoVerifier(walletVerifier: wallet)
            ).verify(
                authenticatedHead: authenticatedHead(candidate),
                verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet()
            )
            XCTFail("Missing committed ciphertext was accepted")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupGenerationCoordinatorError, .generationUnavailable)
        }
        XCTAssertEqual(wallet.calls, 0)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["GET"])
    }

    @available(iOS 18.0, *)
    func testHeadReadbackRejectsAccountChangeAfterLocalDecryption() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let wallet = ReadbackWalletVerifierFixture()
        let changed = try authorization(subject: "other-subject")
        wallet.afterVerify = { await MainActor.run { fixture.oauth.current = changed } }
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                       .success(.init(statusCode: 200, body: candidate.bytes))]
        do {
            _ = try await PasskeyBackupHeadReadbackVerifier(
                storage: fixture.store,
                cryptographicVerifier: PasskeyBackupCryptoVerifier(walletVerifier: wallet)
            ).verify(
                authenticatedHead: authenticatedHead(candidate),
                verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet()
            )
            XCTFail("Readback from a switched Google account was accepted")
        } catch { XCTAssertEqual(error as? GoogleDrivePasskeyBackupError, .accountChanged) }
        XCTAssertEqual(wallet.calls, 1)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["GET", "GET"])
    }

    @available(iOS 18.0, *)
    func testHeadReadbackRejectsMissingOriginalKeySigningProof() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let wallet = ReadbackWalletVerifierFixture()
        wallet.originalKeySigningVerified = false
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                       .success(.init(statusCode: 200, body: candidate.bytes))]
        do {
            _ = try await PasskeyBackupHeadReadbackVerifier(
                storage: fixture.store,
                cryptographicVerifier: PasskeyBackupCryptoVerifier(walletVerifier: wallet)
            ).verify(
                authenticatedHead: authenticatedHead(candidate),
                verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet()
            )
            XCTFail("Original-key signing failure was accepted")
        } catch { XCTAssertEqual(error as? PasskeyBackupGenerationCoordinatorError, .localVerificationFailed) }
        XCTAssertEqual(wallet.calls, 1)
    }

    func testCommittedHeadRejectsOwnerAccountAndParentSubstitutionBeforeNetwork() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let descriptor = try PasskeyBackupHeadDescriptor(
            headRevision: 7, parentHeadRevision: 6, parentHeadSha256: candidate.context.parentHeadSha256,
            generationId: candidate.context.generationId, bundleSha256: candidate.sha256,
            keyEpoch: candidate.context.keyEpoch, driveFileID: fileID,
            storageAccountBinding: candidate.context.storageAccountBinding
        )
        let previous = try PasskeyBackupHeadDescriptor(
            headRevision: 6, parentHeadRevision: 5, parentHeadSha256: String(repeating: "b", count: 64),
            generationId: String(repeating: "E", count: 43), bundleSha256: String(repeating: "a", count: 64),
            keyEpoch: 6, driveFileID: "previous-drive-id",
            storageAccountBinding: candidate.context.storageAccountBinding
        )
        XCTAssertThrowsError(try PasskeyBackupAuthenticatedHead(
            ownerSubject: candidate.context.ownerSubject, backupNamespace: candidate.context.backupNamespace,
            head: descriptor, previous: previous, expectedOwnerSubject: "owner:" + String(repeating: "A", count: 43),
            expectedBackupNamespace: candidate.context.backupNamespace,
            expectedStorageAccountBinding: candidate.context.storageAccountBinding
        ))
        XCTAssertThrowsError(try PasskeyBackupAuthenticatedHead(
            ownerSubject: candidate.context.ownerSubject, backupNamespace: candidate.context.backupNamespace,
            head: descriptor, previous: previous, expectedOwnerSubject: candidate.context.ownerSubject,
            expectedBackupNamespace: candidate.context.backupNamespace,
            expectedStorageAccountBinding: String(repeating: "c", count: 64)
        ))
        XCTAssertThrowsError(try PasskeyBackupAuthenticatedHead(
            ownerSubject: candidate.context.ownerSubject, backupNamespace: candidate.context.backupNamespace,
            head: descriptor, previous: nil, expectedOwnerSubject: candidate.context.ownerSubject,
            expectedBackupNamespace: candidate.context.backupNamespace,
            expectedStorageAccountBinding: candidate.context.storageAccountBinding
        ))
        let wrongParent = try PasskeyBackupHeadDescriptor(
            headRevision: 6, parentHeadRevision: 5, parentHeadSha256: String(repeating: "b", count: 64),
            generationId: String(repeating: "E", count: 43), bundleSha256: String(repeating: "d", count: 64),
            keyEpoch: 6, driveFileID: "previous-drive-id",
            storageAccountBinding: candidate.context.storageAccountBinding
        )
        XCTAssertThrowsError(try PasskeyBackupAuthenticatedHead(
            ownerSubject: candidate.context.ownerSubject, backupNamespace: candidate.context.backupNamespace,
            head: descriptor, previous: wrongParent, expectedOwnerSubject: candidate.context.ownerSubject,
            expectedBackupNamespace: candidate.context.backupNamespace,
            expectedStorageAccountBinding: candidate.context.storageAccountBinding
        ))
        XCTAssertThrowsError(try PasskeyBackupHeadDescriptor(
            headRevision: 7, parentHeadRevision: 5, parentHeadSha256: candidate.context.parentHeadSha256,
            generationId: candidate.context.generationId, bundleSha256: candidate.sha256,
            keyEpoch: candidate.context.keyEpoch, driveFileID: fileID,
            storageAccountBinding: candidate.context.storageAccountBinding
        ))
        XCTAssertTrue(fixture.transport.requests.isEmpty)
    }

    func testAuthenticatedHeadAcceptsOnlyHistoriesTheAuthorityCanCommit() throws {
        // The authority keeps the key epoch or raises it by one, and never reuses a digest.
        let binding = String(repeating: "c", count: 64)
        func descriptor(revision: Int64, parent: String?, bundle: String, epoch: Int64, label: String) throws
            -> PasskeyBackupHeadDescriptor {
            try PasskeyBackupHeadDescriptor(
                headRevision: revision, parentHeadRevision: revision - 1, parentHeadSha256: parent,
                generationId: String(repeating: label, count: 43), bundleSha256: bundle,
                keyEpoch: epoch, driveFileID: "drive-" + label, storageAccountBinding: binding
            )
        }
        func pair(
            previousEpoch: Int64, headEpoch: Int64, revision: Int64 = 9, sameDigest: Bool = false,
            headBundle: String? = nil, previousParent: String = String(repeating: "b", count: 64)
        ) throws -> PasskeyBackupAuthenticatedHead {
            let previousDigest = String(repeating: "a", count: 64)
            let previous = try descriptor(
                revision: revision - 1, parent: previousParent, bundle: previousDigest,
                epoch: previousEpoch, label: "E"
            )
            let head = try descriptor(
                revision: revision, parent: previousDigest,
                bundle: headBundle ?? (sameDigest ? previousDigest : String(repeating: "d", count: 64)),
                epoch: headEpoch, label: "Q"
            )
            let owner = "owner:" + String(repeating: "A", count: 43)
            let namespace = "backup:" + String(repeating: "I", count: 43)
            return try PasskeyBackupAuthenticatedHead(
                ownerSubject: owner, backupNamespace: namespace, head: head, previous: previous,
                expectedOwnerSubject: owner, expectedBackupNamespace: namespace,
                expectedStorageAccountBinding: binding
            )
        }

        XCTAssertNoThrow(try pair(previousEpoch: 7, headEpoch: 7))
        XCTAssertNoThrow(try pair(previousEpoch: 7, headEpoch: 8))
        let maxSafe = PasskeyBackupHeadDescriptor.maxSafeInteger
        XCTAssertNoThrow(try pair(previousEpoch: maxSafe - 1, headEpoch: maxSafe, revision: maxSafe))
        for (previousEpoch, headEpoch) in [(7, 9), (1, maxSafe), (8, 7)] as [(Int64, Int64)] {
            XCTAssertThrowsError(try pair(previousEpoch: previousEpoch, headEpoch: headEpoch, revision: maxSafe)) { error in
                XCTAssertEqual(error as? PasskeyBackupAuthenticatedHeadError, .brokenHistory)
            }
        }
        XCTAssertThrowsError(try pair(previousEpoch: 7, headEpoch: 7, sameDigest: true)) { error in
            XCTAssertEqual(error as? PasskeyBackupAuthenticatedHeadError, .brokenHistory)
        }
        // The authority never records a digest twice: a head cannot carry its grandparent's digest, and the
        // previous head cannot be its own parent.
        XCTAssertThrowsError(try pair(previousEpoch: 7, headEpoch: 7, headBundle: String(repeating: "b", count: 64))) {
            XCTAssertEqual($0 as? PasskeyBackupAuthenticatedHeadError, .brokenHistory)
        }
        XCTAssertThrowsError(try pair(previousEpoch: 7, headEpoch: 7, previousParent: String(repeating: "a", count: 64))) {
            XCTAssertEqual($0 as? PasskeyBackupAuthenticatedHeadError, .brokenHistory)
        }
    }

    func testHeadDescriptorRefusesValuesTheAuthorityCannotCommit() throws {
        // The authority stores revisions and key epochs as JavaScript safe integers.
        let maxSafe = PasskeyBackupHeadDescriptor.maxSafeInteger
        let binding = String(repeating: "c", count: 64)
        func descriptor(revision: Int64, epoch: Int64) throws -> PasskeyBackupHeadDescriptor {
            try PasskeyBackupHeadDescriptor(
                headRevision: revision, parentHeadRevision: revision - 1,
                parentHeadSha256: revision == 1 ? nil : String(repeating: "a", count: 64),
                generationId: String(repeating: "Q", count: 43), bundleSha256: String(repeating: "d", count: 64),
                keyEpoch: epoch, driveFileID: "drive-Q", storageAccountBinding: binding
            )
        }

        XCTAssertNoThrow(try descriptor(revision: maxSafe, epoch: maxSafe))
        XCTAssertNoThrow(try descriptor(revision: 7, epoch: 7))
        // The epoch starts at 1 and rises at most one per commit, so it never exceeds the revision.
        for (revision, epoch) in [(1, maxSafe + 1), (1, Int64.max), (maxSafe + 1, 1), (Int64.max, 1),
                                  (1, 2), (6, 7), (maxSafe - 1, maxSafe)] as [(Int64, Int64)] {
            XCTAssertThrowsError(try descriptor(revision: revision, epoch: epoch)) { error in
                XCTAssertEqual(error as? PasskeyBackupAuthenticatedHeadError, .invalidDescriptor)
            }
        }
    }

    func testAuthenticatedHeadAcceptsAFirstHeadOnlyAtKeyEpochOne() throws {
        // The authority commits the first generation only at key epoch 1.
        let binding = String(repeating: "c", count: 64)
        let owner = "owner:" + String(repeating: "A", count: 43)
        let namespace = "backup:" + String(repeating: "I", count: 43)
        func first(epoch: Int64) throws -> PasskeyBackupAuthenticatedHead {
            let head = try PasskeyBackupHeadDescriptor(
                headRevision: 1, parentHeadRevision: 0, parentHeadSha256: nil,
                generationId: String(repeating: "Q", count: 43), bundleSha256: String(repeating: "d", count: 64),
                keyEpoch: epoch, driveFileID: "drive-Q", storageAccountBinding: binding
            )
            return try PasskeyBackupAuthenticatedHead(
                ownerSubject: owner, backupNamespace: namespace, head: head, previous: nil,
                expectedOwnerSubject: owner, expectedBackupNamespace: namespace,
                expectedStorageAccountBinding: binding
            )
        }

        XCTAssertNoThrow(try first(epoch: 1))
        // A first head is at revision 1, so the descriptor itself refuses any later epoch.
        for epoch in [2, 7, PasskeyBackupHeadDescriptor.maxSafeInteger] as [Int64] {
            XCTAssertThrowsError(try first(epoch: epoch)) { error in
                XCTAssertEqual(error as? PasskeyBackupAuthenticatedHeadError, .invalidDescriptor)
            }
        }
    }

    func testEmptyAuthenticatedHeadCannotChooseUncommittedDriveCandidate() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let empty = try PasskeyBackupAuthenticatedHead(
            ownerSubject: candidate.context.ownerSubject, backupNamespace: candidate.context.backupNamespace,
            head: nil, previous: nil, expectedOwnerSubject: candidate.context.ownerSubject,
            expectedBackupNamespace: candidate.context.backupNamespace,
            expectedStorageAccountBinding: candidate.context.storageAccountBinding
        )
        await assertFailure { _ = try await fixture.store.readCurrentHead(empty, expectedWallet: try self.expectedWallet()) }
        XCTAssertTrue(fixture.transport.requests.isEmpty)
    }

    func testAccountSwitchBetweenMetadataAndMediaCannotReadWithOtherBearer() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate)))]
        fixture.transport.afterRequest = { _ in fixture.oauth.current = try! self.authorization(subject: "other-subject") }
        await assertFailure { _ = try await fixture.store.readCandidate(
            fileID: self.fileID, expectedContext: candidate.context, expectedSha256: candidate.sha256,
            expectedWallet: try self.expectedWallet()
        ) }
        XCTAssertEqual(fixture.transport.requests.count, 1)
        XCTAssertEqual(fixture.oauth.refreshes, 1)
    }

    func testInitialAccountSwitchMissingScopeOrInvalidTokenDenyBeforeNetwork() async throws {
        for invalid in try [authorization(subject: "other-subject"), authorization(scopes: []),
                            authorization(expiresAt: Date(timeIntervalSince1970: 1)), authorization(token: "bad\r\ntoken")] {
            let fixture = try fixture()
            let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
            fixture.oauth.current = invalid
            await assertFailure { _ = try await self.submit(candidate, fixture: fixture) }
            XCTAssertTrue(fixture.transport.requests.isEmpty)
        }
    }

    func testWrongStorageSubjectAndInvalidPathOrDigestDenyBeforeOAuth() async throws {
        let fixture = try fixture()
        let wrong = try generation(subject: "other-subject")
        XCTAssertThrowsError(try fixture.store.prepareCandidate(fileID: fileID, generation: wrong))
        XCTAssertThrowsError(try fixture.store.prepareCandidate(fileID: "../id", generation: generation()))
        let context = try generation().context
        for pair in [("../id", String(repeating: "a", count: 64)), (fileID, "not-a-digest")] {
            await assertFailure { _ = try await fixture.store.readCandidate(
                fileID: pair.0, expectedContext: context, expectedSha256: pair.1,
                expectedWallet: try self.expectedWallet()
            ) }
        }
        XCTAssertEqual(fixture.oauth.refreshes, 0)
        XCTAssertTrue(fixture.transport.requests.isEmpty)
    }

    func testMetadataRejectsEveryIdentitySizeSpaceAndPropertySubstitutionBeforeMedia() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let valid = try metadataObject(candidate)
        var mutations: [[String: Any]] = []
        for (key, value): (String, Any) in [
            ("id", "other"), ("name", "other.bin"), ("mimeType", "text/plain"), ("spaces", ["drive"]),
            ("spaces", ["appDataFolder", "appDataFolder"]), ("size", 527), ("size", "0527"), ("size", "0"),
            ("size", "524289"), ("size", "9223372036854775808"), ("size", "-1"), ("extra", "value")
        ] {
            var changed = valid; changed[key] = value; mutations.append(changed)
        }
        for key in ["format", "namespaceSha256", "generationId", "bundleSha256"] {
            var changed = valid
            var properties = try XCTUnwrap(valid["appProperties"] as? [String: String])
            properties[key] = "substituted"
            changed["appProperties"] = properties
            mutations.append(changed)
        }
        for mutation in mutations {
            fixture.transport.requests = []
            fixture.transport.responses = [.success(.init(statusCode: 200, body: try json(mutation)))]
            await assertFailure { _ = try await fixture.store.readCandidate(
                fileID: self.fileID, expectedContext: candidate.context, expectedSha256: candidate.sha256,
                expectedWallet: try self.expectedWallet()
            ) }
            XCTAssertEqual(fixture.transport.requests.count, 1)
        }
    }

    func testMetadataRejectsDuplicateNestedKeysOversizeAndTrailingJSON() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let valid = String(decoding: try metadata(candidate), as: UTF8.self)
        let responses = [valid + "{}", valid.replacingOccurrences(of: "\"format\":", with: "\"format\":\"FPBKGEN2\",\"format\":"),
                         valid.replacingOccurrences(of: "\"id\":", with: "\"id\":\"other\",\"\\u0069d\":"),
                         String(repeating: " ", count: 8193)]
        for text in responses {
            fixture.transport.requests = []
            fixture.transport.responses = [.success(.init(statusCode: 200, body: Data(text.utf8)))]
            await assertFailure { _ = try await fixture.store.readCandidate(
                fileID: self.fileID, expectedContext: candidate.context, expectedSha256: candidate.sha256,
                expectedWallet: try self.expectedWallet()
            ) }
            XCTAssertEqual(fixture.transport.requests.count, 1)
        }
    }

    func testReadRejectsWrongLengthDigestAndContextEvenWithMatchingMetadata() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        var tampered = candidate.bytes; tampered[tampered.count - 1] ^= 1
        for bytes in [candidate.bytes.dropLast(), candidate.bytes + Data([0]), tampered] {
            fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                           .success(.init(statusCode: 200, body: Data(bytes)))]
            await assertFailure { _ = try await fixture.store.readCandidate(
                fileID: self.fileID, expectedContext: candidate.context, expectedSha256: candidate.sha256,
                expectedWallet: try self.expectedWallet()
            ) }
        }
        let foreign = try fixture.store.prepareCandidate(fileID: fileID, generation: generation(epoch: 8))
        var spoof = try metadataObject(candidate)
        var properties = try XCTUnwrap(spoof["appProperties"] as? [String: String])
        properties["bundleSha256"] = foreign.sha256; spoof["appProperties"] = properties
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try json(spoof))),
                                       .success(.init(statusCode: 200, body: foreign.bytes))]
        await assertFailure { _ = try await fixture.store.readCandidate(
            fileID: self.fileID, expectedContext: candidate.context, expectedSha256: foreign.sha256,
            expectedWallet: try self.expectedWallet()
        ) }
    }

    func testObserved404NeverAllocatesRetriesOrDeletes() async throws {
        for missingMedia in [false, true] {
            let fixture = try fixture()
            let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
            fixture.transport.responses = missingMedia ? [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                                          .success(.init(statusCode: 404))] : [.success(.init(statusCode: 404))]
            let read = try await fixture.store.readCandidate(
                fileID: fileID, expectedContext: candidate.context, expectedSha256: candidate.sha256,
                expectedWallet: try self.expectedWallet()
            )
            XCTAssertNil(read)
            XCTAssertEqual(fixture.transport.requests.map(\.method), missingMedia ? ["GET", "GET"] : ["GET"])
        }
    }

    func testMaximumLegacyEnvelopeFitsGenerationAndLegacyTransportBoundRemainsUnchanged() async throws {
        let fixture = try fixture()
        let generation = try generation(maximumEnvelope: true)
        XCTAssertEqual(generation.envelope.encryptedPayload.count, 256 * 1024)
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation)
        XCTAssertGreaterThan(candidate.size, 256 * 1024)
        XCTAssertLessThan(candidate.size, 512 * 1024)
        let account = try GoogleDriveBackupAccount(subject: subject, email: "alice@example.com")
        let defaultStore = try GoogleDrivePasskeyGenerationStorage(
            account: account, tokenProvider: GoogleDrivePasskeyBackupTokenProvider(account: account, session: fixture.oauth)
        )
        XCTAssertEqual(try defaultStore.prepareCandidate(fileID: fileID, generation: generation).bytes, candidate.bytes)
        XCTAssertEqual(fixture.oauth.refreshes, 0)
        fixture.transport.responses = [.success(.init(statusCode: 200, body: try metadata(candidate))),
                                       .success(.init(statusCode: 200, body: candidate.bytes))]
        let read = try await fixture.store.readCandidate(
            fileID: fileID, expectedContext: candidate.context, expectedSha256: candidate.sha256,
            expectedWallet: try self.expectedWallet()
        )
        XCTAssertEqual(read?.envelope.encryptedPayload, generation.envelope.encryptedPayload)
        XCTAssertEqual(PasskeyBackupHTTPTransportPolicy.maximumResponseBytes, 256 * 1024)
        XCTAssertThrowsError(try URLSessionPasskeyBackupHTTPTransport(maximumResponseBytes: 256 * 1024 + 1))
    }

    func testGenerationURLSessionAcceptsExactCapAndRejectsDeclaredAndStreamedOverflow() async throws {
        for mode in ["exact", "declared", "streamed"] {
            GenerationURLProtocol.install { instance, request in
                let headers = mode == "declared" ? ["Content-Length": "524289"] : [:]
                instance.respond(
                    request: request,
                    headers: headers,
                    chunks: mode == "declared" ? [] : [Data(repeating: 1, count: 524_288)] +
                        (mode == "streamed" ? [Data([2])] : [])
                )
            }
            defer { GenerationURLProtocol.reset() }
            let transport = URLSessionPasskeyGenerationTransport(configuration: configuration())
            do {
                let response = try await transport.execute(transportRequest())
                XCTAssertEqual(mode, "exact")
                XCTAssertEqual(response.body.count, 524_288)
            } catch {
                XCTAssertNotEqual(mode, "exact")
                XCTAssertEqual(error as? PasskeyBackupError, .challengeServiceResponseTooLarge)
            }
            XCTAssertEqual(transport.inFlightRequestCount, 0)
        }
    }

    func testGenerationTransportUsesSingleBodyStreamAndRefusesRedirectReplayAndAmbientAuthentication() async throws {
        let body = Data("opaque fixture bytes".utf8)
        GenerationURLProtocol.install { instance, request in
            XCTAssertNil(request.httpBody)
            XCTAssertNotNil(request.httpBodyStream)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Length"), String(body.count))
            instance.respond(request: request, chunks: [])
        }
        defer { GenerationURLProtocol.reset() }
        let transport = URLSessionPasskeyGenerationTransport(configuration: configuration())
        _ = try await transport.execute(transportRequest(method: "POST", body: body))
        let delegate = PasskeyBackupGenerationSessionDelegate()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: transportRequest().url)
        delegate.urlSession(session, task: task, needNewBodyStream: { XCTAssertNil($0) })
        if #available(iOS 17.0, *) {
            delegate.urlSession(session, task: task, needNewBodyStreamFrom: 1, completionHandler: { XCTAssertNil($0) })
        }
        delegate.urlSession(session, task: task, willPerformHTTPRedirection: HTTPURLResponse(
            url: transportRequest().url, statusCode: 307, httpVersion: nil, headerFields: nil
        )!, newRequest: URLRequest(url: URL(string: "https://foreign.example/")!)) { XCTAssertNil($0) }
        let challenge = URLAuthenticationChallenge(
            protectionSpace: URLProtectionSpace(
                host: "www.googleapis.com", port: 443, protocol: "https", realm: nil,
                authenticationMethod: NSURLAuthenticationMethodHTTPBasic
            ),
            proposedCredential: nil,
            previousFailureCount: 0,
            failureResponse: nil,
            error: nil,
            sender: GenerationChallengeSender()
        )
        delegate.urlSession(session, task: task, didReceive: challenge) { disposition, credential in
            XCTAssertEqual(disposition, .cancelAuthenticationChallenge); XCTAssertNil(credential)
        }
    }

    func testGenerationTransportCancellationReleasesPendingRequest() async throws {
        let started = expectation(description: "started")
        GenerationURLProtocol.install { _, _ in started.fulfill() }
        defer { GenerationURLProtocol.reset() }
        let transport = URLSessionPasskeyGenerationTransport(configuration: configuration())
        let task = Task { try await transport.execute(transportRequest()) }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled request succeeded") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(transport.inFlightRequestCount, 0)
    }

    func testGenerationTransportRejectsMutationMethodsAndForeignOriginsBeforeNetwork() async throws {
        let transport = URLSessionPasskeyGenerationTransport(configuration: configuration())
        for request in [transportRequest(method: "PATCH"), transportRequest(method: "DELETE"),
                        PasskeyBackupHTTPRequest(method: "GET", url: URL(string: "https://foreign.example/")!),
                        PasskeyBackupHTTPRequest(method: "GET", url: URL(string: "http://www.googleapis.com/")!)] {
            await assertFailure { _ = try await transport.execute(request) }
        }
    }

    @available(iOS 18.0, *)
    func testVerifiedPromotionCommitsOnlyAfterDecryptionAndChecksCommittedBytes() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        let wallet = ReadbackWalletVerifierFixture()
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = [
            .success(.init(statusCode: 200, body: try parentHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try parentHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try parentHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate)))
        ]
        let grantBody = try json([
            "token": "grant." + String(repeating: "E", count: 43),
            "expiresAt": ownerNowUnixSeconds + 60
        ])
        let generationTransport = GenerationTransportFixture()
        generationTransport.responses = [
            .success(.init(statusCode: 200, body: Data(#"{"status":"absent"}"#.utf8))),
            .success(.init(statusCode: 200, body: grantBody)),
            .success(.init(statusCode: 200, body: try committedOperation(candidate)))
        ]
        fixture.transport.responses = [
            .success(.init(statusCode: 201, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes)),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes))
        ]
        let result = try await promotion(
            fixture, journal: journal, wallet: wallet,
            ownerTransport: ownerTransport, generationTransport: generationTransport
        ).promote(
            operationID: coordinatorOperationID, ownerSession: ownerSession(candidate),
            verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet(),
            candidate: candidate
        )
        XCTAssertEqual(result.headRevision, 7)
        XCTAssertEqual(result.sha256, candidate.sha256)
        XCTAssertEqual(wallet.calls, 1)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["POST", "GET", "GET", "GET", "GET"])
        XCTAssertEqual(generationTransport.requests.map(\.url.lastPathComponent), [
            "operation", "grant", "commit"
        ])
        XCTAssertTrue(try XCTUnwrap(journal.read(
            operationID: coordinatorOperationID, expectedScope: scope(candidate)
        )).createAttempted)
        XCTAssertTrue(try XCTUnwrap(journal.read(
            operationID: coordinatorOperationID, expectedScope: scope(candidate)
        )).commitAttempted)
    }

    @available(iOS 18.0, *)
    func testVerifiedPromotionRejectsHeadAdvanceAfterFinalAccountCheck() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        let wallet = ReadbackWalletVerifierFixture()
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = [
            .success(.init(statusCode: 200, body: try parentHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try parentHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try parentHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(advancedHead(candidate))))
        ]
        let generationTransport = GenerationTransportFixture()
        generationTransport.responses = [
            .success(.init(statusCode: 200, body: Data(#"{"status":"absent"}"#.utf8))),
            .success(.init(statusCode: 200, body: try json([
                "token": "grant." + String(repeating: "E", count: 43),
                "expiresAt": ownerNowUnixSeconds + 60
            ]))),
            .success(.init(statusCode: 200, body: try committedOperation(candidate)))
        ]
        fixture.transport.responses = [
            .success(.init(statusCode: 201, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes)),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes))
        ]
        do {
            _ = try await promotion(
                fixture, journal: journal, wallet: wallet,
                ownerTransport: ownerTransport, generationTransport: generationTransport
            ).promote(
                operationID: coordinatorOperationID, ownerSession: ownerSession(candidate),
                verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet(),
                candidate: candidate
            )
            XCTFail("A newer head after the final account check returned stale proof")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupAuthenticatedHeadError, .headChanged)
        }
        XCTAssertEqual(wallet.calls, 1)
        XCTAssertEqual(ownerTransport.requests.count, 6)
    }

    @available(iOS 18.0, *)
    func testVerifiedPromotionRejectsFailedOriginalKeyProofBeforeGrant() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        let wallet = ReadbackWalletVerifierFixture()
        wallet.originalKeySigningVerified = false
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = [.success(.init(statusCode: 200, body: try parentHeadBody(candidate)))]
        let generationTransport = GenerationTransportFixture()
        generationTransport.responses = [
            .success(.init(statusCode: 200, body: Data(#"{"status":"absent"}"#.utf8)))
        ]
        fixture.transport.responses = [
            .success(.init(statusCode: 201, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes))
        ]
        await assertFailure {
            _ = try await promotion(
                fixture, journal: journal, wallet: wallet,
                ownerTransport: ownerTransport, generationTransport: generationTransport
            ).promote(
                operationID: coordinatorOperationID, ownerSession: ownerSession(candidate),
                verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet(),
                candidate: candidate
            )
        }
        XCTAssertEqual(generationTransport.requests.map(\.url.lastPathComponent), ["operation"])
        XCTAssertEqual(wallet.calls, 1)
    }

    @available(iOS 18.0, *)
    func testVerifiedPromotionReconcilesLostCommitResponseWithoutSecondUpload() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        let wallet = ReadbackWalletVerifierFixture()
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = [
            .success(.init(statusCode: 200, body: try parentHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try parentHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try parentHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate))),
            .success(.init(statusCode: 200, body: try ownerHeadBody(candidate)))
        ]
        let generationTransport = GenerationTransportFixture()
        generationTransport.responses = [
            .success(.init(statusCode: 200, body: Data(#"{"status":"absent"}"#.utf8))),
            .success(.init(statusCode: 200, body: try json([
                "token": "grant." + String(repeating: "E", count: 43),
                "expiresAt": ownerNowUnixSeconds + 60
            ]))),
            .failure(URLError(.networkConnectionLost)),
            .success(.init(statusCode: 200, body: try committedOperation(candidate)))
        ]
        fixture.transport.responses = [
            .success(.init(statusCode: 201, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes)),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes))
        ]
        let result = try await promotion(
            fixture, journal: journal, wallet: wallet,
            ownerTransport: ownerTransport, generationTransport: generationTransport
        ).promote(
            operationID: coordinatorOperationID, ownerSession: ownerSession(candidate),
            verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet(),
            candidate: candidate
        )
        XCTAssertEqual(result.sha256, candidate.sha256)
        XCTAssertEqual(wallet.calls, 1)
        XCTAssertEqual(fixture.transport.requests.filter { $0.method == "POST" }.count, 1)
        XCTAssertEqual(generationTransport.requests.map(\.url.lastPathComponent), [
            "operation", "grant", "commit", "operation"
        ])
    }

    @available(iOS 18.0, *)
    func testVerifiedPromotionRestartReadsCommittedJournalWithoutUpload() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        _ = try journal.persistPrepared(
            operationID: coordinatorOperationID, candidate: candidate, expectedScope: scope(candidate)
        )
        XCTAssertTrue(try journal.admitFirstCreateAttempt(
            operationID: coordinatorOperationID, expectedScope: scope(candidate)
        ))
        XCTAssertTrue(try journal.admitFirstCommitAttempt(
            operationID: coordinatorOperationID, expectedScope: scope(candidate)
        ))
        let wallet = ReadbackWalletVerifierFixture()
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = Array(repeating: .success(.init(
            statusCode: 200, body: try ownerHeadBody(candidate)
        )), count: 5)
        let generationTransport = GenerationTransportFixture()
        generationTransport.responses = [
            .success(.init(statusCode: 200, body: try committedOperation(candidate)))
        ]
        fixture.transport.responses = [
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes))
        ]
        let result = try await promotion(
            fixture, journal: journal, wallet: wallet,
            ownerTransport: ownerTransport, generationTransport: generationTransport
        ).promote(
            operationID: coordinatorOperationID, ownerSession: ownerSession(candidate),
            verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet()
        )
        XCTAssertEqual(result.sha256, candidate.sha256)
        XCTAssertEqual(wallet.calls, 1)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["GET", "GET"])
        XCTAssertEqual(generationTransport.requests.map(\.url.lastPathComponent), ["operation"])
    }

    @available(iOS 18.0, *)
    func testVerifiedPromotionRestartWithAbsentStatusNeverRetriesCommit() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        _ = try journal.persistPrepared(
            operationID: coordinatorOperationID, candidate: candidate, expectedScope: scope(candidate)
        )
        XCTAssertTrue(try journal.admitFirstCreateAttempt(
            operationID: coordinatorOperationID, expectedScope: scope(candidate)
        ))
        XCTAssertTrue(try journal.admitFirstCommitAttempt(
            operationID: coordinatorOperationID, expectedScope: scope(candidate)
        ))
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = [.success(.init(statusCode: 200, body: try parentHeadBody(candidate)))]
        let generationTransport = GenerationTransportFixture()
        generationTransport.responses = [
            .success(.init(statusCode: 200, body: Data(#"{"status":"absent"}"#.utf8)))
        ]
        do {
            _ = try await promotion(
                fixture, journal: journal, wallet: ReadbackWalletVerifierFixture(),
                ownerTransport: ownerTransport, generationTransport: generationTransport
            ).promote(
                operationID: coordinatorOperationID, ownerSession: ownerSession(candidate),
                verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet()
            )
            XCTFail("A prior commit attempt was repeated")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupVerifiedPromotionError, .unresolvedCommit)
        }
        XCTAssertTrue(fixture.transport.requests.isEmpty)
        XCTAssertEqual(generationTransport.requests.map(\.url.lastPathComponent), ["operation"])
    }

    @available(iOS 18.0, *)
    func testVerifiedPromotionKeepsJournalWhenCommitOutcomeRemainsAbsent() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        let ownerTransport = GenerationTransportFixture()
        ownerTransport.responses = Array(repeating: .success(.init(
            statusCode: 200, body: try parentHeadBody(candidate)
        )), count: 3)
        let generationTransport = GenerationTransportFixture()
        generationTransport.responses = [
            .success(.init(statusCode: 200, body: Data(#"{"status":"absent"}"#.utf8))),
            .success(.init(statusCode: 200, body: try json([
                "token": "grant." + String(repeating: "E", count: 43),
                "expiresAt": ownerNowUnixSeconds + 60
            ]))),
            .failure(URLError(.networkConnectionLost)),
            .success(.init(statusCode: 200, body: Data(#"{"status":"absent"}"#.utf8)))
        ]
        fixture.transport.responses = [
            .success(.init(statusCode: 201, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes))
        ]
        do {
            _ = try await promotion(
                fixture, journal: journal, wallet: ReadbackWalletVerifierFixture(),
                ownerTransport: ownerTransport, generationTransport: generationTransport
            ).promote(
                operationID: coordinatorOperationID, ownerSession: ownerSession(candidate),
                verifiedPRF: try await verifiedReadbackPRF(), expectedWallet: expectedWallet(),
                candidate: candidate
            )
            XCTFail("Unknown commit outcome was treated as complete")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupVerifiedPromotionError, .unresolvedCommit)
        }
        XCTAssertTrue(try XCTUnwrap(journal.read(
            operationID: coordinatorOperationID, expectedScope: scope(candidate)
        )).createAttempted)
        XCTAssertTrue(try XCTUnwrap(journal.read(
            operationID: coordinatorOperationID, expectedScope: scope(candidate)
        )).commitAttempted)
        XCTAssertEqual(fixture.transport.requests.filter { $0.method == "POST" }.count, 1)
    }

    func testCoordinatorReturnsLocalEvidenceOnlyAfterExactDownloadAndWalletVerification() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        let verifier = GenerationLocalVerifierFixture()
        fixture.transport.responses = [
            .success(.init(statusCode: 201, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes))
        ]
        let result = try await PasskeyBackupGenerationCoordinator(
            storage: fixture.store, journal: journal, verifier: verifier
        ).verifyPreparedGeneration(
            operationID: coordinatorOperationID, authenticatedScope: scope(candidate),
            expectedWallet: try expectedWallet(), candidate: candidate
        )
        XCTAssertEqual(result.fileID, candidate.fileID)
        XCTAssertEqual(result.sha256, candidate.sha256)
        XCTAssertEqual(result.publicIdentitySha256, String(repeating: "b", count: 64))
        XCTAssertEqual(verifier.calls, 1)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["POST", "GET", "GET"])
        XCTAssertEqual(String(reflecting: result), "PasskeyBackupLocallyVerifiedGeneration(<redacted>)")
        XCTAssertFalse(PasskeyBackupReleaseConfig.isPasskeyBackupEnabled)
    }

    func testCoordinatorRejectsGoogleAccountChangedDuringLocalVerification() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        let changed = try authorization(subject: "other-subject")
        let verifier = GenerationLocalVerifierFixture()
        verifier.afterVerify = { await MainActor.run { fixture.oauth.current = changed } }
        fixture.transport.responses = [
            .success(.init(statusCode: 201, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes))
        ]
        do {
            _ = try await PasskeyBackupGenerationCoordinator(
                storage: fixture.store, journal: journal, verifier: verifier
            ).verifyPreparedGeneration(
                operationID: coordinatorOperationID, authenticatedScope: scope(candidate),
                expectedWallet: expectedWallet(), candidate: candidate
            )
            XCTFail("A switched Google account was accepted")
        } catch {
            XCTAssertEqual(error as? GoogleDrivePasskeyBackupError, .accountChanged)
        }
        XCTAssertEqual(verifier.calls, 1)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["POST", "GET", "GET"])
        XCTAssertTrue(try XCTUnwrap(journal.read(
            operationID: coordinatorOperationID, expectedScope: scope(candidate)
        )).createAttempted)
    }

    func testCoordinatorRejectsJournalRemovedDuringLocalVerification() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        let verifier = GenerationLocalVerifierFixture()
        verifier.afterVerify = { try FileManager.default.removeItem(at: parent) }
        fixture.transport.responses = [
            .success(.init(statusCode: 201, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes))
        ]
        do {
            _ = try await PasskeyBackupGenerationCoordinator(
                storage: fixture.store, journal: journal, verifier: verifier
            ).verifyPreparedGeneration(
                operationID: coordinatorOperationID, authenticatedScope: scope(candidate),
                expectedWallet: expectedWallet(), candidate: candidate
            )
            XCTFail("A removed journal was accepted")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupGenerationJournalError, .unavailable)
        }
        XCTAssertEqual(verifier.calls, 1)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["POST", "GET", "GET"])
    }

    func testCoordinatorReconcilesUnknownUploadAnd404AfterRestartWithoutSecondPost() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        let verifier = GenerationLocalVerifierFixture()
        let initial = PasskeyBackupGenerationCoordinator(storage: fixture.store, journal: journal, verifier: verifier)
        fixture.transport.responses = [
            .failure(URLError(.networkConnectionLost)), .success(.init(statusCode: 404))
        ]
        do {
            _ = try await initial.verifyPreparedGeneration(
                operationID: coordinatorOperationID, authenticatedScope: scope(candidate),
                expectedWallet: expectedWallet(), candidate: candidate
            )
            XCTFail("An unknown upload followed by 404 was accepted")
        } catch {
            XCTAssertEqual(error as? PasskeyBackupGenerationCoordinatorError, .generationUnavailable)
        }
        XCTAssertEqual(verifier.calls, 0)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["POST", "GET"])
        XCTAssertTrue(try XCTUnwrap(journal.read(
            operationID: coordinatorOperationID, expectedScope: scope(candidate)
        )).createAttempted)

        let restarted = try PasskeyBackupGenerationJournal(parentDirectoryURL: parent)
        fixture.transport.responses = [
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: candidate.bytes))
        ]
        _ = try await PasskeyBackupGenerationCoordinator(
            storage: fixture.store, journal: restarted, verifier: verifier
        ).verifyPreparedGeneration(
            operationID: coordinatorOperationID, authenticatedScope: scope(candidate),
            expectedWallet: expectedWallet()
        )
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["POST", "GET", "GET", "GET"])
        XCTAssertEqual(verifier.calls, 1)
    }

    func testCoordinatorRejectsTamperedMediaAndNeverCallsWalletVerifier() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        let verifier = GenerationLocalVerifierFixture()
        var tampered = candidate.bytes
        tampered[tampered.count - 1] ^= 1
        fixture.transport.responses = [
            .success(.init(statusCode: 201, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: try metadata(candidate))),
            .success(.init(statusCode: 200, body: tampered))
        ]
        await assertFailure {
            _ = try await PasskeyBackupGenerationCoordinator(
                storage: fixture.store, journal: journal, verifier: verifier
            ).verifyPreparedGeneration(
                operationID: self.coordinatorOperationID, authenticatedScope: self.scope(candidate),
                expectedWallet: self.expectedWallet(), candidate: candidate
            )
        }
        XCTAssertEqual(verifier.calls, 0)
        XCTAssertEqual(fixture.transport.requests.map(\.method), ["POST", "GET", "GET"])
    }

    func testCoordinatorRejectsWrongOwnerScopeAndGoogleAccountBeforeUpload() async throws {
        let fixture = try fixture()
        let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
        let (journal, parent) = try coordinatorJournal()
        defer { try? FileManager.default.removeItem(at: parent) }
        let verifier = GenerationLocalVerifierFixture()
        let wrongScope = PasskeyBackupGenerationJournalScope(
            ownerSubject: "owner:" + String(repeating: "A", count: 43),
            backupNamespace: candidate.context.backupNamespace,
            storageAccountBinding: candidate.context.storageAccountBinding
        )
        await assertFailure {
            _ = try await PasskeyBackupGenerationCoordinator(
                storage: fixture.store, journal: journal, verifier: verifier
            ).verifyPreparedGeneration(
                operationID: self.coordinatorOperationID, authenticatedScope: wrongScope,
                expectedWallet: self.expectedWallet(), candidate: candidate
            )
        }
        XCTAssertNil(try journal.read(operationID: coordinatorOperationID, expectedScope: scope(candidate)))
        let otherAccount = try GoogleDriveBackupAccount(subject: "other-subject", email: "other@example.com")
        let otherStore = try GoogleDrivePasskeyGenerationStorage(
            account: otherAccount,
            tokenProvider: GoogleDrivePasskeyBackupTokenProvider(account: otherAccount, session: fixture.oauth),
            transport: fixture.transport
        )
        await assertFailure {
            _ = try await PasskeyBackupGenerationCoordinator(
                storage: otherStore, journal: journal, verifier: verifier
            ).verifyPreparedGeneration(
                operationID: self.coordinatorOperationID, authenticatedScope: self.scope(candidate),
                expectedWallet: self.expectedWallet(), candidate: candidate
            )
        }
        XCTAssertNil(try journal.read(operationID: coordinatorOperationID, expectedScope: scope(candidate)))
        fixture.oauth.current = try authorization(subject: "other-subject")
        await assertFailure {
            _ = try await PasskeyBackupGenerationCoordinator(
                storage: fixture.store, journal: journal, verifier: verifier
            ).verifyPreparedGeneration(
                operationID: self.coordinatorOperationID, authenticatedScope: self.scope(candidate),
                expectedWallet: self.expectedWallet(), candidate: candidate
            )
        }
        XCTAssertTrue(fixture.transport.requests.isEmpty)
        XCTAssertEqual(verifier.calls, 0)
    }

    func testCoordinatorRejectsFailedLocalDecryptSigningOrExportAndRetainsAttempt() async throws {
        for failedCheck in 0 ..< 3 {
            let fixture = try fixture()
            let candidate = try fixture.store.prepareCandidate(fileID: fileID, generation: generation())
            let (journal, parent) = try coordinatorJournal()
            defer { try? FileManager.default.removeItem(at: parent) }
            let verifier = GenerationLocalVerifierFixture()
            verifier.failedCheck = failedCheck
            fixture.transport.responses = [
                .success(.init(statusCode: 201, body: try metadata(candidate))),
                .success(.init(statusCode: 200, body: try metadata(candidate))),
                .success(.init(statusCode: 200, body: candidate.bytes))
            ]
            do {
                _ = try await PasskeyBackupGenerationCoordinator(
                    storage: fixture.store, journal: journal, verifier: verifier
                ).verifyPreparedGeneration(
                    operationID: coordinatorOperationID, authenticatedScope: scope(candidate),
                    expectedWallet: expectedWallet(), candidate: candidate
                )
                XCTFail("Failed local wallet check was accepted")
            } catch {
                XCTAssertEqual(error as? PasskeyBackupGenerationCoordinatorError, .localVerificationFailed)
            }
            XCTAssertTrue(try XCTUnwrap(journal.read(
                operationID: coordinatorOperationID, expectedScope: scope(candidate)
            )).createAttempted)
            XCTAssertEqual(verifier.calls, 1)
        }
    }

    private var coordinatorOperationID: String { String(repeating: "A", count: 43) }

    private func scope(
        _ candidate: GoogleDrivePasskeyGenerationStorage.Candidate
    ) -> PasskeyBackupGenerationJournalScope {
        .init(
            ownerSubject: candidate.context.ownerSubject,
            backupNamespace: candidate.context.backupNamespace,
            storageAccountBinding: candidate.context.storageAccountBinding
        )
    }

    private func expectedWallet() throws -> PasskeyBackupExpectedWalletIdentity {
        try .init(storageKey: "wallet-1234", walletId: "wallet-001", publicIdentitySha256: String(repeating: "b", count: 64))
    }

    @available(iOS 18.0, *)
    private func verifiedReadbackPRF() async throws -> PasskeyBackupVerifiedLocalPRF {
        let credential = Data(repeating: 0x22, count: 32)
        let pending = try PendingPasskeyBackupAssertion(challenge: PasskeyBackupAssertionChallenge(
            assertionId: "readback-assertion", challenge: Data(repeating: 1, count: 32),
            storageKey: "wallet-1234", credentialId: "IiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI"
        ))
        let result = try PasskeyBackupPRFCeremonyResult.assertion(
            context: PasskeyBackupPRFContext.assertion(
                pending, prfSalt: Data(repeating: 0x33, count: 32), credentialID: credential
            ),
            credentialID: credential, clientDataJSON: Data("public-client-data".utf8),
            authenticatorData: Data([1]), signature: Data([2]),
            userHandle: Data(repeating: 2, count: 32),
            prf: .init(first: SymmetricKey(data: Data(repeating: 0x66, count: 32)), second: nil)
        )
        let gate = try PasskeyBackupPRFRestoreGate(assertion: result)
        try await gate.verifyAssertion(using: ReadbackPRFVerifierFixture())
        return try gate.takeVerifiedOutput()
    }

    private func coordinatorJournal() throws -> (PasskeyBackupGenerationJournal, URL) {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        return try (PasskeyBackupGenerationJournal(parentDirectoryURL: parent), parent)
    }

    private func fixture() throws -> GenerationFixture {
        let account = try GoogleDriveBackupAccount(subject: subject, email: "alice@example.com")
        let oauth = GenerationOAuthFixture(current: try authorization())
        let provider = GoogleDrivePasskeyBackupTokenProvider(account: account, session: oauth)
        let transport = GenerationTransportFixture()
        return try GenerationFixture(oauth: oauth, transport: transport, store: GoogleDrivePasskeyGenerationStorage(
            account: account, tokenProvider: provider, transport: transport
        ))
    }

    private func submit(
        _ candidate: GoogleDrivePasskeyGenerationStorage.Candidate,
        fixture: GenerationFixture
    ) async throws -> GoogleDrivePasskeyGenerationStorage.CreateOutcome {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: parent) }
        let journal = try PasskeyBackupGenerationJournal(parentDirectoryURL: parent)
        return try await fixture.store.createCandidate(
            candidate, operationID: String(repeating: "A", count: 43), journal: journal,
            expectedScope: PasskeyBackupGenerationJournalScope(
                ownerSubject: candidate.context.ownerSubject,
                backupNamespace: candidate.context.backupNamespace,
                storageAccountBinding: candidate.context.storageAccountBinding
            )
        )
    }

    private func authorization(
        subject: String = "google-subject-123", email: String = "alice@example.com",
        scopes: Set<String> = [GoogleDrivePasskeyBackupCloudStorage.appDataScope],
        expiresAt: Date = Date().addingTimeInterval(3600), token: String = "fixture-token"
    ) throws -> GoogleDriveBackupAuthorization {
        try GoogleDriveBackupAuthorization(
            account: GoogleDriveBackupAccount(subject: subject, email: email),
            clientID: "fixture-client",
            scopes: scopes,
            accessToken: token,
            expiresAt: expiresAt
        )
    }

    private func generation(
        subject: String = "google-subject-123",
        epoch: Int64 = 7,
        maximumEnvelope: Bool = false
    ) throws -> PasskeyBackupGenerationV1 {
        let owner = "owner:ERERERERERERERERERERERERERERERERERERERERERE"
        let metadata = try PasskeyBackupGenerationEnvelopeMetadata(
            storageKey: "wallet-1234",
            walletId: "wallet-001",
            createdAtMillis: 1_767_225_600_000
        )
        // The shared FPBKGEN2 vector's envelope and wrapper (passkey-generation-v2.json).
        let payload = try maximumEnvelope ? AESGCMPasskeyBackupEnvelopeCryptography().encrypt(
            Data(repeating: 1, count: 256 * 1024 - 44), metadata: metadata, key: Data(repeating: 0x77, count: 32)
        ) : PasskeyBackupContract.decodeBase64URL(
            "RlBCS0FFQUQBAQwQAAAAHQABAgMEBQYHCAkKC83JBCkpwJEyw__KPV-GpFaKNXesucIWrPbymd1fQeNEWAdr4FXqC0xTJc7uYA"
        )
        let envelope = try PasskeyBackupGenerationEnvelope(metadata: metadata, encryptedPayload: payload)
        let wrapper = try PasskeyBackupCredentialKeyWrapperRecord(
            context: PasskeyBackupKeyWrapperContext(
                ownerSubject: owner, credentialId: "IiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI", keyEpoch: epoch,
                envelopeMetadata: metadata
            ),
            prfSalt: Data(repeating: 0x33, count: 32),
            hkdfSalt: Data(repeating: 0x44, count: 32),
            nonce: Data(repeating: 0x55, count: 12),
            ciphertextAndTag: PasskeyBackupContract.decodeBase64URL(
                "EdqHWPulyBeuweNuZYsKQhnz7NnzCDBV1ezQxotwGtprFplOmYFjrqcz_XMXYfVL"
            )
        )
        return try PasskeyBackupGenerationV1(context: PasskeyBackupGenerationV1.Context(
            ownerSubject: owner, backupNamespace: "backup:iIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIg",
            generationId: "mZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZk",
            parentHeadRevision: 6, parentHeadSha256: String(repeating: "a", count: 64), keyEpoch: epoch,
            storageAccountBinding: PasskeyBackupGenerationV1Format.storageAccountBinding(verifiedGoogleSubject: subject)
        ), envelope: envelope, wrappers: [wrapper])
    }

    private func authenticatedHead(
        _ candidate: GoogleDrivePasskeyGenerationStorage.Candidate
    ) throws -> PasskeyBackupAuthenticatedHead {
        // One epoch below the candidate's: no head's epoch exceeds its revision.
        let previous = try PasskeyBackupHeadDescriptor(
            headRevision: 6, parentHeadRevision: 5, parentHeadSha256: String(repeating: "b", count: 64),
            generationId: String(repeating: "E", count: 43), bundleSha256: String(repeating: "a", count: 64),
            keyEpoch: candidate.context.keyEpoch - 1, driveFileID: "previous-drive-id",
            storageAccountBinding: candidate.context.storageAccountBinding
        )
        let head = try PasskeyBackupHeadDescriptor(
            headRevision: 7, parentHeadRevision: 6, parentHeadSha256: candidate.context.parentHeadSha256,
            generationId: candidate.context.generationId, bundleSha256: candidate.sha256,
            keyEpoch: candidate.context.keyEpoch, driveFileID: candidate.fileID,
            storageAccountBinding: candidate.context.storageAccountBinding
        )
        return try PasskeyBackupAuthenticatedHead(
            ownerSubject: candidate.context.ownerSubject, backupNamespace: candidate.context.backupNamespace,
            head: head, previous: previous, expectedOwnerSubject: candidate.context.ownerSubject,
            expectedBackupNamespace: candidate.context.backupNamespace,
            expectedStorageAccountBinding: candidate.context.storageAccountBinding
        )
    }

    private func advancedHead(
        _ candidate: GoogleDrivePasskeyGenerationStorage.Candidate
    ) throws -> PasskeyBackupAuthenticatedHead {
        let previous = try XCTUnwrap(authenticatedHead(candidate).head)
        let head = try PasskeyBackupHeadDescriptor(
            headRevision: 8, parentHeadRevision: 7, parentHeadSha256: candidate.sha256,
            generationId: String(repeating: "Q", count: 43), bundleSha256: String(repeating: "f", count: 64),
            keyEpoch: candidate.context.keyEpoch, driveFileID: "newer-drive-generation",
            storageAccountBinding: candidate.context.storageAccountBinding
        )
        return try PasskeyBackupAuthenticatedHead(
            ownerSubject: candidate.context.ownerSubject, backupNamespace: candidate.context.backupNamespace,
            head: head, previous: previous, expectedOwnerSubject: candidate.context.ownerSubject,
            expectedBackupNamespace: candidate.context.backupNamespace,
            expectedStorageAccountBinding: candidate.context.storageAccountBinding
        )
    }

    private func parentHead(
        _ candidate: GoogleDrivePasskeyGenerationStorage.Candidate
    ) throws -> PasskeyBackupAuthenticatedHead {
        let previous = try PasskeyBackupHeadDescriptor(
            headRevision: 5, parentHeadRevision: 4, parentHeadSha256: String(repeating: "c", count: 64),
            generationId: String(repeating: "I", count: 43), bundleSha256: String(repeating: "b", count: 64),
            keyEpoch: candidate.context.keyEpoch - 2, driveFileID: "older-drive-id",
            storageAccountBinding: candidate.context.storageAccountBinding
        )
        let head = try PasskeyBackupHeadDescriptor(
            headRevision: 6, parentHeadRevision: 5, parentHeadSha256: previous.bundleSha256,
            generationId: String(repeating: "E", count: 43), bundleSha256: String(repeating: "a", count: 64),
            keyEpoch: candidate.context.keyEpoch - 1, driveFileID: "previous-drive-id",
            storageAccountBinding: candidate.context.storageAccountBinding
        )
        return try PasskeyBackupAuthenticatedHead(
            ownerSubject: candidate.context.ownerSubject, backupNamespace: candidate.context.backupNamespace,
            head: head, previous: previous, expectedOwnerSubject: candidate.context.ownerSubject,
            expectedBackupNamespace: candidate.context.backupNamespace,
            expectedStorageAccountBinding: candidate.context.storageAccountBinding
        )
    }

    private func ownerGenerationMetadata(
        _ candidate: GoogleDrivePasskeyGenerationStorage.Candidate
    ) throws -> PasskeyBackupGenerationMetadata {
        try PasskeyBackupGenerationMetadata(
            operationID: String(repeating: "A", count: 43), candidate: candidate,
            authenticatedHead: parentHead(candidate)
        )
    }

    private func committedOperation(
        _ candidate: GoogleDrivePasskeyGenerationStorage.Candidate
    ) throws -> Data {
        try json(["status": "committed", "descriptor": [
            "headRevision": "7", "parentHeadRevision": "6",
            "parentHeadSha256": String(repeating: "a", count: 64),
            "generationId": candidate.context.generationId,
            "bundleSha256": candidate.sha256, "keyEpoch": String(candidate.context.keyEpoch),
            "driveFileId": candidate.fileID,
            "storageAccountBinding": candidate.context.storageAccountBinding
        ]])
    }

    private func ownerGenerationClient(
        _ fixture: GenerationFixture, transport: GenerationTransportFixture,
        nowUnixSeconds: (() -> Int64)? = nil, isReleaseEnabled: Bool = PasskeyBackupReleaseConfig.isPasskeyBackupEnabled
    ) throws -> HTTPPasskeyBackupOwnerGenerationClient {
        let account = try GoogleDriveBackupAccount(subject: subject, email: "alice@example.com")
        return try HTTPPasskeyBackupOwnerGenerationClient(
            baseURL: URL(string: "https://backup.fearlesswallet.io")!, transport: transport,
            tokenProvider: GoogleDrivePasskeyBackupTokenProvider(account: account, session: fixture.oauth),
            nowUnixSeconds: nowUnixSeconds ?? { self.ownerNowUnixSeconds },
            isReleaseEnabled: isReleaseEnabled
        )
    }

    private func assertOwnerGenerationRequests(
        _ requests: [PasskeyBackupHTTPRequest], session: PasskeyBackupOwnerSession,
        grant: PasskeyBackupGenerationGrant, candidate: GoogleDrivePasskeyGenerationStorage.Candidate
    ) throws {
        XCTAssertEqual(requests.map(\.url.path), [
            "/api/passkey-backup/v1/owner/backup/grant",
            "/api/passkey-backup/v1/owner/backup/commit",
            "/api/passkey-backup/v1/owner/backup/operation",
            "/api/passkey-backup/v1/owner/backup/operation"
        ])
        let grantRequest = try XCTUnwrap(requests.first)
        let commitRequest = requests[1]
        XCTAssertEqual(grantRequest.method, "POST")
        XCTAssertEqual(grantRequest.body, commitRequest.body)
        XCTAssertEqual(grantRequest.headers["Authorization"], "Bearer \(session.token)")
        XCTAssertNil(grantRequest.headers["X-Passkey-Owner-Session"])
        XCTAssertEqual(commitRequest.headers["Authorization"], "Bearer \(grant.token)")
        XCTAssertEqual(commitRequest.headers["X-Passkey-Owner-Session"], session.token)
        let body = try XCTUnwrap(grantRequest.body)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(Set(object.keys), Set([
            "schemaVersion", "operationId", "generationId", "backupNamespace",
            "expectedHeadRevision", "expectedHeadSha256", "bundleSha256", "keyEpoch",
            "driveFileId", "storageAccountBinding"
        ]))
        XCTAssertEqual(object["expectedHeadRevision"] as? String, "6")
        XCTAssertEqual(object["expectedHeadSha256"] as? String, String(repeating: "a", count: 64))
        XCTAssertEqual(object["keyEpoch"] as? String, "7")
        XCTAssertEqual(object["storageAccountBinding"] as? String, candidate.context.storageAccountBinding)
        let text = try XCTUnwrap(String(data: body, encoding: .utf8))
        XCTAssertFalse(text.contains("fixture-token"))
        XCTAssertFalse(text.contains("prf"))
        XCTAssertFalse(requests.contains { $0.headers.values.contains("fixture-token") })
    }

    private func ownerSession(
        _ candidate: GoogleDrivePasskeyGenerationStorage.Candidate
    ) throws -> PasskeyBackupOwnerSession {
        try PasskeyBackupOwnerSession(
            token: "session." + String(repeating: "A", count: 43),
            ownerSubject: candidate.context.ownerSubject,
            backupNamespace: candidate.context.backupNamespace,
            generation: 0, platform: "ios", expiresAtUnixSeconds: ownerNowUnixSeconds + 600
        )
    }

    private func ownerHeadSource(
        _ fixture: GenerationFixture, transport: GenerationTransportFixture,
        baseURL: URL = URL(string: "https://backup.fearlesswallet.io")!,
        nowUnixSeconds: (() -> Int64)? = nil
    ) throws -> HTTPPasskeyBackupOwnerHeadSource {
        let account = try GoogleDriveBackupAccount(subject: subject, email: "alice@example.com")
        return try HTTPPasskeyBackupOwnerHeadSource(
            baseURL: baseURL, transport: transport,
            tokenProvider: GoogleDrivePasskeyBackupTokenProvider(account: account, session: fixture.oauth),
            nowUnixSeconds: nowUnixSeconds ?? { self.ownerNowUnixSeconds }
        )
    }

    private func ownerHeadBody(
        _ candidate: GoogleDrivePasskeyGenerationStorage.Candidate,
        changedFileID: String? = nil
    ) throws -> Data {
        try ownerHeadBody(authenticatedHead(candidate), changedFileID: changedFileID)
    }

    private func parentHeadBody(_ candidate: GoogleDrivePasskeyGenerationStorage.Candidate) throws -> Data {
        try ownerHeadBody(parentHead(candidate))
    }

    private func ownerHeadBody(
        _ authenticated: PasskeyBackupAuthenticatedHead, changedFileID: String? = nil
    ) throws -> Data {
        let head = try XCTUnwrap(authenticated.head)
        let previous = try XCTUnwrap(authenticated.previous)
        func object(_ descriptor: PasskeyBackupHeadDescriptor) -> [String: Any] {
            ["headRevision": String(descriptor.headRevision),
             "parentHeadRevision": String(descriptor.parentHeadRevision),
             "parentHeadSha256": descriptor.parentHeadSha256.map { $0 as Any } ?? NSNull(),
             "generationId": descriptor.generationId, "bundleSha256": descriptor.bundleSha256,
             "keyEpoch": String(descriptor.keyEpoch), "driveFileId": descriptor.driveFileID,
             "storageAccountBinding": descriptor.storageAccountBinding]
        }
        var headObject = object(head)
        if let changedFileID { headObject["driveFileId"] = changedFileID }
        return try json(["schemaVersion": 1, "ownerSubject": authenticated.ownerSubject,
                         "backupNamespace": authenticated.backupNamespace,
                         "head": headObject, "previous": object(previous)])
    }

    private func promotion(
        _ fixture: GenerationFixture, journal: PasskeyBackupGenerationJournal,
        wallet: PasskeyBackupPlaintextWalletVerifier,
        ownerTransport: GenerationTransportFixture,
        generationTransport: GenerationTransportFixture
    ) throws -> PasskeyBackupVerifiedGenerationPromotion {
        PasskeyBackupVerifiedGenerationPromotion(
            storage: fixture.store, journal: journal,
            cryptographicVerifier: PasskeyBackupCryptoVerifier(walletVerifier: wallet),
            ownerHeadSource: try ownerHeadSource(fixture, transport: ownerTransport),
            ownerGenerationClient: try ownerGenerationClient(
                fixture, transport: generationTransport, isReleaseEnabled: true
            ), nowUnixSeconds: { self.ownerNowUnixSeconds }, isReleaseEnabled: true
        )
    }

    private func metadataObject(_ candidate: GoogleDrivePasskeyGenerationStorage.Candidate) throws -> [String: Any] {
        ["id": candidate.fileID, "name": "fearless-passkey-generation-\(candidate.context.generationId).bin",
         "mimeType": "application/octet-stream", "spaces": ["appDataFolder"], "size": String(candidate.size),
         "appProperties": ["format": "FPBKGEN2", "generationId": candidate.context.generationId,
                           "bundleSha256": candidate.sha256,
                           "namespaceSha256": PasskeyBackupGenerationV1Format.sha256(Data(candidate.context.backupNamespace.utf8))]]
    }

    private func metadata(_ candidate: GoogleDrivePasskeyGenerationStorage.Candidate) throws -> Data {
        try json(metadataObject(candidate))
    }

    private func json(_ object: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) }

    private func assertFailure(_ action: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do { try await action(); XCTFail("Unexpected success", file: file, line: line) } catch {}
    }

    private func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GenerationURLProtocol.self]
        return configuration
    }

    private func transportRequest(method: String = "GET", body: Data? = nil) -> PasskeyBackupHTTPRequest {
        PasskeyBackupHTTPRequest(method: method, url: URL(string: "https://www.googleapis.com/drive/v3/files/id?alt=media")!, body: body)
    }
}

private struct GenerationFixture {
    let oauth: GenerationOAuthFixture
    let transport: GenerationTransportFixture
    let store: GoogleDrivePasskeyGenerationStorage
}

private final class GenerationLocalVerifierFixture: PasskeyLocalWalletVerifier {
    var calls = 0
    var failedCheck: Int?
    var afterVerify: (() async throws -> Void)?

    func decryptAndVerifyOriginalWallet(
        _: PasskeyBackupGenerationV1,
        expectedIdentity: PasskeyBackupExpectedWalletIdentity
    ) async throws -> PasskeyBackupLocalWalletEvidence {
        calls += 1
        try await afterVerify?()
        return PasskeyBackupLocalWalletEvidence(
            storageKey: expectedIdentity.storageKey, walletId: expectedIdentity.walletId,
            publicIdentitySha256: expectedIdentity.publicIdentitySha256,
            decryptionVerified: failedCheck != 0,
            originalKeySigningVerified: failedCheck != 1,
            originalKeyExportVerified: failedCheck != 2
        )
    }
}

@available(iOS 18.0, *)
@MainActor
private final class ReadbackPRFVerifierFixture: PasskeyBackupPRFVerifier {
    func verify(_ request: PasskeyBackupPRFVerificationRequest) async throws -> PasskeyBackupPRFVerificationReceipt {
        PasskeyBackupPRFVerificationReceipt(
            requestBindingSHA256: request.bindingSHA256, credentialID: request.credentialID
        )
    }
}

private final class ReadbackWalletVerifierFixture: PasskeyBackupPlaintextWalletVerifier {
    var calls = 0
    var originalKeySigningVerified = true
    var afterVerify: (() async throws -> Void)?

    func verifyOriginalWallet(
        _ plaintextBackup: Data, expectedIdentity: PasskeyBackupExpectedWalletIdentity
    ) async throws -> PasskeyBackupLocalWalletEvidence {
        calls += 1
        guard plaintextBackup == Data("cross-platform-passkey-backup".utf8) else {
            throw PasskeyBackupGenerationCoordinatorError.localVerificationFailed
        }
        try await afterVerify?()
        return PasskeyBackupLocalWalletEvidence(
            storageKey: expectedIdentity.storageKey, walletId: expectedIdentity.walletId,
            publicIdentitySha256: expectedIdentity.publicIdentitySha256,
            decryptionVerified: true, originalKeySigningVerified: originalKeySigningVerified,
            originalKeyExportVerified: true
        )
    }
}

@MainActor
private final class GenerationOAuthFixture: GoogleDriveBackupOAuthSession {
    let clientID = "fixture-client"
    var current: GoogleDriveBackupAuthorization
    var refreshes = 0
    var afterRefresh: (() -> Void)?
    init(current: GoogleDriveBackupAuthorization) { self.current = current }
    func currentAuthorization() throws -> GoogleDriveBackupAuthorization? { current }
    func requestConsent(presenting _: UIViewController) async throws -> GoogleDriveBackupAuthorization { current }
    func refreshAuthorization() async throws -> GoogleDriveBackupAuthorization {
        refreshes += 1
        afterRefresh?()
        return current
    }
}

private final class GenerationTransportFixture: PasskeyBackupHTTPTransport {
    var requests: [PasskeyBackupHTTPRequest] = []
    var responses: [Result<PasskeyBackupHTTPResponse, Error>] = []
    var afterRequest: ((PasskeyBackupHTTPRequest) -> Void)?
    func execute(_ request: PasskeyBackupHTTPRequest) async throws -> PasskeyBackupHTTPResponse {
        requests.append(request)
        afterRequest?(request)
        guard !responses.isEmpty else { throw URLError(.badServerResponse) }
        return try responses.removeFirst().get()
    }
}

private final class GenerationURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: ((GenerationURLProtocol, URLRequest) -> Void)?
    static func install(_ handler: @escaping (GenerationURLProtocol, URLRequest) -> Void) {
        lock.lock(); self.handler = handler; lock.unlock()
    }

    static func reset() { lock.lock(); handler = nil; lock.unlock() }
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock(); let handler = Self.handler; Self.lock.unlock()
        handler?(self, request)
    }

    override func stopLoading() {}
    func respond(request: URLRequest, headers: [String: String] = [:], chunks: [Data]) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: headers
        )!, cacheStoragePolicy: .notAllowed)
        chunks.forEach { client?.urlProtocol(self, didLoad: $0) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class GenerationChallengeSender: NSObject, URLAuthenticationChallengeSender {
    func use(_: URLCredential, for _: URLAuthenticationChallenge) {}
    func continueWithoutCredential(for _: URLAuthenticationChallenge) {}
    func cancel(_: URLAuthenticationChallenge) {}
}
