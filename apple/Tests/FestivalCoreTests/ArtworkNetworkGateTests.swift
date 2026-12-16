import Foundation
import os
import Testing
@testable import FestivalCore

@Test func artworkNetworkGateEnforcesExactPolicyFormulas() {
    let gate = ArtworkNetworkGate.open()
    gate.update(
        pathKnown: true, pathSatisfied: true, constrained: false,
        expensive: false, lowPower: false, sceneActive: true
    )
    #expect(gate.allowsOnDemand)
    #expect(gate.allowsBackdrop)
    #expect(gate.allowsBulk)

    gate.update(
        pathKnown: true, pathSatisfied: true, constrained: false,
        expensive: true, lowPower: false, sceneActive: true
    )
    #expect(gate.allowsOnDemand)
    #expect(gate.allowsBackdrop)
    #expect(!gate.allowsBulk)

    gate.update(
        pathKnown: true, pathSatisfied: true, constrained: true,
        expensive: false, lowPower: false, sceneActive: true
    )
    #expect(gate.allowsOnDemand, "Wi-Fi Low Data permits visible tiles")
    #expect(!gate.allowsBackdrop)
    #expect(!gate.allowsBulk)
}

@Test func artworkNetworkGateWaitsForColdPathThenAdvancesGeneration() async {
    let gate = ArtworkNetworkGate()
    let initial = gate.generation
    let waiter = Task { await gate.waitForInitialPath(timeout: .milliseconds(100)) }
    try? await Task.sleep(for: .milliseconds(10))
    gate.update(
        pathKnown: true, pathSatisfied: true, constrained: false,
        expensive: false, lowPower: false, sceneActive: true
    )
    #expect(await waiter.value)
    #expect(gate.generation > initial)
}

@Test func artworkNetworkGateFailsClosedPromptlyWhenInitialPathNeverArrives() async {
    let gate = ArtworkNetworkGate()
    let clock = ContinuousClock()
    let start = clock.now
    let allowed = await gate.waitForInitialPath(timeout: .milliseconds(50))
    let elapsed = start.duration(to: clock.now)
    #expect(!allowed)
    #expect(elapsed < .seconds(1), "Timeout must cancel the stream waiter without hanging")
}

@Test func artworkNetworkGateHonorsIndependentCellularPreference() throws {
    let defaults = try #require(
        UserDefaults(suiteName: "fst-network-gate-\(UUID().uuidString)")
    )
    defaults.set(false, forKey: "fst.settings.syncOnCellular")
    defaults.set(false, forKey: "fst.settings.syncEnabled")
    defaults.set(true, forKey: "fst.settings.imageArtOnCellular")
    let gate = ArtworkNetworkGate.open()
    gate.update(
        pathKnown: true, pathSatisfied: true, constrained: false,
        expensive: true, lowPower: false, sceneActive: true
    )
    gate.syncDefaults(defaults)
    #expect(gate.allowsOnDemand, "Cellular preference applies even while Sync is off")
    #expect(gate.allowsBackdrop)
    #expect(!gate.allowsBulk, "Sync OFF keeps coordinator idle independently")
}

@Test func artworkNetworkGateParsesArgumentDomainStringsAndScopesRequestFlags() throws {
    let defaults = try #require(
        UserDefaults(suiteName: "fst-network-launch-args-\(UUID().uuidString)")
    )
    defaults.set("NO", forKey: ArtworkSettingsKey.syncOnCellular.rawValue)
    defaults.set("YES", forKey: ArtworkSettingsKey.imageArtOnCellular.rawValue)
    let gate = ArtworkNetworkGate.open()
    gate.syncDefaults(defaults)
    gate.update(
        pathKnown: true, pathSatisfied: true, constrained: false,
        expensive: true, lowPower: false, sceneActive: true
    )
    #expect(gate.snapshot.imageArtOnCellular)
    #expect(!gate.snapshot.syncOnCellular)
    #expect(gate.allowsExpensive(for: .onDemand))
    #expect(gate.allowsExpensive(for: .backdrop))
    #expect(!gate.allowsExpensive(for: .bulk))
    #expect(!gate.allowsConstrained(for: .onDemand))
    #expect(!gate.allowsConstrained(for: .backdrop))
}

@Test func artworkRecoveryGenerationIgnoresScenePolicyChangesAndDebounces() {
    let gate = ArtworkNetworkGate.open()
    let recovery = gate.recoveryGeneration
    gate.update(
        pathKnown: true, pathSatisfied: true, constrained: false,
        expensive: false, lowPower: false, sceneActive: false
    )
    #expect(gate.recoveryGeneration == recovery)
    let now = Date(timeIntervalSince1970: 10_000)
    gate.notifyConnectivityRecovered(now: now)
    gate.notifyConnectivityRecovered(now: now.addingTimeInterval(1))
    #expect(gate.recoveryGeneration == recovery + 1)
    gate.notifyLocalCacheUpdated()
    gate.notifyLocalCacheUpdated()
    #expect(gate.recoveryGeneration == recovery + 1)
    gate.flushLocalCacheUpdates()
    #expect(gate.recoveryGeneration == recovery + 2)
}

@Test func offMainUpdatePathWakesInitialPathWaiterWithoutPostingNotification() async {
    let gate = ArtworkNetworkGate()
    let notifications = OSAllocatedUnfairLock(initialState: 0)
    let observer = NotificationCenter.default.addObserver(
        forName: ArtworkNetworkGate.generationNotification,
        object: gate, queue: nil
    ) { _ in
        notifications.withLock { $0 += 1 }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    let waiter = Task {
        await gate.waitForInitialPath(timeout: .seconds(1))
    }
    try? await Task.sleep(for: .milliseconds(10))

    await Task.detached {
        gate.updatePath(
            known: true, satisfied: true, constrained: false,
            expensive: false, lowPower: false, notify: false
        )
    }.value

    #expect(await waiter.value)
    #expect(notifications.withLock { $0 } == 0)
}

@MainActor
@Test func postGenerationChangePostsWithoutPolicyChange() {
    let gate = ArtworkNetworkGate()
    let notifications = OSAllocatedUnfairLock(initialState: 0)
    let observer = NotificationCenter.default.addObserver(
        forName: ArtworkNetworkGate.generationNotification,
        object: gate, queue: nil
    ) { _ in
        notifications.withLock { $0 += 1 }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    let generation = gate.generation

    gate.postGenerationChange()

    #expect(gate.generation == generation)
    #expect(notifications.withLock { $0 } == 1)
}
