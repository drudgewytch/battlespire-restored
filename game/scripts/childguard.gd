extends RefCounted
## Childguard (GAME.EXE flag 0x16FFCE, set at start-up when C:\SPIRE.GRD exists, 0x11319; the installer made that file
## and kept the password, GAME.EXE never asks). The port has it as a setting, off by default, with an optional PIN
## (settings.gd). Its effects, all the original's (names and strings from GAME.EXE, exported to menus.json
## "childguard"; checked by address, never typed here):
## - hit blood (7 sites, 0x42EE8 ... 0x43886): the "on" BSI instead of the "off" one, read at each hit
##   (BloodEffect.spawn)
## - the sheet and inventory body (0x56554): the clothed body (format 0xD69CE) for the variant the code picks; the
##   portrait asks clothed_body() when it composes the body
## - four name swaps at level load (0x255C9-0x25681): a flat whose name starts with a match string takes the
##   replacement BSI; the first only on play numbers 7 and 8 (LevelViewer applies them as it loads)
## - talking heads (0x5AE03): a clip's character 6 becomes '9' when that clip exists (ConversationScreen).
## Switching it takes effect at the next hit (blood), the next draw (body) and the next level load (names).

const Settings := preload("res://scripts/settings.gd")
const Bindings := preload("res://scripts/bindings.gd")


static func on() -> bool:
	return Settings.childguard()


static func strings() -> Dictionary:
	return Bindings.menus().get("childguard", {})


## The hit blood BSI (code: 0xD64E7 with the flag, else 0xD64F2).
static func blood() -> String:
	var b: Dictionary = strings().get("blood", {})
	return str(b.get("on", "BLOD90")) if on() else str(b.get("off", "BLOD00"))


static func clothed_body() -> bool:
	return on()


## A level flat's name after the swaps (0x255C9-0x25681), for play number `play`.
static func swap_name(name: String, play: int) -> String:
	if not on():
		return name
	for s: Dictionary in strings().get("swaps", []):
		var n := int(s.get("length", 6))
		var match := str(s.get("match", "")).left(n).to_lower()
		var plays: Array = s.get("plays", [])
		var play_ok := plays.is_empty()
		for v: Variant in plays:
			play_ok = play_ok or int(v) == play   # JSON numbers come back as floats
		if match != "" and name.to_lower().begins_with(match) and play_ok:
			return str(s["to"]).to_lower().get_basename()
	return name


## The swaps over a level's flats (meta "flats", interiors included), in place.
static func apply_swaps(flats: Array, play: int) -> void:
	if not on():
		return
	for f: Variant in flats:
		if f is Dictionary and (f as Dictionary).has("file"):
			f["file"] = swap_name(str(f["file"]), play)


## A talking-head clip name after 0x5AE03: character 6 '9' when that clip exists, else unchanged.
static func clip(name: String, names: Array) -> String:
	var d: Dictionary = strings().get("clip_digit", {"index": 6, "on": "9", "off": "0"})
	var i := int(d.get("index", 6))
	if not on() or name.length() <= i or name[i] != str(d.get("off", "0")):
		return name
	var alt := name.left(i) + str(d.get("on", "9")) + name.substr(i + 1)
	return alt if names.has(alt) else name
