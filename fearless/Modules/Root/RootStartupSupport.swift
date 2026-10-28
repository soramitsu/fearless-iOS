import Foundation
import CoreData
import SoraKeystore
import IrohaCrypto
import RobinHood
import SoraFoundation
import UIKit

enum RootStoragePreflightError: LocalizedError {
    case contextUnavailable
    case persistentStoreCoordinatorUnavailable
    case entityNameUnavailable
    case managedObjectClassNameUnavailable(entityName: String)
    case managedObjectClassUnavailable(entityName: String, className: String)
    case invocationCapacityExhausted
    case unexpectedManagedObjectClassIdentity(
        entityName: String,
        expectedClassName: String,
        actualClassName: String
    )

    var errorDescription: String? {
        switch self {
        case .contextUnavailable:
            return "Substrate storage opened without a managed object context"
        case .persistentStoreCoordinatorUnavailable:
            return "Substrate storage opened without a persistent store coordinator"
        case .entityNameUnavailable:
            return "Substrate storage contains an unnamed entity"
        case let .managedObjectClassNameUnavailable(entityName):
            return "Substrate storage entity \(entityName) has no managed object class"
        case let .managedObjectClassUnavailable(entityName, className):
            return "Substrate storage entity \(entityName) cannot resolve class \(className)"
        case .invocationCapacityExhausted:
            return "Substrate storage preflight is still blocked; retry after the current checks finish"
        case let .unexpectedManagedObjectClassIdentity(
            entityName,
            expectedClassName,
            actualClassName
        ):
            return "Substrate storage entity \(entityName) resolves as \(actualClassName), expected \(expectedClassName)"
        }
    }
}

enum RootSelectedWalletOpeningError: LocalizedError {
    case walletStoreUnavailable
    case unsupportedWalletRequiresCompatibility
    case inconsistentStoreState

    var errorDescription: String? {
        switch self {
        case .walletStoreUnavailable:
            return "The stored wallet records could not be opened safely"
        case .unsupportedWalletRequiresCompatibility:
            return "The stored wallet requires a compatibility mapping"
        case .inconsistentStoreState:
            return "The selected wallet result did not match the validated store state"
        }
    }
}

struct RootSetupMigrationStep {
    let phase: RootSetupPhase
    let migrator: Migrating
}

protocol RootProtectedDataAvailabilityObservation: AnyObject {
    func invalidate()
}

protocol RootProtectedDataAvailabilityMonitoring: AnyObject {
    var isProtectedDataAvailable: Bool { get }

    func observeDidBecomeAvailable(
        _ action: @escaping () -> Void
    ) -> RootProtectedDataAvailabilityObservation
}

final class RootUIApplicationProtectedDataAvailabilityMonitor:
    RootProtectedDataAvailabilityMonitoring {
    private let application: UIApplication
    private let notificationCenter: NotificationCenter

    init(
        application: UIApplication = .shared,
        notificationCenter: NotificationCenter = .default
    ) {
        self.application = application
        self.notificationCenter = notificationCenter
    }

    var isProtectedDataAvailable: Bool {
        application.isProtectedDataAvailable
    }

    func observeDidBecomeAvailable(
        _ action: @escaping () -> Void
    ) -> RootProtectedDataAvailabilityObservation {
        RootNotificationProtectedDataAvailabilityObservation(
            notificationCenter: notificationCenter,
            action: action
        )
    }
}

private final class RootNotificationProtectedDataAvailabilityObservation:
    RootProtectedDataAvailabilityObservation {
    private let lock = NSLock()
    private let notificationCenter: NotificationCenter
    private var observer: NSObjectProtocol?

    init(
        notificationCenter: NotificationCenter,
        action: @escaping () -> Void
    ) {
        self.notificationCenter = notificationCenter
        observer = notificationCenter.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil,
            queue: nil
        ) { _ in
            action()
        }
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        lock.lock()
        let observer = observer
        self.observer = nil
        lock.unlock()

        if let observer {
            notificationCenter.removeObserver(observer)
        }
    }
}

protocol RootStoragePreflighting: AnyObject {
    func preflight(
        completion: @escaping (Result<Void, Error>) -> Void
    )
}

typealias RootStoragePreflightProvider = () -> RootStoragePreflighting
typealias RootSetupDeadlineScheduler = (
    TimeInterval,
    @escaping () -> Void
) -> Void
typealias RootMonotonicTimeProvider = () -> TimeInterval

private final class RootStoragePreflightInvocation {
    private let lock = NSLock()
    private let finishAction: () -> Void
    private var hasReturned = false
    private var hasDeliveredCompletion = false
    private var isFinished = false

    init(finishAction: @escaping () -> Void) {
        self.finishAction = finishAction
    }

    deinit {
        finish(returned: false, deliveredCompletion: false, force: true)
    }

    func markReturned() {
        finish(returned: true, deliveredCompletion: false, force: false)
    }

    func markCompletionDelivered() {
        finish(returned: false, deliveredCompletion: true, force: false)
    }

    func markSkipped() {
        finish(returned: false, deliveredCompletion: false, force: true)
    }

    private func finish(
        returned: Bool,
        deliveredCompletion: Bool,
        force: Bool
    ) {
        lock.lock()

        hasReturned = hasReturned || returned
        hasDeliveredCompletion =
            hasDeliveredCompletion || deliveredCompletion

        let shouldFinish =
            !isFinished &&
            (force || (hasReturned && hasDeliveredCompletion))

        if shouldFinish {
            isFinished = true
        }

        lock.unlock()

        if shouldFinish {
            finishAction()
        }
    }
}

private final class RootStoragePreflightInvocationLimiter {
    private let lock = NSLock()
    private let maximumInvocationCount: Int
    private var activeInvocationCount = 0

    init(maximumInvocationCount: Int) {
        self.maximumInvocationCount = maximumInvocationCount
    }

    func acquire() -> RootStoragePreflightInvocation? {
        lock.lock()
        defer { lock.unlock() }

        guard activeInvocationCount < maximumInvocationCount else {
            return nil
        }

        activeInvocationCount += 1

        return RootStoragePreflightInvocation { [weak self] in
            self?.release()
        }
    }

    private func release() {
        lock.lock()
        activeInvocationCount = max(0, activeInvocationCount - 1)
        lock.unlock()
    }
}

final class RootCoreDataStoragePreflight: RootStoragePreflighting {
    private let databaseService: CoreDataServiceProtocol

    init(databaseService: CoreDataServiceProtocol) {
        self.databaseService = databaseService
    }

    func preflight(
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        databaseService.performAsync { [self] context, error in
            completion(
                Result {
                    try validate(context: context, serviceError: error)
                }
            )
        }
    }

    private func validate(
        context: NSManagedObjectContext?,
        serviceError: Error?
    ) throws {
        if let serviceError {
            throw serviceError
        }

        guard let context else {
            throw RootStoragePreflightError.contextUnavailable
        }

        guard let persistentStoreCoordinator = context.persistentStoreCoordinator else {
            throw RootStoragePreflightError.persistentStoreCoordinatorUnavailable
        }

        let entities = persistentStoreCoordinator.managedObjectModel.entities.sorted {
            ($0.name ?? "") < ($1.name ?? "")
        }

        for entity in entities {
            try validate(entity: entity, in: context)
        }
    }

    private func validate(
        entity: NSEntityDescription,
        in context: NSManagedObjectContext
    ) throws {
        guard let entityName = entity.name else {
            throw RootStoragePreflightError.entityNameUnavailable
        }

        guard let expectedClassName = entity.managedObjectClassName else {
            throw RootStoragePreflightError.managedObjectClassNameUnavailable(
                entityName: entityName
            )
        }

        guard let expectedClass = ManagedObjectRuntimeClassRegistry.resolve(
            className: expectedClassName
        ) else {
            throw RootStoragePreflightError.managedObjectClassUnavailable(
                entityName: entityName,
                className: expectedClassName
            )
        }

        let resolvedClassName = NSStringFromClass(expectedClass)
        guard resolvedClassName == expectedClassName else {
            throw RootStoragePreflightError.unexpectedManagedObjectClassIdentity(
                entityName: entityName,
                expectedClassName: expectedClassName,
                actualClassName: resolvedClassName
            )
        }

        guard !entity.isAbstract else {
            return
        }

        // Fetch only an object ID. Instantiating managed objects or touching their
        // attributes here can decode transformable archives and raise an Objective-C
        // exception that Swift cannot catch. Startup content mapping remains owned by
        // the repositories; this preflight is deliberately limited to store/query and
        // runtime-class availability.
        let request = NSFetchRequest<NSManagedObjectID>(entityName: entityName)
        request.resultType = .managedObjectIDResultType
        request.fetchLimit = 1
        request.includesPendingChanges = false
        request.includesSubentities = false
        _ = try context.fetch(request)
    }
}

protocol RootSelectedWalletSettingsProtocol: AnyObject {
    var storeState: SelectedWalletStoreState { get }

    func setup(
        runningCompletionIn queue: DispatchQueue?,
        completionClosure: ((Result<MetaAccountModel?, Error>) -> Void)?
    )
}

extension SelectedWalletSettings: RootSelectedWalletSettingsProtocol {}

typealias RootPincodeAvailabilityProvider = () throws -> Bool
typealias RootPincodeRemoval = () throws -> Void

enum RootStartupRouteValidation: Equatable {
    case ready(pincodeAvailable: Bool)
    case empty
    case unsupportedOnlyWithoutPincode
}

final class RootStartupRouteValidationStore {
    private let lock = NSLock()
    private var validation: RootStartupRouteValidation?

    func replace(with validation: RootStartupRouteValidation) {
        lock.lock()
        self.validation = validation
        lock.unlock()
    }

    func take() -> RootStartupRouteValidation? {
        lock.lock()
        defer { lock.unlock() }

        let validation = validation
        self.validation = nil
        return validation
    }

    func clear() {
        lock.lock()
        validation = nil
        lock.unlock()
    }
}
