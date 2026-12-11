import Foundation

/// Progress exported from the old one-game trackers, brought into Camo
/// Tracker. The exports it reads:
///
/// - MW3 Camo Tracker (Settings, Export): a JSON array of four weapon lists,
///   MW3 Multiplayer, MW3 Zombies, MWII Multiplayer, MWII Zombies.
/// - MWII Camo Tracker: its .txt export, one weapon list (Multiplayer).
/// - BO6 Camo Tracker: BO6_CamoTracker_Data.json, `{multiplayer, zombies,
///   warzone}`, each a weapon list.
///
/// Each list is the old app's own data with the player's counts filled in.
/// Weapons are matched by name, camos by name and then by place, and the
/// import only ever raises what's saved, so running it twice, or over
/// progress made since, loses nothing.
enum LegacyImport {
    /// Weapons with any progress brought in, by game id, and the names that
    /// matched no weapon.
    struct Result {
        var weapons: [String: Int] = [:]
        var unmatched: [String] = []
    }

    enum Failure: LocalizedError {
        case unrecognised
        var errorDescription: String? { "ct.import.unrecognised".localized() }
    }

    /// One weapon as an old tracker saved it, in Camo Tracker's terms.
    struct OldWeapon {
        var name: String
        /// The weapon level (1 is where every weapon starts)
        var level = 1
        /// The camo chain's counts, in the old list's order
        var camos: [(name: String, amount: Int)] = []
        /// The Completionist (Mastery) camos' counts, step by step
        var completionist: [Int] = []
        /// Extra challenges' counts by section ("Mastery", "Prestige",
        /// "Badges"), in order
        var extras: [String: [Int]] = [:]
    }

    struct Batch {
        let gameId: String
        let mode: String
        let weapons: [OldWeapon]
    }

    // MARK: - Reading the exports

    static func parse(_ data: Data) throws -> [Batch] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw Failure.unrecognised }
        // BO6: one list per mode, by name
        if let modes = json as? [String: Any] {
            let batches = ["multiplayer", "zombies", "warzone"].compactMap { mode -> Batch? in
                guard let list = modes[mode] as? [[String: Any]], !list.isEmpty else { return nil }
                return Batch(gameId: "bo6", mode: mode, weapons: weapons(in: list, read: bo6Weapon))
            }
            guard !batches.isEmpty else { throw Failure.unrecognised }
            return batches
        }
        // MW3: four lists
        if let lists = json as? [[[String: Any]]], lists.count == 4 {
            let targets = [("mw3", "multiplayer"), ("mw3", "zombies"), ("mw2", "multiplayer"), ("mw2", "zombies")]
            return zip(targets, lists).map { target, list in
                Batch(gameId: target.0, mode: target.1, weapons: weapons(in: list, read: mw3Weapon))
            }
        }
        // MWII: one list whose weapons carry the Mastery kill counts
        if let list = json as? [[String: Any]],
           let first = (list.first?["Weapons"] as? [[String: Any]])?.first,
           first["GoldMasteryCurrentAmount"] != nil || first["MasteryCamos"] != nil {
            return [Batch(gameId: "mw2", mode: "multiplayer", weapons: weapons(in: list, read: mwiiWeapon))]
        }
        throw Failure.unrecognised
    }

    private static func weapons(in categories: [[String: Any]], read: ([String: Any]) -> OldWeapon?) -> [OldWeapon] {
        categories.flatMap { ($0["Weapons"] as? [[String: Any]] ?? []).compactMap(read) }
    }

    /// MW3 Camo Tracker keeps the level from 0.
    private static func mw3Weapon(_ w: [String: Any]) -> OldWeapon? {
        guard let name = w["WeaponName"] as? String else { return nil }
        var weapon = OldWeapon(name: name, level: int(w["CurrentLevel"]) + 1)
        weapon.camos = counts(w["Camos"])
        weapon.completionist = counts(w["CompletionistCamos"]).prefix(3).map(\.amount)
        weapon.extras["Mastery"] = counts(w["MasteryChallenges"]).map(\.amount)
        weapon.extras["Prestige"] = counts(w["PrestigeChallenges"]).map(\.amount)
        return weapon
    }

    private static func mwiiWeapon(_ w: [String: Any]) -> OldWeapon? {
        guard let name = w["WeaponName"] as? String else { return nil }
        var weapon = OldWeapon(name: name, level: int(w["CurrentLevel"]) + 1)
        weapon.camos = counts(w["Camos"])
        weapon.completionist = counts(w["MasteryCamos"]).prefix(3).map(\.amount)
        weapon.extras["Mastery"] = ["Gold", "Platinum", "Polyatomic", "Orion"].map { int(w["\($0)MasteryCurrentAmount"]) }
        return weapon
    }

    /// BO6 Camo Tracker keeps the level from 1 and its badges among the
    /// Mastery camos.
    private static func bo6Weapon(_ w: [String: Any]) -> OldWeapon? {
        guard let name = w["WeaponName"] as? String else { return nil }
        var weapon = OldWeapon(name: name, level: int(w["CurrentLevel"]))
        weapon.camos = counts(w["MilitaryCamos"]) + counts(w["UniqueCamos"])
        let mastery = counts(w["MasteryCamos"])
        let isBadge: (String) -> Bool = { $0.hasPrefix("Badge") || $0 == "Mastery" }
        weapon.completionist = mastery.filter { !isBadge($0.name) }.prefix(3).map(\.amount)
        weapon.extras["Badges"] = mastery.filter { isBadge($0.name) }.map(\.amount)
        return weapon
    }

    private static func counts(_ list: Any?) -> [(name: String, amount: Int)] {
        (list as? [[String: Any]] ?? []).map {
            (($0["CamoName"] ?? $0["ChallengeName"]) as? String ?? "", int($0["CurrentAmount"]))
        }
    }

    /// Newtonsoft and JavaScript write numbers either way
    private static func int(_ value: Any?) -> Int {
        switch value {
        case let n as Int: return n
        case let n as Double: return Int(n)
        case let s as String: return Int(s) ?? 0
        default: return 0
        }
    }

    // MARK: - Into Camo Tracker's saves

    /// Reads an export and merges it into each game it covers: the game on
    /// screen through its tracker, the others straight into their saves.
    @MainActor
    static func run(_ data: Data, store: GameStore) throws -> Result {
        var result = Result()
        var byGame: [String: ImportedProgress] = [:]
        var touched: [String: Set<Int>] = [:]
        for batch in try parse(data) {
            guard let game = GameRegistry.game(batch.gameId) else { continue }
            let service = DataService(game: game)
            guard let catalog = service.loadCachedCatalog() ?? service.loadSeedCatalog(),
                  let modeFile = service.loadCached(mode: batch.mode) ?? service.loadSeed(mode: batch.mode) else { continue }
            var progress = byGame[game.id] ?? ImportedProgress()
            let unmatched = apply(batch, catalog: catalog, modeFile: modeFile, into: &progress, touched: &touched[game.id, default: []])
            result.unmatched += unmatched
            byGame[game.id] = progress
        }
        for (gameId, progress) in byGame {
            guard let game = GameRegistry.game(gameId), !progress.isEmpty else { continue }
            if gameId == store.game.id {
                store.viewModel.merge(progress)
            } else {
                TrackerViewModel.merge(progress, intoSavedGame: game)
            }
            result.weapons[gameId] = touched[gameId]?.count ?? 0
        }
        guard !result.weapons.isEmpty || !result.unmatched.isEmpty else { throw Failure.unrecognised }
        result.unmatched = Array(Set(result.unmatched)).sorted()
        return result
    }

    /// One mode's weapons into the game's progress; returns the names that
    /// matched no weapon.
    static func apply(_ batch: Batch, catalog: WeaponCatalog, modeFile: ModeFile,
                      into progress: inout ImportedProgress, touched: inout Set<Int>) -> [String] {
        var ids: [String: WeaponEntry] = [:]
        for weapon in catalog.categories.flatMap(\.weapons) {
            ids[key(weapon.name.values["en"] ?? weapon.name.resolved())] = weapon
        }
        let steps = modeFile.completionist?.steps ?? []
        var unmatched: [String] = []
        for old in batch.weapons {
            guard let weapon = ids[key(old.name)] ?? aliases[key(old.name)].flatMap({ ids[$0] }) else {
                if old.level > 1 || old.camos.contains(where: { $0.amount > 0 }) { unmatched.append(old.name) }
                continue
            }
            let id = weapon.weaponId
            let before = progress
            let all = modeFile.weaponCamos.first { $0.weaponId == id }?.camos ?? []
            let chain = all.filter { $0.extra != true }
            var counters: [Int: Int] = [:]
            // Camos by name, else by place; a shared count is the old steps added up
            for (index, camo) in old.camos.enumerated() where camo.amount > 0 {
                guard let target = chain.first(where: { key($0.name.values["en"] ?? "") == key(camo.name) })
                        ?? (index < chain.count ? chain[index] : nil) else { continue }
                record(camo.amount, for: target, mode: batch.mode, weaponId: id, counters: &counters, into: &progress)
            }
            for (section, amounts) in old.extras {
                let targets = all.filter { $0.extra == true && $0.section?.values["en"] == section }
                for (index, amount) in amounts.enumerated() where index < targets.count && amount > 0 {
                    record(amount, for: targets[index], mode: batch.mode, weaponId: id, counters: &counters, into: &progress)
                }
            }
            for (counter, total) in counters {
                progress.raise(ImportedProgress.camoKey(batch.mode, id, counter), to: total)
            }
            // Completionist counts; an automatic step has none to bring
            for (step, amount) in old.completionist.enumerated() where amount > 0 && step < max(steps.count, 3) {
                guard !(steps.indices.contains(step) && steps[step].auto == true) else { continue }
                progress.raise(ImportedProgress.completionistKey(batch.mode, id, step), to: amount)
            }
            progress.raiseLevel(id, to: min(old.level, weapon.maxLevel))
            if progress.amounts != before.amounts || progress.levels != before.levels || progress.completed != before.completed {
                touched.insert(id)
            }
        }
        return unmatched
    }

    private static func record(_ amount: Int, for camo: ChallengeItem, mode: String, weaponId: Int,
                               counters: inout [Int: Int], into progress: inout ImportedProgress) {
        if let counter = camo.counter {
            counters[counter, default: 0] += amount
        } else if camo.requirement == nil {
            progress.completed.insert(ImportedProgress.camoKey(mode, weaponId, camo.itemId))
        } else {
            progress.raise(ImportedProgress.camoKey(mode, weaponId, camo.itemId), to: amount)
        }
    }

    /// Names compared without case, spaces or punctuation
    static func key(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Old spellings for the same weapon
    private static let aliases: [String: String] = [
        "ps21": "pu21", "gravemark": "gravemark357", "nuncahku": "nunchaku",
    ]
}
