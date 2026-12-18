extends Node
## Made by the level with the other network nodes when the map has the flag objects (`rflag` / `bflag` / `rbase` /
## `bbase`, loader 0x240FC). Flag and team 0 are blue, 1 red.
## - Objects: the flags aren't solid (0x2CD4D) but take use clicks (a pick-only body); the bases keep their bodies.
##   Each flag and base carries a light, BRIT 312, R 256 (0x2417A), that goes with its flag (0x5F06B).
## - A use click on any of the four (0x4D19E -> 0x4DC7C, before every other use) is the flag code's: net_rules.gd
##   flag_click. Steal (action 0) and return (4) are asked of the host, who grants (1 / 5, to everyone) when nobody
##   carries that flag and denies (2 / 6, to the asker) otherwise (0x63075); the host asks itself. CaptureFlag 61: [61,
##   slot, action, flag].
## - Carry (0x4E358, every frame): the flag 80 units over its carrier, the carrier's yaw. HUD icon at (566, 10).
## - Drops: the own death (0x4E10A) and another player's death or leaving (0x5D7F8) put the flag on the floor + 4,
##   tilted 200 / 2048 of a turn, home at once on a hazard floor; it goes home by itself 1080 ticks later (0x5F04E,
##   every machine on its own clock). Reminders "%s has your flag!" every 360 ticks (0x65556).
## - Requests don't block: the own death waits while one is out (net_world.gd holds UserDeath).

const NetCodec := preload("res://scripts/net_codec.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const Settings := preload("res://scripts/settings.gd")
const MenuScreen := preload("res://scripts/menu_screen.gd")
const Hud := preload("res://scripts/hud.gd")
const LevelCollision := preload("res://scripts/level_collision.gd")
const Spells := preload("res://scripts/spells.gd")
const T := NetCodec.T
const PICK_LAYER := 16           # object_talker.gd FLAT_LAYER: no movement or projectile mask has it; the use ray does
const HOLD_DEATH_MS := 2000.0    # the longest the own death waits for a flag request's answer
const LAYOUT := Vector2(640, 480)
const ICON_FRAME_MS := 80.0      # 0x15F45: a BSI with no frame time of its own

var level: Node = null
var net: Node = null
var world: Node = null
var flags: Array = []            # [blue, red]: {node, body, home: Transform3D, carrier: slot or -1, state: "home" |
                                 # "carried" | "dropped", return_ms, yaw}
var bases: Array = [null, null]  # [bbase, rbase] use bodies
var pending := -1                # the flag this machine asked the host for (-1 none)
var pending_ms := 0.0
var clock_ms := 0.0
var remind_ms := 0.0             # the next reminder check (0x65556 [0xF2223])
var said: Array = []             # tests: every line shown
var _last_pos := {}              # slot -> the figure's last place (a player who leaves drops there)
var _icon: CanvasLayer = null
var _icon_root := Node2D.new()


## The four objects of a level (by model, 5 chars), as {kind: mesh node}; empty when the level has none.
static func find_objects(level_root: Node, objects: Array) -> Dictionary:
	var out := {}
	for o: Dictionary in objects:
		var kind := NetRules.flag_kind(str(o.get("model", "")))
		if kind == "" or out.has(kind):
			continue
		var n: Node = level_root.find_child(str(o.get("node", "")), true, false)
		if n is Node3D:
			out[kind] = n
	return out


## On a map without flags setup() stops before the icon joins the tree, and a node outside the tree isn't freed with
## this one: free it here.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_icon_root) and _icon_root.get_parent() == null:
		_icon_root.free()


func setup(lv: Node, session: Node, nw: Node) -> bool:
	level = lv
	net = session
	world = nw
	var found := find_objects(lv.level_root, lv.meta.get("objects", []))
	if not (found.has("flag0") and found.has("flag1")):
		return false
	name = "net_flags"
	add_to_group("net_flags")
	process_mode = Node.PROCESS_MODE_ALWAYS
	lv.set("net_flags", self)
	for f in 2:
		var node: Node3D = found["flag%d" % f]
		_unsolid(node)
		var body := _pick_body(node)
		body.set_meta("flag_kind", "flag%d" % f)
		flags.append({"node": node, "body": body, "home": node.global_transform, "carrier": -1, "state": "home",
			"return_ms": 0.0, "yaw": node.global_rotation.y})
		_light(node)
		if found.has("base%d" % f):
			var bn: Node3D = found["base%d" % f]
			var bb: Node = _base_body(bn)
			bb.set_meta("net_flags", self)
			bb.set_meta("flag_kind", "base%d" % f)
			bases[f] = bn
			_light(bn)
	world.player_died.connect(_on_player_died)
	net.game.connect(_on_game)
	net.changed.connect(_on_table)
	_icon = CanvasLayer.new()
	_icon.name = "flag_icon"
	_icon.layer = 6
	_icon_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_icon_root.draw.connect(_draw_icon)
	_icon.add_child(_icon_root)
	_icon.visible = false
	add_child(_icon)
	return true


## 0x2CD4D: a flag is not solid; its level collision (trimesh pieces in the level's static body) goes.
func _unsolid(node: Node3D) -> void:
	var st: Node = level.collision.get("static") if level.get("collision") is Dictionary else null
	if st == null:
		return
	for cs: Node in st.get_children():
		if str(cs.get_meta("node", "")) == str(node.name):
			cs.queue_free()


func _pick_body(node: Node3D) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "flag_pick"
	body.collision_layer = PICK_LAYER
	body.collision_mask = 0
	var box := BoxShape3D.new()
	var aabb := (node as MeshInstance3D).get_aabb() if node is MeshInstance3D else AABB(Vector3(-0.2, 0, -0.2), Vector3(0.4, 1.0, 0.4))
	box.size = aabb.size.max(Vector3(0.05, 0.05, 0.05))
	var cs := CollisionShape3D.new()
	cs.shape = box
	cs.position = aabb.get_center()
	body.add_child(cs)
	body.set_meta("net_flags", self)
	node.add_child(body)
	return body


## The base's own body (level_collision.gd gives it one: it has a controller); a pick body when it has none.
func _base_body(node: Node3D) -> Node:
	for c: Node in node.get_children():
		if c is CollisionObject3D:
			return c
	return _pick_body(node)


## The flag's / base's light (0x2417A: BRIT 312, R 256), in the level's light list (level_lighting.gd, the
## remote lanterns' group).
func _light(node: Node3D) -> void:
	node.set_meta("light_up", 0.0)
	node.set_meta("light_r", NetRules.FLAG_R)
	node.set_meta("light_brit", NetRules.FLAG_BRIT)
	node.add_to_group("net_lantern")


func my_slot() -> int:
	return int(net.my_slot)


func my_team() -> int:
	return int(net.my_team())


func original() -> bool:
	return bool(net.settings.get("original_ctf", Settings.original_ctf()))


func team_name(team: int) -> String:
	var names: Array = net.team_names if net.team_names.size() == 2 else NetRules.default_team_names()
	return str(names[clampi(team, 0, 1)])


func player_name(slot: int) -> String:
	return str(net.players.get(slot, {}).get("name", ""))


func carriers() -> Array:
	return [int(flags[0]["carrier"]), int(flags[1]["carrier"])]


func homes() -> Array:
	return [flags[0]["state"] == "home", flags[1]["state"] == "home"]


## The flag the own player carries, or -1.
func carried_by_me() -> int:
	for f in 2:
		if int(flags[f]["carrier"]) == my_slot():
			return f
	return -1


## True when `n` (the own player or a figure) carries a flag (Ethereal is refused then, 0x28795).
func carries(n: Node) -> bool:
	for f in 2:
		if int(flags[f]["carrier"]) >= 0 and _actor(int(flags[f]["carrier"])) == n:
			return true
	return false


## The own death waits while a flag request is out (the original's death path waits for [0xF224B]).
func holds_death() -> bool:
	return pending >= 0 and pending_ms < HOLD_DEATH_MS


func icon_shown() -> bool:
	return _icon != null and _icon.visible


func _actor(slot: int) -> Node:
	if slot == my_slot():
		return level.get("player")
	return world.figures.get(slot)


func _say(key: String, args: Variant = null) -> void:
	var t := NetRules.text(key, key)
	if args != null:
		t = t % args
	said.append(t)
	var p: Node = level.get("player")
	if p != null:
		p.message.emit(t)


func _sound(id: int) -> void:
	if id > 0:
		Sound.play(id)


func _send(msg: Array, to_slot := -1) -> void:
	if net.level_live:
		net.send_game(msg, to_slot)


# --- the use click (0x4DC7C) -----------------------------------------------------------------------------------------

## A use click on a flag or base by the own player: always the flag code's (true).
const SETUP_WAIT := "The match hasn't begun yet."


func use(kind: String, by: Node) -> bool:
	if by != level.get("player"):
		return true
	if by.get("spawn_shield_locked") == true:
		by.message.emit(SETUP_WAIT)   # the match start's setup time: no flag yet
		return true
	var eth: bool = int(by.stats.get("flags", 0)) & Spells.F_ETHEREAL != 0 if by.get("stats") is Dictionary else false
	var what := NetRules.flag_click(kind, my_team(), carriers(), homes(), my_slot(), eth)
	var f := clampi(int(kind.right(1)), 0, 1)
	match what:
		"ethereal":
			_say("flag_ethereal")              # 0x4DCEE
		"safe":
			_say("flag_safe")                  # 0x4DDA8
		"own_away":
			_say("flag_own_stolen")            # 0x4DF4A
		"steal", "return":
			if by.has_method("end_spawn_shield"):
				by.end_spawn_shield()   # a flag is taken in the open
			_ask(0 if what == "steal" else 4, f)
		"capture":
			_capture(f)
	return true


func _ask(action: int, f: int) -> void:
	if net.is_host():
		_decide(my_slot(), action, f)
		return
	if pending >= 0:
		return   # one request at a time (the original waits in its loop)
	pending = f
	pending_ms = 0.0
	_send([T.CAPTURE_FLAG, my_slot(), action, f])


## The host (0x63075): a steal or a return is granted when nobody carries that flag.
func _decide(slot: int, action: int, f: int) -> void:
	var ok := int(flags[f]["carrier"]) < 0
	var answer := action + (1 if ok else 2)
	if ok:
		_send([T.CAPTURE_FLAG, slot, answer, f])
		_apply(slot, answer, f, true)
	elif slot == my_slot():
		_apply(slot, answer, f, true)
	else:
		_send([T.CAPTURE_FLAG, slot, answer, f], slot)


## The own capture (0x4DF60 / 0x4E056): sent to everyone without asking; +1 (0x4DFFD).
func _capture(f: int) -> void:
	_send([T.CAPTURE_FLAG, my_slot(), 3, f])
	_say("flag_you_captured%d" % f)
	_home(f)
	_sound(NetRules.flag_sound("you_capture", f, my_team(), 0, original()))
	var nf: Node = level.get("net_flow")
	if nf != null:
		nf.score_event("capture")


# --- CaptureFlag 61 (0x629D8) -----------------------------------------------------------------------------------------

func _on_game(from: int, a: Array) -> void:
	if a.is_empty() or int(a[0]) != T.CAPTURE_FLAG or a.size() < 4:
		return
	var action := int(a[2])
	var f := clampi(int(a[3]), 0, 1)
	if net.is_host() and from != my_slot():
		a[1] = from   # a client speaks only for itself
		match action:
			0, 4:
				_decide(from, action, f)
			3:
				if int(flags[f]["carrier"]) != from:
					return   # only the player carrying that flag captures it (as the host granted it)
				_apply(from, 3, f, false)
				net.relay_game(from, a)
				var nf: Node = level.get("net_flow")
				if nf != null:
					nf.server_score(from, "capture")   # the +1, kept by the host
		return
	if from != 0 and not net.is_host():
		return
	_apply(int(a[1]), action, f, false)


## One action on this machine. `own_grant`: the host applied its own decision.
func _apply(slot: int, action: int, f: int, own_grant: bool) -> void:
	var me: bool = slot == my_slot()
	var quiet: bool = net.is_host() and own_grant and not me and original()   # the original's host shows nothing
	match action:
		1:
			flags[f]["carrier"] = slot
			flags[f]["state"] = "carried"
			if me:
				pending = -1
				_say("flag_you_have%d" % f)    # 0x4DDD3 / 0x4DED7
				_sound(NetRules.flag_sound("you_steal", f, my_team(), 0, original()))
			elif not quiet:
				_say("flag_stolen%d" % f, player_name(slot))
				_sound(NetRules.flag_sound("stolen", f, my_team(), 0, original()))
				remind_ms = clock_ms + NetRules.REMIND_FIRST * NetRules.TICK_MS   # 0x62B90
		2, 6:
			if me:
				pending = -1
				_say("flag_grabbed")           # 0x4DD9C
		3:
			if me:
				return
			_say("flag_captured_by%d" % f, team_name(1 - f))   # 0x62EB3: the capturing team's name
			_home(f)
			_sound(NetRules.flag_sound("captured", f, my_team(), 0, original()))
		5:
			_home(f)
			if me:
				pending = -1
				_say("flag_you_returned%d" % f)   # 0x4DD62 / 0x4DE69
				_sound(NetRules.flag_sound("you_return", f, my_team(), 0, original()))
			elif not quiet:
				_say("flag_returned_by%d" % f, player_name(slot))
				_sound(NetRules.flag_sound("returned", f, my_team(), 0, original()))


func _home(f: int, upright := true) -> void:
	var fl: Dictionary = flags[f]
	fl["carrier"] = -1
	fl["state"] = "home"
	var node: Node3D = fl["node"]
	var t: Transform3D = fl["home"]
	if not upright:
		t.basis = Basis(Vector3.RIGHT, NetRules.FLAG_TILT * TAU / 2048.0) * t.basis
	node.global_transform = t


# --- drops (0x4E10A own, 0x5D7F8 others) -------------------------------------------------------------------------------

func _on_player_died(slot: int, _killer: int) -> void:
	for f in 2:
		if int(flags[f]["carrier"]) == slot:
			var n: Node = _actor(slot)
			var at: Vector3 = (n as Node3D).global_position if n != null else _last_pos.get(slot, (flags[f]["node"] as Node3D).global_position)
			drop(f, at, slot)


## A player who left (a drop or a boot, 0x63C62): its flag goes down where its figure last stood.
func _on_table() -> void:
	for f in 2:
		var c := int(flags[f]["carrier"])
		if c >= 0 and c != my_slot() and not net.players.has(c):
			drop(f, _last_pos.get(c, (flags[f]["node"] as Node3D).global_position), c)


## The flag `f` dropped by `slot` at `at` (the feet): on the floor + 4, tilted; a hazard floor sends it home.
func drop(f: int, at: Vector3, slot: int) -> void:
	var fl: Dictionary = flags[f]
	fl["carrier"] = -1
	var floor_y := at.y
	var hazard := false
	var space: PhysicsDirectSpaceState3D = (level as Node3D).get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(at + Vector3(0, 0.3, 0), at - Vector3(0, 20.0, 0), 1)
	var hit: Dictionary = space.intersect_ray(q)
	if not hit.is_empty():
		floor_y = float(hit["position"].y)
		hazard = LevelCollision.is_hazard(hit["collider"], int(hit["shape"]))   # 0x1BBE3 over 0x3F7C34
	var node: Node3D = fl["node"]
	var scale: Vector3 = (fl["home"] as Transform3D).basis.get_scale()
	var yaw := float(fl["yaw"])
	node.global_transform = Transform3D(
		(Basis(Vector3.RIGHT, NetRules.FLAG_TILT * TAU / 2048.0) * Basis(Vector3.UP, yaw)).scaled_local(scale),
		Vector3(at.x, floor_y + NetRules.FLAG_DROP_UP / 100.0, at.z))
	fl["state"] = "dropped"
	fl["return_ms"] = clock_ms + NetRules.RETURN_TICKS * NetRules.TICK_MS   # 0x4E21D
	var mine: bool = slot == my_slot()
	if hazard:
		_home(f, mine or not original())   # 0x4E1A6 own: upright; 0x5D8F6 others: the tilt stays
	if mine:
		_say("flag_you_lost%d" % f)        # 0x4E20C
		_sound(NetRules.flag_sound("you_lost", f, my_team(), 0, original()))
	else:
		_say("flag_lost_by%d" % f, player_name(slot))
		var dt := int(net.players.get(slot, {}).get("team", 1 - f))
		_sound(NetRules.flag_sound("lost", f, my_team(), dt, original()))


# --- every frame (0x4E358 carry, 0x5F04E auto return, 0x65556 reminders) --------------------------------------------------

func _process(delta: float) -> void:
	clock_ms += delta * 1000.0
	if pending >= 0:
		pending_ms += delta * 1000.0
	for s: int in world.figures:
		var fig: Node = world.figures[s]
		if is_instance_valid(fig):
			_last_pos[s] = (fig as Node3D).global_position
	for f in 2:
		var fl: Dictionary = flags[f]
		var c := int(fl["carrier"])
		if c >= 0:
			var n: Node3D = _actor(c) as Node3D
			if n != null:
				fl["yaw"] = n.global_rotation.y
				var scale: Vector3 = (fl["home"] as Transform3D).basis.get_scale()
				(fl["node"] as Node3D).global_transform = Transform3D(Basis(Vector3.UP, fl["yaw"]).scaled_local(scale),
					n.global_position + Vector3(0, NetRules.FLAG_UP / 100.0, 0))
		elif fl["state"] == "dropped" and clock_ms > float(fl["return_ms"]):
			_home(f)
			_say("flag_auto%d" % f)            # 0x5F185 / 0x5F25B
	if net.level_live and clock_ms > remind_ms:
		var t := my_team()
		if int(flags[t]["carrier"]) >= 0:
			_say("flag_has_yours", team_name(1 - t))   # 0x6557E / 0x655BB
		remind_ms = clock_ms + NetRules.REMIND_TICKS * NetRules.TICK_MS
	var show := carried_by_me() >= 0
	if _icon.visible != show:
		_icon.visible = show
	if show:
		_layout()
		_icon_root.queue_redraw()


func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := float(Hud.scale_for(vp))
	_icon_root.scale = Vector2(k, k)
	# (566, 10) is a screen-top spot in the original's 640 x 480: the HUD's x (its centred box), the window's top, as
	# hud.gd places LINE00 and SNEK00 (the box's own top lies far down a wide window: the icon floated mid-screen)
	_icon_root.position = Vector2(roundf((vp.x - LAYOUT.x * k) / 2.0), 0.0)


## 0x5F28F: the carried flag's picture at (566, 10), one frame per the BSI's frame time.
func _draw_icon() -> void:
	var f := carried_by_me()
	if f < 0:
		return
	var nm := "REDFLAG" if f == 1 else "BLUEFLAG"
	var e := MenuScreen.entry(nm)
	if e.is_empty():
		return
	var ms := float(e.get("timing", 0))
	var n := maxi((e["frames"] as Array).size(), 1)
	var tex := MenuScreen.texture(nm, int(clock_ms / (ms if ms > 0.0 else ICON_FRAME_MS)) % n)
	if tex != null:
		_icon_root.draw_texture(tex, NetRules.FLAG_ICON_AT + MenuScreen.offset_of(nm))


# --- the resync -----------------------------------------------------------------------------------------------------

func snapshot() -> Dictionary:
	var out := []
	for fl: Dictionary in flags:
		out.append({"state": fl["state"], "carrier": fl["carrier"], "at": (fl["node"] as Node3D).global_transform,
			"left_ms": float(fl["return_ms"]) - clock_ms, "yaw": fl["yaw"]})
	return {"flags": out}


func restore(d: Dictionary) -> void:
	var list: Array = d.get("flags", [])
	for f in mini(list.size(), 2):
		var e: Dictionary = list[f]
		var fl: Dictionary = flags[f]
		fl["state"] = str(e.get("state", "home"))
		fl["carrier"] = int(e.get("carrier", -1))
		fl["yaw"] = float(e.get("yaw", 0.0))
		fl["return_ms"] = clock_ms + float(e.get("left_ms", 0.0))
		if fl["state"] == "home":
			_home(f)
		elif e.get("at") is Transform3D:
			(fl["node"] as Node3D).global_transform = e["at"]
