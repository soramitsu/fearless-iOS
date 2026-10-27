import Foundation

struct EraCountdown {
    let activeEra: EraIndex
    let currentEra: EraIndex
    let eraLength: SessionIndex
    let sessionLength: SessionIndex
    let activeEraStartSessionIndex: SessionIndex
    let currentSessionIndex: SessionIndex
    let currentSlot: Slot
    let genesisSlot: Slot
    let blockCreationTime: Moment
    let createdAtDate: Date

    var blockTimeInSeconds: TimeInterval {
        TimeInterval(blockCreationTime).seconds
    }

    func timeIntervalTillStart(targetEra: EraIndex) -> TimeInterval {
        guard targetEra > activeEra else { return 0 }

        let numberOfSlotsPerSession = UInt64(sessionLength)
        let currentSessionIndexInt = UInt64(currentSessionIndex)

        let (sessionStartSlot, sessionOverflow) = (currentSessionIndexInt * numberOfSlotsPerSession)
            .addingReportingOverflow(genesisSlot)
        guard !sessionOverflow,
              currentSessionIndex >= activeEraStartSessionIndex,
              currentSlot >= sessionStartSlot else { return 0 }
        let sessionProgress = currentSlot - sessionStartSlot
        let previousSessions = currentSessionIndexInt - UInt64(activeEraStartSessionIndex)
        let (eraProgress, eraOverflow) = (previousSessions * numberOfSlotsPerSession)
            .addingReportingOverflow(sessionProgress)
        guard !eraOverflow else { return 0 }

        let eraRemained = TimeInterval(UInt64(eraLength) * numberOfSlotsPerSession) - TimeInterval(eraProgress)
        let eraRemainedTimeInterval = eraRemained * blockTimeInSeconds

        let datesTimeinterval = Date().timeIntervalSince(createdAtDate)
        let activeEraRemainedTime = eraRemainedTimeInterval - datesTimeinterval

        let distanceBetweenEras = TimeInterval(targetEra - (activeEra + 1))
        let targetEraDuration = distanceBetweenEras * TimeInterval(eraLength) * TimeInterval(numberOfSlotsPerSession) * blockTimeInSeconds
        return max(0.0, targetEraDuration + activeEraRemainedTime)
    }

    func timeIntervalTillNextActiveEraStart() -> TimeInterval {
        guard activeEra < EraIndex.max else { return 0 }
        return timeIntervalTillStart(targetEra: activeEra + 1)
    }

    func timeIntervalTillSet(targetEra: EraIndex) -> TimeInterval {
        let sessionDuration = TimeInterval(sessionLength) * blockTimeInSeconds
        let tillEraStart = timeIntervalTillStart(targetEra: targetEra)

        return max(tillEraStart - sessionDuration, 0.0)
    }

    func timeIntervalTillNextCurrentEraSet() -> TimeInterval {
        guard currentEra < EraIndex.max else { return 0 }
        return timeIntervalTillSet(targetEra: currentEra + 1)
    }
}
