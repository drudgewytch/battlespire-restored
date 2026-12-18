extends CharacterBody3D
## Another player in a network game: an actor of kind 0x43 drawn like a creature from a pre-rendered figure chosen by
## team colour and sex (0x5D598: red team -> rma / rfe, else bma / bfe: never by race or armour). Its owner sends where
## it is and a state word (net_codec.gd); net_world.gd moves it from net_interp.gd every frame. No name tag: a click
## says "You see %s."
##
## Sets per mode (0x47143 via 0x4720B; frame = time / the set's header timing, 0x473C1): 8 standing (also riding) = T,
## played back and forth; 0 moving = W; 1 swing = A; 2 knockback = D00's first frame held; 3 ducking = C; 4 casting =
## S; airborne (the sender's pose 5 -> mode 6) = J; deeper than the water + 16 = Z (0x6421B); all loop. Back to normal
## (0x63902): after knockback straight to T / W, after any other pose the pose's cycle ends first. Death (UserDeath,
## 0x61D19): the figure goes at once and D00 plays once at 100 ms a frame in its place. Lantern (0x200): a light of
## BRIT 100, R 256, 60 units up (level_lighting.gd, group "net_lantern"), also while invisible or dead.

const REMOTE_HEIGHT := 1.10
const SpriteBillboard := preload("res://scripts/sprite_billboard.gd")
const BloodEffect := preload("res://scripts/blood_effect.gd")
const NetCodec := preload("res://scripts/net_codec.gd")
const NetRules := preload("res://scripts/net_rules.gd")
const Spells := preload("res://scripts/spells.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const PC := preload("res://scripts/player_constants.gd")
const Walker := preload("res://scripts/walker.gd")
const MONSTER_LAYER := 4
const RADIUS := 0.40           # assumed: an actor's 40-unit radius (the creatures' steering radius)
const WATER_DEEP := 0.16       # code (0x6421B): deeper than the water level + 16 units -> mode 7
const FOOTSTEP_EVERY := 128    # code (0x5E15F): remote footsteps every 128 units on the floor unless sneaking
const KNOCK_SET := "stun"      # SpriteBillboard's held D00 frame 0, mirrored by side (the creatures' hurt pose too)
## WALK ANIM (bot videos: "their walking animation doesn't seem to match their speed"): MODERN plays the W set at the
## figure's ground speed over WALK_REF, the speed its file timing fits (Speed 55 on a normal map, PC.WALK_SPEED),
## clamped; ORIGINAL at the fixed timing (0x473C1). The pace follows Speed and a C / D map's x 456/256.
const WALK_REF := PC.WALK_SPEED
const WALK_RATE_MIN := 0.6
const WALK_RATE_MAX := 2.0
const SPEED_SMOOTH := 0.25     # s: the measured pace eases toward each frame's
const SPEED_JUMP := 12.0       # m/s: faster than this between two frames is a teleport or a respawn, not a pace
const Settings := preload("res://scripts/settings.gd")

var slot := -1
var player_name := ""
var team := 0
var sex := "M"
var prefix := "bma"
## The record as the others know it (Skills / Attributes / Armor / Wounds, 39-42, sent by the maintainer): what
## a blow at this player is rolled against. `player` makes every system treat it as a player.
var stats: Dictionary = {"player": true, "attributes": {"str": 50, "int": 50, "wil": 50, "agi": 50, "end": 50,
	"spd": 50, "per": 50, "luck": 50}, "skills": {}, "wounds": 1, "wounds_max": 1, "flags": 0, "armour": [0, 0, 0, 0, 0, 0]}
var dead := false
var yaw := 0.0
var state := 0
var sigil_parker := false       # state bit 0x20 (it parks a sigil with its amulet on its own machine)
var spawn_shielded := false     # state bit S_SHIELD, its respawn shield (NetCodec.shield_hidden)
var zone := ""                  # the interior it is in (SubmapChange 55; "" = the level)
var riding_id := -1             # the vehicle it rides (Enter granted 52), -1 none
var moving := false
var deep_water := false
var anim_set := "t"
var lantern_on := false
var net_world: Node = null      # net_world.gd: where a blow at this figure goes
var body_radius := RADIUS
var footsteps := 0              # for tests
var pending_hits: Array = []    # blows struck at this figure this frame, sent by net_world (M2U / U2U)
var sprite := SpriteBillboard.new()
var _to_normal := false         # a pose is finishing its cycle before the normal set (0x63902)
var _step_from := Vector3.INF
var _foot := 0
var _lighting: Node = null
var _tint_frame := 0
var lamp: OmniLight3D = null    # the lantern in the modern lighting mode (the original mode's is in the light list)
var ground_speed := 0.0         # m/s, horizontal, smoothed (WALK ANIM)
var _speed_from := Vector3.INF
var shield_known := 0           # host: the Shield the maintainer last reported; what creatures' blows soaked since is sent back


## Physics processing on: creatures only activate for and target actors that process (monster.gd _active,
## monster_ai.gd _pick_target). The figure itself is moved by net_world.gd.
func _physics_process(_delta: float) -> void:
	pass


func _init() -> void:
	collision_layer = MONSTER_LAYER   # the others bump into it as into a creature
	collision_mask = 0                # moved by its snapshots, never by physics
	# An upright prism, not a cylinder (walker.gd upright_prism: a body's edge against a cylinder's flat end overflows
	# Godot Physics' contact buffer)
	var shape: Shape3D = Walker.upright_prism(RADIUS, REMOTE_HEIGHT)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position.y = REMOTE_HEIGHT / 2.0
	add_child(cs)
	sprite.metres_per_pixel = SpriteBillboard.CODE_METRES_PER_PIXEL   # the code's figure size
	add_child(sprite)
	add_to_group("actors")
	add_to_group("net_remote")


static func prefix_for(team_id: int, sex_code: String) -> String:
	return ("r" if team_id == 1 else "b") + ("fe" if sex_code == "F" else "ma")


## The lobby record (net_session players[slot]): name, team, sex.
func setup(s: int, record: Dictionary) -> void:
	slot = s
	player_name = str(record.get("name", ""))
	team = int(record.get("team", 0))
	sex = "F" if str(record.get("sex", "M")) == "F" else "M"
	name = "remote_%d" % s
	stats["sex"] = sex
	stats["team"] = team
	prefix = prefix_for(team, sex)
	sprite.setup(prefix)
	var d: Array = sprite.meta.get("anims", {}).get("d", [])
	if not d.is_empty():
		sprite.meta["anims"]["death"] = [d[0]]   # code: only D00 is ever loaded (the record's single file)
	_mend_scales(sprite.meta.get("anims", {}))
	anim_set = "t"
	sprite.play("t", true, true)


## Data slip ("the males keep changing sizes"): BFE Z's scale word is 256 at every facing where the figure's other
## sets, and her red twin RFE Z (the same art), have 97-184, so the code (which sizes each image by its word, 0x8B747)
## drew the blue female swimming at 2.6 x. A set whose word is 256 while the standing set's at that facing is not takes
## the standing set's.
static func _mend_scales(anims: Dictionary) -> void:
	var t: Array = anims.get("t", [])
	for set_key: String in anims:
		var fs: Array = anims[set_key]
		for i in mini(fs.size(), t.size()):
			var e: Dictionary = fs[i]
			if SpriteBillboard.scale_of(e) >= 256.0 and SpriteBillboard.scale_of(t[i]) < 256.0:
				e["scale_word"] = SpriteBillboard.scale_of(t[i])


## The set letter (or KNOCK_SET) for a state word, as 0x63902 / 0x47143 choose it.
static func set_for(st: int, is_moving: bool, deep: bool, anims: Dictionary) -> String:
	match NetCodec.pose(st):
		NetCodec.Pose.SWING:
			return "a"
		NetCodec.Pose.KNOCK:
			return KNOCK_SET
		NetCodec.Pose.DUCK:
			return "c" if anims.has("c") else "t"   # the red female has no C set
		NetCodec.Pose.CAST:
			return "s"
		NetCodec.Pose.JUMP:
			return "j"
	if deep:
		return "z"
	return "w" if is_moving else "t"


## Another player's or bot's swing was silent here; only the swinger's own machine played it (player_combat.gd,
## 0x49567). The figure plays it as its swing set starts, by the weapon its STATS report. A host's bot figure stays
## quiet: the bot's own body (player.gd) plays it there.
var body_sounds := false
## The host's bot figure is a picture only. It was solid (MONSTER_LAYER) beside the bot's own body, so on the host
## every bot was two solid bodies a little apart, and the others came to rest on the figure's head. The body is what is
## bumped, struck and shot.
var host_bot := false


## A snapshot's state word: the effect bits now, the set in _process.
func apply_state(st: int) -> void:
	state = st
	var fl := int(stats.get("flags", 0))
	fl = fl | Spells.F_INVISIBILITY if st & NetCodec.S_INVISIBLE else fl & ~Spells.F_INVISIBILITY
	stats["flags"] = fl
	if st & NetCodec.S_CLOAK:   # the Chameleon / Shadow cloak (stealth.gd)
		stats["cloak"] = 0xC0
	else:
		stats.erase("cloak")
	stats["sneak"] = st & NetCodec.S_SNEAK != 0
	spawn_shielded = st & NetCodec.S_SHIELD != 0   # drawn unseen by S_INVISIBLE; no one picks it as a target
	sigil_parker = st & NetCodec.S_SIGIL != 0   # it parks a sigil on its machine (sigils.gd parks it here too)
	var lit := st & NetCodec.S_LANTERN != 0
	if lit != lantern_on:
		lantern_on = lit
		if lit:
			add_to_group("net_lantern")
		else:
			remove_from_group("net_lantern")


## Where the interpolation puts it this frame.
func set_from(pos: Vector3, y: float, is_moving: bool) -> void:
	if physics_interpolation_mode != PHYSICS_INTERPOLATION_MODE_OFF:
		physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_OFF   # placed every frame (already smooth): no second blend
	global_position = pos
	yaw = y
	rotation = Vector3(0, y, 0)
	moving = is_moving
	_footstep()


func _footstep() -> void:
	if _step_from == Vector3.INF:
		_step_from = global_position
	if dead or MonsterMath.dist3d(_step_from, global_position) < FOOTSTEP_EVERY:
		return
	_step_from = global_position
	if NetCodec.pose(state) == NetCodec.Pose.JUMP or deep_water:
		return   # off the floor (record +0x48 airborne / in water): the point moves, no sound
	if not bool(stats.get("sneak", false)):
		footsteps += 1
		Sound.play(Sound.footstep_id(_foot), self)
	_foot ^= 1


func _process(delta: float) -> void:
	_pick_set()
	_measure_speed(delta)
	sprite.advance(delta * (walk_rate(ground_speed, Settings.original_walk_anim()) if anim_set == "w" else 1.0))
	var cam := get_viewport().get_camera_3d()
	if cam:
		sprite.update_view(cam.global_position)
	if _lighting == null or not is_instance_valid(_lighting):
		_lighting = get_tree().get_first_node_in_group("level_lighting")
	_tint_frame += 1
	if _lighting and (_tint_frame + get_instance_id()) % 4 == 0:
		sprite.modulate = _lighting.sprite_tint(global_position + Vector3(0, REMOTE_HEIGHT * 0.5, 0))
		if _lighting.has_method("sprite_far_cut"):
			sprite.far_cut = _lighting.sprite_far_cut()   # cut at the far distance with the original fog
	if _lighting:
		_update_lamp()
		# design call, as for creatures (monster.gd): in modern lighting Godot's lights shade the figure and it casts
		# its cut-out outline's shadow; the original mode keeps it flat and shadowless
		var modern: bool = str(_lighting.get("mode")) == "modern"
		if sprite.shaded != modern:
			sprite.shaded = modern
			sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED if modern and figure_shadows \
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if dead:
		sprite.visible = not sprite.finished
		return
	sprite.visible = (not int(stats.get("flags", 0)) & Spells.F_INVISIBILITY and int(stats.get("cloak", 0)) == 0) \
		or Spells.viewer_flags & Spells.F_DETECT_INVISIBILITY != 0


func _measure_speed(delta: float) -> void:
	var p := global_position
	if _speed_from != Vector3.INF and delta > 0.0:
		var v := Vector2(p.x - _speed_from.x, p.z - _speed_from.z).length() / delta
		if v < SPEED_JUMP:
			ground_speed += (v - ground_speed) * minf(delta / SPEED_SMOOTH, 1.0)
	_speed_from = p


static func walk_rate(speed: float, original: bool) -> float:
	return 1.0 if original else clampf(speed / WALK_REF, WALK_RATE_MIN, WALK_RATE_MAX)


func _pick_set() -> void:
	if dead:
		return
	var want := set_for(state, moving, deep_water, sprite.meta.get("anims", {}))
	if want == anim_set:
		_to_normal = false
		return
	var normal := NetCodec.pose(state) == NetCodec.Pose.NORMAL
	if normal and anim_set != KNOCK_SET and anim_set not in ["t", "w", "z"]:
		# code (0x63902): a pose plays out its cycle before the normal set (knockback goes at once)
		if sprite.frame_index < sprite.frame_count() - 1:
			_to_normal = true
			return
	_to_normal = false
	if want == "a" and anim_set != "a" and not body_sounds:
		Sound.play(Sound.swing_id(int(stats.get("weapon_type", -1))), self)
	anim_set = want
	if want == KNOCK_SET:
		sprite.play(KNOCK_SET, false)
	else:
		sprite.play(want, true, want == "t")   # T is the standing set, back and forth (0x4733F)


## The modern lighting mode draws Godot lights (level_lighting.gd): the lantern is one of them there, as the own
## player's is (BRIT 100, R 256, 60 units up, also while invisible or dead).
static var figure_shadows := true   # perf runs try without


func _update_lamp() -> void:
	var modern: bool = _lighting != null and str(_lighting.get("mode")) == "modern"
	if lamp == null and lantern_on and modern:
		lamp = OmniLight3D.new()
		lamp.name = "lantern"
		lamp.position.y = 0.60
		lamp.omni_range = _lighting.light_range_m(256)
		lamp.omni_attenuation = 0.5
		lamp.light_energy = _lighting.light_energy(100)
		lamp.light_specular = 0.0
		add_child(lamp)
	if lamp != null:
		lamp.visible = lantern_on and modern


## UserDeath (0x61D19-0x61D75): the figure goes; D00 plays once in its place.
func die() -> void:
	if dead:
		return
	dead = true
	collision_layer = 0
	Sound.play(Sound.death_id(sex), self)   # the death cry, heard where the figure falls
	anim_set = "death"
	sprite.play("death", false)


## PlaceRemotePlayer for its own slot (0x6092A): back, standing.
func revive() -> void:
	dead = false
	collision_layer = 0 if host_bot else MONSTER_LAYER
	anim_set = "t"
	sprite.play("t", true, true)
	sprite.visible = true


## The click's line (0x4D09E): "You see %s."
func remote_name() -> String:
	return NetRules.text("you_see", "You see %s.") % player_name


func armour_at(location: int) -> int:
	var a: Variant = stats.get("armour")
	return int(a[location]) if a is Array and location >= 0 and location < (a as Array).size() else 0


func ducked() -> bool:
	return NetCodec.pose(state) == NetCodec.Pose.DUCK


## A blow at this player on this machine: its owner applies it (net_world sends it there).
var _heavy_next := false   # the next blow is a critical or strong hit (its view jolts)


func heavy_hit() -> void:
	_heavy_next = true


func take_damage(n: int, by: Node, _flag := false) -> void:
	var heavy := _heavy_next
	_heavy_next = false
	if dead or n <= 0:
		return
	var lvl_ss: Node = get_tree().get_first_node_in_group("summoner") if is_inside_tree() else null
	if lvl_ss != null and n > 0:
		lvl_ss.note_strike(by, self)   # the striker's summons take this one on
	pending_hits.append({"n": n, "by": by, "loc": -1, "heavy": heavy})
	if net_world != null:
		net_world.figure_hit(self)


## A landed blow on a player figure shows the hit blood as on a creature, at the creatures' share of the figure's
## height (monster.gd BLOOD_AT).
const BLOOD_AT := 0.6
const FIGURE_HEIGHT := 0.90    # the code's figure, a male's front view (0x8B747; the player's 90-unit headroom)


func bleed() -> void:
	var cam := get_viewport().get_camera_3d()
	BloodEffect.spawn(get_parent(), global_position, cam.global_position if cam else global_position, BLOOD_AT * FIGURE_HEIGHT, "", sprite)


## The blow's hit location (the creature's roll, after take_damage): the armour piece there wears.
func struck_at(location: int) -> void:
	if not pending_hits.is_empty():
		pending_hits[-1]["loc"] = location


## A lunge ran into this player (UserKnock, 0x674D9): only its owner pushes itself.
func net_knock(push_yaw: float) -> void:
	if net_world != null:
		net_world.user_knock(self, push_yaw)
