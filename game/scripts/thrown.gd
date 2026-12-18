extends RefCounted
## Cf1's catapults are a step-on arm (a rotator, 500 ms) linked to a `user` flat whose mover delta is the throw (66.56
## m over 2000 ms). The code puts the player at the flat plus the delta at once and on the floor (0x2596F, 0x4B5E9): a
## plain teleport. MODERN flies the player there along an arc over the mover's duration, the body's collision left out
## as in the teleport (it ends where the teleport would), then lands with a light fall (LAND_SPEED: Jump.fall_damage's
## 4 points and the landing grunt). ORIGINAL (Settings.original_machinery) keeps the teleport. Only a long way counts
## (MIN_DISTANCE): every other teleporter's flat has no duration, or a short one.

const Settings := preload("res://scripts/settings.gd")

const MIN_DISTANCE := 30.0     # m across the floor
const APEX := 0.15             # the arc's top over the straight line, per metre across
const LAND_SPEED := 520.0      # units/s: Jump.fall_damage(520) = 4

var from := Vector3.ZERO
var to := Vector3.ZERO
var total_s := 2.0
var height := 0.0
var t := 0.0


## Whether a teleport from `a` to `b` with a flat mover of `ms` is a throw.
static func throws(a: Vector3, b: Vector3, ms: float) -> bool:
	if ms <= 0.0 or Settings.original_machinery():
		return false
	return Vector2(b.x - a.x, b.z - a.z).length() >= MIN_DISTANCE


func _init(a := Vector3.ZERO, b := Vector3.ZERO, ms := 2000.0) -> void:
	from = a
	to = b
	total_s = maxf(ms / 1000.0, 0.1)
	height = Vector2(b.x - a.x, b.z - a.z).length() * APEX


## The body's place at `k` (0..1) of the flight.
func at(k: float) -> Vector3:
	var p := from.lerp(to, k)
	p.y += 4.0 * height * k * (1.0 - k)
	return p


## Advance; true when the flight is over.
func step(delta: float) -> bool:
	t += delta
	return t >= total_s


func current() -> Vector3:
	return at(clampf(t / total_s, 0.0, 1.0))
