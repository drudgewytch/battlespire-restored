extends RefCounted
## Smarter bots: side-stepping missiles a bot can see, as a person does.
## - The missiles in flight: spells (spell_projectile.gd, group "spell_projectile") and arrows (arrow_projectile.gd,
##   group "arrow_projectile"), each as {node, pos, vel (m/s), by}.
## - A threat is one coming its way (closest pass within PASS_M of its chest, within ETA_MS) that it can see: inside
##   the view cone, within sight range, with a clear world ray from its eye (bot_sense.gd's rules; no wallhack). An
##   invisible caster's missile is still seen (the missile is drawn).
## - The answer is the side to step to (away from the missile's line), the soonest threat first. The brain acts on it
##   after its reaction time, with the skill's dodge chance rolled once per missile.

const BotSense := preload("res://scripts/bot_sense.gd")
const ArrowProjectile := preload("res://scripts/arrow_projectile.gd")

const PASS_M := 1.9               # the code's hit ranges (spell 1.5 m, arrow 0.8 m) and a margin: wide of the modern body hit too
const ETA_MS := 2500.0


## Every missile in flight under `tree`, as threat records.
static func missiles(tree: SceneTree) -> Array:
	var out := []
	for n: Node in tree.get_nodes_in_group("spell_projectile"):
		if not is_instance_valid(n) or str(n.get("gone")) != "" or bool(n.get("trap")):
			continue
		out.append({"node": n, "pos": (n as Node3D).global_position, "vel": (n.get("dir") as Vector3) * float(n.get("speed")) / 100.0,
			"by": n.get("caster")})
	for n: Node in tree.get_nodes_in_group("arrow_projectile"):
		if not is_instance_valid(n) or str(n.get("gone")) != "":
			continue
		out.append({"node": n, "pos": (n as Node3D).global_position, "vel": (n.get("dir") as Vector3) * float(n.get("speed")),
			"by": n.get("shooter")})
	return out


## The soonest visible missile coming at `body`: {dir: the world side to step to, eta_ms, node} or {}.
static func threat(body: Node3D, list: Array, check_view := true) -> Dictionary:
	var best := {}
	var chest := body.global_position + Vector3(0, BotSense.CHEST, 0)
	var eye := body.global_position + Vector3(0, BotSense.EYE, 0)
	for m: Dictionary in list:
		if m.get("by") == body:
			continue
		var v: Vector3 = m["vel"]
		var speed := v.length()
		if speed < 0.5:
			continue
		var vn := v / speed
		var p: Vector3 = m["pos"]
		var rel := chest - p
		var along := rel.dot(vn)
		if along <= 0.0:
			continue   # past it, or going away
		var perp := rel - vn * along
		if perp.length() > PASS_M:
			continue
		var eta := along / speed * 1000.0
		if eta > ETA_MS or (not best.is_empty() and eta >= float(best["eta_ms"])):
			continue
		if not sees(body, eye, p, check_view):
			continue
		# away from its line, in the floor plane: the side the body already stands to, else its right
		var side := Vector3(perp.x, 0, perp.z)
		if side.length() < 0.05:
			side = Vector3(-vn.z, 0, vn.x)
		best = {"dir": side.normalized(), "eta_ms": eta, "node": m.get("node")}
	return best


## The bot sees a point (a missile): within sight range, inside the view cone, a clear world ray from the eye.
static func sees(body: Node3D, eye: Vector3, at: Vector3, check_view := true) -> bool:
	var d := eye.distance_to(at)
	if d > BotSense.SIGHT_M:
		return false
	if check_view and d > 1.0:
		var yaw := float(body.get("yaw")) if body.get("yaw") != null else body.global_rotation.y
		var to := atan2(-(at.x - eye.x), -(at.z - eye.z))
		if absf(wrapf(to - yaw, -PI, PI)) > deg_to_rad(BotSense.VIEW_DEG * 0.5):
			return false
	var q := PhysicsRayQueryParameters3D.create(eye, at, 1)
	return body.get_world_3d().direct_space_state.intersect_ray(q).is_empty()


## A world direction as the player's move intent (x strafe right, y forward; yaw 0 faces -z).
static func move_for(world_dir: Vector3, yaw: float) -> Vector2:
	var f := Vector3(-sin(yaw), 0, -cos(yaw))
	var r := Vector3(cos(yaw), 0, -sin(yaw))
	return Vector2(world_dir.dot(r), world_dir.dot(f)).limit_length(1.0)
