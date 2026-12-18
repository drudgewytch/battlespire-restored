extends RefCounted
## Modern; Settings.original_hit_range / original_caster_aim keep the code's rules: an actor's body for missiles.
## GAME.EXE has no body for a missile: a spell hits the first actor whose feet are within 150 units of it and an arrow
## within 80 (0x2B502, a 3D approximation), so both hit well wide of the figure. Here the body is an upright cylinder
## on the feet: the actor's radius (a creature's widest sphere, 35 units; the player's 16; body_radius) and height (a
## creature's standing sprite, the player's 90-unit headroom, 45 ducked; a network figure's 90), and a missile hits
## when it comes within its own radius of it.

const PC := preload("res://scripts/player_constants.gd")

const SPELL_RADIUS := 0.20      # port: the spell's core (its sprite is about a metre across, mostly glow)
const ARROW_RADIUS := 0.05      # port
const DEFAULT_RADIUS := 0.35    # port: an actor with no body radius (a creature's widest sphere)
const FIGURE_HEIGHT := 0.90     # the network figure's height (remote_player.gd FIGURE_HEIGHT)


static func radius(a: Node) -> float:
	if a.has_method("sphere_radius"):
		return float(a.sphere_radius())   # a creature: the code's widest sphere
	var sc: Script = a.get_script()
	if sc != null and sc.resource_path.ends_with("remote_player.gd"):
		return PC.RADIUS   # another player's figure: a player's body (its physics cylinder is a 40-unit assumed)
	var r: Variant = a.get("body_radius")
	return float(r) if (r is float or r is int) and float(r) > 0.0 else DEFAULT_RADIUS


static func height(a: Node) -> float:
	if a.has_method("body_height"):
		return float(a.body_height())
	if a.has_method("ducked"):
		return PC.DUCK_HEIGHT if a.ducked() else PC.HEIGHT
	return FIGURE_HEIGHT


## Half the actor's height over its feet: where a creature's spell is aimed (modern).
static func chest(a: Node) -> float:
	return height(a) * 0.5


## True when a missile at `p` (metres) of radius `pad` touches the body of `a`.
static func touches(a: Node3D, p: Vector3, pad: float) -> bool:
	var feet := a.global_position
	if p.y < feet.y - pad or p.y > feet.y + height(a) + pad:
		return false
	return Vector2(p.x - feet.x, p.z - feet.z).length() <= radius(a) + pad


## True when a missile moving from `from` to `to` (one frame's step) touches the body of `a` on the way: the test at
## the step's point nearest the body's axis, so a long step (a low frame rate) can't jump over a thin body.
static func segment_touches(a: Node3D, from: Vector3, to: Vector3, pad: float) -> bool:
	var feet := a.global_position
	var d := Vector2(to.x - from.x, to.z - from.z)
	var t := 1.0
	var dd := d.length_squared()
	if dd > 0.000001:
		t = clampf(Vector2(feet.x - from.x, feet.z - from.z).dot(d) / dd, 0.0, 1.0)
	return touches(a, from.lerp(to, t), pad)
