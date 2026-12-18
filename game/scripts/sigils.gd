extends Node
## Sigil barriers (GAME.EXE 0x5B456 registers, 0x5B4B8 checks from movement).
## A sigil is a level object whose model is "sigil" + a letter. Actors within 300 units (the game's 2D distance
## approximation, 0x1B900) and 160 vertically are checked: a monster can't come within 120 units of a live sigil;
## the player carrying the matching Sigil Amulet (item type 31, id 9001 + letter index; 0x5BD24) parks it (moved
## to y 10000, with a twinkle) and keeps the amulet; otherwise within 120 units the player is knocked back 300
## units and hurt (0x5BC4B). Parking isn't for good (0x5B7C1, every frame): a parked sigil comes back, with
## another twinkle, once the player is beyond 300 units (2D) or 250 vertically, or is in range without the
## amulet (then knocked back within 120). No hysteresis in 2D, so the 300-unit line can repeat it (faithful).
## Level-owned (co-op ready). Co-op (port rule): a parked sigil stays parked while any player carrying its amulet
## is in range; the original checks the local player only.

const BloodEffect := preload("res://scripts/blood_effect.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const LevelCollision := preload("res://scripts/level_collision.gd")
const AREA := 3.0             # code: 300 units in 2D ...
const AREA_Y := 1.6           # ... and 160 vertically
const AREA_Y_RETURN := 2.5    # code (0x5B7C1): a parked sigil returns beyond 250 units vertically
const BLOCK := 1.2            # code: 120 units
const AREA_UNITS := 300       # the same ranges in level units, for MonsterMath.dist2d
const BLOCK_UNITS := 120
const KNOCK := 3.0            # code: knocked back 300 units (0x439B8)
const DAMAGE := 30            # assumed: the 30 passed to the damage routine 0x42E2F
const AMULET := 31
const FIRST_ID := 9001
const GONE_Y := 100.0         # code: a parked sigil is moved to y 10000
const PUSH_SPEED := 6.0       # assumed: the knockback (0x439B8) is a push over time; 300 units at 6 m/s

var sigils := {}              # object id -> {letter, mesh, pos, live}
var actors: Array = []        # players (and, in tests, any actors)
var monsters_root: Node = null   # the level's monsters, checked in place
var lighting: Node = null        # level_lighting.gd, for the sigils' glow
var glow_from: Variant = null    # where "nearest" is measured from (null: the camera)
var twinkles := 0             # twinkles played (vanishing and returning), for tests
var _clock := 0.0             # game time, ms (pauses with the game)
var _pushes := {}             # actor instance id -> {dir, left}: a knockback in progress
var net_shared: Node = null   # a network game (figures with the parker bit park sigils here too)


func setup(root: Node3D, objects: Array) -> void:
	sigils.clear()
	for o: Dictionary in objects:
		if o.get("sigil") == null or LevelCollision.removed_here(o):
			continue   # a multiplayer-only sigil isn't in a single-player level (STRU 122)
		var mesh := root.find_child(str(o.get("node", "")), true, false) as Node3D
		var shapes := []
		for cs: Node in root.find_children("*", "CollisionShape3D", true, false):
			if cs.has_meta("node") and str(cs.get_meta("node")) == str(o.get("node", "")):
				shapes.append(cs)
		if mesh:
			_add_halo(mesh)
		sigils[int(o["id"])] = {"letter": int(o["sigil"]), "mesh": mesh, "shapes": shapes, "index": sigils.size(),
			"base_y": mesh.position.y if mesh else 0.0,
			"pos": mesh.global_position if mesh and mesh.is_inside_tree() else Vector3.ZERO, "live": true}


func live(id: int) -> bool:
	return sigils.get(id, {}).get("live", false)


func _amulet(a: Node, letter: int) -> bool:
	var inv: Variant = a.get("inventory")
	if inv == null:
		return false
	for it: Dictionary in inv.items:
		if int(it["type"]) == AMULET and int(it.get("id", -1)) == FIRST_ID + letter:
			return true
	return false


## Dispel Sigil in a network game removes a sigil for good (0x5BDEF: y := 10000 with no way back; the network rule),
## where single player's parking re-arms.
func dispel_for_good(id: int) -> void:
	var s: Dictionary = sigils.get(id, {})
	if s.is_empty():
		return
	dispel(id)
	s["gone"] = true


## The other players whose state word carries the sigil bit (they park a sigil with its amulet on their own machine);
## every machine parks a sigil while one of them is in range.
func _parkers() -> Array:
	if net_shared == null or not is_inside_tree():
		return []
	return get_tree().get_nodes_in_group("net_remote").filter(func(f: Node) -> bool:
		return is_instance_valid(f) and bool(f.get("sigil_parker")) and not bool(f.get("dead")))


## Park a live sigil (code 0x5B65B): y := base + 30 units, twinkle.bsi there, y := 10000.
func dispel(id: int) -> void:
	var s: Dictionary = sigils.get(id, {})
	if s.is_empty() or not s["live"]:
		return
	s["live"] = false
	_set_halo(s, false)
	_twinkle(s)
	if s["mesh"] is Node3D:
		(s["mesh"] as Node3D).position.y += GONE_Y   # code: moved out of the world
	for cs: CollisionShape3D in s.get("shapes", []):
		cs.set_deferred("disabled", true)            # its collision goes with it (static shapes stay put)


## Saved games: which sigils are parked, and the clock their spin runs on. The original's sigil table in SAVEVARS is
## dead data (the reload re-arms them all; they re-park on approach with a twinkle); the port keeps what was saved (the
## only difference is that twinkle).
func snapshot() -> Dictionary:
	var parked := []
	for id: int in sigils:
		if not sigils[id]["live"]:
			parked.append(id)
	return {"parked": parked, "clock": _clock}


func restore(d: Dictionary) -> void:
	_clock = float(d.get("clock", _clock))
	_pushes.clear()
	for id: int in sigils:
		var s: Dictionary = sigils[id]
		var park: bool = (d.get("parked", []) as Array).has(id)
		if park == not s["live"]:
			continue
		s["live"] = not park
		_set_halo(s, not park)
		if s["mesh"] is Node3D:
			(s["mesh"] as Node3D).position.y = float(s["base_y"]) + (GONE_Y if park else 0.0)
		for cs: CollisionShape3D in s.get("shapes", []):
			cs.set_deferred("disabled", park)


## A parked sigil comes back (code 0x5B98D / 0x5BAB1): y := base + 30 units, twinkle.bsi there, y := 6666 (not the
## parked value, so the next frame's spin and bob take over). The modern light returns through _sync_lights.
func _rearm(id: int) -> void:
	var s: Dictionary = sigils.get(id, {})
	if s.is_empty() or s["live"] or s.get("gone", false):
		return
	s["live"] = true
	_twinkle(s)
	_set_halo(s, true)
	for cs: CollisionShape3D in s.get("shapes", []):
		cs.set_deferred("disabled", false)


## The sigil at its base and twinkle.bsi 30 units under it (the game's y points down).
func _twinkle(s: Dictionary) -> void:
	twinkles += 1
	if not (s["mesh"] is Node3D):
		return
	var m := s["mesh"] as Node3D
	m.position.y = float(s["base_y"])
	if m.is_inside_tree():
		var at := m.global_position - Vector3(0, 0.30, 0)
		var cam := get_viewport().get_camera_3d()
		BloodEffect.spawn(get_parent(), at, cam.global_position if cam else at, 0.0, "TWINKLE")


func _set_halo(s: Dictionary, on: bool) -> void:
	if s["mesh"] is Node3D and (s["mesh"] as Node3D).get_node_or_null("sigil_glow"):
		(s["mesh"] as Node3D).get_node("sigil_glow").visible = on


## code (0x5B7C1, every frame): sigil i (load order) turns about the vertical, yaw = (i*256 + T/2) & 0x7FF
## (one turn per 4.096 s), and bobs y = base + 8 sin((i*512 + T) & 0x7FF) units (2048 ms; the game's y is down);
## parked ones stop.
const BOB := 0.08


func animate(t_ms: float) -> void:
	var glows := []
	for id: int in sigils:
		var s: Dictionary = sigils[id]
		if not s["live"] or not (s["mesh"] is Node3D):
			continue
		var m := s["mesh"] as Node3D
		var i: int = s["index"]
		m.rotation.y = float((i * 256 + int(t_ms / 2.0)) & 0x7FF) * TAU / 2048.0
		m.position.y = float(s["base_y"]) - BOB * sin(float((i * 512 + int(t_ms)) & 0x7FF) * TAU / 2048.0)
		if m.is_inside_tree() and m.is_visible_in_tree():   # another zone's sigils aren't drawn: no glow
			glows.append(m.global_position * 100.0)
	if lighting == null or not is_instance_valid(lighting):
		lighting = get_tree().get_first_node_in_group("level_lighting") if is_inside_tree() else null
	_sync_lights(lighting != null and lighting.get("mode") == "modern")
	var from: Vector3 = glow_from if glow_from is Vector3 else Vector3.ZERO
	if not (glow_from is Vector3) and is_inside_tree() and get_viewport().get_camera_3d():
		from = get_viewport().get_camera_3d().global_position
	var from_u := from * 100.0
	glows.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.distance_squared_to(from_u) < b.distance_squared_to(from_u))
	if lighting:
		lighting.set_glows(glows)


## Modern lighting: each live sigil carries a small blue OmniLight3D (a child, so it follows the spin and bob) in place
## of the shader glow; freed in the original mode or while parked.
func _sync_lights(modern: bool) -> void:
	for id: int in sigils:
		var s: Dictionary = sigils[id]
		if not (s["mesh"] is Node3D):
			continue
		var m := s["mesh"] as Node3D
		var l := m.get_node_or_null("sigil_light")
		var want: bool = modern and s["live"]
		if want and l == null:
			var o := OmniLight3D.new()
			o.name = "sigil_light"
			o.light_color = lighting.SIGIL_LIGHT["colour"]
			o.light_energy = lighting.SIGIL_LIGHT["energy"]
			o.omni_range = lighting.SIGIL_LIGHT["range"]
			o.light_specular = 0.2
			m.add_child(o)
		elif not want and l != null:
			m.remove_child(l)
			l.free()


## A soft blue halo on the sigil itself (a child, so it follows the spin and bob).
static var _halo_tex: Texture2D = null


func _add_halo(mesh: Node3D) -> void:
	if _halo_tex == null:
		var g := GradientTexture2D.new()
		g.fill = GradientTexture2D.FILL_RADIAL
		g.fill_from = Vector2(0.5, 0.5)
		g.fill_to = Vector2(1.0, 0.5)
		var grad := Gradient.new()
		grad.set_color(0, Color(0.45, 0.7, 1.0, 0.55))
		grad.set_color(1, Color(0.2, 0.4, 1.0, 0.0))
		g.gradient = grad
		g.width = 64
		g.height = 64
		_halo_tex = g
	var h := Sprite3D.new()
	h.name = "sigil_glow"
	h.texture = _halo_tex
	h.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	h.shaded = false
	h.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	h.transparent = true
	h.no_depth_test = false
	h.pixel_size = 0.012   # about 0.75 m across
	h.modulate = Color(1, 1, 1, 0.8)
	h.set_meta("alpha", 0.8)
	h.add_to_group("far_fade")   # level_lighting.gd: no glow past the original fog's far distance
	h.alpha_cut = SpriteBase3D.ALPHA_CUT_DISABLED
	mesh.add_child(h)


func _process(delta: float) -> void:
	_clock += delta * 1000.0
	animate(_clock)


## code (0x5B4B8 from the creature mover 0x45DDF): a creature's step that ends within 120 units (2D) and 160 vertically
## of a live sigil is refused (the old position restored, the mover returns 0: a failed step).
func blocks_creature(p: Vector3) -> bool:
	if not _near_live(p):
		return false
	for id: int in sigils:
		var s: Dictionary = sigils[id]
		if s["live"] and MonsterMath.dist2d(p, s["pos"]) < BLOCK_UNITS and absf(p.y - s["pos"].y) <= AREA_Y:
			return true
	return false


func _near_live(p: Vector3) -> bool:
	for id: int in sigils:
		var s: Dictionary = sigils[id]
		if s["live"] and absf(p.x - s["pos"].x) <= AREA and absf(p.z - s["pos"].z) <= AREA:
			return true
	return false


func _any_live() -> bool:
	for id: int in sigils:
		if sigils[id]["live"]:
			return true
	return false


func _any_parked() -> bool:
	for id: int in sigils:
		if not sigils[id]["live"]:
			return true
	return false


static func _is_player(a: Node) -> bool:
	return a.get("team") in [0, 1] and a.get("inventory") != null


## Move a body by `motion` through collision, sliding along walls (never through them).
static func _slide(a: Node, motion: Vector3, delta: float) -> void:
	if not (a is CharacterBody3D) or delta <= 0.0:
		return
	var body := a as CharacterBody3D
	var saved := body.velocity
	body.velocity = motion / delta
	body.move_and_slide()
	body.velocity = saved


func _physics_process(delta: float) -> void:
	for a: Node in actors:
		if is_instance_valid(a) and a.get("stats") is Dictionary:
			(a.stats as Dictionary).erase("sigil_parker")   # set again below while it parks one
	if net_shared != null:
		for f: Node in _parkers():
			for id: int in sigils:
				var s: Dictionary = sigils[id]
				var fp := (f as Node3D).global_position
				if s["live"] and MonsterMath.dist2d(fp, s["pos"]) <= AREA_UNITS and absf(fp.y - s["pos"].y) <= AREA_Y:
					dispel(id)   # another player parks it with its amulet (0x5B86C)
	if _any_parked():
		_check_parked(delta)
	if not _any_live() and _pushes.is_empty():
		return
	for a: Node in actors:
		_check_actor(a, delta)
	if monsters_root:
		for m: Node in monsters_root.get_children():
			_check_actor(m, delta)


## code (0x5B7C1, per frame, for each parked sigil): it stays parked while a player carrying its amulet is within
## 300 units (2D) and 250 vertically of its base; otherwise it returns, and a player in that range without the
## amulet and within 120 units is knocked back in the same frame.
func _check_parked(delta: float) -> void:
	for id: int in sigils:
		var s: Dictionary = sigils[id]
		if s["live"] or s.get("gone", false):
			continue
		var keep := false
		for a: Node in actors:
			if _in_return_range(a, s) and _amulet(a, int(s["letter"])):
				keep = true
				if a.get("stats") is Dictionary:
					a.stats["sigil_parker"] = true   # the state word's sigil bit (0x5B684)
				break
		for f: Node in _parkers():
			var fp := (f as Node3D).global_position
			if not keep and MonsterMath.dist2d(fp, s["pos"]) <= AREA_UNITS + edge_units() and absf(fp.y - s["pos"].y) <= AREA_Y_RETURN + edge_units() / 100.0:
				keep = true
		if keep:
			continue
		_rearm(id)
		for a: Node in actors:
			if _in_return_range(a, s) and not _pushes.has(a.get_instance_id()) \
					and MonsterMath.dist2d((a as Node3D).global_position, s["pos"]) < BLOCK_UNITS:
				_repel(a, s, delta, true)


func _in_return_range(a: Node, s: Dictionary) -> bool:
	if not is_instance_valid(a) or not (a is Node3D) or a.get("dead") or not _is_player(a):
		return false
	var ap := (a as Node3D).global_position
	return MonsterMath.dist2d(ap, s["pos"]) <= AREA_UNITS + edge_units() and absf(ap.y - s["pos"].y) <= AREA_Y_RETURN + edge_units() / 100.0


## A parked sigil returns only 20 units past the code's 300 (2D) / 250 (vertical), so standing on the line no longer
## brings it back and parks it again; 0 in ORIGINAL (no hysteresis, 0x5B7C1).
const EDGE_HYSTERESIS := 20
static func edge_units() -> int:
	return 0 if preload("res://scripts/settings.gd").original_sigil_edge() else EDGE_HYSTERESIS


## Back out to the 120-unit ring through collision; a player is also knocked back and hurt (0x5BC4B).
func _repel(a: Node, s: Dictionary, delta: float, is_player: bool) -> void:
	var ap := (a as Node3D).global_position
	var flat := Vector2(ap.x - s["pos"].x, ap.z - s["pos"].z)
	var dir := Vector3(flat.x, 0, flat.y).normalized() if flat.length() > 0.001 else (a as Node3D).global_basis.z
	_slide(a, dir * maxf(BLOCK - flat.length(), 0.0), delta)
	if is_player:
		_pushes[a.get_instance_id()] = {"dir": dir, "left": KNOCK - BLOCK}
		a.take_damage(DAMAGE, null)


func _check_actor(a: Node, delta: float) -> void:
		if not is_instance_valid(a) or not (a is Node3D) or a.get("frozen") == true:
			return   # a frozen creature doesn't move (the check runs from movement, 0x5B4B8)
		var key := a.get_instance_id()
		if not _pushes.has(key) and not _near_live((a as Node3D).global_position):
			return   # cheap test first: most actors are nowhere near a sigil
		if a.get("dead"):
			return
		if _pushes.has(key):   # a knockback in progress: no new hit until it's over
			var push: Dictionary = _pushes[key]
			var step := minf(PUSH_SPEED * delta, push["left"])
			_slide(a, push["dir"] * step, delta)
			push["left"] -= step
			if push["left"] <= 0.0:
				_pushes.erase(key)
			return
		var is_player := _is_player(a)
		var ai: Variant = a.get("ai")
		if not is_player and ai is Object and (ai as Object).get("path_mode") == true:
			return   # code: 0x5B4B8 runs from the steering mover (0x45DDF) only; a node path (0x1B266) passes sigils
		var ap := (a as Node3D).global_position
		for id: int in sigils:
			var s: Dictionary = sigils[id]
			if not s["live"]:
				continue
			var d := MonsterMath.dist2d(ap, s["pos"])
			if d > AREA_UNITS or absf(ap.y - s["pos"].y) > AREA_Y:
				continue
			if is_player and _amulet(a, int(s["letter"])):
				dispel(id)
				continue
			if d >= BLOCK_UNITS:
				continue
			_repel(a, s, delta, is_player)
			break
