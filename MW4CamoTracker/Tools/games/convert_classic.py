#!/usr/bin/env python3
"""Builds Camo Track's data for the older games from the first trackers' lists:

    mw19      Modern Warfare (2019)   Data/ModernWarfareCamos.json
    bocw      Black Ops Cold War      Data/1_0_9MultiplayerCamos.json, 1_0_9ZombiesCamos.json
    vanguard  Vanguard                Data/MultiplayerVanguardCamos.json, ZombiesVanguardCamos.json
    bo2       Black Ops II            Data/BO2/Multiplayer_Camos.json

into MW4CamoTracker/Resources/<id>_weapons.json and <id>_<mode>.json, then
`publish_data.py --game <id>` copies them to Data/CT/.

These games grind differently from MW4, and the files say how:

  A camo category is one running count. Spray Paint is ten camos on one kill
  count (25, 50, 100...), opening at a weapon level. Each category is a
  `section` on the weapon's page; its camos share a `counter` (the first
  camo's itemId) and the category's `unlockLevel`.

  itemIds: category index x 10 + the camo's place in it (Black Ops II: the
  camo's place in its list of 14), so a category can gain a camo without
  renumbering the next. Extras (Obsidian) start at 1000.

  Mastery camos are earned, not counted: Gold when the weapon's camos are
  done, the class camo (Platinum, Diamond) when the class's weapons have
  Gold, the last (Damascus, DM Ultra, Atomic) when every class has its
  class camo. So each step is a tick box behind its gate. Black Ops II
  stops at Diamond (`stepCount` 2).

  Weapon ids: launch weapons first, in class order, then the weapons added
  later in the order they came, so `baseWeaponCount` is the launch roster.

What the old lists had wrong or left out is corrected in CORRECTIONS below,
each with where the right number comes from.

Run: /usr/bin/python3 MW4CamoTracker/Tools/games/convert_classic.py [game ...]
"""
import difflib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
DATA = ROOT / "Data"
RES = ROOT / "MW4CamoTracker" / "Resources"
SITE = "https://camo-track.app/"
VERSION = "1.0.1"
# A game whose files have moved on since
VERSIONS = {"mw19": "1.0.2", "bocw": "1.0.2", "vanguard": "1.0.2", "bo4": "1.0.4", "bo3": "1.0.2"}
# Gun pictures since cut out of their backgrounds (Tools/games/cut_out_guns.swift):
# a new link, so an app that has the old picture fetches the new one
RECUT = ("/Images/Guns/Vanguard/", "/Images/Guns/BOCW/")


def load(path):
    return json.loads((DATA / path).read_text(encoding="utf-8-sig"))


def site_image(url):
    """An old link as camo-track.app serves it, when the repo has the file."""
    if not url:
        return None
    path = re.sub(r"^https?://camotracker\.djr\.li/", "", url, flags=re.I)
    path = path.replace("%20", " ").rstrip("/")
    if not path.lower().startswith("images/"):
        return None
    path = "Images/" + path[7:]
    if not (ROOT / path).exists():
        # The old links' case didn't always match the file's
        folder = ROOT / path.rsplit("/", 1)[0]
        name = path.rsplit("/", 1)[1].lower()
        names = [p.name for p in folder.glob("*")] if folder.is_dir() else []
        match = next((n for n in names if n.lower() == name), None)
        if not match:
            # A few old links had typos: the closest file there
            close = difflib.get_close_matches(name, names, n=1, cutoff=0.8)
            match = close[0] if close else None
        if not match:
            return None
        path = path.rsplit("/", 1)[0] + "/" + match
    return SITE + path.replace(" ", "%20")


def slug(name):
    return re.sub(r"[^a-z0-9]+", "-", name.lower().replace("'", "")).strip("-")


def wiki_image(folder, name, fallback=None):
    """A picture saved from the Call of Duty Wiki (Tools/games/wiki_images),
    when it's there: the file named for `name`, or the closest in the folder
    (the wiki's "Shard" is the game's "Shards")."""
    names = [p.stem for p in (ROOT / folder).glob("*.png")]
    close = difflib.get_close_matches(slug(name), names, n=1, cutoff=0.85)
    return f"{SITE}{folder}/{close[0]}.png" if close else fallback


def sentence(template, amount, times=None):
    """The category's challenge with a camo's own number in it: "Get kills."
    at 25 is "Get 25 kills."; one that already counts something ("Kill 3
    enemies without dying.") is done a number of times."""
    text = template.strip().rstrip(".").strip()
    if "{0}" in text:
        return text.replace("{0}", str(amount)) + "."
    if re.search(r"\d", text) if times is None else times:
        return f"{text} {amount} time{'' if amount == 1 else 's'}."
    for lead in ("Shoot and kill", "Get", "Kill", "Destroy", "Earn", "Execute", "Exectute"):
        if text.startswith(lead + " "):
            rest = text[len(lead) + 1:]
            if amount == 1:
                rest = singular(rest)
            return f"{lead.replace('Exectute', 'Execute')} {amount} {rest}."
    return f"{text} ({amount})."


def singular(rest):
    first, _, tail = rest.partition(" ")
    first = {"kills": "kill", "Kills": "Kill", "enemies": "enemy", "eliminations": "elimination",
             "Eliminations": "Elimination", "Headshots": "Headshot", "medals": "medal"}.get(first, first)
    return f"{first} {tail}".strip()


def unit(text):
    t = text.lower()
    if "headshot" in t or "critical" in t:
        return "headshots"
    if "destroy" in t:
        return "destroyed"
    if re.search(r"\d", t) or "medal" in t or "award" in t or "finishing" in t:
        return "times"
    return "kills"


def write(name, data):
    (RES / name).write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print("wrote", name, f"{(RES / name).stat().st_size // 1024} KB")


# ── What a game is, once read ────────────────────────────────────────────
#
# classes: [{"name": str, "weapons": [weapon]}]
# weapon:  {"name", "launch": bool, "maxLevel", "unlock": str, "acquiredBy": str|None, "image": url|None,
#           "modes": {mode: [category]}, "extras": {mode: [extra camo item]}}
# category: {"name", "level": int|None, "challenge": str, "camos": [{"name", "amount", "image", "text"?}]}


def emit(game, spec, classes):
    """Writes the catalog and one file per mode."""
    # Launch weapons take the first ids, class by class; the rest follow in
    # the order the game added them (`order` in the spec, else as listed)
    later = spec.get("later", [])
    flat = [(ci, w) for ci, c in enumerate(classes) for w in c["weapons"]]
    launch = [w for _, w in flat if w["launch"]]
    rest = [w for _, w in flat if not w["launch"]]
    rest.sort(key=lambda w: later.index(w["name"]) if w["name"] in later else len(later))
    for i, w in enumerate(launch + rest):
        w["id"] = i

    categories = []
    for ci, c in enumerate(classes):
        weapons = []
        for w in c["weapons"]:
            image = w["image"]
            if image and any(folder in image for folder in RECUT):
                image += "?v=2"
            entry = {"weaponId": w["id"], "name": {"en": w["name"]}, "maxLevel": w["maxLevel"],
                     "unlockRequirement": {"en": w["unlock"]}, "imageURL": image}
            if w.get("acquiredBy"):
                entry["acquiredBy"] = w["acquiredBy"]
            weapons.append(entry)
        categories.append({"categoryId": ci, "name": {"en": c["name"]}, "weapons": weapons})
    write(f"{game}_weapons.json", {
        "version": VERSIONS.get(game, VERSION), "baseWeaponCount": len(launch), "weaponPrestige": [], "prestigeCamos": [],
        "_note": "Built from the first trackers' lists by Tools/games/convert_classic.py.",
        "categories": categories,
    })

    for mode, track in spec["modes"].items():
        # A mode with weapons of its own (Black Ops 4's Zombies guns) lists
        # only those; the app shows a mode just the weapons its file covers
        own = track.get("own", False)
        in_mode = lambda w: not own or mode in w["modes"]
        weapon_camos = []
        for ci, c in enumerate(classes):
            for w in c["weapons"]:
                if not in_mode(w):
                    continue
                camos = []
                for k, cat in enumerate(w["modes"].get(mode, [])):
                    base = cat.get("base", k * 10)
                    for j, camo in enumerate(cat["camos"]):
                        item = {"itemId": base + j, "name": {"en": camo["name"]}, "tier": len(camos) + 1,
                                "unlockLevel": cat.get("level"), "requirement": None, "children": [],
                                "imageURL": camo.get("image")}
                        if camo.get("amount"):
                            challenge = camo.get("challenge") or cat["challenge"]
                            text = camo.get("text") or sentence(challenge, camo["amount"], cat.get("times"))
                            item["requirement"] = {"amount": camo["amount"],
                                                   "unit": "times" if cat.get("times") else unit(challenge) if cat.get("times") is None else unit(re.sub(r"\d", "", challenge)),
                                                   "description": {"en": text}}
                            # One running count for the category; a camo with its
                            # own count names itself, which keeps it out of the
                            # "finish the one above" order
                            item["counter"] = (base + next(i for i, x in enumerate(cat["camos"]) if x.get("amount"))
                                               if cat.get("counted", True) else base + j)
                        elif cat.get("counted", True) and any(x.get("amount") for x in cat["camos"]):
                            # Comes with the category: earned once its count has started
                            item["counter"] = base + next(i for i, x in enumerate(cat["camos"]) if x.get("amount"))
                        if cat.get("after") is not None:
                            item["afterItem"] = cat["after"]
                        if cat.get("name"):
                            item["section"] = {"en": cat["name"]}
                        camos.append(item)
                camos += w.get("extras", {}).get(mode, [])
                weapon_camos.append({"weaponId": w["id"], "camos": camos})
        weapon_camos.sort(key=lambda e: e["weaponId"])

        steps = []
        for k, step in enumerate(track["steps"]):
            out = {"unlock": step["unlock"], "name": {"en": step["name"]}, "colors": step["colors"]}
            if step.get("image"):
                out["imageURL"] = step["image"]
            if step["unlock"] == "category":
                # Every launch weapon of the class, where a later one can stand in
                out["neededByCategory"] = {
                    str(ci): step.get("neededByClass", {}).get(c["name"], sum(1 for w in c["weapons"] if w["launch"] and in_mode(w))
                                                               or sum(1 for w in c["weapons"] if in_mode(w)))
                    for ci, c in enumerate(classes) if any(in_mode(w) for w in c["weapons"])}
            if step["unlock"] == "mode":
                out["needed"] = step.get("needed", sum(1 for w in launch if in_mode(w)))
            steps.append(out)
        completionist = {"steps": steps, "final": {"enabled": False}}
        if len(steps) < 3:
            completionist["stepCount"] = len(steps)
        write(f"{game}_{mode}.json", {
            "version": VERSIONS.get(game, VERSION), "mode": mode, "completionist": completionist,
            "weaponCamos": weapon_camos, "objectives": [],
            "_note": "Built from the first trackers' lists by Tools/games/convert_classic.py.",
        })


GOLD = ["#D4AF37", "#F6E7A1", "#8A6A12"]

GAMES = {}


def game(name):
    def register(fn):
        GAMES[name] = fn
        return fn
    return register


# ── Black Ops II ─────────────────────────────────────────────────────────
#
# Numbers from the game's own challenge table (statsmilestones1.csv in
# github.com/akaTrxgic/CoD-Tables, BO2), which the Call of Duty Wiki and a
# 2013 Steam guide written from the in-game screens agree with. The first
# tracker's list had the SMAW, FHJ-18 AA and RPG ladders, the FAL OSW's
# rank and a few names wrong; it is used for the pictures only.
#
# The first nine camos are one count; the last five open with Kryptek:
# Typhon and are done in any order. Gold is all fourteen. Diamond is Gold on
# the class's launch weapons (six SMGs: the Peacekeeper isn't needed).
# Nothing comes after Diamond.

BO2_CAMOS = ["DEVGRU", "A-TACS AU", "ERDL", "Siberia", "Choco", "Blue Tiger", "Bloodshot", "Ghostex: Delta 6",
             "Kryptek: Typhon", "Carbon Fiber", "Cherry Blossom", "Art of War", "Ronin", "Skulls"]
HEADSHOT_LADDER = [5, 10, 15, 20, 30, 40, 50, 75, 100]
ONE_SHOT_LADDER = [5, 10, 25, 50, 75, 100, 150, 200, 250]
LONGSHOT = ("Get {0} Longshot medals.", 10)
REVENGE30 = ("Get {0} Revenge medals.", 30)
DOUBLE20 = ("Get {0} Double Kill medals.", 20)
BLOODTHIRSTY10 = ("Get {0} Bloodthirsty medals.", 10)


def bo2_set(first, ladder, carbon, plain, double):
    """A class's fourteen: the ladder's challenge and numbers, then the five."""
    return (first, ladder, [carbon, ("Get {0} kills with no attachments.", plain),
                            ("Get {0} kills with no perks.", plain), ("Get {0} Double Kill medals.", double), BLOODTHIRSTY10])


BO2_AUTO = bo2_set("Get {0} headshots.", HEADSHOT_LADDER, LONGSHOT, 150, 20)
BO2_AUTO_REVENGE = bo2_set("Get {0} headshots.", HEADSHOT_LADDER, REVENGE30, 150, 20)
BO2_SHOTGUN = bo2_set("Get {0} one-hit kills.", ONE_SHOT_LADDER, REVENGE30, 50, 5)
BO2_SNIPER = bo2_set("Get {0} one-shot kills.", ONE_SHOT_LADDER, LONGSHOT, 50, 5)
AIRCRAFT = [5, 10, 20, 30, 40, 50, 60, 75, 100]
CAR = ("Get {0} kill from a car explosion.", 1)

# (class, [(weapon, picture, unlock rank or how it's got, max level, its fourteen)])
BO2 = [
    ("Assault Rifles", BO2_AUTO, [("MTAR", "mtar", 4), ("Type 25", "type-25", 4), ("SWAT-556", "swat-556", 10),
                                  ("FAL OSW", "fal-osw", 22), ("M27", "m27", 31), ("SCAR-H", "scar-h", 40),
                                  ("SMR", "smr", 46), ("M8A1", "m8a1", 49), ("AN-94", "an-94", 55)], 17),
    ("SMGs", BO2_AUTO_REVENGE, [("MP7", "mp7", 4), ("PDW-57", "pdw-57", 4), ("Vector K10", "vector-k10", 16),
                                ("MSMC", "msmc", 28), ("Chicom CQB", "chicom-cqb", 37), ("Skorpion EVO", "skorpion-evo", 46),
                                ("Peacekeeper", "peacekeeper", "Comes with the Revolution map pack.")], 16),
    ("LMGs", BO2_AUTO, [("Mk 48", "mk48", 4), ("QBB LSW", "qbb-lsw", 4), ("LSAT", "lsat", 13), ("HAMR", "hamr", 37)], 16),
    ("Shotguns", BO2_SHOTGUN, [("R870 MCS", "r870-mcs", 4), ("S12", "s12", 4), ("KSG", "ksg", 34), ("M1216", "m1216", 52)], 10),
    ("Sniper Rifles", BO2_SNIPER, [("SVU-AS", "svu-as", 4), ("DSR 50", "dsr-50", 4), ("Ballista", "ballista", 43, 11),
                                   ("XPR-50", "xpr-50", 52)], 10),
    ("Pistols", BO2_AUTO_REVENGE, [("Five-seven", "five-seven", 4), ("Tac-45", "tac-45", 4), ("B23R", "b23r", 19),
                                   ("Executioner", "executioner", 31, 9), ("KAP-40", "kap-40", 43)], 10),
    ("Launchers", None, [
        ("SMAW", "smaw", 4, 11, ("Destroy {0} enemy aircraft.", AIRCRAFT, [
            ("Get {0} direct impact kills.", 10), ("Destroy 5 aircraft in one game.", 1), CAR,
            ("Get {0} Double Kill medals.", 5), ("Destroy {0} Dragonfire.", 1)])),
        ("FHJ-18 AA", "fhj-18-aa", 4, 11, ("Destroy {0} enemy aircraft.", AIRCRAFT, [
            ("Destroy {0} aircraft shortly after they arrive.", 10), ("Destroy 5 aircraft in one game.", 1),
            ("Destroy 2 aircraft back to back.", 1), ("Destroy {0} player-controlled scorestreaks.", 10),
            ("Destroy {0} A.G.R.", 1)])),
        ("RPG", "rpg", 40, 11, ("Get {0} kills.", [10, 20, 30, 40, 50, 60, 70, 80, 100], [
            ("Get {0} direct impact kills.", 10), ("Destroy {0} aircraft.", 1), CAR,
            ("Get {0} Double Kill medals.", 5), ("Get {0} Triple Kill medal.", 1)])),
    ], 11),
    ("Specials", None, [
        ("Combat Knife", "combat-knife", "Always there: leave the weapon slot empty.", 0, (
            "Get {0} kills with the knife in hand.", [10, 20, 40, 60, 80, 100, 120, 160, 200], [
                ("Get {0} Backstabber medals.", 10), ("Get {0} Survivor medals.", 5), ("Get {0} Revenge medals.", 5),
                ("Knife an enemy, then kill them with their own weapon, {0} times.", 5), ("Get {0} Bloodthirsty medals.", 5)])),
        ("Crossbow", "crossbow", 25, 11, ("Get {0} kills.", [25, 50, 75, 100, 125, 150, 200, 250, 300], [
            ("Get {0} Double Kill medal.", 1), ("Get {0} Revenge medals.", 5), CAR,
            ("Get {0} Bloodthirsty medal.", 1), ("Kill an enemy with every bolt in a clip.", 1)])),
        ("Assault Shield", "assault-shield", 34, 6, ("Get {0} kills.", HEADSHOT_LADDER, [
            ("Earn {0} score from blocking enemy fire.", 1000), ("Get {0} Combat Axe kills while holding the shield.", 25),
            ("Get {0} Shield Bash kills on an enemy who was shooting your shield.", 25), ("Get {0} kills with no perks.", 25),
            ("Get {0} kills with no weapons equipped.", 25)])),
        ("Ballistic Knife", "ballistic-knife", 49, 11, ("Get {0} kills.", [25, 50, 75, 100, 125, 150, 200, 250, 300], [
            ("Get {0} Revenge medals.", 5), ("Get {0} melee kills.", 25), ("Get {0} kills with retrieved blades.", 25),
            ("Get {0} Double Kill medal.", 1), ("Get {0} Bloodthirsty medals.", 2)])),
    ], 11),
]


@game("bo2")
def bo2():
    camo_image = lambda name: SITE + "Images/Camos/BO2/" + re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-") + ".png"
    classes = []
    for class_name, shared, weapons, class_max in BO2:
        entries = []
        for weapon in weapons:
            name, picture, unlock = weapon[:3]
            own = weapon[4] if len(weapon) > 4 else None
            max_level = weapon[3] if len(weapon) > 3 else class_max
            first, ladder, five = own or shared
            assert (ROOT / "Images/BO2" / f"{picture}.png").exists(), picture
            entries.append({
                "name": name, "launch": isinstance(unlock, int) or name == "Combat Knife", "maxLevel": max(1, max_level),
                "unlock": f"Unlocked at level {unlock}." if isinstance(unlock, int) else unlock,
                "acquiredBy": None if isinstance(unlock, int) else ("challenge" if name == "Peacekeeper" else None),
                "image": f"{SITE}Images/BO2/{picture}.png",
                "modes": {"multiplayer": [
                    {"challenge": first, "base": 0,
                     "camos": [{"name": BO2_CAMOS[i], "amount": n, "image": camo_image(BO2_CAMOS[i])} for i, n in enumerate(ladder)]},
                    # Each its own challenge, all five open once Kryptek: Typhon is earned
                    {"challenge": "", "base": 9, "counted": False, "after": 8,
                     "camos": [{"name": BO2_CAMOS[9 + i], "amount": n, "challenge": text, "text": text.replace("{0}", f"{n:,}"),
                                "image": camo_image(BO2_CAMOS[9 + i])}
                               for i, (text, n) in enumerate(five)]},
                ]},
            })
        classes.append({"name": class_name, "weapons": entries})
    emit("bo2", {"modes": {"multiplayer": {"steps": [
        {"name": "Gold", "unlock": "weapon", "colors": GOLD, "image": SITE + "Images/Camos/BO2/gold.png"},
        {"name": "Diamond", "unlock": "category", "colors": ["#BFE6FF", "#FFFFFF", "#6FA8D6"],
         "image": SITE + "Images/Camos/BO2/diamond.png"},
    ]}}}, classes)


# ── Modern Warfare (2019) ────────────────────────────────────────────────
#
# Ten categories of ten camos per weapon. A category's first camo comes with
# the category (the game opens each at a weapon level of its own, which no
# source lists, so it is earned once the category's count has started: it
# carries the category's `counter` and no requirement); the other nine are
# one running count.
# Gold: all hundred. Platinum: Gold on the class's launch weapons. Damascus:
# Gold on the 39 launch weapons. Obsidian: its own challenge once the weapon
# is Gold.
#
# The first tracker's numbers held up against the Damascus tracker
# (github.com/carlssonemil/damascus), ggrecon's guide and Activision's posts.
# Corrected here: Marksman and Sniper Rifles are two classes; seven launch
# weapons' ranks (hxchector.com and diamondlobby.com's weapon lists); the
# launchers' seventh Topo count (15 for 30); Marksman Obsidian is 150 times
# (Activision's Obsidian post), not 125.

MW19_RANKS = {
    "Kilo 141": 1, "FAL": 1, "M4A1": 6, "FR 5.56": 16, "Oden": 28, "M13": 39, "FN Scar 17": 47, "AK-47": 53,
    "AUG": 1, "P90": 1, "MP5": 12, "Uzi": 34, "PP19 Bizon": 42, "MP7": 54,
    "Model 680": 1, "R9-0 Shotgun": 1, "725": 17, "Origin 12": 31,
    "PKM": 1, "SA87": 24, "M91": 25, "MG34": 49,
    "EBR-14": 1, "MK2 Carbine": 15, "Kar98k": 33, "Dragunov": 1, "HDR": 11, "AX-50": 37,
    "Riot Shield": 22, "Combat Knife": 22,
    "X16": 1, "1911": 1, ".357": 21, "M19": 37, ".50 GS": 52,
    "PILA": 1, "Strela-P": 17, "JOKR": 35, "RPG-7": 44,
}
# The weapons added after launch, in the order they came
MW19_LATER = ["RAM-7", "Holger-26", "Crossbow", "Grau 5.56", "Striker 45", "VLK Rogue", "Bruen Mk9", "SKS", "Renetti",
              "CR-56 AMAX", "Fennec", "Kali Sticks", "Rytec AMR", "AN-94", "ISO", "Dual Kodachis", "FiNN LMG",
              "AS VAL", "SP-R 208", "JAK-12", "CX-9", "RAAL MG", "Sykov"]
MW19_NAMES = {"Aug": "AUG", "CR-56 Amax": "CR-56 AMAX", "Bruen MK9": "Bruen Mk9"}
MW19_CAMO_NAMES = {"Artic Abstract": "Arctic Abstract", "Artic Digital": "Arctic Digital", "H20": "H2O", "bullsnake": "Bullsnake"}
MW19_SNIPERS = {"Dragunov", "HDR", "AX-50", "Rytec AMR"}
MW19_CHALLENGES = {
    "Get Buzzkills, ending enemy killstreak.": "End {0} enemy killstreaks (Buzzkill).",
    "Earn Attacker awards wih launcher kills.": "Earn {0} Attacker awards with launcher kills.",
    "Kill enemies in a single shot.": "Kill {0} enemies with a single shot.",
}


def list_classes(data, names, camo_names, challenges, image_of):
    """The MW 2019 and Vanguard lists: classes of weapons, each with its
    categories of camos."""
    classes = []
    for cat in data:
        weapons = []
        for w in cat["Weapons"]:
            categories = []
            for k in w["Camos"]:
                text = k["CategoryDescription"].strip()
                categories.append({
                    "name": k["CategoryName"], "level": k.get("CategoryUnlockLevel") or k.get("UnlockLevel") or None,
                    "challenge": challenges.get(text, text),
                    "camos": [{"name": camo_names.get(c["CamoName"], c["CamoName"]), "amount": c["Amount"],
                               "image": image_of(c.get("CamoURL"))} for c in k["CategoryCamos"]],
                })
            req = w["UnlockRequirements"]
            weapons.append({"name": names.get(w["WeaponName"], w["WeaponName"]), "maxLevel": w["MaxLevel"],
                            "image": image_of(w.get("WeaponImageURL")), "default": req["IsDefault"],
                            "level": req.get("UnlockLevel"), "challenge": (req.get("ChallengeDescription") or "").strip(),
                            "categories": categories})
        classes.append({"name": cat["WeaponCategoryTitle"], "weapons": weapons})
    return classes


def extra(item_id, name, text, amount, image, section, after_step):
    return {"itemId": item_id, "name": {"en": name}, "tier": None, "unlockLevel": None,
            "requirement": {"amount": amount, "unit": unit(text), "description": {"en": text}},
            "children": [], "imageURL": image, "section": {"en": section}, "extra": True,
            "afterCompletionist": after_step}


@game("mw19")
def mw19():
    read = list_classes(load("ModernWarfareCamos.json"), MW19_NAMES, MW19_CAMO_NAMES, MW19_CHALLENGES, site_image)
    classes = []
    for c in read:
        if c["name"] == "Marksman & Sniper Rifles":
            classes.append({"name": "Marksman Rifles", "weapons": [w for w in c["weapons"] if w["name"] not in MW19_SNIPERS]})
            classes.append({"name": "Sniper Rifles", "weapons": [w for w in c["weapons"] if w["name"] in MW19_SNIPERS]})
        else:
            classes.append(c)
    assert sum(len(c["weapons"]) for c in classes) == 62
    for c in classes:
        for w in c["weapons"]:
            w["launch"] = w["name"] in MW19_RANKS
            assert w["launch"] or w["name"] in MW19_LATER, w["name"]
            w["unlock"] = f"Unlocked at level {MW19_RANKS[w['name']]}." if w["launch"] else w["challenge"]
            w["acquiredBy"] = None if w["launch"] else "challenge"
            categories = [k for k in w["categories"] if k["name"] != "Obsidian"]
            assert len(categories) == 10, w["name"]
            for k in categories:
                k["level"] = None
                assert k["camos"][0]["amount"] == 0 and len(k["camos"]) == 10, (w["name"], k["name"])
                if c["name"] == "Launchers" and k["name"] == "Topo":
                    assert k["camos"][6]["amount"] == 15
                    k["camos"][6]["amount"] = 30
                amounts = [x["amount"] for x in k["camos"]]
                assert amounts == sorted(amounts), (w["name"], k["name"], amounts)
            obsidian = next(k for k in w["categories"] if k["name"] == "Obsidian")
            amount = obsidian["camos"][0]["amount"]
            text = obsidian["challenge"].rstrip(".") + "."
            if c["name"] == "Marksman Rifles":
                assert amount == 125 and "125" in text, w["name"]
                amount, text = 150, text.replace("125", "150")
            w["modes"] = {"multiplayer": categories}
            w["extras"] = {"multiplayer": [extra(1000, "Obsidian", text, amount, obsidian["camos"][0]["image"], "Obsidian", 0)]}
    art = SITE + "Images/Camos/"
    emit("mw19", {"later": MW19_LATER, "modes": {"multiplayer": {"steps": [
        {"name": "Gold", "unlock": "weapon", "colors": GOLD, "image": art + "gold.png"},
        {"name": "Platinum", "unlock": "category", "colors": ["#C7D1DB", "#F4F8FB", "#7C8790"], "image": art + "platinum.png"},
        {"name": "Damascus", "unlock": "mode", "colors": ["#4FA3FF", "#E0457B", "#F2B84B"], "image": art + "damascus.png"},
    ]}}}, classes)


# ── Black Ops Cold War ───────────────────────────────────────────────────
#
# Seven categories of five camos per weapon and mode, each a running count
# opening at a weapon level. Gold (Golden Viper in Zombies): all 35. Diamond
# (Plague Diamond): Gold on as many of the class's weapons as it had at
# launch, any of them. DM Ultra (Dark Aether): Diamond in all nine classes,
# so 29 weapons. Melee and Special are one class for Diamond (two weapons),
# which is why they are one class here.
#
# The first tracker's amounts held up (charlieintel, PCGamesN and video
# guides side with it where the wiki differs). Corrected here: the Scythe was
# missing (given the other melee weapons' challenges); M79, R1 Shadowhunter,
# Ballistic Knife and Nail Gun were filed under Melee; "Marshall"; the Cane's
# Multiplayer unlock; and the categories that had a final count in their
# wording. The camo pictures were bundled in the old app and aren't in the
# repo: they, the mastery icons and the gun renders come from the Call of
# Duty Wiki (Tools/games/wiki_images), and a camo has none until they're saved.

BOCW_CLASSES = [("AssaultRifles", "Assault Rifles"), ("SubmachineGuns", "SMGs"), ("TacticalRifles", "Tactical Rifles"),
                ("LightMachineGuns", "LMGs"), ("SniperRifles", "Sniper Rifles"), ("Pistols", "Pistols"),
                ("Shotguns", "Shotguns"), ("Launchers", "Launchers"), ("Melee", "Special & Melee")]
BOCW_NAMES = {"Marshall": "Marshal", "Ak-74u": "AK-74u", "Tec-9": "TEC-9", "Lapa": "LAPA", "Grav": "Grav", "EM2": "EM2"}
BOCW_LATER = ["Groza", "MAC-10", "Streetsweeper", "Sledgehammer", "Wakizashi", "FARA 83", "LC10", "Machete", "E-Tool",
              "R1 Shadowhunter", "ZRG 20mm", "PPSh-41", "Swiss K31", "Ballistic Knife", "CARV.2", "Baseball Bat", "AMP63",
              "C58", "MG 82", "Nail Gun", "OTs 9", "Mace", "EM2", "TEC-9", "Cane", "Marshal", "Sai", "Grav",
              ".410 Ironhide", "Battle Axe", "LAPA", "Hammer and Sickle", "Vargo 52", "UGR", "Scythe"]
BOCW_UNLOCKS = {
    "Cane": "Using a Melee weapon, kill an enemy disorientated or blinded by your Stun Grenade or Flashbang in 15 different completed matches.",
    "Scythe": "Using a Melee weapon, get 2 kills while Ninja or Dead Silence are active in 15 different completed matches.",
}
BOCW_ZM_UNLOCKS = {"Scythe": "Using a primary Melee weapon, kill 200 enemies while Insta-Kill is active."}
BOCW_CHALLENGES = {
    "Get 2 kills without dying 20 times with all kills coming from the R1 Shadowhunter": "Get 2 kills without dying with all kills coming from this weapon",
    "Get 3 kills without dying 20 times with all kills coming from the Ballistic Knife": "Get 3 kills without dying with all kills coming from this weapon",
    "Get 50 Headshot medals with the R1 Shadowhunter": "Get {0} Headshot medals",
    "Get both a melee kill and projectile kill with the Ballistic Kife in the same life 25 times": "Get a melee kill and a projectile kill in the same life {0} times",
    "Get 25 backstabber medals (kill from behind)": "Get {0} Backstabber medals",
    "Get 5 kills while sliding": "Get {0} kills while sliding",
    "Get 5 kills with the Ballistic Knife against enemies disoriented by your smoke, flash, or stun grenade": "Kill {0} enemies disoriented by your smoke, flash or stun grenades",
    "Get Special or Elite Eliminations (Bosses count as 3 Eliminations)": "Get {0} Special or Elite eliminations (a boss counts as 3)",
    "Exectute finishing moves": "Execute {0} Finishing Moves",
    "Get kills with the knife against enemies who are affected by Frost Blast or Ring of Fire or while you have Aether Shroud Active": "Get {0} kills against enemies affected by Frost Blast or Ring of Fire, or while Aether Shroud is active",
    "Get kills with the Ballistic Knife against enemies who are affected by Frost Blast, or Ring of Fire or while you have Aether Shroud active": "Get {0} kills against enemies affected by Frost Blast or Ring of Fire, or while Aether Shroud is active",
    "Get kills with the Ballistic Knife against enemies who are disoriented by a Stun Grenade, Cymbal Monkey, or Decoy": "Get {0} kills against enemies who are disoriented by a Stun Grenade, Monkey Bomb or Decoy",
    "Get Kills with the Ballistic Knife when it's Pack-A-Punched": "Get {0} kills while Pack-A-Punched",
}


def bocw_challenge(text):
    text = re.sub(r"\s+in (Multiplayer|Zombies)\b", "", text.strip().rstrip(".")).strip()
    return BOCW_CHALLENGES.get(text, text) + "."


@game("bocw")
def bocw():
    files = {"multiplayer": load("1_0_9MultiplayerCamos.json"), "zombies": load("1_0_9ZombiesCamos.json")}
    classes = []
    for key, title in BOCW_CLASSES:
        weapons = []
        for wi, w in enumerate(files["multiplayer"][key]):
            z = files["zombies"][key][wi]
            assert z["WeaponName"] == w["WeaponName"]
            name = BOCW_NAMES.get(w["WeaponName"], w["WeaponName"])
            launch = bool(w["IsDefault"])
            assert launch or name in BOCW_LATER, name
            modes = {}
            for mode, source in (("multiplayer", w), ("zombies", z)):
                assert len(source["Camos"]) == 7
                modes[mode] = [{
                    "name": k["CategoryName"], "level": k["CategoryUnlockLevel"],
                    "challenge": bocw_challenge(k["CategoryDescription"]),
                    "camos": [{"name": c["CamoName"], "amount": c["Amount"],
                               "image": wiki_image(f"Images/Camos/BOCW/{mode}", c["CamoName"])} for c in k["CategoryCamos"]],
                } for k in source["Camos"]]
                for k in modes[mode]:
                    amounts = [x["amount"] for x in k["camos"]]
                    assert len(amounts) == 5 and amounts == sorted(amounts) and amounts[0] > 0, (name, mode, k["name"], amounts)
            if launch:
                unlock = f"Unlocked at level {w['UnlockLevel']}."
            else:
                mp = BOCW_UNLOCKS.get(name) or (w.get("UnlockDescription") or "").strip()
                zm = BOCW_ZM_UNLOCKS.get(name) or (z.get("UnlockDescription") or "").strip()
                mp = mp.split("Warzone")[0].replace("CW Multiplayer:", "").strip(" \n-:")
                unlock = f"Multiplayer: {mp}" + (f" Zombies: {zm}" if zm and zm != mp else "")
            image = SITE + "Images/" + next(p.name for p in (ROOT / "Images").glob("*.png")
                                            if p.name.lower() == w["WeaponURL"].rsplit("/", 1)[-1].lower())
            weapons.append({"name": name, "launch": launch, "maxLevel": w["MaxLevel"], "unlock": unlock,
                            "acquiredBy": None if launch else "challenge",
                            "image": wiki_image("Images/Guns/BOCW", name, image), "modes": modes})
        classes.append({"name": title, "weapons": weapons})
    # The Scythe (August 2022) came after the first tracker's last update:
    # the melee weapons share their challenges, so it takes the Mace's
    melee = classes[-1]["weapons"]
    mace = next(w for w in melee if w["name"] == "Mace")
    melee.append({**mace, "name": "Scythe", "image": wiki_image("Images/Guns/BOCW", "Scythe"),
                  "unlock": f"Multiplayer: {BOCW_UNLOCKS['Scythe']} Zombies: {BOCW_ZM_UNLOCKS['Scythe']}",
                  "modes": json.loads(json.dumps(mace["modes"]))})
    assert sum(len(c["weapons"]) for c in classes) == 64 and sum(w["launch"] for c in classes for w in c["weapons"]) == 29

    def steps(mode, gold, diamond, last, colors):
        art = lambda name: wiki_image(f"Images/Camos/BOCW/{mode}", name)
        return {"steps": [
            {"name": gold, "unlock": "weapon", "colors": colors[0], "image": art(gold)},
            {"name": diamond, "unlock": "category", "colors": colors[1], "image": art(diamond)},
            {"name": last, "unlock": "mode", "colors": colors[2], "image": art(last)},
        ]}
    emit("bocw", {"later": BOCW_LATER, "modes": {
        "multiplayer": steps("multiplayer", "Gold", "Diamond", "DM Ultra", [GOLD, ["#BFE6FF", "#FFFFFF", "#6FA8D6"], ["#7A4DFF", "#FF5AC8", "#35E0D0"]]),
        "zombies": steps("zombies", "Golden Viper", "Plague Diamond", "Dark Aether",
                         [["#D9B44A", "#FFF1B8", "#7A5A10"], ["#B45CFF", "#F0C6FF", "#4A1A7A"], ["#B02BFF", "#FF7A1A", "#2A0A4A"]]),
    }}, classes)


# ── Vanguard ─────────────────────────────────────────────────────────────
#
# Ten categories of ten camos per gun (five on launchers and melee), each a
# running count opening at a weapon level; the last three name attachments
# per weapon in Multiplayer. Gold (Golden Viper): every category. Diamond
# (Plague Diamond): Gold on as many of the class's weapons as it had at
# launch, any of them (AR 7, SMG 6...). Atomic (Dark Aether): Diamond in
# every class, so 38 weapons.
#
# The first tracker's roster, ranks, levels and counts held up (PC Gamer,
# PCGamesN, Sledgehammer's patch notes). Corrected here: the Combat Shield's
# Surgical ladder; Berserker is point blank kills and Reptilian is 5 kills
# without dying; "Chlorphyll"; Zombies' last Deadeye camo is Hemoglobin; the
# Marco 5, UGM-8 and M1916 unlocks.
#
# Season Five's EX1, BP50, RA 225, Lienna 57 and Valois Revolver came after
# the first tracker's last update. Nobody published their camo challenges
# (not the wiki, nor github.com/carlssonemil/vanguard, which says "Kills with
# Certain Attachments Equipped"). So each takes its class's newest weapon's
# categories, an assumption, and its three attachment categories (and the
# Valois Revolver's Zombies Survivalist, which Sledgehammer changed to melee
# kills) are tick boxes with no count, to be filled in from the game.

VG_LATER = ["Cooper Carbine", "Gorenko Anti-Tank Rifle", "Sawtooth", "Welgun", "Katana", "KG M40", "Whitley",
            "Armaguerra 43", "Ice Axe", "Nikita AVT", "M1916", "Sledgehammer", "Skål Crusher", "H4 Blixen",
            "Marco 5", "UGM-8", "Push Dagger", "Vargo-S",
            "EX1", "RA 225", "Valois Revolver", "BP50", "Lienna 57"]
# (class, weapon, the weapon whose categories it takes, picture, Multiplayer unlock, Zombies unlock)
VG_SEASON_FIVE = [
    ("Assault Rifles", "EX1", "Vargo-S", "ex1", "Get 15 Hipfire Kills while moving",
     "Get 100 Eliminations using Assault Rifles bought off walls"),
    ("Assault Rifles", "BP50", "Vargo-S", "bp50", "Get 15 ADS Kills with an Acog Optic Equipped",
     "Earn an Extermination medal (25 or more rapid kills) using Assault Rifles"),
    ("Submachine Guns", "RA 225", "Marco 5", "ra_225", "Get 15 Headshot Kills", "Use SMGs to eliminate 10 Sturmkriegers"),
    ("Light Machine Guns", "Lienna 57", "UGM-8", "lienna_57", "Get 15 Long Range Kills",
     "Get 500 Eliminations using LMGs in a single match"),
    ("Handguns", "Valois Revolver", "Machine Pistol", "valois_revolver", "Get 15 Melee Kills",
     "Get Eliminations using Pistols that have been Pack-a-Punched"),
]
VG_ATTACHMENT_CATEGORIES = ("Survivalist", "Mindgames", "Death Artist")
VG_NAMES = {"PPSH-41": "PPSh-41", "MP40": "MP-40", "Kar98K": "Kar98k"}
VG_CAMO_NAMES = {"Chlorphyll": "Chlorophyll"}
VG_CHALLENGES = {
    "Get Close Range Kills": "Get Point Blank Kills",
    "Get Kills without dying": "Get 5 kills without dying",
    "Get kills": "Get Eliminations",
    "Get 20 kills withought getting hit.": "Get 20 kills without getting hit.",
}
# Counted in times, not kills; every other number in a challenge is part of
# what it asks ("with 10 attachments", a barrel's length)
VG_TIMES = {"Get 5 kills without dying", "Destroy 3 Enemy Killstreaks in 1 game", "Get 10 rapid kills.",
            "Get 3 or more rapid Critical Kills.", "Get 20 or more consecutive kills without getting hit.",
            "Get 20 kills without getting hit.", "Get 5 or more kills with a single shot."}
VG_UNLOCKS = {
    "multiplayer": {"M1916": "Get 10 One Shot One Kill in a single match 15 times", "Marco 5": "Get 15 Hipfire Kills",
                    "UGM-8": "Get 15 Bullet Penetration Kills", "Sawtooth": "Get 5 kills on Stunned Enemies in a single match 15 times"},
    "zombies": {"Marco 5": "Get 25 kills using SMGs while Insta-Kill is active", "UGM-8": "Use LMGs to Eliminate 10 Sturmkriegers",
                "KG M40": "Get 5 rapid Critical Kills with Assault Rifles during 50 different Portal Objectives"},
}


@game("vanguard")
def vanguard():
    read = {mode: list_classes(load(f"{name}VanguardCamos.json"), VG_NAMES, VG_CAMO_NAMES, VG_CHALLENGES, site_image)
            for mode, name in (("multiplayer", "Multiplayer"), ("zombies", "Zombies"))}
    classes = []
    for ci, c in enumerate(read["multiplayer"]):
        weapons = []
        for wi, w in enumerate(c["weapons"]):
            z = read["zombies"][ci]["weapons"][wi]
            assert z["name"] == w["name"]
            launch = w["default"]
            assert launch or w["name"] in VG_LATER, w["name"]
            modes = {}
            for mode, source in (("multiplayer", w), ("zombies", z)):
                assert len(source["categories"]) in (5, 10), w["name"]
                for k in source["categories"]:
                    k["times"] = k["challenge"] in VG_TIMES
                    k["challenge"] = k["challenge"].replace("Barrekl", "Barrel")
                    if w["maxLevel"] <= 1:
                        k["level"] = None  # no weapon levels: every category is there from the start
                    if w["name"] == "Combat Shield" and mode == "multiplayer" and k["name"] == "Surgical":
                        for i, camo in enumerate(k["camos"]):
                            camo["amount"] = 5 * (i + 1)
                    if mode == "zombies" and k["name"] == "Deadeye":
                        assert k["camos"][9]["name"] == "Verdure"
                        k["camos"][9]["name"] = "Hemoglobin"
                        k["camos"][9]["image"] = SITE + "Images/Camos/Vanguard/Deadeye/Zombies/hemoglobin.png"
                    amounts = [x["amount"] for x in k["camos"]]
                    assert len(amounts) == 10 and amounts == sorted(amounts) and amounts[0] > 0, (w["name"], mode, k["name"], amounts)
                modes[mode] = source["categories"]
            if launch:
                unlock = f"Unlocked at level {w['level']}."
            else:
                mp = VG_UNLOCKS["multiplayer"].get(w["name"], w["challenge"]).rstrip(".")
                zm = re.sub(r"^In Zombies, ", "", VG_UNLOCKS["zombies"].get(w["name"], z["challenge"])).rstrip(".")
                zm = zm[:1].upper() + zm[1:]
                assert mp and zm and "Battle Pass" not in mp + zm, w["name"]
                unlock = f"Multiplayer: {mp}. Zombies: {zm}."
            weapons.append({"name": w["name"], "launch": launch, "maxLevel": max(1, w["maxLevel"]), "unlock": unlock,
                            "acquiredBy": None if launch else "challenge", "image": w["image"], "modes": modes})
        classes.append({"name": c["name"], "weapons": weapons})
    assert sum(w["launch"] for c in classes for w in c["weapons"]) == 38
    for class_name, name, like, picture, mp, zm in VG_SEASON_FIVE:
        weapons = next(c["weapons"] for c in classes if c["name"] == class_name)
        model = json.loads(json.dumps(next(w for w in weapons if w["name"] == like)))
        for mode, categories in model["modes"].items():
            for k in categories:
                unknown = (mode == "multiplayer" and k["name"] in VG_ATTACHMENT_CATEGORIES) or \
                          (mode == "zombies" and name == "Valois Revolver" and k["name"] == "Survivalist")
                if unknown:
                    for camo in k["camos"]:
                        camo["amount"] = 0
        file = ROOT / "Images/Guns/Vanguard" / f"{picture}.png"
        weapons.append({**model, "name": name, "launch": False, "unlock": f"Multiplayer: {mp}. Zombies: {zm}.",
                        "acquiredBy": "challenge", "image": f"{SITE}Images/Guns/Vanguard/{picture}.png" if file.exists() else None})
    assert sum(len(c["weapons"]) for c in classes) == 61

    def steps(gold, diamond, last, colors):
        art = lambda name: wiki_image("Images/Camos/Vanguard/Mastery", name)
        return {"steps": [
            {"name": gold, "unlock": "weapon", "colors": colors[0], "image": art(gold)},
            {"name": diamond, "unlock": "category", "colors": colors[1], "image": art(diamond)},
            {"name": last, "unlock": "mode", "colors": colors[2], "image": art(last)},
        ]}
    emit("vanguard", {"later": VG_LATER, "modes": {
        "multiplayer": steps("Gold", "Diamond", "Atomic", [GOLD, ["#BFE6FF", "#FFFFFF", "#6FA8D6"], ["#3DFF8A", "#C8FF3D", "#0F6B3A"]]),
        "zombies": steps("Golden Viper", "Plague Diamond", "Dark Aether",
                         [["#D9B44A", "#FFF1B8", "#7A5A10"], ["#B45CFF", "#F0C6FF", "#4A1A7A"], ["#B02BFF", "#FF7A1A", "#2A0A4A"]]),
    }}, classes)


# ── Black Ops III ────────────────────────────────────────────────────────
#
# From the Call of Duty Wiki's camo table ("Weapon Camouflage/Call of Duty:
# Black Ops III", read 2026-12-06; Tools/games/research/wiki/bo3_camos.md),
# with the roster and ranks from bosslobbies.com's weapon list
# (Tools/games/research/bo3.md). Built like Black Ops II: the first nine
# camos are one count (headshots, one-shot kills, scorestreaks destroyed or
# kills, by class), the last five open with Policia and are done in any
# order. Gold is all fourteen; Diamond is Gold on the class's launch weapons
# (the Black Market guns aren't needed); Dark Matter is Diamond in every
# class, so the 31 launch weapons.
#
# Zombies has no Gold or Diamond: four kill-count camos per weapon, launch
# weapons only (the wiki: Zombies camos don't apply to post-release
# weapons), in a mode of its own with no Mastery camos (`stepCount` 0).
#
# Max levels are the last attachment's weapon level on the wiki's weapon
# pages (KN-44: Rapid Fire at 18), by class.

BO3_CAMOS = ["Jungle Tech", "Ash", "Flectarn", "Heat Stroke", "Snow Job", "Dante", "Integer", "6 Speed", "Policia",
             "Ardent", "Burnt", "Bliss", "Battle", "Chameleon"]
BO3_KILLS = [10, 20, 40, 60, 80, 100, 120, 160, 200]
BO3_ZOMBIES = ["Contagious", "Fear", "WMD", "Red Hex"]
BO3_GUN_FIVE = [("Get {0} kills with no attachments.", 50), ("Get {0} kills with an optic and 5 attachments.", 50),
                ("Get {0} Double Kill medals with both kills from this weapon.", 5),
                ("Get {0} Bloodthirsty medals with every kill from this weapon.", 5)]
REVENGE10 = ("Get {0} Revenge medals.", 10)
LONGSHOT10 = ("Get {0} Longshot medals.", 10)


def bo3_set(first, ladder, five):
    return (first, ladder, five)


BO3_HS = lambda ardent: bo3_set("Get {0} Headshot medals.", HEADSHOT_LADDER, [ardent] + BO3_GUN_FIVE)
BO3_OSOK = lambda ardent: bo3_set("Get {0} One Shot, One Kill medals.", HEADSHOT_LADDER, [ardent] + BO3_GUN_FIVE)
BO3_LAUNCHER = lambda ardent: bo3_set("Destroy {0} scorestreaks.", HEADSHOT_LADDER, [
    ardent, ("Destroy 5 scorestreaks in a single game.", 1), ("Destroy 2 scorestreaks rapidly.", 1),
    ("Destroy {0} Talons or Cerberus.", 5), ("Destroy {0} Guardians, Hardened Sentries or Power Cores.", 10)])
BO3_MELEE = bo3_set("Get {0} kills.", BO3_KILLS, [
    ("Get {0} Backstabber medals.", 10), ("Get {0} Survivor medals.", 5), ("Get {0} Revenge medals.", 5),
    ("Get {0} Backfire medals.", 5), ("Get {0} Bloodthirsty medals with every kill from this weapon.", 5)])
BO3_SPECIAL = bo3_set("Get {0} kills.", BO3_KILLS, [
    LONGSHOT10, ("Get {0} Survivor medals.", 50), ("Get {0} Revenge medals.", 50),
    ("Get {0} Double Kill medals with both kills from this weapon.", 5),
    ("Get {0} Bloodthirsty medals with every kill from this weapon.", 5)])
# The wiki gives no Ardent for the MAX-GL: a tick box
BO3_MAXGL = bo3_set("Get {0} kills.", BO3_KILLS, [
    ("Complete the Ardent challenge (the wiki doesn't list it for the MAX-GL).", None),
    ("Destroy {0} scorestreaks.", 10), ("Get {0} Revenge medals.", 5),
    ("Get {0} Double Kill medals with both kills from this weapon.", 5), ("Get {0} Survivor medals.", 5)])
BO3_DIRECT = ("Get {0} direct-hit infantry kills.", 10)

# Zombies kills per class (XM-53; Snipers and Pistols; SMGs and Shotguns; ARs and LMGs)
BO3_ZM_XM53 = [25, 50, 100, 200]
BO3_ZM_LIGHT = [50, 100, 200, 400]
BO3_ZM_MID = [80, 250, 500, 900]
BO3_ZM_HEAVY = [100, 300, 600, 1000]

BLACK_MARKET = "From the Black Market (supply drops)."
# (class, its fourteen, max level, Zombies ladder, [(weapon, picture, rank or None for Black Market)])
BO3 = [
    ("SMGs", BO3_HS(REVENGE10), 16, BO3_ZM_MID, [
        ("Kuda", "kuda", 1), ("VMP", "vmp", 1), ("Weevil", "weevil", 4), ("Vesper", "vesper", 19), ("Pharo", "pharo", 31),
        ("Razorback", "razorback", 46), ("HG 40", "hg-40", None), ("DIY 11 Renovator", "diy-11-renovator", None),
        ("HLX 4", "hlx-4", None), ("PPSh-41", "ppsh-41", None), ("AK-74u", "ak-74u", None), ("XMC", "xmc", None),
        ("Sten", "sten", None)]),
    ("Assault Rifles", BO3_HS(LONGSHOT10), 18, BO3_ZM_HEAVY, [
        ("KN-44", "kn-44", 1), ("XR-2", "xr-2", 1), ("HVK-30", "hvk-30", 2), ("ICR-1", "icr-1", 16),
        ("Man-O-War", "man-o-war", 28), ("Sheiva", "sheiva", 43), ("M8A7", "m8a7", 55), ("MX Garand", "mx-garand", None),
        ("FFAR", "ffar", None), ("Peacekeeper MK2", "peacekeeper-mk2", None), ("M16", "m16", None),
        ("LV8 Basilisk", "lv8-basilisk", None), ("Galil", "galil", None), ("KVK-99", "kvk-99", None), ("M14", "m14", None)]),
    ("Shotguns", BO3_OSOK(REVENGE10), 12, BO3_ZM_MID, [
        ("KRM-262", "krm-262", 1), ("205 Brecci", "205-brecci", 1), ("Haymaker 12", "haymaker-12", 10),
        ("Argus", "argus", 37), ("Banshii", "banshii", None), ("Olympia", "olympia", None)]),
    ("LMGs", BO3_HS(REVENGE10), 16, BO3_ZM_HEAVY, [
        ("BRM", "brm", 1), ("Dingo", "dingo", 1), ("Gorgon", "gorgon", 7), ("48 Dredge", "48-dredge", 34),
        ("R70 Ajax", "r70-ajax", None), ("RPK", "rpk", None)]),
    ("Sniper Rifles", BO3_OSOK(LONGSHOT10), 12, BO3_ZM_LIGHT, [
        ("Drakon", "drakon", 1), ("Locus", "locus", 1), ("P-06", "p-06", 25), ("SVG-100", "svg-100", 52),
        ("RSA Interdiction", "rsa-interdiction", None), ("DBSR-50", "dbsr-50", None), ("Dragoon", "dragoon", None),
        ("XPR-50", "xpr-50", None)]),
    ("Pistols", BO3_HS(LONGSHOT10), 12, BO3_ZM_LIGHT, [
        ("MR6", "mr6", 1), ("RK5", "rk5", 22), ("L-CAR 9", "l-car-9", 49), ("Marshal 16", "marshal-16", None),
        ("Rift E9", "rift-e9", None), ("1911", "1911", None)]),
    ("Launchers", None, 5, None, [
        ("XM-53", "xm-53", 1, BO3_LAUNCHER(BO3_DIRECT), BO3_ZM_XM53),
        ("BlackCell", "blackcell", 13, BO3_LAUNCHER(("Destroy {0} scorestreaks within 20 seconds of their deployment.", 5))),
        ("L4 Siege", "l4-siege", None, BO3_LAUNCHER(BO3_DIRECT)), ("MAX-GL", "max-gl", None, BO3_MAXGL)]),
    ("Specials", BO3_SPECIAL, 5, None, [
        ("NX ShadowClaw", "nx-shadowclaw", None), ("D13 Sector", "d13-sector", None),
        ("Ballistic Knife", "ballistic-knife", None)]),
    ("Melee", BO3_MELEE, 1, None, [("Combat Knife", "combat-knife", 1)] + [(n, slug(n), None) for n in (
        "Brass Knuckles", "Butterfly Knife", "Wrench", "Iron Jim", "Fury's Song", "MVP", "Carver", "Malice",
        "Path of Sorrows", "Nightbreaker", "Buzz Cut", "Nunchucks", "Prizefighters", "Ace of Spades", "L3FT-E",
        "Raven's Eye", "Skull Splitter", "Slash N' Burn", "Enforcer", "Bushwhacker")]),
]


@game("bo3")
def bo3():
    camo_image = lambda name: SITE + "Images/Camos/BO3/" + slug(name) + ".png"
    classes = []
    for class_name, shared, class_max, zm_ladder, weapons in BO3:
        entries = []
        for weapon in weapons:
            name, picture, rank = weapon[:3]
            first, ladder, five = weapon[3] if len(weapon) > 3 else shared
            zombies = weapon[4] if len(weapon) > 4 else zm_ladder
            assert (ROOT / "Images/BO3" / f"{picture}.png").exists(), picture
            launch = rank is not None
            entries.append({
                "name": name, "launch": launch, "maxLevel": max(1, class_max),
                "unlock": ("Available from the start." if rank == 1 else f"Unlocked at level {rank}.") if launch else BLACK_MARKET,
                "acquiredBy": None if launch else "challenge",
                "image": f"{SITE}Images/BO3/{picture}.png",
                "modes": {"multiplayer": [
                    {"challenge": first, "base": 0,
                     "camos": [{"name": BO3_CAMOS[i], "amount": n, "image": camo_image(BO3_CAMOS[i])}
                               for i, n in enumerate(ladder)]},
                    {"challenge": "", "base": 9, "counted": False, "after": 8,
                     "camos": [{"name": BO3_CAMOS[9 + i], "amount": n, "challenge": text,
                                "text": text.replace("{0}", f"{n:,}") if n else text,
                                "image": camo_image(BO3_CAMOS[9 + i])}
                               for i, (text, n) in enumerate(five)]},
                ]} | ({"zombies": [{"challenge": "Get {0} kills.", "base": 0,
                                    "camos": [{"name": camo, "amount": n, "image": camo_image(camo)}
                                              for camo, n in zip(BO3_ZOMBIES, zombies)]}]}
                      if launch and zombies else {}),
            })
        classes.append({"name": class_name, "weapons": entries})
    assert sum(len(c["weapons"]) for c in classes) == 82
    assert sum(w["launch"] for c in classes for w in c["weapons"]) == 31
    emit("bo3", {"modes": {"multiplayer": {"steps": [
        {"name": "Gold", "unlock": "weapon", "colors": GOLD, "image": camo_image("Gold")},
        {"name": "Diamond", "unlock": "category", "colors": ["#BFE6FF", "#FFFFFF", "#6FA8D6"], "image": camo_image("Diamond")},
        {"name": "Dark Matter", "unlock": "mode", "colors": ["#2A0A4A", "#B45CFF", "#0B0B14"], "image": camo_image("Dark Matter")},
    ]}, "zombies": {"own": True, "steps": []}}}, classes)


# ── Black Ops 4 ──────────────────────────────────────────────────────────
#
# Three grinds of their own (Tools/games/research/bo4.md and wiki/bo4_camos.md):
# Multiplayer, Zombies and Blackout each have 9 Performance and 5
# Technical camos, then Gold (all fourteen), Diamond (Gold on the class's
# launch weapons) and Dark Matter (Diamond in every class). Each mode lists
# only its own guns (`own`): Zombies has the Hitchcock M9, Escargot, M1927,
# Welling, Trebuchet and Bowie Knife; Blackout the MP-40, Essex and
# Zweihänder; only Multiplayer has the melee weapons.
#
# Multiplayer's Performance counts are the wiki's (headshot medals, one-shot
# kills, one-hit shotgun kills, scorestreaks destroyed: 5 to 100, one count);
# the Technical ones bosslobbies.com's, open once Red Tiger is done, in any
# order. Melee and Specials take kills at double (one source); their
# Technical camos are tick boxes, as nobody published them.
#
# Zombies' counts are Zombacus's (the wiki leaves them blank; see
# BO4_ZM_PATTERNS), the Technical five open after Green Tiger. Blackout's camos are bought with Paint Cans in any order
# (Treyarch), each a tick with its cost.
#
# Max levels: the wiki's highest attachment level per class where it gives
# one (ICR-7 14, AN-94 17, Swordfish 17, VMP 16, Locus 12, Argus 12). Approximate.

BO4_PERF = ["Hunt", "Patrol", "Panther", "Monsoon", "Agitator", "URD", "Bengal", "Massacre", "Red Tiger"]
BO4_TECH = ["Roller Rink", "Mother of Pearl", "Purple Hex", "Penthouse", "Spectrum"]
BO4_ZM_PERF = ["Overgrowth", "Tundra", "Rend", "Tropic", "Roil", "Mangrove", "Clash", "Dune", "Green Tiger"]
BO4_ZM_TECH = ["Gutter Ball", "Spore", "Red Hex Redux", "Emerald UG", "Silverfish"]
BO4_BLK_PERF = ["Grassland", "Desert Fox", "Coral Panther", "Radar", "Roll", "Urban", "Platoon", "Frost", "Blue Tiger"]
BO4_BLK_TECH = ["Fast Times", "Red Oyster", "Stealth Hex", "Yacht Club", "Infiltrator"]
BO4_BLK_COST = [5, 5, 10, 10, 10, 15, 15, 25, 25] + [30] * 5
BO4_KILLS = [10, 20, 30, 40, 60, 80, 100, 150, 200]
BO4_GUN_TECH = lambda medal: [(f"Get {{0}} {medal} medals.", 10), ("Get {0} kills with no attachments.", 50),
                              ("Get {0} kills with an optic and 5 attachments.", 50), ("Get {0} Double Kill medals.", 5),
                              ("Get 5 kills without dying, {0} times.", 5)]
BO4_TICKS = [(None, None)] * 5

# Zombies, from Zombacus's BO4 Zombies tracker (zombacus.com/camotracker/
# bo4-zombies, read 2026-12-06): the nine Performance camos are one count of
# headshot kills (kills for shotguns, the launcher, knives and specials);
# the five Technical ones each their own.
_HS_BIG = ("Get {0} headshot kills.", [100, 300, 600, 900, 1200, 1600, 2200, 2800, 3600])
_HS_MID = ("Get {0} headshot kills.", [50, 150, 300, 450, 600, 800, 1100, 1400, 1800])
_HS_SNIPER = ("Get {0} headshot kills.", [25, 50, 150, 250, 400, 600, 800, 1000, 1200])
_HS_PISTOL = ("Get {0} headshot kills.", [50, 100, 300, 500, 800, 1200, 1600, 2000, 2400])


def _tech(n, kind, heavy, mini, last=None):
    second, third = (("Get {0} kills with no attachments.", "Get {0} kills with an optic and 5 attachments.") if kind == "att"
                     else ("Get {0} kills with no Perks.", "Get {0} kills with 4 Perks."))
    return [("Get {0} kills while it's Pack-a-Punched.", n), (second, n), (third, n),
            ("Get {0} Heavy Zombie kills.", heavy), last or ("Get {0} Mini-Boss Zombie kills.", mini)]


BO4_ZM_PATTERNS = {
    0: (_HS_BIG, _tech(2000, "att", 50, 10)),
    1: (_HS_MID, _tech(1000, "perk", 25, 5)),
    2: (_HS_MID, _tech(1000, "att", 25, 5)),
    3: (_HS_BIG, _tech(2000, "perk", 50, 10)),
    4: (_HS_BIG, _tech(2000, "perk", 500, 10)[:3] + [("Get {0} Vermin kills.", 500), ("Get {0} Mini-Boss Zombie kills.", 10)]),
    5: (_HS_SNIPER, _tech(750, "att", 25, 5)),
    6: (_HS_PISTOL, _tech(1500, "att", 50, 10)),
    7: (("Get {0} kills.", [50, 100, 150, 200, 300, 400, 600, 800, 1000]),
        [("Get {0} kills during Insta-Kill.", 500), ("Get {0} crawler kills.", 500), ("Get {0} kills with 4 Perks.", 500),
         ("Get {0} electric kills with Pop Shocks.", 500), ("Get {0} Heavy Zombie kills.", 25)]),
    8: (_HS_PISTOL, _tech(1500, "perk", 50, 10)),
    9: (("Get {0} kills.", [200, 400, 600, 900, 1200, 1800, 2400, 3600, 4800]), _tech(1500, "perk", 50, 10)),
    10: (("Get {0} kills.", [100, 200, 300, 450, 600, 900, 1200, 1800, 2400]), _tech(750, "att", 25, 5)),
    11: (("Get {0} kills.", [25, 50, 150, 250, 400, 600, 800, 1000, 1200]), _tech(750, "perk", 25, 5)),
    12: (("Get {0} kills.", [200, 400, 600, 900, 1200, 1800, 2400, 3600, 4800]), _tech(1500, "att", 50, 10)),
    13: (("Get {0} kills.", [25, 50, 75, 100, 150, 200, 300, 400, 500]),
         [("Get {0} kills during Insta-Kill.", 250), ("Get {0} crawler kills.", 250), ("Get {0} kills with 4 Perks.", 250),
          ("Get {0} kills with no Perks.", 250), ("Get {0} Heavy Zombie kills.", 15)]),
}
BO4_ZM_OF = {
    "ICR-7": 0, "Maddox RFB": 0, "KN-57": 0, "Hitchcock M9": 1, "Rampart 17": 2, "VAPR-XKG": 0, "Grav": 1, "SWAT RFT": 2,
    "Peacekeeper MK2": 2, "AN-94": 2, "DoubleCross": 2, "Escargot": 3, "MX9": 0, "Spitfire": 0, "Saug 9mm": 0, "GKS": 0,
    "Cordite": 2, "M1927": 4, "Daemon 3XB": 2, "MP-40": 1, "Switchblade X9": 2, "MicroMG 9mm": 2, "VMP": 2, "Swordfish": 0,
    "Essex Model 07": 3, "ABR 223": 2, "Auger DMR": 0, "S6 Stingray": 2, "M16": 2, "Titan": 0, "Hades": 2, "VKM 750": 2,
    "Zweihänder": 1, "Tigershark": 2, "SDM": 5, "Paladin HB50": 5, "Koshka": 6, "Outlaw": 5, "Vendetta": 5, "Locus": 5,
    "Havelina AA50": 5, "Bowie Knife": 7, "Welling": 8, "Mozu": 6, "M1897 Trebuchet": 9, "Strife": 6, "RK 7 Garrison": 6,
    "SG12": 10, "Hellion Salvo": 11, "MOG 12": 12, "KAP 45": 5, "Rampage": 10, "Ballistic Knife": 13, "Argus": 10,
    "Reaver C86": 13,
}

# (class, MP ladder challenge, MP technical, max level, [(weapon, picture, launch, modes, how it came)])
# How it came: BO4 had no supply drops. Its new guns were Contraband tier
# rewards (free, by playing an operation) or Black Market items (Reserve
# cases, or a weapon bribe), per each gun's page on the Call of Duty wiki
# (December 2026). Rampage, VMP, Havelina, Argus, M16, Peacekeeper, Locus
# and the Ballistic Knife follow the Black Market rule without a page saying
# so outright.
MP, ZM, BLK = "multiplayer", "zombies", "blackout"
ALL = (MP, ZM, BLK)
BO4 = [
    ("Assault Rifles", ("Get {0} Headshot medals.", HEADSHOT_LADDER), BO4_GUN_TECH("Longshot"), 17, [
        ("ICR-7", "icr-7", True, ALL), ("Maddox RFB", "maddox-rfb", True, ALL), ("KN-57", "kn-57", True, ALL),
        ("Rampart 17", "rampart-17", True, ALL), ("VAPR-XKG", "vapr-xkg", True, ALL),
        ("Hitchcock M9", "hitchcock-m9", True, (ZM,), "A Zombies weapon."),
        ("Grav", "grav", False, ALL, "In Blackout from launch; Zombies from January 2019; Multiplayer from the Days of Summer community challenge (June 2019)."),
        ("SWAT RFT", "swat-rft", False, ALL, "Contraband tier 100 in Operation Absolute Zero (December 2018)."),
        ("Peacekeeper MK2", "peacekeeper-mk2", False, ALL, "From the Black Market: Reserves or a weapon bribe (June 2019)."),
        ("AN-94", "an-94", False, ALL, "From the Black Market: Reserves or a weapon bribe (Operation Dark Divide, September 2019)."),
        ("DoubleCross", "doublecross", False, ALL, "From the Black Market: Reserves or a weapon bribe (Operation Dark Divide, September 2019).")]),
    ("SMGs", ("Get {0} Headshot medals.", HEADSHOT_LADDER), BO4_GUN_TECH("Revenge"), 16, [
        ("MX9", "mx9", True, ALL), ("Spitfire", "spitfire", True, ALL), ("Saug 9mm", "saug-9mm", True, ALL),
        ("GKS", "gks", True, ALL), ("Cordite", "cordite", True, ALL),
        ("Escargot", "escargot", True, (ZM,), "A Zombies weapon."), ("M1927", "m1927", True, (ZM,), "A Zombies weapon."),
        ("MP-40", "mp-40", True, (ZM, BLK), "A Zombies and Blackout weapon."),
        ("Daemon 3XB", "daemon-3xb", False, ALL, "Contraband tier 50 in Operation Absolute Zero (December 2018)."),
        ("Switchblade X9", "switchblade-x9", False, ALL, "Contraband tier 100 in Operation Grand Heist (2019)."),
        ("VMP", "vmp", False, ALL, "From the Black Market: Reserves or a weapon bribe (Operation Dark Divide, September 2019)."),
        ("MicroMG 9mm", "micromg-9mm", False, ALL, "From the Black Market: Reserves or a weapon bribe (Operation Dark Divide, September 2019).")]),
    ("Tactical Rifles", ("Get {0} Headshot medals.", HEADSHOT_LADDER), BO4_GUN_TECH("Longshot"), 17, [
        ("Swordfish", "swordfish", True, ALL), ("ABR 223", "abr-223", True, ALL), ("Auger DMR", "auger-dmr", True, ALL),
        ("Essex Model 07", "essex-model-07", True, (ZM, BLK), "A Zombies and Blackout weapon."),
        ("S6 Stingray", "s6-stingray", False, ALL, "From the Black Market: Reserves or a weapon bribe (Days of Summer, June 2019)."),
        ("M16", "m16", False, ALL, "From the Black Market: Reserves or a weapon bribe (Operation Apocalypse Z, 2019).")]),
    ("LMGs", ("Get {0} Headshot medals.", HEADSHOT_LADDER), BO4_GUN_TECH("Revenge"), 17, [
        ("Titan", "titan", True, ALL), ("Hades", "hades", True, ALL), ("VKM 750", "vkm-750", True, ALL),
        ("Zweihänder", "zweihander", True, (ZM, BLK), "A Zombies and Blackout weapon."),
        ("Tigershark", "tigershark", False, ALL, "Contraband tier 50 in Operation Spectre Rising (April 2019).")]),
    ("Sniper Rifles", ("Get {0} One Shot, One Kill medals.", HEADSHOT_LADDER), BO4_GUN_TECH("Longshot"), 12, [
        ("Paladin HB50", "paladin-hb50", True, ALL), ("Koshka", "koshka", True, ALL), ("Outlaw", "outlaw", True, ALL),
        ("SDM", "sdm", True, ALL),
        ("Vendetta", "vendetta", False, ALL, "Contraband tier 50 in Days of Summer (June 2019)."),
        ("Locus", "locus", False, ALL, "From the Black Market: Reserves or a weapon bribe (Days of Summer, June 2019)."),
        ("Havelina AA50", "havelina-aa50", False, ALL, "From the Black Market: Reserves or a weapon bribe (Operation Apocalypse Z, 2019).")]),
    ("Pistols", ("Get {0} Headshot medals.", HEADSHOT_LADDER), BO4_GUN_TECH("Longshot"), 12, [
        ("Strife", "strife", True, ALL), ("RK 7 Garrison", "rk-7-garrison", True, ALL), ("Mozu", "mozu", True, ALL),
        ("Welling", "welling", True, (ZM,), "A Zombies weapon."),
        ("KAP 45", "kap-45", False, ALL, "Tier 25 of the Barbarians event (January 2019), or a Black Market weapon bribe.")]),
    ("Shotguns", ("Get {0} one-hit kills.", HEADSHOT_LADDER), BO4_GUN_TECH("Revenge"), 12, [
        ("MOG 12", "mog-12", True, ALL), ("SG12", "sg12", True, ALL),
        ("M1897 Trebuchet", "m1897-trebuchet", True, (ZM,), "A Zombies weapon."),
        ("Rampage", "rampage", False, ALL, "From the Black Market: Reserves or a weapon bribe (Operation Grand Heist, 2019)."),
        ("Argus", "argus", False, ALL, "From the Black Market: Reserves or a weapon bribe (Operation Apocalypse Z, July 2019).")]),
    ("Launchers", ("Destroy {0} scorestreaks.", HEADSHOT_LADDER), [
        ("Get {0} direct-hit kills.", 10), ("Destroy 5 scorestreaks in one game.", 1), ("Destroy 2 scorestreaks rapidly.", 1),
        ("Destroy {0} Sentries, Mantises, Sniper's Nests, Attack Choppers or Gunships.", 5),
        ("Destroy {0} Razor Wire, Barricades or Tac-Deploys.", 25)], 5, [
        ("Hellion Salvo", "hellion-salvo", True, ALL)]),
    ("Specials", ("Get {0} kills.", BO4_KILLS), BO4_TICKS, 5, [
        ("Ballistic Knife", "ballistic-knife", False, (MP, ZM), "From the Black Market: Reserves or a weapon bribe (Days of Summer, June 2019)."),
        ("Reaver C86", "reaver-c86", False, (MP, ZM), "From the Black Market (Operation Apocalypse Z, July 2019).")]),
    ("Melee", ("Get {0} kills.", BO4_KILLS), BO4_TICKS, 1, [
        ("Combat Knife", None, True, (MP,)), ("Bowie Knife", "bowie-knife", True, (ZM,), "A Zombies weapon.")]),
]


@game("bo4")
def bo4():
    camo_image = lambda name: (SITE + "Images/Camos/BO4/" + slug(name) + ".png"
                               if (ROOT / "Images/Camos/BO4" / f"{slug(name)}.png").exists() else None)
    classes = []
    for class_name, (first, ladder), tech, class_max, weapons in BO4:
        entries = []
        for weapon in weapons:
            name, picture, launch, modes = weapon[:4]
            how = weapon[4] if len(weapon) > 4 else None
            image = f"{SITE}Images/BO4/{picture}.png" if picture and (ROOT / "Images/BO4" / f"{picture}.png").exists() else None
            camo_modes = {}
            if MP in modes:
                camo_modes[MP] = [
                    {"challenge": first, "base": 0,
                     "camos": [{"name": BO4_PERF[i], "amount": n, "image": camo_image(BO4_PERF[i])} for i, n in enumerate(ladder)]},
                    {"challenge": "", "base": 9, "counted": False, "after": 8,
                     "camos": [{"name": BO4_TECH[i], "amount": n, "challenge": text or "",
                                "text": text.replace("{0}", f"{n:,}") if text else None, "image": camo_image(BO4_TECH[i])}
                               for i, (text, n) in enumerate(tech)]},
                ]
            if ZM in modes:
                (zm_first, zm_ladder), zm_tech = BO4_ZM_PATTERNS[BO4_ZM_OF[name]]
                camo_modes[ZM] = [
                    {"challenge": zm_first, "base": 0,
                     "camos": [{"name": c, "amount": n, "image": camo_image(c)} for c, n in zip(BO4_ZM_PERF, zm_ladder)]},
                    {"challenge": "", "base": 9, "counted": False, "after": 8,
                     "camos": [{"name": c, "amount": n, "challenge": text, "text": text.replace("{0}", f"{n:,}"),
                                "image": camo_image(c)} for c, (text, n) in zip(BO4_ZM_TECH, zm_tech)]},
                ]
            if BLK in modes:
                # A section of its own lets each be bought in any order
                camo_modes[BLK] = [{"name": "Armory", "challenge": "", "base": 0, "counted": False, "times": True, "camos": [
                    {"name": c, "amount": 1, "challenge": "Unlock in the Armory.",
                     "text": f"Unlock in the Armory for {cost} Paint Cans.", "image": camo_image(c)}
                    for c, cost in zip(BO4_BLK_PERF + BO4_BLK_TECH, BO4_BLK_COST)]}]
            entries.append({
                "name": name, "launch": launch, "maxLevel": max(1, class_max),
                "unlock": how or "Available at launch.",
                "acquiredBy": None if launch and not how else "challenge",
                "image": image, "modes": camo_modes,
            })
        classes.append({"name": class_name, "weapons": entries})
    assert sum(1 for c in classes for w in c["weapons"] if w["launch"] and MP in w["modes"]) == 27

    def steps(by_class=None, needed=None):
        diamond = {"name": "Diamond", "unlock": "category", "colors": ["#BFE6FF", "#FFFFFF", "#6FA8D6"], "image": camo_image("Diamond")}
        dark = {"name": "Dark Matter", "unlock": "mode", "colors": ["#2A0A4A", "#B45CFF", "#0B0B14"], "image": camo_image("Dark Matter")}
        if by_class:
            diamond["neededByClass"] = by_class
            dark["needed"] = needed
        return {"own": True, "steps": [
            {"name": "Gold", "unlock": "weapon", "colors": GOLD, "image": camo_image("Gold")}, diamond, dark]}
    # Blackout's camos came on 31 January 2019, and its Mastery counts the
    # 33 guns it had then (a guide's breakdown, 7 x 270 Paint Cans for the
    # Assault Rifles...): the launch guns, the Grav, and the SWAT RFT, Daemon
    # 3XB and KAP 45 added since. Later guns aren't needed.
    blackout = {"Assault Rifles": 7, "SMGs": 7, "Tactical Rifles": 4, "LMGs": 4, "Sniper Rifles": 4,
                "Pistols": 4, "Shotguns": 2, "Launchers": 1}
    emit("bo4", {"modes": {MP: steps(), ZM: steps(), BLK: steps(blackout, sum(blackout.values()))}}, classes)


def main():
    for name in sys.argv[1:] or GAMES:
        GAMES[name]()


if __name__ == "__main__":
    main()
