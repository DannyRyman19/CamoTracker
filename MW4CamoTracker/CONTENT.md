# MW4 Camo Tracker: updating content

How new weapons, camos, seasons and fixes reach installed apps **without an
App Store update**, and how to control what the notification says. Written so
that a request like "add these Season 1 weapons and announce it" or "fix the
Frostbite count, don't notify anyone" can be carried out from this page alone.

## How it works

The app ships with a copy of the data and checks a manifest on the CDN for
anything newer.

| What | Where |
|---|---|
| The data you edit (source of truth) | `MW4CamoTracker/Resources/weapons.json`, `multiplayer.json`, `warzone.json`, `dmz.json` |
| What installed apps download | `Data/MW4/` (same four files plus `manifest.json`), served by camo-track.app from Cloudflare (`Tools/images-worker/deploy.sh`; app 1.0.11 and earlier read jsDelivr from the `master` branch; a file the host fails to serve is fetched from raw.githubusercontent.com instead) |
| The script that copies one to the other | `MW4CamoTracker/Tools/publish_data.py` |
| A local editor for the JSON, with image upload | `python3 MW4CamoTracker/Tools/editor/serve.py` |
| Weapon and camo images | `Images/Guns/MW4/`, `Images/Camos/MW4/` in this repo, served at `https://camo-track.app/Images/...` by the `camo-track-images` Worker (static assets, free); run `MW4CamoTracker/Tools/images-worker/deploy.sh` after adding or changing images |

An installed app fetches `manifest.json` when it opens, and again in the
background every few hours when iOS allows. For each file whose `version` in
the manifest is **higher** than the one it has, it downloads that file. It
starts on the newer of its bundled copy and its last download, so the copy
inside an app update wins over an older download. If the
check ran in the background and found something, it posts one notification.

Nothing is live until the commit is **pushed to `master`**.

## The three things you will be asked for

Every one of them is the same four steps: edit `Resources/`, bump the
`version` of each file you touched, run the publish script, commit and push.
Only the publish flags differ.

### 1. New content with an announcement (a season, new weapons)

```sh
python3 MW4CamoTracker/Tools/publish_data.py \
  --title '{"en": "Season 1 is live", "de": "Season 1 ist da", "es": "Ya está aquí la Temporada 1", "fr": "La Saison 1 est là", "nl": "Seizoen 1 is er"}' \
  --body  '{"en": "New weapons and camos to track.", "de": "Neue Waffen und Tarnungen zum Verfolgen."}'
```

Plain text instead of JSON means English only: `--title "Season 1 is live"`.
A language you leave out falls back to English. Either flag can be used on
its own; the missing line uses the built-in wording.

### 2. A fix nobody needs telling about

```sh
python3 MW4CamoTracker/Tools/publish_data.py --silent
```

The corrected data downloads as usual and no notification is posted.

### 3. An ordinary update

```sh
python3 MW4CamoTracker/Tools/publish_data.py
```

Posts the built-in notification: "New Content Available", with a body naming
what changed (Weapons, Multiplayer, Warzone, DMZ).

Add `--dry-run` to any of them to see what would be published and what the
notification would say, without writing anything.

The message belongs to one publish. The script rewrites the manifest's
`notification` block every time data changes, so an announcement or a
`--silent` never carries over to the next update by accident. To change the
message after publishing but before pushing, run the script again with the
new flags.

## Step by step

1. **Edit** the files in `MW4CamoTracker/Resources/` (by hand or with the
   editor).
2. **Bump `version`** at the top of every file you changed (`0.7.0` to
   `0.7.1`). It must be dotted numbers and **higher than the live one**,
   compared number by number: `0.9.12` and `0.10.0` follow `0.9.11`, but
   `0.9.1`, `0.9.11a` or `0.9.11-fix` would never be fetched by anyone (a
   part with letters counts as 0). The publish script refuses to run if a
   file changed and its version did not, if a version isn't plain numbers,
   or if a changed file's version isn't higher than the live copy: the one
   on camo-track.app, and the one on `origin/master` (which can be newer
   until it is deployed). When camo-track.app can't be reached it
   says so and checks `origin/master` alone, as of your last `git fetch`, so
   fetch first.
3. **Publish** with one of the commands above. Read what it prints: which
   files changed, and what the notification will be.
4. **Commit `Resources/` and `Data/MW4/` together and push to `master`.**
5. **Deploy:** `MW4CamoTracker/Tools/images-worker/deploy.sh` puts the data on
   camo-track.app, which app 1.0.12 and later read; it is live there at once.
6. **For older builds,** which read jsDelivr (it caches `@master` for about
   12 hours), open the purge URL for the manifest and each changed file:
   `https://purge.jsdelivr.net/gh/DannyRyman19/CamoTracker@master/Data/MW4/manifest.json`.
   jsDelivr refuses files it hasn't cached yet (the repo is past its 50 MB
   limit); those builds then fetch them from GitHub.
7. **Check it is live:** `curl -s https://camo-track.app/Data/MW4/manifest.json`

## Rules that protect players' progress

Progress is saved against ids, so these matter more than anything else here.
The publish script enforces the first three.

- **Never remove or renumber a `weaponId`.** A weapon that leaves the game
  stays in the file.
- **Never remove or renumber a camo's `itemId`** within a weapon.
- **Never reorder or remove a `prestigeCamos` entry.** Prestige camo ticks
  are saved by position, so a new one goes at the end.
- **Other saved ticks are keys too:** objective `itemId`s, and in
  `hajin.json` each row's `check`, item ids, FOB upgrades, blueprints and
  Gunsmith manuals. The script warns loudly when a publish drops one; if
  that's intended (a retired op), say so with `--allow-removed KEY,KEY` (or
  `--allow-removed all`). Changing a published mode's `trackFrom` strands
  its camo progress and needs `--allow-trackfrom-change`.
- **An objective camo's `itemId` is unique across its whole category**, not
  just its event. Ticks are saved by category and camo `itemId` only, so two
  events in Events that both have a camo `0` share one count (ticking Wager
  Match's once cleared Grinding for Royalty's). A new event's camos take
  fresh numbers: Wager Match uses 10 (11 was a removed placeholder; don't reuse it), Natural Concealment 20, Rally Point
  30, 31 and 2, War on Christmas 40, 41 and 42 (Slay Drop, Warzone only), Event completion (item 105:
  Dusted Chevron, Bygone) 50 and 51, Christmas Truce (DMZ only, item 106) 60,
  so the next event starts at 70.
- **New weapons take the next unused `weaponId`** (one more than the highest
  in `weapons.json`), and need a camo entry in each mode file, or that mode
  shows "no camo data" for them.
- **Leave `baseWeaponCount` alone.** It is the launch roster size, and the
  mode-wide Mastery capstone is gated on it, so a player can finish a new
  weapon in place of a launch one they skipped. Adding weapons does not
  change it.
- **Every piece of text needs all six languages** (`en`, `fr`, `es`, `de`,
  `it`, `nl`). A missing one falls back to English in the app. Weapon and Mastery
  camo names are proper nouns and are the same in every language.

## What the files hold

`weapons.json` (the catalog, shared by every mode):

- `categories[]`: `categoryId`, `name`, `weapons[]`.
- Each weapon: `weaponId`, `name`, `maxLevel`, `unlockRequirement` (a
  sentence; the app reads the unlock level out of its digits), `imageURL`,
  and optional `acquiredBy` (`"battlePass"`, `"event"`, `"armory"`, or
  `"challenge"`, which shows the `unlockRequirement` sentence itself) for a
  weapon with no unlock level that isn't a default one: without it the app
  says "Acquired by: Default". A weapon with `acquiredBy` never reads a level
  out of its sentence ("armory" and "challenge" need the build after 1.0.2). Keep digits out of such a weapon's
  `unlockRequirement` (they'd show as a level). Apps before 1.0.2 ignore
  `acquiredBy` and still say Default.
- `weaponPrestige[]`: the prestige stages after a weapon's normal levels, in
  order. Each has a `name` and a `maxLevel` (`null` means the weapon's own).
  Add or remove entries to change how many times a weapon can prestige.
- `prestigeCamos[]`: the Weapon Prestige camos, the same in every mode, in
  order. Each has a `name` and ticks itself once the weapon reaches its
  `stage` (counting from 1; leave it out for the last stage) and, within it,
  its `level`. `"afterWeaponMaxLevel": true` uses the level after the
  weapon's own `maxLevel` instead (73 on the HAN 86). No level means
  reaching the stage is enough (Pyroclast). `byWeapon` (keyed by `weaponId`
  as a string) can give one weapon its own `name`, `imageURL` or `level`.
  `weaponsNeeded` makes it one camo across weapons: it ticks itself on
  every weapon once that many have reached its stage and level (MW4's
  Deepfield, level 250 on 33; BO7's Cold Snap) and has a row on the
  Mastery tab (in MW4 from the build after 1.0.7; before that it shows on
  each weapon only).

`multiplayer.json`, `warzone.json`, `dmz.json` (one per mode):

- `weaponCamos[]`: `weaponId` and its `camos[]`. Each camo has `itemId`,
  `name`, `tier`, `group` (`"military"` or `"special"`, which section it
  shows in), `unlockLevel` (the weapon level it opens at), `imageURL` and an
  optional `requirement` with `amount`, `unit` and a `description`
  sentence. A Military camo with an `unlockLevel` and no `requirement` is
  ticked automatically once the weapon reaches that level. An `extra`
  camo (shown in its own tab under its `section`, outside the camo chain)
  can wait for `afterCompletionist` (0-2 a Completionist step on the
  weapon, 3 the final camo) and/or `afterItem` (another camo's `itemId` on
  the weapon): MW3's "kills with Gilded" badges and its Prestige camos.
- `objectives[]`: mode-only, non-weapon content (DMZ's missions and
  contracts).
- `completionist` (optional): the four camos after a weapon's camo list.
  `steps` is Gold, Platinum, Harmonic Break in order; each may set `name`,
  `colors`, `requirement` (the default challenge), `byCategory` (a challenge
  per `categoryId`, as a string key), `byWeapon` (a challenge per
  `weaponId`, as a string key, which beats its class's: the Warlord's
  Platinum is `"24"`) and `unlock`: `"weapon"` (opens once
  this weapon has the step before), `"category"` (once as many weapons in
  its class have it as the class had at launch, so a DLC weapon can stand
  in) or `"mode"` (once the launch roster has it). Defaults:
  Gold `weapon`, Platinum `category`, Harmonic Break `mode`. `needed`
  sets how many weapons a `"category"` or `"mode"` gate needs, capped at
  the class or roster size: when the game's "Complete &&1 Gold Camo
  Challenges using Assault Rifles" gets its number, put it here. Every step,
  `final` and Mastery tier can also take an `imageURL` for its picture. A step with no
  challenge is a tick box. `final` is the fourth camo (Divergence in
  Multiplayer): `name`, `colors`, `harmonicBreaksNeeded` (Harmonic Breaks
  across the mode before any weapon with its own gets it; absent means the
  weapon's own is enough).
- `trackFrom` (optional): another mode's name (`"multiplayer"`). This mode
  then uses that mode's camo list, Completionist camos and progress, so the
  grind is one track across modes (a Harmonic Break earned in Warzone counts
  in Multiplayer too). Mastery stays this mode's own. Absent: its own track.
- `specialsAfterMilitary` (optional): `true` keeps a weapon's Specials shut
  until all its Military camos are earned. Absent or `false`: each Special
  opens at its own `unlockLevel` (what the in-game screens show: the HAN 86's
  Smoke opens at level 25, before Military 4).
- `completionist.final.enabled`: `false` drops the final camo, so the track
  ends at Harmonic Break and Mastery builds on Harmonic Break instead.
- `mastery` (optional): the mode's three Mastery camos. `unlock` picks how
  they work, and any `tier1`..`tier3` can pick its own with `kind` (same
  values), so the tiers can differ: tier 1 per weapon, tiers 2 and 3 for
  the mode.
  - `"count"` (default): one tier at a time for the mode, once
    `weaponsNeeded` weapons have the last Completionist camo (absent counts
    are a third, two thirds and all of the launch roster).
  - `"challenge"`: the tier is a per-weapon challenge like Platinum: set
    `requirement`, `byCategory` and/or `byWeapon`, and `unlock`
    (`weapon`, `category` or `mode`, with an optional `needed` count) for
    what opens it beyond the tier before. Defaults: tier 1 `mode` (the last
    Completionist camo on the whole launch roster), later tiers `weapon`.
  - `"mode"`: the tier is one challenge for the whole mode, as the game
    shows them: `requirement` (a tick box without one, or with `amount`
    1). It opens once the tier before is earned and `weaponsNeeded`
    weapons have the last Completionist camo (tier 1: one, the game's
    "Divergence" line; later tiers: none, unless set). A `requirement`
    whose `unit` is `"golds"`, `"platinums"`, `"harmonic_breaks"` or
    `"finals"` counts those across the mode by itself ("Complete 20
    Harmonic Break Challenges"); any other unit is ticked or counted by the
    player. This is what the files use now: Harmonic Break on every weapon
    is the weapon side, and after it the three Mastery challenges count
    with any weapon. App builds before 1.0.1 read `"mode"` as `"count"`
    and ignore `kind`.
  Each tier may also set `name`, `colors` (`"#RRGGBB"` hex: the first is
  the badge colour, all of them the animated gradient) and `imageURL`.

Example, the "Harmonic Break on everything opens the Mastery challenges,
one shared grind" reading: in `warzone.json` and `dmz.json` set
`"trackFrom": "multiplayer"`; in every mode file set
`"completionist": {"final": {"enabled": false}}` (Multiplayer: add it to
its existing block) and `"mastery": {"unlock": "challenge", "tier1":
{"requirement": {...}}, ...}`.

`manifest.json` is generated. Do not edit it by hand. Its `notification`
block is what the publish flags write:

```json
"notification": {
  "title": { "en": "Season 1 is live" },
  "body":  { "en": "New weapons and camos to track." }
}
```

or `"notification": { "silent": true }`.

## Other games (BO7, BO6, MW3, MW2, Vanguard, Cold War, MW 2019, BO2)

Each game in `Resources/games.json` has its own data folder (`path`, e.g.
`Data/CT/MW3/`) and bundled copies named with its `seedPrefix`
(`mw3_weapons.json`...). Publish one with `--game <id>`:

    python3 MW4CamoTracker/Tools/publish_data.py --game mw3 --silent

MW3 and MW2 come from the old MW3 Camo Tracker's lists
(`Data/MW3/Updated_*.json`) through `Tools/games/convert_mw3.py`, which says
where each unlock number comes from. MW2 is the MWII guns as they are in
MW3 (Multiplayer and MW3 Zombies), with their own Gold > Platinum >
Polyatomic > Orion and Golden Ivory > Spinel Husk > Arachnida >
Bioluminescent. Each game's weapon ids put its launch weapons first (MW3's
36, MW2's 51), so a season weapon added later takes the next id.

Vanguard, Black Ops Cold War, Modern Warfare (2019) and Black Ops II (`vanguard`,
`bocw`, `mw19`, `bo2`) come from the first trackers' lists through
`Tools/games/convert_classic.py`, whose notes say what each game's rules are,
where each number was checked and what the old lists had wrong. Edit the
script (or its source list) and rerun it rather than the JSON, then publish
each game with `--game`. They grind differently from MW4:

- **A camo category is one running count.** Spray Paint is ten camos on one
  kill count. Each category is a `section` on the weapon's page; its camos
  share a `counter` (the first counted camo's `itemId`) and the category's
  `unlockLevel`. A camo with a `counter` and a `section` (or an `afterItem`)
  is open with its category rather than after the camo above it. MW 2019's
  first camo in each category comes with the category (no source lists the
  weapon level each opens at): it has the category's `counter` and no
  `requirement`, and is earned once that count is above zero.
- **Mastery camos are tick boxes behind their gates**: Gold once the weapon's
  camos are done, the class camo once enough of the class has Gold
  (`neededByCategory`: the class's launch count, and any weapon counts), the
  last once `needed` weapons have the class camo.
- **Black Ops II stops at Diamond**: `"completionist": {"stepCount": 2}`
  gives a track of two steps and no final camo.
- Pictures from the Call of Duty Wiki (Cold War's camo swatches, mastery
  icons and gun renders; Vanguard's mastery camos and Season Five guns): its
  picture host turns scripts away, so they are saved by hand. Open
  `Tools/games/wiki_images/images.html` in Chrome and follow `place.py`.
  The converter uses whichever are there.
- Known gaps: Vanguard's Season Five weapons (EX1, BP50, RA 225, Lienna 57,
  Valois Revolver) take their class's newest weapon's categories, and their
  attachment categories are tick boxes with no count: nobody published
  those challenges. MW 2019's category unlock levels aren't published either.

Black Ops III and Black Ops 4 (`bo3`, `bo4`) come from the Call of Duty Wiki
and bosslobbies.com through the same script; the notes in
`Tools/games/research/` say where each number comes from and what's still
unknown (BO4's Zombies counts: tick boxes; max weapon levels: approximate).
BO3's Zombies kill camos are `extra` camos on each launch weapon's page.
BO4's three modes each list only their own guns: `"ownWeapons": true` on a
mode in `games.json` shows just the weapons its file has.

A mode in `games.json` can also list the weapon `categories` it covers, for
a game whose modes track different guns; every count in such a mode is over
its own guns. No game uses it at the moment.

## What still needs an app update

- A new mode, or a new kind of content the app has no screen for.
- New interface text (anything in `Localizable.strings`).
- A fourth Mastery tier or Completionist step, or an unlock rule beyond the
  switches above.
- New built-in notification wording. (Custom wording per update does not.)

When an app update does ship, the `Resources/` copies go out inside it as
the starting data, which is why they and `Data/MW4/` are kept identical.

## Things to know

- **The notification only fires from the background check.** Someone who
  opens the app before iOS runs that check gets the new data straight away
  and no notification, which is the right outcome.
- **iOS decides when the background check runs.** It can be hours or days
  after you publish, and it may never run for someone who rarely opens the
  app. There is no server, so there is no "send now".
- **One notification per update per device**, however many files changed.
- **Players in quick tick** (a setting) don't keep weapon levels: every
  `unlockLevel` is shown ("Reach weapon level 25.") but locks nothing, and
  every counter is one tap. The data needs nothing different for them.
- Versions of the app before 1.0 build 8 crashed in the background check and
  never notified. None of those reached the App Store.

## The Hajin guide (DMZ Tac Map and tables)

`Resources/hajin.json` holds the Hajin tab: map markers, categories and every
guide table (level unlocks, recipes, keys...). It publishes with the same
script and reaches apps through the manifest's own `guides` block, which
older app versions ignore. A guide change never posts a notification.

To add a confirmed recipe cost, key room or boss: edit the row in
`hajin.json` (any text can be a plain string or `{"en": ..., "de": ...}`),
bump its `version`, then `python3 MW4CamoTracker/Tools/publish_data.py --silent`,
commit and push. `--silent` matters: the manifest's notification block applies
to whatever update is live, so leaving it out would let the next camo update
go out with the built-in wording instead of its own.

Marker positions are 0 to 1 across and down `hajin_map.jpg`, which is the
official 4096 px Tac Map cropped at x 750, y 740, 2660 px square.

## Notices (a card on the home screen, switched on and off from here)

`Data/CT/notices.json` holds cards the app shows at the top of every mode tab,
in every game: a title, a line or two, an optional button and a close button.
It is not part of `publish_data.py`: there is no version to bump and no
notification. It needs app 1.0.7 or later; older builds ignore the file.

```sh
python3 MW4CamoTracker/Tools/notices.py                      # list and check
python3 MW4CamoTracker/Tools/notices.py on android-testers
python3 MW4CamoTracker/Tools/notices.py off android-testers
```

Then commit `Data/CT/notices.json`, push to `master` and run
`Tools/images-worker/deploy.sh` (app 1.0.12+ reads camo-track.app). The app asks
for the file at launch and each time it comes back to the front. Older builds
read jsDelivr, which keeps its copy for up to 12 hours, so open the purge link the script prints to switch
at once.

To change the words, link or dates, edit the file and run the script with no
arguments to check it. One notice:

| Field | |
| --- | --- |
| `id` | Needed. Closing the card is remembered by `id`: keep it to change the wording quietly, change it to show the card again to people who closed it. |
| `enabled` | `false` is off. Left out counts as on. |
| `title` | Needed. Text per language, as everywhere else (`en` at least). |
| `body` | The smaller text under the title. |
| `url` | Where the button goes. `https://` only; without it there is no button. |
| `action` | `"share"` opens the share sheet with `url` (and `shareText` before it); otherwise the link opens in the browser. |
| `button` | The button's words. A share without them says "Share"; a link to open without them has no button. |
| `shareText` | The message sent along with the link when sharing. |
| `icon` | An SF Symbol name (`person.2.fill`); a megaphone otherwise. |
| `from`, `until` | First and last day shown, `2026-12-31`, UTC, both included. |

Only one card shows at a time: the first in the file that is on, within its
dates and not closed by that player. A notice the app can't read is skipped,
and a file it can't read at all leaves the last good copy showing, which is
why the script refuses to save a broken one.
