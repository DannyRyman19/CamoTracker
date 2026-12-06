# Black Ops 4 camos — from the Call of Duty Wiki and Zombacus

Sources:
- callofduty.fandom.com "Weapon Camouflage/Call of Duty: Black Ops 4", read through the wiki's API in Chrome on 2026-12-06.
- zombacus.com/camotracker/bo4-zombies (weapon lists only).

## Multiplayer, Performance (confirmed on the wiki)

| Camo | AR, SMG, TR, LMG, P | Snipers | Shotguns | Launcher |
|---|---|---|---|---|
| Hunt | 5 headshot medals | 5 One Shot One Kill | 5 one-hit shotgun kills | destroy 5 scorestreaks |
| Patrol | 10 | 10 | 10 | 10 |
| Panther | 15 | 15 | 15 | 15 |
| Monsoon | 20 | 20 | 20 | 20 |
| Agitator | 30 | 30 | 30 | 30 |
| URD | 40 | 40 | 40 | 40 |
| Bengal | 50 | 50 | 50 | 50 |
| Massacre | 75 | 75 | 75 | 75 |
| Red Tiger | 100 | 100 | 100 | 100 |

## Technical camos

- **Multiplayer:** Roller Rink, Mother of Pearl, Purple Hex, Penthouse, Spectrum. The wiki leaves the challenges blank (see `../bo4.md`, bosslobbies).
- **Zombies:** Gutter Ball, Spore, Red Hex Redux, Emerald UG, Silverfish. No counts on the wiki.
- **Blackout:** Fast Times, Red Oyster, Stealth Hex, Yacht Club, and Infiltrator (from `../bo4.md`).

## Zombies Performance and Blackout Performance

- **Zombies:** Overgrowth, Tundra, Rend, Tropic, Roil, Mangrove, Clash, Dune, Green Tiger. No counts on the wiki or Zombacus; per-camo wiki pages redirect to the overview.
- **Blackout:** Grassland, Desert Fox, Coral Panther, Radar, Roll, Urban, Platoon, Frost, Blue Tiger. These are bought with Paint Cans.

## Mastery (all three modes)

- **Gold:** complete all camo unlocks for the weapon.
- **Diamond:** Gold on all weapons in a class.
- **Dark Matter:** Diamond in all weapon classes.

## Zombies weapons (Zombacus order)

The Dark Matter and class progress percentages exclude DLC weapons.

- **AR:** ICR-7, Maddox RFB, KN-57, Hitchcock M9, Rampart 17, Vapr-XKG, Grav, Swat RFT, Peacekeeper, AN-94, DoubleCross
- **SMG:** Escargot, MX9, Spitfire, Saug 9mm, GKS, Cordite, M1927, MP-40, Daemon 3XB, Switchblade X9, VMP, MicroMG 9mm
- **TR:** Swordfish, Essex Model 07, ABR 223, Auger DMR, S6 Stingray, M16
- **LMG:** Titan, Hades, VKM 750, Zweihander, Tigershark
- **Sniper:** SDM, Paladin HB50, Koshka, Outlaw, Vendetta, Locus, Havelina AA50
- **Secondaries** (one class in Zombacus): Bowie Knife, Welling, Mozu, M1897 Trebuchet, Strife, RK 7 Garrison, SG12, Hellion Salvo, MOG 12, KAP 45, Rampage, Ballistic Knife, Argus, Reaver C86

## Zombies counts (Zombacus, read 2026-12-06)

The full per-weapon table is in `convert_classic.py` (`BO4_ZM_PATTERNS`, `BO4_ZM_OF`). It was read from zombacus.com's own tracker script (`/scripts/camotracker.js`, function `load`). Here is a summary:

- **Performance:** one running count.
  - Headshot kills for most guns. AR, SMG, TR and LMG launch guns go 100 → 3,600; most later guns go 50 → 1,800.
  - Snipers go 25 → 1,200, and pistols 50 → 2,400.
  - Kills for the shotguns, Hellion Salvo, Bowie Knife and specials.
- **Technical:**
  - Kills while Pack-a-Punched.
  - Kills with no attachments and kills with an optic and 5 attachments. Some guns use no Perks and 4 Perks instead.
  - Heavy Zombie kills.
  - Mini-Boss kills. The M1927 uses Vermin instead.
  - The Bowie Knife, Ballistic Knife and Reaver use Insta-Kill, crawler and Perk challenges.
- **Pictures:** the pictures of the Zombies-only guns and the DoubleCross came from zombacus.com/images/guns/, cut out with `cut_out_guns.swift`.
