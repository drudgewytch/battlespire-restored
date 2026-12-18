extends RefCounted
## The player's walking speed from Speed ("Speed should definitely contribute to movement speed"). The code (0x3F4BD,
## per sub-step, units/s): S = Spd x 0x1B3 / 256 (435/256); on a 'C' or 'D' map (the level row's letter, +0x11 of
## [0x16C278]) S = S x 0x1C8 / 256 (456/256, 0x3F50B); with athleticism (ADV +0x199) S += S x 0x11A / 256 (282/256,
## 0x3F535); forward S + 128 (0x3F552), sideways S + 100 (the strafe keys, 0x3F889 / 0x3F98B), back (S + 200) / 2.
## Sneaking halves (0x3F5A6), water halves (0x3F5CF): player.gd / water.gd apply those. ORIGINAL (WALK SPEED: ORIGINAL)
## is the code exactly: the keys add up, so forward + strafe together is faster. MODERN keeps the port's normalised
## diagonal and scales every speed so a Speed-55 character walks forward at the 2.0 m/s (PC.WALK_SPEED, set at Speed
## 55): the preset classes (Speed 50 to 60, median 50) walk 1.92 to 2.08 m/s.

const PC := preload("res://scripts/player_constants.gd")

const REF_SPD := 55              # the Speed the 2.0 m/s was set at (player_constants.gd WALK_SPEED)

static var letter_override := ""   # tests: the map letter ("" = the session's)


## The code's S (integer, as the code's sar 8 rounds toward zero).
static func code_s(spd: int, ltr: String, athletic: bool) -> int:
	var s := _mul256(spd, 0x1B3)
	if ltr == "C" or ltr == "D":
		s = _mul256(s, 0x1C8)
	if athletic:
		s += _mul256(s, 0x11A)
	return s


static func _mul256(a: int, k: int) -> int:
	var p := a * k
	return p / 256 if p >= 0 else -((-p) / 256)


## {forward, side, back} in m/s.
static func speeds(spd: int, ltr: String, athletic: bool, original: bool) -> Dictionary:
	var s := float(code_s(spd, ltr, athletic))
	var k := 1.0 if original else modern_scale() * net_factor()
	return {"forward": (s + 128.0) / 100.0 * k, "side": (s + 100.0) / 100.0 * k, "back": (s + 200.0) / 2.0 / 100.0 * k}


## MODERN walks a little quicker in any network game (every machine's own pace and the host's speed check, max_speed,
## both read it). Not original.
const NET_FACTOR := 1.0   # (follow-up): 1.15 was way too fast; back to the single-player pace
static var net_override := -1      # tests: 1 = a network game, 0 = not, -1 = the session's


static func net_factor() -> float:
	var on := net_override == 1
	if net_override < 0:
		var net: Node = Engine.get_main_loop().root.get_node_or_null("Net") if Engine.get_main_loop() is SceneTree else null
		on = net != null and net.has_method("active") and net.active()
	return NET_FACTOR if on else 1.0


## MODERN: Speed REF_SPD forward = PC.WALK_SPEED.
static func modern_scale() -> float:
	return PC.WALK_SPEED * 100.0 / float(code_s(REF_SPD, "N", false) + 128)


## The level row's letter: the network session's map ("N" / "D" / "C"); "N" in single play.
static func letter() -> String:
	if letter_override != "":
		return letter_override
	var net: Node = Engine.get_main_loop().root.get_node_or_null("Net") if Engine.get_main_loop() is SceneTree else null
	if net != null and net.has_method("active") and net.active():
		return str((net.get("settings") as Dictionary).get("letter", "N")).left(1)
	return "N"


## The fastest a character with `stats` may walk on a map with `letter`, either mode (host checks): ORIGINAL's
## forward + strafe diagonal.
static func max_speed(stats: Dictionary, map_letter: String) -> float:
	var sp := speeds(int(stats.get("attributes", {}).get("spd", 50)), map_letter, bool(stats.get("athleticism", false)), true)
	var m := speeds(int(stats.get("attributes", {}).get("spd", 50)), map_letter, bool(stats.get("athleticism", false)), false)
	return maxf(Vector2(sp["forward"], sp["side"]).length(), float(m["forward"]))
