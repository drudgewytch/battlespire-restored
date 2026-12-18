extends RefCounted
## What a bot may know, no more than a person in its place could:
## - sight: within SIGHT_M, inside the screen's view (VIEW_DEG wide) unless `check_view` is off (a sound turned it),
##   and a clear world ray from eye to chest (layer 1, as the creatures' line of sight)
## - an invisible player isn't drawn for a person without Detect Invisibility (remote_player.gd), so not seen
## - Fixed rules only: a still sneaker in shade at range can be missed (the creatures' hide chance, monster_ai.gd),
##   rolled once per HIDE_ROLL_MS per pair so it doesn't flicker; Original rules: sneaking hides nothing (faithful).
## Every function takes the viewer and target as nodes: a bot body, the host's own player or a client's figure.

const Spells := preload("res://scripts/spells.gd")
const Settings := preload("res://scripts/settings.gd")
const Character := preload("res://scripts/character.gd")
const MonsterAI := preload("res://scripts/monster_ai.gd")
const PC := preload("res://scripts/player_constants.gd")
const NetCodec := preload("res://scripts/net_codec.gd")

const SIGHT_M := 30.0
const VIEW_DEG := 110.0
const HIDE_ROLL_MS := 2000
const EYE := 0.72
const CHEST := 0.5


static func flags_of(n: Node) -> int:
	var st: Variant = n.get("stats")
	return int((st as Dictionary).get("flags", 0)) if st is Dictionary else 0


static func alive(n: Variant) -> bool:   # Variant: a remembered body freed since (a bot that left mid-match)
	return n != null and is_instance_valid(n) and n is Node and (n as Node).is_inside_tree() and not bool((n as Node).get("dead"))


## A respawn-shielded player or bot is unseen (net_codec.gd shield_hidden) whatever the viewer's Detect Invisibility:
## not an enemy to pick, chase or strike until the shield ends.
static func shielded(n: Node) -> bool:
	return NetCodec.shield_hidden(n)


## True when `viewer` sees `target` now.
static func can_see(viewer: Node3D, target: Node3D, check_view := true, now_ms := -1, conceal := true) -> bool:
	if not alive(viewer) or not alive(target) or viewer == target:
		return false
	var a := viewer.global_position + Vector3(0, EYE, 0)
	var b := target.global_position + Vector3(0, CHEST, 0)
	var d := a.distance_to(b)
	if d > SIGHT_M:
		return false
	if check_view and d > 1.0:
		var yaw := float(viewer.get("yaw")) if viewer.get("yaw") != null else viewer.global_rotation.y
		var to := atan2(-(b.x - a.x), -(b.z - a.z))
		if absf(wrapf(to - yaw, -PI, PI)) > deg_to_rad(VIEW_DEG * 0.5):
			return false
	if conceal and concealed(viewer, target, now_ms):
		return false
	var space := viewer.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(a, b, 1)
	return space.intersect_ray(q).is_empty()


## What hides a target in plain line of sight: a respawn shield, Invisibility, a Chameleon / Shadow cloak (stealth.gd:
## a cloaked player isn't drawn for a person without Detect Invisibility, so a bot doesn't see one either; the cloak
## mask is never set in original mode), or sneaking (hidden_by_stealth). No ray: callers that already cast the sight
## line (bot_brain.gd fight) add this instead of casting it again (perf).
static func concealed(viewer: Node3D, target: Node3D, now_ms := -1) -> bool:
	if shielded(target):
		return true
	if flags_of(target) & Spells.F_INVISIBILITY and not flags_of(viewer) & Spells.F_DETECT_INVISIBILITY:
		return true
	var tst: Variant = target.get("stats")
	if tst is Dictionary and int((tst as Dictionary).get("cloak", 0)) != 0 \
			and not flags_of(viewer) & Spells.F_DETECT_INVISIBILITY:
		return true
	var d := (viewer.global_position + Vector3(0, EYE, 0)).distance_to(target.global_position + Vector3(0, CHEST, 0))
	return hidden_by_stealth(viewer, target, d, now_ms)


## Fixed rules: a sneaker moving at half speed or less, in shade, beyond melee reach, may stay unseen.
static func hidden_by_stealth(viewer: Node, target: Node, d_m: float, now_ms: int) -> bool:
	if Spells.original_stealth():
		return false
	var sneaking := false
	if target.has_method("stealthy"):
		sneaking = target.stealthy()
	else:
		var st: Variant = target.get("stats")
		sneaking = st is Dictionary and bool((st as Dictionary).get("sneak", false)) and not bool(target.get("moving"))
	if not sneaking:
		return false
	var stealth := Character.skill(target.stats, Character.STEALTH) if target.get("stats") is Dictionary else 5
	var shade := int(target.illumination()) if target.has_method("illumination") else 16
	var kg := int(target.worn_armour_kg()) if target.has_method("worn_armour_kg") else 0
	var chance := MonsterAI.hide_chance(stealth, d_m * 100.0, shade, kg, 0)
	var t := now_ms if now_ms >= 0 else Time.get_ticks_msec()
	var roll := absi(hash([viewer.get_instance_id(), target.get_instance_id(), t / HIDE_ROLL_MS])) % 100
	return roll < chance


## The slot-less key of a node for memories (instance id).
static func key(n: Node) -> int:
	return n.get_instance_id()
