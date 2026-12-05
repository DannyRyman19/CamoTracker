import Testing
import Foundation
@testable import MW4CamoTracker

/// The Lock Screen's challenges moving on: the goal per weapon, the next
/// weapon in its class, the finished card held until it's seen, and the
/// Mastery view.
@Suite("Lock Screen switching")
@MainActor
struct LockScreenSwitchTests {
    private let defaults: UserDefaults
    private let cache: URL
    private let mode = "multiplayer"

    init() {
        let name = "LockScreenSwitchTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)!
        cache = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
    }

    private func model() -> TrackerViewModel {
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let mw4 = GameRegistry.game("mw4") ?? GameRegistry.fallback
        GameRegistry.current = mw4
        return TrackerViewModel(game: mw4, dataService: DataService(game: mw4, cacheDir: cache), defaults: defaults)
    }

    /// Settings on their own defaults, following the last weapon opened.
    private func live(_ vm: TrackerViewModel, weaponId: Int, switching: LockScreenChallenges.Switching = .card,
                      goal: Int = LockScreenChallenges.camosGoal) -> LockScreenChallenges {
        let live = LockScreenChallenges(defaults: defaults)
        live.source = .lastViewed
        live.switching = switching
        live.goal = goal
        live.masteryPlace = .off
        live.viewed(weaponId: weaponId, mode: mode, game: vm.game.id)
        return live
    }

    /// Every camo on the weapon, Military by level.
    private func finishCamos(_ vm: TrackerViewModel, _ weaponId: Int) throws {
        let weapon = try #require(vm.weapon(id: weaponId))
        vm.setLevel(weapon.maxLevel, for: weapon)
        for camo in vm.camos(weaponId: weaponId, mode: mode).flatMap(vm.leafItems)
        where !vm.isCamoComplete(mode: mode, weaponId: weaponId, camo: camo) {
            if let requirement = camo.requirement {
                vm.setCamoAmount(mode: mode, weaponId: weaponId, camo: camo, amount: requirement.amount)
            } else {
                vm.toggleCamo(mode: mode, weaponId: weaponId, camo: camo)
            }
        }
        try #require(vm.allCamosComplete(weaponId: weaponId, mode: mode))
    }

    /// The weapon after this one in its class.
    private func nextInClass(_ vm: TrackerViewModel, after weaponId: Int) throws -> Int {
        let weapons = try #require(vm.category(containingWeaponId: weaponId)).weapons.map(\.weaponId)
        let index = try #require(weapons.firstIndex(of: weaponId))
        return weapons[(index + 1) % weapons.count]
    }

    @Test func theGoalIsTheWeaponsCamosOrACompletionistCamo() throws {
        let vm = model()
        let mp = try #require(AppMode(rawValue: mode))
        try finishCamos(vm, 0)
        #expect(vm.lockGoalReached(0, mp, goal: LockScreenChallenges.camosGoal))
        #expect(!vm.lockGoalReached(0, mp, goal: 0))
        vm.toggleCompletionist(mode: mode, weaponId: 0, step: 0)
        #expect(vm.lockGoalReached(0, mp, goal: 0))
        #expect(!vm.lockGoalReached(0, mp, goal: LockScreenChallenges.everythingGoal))
    }

    @Test func rowsStopAtTheGoal() throws {
        let vm = model()
        let mp = try #require(AppMode(rawValue: mode))
        try finishCamos(vm, 0)
        let toGold = vm.lockScreenWeaponState(0, mode: mp, goal: 0, mastery: .off)
        #expect(toGold.challenges.map(\.key) == ["comp:0"])
        let all = vm.lockScreenWeaponState(0, mode: mp, goal: LockScreenChallenges.everythingGoal, mastery: .off)
        #expect(all.challenges.count == 3)
    }

    @Test func aFinishedWeaponShowsItsCardUntilSeen() throws {
        let vm = model()
        let live = live(vm, weaponId: 0)
        let first = try #require(vm.lockScreenChallenges(live))
        #expect(first.1.weaponId == 0 && !first.1.finished)
        live.setShown(first.1, game: vm.game.id)
        ChallengeActions.finishedSeen = false

        try finishCamos(vm, 0)
        let next = try nextInClass(vm, after: 0)
        let card = try #require(vm.lockScreenChallenges(live))
        #expect(card.1.weaponId == 0 && card.1.finished)
        #expect(card.2?.weaponId == next)
        #expect(card.1.nextName == vm.weapon(id: next)?.name.resolved())

        // Next tapped (or the app opened): on to the next in the class
        ChallengeActions.finishedSeen = true
        let after = try #require(vm.lockScreenChallenges(live))
        #expect(after.1.weaponId == next && !after.1.finished)
    }

    @Test func straightAwayHasNoCard() throws {
        let vm = model()
        let live = live(vm, weaponId: 0, switching: .immediately)
        let first = try #require(vm.lockScreenChallenges(live))
        live.setShown(first.1, game: vm.game.id)
        ChallengeActions.finishedSeen = false
        try finishCamos(vm, 0)
        let after = try #require(vm.lockScreenChallenges(live))
        #expect(after.1.weaponId == (try nextInClass(vm, after: 0)) && !after.1.finished)
    }

    @Test func masteryRowsFillTheEmptyRows() throws {
        let vm = model()
        let mp = try #require(AppMode(rawValue: mode))
        try finishCamos(vm, 0)
        let state = vm.lockScreenWeaponState(0, mode: mp, goal: LockScreenChallenges.camosGoal, mastery: .rows)
        #expect(state.challenges.count == 3)
        #expect(state.challenges.first?.name == mp.masteryCamos.tier1.name)
        let header = vm.lockScreenWeaponState(0, mode: mp, goal: LockScreenChallenges.everythingGoal, mastery: .header)
        #expect(header.mastery?.name == mp.masteryCamos.tier1.name)
    }

    @Test func theMasteryViewShowsTheModesTiers() throws {
        let vm = model()
        let mp = try #require(AppMode(rawValue: mode))
        let state = vm.lockScreenMasteryState(mode: mp)
        #expect(state.isMastery)
        #expect(state.camosTotal == 3 && state.camosDone == 0)
        #expect(state.challenges.map(\.name) == [mp.masteryCamos.tier1.name, mp.masteryCamos.tier2.name, mp.masteryCamos.tier3.name])
        // Tier 1 waits for Divergence: locked, no Done
        #expect(state.challenges.first?.locked == true && state.challenges.first?.key == "")
        #expect(state.challenges.first?.detail == String(format: "ct.lock.needs_camo".localized(), mp.lastCompletionist.name))
    }
}
