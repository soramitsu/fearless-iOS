import Foundation
import CoreData
import SoraKeystore
import IrohaCrypto
import RobinHood
import SoraFoundation
import UIKit

extension RootInteractor {
    convenience init(
        chainRegistryProvider: @escaping () -> ChainRegistryProtocol,
        storagePreflightProvider: @escaping RootStoragePreflightProvider,
        settings: RootSelectedWalletSettingsProtocol,
        applicationConfig: ApplicationConfigProtocol,
        eventCenter: EventCenterProtocol,
        migrationSteps: [RootSetupMigrationStep],
        logger: LoggerProtocol? = nil,
        onboardingService: OnboardingServiceProtocol,
        onboardingConfigResolver: OnboardingConfigVersionResolver,
        protectedDataAvailabilityMonitor:
        RootProtectedDataAvailabilityMonitoring =
            RootUIApplicationProtectedDataAvailabilityMonitor(),
        pincodeAvailabilityProvider: @escaping RootPincodeAvailabilityProvider = {
            false
        },
        pincodeRemoval: @escaping RootPincodeRemoval = {},
        startupRouteValidationStore: RootStartupRouteValidationStore = .init(),
        migrationDeadline: TimeInterval = 60,
        setupDeadline: TimeInterval = 15,
        setupDeadlineScheduler: RootSetupDeadlineScheduler? = nil,
        monotonicTimeProvider: @escaping RootMonotonicTimeProvider = {
            ProcessInfo.processInfo.systemUptime
        }
    ) {
        self.init(
            chainRegistryProvider: chainRegistryProvider,
            storagePreflightProvider: storagePreflightProvider,
            settingsProvider: { settings },
            applicationConfig: applicationConfig,
            eventCenter: eventCenter,
            migrationSteps: migrationSteps,
            logger: logger,
            onboardingService: onboardingService,
            onboardingConfigResolver: onboardingConfigResolver,
            protectedDataAvailabilityMonitor: protectedDataAvailabilityMonitor,
            pincodeAvailabilityProvider: pincodeAvailabilityProvider,
            pincodeRemoval: pincodeRemoval,
            startupRouteValidationStore: startupRouteValidationStore,
            migrationDeadline: migrationDeadline,
            setupDeadline: setupDeadline,
            setupDeadlineScheduler: setupDeadlineScheduler,
            monotonicTimeProvider: monotonicTimeProvider
        )
    }

    convenience init(
        chainRegistry: ChainRegistryProtocol,
        storagePreflightProvider: @escaping RootStoragePreflightProvider,
        settings: RootSelectedWalletSettingsProtocol,
        applicationConfig: ApplicationConfigProtocol,
        eventCenter: EventCenterProtocol,
        migrationSteps: [RootSetupMigrationStep],
        logger: LoggerProtocol? = nil,
        onboardingService: OnboardingServiceProtocol,
        onboardingConfigResolver: OnboardingConfigVersionResolver,
        protectedDataAvailabilityMonitor:
        RootProtectedDataAvailabilityMonitoring =
            RootUIApplicationProtectedDataAvailabilityMonitor(),
        pincodeAvailabilityProvider: @escaping RootPincodeAvailabilityProvider = {
            false
        },
        pincodeRemoval: @escaping RootPincodeRemoval = {},
        startupRouteValidationStore: RootStartupRouteValidationStore = .init(),
        migrationDeadline: TimeInterval = 60,
        setupDeadline: TimeInterval = 15,
        setupDeadlineScheduler: RootSetupDeadlineScheduler? = nil,
        monotonicTimeProvider: @escaping RootMonotonicTimeProvider = {
            ProcessInfo.processInfo.systemUptime
        }
    ) {
        self.init(
            chainRegistryProvider: { chainRegistry },
            storagePreflightProvider: storagePreflightProvider,
            settings: settings,
            applicationConfig: applicationConfig,
            eventCenter: eventCenter,
            migrationSteps: migrationSteps,
            logger: logger,
            onboardingService: onboardingService,
            onboardingConfigResolver: onboardingConfigResolver,
            protectedDataAvailabilityMonitor: protectedDataAvailabilityMonitor,
            pincodeAvailabilityProvider: pincodeAvailabilityProvider,
            pincodeRemoval: pincodeRemoval,
            startupRouteValidationStore: startupRouteValidationStore,
            migrationDeadline: migrationDeadline,
            setupDeadline: setupDeadline,
            setupDeadlineScheduler: setupDeadlineScheduler,
            monotonicTimeProvider: monotonicTimeProvider
        )
    }
}
