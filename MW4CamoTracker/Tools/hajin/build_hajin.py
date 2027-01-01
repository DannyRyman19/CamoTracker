"""Builds MW4CamoTracker/Resources/hajin.json from the official Tac Map markers
(markers.json) plus our own write-ups and guide tables below."""
import os, json, math, re, sys

# python3 Tools/hajin/build_hajin.py [markers.json] [out.json]; defaults build
# the bundled guide from the saved Activision Tac Map markers
_HERE = os.path.dirname(os.path.abspath(__file__))
MARKERS = sys.argv[1] if len(sys.argv) > 1 else os.path.join(_HERE, "markers.json")
OUT = sys.argv[2] if len(sys.argv) > 2 else os.path.join(_HERE, "..", "..", "Resources", "hajin.json")
CROP = (750, 740, 2660)  # x0, y0, side in the 4096 px official map
# A newer map picture over the air (iOS 1.0.13 and Android 1.0.7 on; older
# versions keep the bundled one). Make it with make_map.py; None = bundled
MAP_IMAGE_URL = None

CATS = [
    # id, name, SF Symbol, hex colour, source categories, shown by default
    ("area", "Areas", "map.fill", "#FFFFFF", ["poiLabel"], True),
    ("place", "Places", "mappin", "#C9D1D9", ["poiLabelSecondary"], True),
    ("fortress", "Fortresses", "building.columns.fill", "#E5484D", ["dmz_fortress_"], True),
    ("compound", "Compounds", "shield.lefthalf.filled", "#F76B15", ["dmz_compound"], True),
    ("lieutenant", "Lieutenant Towers", "binoculars.fill", "#FFC53D", ["dmz_lieutenantHunt"], True),
    ("uav", "UAV Towers", "antenna.radiowaves.left.and.right", "#3DD68C", ["dmz_uavTower"], True),
    ("key", "Key Rooms", "key.fill", "#FFD60A", [], True),
    ("cache", "Ammo & Armor Caches", "shippingbox.fill", "#70B8FF", ["dmz_ammoCache"], False),
    ("clinic", "Clinics", "cross.case.fill", "#FF8DCC", ["dmz_clinic"], False),
    ("fire", "Fire Stations", "flame.fill", "#FF977D", ["dmz_fireStation"], False),
    ("police", "Police Stations", "light.beacon.max.fill", "#9EB1FF", ["dmz_policeStation"], False),
    ("gas", "Gas Stations", "fuelpump.fill", "#B5B3AD", ["dmz_gasStation"], False),
    ("marine", "Marine Gas Stations", "sailboat.fill", "#7CE2FE", ["dmz_marineGasStation"], False),
    # community layers (codex_map.json); the source names are dmzcodex layers
    ("boss", "Boss Spawns", "exclamationmark.shield.fill", "#FF6369", [], True),
    ("exfil", "Exfils", "arrow.up.circle.fill", "#00E5A0", ["exfils"], True),
    ("spawn", "Player Spawns", "figure.walk", "#B197FC", ["player-spawns"], False),
    ("safe", "Safes", "lock.square.fill", "#D4A72C", ["safes"], False),
    ("hidden", "Hidden Caches", "archivebox.fill", "#C08532", ["hidden-caches"], False),
    ("supply", "Lost Supply Drops", "shippingbox.circle.fill", "#86EAD4", ["lost-supply-drops"], False),
    ("loot", "Loot Spots", "bag.fill", "#FFB224", ["loot-rockets", "loot-bags", "dead-corpses", "military-boxes",
                                                    "medicine-cabinets", "pc-cases", "dressers", "refrigerators"], False),
    ("deaddrop", "Dead Drops", "tray.and.arrow.down.fill", "#D19DFF", ["dead-drops"], False),
    ("sam", "SAM Sites", "scope", "#E54D2E", ["sam-sites"], False),
    ("radiation", "Radiation Zones", "exclamationmark.triangle.fill", "#BDEE63", ["radiation-zones"], False),
    ("decon", "Decontamination", "shower.fill", "#99D52A", ["decontamination-stations"], False),
    ("bounty", "Bounty Stations", "dollarsign.circle.fill", "#F1A10D", ["bounty-stations"], False),
    ("phone", "Dynamic Op Phones", "phone.fill", "#8DA4EF", ["dynamic-ops-phone"], False),
    ("vehicle", "Vehicle Sightings", "car.fill", "#D0B3FF", ["vehicle-sightings"], False),
    ("silo", "Silos", "cylinder.fill", "#8E8C99", ["silos"], False),
    ("chem", "Chemical Storage", "flask.fill", "#5EEAD4", [], True),
    ("ember", "Fallen Ember Safes", "lock.square.fill", "#FF7A45", [], False),
]
CAT_BLURB = {
    "ember": "A safe run during Operation Fallen Ember (Story Missions), numbered in route order from the reactor gate round to the west. A filled number is always a safe; an outlined one only sometimes. Route by Lulla & Bbreadman.",
    "fortress": "A Fortress: a heavily guarded stronghold with tougher enemies and better loot.",
    "compound": "An enemy Compound: a fortified military position inside a normal building, with a guard force and loot to match.",
    "lieutenant": "Climb a Lieutenant Hunt tower to reveal the nearest Lieutenant boss on your map.",
    "uav": "Activate a UAV Tower to see enemies on your minimap for a while.",
    "cache": "Ammo & Armor Cache: refill ammo and plates. It goes on cooldown after use.",
    "clinic": "Clinics hold medical loot.",
    "fire": "Fire Stations are the place for radiation gear and parachutes, which you need for the Nuclear Reactor and high drops.",
    "police": "Police Stations carry military gear, with a locked Armory inside.",
    "gas": "Gas Station: refuel vehicles here.",
    "marine": "Marine Gas Station: refuel boats here.",
    "key": "A locked room. Find its key in Hajin (keys can drop from Lieutenants) and bring it here; the key's description names its grid square.",
    "boss": "Where this boss is usually reported. Lieutenants aren't in every deployment: buy their intel on the Boss Board, or climb a Lieutenant Tower to find the nearest one.",
    "exfil": "A helicopter exfil site. Only some are active each deployment, so check your Tac Map. Call it in and hold the area until you can board.",
    "spawn": "Where squads start a deployment. Expect another squad nearby at the start.",
    "safe": "A safe to crack for cash and valuables. Opening safes is a DMZ Order objective too.",
    "hidden": "A hidden loot cache, tucked away off the main routes.",
    "supply": "A lost supply drop can land here. It isn't there every deployment; opening one completes the Side Op.",
    "loot": "Lootable spots players have reported: rockets, bags, bodies and containers worth checking.",
    "deaddrop": "A dead-drop container, where mission and Order items are handed in.",
    "sam": "Hack and defend a SAM site to turn its missiles on enemy aircraft, Deathstalker included.",
    "radiation": "Radiation reported here. Bring a gas mask and radiation gear, and check your Tac Map for the current spread.",
    "decon": "Decontaminates an Irradiated Container.",
    "bounty": "Check operator bounties or pay off your own here ($5,000).",
    "phone": "Pick up the field phone here to start a Dynamic Operation.",
    "vehicle": "Vehicles players have seen here. They move, get taken or get destroyed, so nothing is guaranteed.",
    "silo": "A missile silo.",
    "chem": "A chemical storage locker.",
}
# Community-reported spots, from dmzcodex.com/map (fetch_codex_map.py)
CODEX = json.load(open(os.path.join(_HERE, "codex_map.json")))
THREAT = {  # level 1 low .. 5 extreme
    "Imjin Farmland": 1, "Cheongun Village": 1, "Mirae General Hospital": 1, "Songdo Wharf": 1,
    "Cheonwang Peak Array": 2, "Wolves Stadium": 2, "Hajin River Heights": 2, "NuriGO East": 2,
    "14th Political Prison": 3, "Heavenly Luck Casino": 3, "NuriGO West": 3, "Haneul Nuclear Reactor": 3,
    "The Grid": 4, "The Citadel": 4, "Chang-san Air Base": 4, "Admin Complex No. 2": 5,
}
# Our own short write-ups (facts from the official Tac Map and launch guides).
NOTES = {
    "14th Political Prison": "A walled prison on a cleared plateau in the North Korean wilderness. Watchtowers on every corner, barracks on the east side and the main gate to the south. The Citadel Fortress sits inside the yard.",
    "Chang-san Air Base": "A North Korean air base cut into a granite hillside, with an underground bunker bigger than the base above it. Cliffs guard the east side; the woods to the south are the usual way in. The outside is Critical, the bunker Extreme. Lieutenant Bale holds the Tank Depot in the bunker.",
    "Deadtown": "An empty farming town taken over by the army, with toxic rivers to the northwest and east and sewers running under the main buildings. Light resistance and street fights; the two Re-Education Centers hold the better targets.",
    "Imjin Farmland": "Flat rice fields, waterways and rail lines on the southwest border, with the Rice Mill Fortress in the middle. Long sightlines and little cover, so move carefully or use a vehicle.",
    "Cheongun Village": "A gambling town on the Hajin River with border crossings into Russia to the east and west. Expressway No. 1 runs along its south edge. The Heavenly Luck Casino Fortress dominates it.",
    "Haneul Nuclear Reactor": "A radioactive cloud hangs over the whole site and gets worse inside the reactor. Bring radiation gear and a gas mask; Radiation Blockers help. Fire Stations are where to find the gear.",
    "Mirae General Hospital": "Hajin's main hospital, next to a train station with The Grid and the mall to the east. Triage tents and barracks outside, close-quarters fights through the wards inside. Snipers like the woods of Mujin Pass to the south. Also a Fortress.",
    "NuriGo Mall": "A shopping district under the city's towers: police station, clinic, City Hall, a monorail stop and car parks. Three round structures in the main courtyard lead down to a huge dark underground mall (bring NVGs), which is the NuriGO Mall Fortress. Lieutenant Jang-ui camps here. West is High threat, East Medium.",
    "Cheonwang Peak Array": "Hajin's biggest telecom array on a flat summit, now an enemy base. Boulder trails to the west, gentler woods north toward Mujin Pass. The roof has a helipad and long views.",
    "The Grid": "The walled, razor-wired heart of Hajin City: barricaded streets, watchtowers and roaming patrols. Includes Donpyeong Gate, Hanex Bank, the DBN TV tower (the tallest building in Hajin) and the red-roofed Nenshin Tech Complex, which is Extreme threat.",
    "Songdo Wharf": "A quieter waterfront between the reactor and the river, with working train and monorail lines. The La Grande Vie tower is the tallest building nearby; a market, pier, lighthouse and Oamsik Turtle Island are on the coast.",
    "Wolves Stadium": "A ruined baseball stadium with a collapsed apartment tower beside it, an open-air theatre to the north and a police station and bank in the streets around. The edge with The Grid to the north is the dangerous part.",
    "Hajin River Heights": "Battered apartments and narrow shopping streets south of the stadium, rising toward the river's south fork. One apartment block is Compound Echo; Jinseo Park Towers and South Island's comms tower are further south.",
    "The Citadel": "A Y-shaped Fortress inside the prison yard: gantries, cell blocks and a furnace, with high-value targets throughout. Easy to get cut off, so learn the layout. Critical threat.",
    "Heavenly Luck Casino": "A multi-floor casino with an underground car park. No power, so the gambling halls are dark mazes: bring NVGs. High threat.",
    "Admin Complex No. 2": "The command Fortress at Chang-san Air Base. Extreme threat.",
    "Re-Education Center": "Two central buildings in Deadtown where enemy numbers build up. The town around them has a Clinic and a Gas Station at each end.",
    "Rice Mill": "A Fortress on high ground over the farmland. Use the warehouses as cover on the way in, watch for enemy vehicles in the open, and switch to close-range weapons inside.",
    "NuriGO Mall": "The underground mall beneath the NuriGO courtyard: a sprawling, unlit shopping level. Bring NVGs. The Warden's key opens a sealed door down here.",
    "Hanrim Village": "Lieutenant Gorani, a ghillie-suited sniper, hunts from the woods above this village.",
}

# Key rooms inside a known building, pinned beside that building's marker
# (community-reported 2026-10-20, dmzhub.gg). Rooms we can't place stay
# in the Keys table only.
KEY_ROOMS = [
    ("k-vault-armory", "Vault Armory", "Heavenly Luck Casino", "dmz_fortress_heavenlyLuckCasino", "Epic key, grid F4. Opens the small armory in the casino's underground car park."),
    ("k-imjin-mill", "Imjin Mill Foreman's Office", "Rice Mill", "dmz_fortress_riceMill", "Rare key, grid D8. Opens the foreman's office on the first floor of the Rice Mill."),
    ("k-citadel-south", "The Citadel South Wing", "The Citadel", "dmz_fortress_theCitadel", "Uncommon key, grid B3. Opens the outside door into the South Wing of the Citadel inside the prison."),
    ("k-reeducation-annex", "Re-Education Center Annex", "Re-Education Center", "dmz_fortress_reEducationCenter", "Epic key, grid B7. Opens the annex on the ground floor of the Re-Education Center in Deadtown."),
    ("k-iskra", "Iskra's Control Room", "Cheonwang Peak Array", "poiLabel", "Legendary key, grid F7. Opens the control room on the upper floor of the broadcast building."),
    ("k-counting-room", "Counting Room Vault", "Heavenly Luck Casino", "dmz_fortress_heavenlyLuckCasino", "Epic key, grid F4. Opens the counting-room vault on the casino's main floor; players report a backpack inside.", (-34, -26)),
    ("k-reactor-drc", "Reactor DRC Locker", "Haneul Nuclear Reactor", "poiLabel", "Ultra key, grid H4. Opens the DRC Weapons Locker in Reactor 02's irradiated pool. Bring radiation gear.", (30, 30)),
    ("k-exec-auction", "Executive Arms Auction", "DBN Headquarters", "poiLabelSecondary", "Epic key, grid G6. Opens the arms auction room at the top of DBN Headquarters, the tallest building in The Grid.", (30, -26)),
    ("k-mirae-electrical", "Mirae Electrical Room", "Mirae General Hospital", "dmz_fortress_miraeGeneralHospital", "Rare key, grid F5. Opens the electrical room in the hospital's northwestern basement car park.", (-34, -26)),
    ("k-reactor-02", "Reactor 02 Control Room", "Haneul Nuclear Reactor", "poiLabel", "Rare key, grid H4. Opens the control room inside the Reactor 02 building.", (-34, 30)),
    ("k-doctor-office", "The Doctor's Command Office", "Mirae General Hospital", "dmz_fortress_miraeGeneralHospital", "Legendary key, grid F5. Opens a converted conference room in the hospital's upper-floor offices, behind wooden double doors.", (34, -26)),
    ("k-gas-electrical", "Gas Station Electrical Room", "Construction Zone", "poiLabelSecondary", "Rare key, grid H7. Opens the gas station's electrical room: a grey metal door beside a noticeboard.", (30, 26)),
    ("k-shopping-drc", "Shopping DRC Locker", "NuriGO Mall", "dmz_fortress_nurigoMall", "Ultra key, grid H6. Reported to open the DRC Locker in the DRC Labs under the mall, in the secured lower car park.", (34, 26)),
    ("k-mechanics-shack", "Mechanic's Shack", "Cheongun Village", "poiLabel", "Rare key, grid F5. Opens the standalone shack south of the clinic.", (-30, 30)),
    ("k-militia-depot", "Militia Arms Depot", "Hajin River Heights", "poiLabel", "Rare key, grid G7. Opens the lower-floor armory in Gangbyeon Apartment B.", (30, 30)),
    ("k-airbase-drc", "Air Base DRC Weapons Locker", "Admin Complex No. 2", "dmz_fortress_adminComplexNo2", "Ultra key, grid B6. Opens the DRC Weapons Locker in the secure armory deep in the Chang-san Air Base bunker."),
    # community key guides, 2026-11-23
    ("k-downtown-branch-lobby", "Downtown Branch Lobby Main", "Hanex Bank", "poiLabelSecondary", "Uncommon key, grid G6. Players report it opens the glass doors up the front steps of the Hanex Bank branch, across the street from NuriGO West.", (-34, 30)),
]

def cat_of(c):
    for cid, _, _, _, srcs, _ in CATS:
        if any(c == s or (s.endswith("_") and c.startswith(s)) for s in srcs): return cid
    raise SystemExit("unknown category " + c)

# The Tac Map feed lists places before the season that opens them. Leave those
# out until the season is live: then take its tag, and the names that go with
# it (fortresses the feed doesn't tag), out of these two sets and rebuild.
HOLD_SEASONS = {"season-2"}
HOLD_NAMES = {"Opera House", "Sawmill", "Selo", "Stantsiya 12"}  # Season 2's Russian side
feats = [f for f in json.load(open(MARKERS))["features"]
         if f["properties"].get("seasonTags") not in HOLD_SEASONS and f["properties"]["name"].strip() not in HOLD_NAMES]
markers, counts = [], {}
for f in feats:
    p = f["properties"]; x, y = f["geometry"]["coordinates"]
    cid = cat_of(p["category"]); counts[cid] = counts.get(cid, 0) + 1
    name = p["name"].strip()
    if cid == "place" and name == "Russian Border Crossing":
        continue  # the East and West entries already cover it
    m = {"id": "m" + p["mapId"], "cat": cid, "name": name,
         "x": round((x - CROP[0]) / CROP[2], 4), "y": round((y - CROP[1]) / CROP[2], 4)}
    t = THREAT.get(name) or THREAT.get(name.replace("NuriGo", "NuriGO"))
    if t and cid in ("area", "fortress"): m["threat"] = t
    note = NOTES.get(name)
    if cid == "fortress" and name == "Mirae General Hospital": note = "The hospital itself is a Fortress: expect close-quarters fights through the wards and lobby."
    if note: m["note"] = note
    markers.append(m)
for entry in KEY_ROOMS:
    kid, kname, near, src, knote = entry[:5]
    dx, dy = entry[5] if len(entry) > 5 else (34, -26)
    f = next(f for f in feats if f["properties"]["name"] == near and f["properties"]["category"] == src)
    x, y = f["geometry"]["coordinates"]
    markers.append({"id": kid, "cat": "key", "name": kname,
                    "x": round((x + dx - CROP[0]) / CROP[2], 4), "y": round((y + dy - CROP[1]) / CROP[2], 4), "note": knote})

# Key doors players have pinned (dmzcodex.com/map): a room we already pin
# moves onto its door, the rest become key rooms of their own
DOOR_ALIASES = {"Rail Depot Storage": "Traindepot Storage Room", "Shopping DRC Weapons Locker": "Shopping DRC Locker",
                "Black Market Weapons Locker": "Blackmarket Weapons Locker", "Key Room": "Locked room",
                "Rice Mill Bunker": "Mill Bunker"}
def door_name(label):
    name = re.sub(r"(,| -| ·) [A-I]\d(, [A-I]\d)?$", "", label.replace("’", "'"))
    name = re.sub(r" · .*$| (search )?area$", "", name)
    return DOOR_ALIASES.get(name, name)
UNKNOWN_ROOMS = {"Locked room", "Mirae General Hospital Ward", "Silo Control Room",
                 "Underground Equipment Storage", "Heavenly Luck Casino Ground Floor"}
by_key_name = {m["name"]: m for m in markers if m["cat"] == "key"}
for p in CODEX["pins"]:
    if p["layer"] not in ("key-rooms", "keypad-doors"): continue
    name, grid = door_name(p["label"]), re.search(r"[A-I]\d", p["label"][-6:])
    rough = " area" in p["label"] or "reported location" in p["label"]
    if p["layer"] == "keypad-doors":
        markers.append({"id": "k-" + p["id"], "cat": "key", "name": "Eundeok Restaurant keypad door", "x": p["x"], "y": p["y"],
                        "note": "A keypad-locked door players have reported around the Eundeok Restaurant, grid B7. The code isn't known yet."})
        continue
    if name in by_key_name and not by_key_name[name].get("moved"):
        m = by_key_name[name]; m["x"], m["y"], m["moved"] = p["x"], p["y"], True
        continue
    at = f", grid {grid.group(0)}." if grid else "."
    note = "A locked room players have reported" + at + " Which key opens it isn't known yet." if name in UNKNOWN_ROOMS else "The door its key opens" + at
    if rough: note += " Roughly here: the exact door isn't pinned yet."
    base = mid = "k-" + re.sub(r"[^a-z0-9]+", "-", name.lower().replace("'", "")).strip("-")
    n = 1
    while any(m["id"] == mid for m in markers): n += 1; mid = f"{base}-{n}"
    markers.append({"id": mid, "cat": "key", "name": name, "x": p["x"], "y": p["y"], "note": note})
    by_key_name.setdefault(name, markers[-1])["moved"] = True
for m in markers: m.pop("moved", None)

# Community layers: exfils, spawns, loot spots... one marker per pin
CODEX_CATS = {"exfil", "spawn", "safe", "hidden", "supply", "loot", "deaddrop", "sam", "radiation", "decon", "bounty", "phone", "vehicle", "silo"}
LAYER_CAT = {src: c[0] for c in CATS if c[0] in CODEX_CATS for src in c[4]}
for p in CODEX["pins"]:
    cid = LAYER_CAT.get(p["layer"])
    if not cid: continue
    name = re.sub(r" · ([A-I]\d)(, [A-I]\d)?$", r", \1\2", p["label"]).replace("’", "'")
    markers.append({"id": "c-" + p["id"], "cat": cid, "name": name, "x": p["x"], "y": p["y"]})
    counts[cid] = counts.get(cid, 0) + 1

# Where each boss is usually reported (dmzcodex.com/bosses, the official
# blog and the guide's boss notes): next to that place's marker
BOSS_SPAWNS = [
    ("Bale", "Admin Complex No. 2", "Lieutenant. Holds the Tank Depot in the Chang-san Air Base bunker (the Paid Intel Side Op). Some players report him at the Re-Education Center in Deadtown instead."),
    ("Gorani", "Hanrim Village", "Lieutenant. A ghillie-suited sniper with an escort in the woods above Hanrim Village; also reported around Mujin Pass. Watch for decoys."),
    ("Jang-ui", "NuriGO Mall", "Lieutenant. Camps in the NuriGO Mall shopping district; also reported in the upper server halls of the Netshin Tech Complex."),
    ("The Doctor", "Mirae General Hospital", "Lieutenant. Mirae General Hospital. Sometimes drops The Doctor's Command Office key."),
    ("Jin-Tae", "Heavenly Luck Casino", "Lieutenant. The casino gaming floor and the staff offices behind it."),
    ("Scavenger", "Cheongun Village", "Lieutenant. Reported around Cheongun Village, including a car park on South Island, and in an Imjin Farmland warehouse."),
    ("Iskra", "Cheonwang Peak Array", "Lieutenant. Up the stairs toward the Data Farm in the broadcast building. Her Control Room is upstairs too."),
    ("Roze", "DBN Headquarters", "Lieutenant. Reported on the DBN Headquarters rooftop and in a dark parking garage, with a scoped rifle."),
    ("The Chemist", "Haneul Nuclear Reactor", "Lieutenant. A blue-and-white warehouse beside the reactor's tanks; the yellow-suited Chemist waits near the rear bay. Bring radiation gear."),
    ("The Warden", "14th Political Prison", "Lieutenant. The prison mess hall, carrying a riot shield. His key opens a sealed door under NuriGO Mall."),
    ("Colossus", "The Citadel", "Commander. Roams and shows on your Tac Map: reported around the Citadel, the North Korean wilderness and the Air Base bunker."),
    ("Deathstalker", "DBN Headquarters", "Commander. A huge drone that roams over The Grid and NuriGO Mall and shows on your Tac Map. A captured SAM site can shoot it down."),
]
_anchor = {}
for m in markers:
    if m["cat"] in ("area", "place", "fortress"): _anchor.setdefault(m["name"], m)
_used = {}
for boss, near, note in BOSS_SPAWNS:
    a = _anchor[near]; n = _used[near] = _used.get(near, 0) + 1
    markers.append({"id": "b-" + re.sub(r"[^a-z0-9]+", "-", boss.lower()).strip("-"), "cat": "boss", "name": boss,
                    "x": round(a["x"] + 0.014 * n, 4), "y": round(a["y"] - 0.012, 4), "note": note})

# Chemical storage lockers, in the 4096 px official map's pixels
CHEMICAL_STORAGE = [
    ("Tong-il Village", 1650, 1758), ("Pyonghwa Village", 1480, 1995), ("Chang-san Air Base", 1075, 2258),
    ("North of Imjin Suburbs", 1766, 2172), ("Cheongun Village", 2087, 2039), ("Northeast of Imjin Farmland", 1861, 2681),
    ("Wolves Stadium", 2258, 2792), ("Haneul Nuclear Reactor (Reactor 01)", 2878, 1921),
    ("Haneul Nuclear Reactor (Reactor 02)", 2878, 1921),
]
# The Operation Fallen Ember safe route (Lulla & Bbreadman's route map, sent
# by the user 2026-10-29), fitted onto ours from the safes both maps share.
# (stop, where, always a safe)
EMBER_SAFES = [
    (1, 0.7684, 0.5363, "Left tent", "Inside the left tent, on its left side", True),
    (2, 0.7495, 0.6954, "Staff room", "The staff room", False),
    (3, 0.8170, 0.7001, "Bank, east", "Solve the bank puzzle: two safes in the vault", True),
    (4, 0.8170, 0.7063, "Bank, east", "Solve the bank puzzle: two safes in the vault", True),
    (5, 0.6768, 0.8007, "Parkour building", "Take the parkour route up the left building and cross the bridge; the safe is on the other building's roof", True),
    (6, 0.6740, 0.7894, "Parking garage", "Down in the parking garage", True),
    (7, 0.6480, 0.7360, "Bank, central", "Solve the bank puzzle: two safes in the vault", True),
    (8, 0.6537, 0.7370, "Bank, central", "Solve the bank puzzle: two safes in the vault", True),
    (9, 0.5866, 0.8087, "Bank, southwest", "Solve the bank puzzle: two safes in the vault", True),
    (10, 0.5914, 0.8064, "Bank, southwest", "Solve the bank puzzle: two safes in the vault", True),
    (11, 0.5947, 0.8120, "Bank, southwest", "A third one in the bank, no puzzle needed", False),
    (12, 0.5139, 0.8555, "Southern compound", "The compound tower", True),
    (13, 0.4474, 0.7894, "Western compound", "First floor of the compound building", True),
    (14, 0.4417, 0.7875, "Western compound", "The compound's second floor", False),
    (15, 0.4922, 0.6907, "Array, east", "Top floor of the array building", True),
    (16, 0.4837, 0.6888, "Array, middle", "Top floor of the array building", True),
    (17, 0.4719, 0.6714, "Array, northwest", "First floor of the array building", True),
    (18, 0.4436, 0.6005, "House", "The house", False),
    (19, 0.5238, 0.4830, "Bank, north", "Solve the bank puzzle: two safes in the vault", True),
    (20, 0.5290, 0.4830, "Bank, north", "Solve the bank puzzle: two safes in the vault", True),
    (21, 0.3572, 0.5038, "Riverside compound", "First floor of the compound building", True),
    (22, 0.3534, 0.5014, "Riverside compound", "The compound's top floor", False),
    (23, 0.1240, 0.4693, "Final compound, west", "Top floor of the compound building", True),
]
for n, x, y, name, where, sure in EMBER_SAFES:
    markers.append({"id": f"ember-{n}", "cat": "ember", "name": f"{n}. {name}", "x": x, "y": y,
                    "symbol": f"{n}.circle.fill" if sure else f"{n}.circle",
                    "note": where + "." + ("" if sure else " Only sometimes a safe.")})

for name, px, py in CHEMICAL_STORAGE:
    markers.append({"id": "chem-" + re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-"), "cat": "chem", "name": name,
                    "x": round((px - CROP[0]) / CROP[2], 4), "y": round((py - CROP[1]) / CROP[2], 4)})

# Safes, hidden caches, chemical storage and dead drops placed in the game's
# own map data, as shown on the dmz.tips Hajin atlas (atlas_map.json, already
# in our map's coordinates). A spot we already pin from another source is
# skipped; the rest are named by grid square like the dmzcodex pins.
ATLAS = json.load(open(os.path.join(_HERE, "atlas_map.json")))
# The Tac Map's grid squares on our crop, fitted to the squares the dmzcodex pins name
def _grid(x, y): return "ABCDEFGHIJ"[int((x + 0.025) / 0.1025)] + str(int((y + 0.0235) / 0.103))
ATLAS_CAT = {"safes": ("safe", "Safe", ("safe", "ember")), "hidden-caches": ("hidden", "Hidden cache", ("hidden",)),
             "chemical-storage": ("chem", "Chemical storage", ("chem",)), "dead-drops": ("deaddrop", "Dead drop", ("deaddrop",))}
ATLAS_NOTE = {"deaddrop": "Placed in the game's map data. A dead drop isn't there in every deployment."}
ATLAS_MANY = {"safe": "{n} safes close together here.", "chem": "{n} lockers close together here."}
for layer, (cid, label, same) in ATLAS_CAT.items():
    known = [(m["x"], m["y"]) for m in markers if m["cat"] in same]
    for p in ATLAS["pins"]:
        if p["layer"] != layer or not (0 <= p["x"] < 1 and 0 <= p["y"] < 1): continue
        # chemical storage was pinned by hand, so its pins sit a little further from the real lockers
        if any(math.hypot(p["x"] - kx, p["y"] - ky) < (0.02 if cid == "chem" else 0.012) for kx, ky in known): continue
        m = {"id": f"a-{cid}-{round(p['x'] * 10000)}-{round(p['y'] * 10000)}", "cat": cid,
             "name": f"{label}, {_grid(p['x'], p['y'])}", "x": p["x"], "y": p["y"]}
        note = " ".join(t for t in (ATLAS_MANY.get(cid, "").format(n=p["count"]) if p.get("count") else "", ATLAS_NOTE.get(cid, "")) if t)
        if note: m["note"] = note
        markers.append(m); counts[cid] = counts.get(cid, 0) + 1

def rows(items): return [dict(zip(("title", "value", "subtitle"), r)) if isinstance(r, tuple) else r for r in items]

LEVELS = [
 (2, "3D Printer station; recipes: 1-Plate Armor Vest, 2-Plate Armor Vest, Bandage, Medkit, Small Backpack, Medium Backpack"),
 (3, "Sedative Inhaler recipe"), (4, "Reece operator skin; Tacticals print upgrade; Smoke Grenade and Concussion Grenade recipes"),
 (5, "Vendor station"), (6, "Rigid Synthetics x2; Basic Armor Kit"), (7, "Lethals print upgrade; Frag Grenade and Throwing Knife recipes"),
 (8, "Restock Kit"), (9, "Coffey operator skin; Snapshot Grenade recipe"), (10, "Gunsmith station"),
 (11, "Reactive Metals x2; Basic Triage Kit"), (12, "Field Upgrades print upgrade; Ammo Box and Spotter Scope recipes"),
 (13, "UAV (Epic Fire Support)"), (14, "Armor Box recipe"), (15, "Simone operator skin; +1 Operator slot"),
 (16, "Explosives Equipment Kit"), (17, "Shock Stick recipe"), (18, "Vendor upgrade: more items for sale"),
 (19, "Hector operator skin; Recon Equipment Kit"), (20, "Dog Tag Case station"), (21, "Basic Armor Kit"),
 (22, "+18 Stash slots"), (23, "Semtex recipe"), (24, "Restock Kit"), (25, "5% Gunsmith discount"),
 (26, "Gas Mask recipe"), (27, "Triage Kit (Epic)"), (28, "Fire Support print upgrade; Care Package recipe"),
 (29, "Detonators x2"), (30, "10% Bounty payout"), (31, "UAV recipe"), (32, "Vendor upgrade"), (33, "Electronics x2"),
 (34, "Large Backpack (Epic)"), (35, "+6 Weapon Stash slots"), (36, "Molotov Cocktail recipe"), (37, "3-Plate Armor Vest (Epic)"),
 (38, "Control Unit x2"), (39, "Biomaterials x2"), (40, "Station upgrade (players report a 25% Bounty payout)"), (41, "Thermite recipe"), (42, "Trap Equipment Kit"),
 (43, "Structural Alloy x2 (Rare)"), (44, "CPU x2 (Rare)"), (45, "+18 Stash slots"), (46, "Recon Equipment Kit"),
 (47, "Nitro Compounds x2 (Rare)"), (48, "Self-Revive Kit recipe"), (49, "Binding Catalyst x2 (Rare)"), (50, "50% Bounty payout"),
 (51, "Stock Rod x2 (Rare)"), (52, "Inflatable Decoy recipe"), (53, "High-Tenacity Fibers x2 (Rare)"), (54, "Epic consumable (reported to be a Ballistic Gel Armor Kit)"),
 (55, "Disposable Parachute recipe"), (56, "Printed Circuit Board x2 (Rare)"), (57, "Nylon Cloth x2 (Rare)"),
 (58, "Care Package (Rare Fire Support)"), (59, "Combat Drone (Epic Fire Support)"), (60, "+6 Weapon Stash slots"),
 (61, "Medium Weapon Backpack (Epic)"), (62, "Door Breacher Charge (Ultra consumable)"), (63, "2-Plate Helmet Armor Vest (Epic)"),
 (64, "Revive Pistol (Field Upgrade)"), (65, "UAV (Epic Fire Support)"), (66, "Crossfire (Fire Support)"), (67, "Defibrillator"),
 (68, "Durable Gas Mask (Epic)"), (69, "Parachute (Legendary)"), (70, "+18 Stash slots; 100% Bounty payout; Advanced SERE Kit (Legendary)"),
]
NC = "Cost not confirmed yet"
RECIPES = [
 ("Bandage", "Lv 2", "15 Synthetics, 15 Chemicals"), ("Medkit", "Lv 2", "30 Chemicals, 1 Binding Catalyst, 5 Biomaterials"),
 ("1-Plate Armor Vest", "Lv 2", "25 Synthetics, 25 Metals"), ("2-Plate Armor Vest", "Lv 2", "50 Synthetics, 5 Reactive Metals"),
 ("Small Backpack", "Lv 2", "25 Synthetics, 25 Metals"), ("Medium Backpack", "Lv 2", "50 Synthetics, 5 Rigid Synthetics. Adds Secure Slots"),
 ("Energy Drink", "Any", "10 Chemicals, 10 Metals. Unlimited stamina for a while"),
 ("Door Breacher Charge", "Any", "1 Stock Rod"), ("Bomb Glider", "Any", "1 Stock Rod"),
 ("Pain Killers", None, "15 Electronics, 15 Chemicals"), ("Radiation Blockers", None, "15 Electronics, 15 Chemicals"),
 ("Small Secure Backpack", None, "50 Metals, 10 Rigid Synthetics, 3 Structural Alloy. Three Secure Slots"),
 ("Secure Scavenger Backpack", None, "2 Military Composites, 4 Nylon Laminate, 10 Reactive Metals"),
 ("Tempered Armor Vest", None, "2 Military Composites, 4 Ballistic Fabric, 10 Rigid Synthetics"),
 ("Recon Drone", "Order", "Reward from the Counterfeit DMZ Order. " + NC),
 ("Sedative Inhaler", "Lv 3", "15 Synthetics, 15 Chemicals"), ("Smoke Grenade", "Lv 4", NC), ("Concussion Grenade", "Lv 4", NC),
 ("Frag Grenade", "Lv 7", NC), ("Throwing Knife", "Lv 7", NC), ("Snapshot Grenade", "Lv 9", NC),
 ("Ammo Box", "Lv 12", NC), ("Spotter Scope", "Lv 12", NC), ("Armor Box", "Lv 14", "1 Reactive Metals (rest not confirmed)"),
 ("Shock Stick", "Lv 17", NC), ("Semtex", "Lv 23", NC), ("Gas Mask", "Lv 26", NC), ("Care Package", "Lv 28", NC),
 ("UAV", "Lv 31", NC), ("Molotov Cocktail", "Lv 36", NC), ("Thermite", "Lv 41", NC), ("Self-Revive Kit", "Lv 48", "5 Biomaterials, 3 Binding Catalyst"),
 ("Inflatable Decoy", "Lv 52", NC), ("Disposable Parachute", "Lv 55", "1 Rigid Synthetics (rest not confirmed)"),
]
guide = [
 {"id": "levels", "title": "Level unlocks", "symbol": "chart.bar.fill",
  "intro": "What each DMZ level gives you, up to level 70.",
  "rows": [{"title": f"Level {l}", "subtitle": u, "level": l} for l, u in LEVELS]},
 {"id": "recipes", "title": "Crafting recipes", "symbol": "printer.fill",
  "intro": "Made at the 3D Printer in your FOB before you deploy. Recipes unlock by level, from DMZ Orders, or by extracting with a looted recipe, which adds it to the printer and pays $5,000. More costs get added as they're confirmed.",
  "rows": rows(RECIPES)},
 {"id": "resources", "title": "Resources & ingredients", "symbol": "cube.fill",
  "intro": "Loot breaks down by itself into four resources, which take no backpack space. Ingredients stay whole, take a slot and must be extracted.",
  "rows": rows([
   ("Synthetics", "Resource", None), ("Electronics", "Resource", None), ("Chemicals", "Resource", None), ("Metals", "Resource", None),
   ("Biomaterials", "Uncommon", "Medkit, Self-Revive Kit. Level 39 gives 2"), ("Rigid Synthetics", "Uncommon", "Medium Backpack, Disposable Parachute, Small Secure Backpack, Tempered Armor Vest. Sells for $200. Level 6 gives 2"),
   ("Reactive Metals", "Uncommon", "Industrial areas and toolboxes. 2-Plate Armor Vest, Armor Box, Secure Scavenger Backpack. Sells for $400. Level 11 gives 2"), ("Binding Catalyst", "Rare", "Medkit, Self-Revive Kit. Level 49 gives 2"),
   ("Stock Rod", "Rare", "Door Breacher Charge, Bomb Glider. Sells for $500. Level 51 gives 2"), ("Detonators", None, "Level 29 gives 2"),
   ("Control Unit", "Uncommon", "Level 38 gives 2"), ("Structural Alloy", "Rare", "Small Secure Backpack. Level 43 gives 2"), ("CPU", "Rare", "Level 44 gives 2"),
   ("Nitro Compounds", "Rare", "Level 47 gives 2"), ("High-Tenacity Fibers", "Rare", "Level 53 gives 2"),
   ("Printed Circuit Board", "Rare", "Level 56 gives 2"), ("Nylon Cloth", "Rare", "Level 57 gives 2"),
   ("Electronic Sensors", "Uncommon", "Stash upgrade (+18 slots). Sells for $800"),
   ("Ballistic Flight Logs", "Uncommon", "Sells for $1,000"),
   ("Nylon Laminate", "Epic", "Military holdings and upmarket civilian buildings. Secure Scavenger Backpack"),
   ("Ballistic Fabric", "Epic", "Tempered Armor Vest"), ("Power Regulator", "Epic", None),
   ("Military Composites", "Legendary", "Secure Scavenger Backpack, Tempered Armor Vest"),
  ])},
 {"id": "stations", "title": "FOB stations", "symbol": "house.fill",
  "rows": rows([
   ("3D Printer", "Lv 2", "Crafts gear and upgrades your FOB: Bank and Stash size, MIA rescue discounts, rarer ingredients. Print upgrades: Tacticals (4), Lethals (7), Field Upgrades (12), Fire Support (28)"),
   ("Vendor", "Lv 5", "Sells weapons and items for DMZ Cash. Stock rotates daily; upgrades at 18 and 32 add more"),
   ("Gunsmith", "Lv 10", "Extract a gun's Weapon Manual once, then buy that gun here whenever you like. Base M4 about $5,000, assault rifles $4,750, SMGs $2,850, each attachment slot $1,000. 5% off from level 25"),
   ("Dog Tag Case", "Lv 20", "Stores and shows off the dog tags you've extracted"),
   ("Boss Board", "2nd Order", "Lieutenant intel costs DMZ Cash and lasts one deployment. Commander intel is free"),
   ("Stash", None, "Starts at 40 items and 12 weapons, shared by your operators. +18 at levels 22, 45 and 70; +6 weapons at 35 and 60"),
   ("Bank", None, "Holds your DMZ Cash; cash you extract goes here. Has a cap that FOB upgrades raise"),
   ("Firing Range", None, "Targets from under 10 m to over 100 m"),
  ])},
 {"id": "bosses", "title": "Bosses", "symbol": "scope",
  "intro": "Lieutenants drop lots of cash, a Dog Tag (picking it up shows your position), sometimes a Key and rarely their weapon. Since the 16 November update a Lieutenant Dog Tag's cash pays every squad member. Commanders roam the map; the first kill of each pays cash, and extracting after a kill gives ingredients. Since Season 1 both finish off downed players, so don't lie near one waiting for a revive.",
  "rows": rows([
   ("Gorani", "Lieutenant", "Ghillie-suited sniper in the woods above Hanrim Village. Drops Gorani's Dog Tag (Legendary), which sells for $25,000"),
   ("Bale", "Lieutenant", "Tank Depot in the Chang-san Air Base bunker. Bale's Dog Tag (Legendary) marks you for nearby squads until you extract"),
   ("Jang-ui", "Lieutenant", "Camp in the NuriGO Mall shopping district. Also reported in the Netshin Tech Complex server room, The Grid, behind Railgun Sentries and Proximity Mines. Carries a Hyeon Burst (reported)"),
   ("The Doctor", "Lieutenant", "Found at Mirae General Hospital. Drops The Doctor's Dog Tag (Legendary), and sometimes The Doctor's Command Office key. Their dog tag sells for $25,000"),
   ("Jin-Tae", "Lieutenant", "Found at the Heavenly Luck Casino. The target in Operation Critical Extraction. Drops Jin-Tae's Dog Tag (Legendary) and Radiation Blockers. Their dog tag sells for $25,000"),
   ("Scavenger", "Lieutenant", "Drops the Scavenger's Dog Tag (Legendary), which sells for $25,000. Turns up anywhere in Hajin in an LTV with armored guards, and is reported to drop other Lieutenants' keys, such as Iskra's Control Room and Kang's Arms Incinerator"),
   ("Iskra", "Lieutenant", "Her Control Room is in the broadcast building at Cheonwang Peak Array. Reported to carry a Warlord shotgun, so keep your distance; shoot or defuse the sensors nearby, which let off smoke and alert guards. Drops Iskra's Dog Tag (Legendary). Their dog tag sells for $25,000"),
   ("Roze", "Lieutenant", "Drops Roze's Dog Tag (Legendary)"),
   ("The Chemist", "Lieutenant", "Based around the Haneul Nuclear Reactor, with a Kastov 762 (reported). Drops The Chemist's Dog Tag (Legendary, reported). The Chemist's Secure Armory key opens a bunker by the reactor boathouse"),
   ("The Warden", "Lieutenant", "Northern hills. Drops a key to a sealed door under NuriGO Mall"),
   ("Colossus", "Commander", "A seven-foot armored soldier with a minigun. Drops Military Composites, and now and then Experimental Compounds. The first kill pays $50,000."),
   ("Deathstalker", "Commander", "A huge autonomous drone with twin machine-gun turrets. A captured SAM site can shoot it, and anti-materiel sniper rifles and LMGs work well (reported). It can't target operators running Viper Sense. Drops a Prototype RF Module, and the first kill pays $50,000"),
   ("NK Battle Tank", "Commander", "Roams the roads and highways across Hajin. A DDOS nearby shuts off its reactive armor; explosives work best after that (reported). Drops Nano-Structured Alloy, and the first kill pays $50,000"),
   ("Knuckle (Tae-Hyun)", "Lieutenant", "New in Season 1, in X01. Holds the Data Center's dark server room behind reinforced glass, hiding behind a riot shield; bring night vision. Players report he drops a Legendary X01 key, but they don't agree which: Chol-Min's Stash Room or a Deep Vault key. Others report a Rezi 12, his backpack and his Dog Tag"),
   ("The Wrench (Chol-Min)", "Lieutenant", "New in Season 1, in X01. The Motor Pool: when you push in he runs and climbs into one of the parked tanks, and every tank has to be destroyed, not just disabled, to get at him. Drops the key to Chol-Min's Stash Room on the Motor Pool's upper level; players also report a Type 73, his backpack and his Dog Tag"),
   ("Blix", "Lieutenant", "New in Season 1. Only in X01's Deep Vault, and not every match: reported to appear just outside the vault once the core is breached. Players report he drops his dog tag, a Rezi 12 and a backpack"),
   ("The Captain", "Commander", "New in Season 1. A Juggernaut with an elite guard inside X01. Usually drops the Deep Vault 301 Keycard, the way into the Deep Vault. During the Threat Briefing: The Captain event, loot helmet sections from him; they pay out when you exfil, for the whole squad"),
   ("Wheelson", "Commander", "New in Season 1. An autonomous robot vehicle in the X01 Logistics Tunnel; destroying it is part of the X01 Door Opener order. Drops a Remote Module, not a keycard: it shuts down the Power Generators console so the emergency gate can be cranked open. One player reported an Epic Power Regulator from the wreck. Since 16 November it no longer targets operators running Viper Sense"),
  ])},
 {"id": "keys", "title": "Keys", "symbol": "key.fill",
  "intro": "Keys open locked loot rooms; Lieutenants can drop them. Each key's description names its Tac Map grid square. Locations reported by players, more as they're found.",
  "rows": rows([
   ("Counting Room Vault", "F4", "Epic. The counting-room vault on the Heavenly Luck Casino's main floor, Cheongun Village. Players report a backpack inside. Look behind the Cashier shopfront for a dark wooden door with a keypad and fingerprint reader; it takes the key, not a code (reported)"),
   ("Reactor DRC Locker", "H4", "Ultra. The DRC Weapons Locker in Reactor 02's irradiated pool, Haneul Nuclear Reactor. Bring radiation gear. Reported as a reward from Operation Fallen Ember"),
   ("Executive Arms Auction", "G6", "Epic. The arms auction room at the top of DBN Headquarters, The Grid. Climb the rope in the central stairwell, leave at the pink carpet and look for a dark teal double door by the Dining Room sign (reported, floor 22)"),
   ("Mirae Electrical Room", "F5", "Rare. The electrical room in the northwestern basement car park, Mirae General Hospital. Follow the ramps down to B2, then look at the back of the purple-walled section: two doors are marked Danger, and the key fits the left one, with two electrical boxes beside it (reported)"),
   ("Police Weapon Depository", "G7", "Epic. The auxiliary police armory north of the police station, Wolves Stadium. It's a small separate building with white tiled walls: a dark door with a blue CCTV sign on its left. Two weapon lockers and a server rack inside (reported)"),
   ("Shop Records Room", "F7", "Rare. The records room above the Goh24 supermarket south of the clinic, Wolves Stadium. Take the stairs in the shop to the top floor and look for a frosted-glass door beside an apartment-sale poster (reported)"),
   ("Reactor 02 Control Room", "H4", "Rare. The control room inside the Reactor 02 building, Haneul Nuclear Reactor. It's up on the catwalk: a grey single door with dark windows beside it. Bring radiation gear and a gas mask. Three Hazmat Suits hang inside, and there's a Chemical Storage locker to search (reported)"),
   ("The Doctor's Command Office", "F5", "Legendary. A converted conference room in the upper-floor offices of Mirae General Hospital, behind wooden double doors. The Doctor sometimes drops it"),
   ("Gun Store Weapons Locker", None, "Rare. Opens one of the three green lockers in a gun store basement, and is used up. The gun stores are in western Cheongun Village (E4, west of the Police Station toward the casino) and northern Songdo Wharf (I6); look for the winking cartoon mascot holding a gun on the sign. Comes in the Explosives and Trap Equipment Kits (DMZ levels 16 and 42)"),
   ("Gas Station Electrical Room", "H7", "Rare. The gas station's electrical room at the Construction Zone, a grey metal door beside a noticeboard. Go in from the back and take the inside stairs down; it's around the basement corner (reported)"),
   ("Shopping DRC Locker", "H6", "Ultra. Reported to open the DRC Locker in the DRC Labs under NuriGO Mall, in the secured lower car park. Operation Shopping Hacks is the way in. Look for a side room at the back left of the lab; it has a core terminal of its own. Random loot, used up when it opens, and Bank Upgrade XIII needs one too (reported)"),
   ("Mechanic's Shack", "F5", "Rare. The standalone shack south of the clinic, Cheongun Village"),
   ("Militia Arms Depot", "G7", "Rare. The lower-floor armory in Gangbyeon Apartment B, Hajin River Heights. Players have found it in a duffel bag in the Citadel East Wing. You need the Gangbyeon Apartment B key as well to get in the front. Then follow the corridor to the stairs and go up one flight (reported). Another guide puts it on the same floor as the front doors: a plain pale door with a small red box above the knob"),
   # doors from the dexerto, game8, dmztracker and patchcrazy guides (2026-11-13); the pins were already on the map
   ("Blackmarket Weapons Locker", "C2", "Rare. A locker in the Black Market stockroom of the Hanrim Village shop, through the green double doors behind the counter; a second Black Market is in the basement in southern Deadtown, B7. Each room has two lockers and a key opens one. Comes in the Recon Equipment Kit (DMZ level 46)"),
   ("Underground Propaganda Store Room", "B7", "Rare. A blue door among the cells in the Re-Education Center's basement, Deadtown: two doors on separate levers, so pick one. The key turns up as random loot, often in the Re-Education Center's crates"),
   ("Air Base DRC Weapons Locker", "B6", "Ultra. The DRC Weapons Locker in the secure armory deep in the Chang-san Air Base bunker, the room Operation Iron Citadel ends in, so bring the key on that run. Look for a tall pale grey locker with the DRC logo on its left door; it isn't always in the same corner. Random loot, used up when it opens, and Bank Upgrade XIII needs one too (reported)"),
   ("Vault Armory", "F4", "Epic. The small armory in the Heavenly Luck Casino's underground car park, Cheongun Village. From the casino's north entrance go right into the west wing, through the double doors at the back and down the stairs. It's the mesh cage by the Restricted Area sign (reported)"),
   ("Imjin Mill Foreman's Office", "D8", "Rare. First floor of the Rice Mill, Imjin Farmland. Take the stairs up one level and look on the far left of the room. Watch for traps (reported)"),
   ("Haksan School Armory", "B7", "Rare. Makeshift armory upstairs in the school northeast of the Re-Education Center, Deadtown. Take the stairs on the right from the main gate and follow the outside walkway with red railings: a red wooden door, the second one along (reported)"),
   ("Re-Education Center Annex", "B7", "Epic. The annex on the Re-Education Center's ground floor, Deadtown. Go up the wide concrete steps by the open shipping container and turn left inside: a tan wooden door by a No Public Access sign (reported)"),
   ("Iskra's Control Room", "F7", "Legendary. Upper floor of the broadcast building, Cheonwang Peak Array. From the lobby with green seats take the metal-railed stairs up: a wooden door with a narrow window and a No Smoking sign on its left (reported)"),
   ("Netshin IT Room", "G6", "Epic. The high-security server room on the upper floors of the Netshin Tech Complex, The Grid. Take the elevator shaft and then the stairs to about floor 14, turn left into the servers and go to the back (reported)"),
   ("Traindepot Storage Room", "E5", "Rare. Basement of the train station by the fire station, Cheongun Village. The card reads Rail Depot Storage. Go in at the far west end and take the stairs on the right down (reported)"),
   ("The Chemist's Secure Armory", "I4", "Legendary. A secured bunker across the road from the Haneul Nuclear Reactor boathouse. Two bunker doors stand side by side: this key opens the right one, white double doors between striped posts, and the left one needs no key. It's in the radiation zone. The Chemist sometimes drops the key, and his weapon crate is inside (reported)"),
   ("The Citadel South Wing", "B3", "Uncommon. The outside door into the Citadel's South Wing, the Y-shaped building in the 14th Political Prison. Random loot. The keypad to the inner cells is separate and needs its code, not another key. A player found the key on a prison guard. The code is split over notes in the open cells, two digits each, and changes every match. A lever in a metal box by the stairs opens one more locked room; if it reads Push Lever Up, another squad has already pulled it (reported)"),
   ("Hospital Chemical Lab Key", "F5", "Rare. The chemical lab in the basement morgue of Mirae General Hospital. The three chemical lockers inside need their own keys. A fourth, beside the lab door, opens without one (reported). Reported as loose loot in the hospital, such as the conference room on the top floor, an office desk up there, or rooms 701 to 703. The lab is a brown single door in white walls near the central stairs"),
   # dmzhub.gg and dmzcodex.com item pages (2026-12-22)
   ("Hospital Chemical Lockers", "F5", "Rare. Opens one of the three chemical lockers inside the chemical lab in the basement morgue of Mirae General Hospital. Get into the lab with the Hospital Chemical Lab Key first, then match the key to the locker. Players find these keys on the counters and shelves of the morgue and the medical rooms around it (reported)"),
   ("Bank Branch Vault Access", None, "Rare. The cash vaults of South Korean bank branches, such as the ones in Cheongun Village and by Wolves Stadium. The card is somewhere inside the bank. Put a Car Battery in the bank's power panel, use the card on the first door, then find the note with three digits of the vault's four-digit code and try each last digit at the keypad (reported). The big Hanex Bank tower in The Grid works differently: see Design Center Director's Office"),
   ("Hanex Guard Station", "G6", "Epic. The guard station on an upper floor near the Hanex Bank vault, The Grid. Go in by the west side, climb to the landing marked 18 and drop back to 17: the guard station is on the far side. The code safes nearby are separate (reported)"),
   ("Lucera Suite 703 Bedroom", "H7", "Epic. The upper-floor executive suite in Hotel Lucera, The Grid. Take the lobby zipline up, find the landing just above the 12 sign and climb one more level. The locked bedroom is at the back of Suite 703 (reported)"),
   ("Jang-ui's Converted Power Room", "H6", "Legendary. The enclosed generator room on the bottom floor of NuriGO Mall, next to the Robo Dog agility course. It's a white single door with a NO ACCESS sign on its left. The floor is dark, so bring night vision (reported)"),
   ("Old Barber Shop", "I7", "Rare. The barber shop next to the crab shack on the south side of Songdo Wharf"),
   ("Hazard Storehouse", "I5", "Rare. The material storage warehouse south of the cooling towers, Haneul Nuclear Reactor: look for the white STORAGE shed with a light-blue door"),
   ("Coin Mining Den", "G6", "Rare. The e-coin mining lab in an upper apartment east of the westernmost gas station, NuriGO West: a grey office door beside a red fire alarm. Go in by the open doorway left of the LISDEN shop, on the side facing away from the gas station, and take the red-railed stairs to the third floor; a roof door leads to the same stairs. Mostly server racks, computers, footlockers and bags inside (reported). Reported as a reward from Operation Shopping Hacks"),
   ("Supreme Leader's Bunker Access Card", "B6", "Legendary. The Supreme Leader's Bunker deep in the Chang-san Air Base bunker; Bale cloned its credentials onto a new card. Reported as a reward from Operation Iron Citadel, and as a drop from Bale"),
   ("Roze's High-Rise Armory", "G6", "Legendary. The upstairs offices of the Netshin Tech Complex, The Grid. Reported as a reward from Operation Grid Assault. Take the elevator shaft on the right of the ground floor to the balcony, then the stairs to about floor 14: a teal door on the right (reported)"),
   ("Hoesik Supply Room", "D8", "Epic. The locked room upstairs in the southernmost two-storey office building at the Rice Mill, Imjin Farmland, not the main mill building: a brown single door beside a pale-blue wall; guides don't agree which floor. Random loot, and used up when you open the door"),
   ("Mill Explosives Lab", "D8", "Uncommon. The Explosives Lab in the Rice Mill, Imjin Farmland. The key has been seen on the control-room desk (Comms Station Six), and is also reported upstairs in a two-storey building at the mill, in a room locked from inside: climb the pipe from the awning to the roof and drop in through the window. Guides don't agree on the lab's door. The most detailed one puts it on the top floor of the main mill building, a light grey metal door along the corridor from the control room, and says it opens without the key and that three green lockers and a rifle case are inside. Others say it's underground, across a flooded section"),
   # in the game's loot tables (dmz.tips atlas, 2026-11-12); doors not found yet
   ("The Citadel Side Access", "B3", "Uncommon. Found on bodies and in jackets and military duffles. Reported to open the Citadel's side and roof doors, security grilles with Korean text above them, 14th Political Prison. One guide still lists the door as unconfirmed"),
   ("Downtown Branch Lobby Main", "G6", "Uncommon. Found on bodies and in jackets and military duffles. Players report it opens the glass doors up the front steps of the Hanex Bank branch in The Grid, across the street from NuriGO West"),
   ("The Grid Side Access", "G6", "Uncommon. Players report it opens the door on the west side of The Grid, past the security blockade, straight into the Netshin Tech Complex. Found on bodies and in jackets and military duffles"),
   ("Field Depot", "B5", "Rare. The gear maintenance room on the first floor of the military supply warehouse northeast of the clinic, Chang-san Air Base; the door is reported behind an Ammo Armor Cache. Found on bodies and in jackets and military duffles"),
   ("Prison Encampment Storage", "C3", "Rare. The ordnance storage on the southeast side of the prison camp, 14th Political Prison. It's a thin metal shed with wooden double doors, down the narrow passage between the small white building and the chain-link fence (reported)"),
   ("Utility Maintenance Storage", "H4", "Rare. The maintenance room under the transformer area next to Reactor 01, Haneul Nuclear Reactor. Cross the bridge to the substations, go down on the north side and look for a single door about halfway along the lower passage. Bring radiation gear and a gas mask (reported)"),
   ("Gangbyeon Apartment B", "G7", "Uncommon. Opens Gangbyeon Apartment B in Compound Echo, Hajin River Heights: dark glass doors up a few steps, between sandbags, on the yard side. The key turns up in the compound's rooms, on desks, shelves or in a dresser, including Gangbyeon Apartment A next door (reported)"),
   ("Police Station Armory", None, "Uncommon. Reported to open any Police Station armory: West Cheongun Village, north NuriGO Mall, Revolution Dam and south Pyonghwa Village. The key turns up in police station offices, on the desk or the floor under it, on the floor left of the way in, on the furniture to the right, or on top of the yellow drawers. In NuriGO Mall and at Wolves Stadium the armory is in the basement: grey double doors by the cells (reported). Whether it is the same key as the Police Station Key isn't known yet"),
   ("Police Station Key", None, "Uncommon. Comes in the Recon Equipment Kit (DMZ level 19). Reported to open the Police Station Armory in the basement of the Pyonghwa Village station, and some say the Revolution Dam one too"),
   ("Air Base Access Card - Multi Use", "B5", "Epic. Opens doors around Chang-san Air Base, and can be used more than once"),
   ("Weapons Mod Workshop", "B5", "Rare. The weapons workshop on the second floor of the military repair garage, directly west of the clinic, Chang-san Air Base"),
   ("Commandant Office", "B5", "Epic. The commandant's office on the second floor of Admin Complex No. 2, Chang-san Air Base. Go in at the front, take the back stairs up one flight and turn left: it's the first door on the left (reported)"),
   # dmzcodex.com/keys (2026-10-27)
   ("Haejeok Radio Station", "D6", "Rare. The broadcast room in the white transmitter building under Imjin Suburb's red radio mast. Follow the hallway of framed photos to a brown wooden door with a card reader. Inside are server racks, crates, lockers and a green safe (reported)"),
   ("Hanwoori Art Records Room", "G7", "Rare. The ground-floor records room of the Hanwoori Design Complex, The Grid. Use the main entrance and stay on that floor: it's at the back, past the offices. The Art Complex Gate outside needs a different key (reported)"),
   ("Jin-Tae's Private Lounge", "F4", "Legendary. The upper-floor lounge of the Heavenly Luck Casino: take the lobby elevator to the penthouse, go upstairs and left, follow the passage to its end, then turn right and right again (reported). If the elevator has no power, start the generator in the underground car park. Reported as a drop from Jin-Tae"),
   ("Gorani's Scout Overlook", "D8", "Legendary. The Scout Overlook, reached from the Rice Mill roof, Imjin Farmland. Gorani sometimes drops it"),
   ("The Citadel Main Control Room", "B3", "Uncommon. The Citadel's main control room. Players find it after the East Wing's four-core K9 terminal sequence"),
   # X01 (2026-11-21, dmzcodex.com, dmzmap.com, codcentral.net, thebasedotaku.com)
   ("Small Test Chamber Keycard", "X01 F4", "Epic. Made by encoding an Encodable Blank Keycard as Engineering Access at the Data Center's Keycard Encoder Station (X01 I5); the Supply Depot station doesn't offer it. Opens a room in the Tech Lab, in front of the security checkpoints: a safe and two weapon lockers reported. Used up when the door opens. One player saw Engineering Access show X0 afterwards, so it may be one per deployment"),
   ("The Citadel Secondary Control Room", "B3", "Uncommon. The Citadel's secondary control room and its security station. Players find it after the South Wing controls"),
   ("Kang's Arms Incinerator", "B3", "Legendary. Reported to open the fortified incinerator room in the Citadel's northwestern wing, 14th Political Prison. B3 is a search square, not an exact door. The Scavenger is reported to drop it now and then"),
   ("South Block Armory", "B3", "Legendary. An armory in the Citadel's south arm. Players have found the key on the main control room's counter, though not every match. Leave that room by the front, pass the ammo supply and climb in through the window next to it, then go through the door marked 01 / Armory: it's the dark blue steel door behind a barred gate (reported)"),
   # X01 (Season 1) keys players report (dmzmap, codcentral, gamerant, 2026-11-13); X01 has its own grid
   ("Chol-Min's Stash Room", "X01 E7", "Legendary. Season 1, in X01: the stash room on the Motor Pool's upper level (floor 2), west of the tanks The Wrench hides in. Players report a Legendary Swaegolja LMG inside. The Wrench drops the key, though some say Knuckle does"),
   ("Deep Vault 301 Keycard", "X01 C2", "Legendary. Season 1, in X01: the way into the Deep Vault, and Room 301 inside. The Captain usually drops it. Opening the gate doesn't use it up, so keep it in a Secure Slot; opening Room 301 is reported to"),
   # X01 (Season 1) keycards players report (dmzcodex news and vault guide, codcentral, dmzmap, thebasedotaku, 2026-11-15); X01 has its own grid
   ("Encodable Blank Keycard", "X01", "Epic. Season 1, in X01. Loot one in X01 or print it at the X01 3D Printer in Production Assembly, then encode it at a Keycard Encoder Station: the Supply Depot station (F2) makes Maintenance Access or Executive Access, the Data Center station (I5) makes Engineering Access or Audit Officer Access. Engineering Access makes the Small Test Chamber Keycard"),
   ("X01 Maintenance Room Keycard", "X01 E5", "Rare. Season 1, in X01. Encoded as Maintenance Access at the Supply Depot station. Opens the Maintenance Room on the third floor of Production Assembly, next to fenced pipework. A few guides list the card as Epic"),
   ("X01 Audit Room Keycard", "X01 G5", "Epic. Season 1, in X01. Encoded as Audit Officer Access at the Data Center station. Opens the Audit Room up the stairwell on the east side of the Main Warehouse hall"),
   ("X01 Executive Room Keycard", "X01 C5", "Legendary. Season 1, in X01. Encoded as Executive Access at the Supply Depot station. Opens the Executive Room on the second floor of the Admin Offices; players report the Deep Vault 406 Keycard on its desk, though not every match"),
   ("Deep Vault 106 Keycard", "X01 D2", "Legendary. Season 1, in X01. Opens the Deep Vault gate and Room 106. Some guides say the Data Center's Lieutenant, Knuckle, drops it; where it first turns up isn't confirmed"),
   ("Deep Vault 406 Keycard", "X01", "Legendary. Season 1, in X01. Opens the Deep Vault gate and Room 406 (up the stairs marked 4); opening the room uses it up. Reported on the desk in the Executive Room, which needs an Executive Access keycard, though not every match"),
   # web guides (2026-11-24); dmzhub.gg and dmzcodex.com were not reachable
   ("X01 Vault DRC Locker", "X01 C2", "Ultra. New in Season 1. The DRC Weapons Locker in the Deep Vault's Core Room, X01. The Hajin DRC keys and the numbered Deep Vault keycards don't open it. Where it drops isn't confirmed: one player reports it from Blix and another from a jacket"),
   # dmzcodex.com/items (2026-12-02); X01 has its own grid
   ("Superintendent's Office", "X01 F4", "Epic. Season 1, in X01. Opens the office across the raised platform in the Main Warehouse: climb the crate and low wall, follow the railing past the blue barrels and look for the green card reader. One opening gave Human Trial Records: R-18 from a shelf. Where to find the card isn't known yet"),
   ("Archive Closet", "X01 H5", "Epic. Season 1, in X01. Opens a grey double door with a green card reader and a red no-entry sign in the Data Center server rooms (one route is the second floor east of Production Assembly); the door beside it is locked from inside. Where to find the card isn't known yet"),
   # dmzcodex.com/items (2026-12-03)
   ("Netshin Security Office", "G6", "Rare. A security office in the Netshin Tech Complex, The Grid; not the same room as the Netshin IT Room. It's reported on floor 14, on the server-room side: turn left, left again, and it's the first door on the right. The key is reported in rooms 702 and 703 of Hotel Lucera, or the conference room up there. A note inside has the code for one of the two Hanex Bank vaults: see Design Center Director's Office"),
   ("Design Center Director's Office", "G7", "Rare. The director's office at the top of the Hanwoori Design Complex, The Grid; not the Hanwoori Art Records Room. G7 is the building's square. The key is reported on desks in Minsok Art School, though not every match. A note inside has the code for one of the two vaults upstairs in the Hanex Bank tower, and the Netshin Security Office has the other. Each vault holds a note with three digits: enter both, 1/2 then 2/2, at the laptop on the DBN Headquarters roof to call in a free care package. The codes change every match (reported)"),
   ("The Citadel East Wing", "B3", "Uncommon. Opens the East Wing of the Citadel, 14th Political Prison. B3 is a search square, not an exact door. Where to get the key isn't known yet"),
   ("The Citadel East Wing Office Key", "B3", "Uncommon. Opens the East Wing Office in the Citadel, 14th Political Prison, a different room from the East Wing itself. dmzhub's map pins the door in C3, on the edge of the square. One guide's way in: a small concrete building outside, down its stairs and along the corridors to a door with a large barred window. Where to get the key isn't known yet"),
   ("Air Base Armory Card - Single Use", "B5", "Legendary. Opens the Chang-san Air Base armory once. In Operation Iron Citadel, take the Air Base Access Card - Multi Use to the Server Room terminal in Admin Complex No. 2 to turn it into this card. Whether it turns up anywhere else isn't known yet"),
   ("Staff Emergency Exfil Keycard", "X01", "Epic. Season 1, in X01. Opens the Emergency Egress Shafts marked on the X01 Tac Map, a way out besides the lifts. Its printer recipe, for the X01 and FOB printers, is an X01 Orders page 4 reward; one was also found on a loot run in the flooded Bio Lab"),
   ("Black Keycard", None, "Codmunity lists it as a drop from The Chemist at the Haneul Nuclear Reactor. What it opens and its rarity aren't known yet; it may be another name for The Chemist's Secure Armory key"),
   ("Boathouse Key", None, "A mission key in Operation Fallen Ember: Colossus drops it in the warhead fight, and it opens the boathouse garage door for the boat escape. Its rarity and sell value aren't known yet"),
   # dmzcodex.com/items (2026-12-04)
   ("Fire Station Storage Key", None, "Uncommon. Opens the Fire Station Storage room upstairs in a fire station: a brown single door by the stairs with the yellow-and-red striped wall. The key names the Cheongun Village, NuriGO and Imjin fire stations, and players have opened one at each. Look one floor up from the entrance: one was on the meeting-room table in Cheongun, another on a restroom sink in NuriGO. Players found Biomaterials and Synthetics in its yellow chemical cabinets"),
   # dmzmap.com/keys and its safe locations guide (2027-01-01)
   ("Mill Bunker", "D8", "Rare. The locked bunker under the middle building of the Rice Mill, Imjin Farmland. A safe sits in the corner below a red no-smoking sign, next to long green weapon crates. The compass reads Mill Bunker Access inside (reported). Where to get the key isn't known yet"),
   ("Gangbyeon Apartment A", "G7", "Opens the glass double doors of Gangbyeon Apartment A in Compound Echo, Hajin River Heights, the block next to Gangbyeon Apartment B (reported). G7 is the compound's square. Its rarity and where to get it aren't known yet"),
   ("Hotel Lucera Lobby", "H7", "Opens the glass street door into the lobby of Hotel Lucera, The Grid (reported). H7 is the hotel's square. Its rarity and where to get it aren't known yet"),
  ])},
 {"id": "valuables", "title": "Valuables", "symbol": "diamond.fill",
  "intro": "Gem-icon loot: sell it for DMZ Cash or put it toward FOB upgrades.",
  "rows": rows([
   ("R-18: Grade 3 Bio-Toxin", "$50,000", "Ultra. New in Season 1, found in X01"), ("Gilded Guardian of Allegiance", "$30,000", "Ultra. New in Season 1, found in X01"),
   ("Gold Bar", "$25,000", "Ultra. Also a reward from Silent Ledger"), ("Gold Skull", "$25,000", "Ultra"),
   ("Gilded Medal of Absolute Loyalty", "$15,000", "Legendary. Safes, supply crates and weapons lockers"),
   ("Weapons Grade Isotope", "$12,000", "Legendary. Modern computers, server racks and crashed UAV hatches"),
   ("Sanctioned Assassination List", "$10,000", "Legendary"),
   ("Human Trial Records: R-18", "$8,000", "Epic. Modern computers, server racks and safes"),
   ("Gilded Maritime Relic", "$7,000", "Epic. Safes, supply crates and chemical storage"),
   ("Ceramic Pup of Loyalty", "$6,000", "Epic. Safes, supply crates and chemical storage"),
   ("Foreign Intelligence Targets", "$5,000", "Epic. Five are needed for MIA Recovery Discount III"),
   ("Cipher Code Ledger", "$5,000", "Epic"), ("W.M.D Manifest", "$5,000", "Epic. Reported in the safe at Compound Alpha during the Signal Breaker Dynamic Op. Five are needed for MIA Recovery Discount III"),
   ("Parachute", "$5,000", "Legendary"),
   ("Animal Trial Records: R-4", "$3,000", "Rare. Modern computers, server racks and safes"),
   ("R-4 Bio-Compound", "$3,000", "Rare. Modern computers, server racks and crashed UAV hatches"),
   ("Medal of Unquestioning Service", "$2,500", "Rare. Safes, supply crates and weapons lockers"),
   ("Revive Pistol", "$2,500", "Legendary"), ("Fulton Drop Marker", "$2,500", "Ultra"),
   ("Encrypted Archive", "$2,000", "Rare. Found in the Heavenly Luck Casino storage and counting rooms, and the Mirae Electrical Room"), ("Medkit", "$2,000", "Epic"),
   ("Cash Bag", "$1,500", "Rare. Carried out of the casino vault during Silent Ledger"),
   ("North Korean Bayonet", "$1,000", "Uncommon. Players report it in the trench line between Hajin City and the Haneul Nuclear Reactor; it isn't always there. One guide says the Stash has no option to sell it"), ("Keys", "$100", "Every key sells for $100"),
  ])},
 {"id": "threat", "title": "Threat levels", "symbol": "exclamationmark.triangle.fill",
  "rows": rows([
   ("Low", None, "Imjin Farmland, Cheongun Village, Mirae General Hospital, Songdo Wharf"),
   ("Medium", None, "Cheonwang Peak Array, Wolves Stadium, Hajin River Heights, NuriGO East"),
   ("High", None, "14th Political Prison, Heavenly Luck Casino, NuriGO West, Haneul Nuclear Reactor"),
   ("Critical", None, "The Grid, The Citadel, Chang-san Air Base (outside)"),
   ("Extreme", None, "Chang-san Air Base bunker, Nenshin Tech Complex"),
  ])},
 {"id": "infil", "title": "Infil", "symbol": "airplane",
  "rows": rows([
   ("On foot", "Free", "Random spot"), ("Polaris Dagor A1", "$5,000", "Random spot"),
   ("LTV", "$25,000", "Random spot. Unlocked by Operation Iron Citadel"),
   ("Helicopter", "$50,000", "Flown in from the FOB. Unlocked by Operation Grid Assault"),
   ("Cargo Plane", "$100,000", "Pick your exact drop point. Unlocked by Operation Fallen Ember"),
   ("Neutral or Contested lobby", "Season 1 Reloaded", "Hajin only, from 2 December. Pick it before you deploy. In a Neutral lobby there are no fights between operators: everyone else is marked friendly, and Story Missions run there. A Contested lobby keeps PvP and pays 20% more Player and Weapon XP, rarer container loot and more Lieutenant weapon and key drops, plus Danger Pay bonus cash each match. On 16 December PvP playlists got more XP, and on 18 December Contested Hajin got more Operator XP and a reported 30% more Danger Pay. X01 is always PvP, even when you go down from a Neutral lobby"),
   ("X01 (Season 1)", "Elevator", "An underground GRANIT Arms facility in Hajin's far north-west, just north of the 14th Political Prison (the Iron Citadel spawn is closest). Open the gate on the east side with the wall switch, use the keypad, and the squad readies up in the elevator. No keycard needed. Inside: Cargo Bay, Control Room, Power Generators, Admin Offices, Main Warehouse and Motor Pool. One exfil plus the Final Exfil; toxic gas spreads after 20 minutes"),
   ("X01: Cargo Bay keypad room", "Code changes", "Up the stairs at the north end of the Cargo Bay, on the west wall. The four-digit code is new every match and written in red ink in one of three places: above the toilets in the bathrooms at the south end of the Cargo Bay, on the main whiteboard in the Control Room, or inside the cupboard on the south wall of the Supply Depot's upstairs west office. If it's in none of them, it isn't there that match. Inside are a few random loot boxes (reported)"),
  ])},
 {"id": "ops", "title": "Missions & payouts", "symbol": "target",
  "rows": rows([
   ("Dynamic Operations", "$10-20K", "Paid into your Bank per op, plus a Supply Drop that improves with each success"),
   ("Critical Extraction", "$25,000", "Mirae General Hospital. Get General Kang out alive. Also rewards a Defibrillator"),
   ("Silent Ledger", "$25,000", "Cheongun Village. Also a Gold Bar and a Polaris Dagor"),
   ("Shopping Hacks", "$25,000", "NuriGO Mall. Also Night Vision Goggles"),
   ("Robbery", None, "Extract $5,000 in cash value"),
   ("Story Missions", "Weekly", "Finish a random one three times a week for the weekly rewards"),
   ("Reduce Bounty", "$5,000", "At a Bounty Station. Four kills make you Wanted"),
  ])},
 {"id": "rules", "title": "Exfil & death", "symbol": "figure.run",
  "rows": rows([
   ("Exfil", None, "Green smoke marks the helicopter exfils. Call it in and hold the area until it lands. A Fulton balloon or a Flare also gets you out; flares are loud and visible from far away"),
   ("Only extracted loot counts", None, "Anything outside your Secure Slots is lost if you don't make it out. Dog tags and bosses' guns only count once extracted"),
   ("Recipes and Weapon Manuals", "$5,000", "Used up when you extract with them: the recipe goes to your printer, the Weapon Manual to the Gunsmith"),
   ("Dying", None, "Your gear stays in Hajin. A squadmate can rescue you as MIA; the rescue costs more the more Traits you have. Traits are kept"),
   ("Failed exfil", None, "You still get the XP"),
   ("Radiation", None, "The Reactor needs radiation gear and a gas mask. Radiation Blockers help in irradiated areas"),
   ("X01: exfil lift", None, "Find the active lift on the Tac Map, use the control beside it and hold the room until it arrives. Get in and stay in: it leaves about 25 seconds after boarding starts, and calling it doesn't extract you by itself (reported)"),
   ("X01: Emergency Egress Shafts", "Staff keycard", "Near the Cargo Bay and in the Medical Wing. The Medical Wing one is a narrow metal door with black and yellow stripes low down. A Staff Emergency Exfil Keycard opens it, and expect to use the card up. Go inside and wait for the countdown to finish (reported)"),
   ("X01: Power Generators gate", "Remote Module", "Get the Remote Module from Wheelson and use it on the lower console on the west side of the Power Generators. Turn off the power at the terminal upstairs, go back down and hold the wheel to raise the gate. Letting go drops it, so send the squad through first. Whether you can do it reliably alone isn't known yet (reported)"),
  ])},
 {"id": "prestige", "title": "Operator Prestige", "symbol": "star.fill",
  "intro": "An operator can Prestige once it has 18 Trait Points (spent or not) and isn't MIA. You pay the cash and hand in the gear below, equipped on the operator, and all of it is used up along with every trait you picked. In return the operator gets a random permanent trait. It can hold up to three, and from Prestige 4 you're offered a new one to swap in or turn down. Move anything you want to keep into your Stash first; Secure Slots don't protect it.",
  "rows": rows([
   ("Prestige 1", "$200,000", "Hand in 2 weapons with 3 attachment slots (Rare or better), a Rare or better plate carrier and backpack, and 4 Rare or better ingredients"),
   ("Prestige 2", "$300,000", "Hand in 2 weapons with 4 attachment slots, an Epic plate carrier and backpack, and 4 Epic ingredients"),
   ("Prestige 3 and later", "$500,000", "Hand in 2 weapons with 4 attachment slots, a Legendary plate carrier and backpack, and 4 Legendary ingredients"),
   ("If Prestige won't go through", None, "Activision is looking into a Prestige bug. Its workaround is to equip Rare weapons with three attachment slots that have never had four or more attachments; just removing an attachment doesn't count"),
  ])},
]
for s in guide:
    for r in s["rows"]:
        for k in [k for k, v in r.items() if v is None]: del r[k]

import importlib.util, os
_spec = importlib.util.spec_from_file_location("video_data", os.path.join(os.path.dirname(os.path.abspath(__file__)), "video_data.py"))
_vd = importlib.util.module_from_spec(_spec); _spec.loader.exec_module(_vd)
_vd.apply(guide, rows)
items = _vd.build_items(guide, markers)
_w = json.load(open(os.path.join(os.path.dirname(os.path.abspath(OUT)), "weapons.json")))
_weapons = {(w["name"] if isinstance(w["name"], str) else w["name"]["en"]): w["weaponId"] for c in _w["categories"] for w in c["weapons"]}
items = _vd.link_rows(guide, items, _weapons)
trees, traits = _vd.build_traits(guide)
_vd.group_bosses(guide)
_vd.check_upgrades(guide)
_vd.sweep_oct20(guide, markers, items)
_vd.structured_ops(guide)
_vd.relink(guide, items, {'bosses', 'kits'})
_vd.polish(guide, items)
_vd.tier_upgrades(guide, items)
_vd.new_pictures(items)
_vd.sell_values(items)
_vd.key_pictures(items)
_vd.fob_pictures(items)
_vd.key_sources(items, markers, CODEX["keys"])

cats = [{"id": c[0], "name": c[1], "symbol": c[2], "color": c[3], "visible": c[5], **({"blurb": CAT_BLURB[c[0]]} if c[0] in CAT_BLURB else {})} for c in CATS]
data = {"version": "0.9.84", "updated": "2027-01-01",
        "map": {"image": "hajin_map", **({"imageURL": MAP_IMAGE_URL} if MAP_IMAGE_URL else {}), "credit": "Map: Activision Hajin DMZ Tac Map"},
        "threatLevels": ["Low", "Medium", "High", "Critical", "Extreme"],
        "categories": cats, "markers": markers, "guide": guide, "items": items, "traitTrees": trees, "traits": traits}
json.dump(data, open(OUT, "w"), ensure_ascii=False, indent=1)
print(len(markers), "markers", counts, sum(len(s["rows"]) for s in guide), "guide rows")
