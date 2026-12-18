extends RefCounted
## Advantages and disadvantages as GAME.EXE keeps them: a 0x38-byte struct at player +0x17A, the same layout as a
## magic item's ADV block. Here a Dictionary; codes 9-50 set fields (0x53299, table
## 0x532B1); worn magic items are merged in every frame (0x53842); the result is written to the stat keys the
## consumers read:
##   resist / immune / low_tol / crit_weak: element bit masks (+0x18, +0x19, +0x25, +0x26; ADV code - base = bit)
##   acute_hearing +0x1A, absorb +0x1B, rapid +0x1C, regen_health +0x1D, regen_sp +0x1E, athleticism +0x1F,
##   sp_mult +0x20 (x/256; 0 = unset), adrenaline +0x24, no_sp_regen +0x27, forbidden +0x28 (weapon class bits),
##   armour_limit +0x29 (0 = unset), no_shield +0x2A, material_limit +0x2B (0 = unset)

const MULTIPLIERS := [0x100, 0x180, 0x200, 0x300]   # code (0xEFDED + 4 x code, codes 25-28); read at export too
const OWN_DEFAULTS := {"sp_mult": 0x100, "armour_limit": 3, "material_limit": 10}   # assumed: no disadvantage = no limit
const FLAGS := ["acute_hearing", "absorb", "rapid", "regen_health", "regen_sp", "athleticism", "adrenaline",
	"no_sp_regen", "no_shield"]
const MASKS := ["resist", "immune", "low_tol", "crit_weak", "forbidden"]
const MINIMUMS := ["sp_mult", "armour_limit", "material_limit"]
# stat key each field is written to (the existing spell and potion code reads the first group)
const STAT_KEYS := {"resist": "element_resistant", "immune": "element_immune", "low_tol": "element_low_tolerance",
	"crit_weak": "element_weak", "absorb": "absorb_advantage", "rapid": "rapid_healing",
	"no_sp_regen": "no_spell_point_potions", "acute_hearing": "acute_hearing", "regen_health": "regen_health",
	"regen_sp": "regen_sp", "athleticism": "athleticism", "adrenaline": "adrenaline", "forbidden": "forbidden_weapons",
	"no_shield": "no_shield", "sp_mult": "sp_multiplier", "armour_limit": "armour_limit", "material_limit": "material_limit"}


static func empty() -> Dictionary:
	var a := {}
	for k: String in FLAGS:
		a[k] = false
	for k: String in MASKS + MINIMUMS:
		a[k] = 0
	return a


## A struct from ADV codes (0x53299).
static func from_codes(codes: Array) -> Dictionary:
	var a := empty()
	var mults: Array = MULTIPLIERS
	for cv: Variant in codes:
		var c := int(cv)
		if c >= 9 and c <= 13:
			a["resist"] = int(a["resist"]) | (1 << (c - 9))
		elif c >= 14 and c <= 18:
			a["immune"] = int(a["immune"]) | (1 << (c - 14))
		elif c >= 19 and c <= 24:
			a[["acute_hearing", "absorb", "rapid", "regen_health", "regen_sp", "athleticism"][c - 19]] = true
		elif c >= 25 and c <= 28:
			a["sp_mult"] = int(mults[c - 25])
		elif c == 29:
			a["adrenaline"] = true
		elif c == 30:
			a["no_sp_regen"] = true
		elif c >= 31 and c <= 35:
			a["forbidden"] = int(a["forbidden"]) | (1 << (c - 31))
		elif c >= 36 and c <= 38:
			a["armour_limit"] = c - 36
		elif c == 39:
			a["no_shield"] = true
		elif c == 40:
			a["material_limit"] = 8
		elif c >= 41 and c <= 45:
			a["low_tol"] = int(a["low_tol"]) | (1 << (c - 41))
		elif c >= 46 and c <= 50:
			a["crit_weak"] = int(a["crit_weak"]) | (1 << (c - 46))
	return a


## 0x53842: flags and masks ORed in; the multiplier and the two limits take the lower value, and only when the
## item's is non-zero (so ADV 36, value 0, does nothing).
static func merge(into: Dictionary, item: Dictionary) -> void:
	for k: String in FLAGS:
		into[k] = bool(into.get(k, false)) or bool(item.get(k, false))
	for k: String in MASKS:
		into[k] = int(into.get(k, 0)) | int(item.get(k, 0))
	for k: String in MINIMUMS:
		var v := int(item.get(k, 0))
		if v != 0:
			into[k] = mini(int(into.get(k, v)), v) if into.has(k) else v


## The character's own struct (character creation). Kept in stats["advantages_own"]; the first call builds it from the
## stat keys the character file already set, so a character's own flags survive the rebuild.
static func own(stats: Dictionary) -> Dictionary:
	if not stats.has("advantages_own"):
		var a := empty()
		for k: String in STAT_KEYS:
			var key: String = STAT_KEYS[k]
			if stats.has(key):
				a[k] = stats[key]
		for k: String in OWN_DEFAULTS:
			if int(a[k]) == 0:
				a[k] = OWN_DEFAULTS[k]
		stats["advantages_own"] = a
	return stats["advantages_own"]


## The manual gives the Breton "a high resistance to the destructive powers of magicka", the High Elf a weakness ("more
## susceptible to spells") and the Nord "resistance to cold, even magical frost"; GAME.EXE gives no race an element
## trait. Here they are the advantages' own element masks: Breton increased resistance to Magic (the Magicka element,
## spells.gd MAGICKA, bit 1: the element of raw magic), High Elf low tolerance to Magic, Nord increased resistance to
## Cold (ICE, bit 4). Race ids: portrait.gd RACE_CODES (rd, br, no, hi, dk, wd). A mask the character (or a worn item)
## already holds for that element wins: immunity and critical weakness are stronger, and a chosen resistance or low
## tolerance is the character's own pick, so the race's trait only fills an element left unset. Not in a deathmatch,
## team or flag game (player.gd _race_trait_on).
const RACE_TRAITS := {1: ["resist", 1], 2: ["resist", 4], 3: ["low_tol", 1]}
const ELEMENT_KEYS := ["resist", "immune", "low_tol", "crit_weak"]


## `adv` with the race's trait ORed in where no element mask already has its element.
static func add_race_trait(adv: Dictionary, race: int) -> void:
	if not RACE_TRAITS.has(race):
		return
	var key: String = RACE_TRAITS[race][0]
	var bit: int = RACE_TRAITS[race][1]
	for k: String in ELEMENT_KEYS:
		if int(adv.get(k, 0)) & bit:
			return
	adv[key] = int(adv.get(key, 0)) | bit


static func write_stats(stats: Dictionary, adv: Dictionary) -> void:
	for k: String in STAT_KEYS:
		var dflt: Variant = 0
		if k in FLAGS:
			dflt = false
		stats[STAT_KEYS[k]] = adv.get(k, dflt)


## Athleticism in the walk speed (0x3F4BD): the Spd term v = Spd x 0x1B3/256 gains v x 0x11A/256; the move speed
## is (v + 128) units/s forward. The port's walk speed is the fixed 2.0 m/s, so it scales by the ratio.
static func athletic_walk_factor(spd: int) -> float:
	var v := spd * 0x1B3 / 256
	var va := v + v * 0x11A / 256
	return float(va + 128) / float(v + 128)
