extends RefCounted
## The original's jump formulas (code, GAME.EXE 0x40DF9 and 0x40853-0x40C7E).
## Units: game units (1 cm) and ms.

# 3/4 of the code's charge times (2000 ms standing, 1000 moving)
const T_STANDING := 1500.0
const T_MOVING := 750.0
const T_STANDING_ORIGINAL := 2000.0   # code (0x40853-0x40C7E): JUMP CHARGE ORIGINAL
const T_MOVING_ORIGINAL := 1000.0
const CANCEL_MS := 1000.0    # code: held at full charge longer than this cancels the jump
const GRAVITY := 392.0       # code: units/s^2 (0x3FA97)
const MAX_FALL := 1000.0     # code: units/s


## Upward launch speed (units/s): (Str+Spd)/2 + 120, then + (v/2) x Jumping/100. Hold time doesn't change it.
static func vertical_speed(strength: int, speed: int, jumping: int) -> int:
	var v := (strength + speed) / 2 + 120
	return v + (v / 2) * jumping / 100


## Horizontal base (units/s): Spd + 300 + 2 x Jumping.
static func base_speed(speed: int, jumping: int) -> int:
	return speed + 300 + 2 * jumping


static func charge_time(moving: bool) -> float:
	if preload("res://scripts/settings.gd").original_jump_charge():
		return T_MOVING_ORIGINAL if moving else T_STANDING_ORIGINAL
	return T_MOVING if moving else T_STANDING


## Horizontal launch speed (units/s): standing (B/2) x held/T; moving 1.1 x B x held/T.
static func launch_speed(base: int, held_ms: float, moving: bool) -> int:
	var f := minf(held_ms / charge_time(moving), 1.0)
	return int(1.1 * base * f) if moving else int((base / 2) * f)


## Predicted landing distance on flat ground (units): (B' x v/196) x held/T, B' = B/2 standing or B moving;
## at least 24 standing, 64 moving. The marker is drawn at this x 200/256 (code).
static func marker_distance(base: int, v: int, held_ms: float, moving: bool) -> int:
	var b := float(base) if moving else base / 2.0
	var d := b * v / 196.0 * minf(held_ms / charge_time(moving), 1.0)
	return int(maxf(d, 64.0 if moving else 24.0))


## Damage on landing at `speed` units/s: n = speed/40 - 10, damage n^2/2 when n > 0.
static func fall_damage(speed: float) -> int:
	var n := int(speed / 40.0) - 10
	return n * n / 2 if n > 0 else 0
