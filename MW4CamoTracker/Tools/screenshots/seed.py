#!/usr/bin/env python3
"""Write a believable in-progress save into the simulator's app defaults.

    seed.py [--preview] <path-to-com.DannyRyman.MW4CamoTracker.plist>

Empty rings and 0/20 everywhere make for dead marketing shots, so this fills in
a save that looks like a few weeks of play:

  * Multiplayer -- every weapon Gold, Mercurial Drift (tier1) earned on all of
                   them and Polyatomic Reforged (tier2) on the Assault Rifles,
                   so the Mastery track shows real movement.
  * Warzone     -- a mid-grind, roughly two thirds of the way.
  * DMZ         -- early, with a few objectives ticked.
  * Levels      -- four weapons maxed, the rest scattered but never below the
                   highest camo `unlockLevel`, so a Gold weapon isn't shown
                   at a level that couldn't have opened its camos.

Everything is derived from the shipped JSON rather than hardcoded, because the
modes genuinely differ: Multiplayer and DMZ have 4 camos per weapon at
10/25/50/75, Warzone has 3, and only DMZ carries objectives.
Assuming a uniform shape here silently seeds keys nothing reads.

`--preview` is the same save with one change for the preview video
(Tools/preview): the Warzone track of weapon PREVIEW_WEAPON is left one camo
short, with the camo before it part-filled, so the `grind` take can fill that
bar and tick the last camo on camera and earn the real Gold celebration.

Run with /usr/bin/python3. Homebrew's python currently fails to import plistlib
(pyexpat links against a libexpat that lacks a symbol it wants).

Key formats and the store shape must match TrackerViewModel.swift. Two traps:
  * a Completionist step is `comp|<mode>|<weaponId>|<step>` (0 Gold, 1 Platinum, 2 Harmonic Break)
  * `weaponLevels: [Int: Int]` encodes as a JSON *object with stringified keys*
    ({"1": 68}). Swift's Codable special-cases String and Int dictionary keys;
    only other key types get flattened to a [k, v, k, v, ...] array. Emitting
    the array form decodes to nil, which fails the whole ProgressStore and
    silently leaves the app on an empty save.
"""
import json
import os
import plistlib
import random
import sys

STORE_KEY = "mw4_progress_v2"
PINNED_KEY = "mw4_pinned_weapon_v1"

PREVIEW_WEAPON = 3             # Kastov 762, also the pinned weapon
PREVIEW_MODE = "warzone"

MAXED = {1, 3, 5, 13}          # M4, Kastov 762, ISO Nightshade, KG-7 Vulcan
PINNED_WEAPON = 3              # Kastov 762, so the Pinned card is populated
LOCK_WEAPON = 9                # FINN LMG: on the Lock Screen, on its last Special camo
LOCK_SPECIAL_DONE = 22         # of Thunderhead's 30 Longshot kills

HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.join(HERE, "..", "..", "Resources")


def load(name):
    with open(os.path.join(RES, name), encoding="utf-8") as fh:
        return json.load(fh)


def camo_key(mode, weapon_id, camo_id):
    return f"camo|{mode}|{weapon_id}|{camo_id}"


def completionist_key(mode, weapon_id, step):
    return f"comp|{mode}|{weapon_id}|{step}"


def objective_key(mode, category_id, item_id):
    return f"obj|{mode}|{category_id}|{item_id}"


def build(preview=False):
    rng = random.Random(20260908)  # stable output, so shots are reproducible
    amounts, completed = {}, []

    catalog = load("weapons.json")
    weapons = {w["weaponId"]: w for c in catalog["categories"] for w in c["weapons"]}
    assault_rifles = [w["weaponId"] for w in catalog["categories"][0]["weapons"]]

    def apply(mode, weapon_id, camos, done_count):
        """Complete `done_count` of this weapon's camos, part-fill the next."""
        for index, camo in enumerate(camos):
            required = (camo.get("requirement") or {}).get("amount", 1)
            key = camo_key(mode, weapon_id, camo["itemId"])
            if index < done_count:
                amounts[key] = required
                completed.append(key)
            elif index == done_count and required > 1:
                amounts[key] = rng.randint(1, max(1, required - 1))

    # How far into each mode's camo list to go, per weapon.
    plans = {
        "multiplayer": lambda n: n,                                  # all Gold
        "warzone": lambda n: rng.choice([n - 1, n - 1, n, n - 2]),   # mid-grind
        "dmz": lambda n: rng.choice([0, 1, 1, 2]),                   # early
    }

    for mode, depth in plans.items():
        data = load(f"{mode}.json")
        for entry in data.get("weaponCamos", []):
            weapon_id, camos = entry["weaponId"], entry["camos"]
            apply(mode, weapon_id, camos, max(0, min(len(camos), depth(len(camos)))))

        # Objectives (DMZ is the only mode carrying any today).
        for category in data.get("objectives", []):
            for item in category["items"][: rng.randint(1, len(category["items"]))]:
                required = (item.get("requirement") or {}).get("amount", 1)
                key = objective_key(mode, category["categoryId"], item["itemId"])
                amounts[key] = required
                completed.append(key)

    # Completionist: Multiplayer has Gold on every weapon, Platinum on the
    # Assault Rifles and SMGs, Harmonic Break on the Assault Rifles; Warzone
    # has Gold on its first two classes. A key counts whether its step is a
    # tick box (`completed`) or a counted challenge (`amounts` at or past the
    # target, which the app caps on read).
    smgs = [w["weaponId"] for w in catalog["categories"][1]["weapons"]]

    def completionist(mode, weapon_id, step):
        key = completionist_key(mode, weapon_id, step)
        amounts[key] = 100_000
        completed.append(key)

    for weapon_id in weapons:
        completionist("multiplayer", weapon_id, 0)
    for weapon_id in assault_rifles + smgs:
        completionist("multiplayer", weapon_id, 1)
    for weapon_id in assault_rifles:
        completionist("multiplayer", weapon_id, 2)
    for weapon_id in assault_rifles + smgs:
        completionist("warzone", weapon_id, 0)
    # The Lock Screen card's gun: every camo but its last Special
    # (Thunderhead), which is partway, so the card shows a Special with a
    # bar and its Done tick, and Gold next. A camo done in any mode counts in
    # all, so it's cleared in every mode, and its Completionist camos with it.
    for mode in plans:
        entry = next((e for e in load(f"{mode}.json").get("weaponCamos", []) if e["weaponId"] == LOCK_WEAPON), None)
        specials = [c for c in (entry or {}).get("camos", []) if c.get("group") != "military"]
        if not specials:
            continue
        key = camo_key(mode, LOCK_WEAPON, specials[-1]["itemId"])
        completed[:] = [k for k in completed if k != key]
        amounts.pop(key, None)
        if mode == "multiplayer":
            amounts[key] = LOCK_SPECIAL_DONE
        for step in range(4):
            step_key = completionist_key(mode, LOCK_WEAPON, step)
            completed[:] = [k for k in completed if k != step_key]
            amounts.pop(step_key, None)

    if preview:
        # Undo the random plan for this one weapon: every Special camo but
        # the last done, the one before it part-filled, so the take has both
        # a bar to fill and a last camo to tick. (Military camos come from
        # its level, which is maxed.) A camo done in any mode counts in all
        # (TrackerViewModel.isCamoComplete), so the last two are cleared in
        # every mode, and so are its Completionist camos: it finishes on camera.
        data = load(f"{PREVIEW_MODE}.json")
        entry = next(e for e in data["weaponCamos"] if e["weaponId"] == PREVIEW_WEAPON)
        specials = [c for c in entry["camos"] if c.get("group") != "military"]
        last_two = {c["itemId"] for c in specials[-2:]}
        for mode in plans:
            for camo_id in last_two:
                key = camo_key(mode, PREVIEW_WEAPON, camo_id)
                completed[:] = [k for k in completed if k != key]
                amounts.pop(key, None)
            for step in range(4):
                key = completionist_key(mode, PREVIEW_WEAPON, step)
                completed[:] = [k for k in completed if k != key]
                amounts.pop(key, None)
        for index, camo in enumerate(specials):
            required = (camo.get("requirement") or {}).get("amount", 1)
            key = camo_key(PREVIEW_MODE, PREVIEW_WEAPON, camo["itemId"])
            if index < len(specials) - 2:
                amounts[key] = required
                if key not in completed:
                    completed.append(key)
            elif index == len(specials) - 2:
                amounts[key] = max(1, required - 3)

    # Highest camo unlockLevel per weapon, across every mode.
    gates = {}
    for mode in plans:
        for entry in load(f"{mode}.json").get("weaponCamos", []):
            gates.setdefault(entry["weaponId"], []).extend(
                c.get("unlockLevel") or 0 for c in entry["camos"])

    levels = {}
    for weapon_id in sorted(weapons):
        max_level = weapons[weapon_id]["maxLevel"]
        floor = max(gates.get(weapon_id, [4]) + [4])
        levels[str(weapon_id)] = max_level if weapon_id in MAXED else rng.randint(floor, max(floor, max_level - 6))

    return {"weaponLevels": levels, "amounts": amounts, "completed": completed}


def main():
    args = [a for a in sys.argv[1:] if a != "--preview"]
    preview = "--preview" in sys.argv
    if not args:
        sys.exit("usage: seed.py [--preview] <plist path>")
    path = args[0]
    try:
        with open(path, "rb") as fh:
            defaults = plistlib.load(fh)
    except (FileNotFoundError, plistlib.InvalidFileException):
        defaults = {}

    store = build(preview=preview)
    defaults[STORE_KEY] = json.dumps(store, separators=(",", ":")).encode()
    defaults[PINNED_KEY] = PINNED_WEAPON
    defaults["mw4_has_onboarded"] = True
    defaults["mw4_image_cache_token"] = 1
    # Lock Screen challenges on, following the last weapon opened (the FINN
    # LMG in Multiplayer), for the Lock Screen shot: the UI test
    # LockScreenShotUITests opens it and locks the simulator
    defaults["ct_live_on"] = True
    defaults["ct_live_source"] = "lastViewed"
    defaults["ct_last_weapon_mw4"] = LOCK_WEAPON
    defaults["ct_last_weapon_mode_mw4"] = "multiplayer"
    # The preview's weapon page: Special camos above Military, so the two
    # it works on are on screen without scrolling
    if preview:
        defaults["mw4_specials_first"] = True
    else:
        defaults.pop("mw4_specials_first", None)

    with open(path, "wb") as fh:
        plistlib.dump(defaults, fh, fmt=plistlib.FMT_BINARY)

    per_mode = {}
    for key in store["completed"]:
        per_mode[key.split("|")[1]] = per_mode.get(key.split("|")[1], 0) + 1
    print(f"    seeded {len(store['completed'])} completed keys "
          f"({', '.join(f'{m} {n}' for m, n in sorted(per_mode.items()))}), "
          f"{len(store['weaponLevels'])} weapon levels")


if __name__ == "__main__":
    main()
