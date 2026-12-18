extends RefCounted
## Water (GAME.EXE, code unless marked). The rules as pure functions, and the one global
## water height (0x16C23C) every system reads.
##
## Units: the code's XnGine y grows downward, so "below the surface" is y > W; Godot y = -units / 100. Feet and eye:
## the code's eye is 72 above the player object ([0xDA610]) and the object is at the feet (0x2C75F: the landing writes
## the floor's y with no constant). So the code's "feet 50 below W" floats the feet 0.50 under the surface and the eye
## 22 units above the water. (Before the port's eye was a measured 0.95 m and the object was taken 23 units over the
## feet.)

const PC := preload("res://scripts/player_constants.gd")
const Settings := preload("res://scripts/settings.gd")

const NONE := 10000                 # code: no water (0x22F92 resets both globals to it at load start)
static var level := NONE            # code 0x16C23C: the current water height (an interior's while inside)
static var main_level := NONE       # code 0x16C1B8: the main level's own, restored on leaving an interior
static var owner_id := 0            # the level viewer that set them (it clears them when it goes)
static var play := 0                # the play number (code 0xDA43A), for the play 5 dive cap
static var tint := Color(0, 0, 0, 0) # a modkit map's water_color (a blood pit); alpha 0 = the game's own water


## A map's water_color ("#rrggbb") as a tint with alpha 1; anything else is no tint (alpha 0).
static func parse_tint(s: String) -> Color:
	var t := s.strip_edges()
	if t.length() == 7 and t.begins_with("#") and t.substr(1).is_valid_hex_number():
		return Color.html(t)
	return Color(0, 0, 0, 0)

const OBJECT_OVER_FEET := 0.0       # code: the object is at the feet (0x2C75F; was 0.23 for a measured 0.95 m eye)
const IN_DEPTH := 0.50              # code (0x3FC09, -50.0 at 0xD63D4): in water iff object y - 50 >= W
const FLOAT_DEPTH := IN_DEPTH + OBJECT_OVER_FEET   # the feet below the surface when floating (0.50 m)
const DIVE_CAP := 2.56              # code (0x3FF36-0x3FF64): on play 5 the object goes no deeper than W + 256
const DIVE_CAP_PLAY := 5
const CLIMB_ABOVE := 0.60           # code (0x2C628): floating, the floor probe starts 110 above the object: ledges
                                    # up to 60 above the surface
const VERTICAL := 1.0               # code (0x3FE57-0x4002E): MOVE UP / DOWN and the sink, 100 units/s
const SPLASH := 86                  # code (0x3FC61): sound 86 at the player on entering
const SINK_MSG := "You carry too much stuff to stay afloat!"   # code (0xE82F1), on the entering frame
const SINK_STR := 3                 # code (0x5493B): carried weight > Str x 3 sinks
const SWIM_BONUS_STEP_S := 1.0 / 15.0   # the Swimming / 2 bonus per 1/15 s (code: per sub-step, unscaled)
const SWIM_KEPT := 2.0              # m/s, an average walk: play 3's longest tunnel takes 37 s at it (air: End seconds)
const CREATURE_DEPTH := 0.50        # code (0x45C28-0x45C6D): a creature's step onto a floor > 50 below W is refused
const SWIMMING := 4                 # code: skill 4 (player +0xA2), trained on the 5 s tick (0x40CE2)
const WATER_BREATHING_MS := 300000  # code (0x50385, 0x504B7): stamp := now + 300000

## The level's water height after load (0x26481): none on play 1, 2, 7 and 8; else the WATR chunk if LEVELS.TXT
## column 4's second letter is 'Y' (0x2669B), else none.
static func effective_level(play_lvl: int, watr: int, flag: String) -> int:
	if play_lvl in [1, 2, 7, 8]:
		return NONE
	return watr if flag.to_upper() == "Y" else NONE


## The surface's Godot y for a water height (units).
static func surface_y(w: int) -> float:
	return -float(w) / 100.0


## In water (0x3FC09): the code's object 50 or more below the surface, the port's feet FLOAT_DEPTH below.
static func in_water(feet_y: float, w: int) -> bool:
	return w != NONE and feet_y <= surface_y(w) - FLOAT_DEPTH + 0.0005


## The feet when floating (the entering snap y := W + 50).
static func float_feet(w: int) -> float:
	return surface_y(w) - FLOAT_DEPTH


## The deepest feet on play 5 (W + 256 for the object).
static func deepest_feet(w: int) -> float:
	return surface_y(w) - DIVE_CAP - OBJECT_OVER_FEET


## The highest floor a floating player climbs onto (the 110-unit probe: 60 above the surface).
static func climb_top(w: int) -> float:
	return surface_y(w) + CLIMB_ABOVE


## Horizontal speed in water. Backwards and strafing: half the walking speed (0x3F4BD, 0x3F746-0x3FA71). Forwards the
## code adds Swimming / 2 units on every step whatever its length, so its speed depends on the frame rate
## (taken per 1/15 s, that is Swimming x 7.5 units/s: nearly twice the walking speed at Swimming 35).
## The bonus is a share of the walking speed: half of it at Swimming 0, all of it at 50, half as fast again
## at 100. It never slows a swimmer the code's rule lets go at SWIM_KEPT below that, so the long tunnels can still be
## swum on one breath. Settings.original_swim_speed keeps the code's bonus.
static func swim_speed(walk: float, swimming: int, forward: bool) -> float:
	var v := walk / 2.0
	if not forward:
		return v
	var code := v + float(swimming) / 2.0 / SWIM_BONUS_STEP_S / 100.0
	if Settings.original_swim_speed():
		return code
	return maxf(v + walk * float(swimming) / 100.0, minf(code, SWIM_KEPT))


## Too heavy to stay afloat (0x5493B): the carried weight in half units over Str x 3 (1.5 x Str kg).
static func overweight(weight_half: int, strength: int) -> bool:
	return weight_half > strength * SINK_STR


## A creature's step onto a floor at `floor_y` (0x45C28): refused when the floor is more than 50 below the surface.
static func creature_step_ok(floor_y: float, w: int) -> bool:
	return w == NONE or floor_y >= surface_y(w) - CREATURE_DEPTH


# --- breath (0x1E5E8) ------------------------------------------------------------------------------------------
const AIR_STEP_MS := 500            # code: n counts half-seconds
const BAR_MAX := 500                # code: n > 500 draws nothing
const BAR_X := 610                  # code (0x1E6CA-0x1E702): 7 px wide at x 610-616, bottom row y 219
const BAR_W := 7
const BAR_BOTTOM := 219
const BAR_RED_UNDER := 10           # code: red (RGB555 0x7C00) while n < 10, else green (0x03E0)
const BAR_GREEN := Color(0.0, 1.0, 0.0)
const BAR_RED := Color(1.0, 0.0, 0.0)


## Half-seconds of air left with the eye under water: air = End x 1000 ms, used = max(0, now - stamp).
static func air_half_seconds(end_attr: int, now_ms: int, stamp_ms: int) -> int:
	return (end_attr * 1000 - maxi(0, now_ms - stamp_ms)) / AIR_STEP_MS


## The air bar for n half-seconds: {visible, height (layout px), red}.
static func bar(n: int) -> Dictionary:
	return {"visible": n > 0 and n <= BAR_MAX, "height": clampi(n, 0, BAR_MAX), "red": n < BAR_RED_UNDER}


# --- the underwater view (0x1109A) and the bob (0x3D1AE-0x3D281) ----------------------------------------------
const UNDER_AMBIENT := 6144         # code: 0x5E7DE0 := 6144.0 (shade level 12 of 31)
const UNDER_FAR := 1024             # code: 0xF4E98 := 1024.0
const UNDER_FOG := 8                # code: 0x6B778(8): the haze from 8 units
const UNDER_HAZE := "666"           # code: HAZE.666 (colour 0xF22EC := 0x109A, RGB555 4,4,26)
const BOB_CYCLE := 0x2000           # code: phase += ms x 2048 / 1000, & 0x1FFF (a 4 s cycle of 32 steps)
const BOB_RATE := 2048.0
## The bob tables (eye 0xDA43E, roll 0xDA4BE; 32 entries each) are read from GAME.EXE at conversion time into
## build/levels/water.json "bob"; missing tables (build not refreshed) give no bob.
static var _bob_tables: Dictionary = {}


static func bob_tables() -> Dictionary:
	if _bob_tables.is_empty():
		var j: Variant = Data.read_json(Data.levels_dir().path_join("water.json"))
		var b: Variant = j.get("bob") if j is Dictionary else null
		if b is Dictionary and (b.get("eye") is Array) and (b.get("roll") is Array) and b["eye"].size() == 32 and b["roll"].size() == 32:
			_bob_tables = b
		else:
			var z := []
			z.resize(32)
			z.fill(0)
			return {"eye": z, "roll": z, "missing": true}   # not cached: a refreshed build is picked up
	return _bob_tables


## The level rows of water.json ({FILE: {watr, flag}}), {} when missing.
static func level_rows() -> Dictionary:
	var j: Variant = Data.read_json(Data.levels_dir().path_join("water.json"))
	return j.get("levels", {}) if j is Dictionary and j.get("levels") is Dictionary else {}


static func bob_advance(phase: float, ms: float) -> float:
	return fposmod(phase + ms * BOB_RATE / 1000.0, float(BOB_CYCLE))


## The bob at `phase`: x = the eye offset in units (y down: eye y += 2 x T1 - 3, so -7..+1), y = the roll in angle
## units of 2048. The table steps are interpolated (port: whole steps carried as fractions).
static func bob(phase: float) -> Vector2:
	var f := fposmod(phase, float(BOB_CYCLE)) / 256.0
	var i := int(f)
	var t := f - float(i)
	var j := (i + 1) % 32
	var tb := bob_tables()
	var t1: Array = tb["eye"]
	var t2: Array = tb["roll"]
	if tb.has("missing"):
		return Vector2.ZERO
	var e := lerpf(2.0 * float(t1[i]) - 3.0, 2.0 * float(t1[j]) - 3.0, t)
	return Vector2(e, lerpf(float(t2[i]), float(t2[j]), t))


# --- the surface (0x71370 set-up, 0x6AA00 per-frame plane, span hook 0x6B400, drawer 0xC0880) -------------------
# The shader (water_surface.gdshader) does this per pixel; these mirror its arithmetic for the tests.
const TEXEL_SHIFT := 8      # code: u, v are 8.8 fixed point; the texel is the high byte & (128 - 1) (mask 0x7FFF7FFF)
const TEXEL_SCALE := 64.0   # code: u = 64 x z x (gradient. screen) = 128 x (U. d), U = (0.5, 0, 0.5) (0x4195A4)


## The WATER2 texel at `point` (Godot metres) for a texture anchored at `anchor`. The code maps the plane by
## U = (0.5, 0, 0.5) and V = (-0.5, 0, 0.5) per unit (0x71370), x 128 into 8.8 fixed point (0x6B320, 0xC0940): in the
## code's axes u = (dx + dz) / 4, v = (dz - dx) / 4 texels, wrapped at 128, so a tile is a 362-unit square turned 45
## degrees. The anchor term (0x6B2D9) is multiplied by the float at 0xF4B40, which holds 0x03E80000 (about 1e-36),
## so the original's texture is anchored at the camera (its constant origin, the float bits of -far x 25 added as an
## integer, has zero low words for the start-up far of 1536). Godot x = the code's x / 100, Godot z = -z / 100.
static func surface_texel(point: Vector3, anchor: Vector3) -> Vector2i:
	var dx := (point.x - anchor.x) * 100.0
	var dz := -(point.z - anchor.z) * 100.0
	var u := int(round(TEXEL_SCALE * (dx + dz))) >> TEXEL_SHIFT   # fistp rounds; the high byte is the texel
	var v := int(round(TEXEL_SCALE * (dz - dx))) >> TEXEL_SHIFT
	return Vector2i(u & 127, v & 127)


## WATER.001's entry (column, row of water_001.png's 32 x 32) a texel reads for a 5-bit channel value: each block is
## read at texel x 64 + value x 4 bytes (0xC0A41-0xC0A7F), i.e. dword texel x 16 + value. Rows past 31 lie outside.
static func blend_entry(texel: int, value: int) -> Vector2i:
	var i := texel * 16 + value
	return Vector2i(i % 32, i / 32)


## The original's half-width surface (0xC0A92: one lookup per two pixels, from the left one, written to both): the
## x (screen pixels, centre) the pair holding `frag_x` reads from, for game pixels `game_px` screen pixels wide.
static func pair_left_x(frag_x: float, game_px: float) -> float:
	return floorf(frag_x / (2.0 * game_px)) * 2.0 * game_px + 0.5
