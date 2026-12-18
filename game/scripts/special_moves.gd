extends RefCounted
## SPECIAL MOVES (action 8; GAME.EXE 0x41240-0x4163C). While the key is held the
## mouse movement summed over the last 8 polls picks a move once its length (0x1B900) reaches 150: the sector is
## the swing's (0x1E711, the same arguments: sector 0 = the mouse moving down) and table 0xEED08 maps it to a move:
## 0 duck (drag down), 2 lunge (drag up), 1 and 3 nothing (sideways). The table and the lunge's step script are
## read from the player's GAME.EXE at conversion time (build/weapons/combat.json "special_moves").
## No skill experience is awarded by either move (no 0x1E4FB call in the routine).

const Combat := preload("res://scripts/combat.gd")
const PC := preload("res://scripts/player_constants.gd")

const DUCK := 0
const LUNGE := 2
const DRAG_MIN := 150           # code (0x4134E): 0x96
const EYE_STAND := 72.0         # code: [0xDA610] = 72 standing
const EYE_DUCK := 35.0          # code (0x413F9): the duck stops at 35
const EYE_DEATH := 20.0         # code (0x3D117): the death drop ends 20 above the object's origin
const RISE_UNITS := 37.0        # code (0x41393): the eye rises 37 x ms / 500 per frame back to 72
const RISE_MS := 500.0
const LUNGE_SPEED_ADD := 300    # code (0x4157F): (Spd + 300) units/s
const TURN_DIV := 320.0         # code (0x4152A): turn rate x ms / 320
const DUCK_SOUND := 402         # code (0x41436): on reaching the duck floor
const GRUNT_F := 400            # code (0x41461): the lunge grunt, female / male (as the jump's)
const GRUNT_M := 401

static var _tables: Variant = null


static func tables() -> Dictionary:
	if _tables == null:
		var c: Variant = Data.read_json(Data.build_dir.path_join("weapons/combat.json"))
		var t: Variant = c.get("special_moves", {}) if c is Dictionary else {}
		_tables = t if t is Dictionary else {}
	return _tables


## The move a drag picks (DUCK, LUNGE, 1 / 3 = nothing), -1 while the drag is shorter than 150 or the tables are
## missing (build not refreshed).
static func move_for(drag: Vector2) -> int:
	var ax := absf(drag.x)
	var ay := absf(drag.y)
	if ax + ay - minf(ax, ay) / 2.0 < DRAG_MIN:   # 0x1B900, as Combat.swing_ready
		return -1
	var t: Array = tables().get("sector_move", [])
	if t.size() != 16:
		return -1
	return int(t[Combat.swing_sector(drag)])


## code (0x413F9): each frame the duck lowers the eye by the vertical drag sum / 3 (down positive), to 35.
static func duck_eye(eye_units: float, drag_down: float) -> float:
	if eye_units > EYE_DUCK:
		eye_units -= drag_down / 3.0
	return maxf(eye_units, EYE_DUCK)


## code (0x41393): with the key up the eye rises 37 x ms / 500 per frame, up to 72 (port: fractions kept).
static func rise_eye(eye_units: float, ms: float) -> float:
	if eye_units < EYE_STAND:
		eye_units += RISE_UNITS * ms / RISE_MS
	return minf(eye_units, EYE_STAND)


## The camera height for a code eye height. The port's standing eye is the measured 95 units (player_constants.gd); the
## code's heights are kept as offsets from its 72 (assumed: the 23-unit gap is the object's height over the floor).
static func eye_metres(eye_units: float) -> float:
	return eye_units / 100.0   # the object is at the feet (0x2C75F), so the code's eye heights are over the feet


## One frame of the lunge's step script (0x414E7). `state` starts as {} and is updated in place. Returns {"offset":
## heading offset in 2048ths, "d": units to move along it, "turn": 2048ths to turn}, or {} once the script has ended
## (the caller clears the running pointer, 0x414D3). Port: fractions are carried.
static func lunge_step(state: Dictionary, spd: int, ms: float) -> Dictionary:
	var steps: Array = tables().get("lunge", [])
	var i := int(state.get("i", 0))
	if i >= steps.size():
		return {}
	var s: Array = steps[i]
	var turn := float(s[3]) * ms / TURN_DIV
	state["turned"] = float(state.get("turned", 0.0)) + absf(turn)   # code (0x41543): abs
	if float(state["turned"]) >= float(s[2]):
		turn = 0.0   # code (0x4155C): turns only while under the step's total
	var d := float(spd + LUNGE_SPEED_ADD) * ms / 1000.0
	var out := {"offset": int(s[1]), "d": d, "turn": turn}
	state["progress"] = float(state.get("progress", 0.0)) + d
	if float(state["progress"]) >= float(s[0]):   # code (0x415E1): the next step, its progress and turn from 0
		state["i"] = i + 1
		state["progress"] = 0.0
		state["turned"] = 0.0
	return out
