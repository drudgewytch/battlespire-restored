extends "res://scripts/walker.gd"
## A creature: walks like the player (walker.gd), driven by monster_ai.gd through the same intents, drawn
## as a camera-facing sprite (sprite_billboard.gd). Stats come from build/monsters/creatures.json with the
## spawn point's overrides. Level-owned: `players` is the level's list of players (co-op ready) and `targets` the
## level's actors of other teams (level_viewer.gd `_retarget`; just the players for a creature made on its own).

const Spells := preload("res://scripts/spells.gd")
const Stealth := preload("res://scripts/stealth.gd")
const RandomLoot := preload("res://scripts/random_loot.gd")
const Character := preload("res://scripts/character.gd")
const SpawnOverride := preload("res://scripts/spawn_override.gd")
const SpriteBillboard := preload("res://scripts/sprite_billboard.gd")
const MonsterAI := preload("res://scripts/monster_ai.gd")
const Combat := preload("res://scripts/combat.gd")
const BloodEffect := preload("res://scripts/blood_effect.gd")
const LevelLighting := preload("res://scripts/level_lighting.gd")
const PUSH_RATE := 15.0
const BLOOD_AT := 0.6   # fraction of the body height

var _stun_ms := 0.0      # time into the current stun
var _stun_len := 0.0     # stun length, ms (5 x knockback)
var _push_kb := 0
var _push_power := 1.0         # a factor on the push's distance (modern player blows: Combat.knock_power(kb))
var _push_dir := Vector3.ZERO
## Modern: the direction the next player blow knocks this creature, set by the striker just before take_damage (a
## melee swing: along the drag; an arrow or a spell: along its flight) and used up by it. Zero: the player's facing.
var hit_dir := Vector3.ZERO
var stun_swings := 0     # code +0x284: swing checks still to skip after the player's stunning critical (0x42C93)
var wall_hits := 0       # for tests: knockback-into-a-wall blows taken
var _wall_acc := 0.0     # the wall rule's game-frame pacing
## Knockback into a wall (code, the creature mover 0x45843): while the knockback runs (now < +0x294, 0x45C80) and the
## collision move 0x2BB70 returns null (its sweep met a wall, 0x2BC75, or found no floor), the creature takes 5 with
## no source (0x42E2F(creature, 0, 5, knock 0, element -1) at 0x45C91-0x45C9F). The mover runs once a game frame, so
## a creature held against a wall takes it every frame until the push ends; the port paces it at GAME_FPS.
const WALL_DAMAGE := 5

const RADIUS := 0.40   # code: object collision radius used while steering (40 units)
const HEIGHT := 1.0    # assumed

var creature: Dictionary = {}
var spawn: Dictionary = {}     # the spawn record it came from (code, start state, overrides, loot)
var override: Dictionary = {}  # its STRU 106 record (spawn_override.gd parse); "spells" replaces its own lists
var special := 0               # code +0x242: 1 and 2 are the creature specials (creature_specials.gd)
var stats: Dictionary = {}
var team := 8          # code: monsters are team 8; players 0/1
var summon_left_ms := -1.0   # a summoned creature's time left (summoning.gd); -1 = not summoned
signal roster_changed            # hidden, back, or dead: the level refreshes the candidate lists
var dead := false
var carried: Array = []        # items it carries (spawn loot); dropped as a sack on death (code 0x47A31)
var world_items: Node = null   # the level's world_items.gd
var targets: Array = []        # candidates: the level's actors of other teams (shared per team, not copied)
var players: Array = []        # the level's players: activation (0x451D8) and an ally's leader (0x4853A)
var ai: RefCounted
var talk_code := ""             # conversation script (STRU 108, else the level's default for its type)
var talked := false             # code +0x13 bit 0x40: a waiting talker starts a conversation only once
var conversation: Node = null   # the level's conversation screen (set by the level)
var _hidden_ms := 0.0           # TELEPORT_n: hidden and inert for n seconds
var zone := ""                  # the interior it belongs to ("" = the level; code: its parent door, 0x4654E)
var frozen := false             # outside the player's group (interiors.gd apply_zone_to_creatures)
var _settle_wait := 0           # physics steps to wait before the first floor search after unfreezing
var sprite := SpriteBillboard.new()
## network games (net_world.gd): the host's id for this creature; on a client every creature is a mirror of the
## host's (no AI, no own movement: positions and animations come from the host's MonsterMove), and blows dealt to it go
## to the host; the host's creatures report hurts, deaths and removals to every client.
var net_id := 0
var net_mirror := false
var net_world: Node = null
var last_by: Node = null        # who dealt the last blow (the kill credit, +0x2DF: MonsterDeath's killer)


func _init() -> void:
	collision_layer = MONSTER_LAYER
	collision_mask = WORLD_LAYER | PLAYER_LAYER | MONSTER_LAYER
	_make_body(RADIUS, HEIGHT)
	add_child(sprite)
	add_to_group("actors")
	_tick_phase = _phase_next   # alternate creatures update on alternate physics frames
	_phase_next = (_phase_next + 1) % 2


## creature: a creatures.json entry; spawn: a spawn entry (start_state, overrides).
func setup(c: Dictionary, spawn_rec: Dictionary, level_players: Array, graph: RefCounted, activation_units: int, seed_value: int) -> void:
	creature = c
	spawn = spawn_rec
	stats = Character.creature(c)
	# code (0x46738-0x46804): the spawn's STRU 106 record, each non-zero field replacing the creature table's value
	override = SpawnOverride.parse(spawn_rec.get("setting"))
	var o: Dictionary = {}
	if override["present"]:
		for k: String in ["speed", "strength", "spell_points", "health", "skill_all"]:
			if int(override[k]) != 0:
				o[k] = int(override[k])
	else:
		o = spawn_rec.get("overrides", {})   # a creature made without a spawn record (summons, tests)
	if o.has("speed"):
		stats["attributes"]["spd"] = int(o["speed"])
	if o.has("strength"):
		stats["attributes"]["str"] = int(o["strength"])
	# spell points (creature record +0x40, or the spawn's override): current and maximum (code: +0x60 / +0x62)
	stats["spell_points"] = int(o.get("spell_points", c.get("spell_points", 0)))
	stats["spell_points_max"] = stats["spell_points"]
	if o.has("health"):
		stats["wounds"] = int(o["health"])
		stats["wounds_max"] = int(o["health"])
	if o.has("skill_all"):
		for id in stats["skills"]:
			stats["skills"][id] = int(o["skill_all"])
	if int(override.get("flags", 0)) != 0:
		stats["flags"] = int(stats.get("flags", 0)) | int(override["flags"])   # code (0x465D7): OR'ed into +0x172
	# The creature table's +0x4C read as effect flags (Vermai 0x80: UESP's innate Chameleon); only its Shadow /
	# Chameleon bits (the others aren't decoded). They do nothing in original mode, as in GAME.EXE.
	if int(c.get("flag", 0)) & Stealth.MASK:
		stats["flags"] = int(stats.get("flags", 0)) | (int(c.get("flag", 0)) & Stealth.MASK)
	# code: steering speed 160 + Spd x 435/256 units/s (Scamp, Spd 65: 270 units/s)
	walk_speed = (160.0 + stats["attributes"]["spd"] * 435.0 / 256.0) / 100.0
	targets = level_players
	players = level_players
	ai = MonsterAI.new(self, graph, activation_units, seed_value)
	ai.state = int(spawn_rec.get("start_state", 9))
	if override["present"]:
		ai.state = int(override["state"]) if int(override["state"]) != 0 else 9   # code: [6] -> +0x232, 0 keeps 9
	sprite.setup(str(c.get("sprite_prefix", "")))
	sprite.play("special", true, true)   # code: standing = the idle loop (the 's' set back and forth), not walking
	name = "%s_%d" % [c.get("name", "monster"), int(spawn_rec.get("id", 0))]
	zone = str(spawn_rec.get("zone", ""))


## The original updates each creature once per game frame, at most 30 a second (MonsterAI.tick_every). A creature
## thinks and moves on every tick_every-th physics frame with the time since its last update, half the creatures on
## each frame (by spawn order); its sprite is drawn between its last two positions (drawn_position), so it still moves
## on every frame.
static var _phase_next := 0
var _tick_phase := 0
var _tick_acc := 0.0
var _tick_frame := -1          # the physics frame of the last update
var _draw_from := Vector3.ZERO
var _draw_to := Vector3.ZERO
var ticks := 0                 # updates so far (tests)


func _physics_process(delta: float) -> void:
	if not _passing.is_empty():
		prune_exceptions()   # a deleted body passed through leaves nothing stale (walker.gd)
	if net_mirror:
		return   # moved by the host's snapshots (net_world.gd)
	if _settle_wait > 0:
		_settle_wait -= 1   # just unfrozen before its first floor search: the zone's collision is only now going in
		return
	if _settle() or dead or ai == null:
		return
	_tick_acc += delta
	var every := maxi(MonsterAI.tick_every, 1)
	if (Engine.get_physics_frames() + _tick_phase) % every != 0:
		return
	var dt := _tick_acc
	_tick_acc = 0.0
	if every > 1 and physics_interpolation_mode != PHYSICS_INTERPOLATION_MODE_OFF:
		physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_OFF   # drawn_position smooths it instead
	var from := global_position if global_position.distance_to(_draw_to) > 0.001 or _tick_frame < 0 else _draw_to
	slide_frames = clampi(Engine.get_physics_frames() - _tick_frame, 1, every) if _tick_frame >= 0 else 1
	ticks += 1
	_tick(dt)
	slide_frames = 1   # a move made outside an update (a test, a push) spans one physics frame
	_draw_from = from
	_draw_to = global_position
	_tick_frame = Engine.get_physics_frames()


## Where the creature is drawn at `frac` of the way through the current physics frame: between its last two updates.
## A move made outside an update (a teleport, a floor search) is drawn at once.
func drawn_position(frac: float) -> Vector3:
	var every := maxi(MonsterAI.tick_every, 1)
	if every <= 1 or _tick_frame < 0 or global_position.distance_to(_draw_to) > 0.001:
		return global_position
	var t := (float(Engine.get_physics_frames() - _tick_frame) + frac) / every
	return _draw_from.lerp(_draw_to, clampf(t, 0.0, 1.0))


func _tick(delta: float) -> void:
	if summon_left_ms >= 0.0:
		summon_left_ms -= delta * 1000.0
		if summon_left_ms <= 0.0:
			summon_left_ms = -1.0
			remove_from_level()   # code: back to the reserve: no death, no sound, no loot sack
			return
	if _lasting_step(delta * 1000.0):
		return   # it died of a lasting spell
	if _hidden_ms > 0.0:
		_hidden_ms -= delta * 1000.0
		if _hidden_ms <= 0.0:
			_set_present(true)
		return
	if stunned():
		_stunned_step(delta)
		return
	if _talk_held():
		if sprite.anim == "walk":
			sprite.play("special", true, true)
		return
	if not _active():
		if sprite.anim == "walk":
			sprite.play("special", true, true)   # out of range it stands idle, not walking in place
		return
	ai.think(delta)
	if not ai.path_mode:
		_walk(delta)
	_cloak_step(delta)


## Single player pauses the world while the player talks, so a talker never acts during its conversation; a co-op game
## runs on, and a hostile creature talked to kept hitting its speaker out of the conversation. On the host a creature
## someone is talking to (net_coop.gd locks) stands and waits until it ends.
func _talk_held() -> bool:
	if net_world == null or net_mirror:
		return false
	var nc: Variant = net_world.level.get("net_coop")
	if nc == null or not (nc as Object).has_method("key_of"):
		return false
	var key: String = nc.key_of(self)
	return key != "" and (nc.locks as Dictionary).has(key)


## Attacked or dead: a co-op conversation with it ends (net_coop.gd creature_struck).
func talk_struck() -> void:
	if net_world == null or net_mirror:
		return
	var nc: Variant = net_world.level.get("net_coop")
	if nc != null and (nc as Object).has_method("creature_struck"):
		nc.creature_struck(self)


## Chameleon / Shadow (stealth.gd): only a creature carrying either flag, every CREATURE_EVERY physics frames,
## staggered. A creature waiting to talk (state 13) or on a player's team doesn't hide. On a client the host's
## MonsterMove row sets the cloak instead (net_world.gd).
var _cloak_frame := 0
var _cloak_ms := 0.0


func _cloak_step(delta: float) -> void:
	_cloak_ms += delta * 1000.0
	if int(stats.get("flags", 0)) & Stealth.MASK == 0 and int(stats.get("cloak", 0)) == 0:
		_cloak_ms = 0.0
		return
	_cloak_frame += 1
	if (_cloak_frame + get_instance_id()) % Stealth.CREATURE_EVERY != 0:
		return
	if _lighting == null or not is_instance_valid(_lighting):
		_lighting = get_tree().get_first_node_in_group("level_lighting")
	var allowed: bool = not dead and team not in [0, 1] and (ai == null or ai.state != 13)
	Stealth.update(self, stats, _cloak_ms, global_position + Vector3(0, body_height() * 0.5, 0), RADIUS, _lighting,
		null, Spells.original_effects(), allowed)
	_cloak_ms = 0.0


var _lighting: Node = null
var _tint_frame := 0
var _tint_beyond := false
const CLOAK_SHIMMER := 0.2
const CLOAK_FADE_S := 0.4    # seconds to fade between seen and cloaked
## Type -> light colour.
const GLOW_KINDS := {8: Color(1.0, 0.55, 0.22), 9: Color(0.45, 0.72, 1.0)}
const GLOW_SPRITE := 0.35    # the picture's own light, a share of its colour
const GLOW_ENERGY := 0.9
const GLOW_RANGE := 3.0      # m
const GLOW_FLICKER := 0.25   # the light dips at most 25% (slight)
var glow_light: OmniLight3D = null


## The glow (GLOW_KINDS) for this frame: on in modern lighting while alive, off otherwise.
func _glow_step() -> void:
	var colour: Variant = GLOW_KINDS.get(creature_type())
	var on: bool = colour != null and not dead and sprite.visible and _lighting != null and _lighting.mode == "modern"
	sprite.glow = GLOW_SPRITE * sprite.fade if on else 0.0
	if not on:
		if glow_light != null:
			glow_light.visible = false
		return
	if glow_light == null:
		glow_light = OmniLight3D.new()
		glow_light.name = "Glow"
		glow_light.light_color = colour
		glow_light.omni_range = GLOW_RANGE
		glow_light.shadow_enabled = false
		glow_light.position = Vector3(0, body_height() * 0.6, 0)
		add_child(glow_light)
	glow_light.visible = true
	var e := GLOW_ENERGY * sprite.fade
	if not LevelLighting.steady_flames():
		var t := Time.get_ticks_msec() * 0.006
		var sd := get_instance_id() & 0xffff
		e *= 1.0 - GLOW_FLICKER * (0.6 * LevelLighting._noise(t, sd) + 0.4 * LevelLighting._noise(t * 2.7, sd + 57))
	glow_light.light_energy = e


func _process(delta: float) -> void:
	sprite.advance(delta)
	if not net_mirror and _tick_frame >= 0:
		var off := drawn_position(Engine.get_physics_interpolation_fraction()) - global_position
		sprite.position = global_basis.inverse() * off if off.length_squared() > 0.0 else Vector3.ZERO
	# shaded by the level's lighting at the sprite's centre (approximation; see level_lighting.sprite_tint)
	if _lighting == null or not is_instance_valid(_lighting):
		_lighting = get_tree().get_first_node_in_group("level_lighting")
	var cam := get_viewport().get_camera_3d()   # perf: looked up once a frame (was twice)
	# every 4th frame (staggered), and only within the visible distance: light changes in 80 ms steps
	_tint_frame += 1
	if _lighting and (_tint_frame + get_instance_id()) % 4 == 0:
		# perf: beyond the far distance only once, on the way out (the tint used to freeze at its last lit value
		# there, so creatures walking off showed lit in the black)
		var beyond: bool = cam != null and cam.global_position.distance_to(global_position) * 100.0 > _lighting.effective_far()
		if not beyond or not _tint_beyond:
			var tint: Color = _lighting.sprite_tint(global_position + Vector3(0, body_height() * 0.5, 0))
			if sprite.modulate != tint:
				sprite.modulate = tint   # perf: only when it changed (the setter redraws the sprite)
		_tint_beyond = beyond
		if _lighting.has_method("sprite_far_cut"):
			sprite.far_cut = _lighting.sprite_far_cut()
	# In the modern lighting mode Godot's lights shade the sprite
	if _lighting and sprite.shaded != (_lighting.mode == "modern"):
		sprite.shaded = _lighting.mode == "modern"
	# Creatures cast shadows in modern mode (the sprite's cut-out outline, turned to each light); not a see-through
	# one (the Ghost's and Wraith's blend table, a cloak's shimmer)
	var shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED if sprite.shaded and sprite.fade >= 1.0 \
		and not sprite.translucent() else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if sprite.cast_shadow != shadow:
		sprite.cast_shadow = shadow
	if cam:
		sprite.update_view(cam.global_position)
	# code (0x3DCE5): an invisible creature is drawn only for a player with Detect Invisibility. A dead one's death
	# set is the original's death effect (0x1D8DF), deleted after its last frame (0x3DA12 -> 0x1D5F2): gone for good
	# (this line used to show the last frame again, a frozen white diamond over the sack)
	if dead and sprite.finished:
		sprite.visible = false
		set_process(false)
		return
	var detect := Spells.viewer_flags & Spells.F_DETECT_INVISIBILITY != 0
	sprite.visible = (not int(stats.get("flags", 0)) & Spells.F_INVISIBILITY) or detect
	var want := CLOAK_SHIMMER if not dead and not detect and int(stats.get("cloak", 0)) != 0 else 1.0
	if sprite.fade != want:
		sprite.fade = move_toward(sprite.fade, want, delta * (1.0 - CLOAK_SHIMMER) / CLOAK_FADE_S)
	_glow_step()


## Random loot for this creature (0x466FE): row 8 + its type. Returns how many items were added.
func add_random_loot(level: int, rng: RandomNumberGenerator, level_cd := false) -> int:
	var got: Array = RandomLoot.roll(RandomLoot.row(RandomLoot.CREATURE_ROW + creature_type()), level, rng, level_cd)
	carried.append_array(got)
	return got.size()


## The creature table index (code: the talk counter and talking-head clips go by it).
func creature_type() -> int:
	return int(creature.get("index", 0))


## Saved games (the tree's kind-0x12 records): what the creature is and where, its record (health, spells, flags),
## team, loot, talk state and timers. Its AI isn't saved (0x30F6B on load): see remap_ai.
func snapshot() -> Dictionary:
	var st := stats.duplicate()
	st.erase("effects")
	if st.has("lasting"):
		st["lasting"] = (st["lasting"] as Dictionary).duplicate(true)
	if st.has("pools"):
		st["pools"] = (st["pools"] as Dictionary).duplicate()
	Stealth.clear(st)   # the Chameleon / Shadow cloak is worked out again each frame (and kept out of the network table)
	return {"type": creature_type(), "spawn": spawn, "name": str(name), "pos": global_position, "yaw": yaw,
		"stats": st, "team": team, "summon_left_ms": summon_left_ms, "summoned": is_in_group("summons"),
		"dead": dead, "carried": carried, "talked": talked, "talk_code": talk_code, "hidden_ms": _hidden_ms,
		"special": special, "ai_state": ai.state if ai else 9, "zone": zone}


## code (0x30F6B): on load the target is cleared and the AI state remapped: 13 (waiting talker) stays, 4 / 5 / 6
## (flee, wander) become 4, anything else 9 (decide again). Paths, goals and swings start afresh.
static func remap_ai(state: int) -> int:
	if state == 13:
		return 13
	if state in [4, 5, 6]:
		return 4
	return 9


## A Vampiric Drain on its Speed slows its steering at once (the code's 160 + Spd x 435/256 units/s, as set up).
func attributes_changed() -> void:
	walk_speed = (160.0 + int(stats["attributes"].get("spd", 50)) * 435.0 / 256.0) / 100.0


## The saved creature back on a creature made by the level for the same type and spawn (before place()).
func restore(d: Dictionary) -> void:
	var st: Variant = d.get("stats")
	if st is Dictionary and not (st as Dictionary).is_empty():
		stats = st
		walk_speed = (160.0 + int(stats["attributes"].get("spd", 50)) * 435.0 / 256.0) / 100.0
	team = int(d.get("team", team))
	summon_left_ms = float(d.get("summon_left_ms", -1.0))
	carried = d.get("carried", [])
	talked = bool(d.get("talked", false))
	talk_code = str(d.get("talk_code", talk_code))
	special = int(d.get("special", special))
	zone = str(d.get("zone", zone))
	yaw = float(d.get("yaw", 0.0))
	if d.has("name"):
		name = str(d["name"])
	net_id = int(d.get("net_id", 0))
	if ai:
		ai.state = remap_ai(int(d.get("ai_state", 9)))
		ai.target = null


## After place(): the saved body state (dead bodies lie as they fell; a hidden one waits out its time).
func restore_body(d: Dictionary) -> void:
	if bool(d.get("dead", false)):
		dead = true
		collision_layer = 0
		collision_mask = WORLD_LAYER
		sprite.play("death", false)
		sprite.frame_index = maxi(sprite.frame_count() - 1, 0)
		sprite.finished = true
	var h := float(d.get("hidden_ms", 0.0))
	if h > 0.0:
		_hidden_ms = h
		_set_present(false)


## TELEPORT_n (code 0x59D62): gone for n seconds, then back where it was.
func hide_for(seconds: float) -> void:
	_hidden_ms = seconds * 1000.0
	_set_present(false)


## KILL / TELEPORT_0: taken out of the level (no death, no loot: assumed, the original's undecoded).
func remove_from_level() -> void:
	if net_world != null and not net_mirror:
		net_world.creature_removed(self)
	dead = true
	_set_present(false)
	queue_free()


## The freeze rule (code 0x450F8 at 0x452AA-0x4534E): a creature outside the player's group isn't in the per-frame
## active list, so it gets no AI, no targeting (0x483FF), no movement and isn't drawn (0x3DE51); nothing is moved or
## flagged. Port: processing off (which also takes the body out of physics), hidden, and out of the group "actors"
## every system scans; unfreezing gives back exactly what it had (a TELEPORT_n-hidden creature stays hidden until its
## time is up).
func set_frozen(on: bool) -> void:
	if on == frozen:
		return
	frozen = on
	process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT
	if not on and _pending_floor:
		_settle_wait = 2   # an interior's creature frozen since the level load: find its floor once its zone is in
	visible = not on and _hidden_ms <= 0.0
	if on:
		remove_from_group("actors")
	else:
		add_to_group("actors")
	roster_changed.emit()


func _set_present(on: bool) -> void:
	visible = on
	collision_layer = MONSTER_LAYER if on else 0
	roster_changed.emit()


## Swung at (hit or miss): a waiting monster turns hostile (code, 0x42746).
func on_attacked(by: Node) -> void:
	if not dead and ai and not net_mirror:
		ai.on_swung(by)
	elif not dead and net_mirror and net_world != null:
		net_world.mirror_attacked(self, by)   # the host's creature wakes for a miss too


# --- a player's lasting spells (spells.gd LASTING) ---------------------------------------------------------------------
## stats["lasting"] (saved with the creature): "slow": {"taken", "left_ms"}; a damage spell's id as text: {"left" (damage
## to come), "ticks", "next_ms"}.
const LASTING_TICK_MS := 1000.0
var _lasting_by := {}   # key -> the caster's instance id, for the kill's credit (not saved)


func _lasting() -> Dictionary:
	if not (stats.get("lasting") is Dictionary):
		stats["lasting"] = {}
	return stats["lasting"]


## `total` damage, a part of it now (an ordinary blow: it reacts) and the rest one part a second for `seconds`. The same
## spell again starts its time over and never adds up.
func spell_damage_over_time(id: int, total: int, seconds: int, by: Node) -> void:
	if dead or net_mirror:
		return
	var first := maxi(total / (seconds + 1), 1)
	var rest := maxi(total - first, 0)
	if preload("res://scripts/difficulty.gd").is_player(by):
		rest = preload("res://scripts/difficulty.gd").dealt(rest)   # the first part gets it in take_damage
	take_damage(first, by)
	if dead or rest <= 0 or (by != null and is_instance_valid(by) and by.get("spawn_shield_locked") == true):
		return
	var key := str(id)
	var old: Dictionary = _lasting().get(key, {})
	_lasting()[key] = {"left": maxi(rest, int(old.get("left", 0))), "ticks": seconds, "next_ms": LASTING_TICK_MS}
	_lasting_by[key] = by.get_instance_id() if by != null else 0


## Speed less `amount` (never under the floor of 10) for `ms`; again: its time starts over, the bigger loss counts.
func spell_slow(amount: int, ms: int, by: Node) -> void:
	if dead or net_mirror or (by != null and is_instance_valid(by) and by.get("spawn_shield_locked") == true):
		return
	var at: Dictionary = stats["attributes"]
	var was := int((_lasting().get("slow", {}) as Dictionary).get("taken", 0))
	var full := int(at.get("spd", 50)) + was
	var taken := clampi(maxi(amount, was), 0, maxi(full - 10, 0))
	at["spd"] = full - taken
	_lasting()["slow"] = {"taken": taken, "left_ms": float(ms)}
	attributes_changed()
	last_by = by
	ai.on_hurt(by)


## Its own Spell Reflection, Resistance or Absorption (monster_caster.gd): the flag and a pool of `size` for `ms`. Again:
## its time starts over and the bigger pool counts. One it has by nature (creature_specials.gd) is left alone.
func ward(id: int, size: int, ms: int) -> void:
	if dead or net_mirror:
		return
	var key := "ward%d" % id
	var flag: int = Spells.WARDS[id][0]
	if int(stats.get("flags", 0)) & flag and not _lasting().has(key):
		return
	var pools := Spells._pools(stats)
	var pool: String = Spells.WARDS[id][1]
	stats["flags"] = int(stats.get("flags", 0)) | flag
	pools[pool] = maxi(int(pools[pool]), size)
	_lasting()[key] = {"ward": id, "left_ms": float(ms)}


## One update of them; true when the creature died.
func _lasting_step(ms: float) -> bool:
	if not (stats.get("lasting") is Dictionary) or (stats["lasting"] as Dictionary).is_empty():
		return false
	var all: Dictionary = stats["lasting"]
	for key: String in all.keys():
		var e: Dictionary = all[key]
		if key == "slow":
			e["left_ms"] = float(e["left_ms"]) - ms
			if float(e["left_ms"]) <= 0.0:
				all.erase(key)
				stats["attributes"]["spd"] = int(stats["attributes"].get("spd", 50)) + int(e["taken"])
				attributes_changed()
			continue
		if e.has("ward"):
			e["left_ms"] = float(e["left_ms"]) - ms
			if float(e["left_ms"]) <= 0.0:
				all.erase(key)
				stats["flags"] = int(stats["flags"]) & ~int(Spells.WARDS[int(e["ward"])][0])
				Spells._pools(stats)[Spells.WARDS[int(e["ward"])][1]] = 0
			continue
		e["next_ms"] = float(e["next_ms"]) - ms
		while float(e["next_ms"]) <= 0.0 and int(e["ticks"]) > 0:
			e["next_ms"] = float(e["next_ms"]) + LASTING_TICK_MS
			var n := ceili(float(e["left"]) / float(e["ticks"]))
			e["ticks"] = int(e["ticks"]) - 1
			e["left"] = int(e["left"]) - n
			stats["wounds"] = int(stats["wounds"]) - n
			if int(stats["wounds"]) <= 0:
				var by: Object = instance_from_id(int(_lasting_by.get(key, 0))) if int(_lasting_by.get(key, 0)) != 0 else null
				last_by = by as Node
				if last_by != null and last_by.has_signal("message"):
					last_by.message.emit(DIES % str(creature.get("name", "")))
				all.clear()
				die()
				return true
		if int(e["ticks"]) <= 0 or int(e["left"]) <= 0:
			all.erase(key)
	return false


const DIES := "%s dies..."   # code (0xE8485)


func take_damage(n: int, by: Node, critical := false) -> void:
	var blow_dir := Vector3(hit_dir.x, 0.0, hit_dir.z)   # flat: a missile's pitch never lifts or sinks the push
	hit_dir = Vector3.ZERO   # used up by this blow whatever happens, so it never steers a later one
	if dead:
		return
	var lvl_ss: Node = get_tree().get_first_node_in_group("summoner") if is_inside_tree() else null
	if lvl_ss != null and n > 0:
		lvl_ss.note_strike(by, self)   # the striker's summons take this one on
	if by != null and is_instance_valid(by) and by.get("spawn_shield_locked") == true:
		return   # no blows during a match start's setup time
	if preload("res://scripts/difficulty.gd").is_player(by):
		n = preload("res://scripts/difficulty.gd").dealt(n)   # DIFFICULTY (single player; NORMAL = the original)
	if net_world != null and n > 0 and by != null and by == net_world.level.get("player"):
		var nf: Node = net_world.level.get("net_flow")
		if nf != null:
			nf.own_blow()   # +30 for the own blow on a creature (0x430DB)
	elif net_world != null and n > 0 and by != null and by.get("bot") == true and net_world.level.get("bot_manager") != null:
		net_world.level.bot_manager.own_blow(int(by.bot_slot), -1)   # 8-bots: the bot's own +30
	elif net_world != null and n > 0 and by != null and is_instance_valid(by) and by.is_in_group("net_remote") \
			and net_world.is_host() and net_world.level.get("net_flow") != null:
		net_world.level.net_flow.server_score(int(by.slot), "hit_m")   # a client's +30, kept by the host
	if net_mirror:
		if net_world != null:
			net_world.mirror_hit(self, n, by, critical)   # a blow on a client: the host applies it (U2MAttack)
		return
	stats["wounds"] -= n
	last_by = by
	ai.on_hurt(by)
	if stats["wounds"] <= 0:
		# code (0x43345): "%s dies..." (0xE8485) with the creature's name
		if by != null and is_instance_valid(by) and by.has_signal("message"):
			by.message.emit(DIES % str(creature.get("name", "")))
		die()   # a kill gets no blood or knockback (code)
		return
	Sound.monster_sound(self, 2, true)   # code (0x437EB): hurt (slot 2) on a blow that doesn't kill
	if net_world != null:
		net_world.creature_hurt(self, n > 0 and by != null)
	if n <= 0 or by == null:
		return
	var cam := get_viewport().get_camera_3d()
	# Blood at ~60% of the creature's height; the original uses a flat 40 units, which sits at the legs of taller
	# creatures (same as the original on a Scamp)
	BloodEffect.spawn(get_parent(), global_position, cam.global_position if cam else global_position,
		BLOOD_AT * body_height(), "", sprite)
	var kb := Combat.knockback(n, critical, int(creature.get("mass", 0)))
	# code: pushed along the player's facing when the player struck (a blow, an arrow 0x4A27A or a spell: all through
	# 0x42E2F -> 0x439B8), else away from the attacker; modern: a player's blow knocks the creature hard
	# (Combat.knock_power) along hit_dir: the swing drag for melee, the flight for an arrow or a spell. Bug fix: this
	# read the shooter's last melee swing drag for every hit, so arrows knocked creatures sideways.
	if by.get("team") in [0, 1]:
		var pc: Variant = by.get("combat")
		if Settings.original_combat_feel() or pc == null or not "swing_drag" in pc:
			push(kb, -by.global_basis.z)
		else:
			push(kb, blow_dir if blow_dir.length() > 0.001 else -by.global_basis.z, Combat.knock_power(kb))
	else:
		push(kb, global_position - by.global_position)


## A knockback of `kb` units along `dir` (0x439B8): the creature is stunned 5 x kb ms and pushed while stunned.
func push(kb: int, dir: Vector3, power := 1.0) -> void:
	if kb <= 0 or dead:
		return
	if net_mirror:
		if net_world != null:
			net_world.mirror_push(self, dir)   # MonsterKnock (0x67580): the host pushes; the stagger shows here now
		sprite.play("stun", false)
		return
	_push_kb = kb
	_push_power = power
	_stun_len = 5.0 * kb
	_stun_ms = 0.0
	_wall_acc = 1.0 / MonsterAI.GAME_FPS   # the first blocked frame counts at once
	dir.y = 0.0
	_push_dir = dir.normalized() if dir.length() > 0.001 else Vector3.ZERO
	ai.cancel_swing()
	sprite.play("stun", false)


func stunned() -> bool:
	return not dead and _stun_ms < _stun_len


## While stunned only the push and the stagger pose run (code, 0x44090 / 0x43B31): each game update moves
## s = (1024 - elapsed x 1024 / length) x kb / 1024 units along the push direction, through collision.
func _stunned_step(delta: float) -> void:
	var s := (1024.0 - _stun_ms * 1024.0 / _stun_len) * _push_kb / 1024.0 * _push_power
	velocity = _push_dir * s * PUSH_RATE / 100.0
	velocity.y = 0.0
	var pushing := velocity.length() > 0.0
	# the mover runs the same collision move while stunned (0x44088 -> 0x45843): blocked = it returned null (0x45C7A)
	var blocked := pushing and not body_move(velocity * delta, delta * MonsterAI.GAME_FPS) and not refused_by_actor
	if blocked and pushing:
		_wall_acc += delta
		while _wall_acc >= 1.0 / MonsterAI.GAME_FPS and not dead:
			_wall_acc -= 1.0 / MonsterAI.GAME_FPS
			wall_hits += 1
			take_damage(WALL_DAMAGE, null)
		if dead:
			return
	_stun_ms += delta * 1000.0
	if not stunned():
		velocity = Vector3.ZERO
		sprite.play("special", true, true)


## Death: the death set plays once and the body stops blocking (code: selector 9 = d00 once). The original hides the
## creature and plays its d00 image as an effect object at its position (0x43690-0x437BE -> 0x1D8DF), 100 ms a frame,
## deleted after the last (0x3DA12 -> 0x1D5F2); the port plays it on the creature's own sprite and hides it at the end.
func die() -> void:
	dead = true
	talk_struck()
	if net_world != null and not net_mirror:
		net_world.creature_died(self)   # MonsterDeath (0x66CE1): the host's death is the one that counts
	Sound.monster_sound(self, 3, true)   # code (0x43725): the death sound (slot 3)
	if not carried.is_empty() and world_items:
		world_items.drop_sack(global_position, carried)
		carried.clear()
	collision_layer = 0
	collision_mask = WORLD_LAYER
	sprite.play("death", false)
	roster_changed.emit()


## Only actors within the level's activation radius of a player are updated (code, 0x451D8).
func _active() -> bool:
	if ai != null and ai.alerted():
		return true   # hunting the player who hurt it, wherever they are (modern)
	for t in players:
		if is_instance_valid(t) and t.is_inside_tree() and t.is_physics_processing() \
				and MonsterAI.MonsterMath.dist3d(global_position, t.global_position) <= ai.activation:
			return true
	return false


const Water := preload("res://scripts/water.gd")
const Settings := preload("res://scripts/settings.gd")
const HitBody := preload("res://scripts/hit_body.gd")


## The creature's body (cbody): the creature mover's collision move (0x45843 -> 0x45BC3 / 0x45BEE -> 0x2BB70) in place
## of the port's physics slide. The code has no solid body for a creature: a step of `motion` lands where it ends if
##  1. no other actor's feet are within 40 units of the end (0x2B502, ebx = 0x28 at 0x45BB8; the code's 3D distance)
##  2. the segment 40 units over the feet from the old spot to the new one crosses no world face (0x2BC47-0x2BC75,
##     0xD5B64 = -40.0), so any riser under 40 units is walked over and a wall refuses the step outright
##  3. a floor lies on the probe from 72 units over the end to 60 under it (0x2BC8A-0x2BD88: -40 - 32, -40 + 100; the
##     highest face on it), and it isn't more than 50 under the water (0x45C28-0x45C6D), and
##  4. the spheres of the list 0xED734 ([over the floor, radius] 34 / 7, 41 / 11, 65 / 35), placed on that floor at the
##     end, touch no world face (0x2BD88-0x2BDDF -> 0x2D3B1 -> 0x78B20; the plane test 0x79710 takes |distance|, so
##     both sides of a face count). The 41 / 11 sphere lies inside the 65 / 35 one, so two are tested. When the spheres
##     touch, the step slides (0x2BDEB-0x2C164): the step loses its part along the touched face's normal, the floor is
##     taken from the probe 30 over the old spot to 200 under the slid one (0xD5B7C, 0xD5B80; the slid height when
##     none), and the slid step lands only if it moved 5 units or more (0x2C13C) and its spheres are clear. The feet go
##     onto the floor found (0x45DB9 copies 0xED734 into the creature). Idle creatures aren't moved at all.
const BODY_SEGMENT_UP := 0.40
const BODY_FLOOR_UP := 0.72
const BODY_FLOOR_DOWN := 0.60
const BODY_ACTOR_CLEAR := 40          # units, MonsterMath.dist3d
const BODY_SLIDE_UP := 0.30
const BODY_SLIDE_DOWN := 2.00
const BODY_SLIDE_MIN := 0.05
const BODY_SPHERES := [[0.34, 0.07], [0.65, 0.35]]   # 0xED734 less the 41 / 11 sphere (inside the 65 / 35 one)

var _seg_query: PhysicsRayQueryParameters3D = null
var _sphere_queries: Array[PhysicsShapeQueryParameters3D] = []
var _floor_body: Node3D = null    # the moving object the feet were last put on
var _floor_prev := Vector3.ZERO
var body_moves := 0               # for tests: steps taken by the code's move
var body_refusals := 0            # for tests: steps refused
var refused_by_actor := false     # the last refusal was rule 1's (no collision move ran: no wall blow, 0x45BCA)


## The creature's walk (walker._walk for creatures): the heading turns as before; the step is the code's move.
func _walk(delta: float) -> void:
	var i := intents
	yaw += float(i.get("turn", 0.0)) * turn_speed * delta + float(i.get("yaw_delta", 0.0))
	rotation = Vector3(0, yaw, 0)
	intents.erase("yaw_delta")
	var mv: Vector2 = i.get("move", Vector2.ZERO)
	var dir := transform.basis * Vector3(mv.x, 0.0, -mv.y)
	dir.y = 0.0
	if dir.length() > 1.0:
		dir = dir.normalized()
	var horizontal := dir * walk_speed
	var toward: Variant = i.get("toward")
	if toward is Vector3 and mv != Vector2.ZERO:
		# code (0x45843): a step to a node goes straight at it and stops on it (monster_ai.gd _steer)
		var to: Vector3 = (toward as Vector3) - global_position
		to.y = 0.0
		var left := to.length()
		horizontal = Vector3.ZERO if left < 0.0001 else to / left * minf(walk_speed, left / maxf(delta, 0.0001))
	if forced_velocity != Vector3.ZERO:
		horizontal = forced_velocity
		forced_velocity = Vector3.ZERO
	_carry()
	velocity = horizontal
	if horizontal != Vector3.ZERO:
		body_move(horizontal * delta, delta * MonsterAI.GAME_FPS)


## Carried by the moving object the feet were put on (walker._ride's rule: its movement since the last update).
func _carry() -> void:
	if _floor_body == null:
		return
	if not is_instance_valid(_floor_body):
		_floor_body = null
		return
	var moved := _floor_body.global_position - _floor_prev
	if moved.length() > 0.00001:
		global_position += moved
	_floor_prev = _floor_body.global_position


func _on_teleported() -> void:
	_floor_body = null


## Placed (walker.spawn_at): the moving object under the feet, if any, carries the creature from the start (a waiting
## creature placed on a lift rides it without ever taking a step).
## With no floor under `pos`, the ground up to PLACE_UP over it is taken (code 0x46A50 -> 0x2BA21: the probe starts 64
## units over the spawn point): L5's creatures 571-573 have their points 0.40 m under the ground and stood in it.
const PLACE_UP := 0.64


func spawn_at(pos: Vector3) -> void:
	if _floor_under_place(pos).is_empty():
		var over := _ray(get_world_3d().direct_space_state, pos + Vector3(0, PLACE_UP, 0), pos)
		if not over.is_empty() and (over["normal"] as Vector3).y > STEEP_FLOOR_Y:
			pos = over["position"]
	super.spawn_at(pos)
	var hit := _ray(get_world_3d().direct_space_state, global_position + Vector3(0, 0.05, 0), global_position - Vector3(0, 0.10, 0))
	_floor_body = hit.get("collider") if hit.get("collider") is AnimatableBody3D else null
	if _floor_body != null:
		_floor_prev = _floor_body.global_position



## The code takes the highest face on the floor probe whatever its slope, so a creature against a tapered pillar
## stepped up its side a little each step and stayed up there. A face steeper than STEEP_FLOOR_Y (normal.y; about 50
## degrees) is no floor for a step that doesn't go down: one already up on it can still step off and down.
const STEEP_FLOOR_Y := 0.64


func _too_steep(floor_hit: Dictionary, start: Vector3) -> bool:
	if Settings.original_actor_spacing() or floor_hit.get("collider") is AnimatableBody3D:
		return false
	var n: Vector3 = floor_hit.get("normal", Vector3.UP)
	return absf(n.y) < STEEP_FLOOR_Y and (floor_hit["position"] as Vector3).y > start.y - 0.01


## The code's collision move for a step of `motion` (see above). True if the creature moved.
## `frames` is the step's length in code frames (1 at the game's 30 updates a second): the slide's 5-unit minimum is
## per code frame, so a test driving a creature at 60 updates a second halves it.
func body_move(motion: Vector3, frames := 1.0) -> bool:
	var start := global_position
	var dest := start + Vector3(motion.x, 0.0, motion.z)
	refused_by_actor = _actor_at(dest, start)
	if refused_by_actor:
		body_refusals += 1
		return false
	var space := get_world_3d().direct_space_state
	var up := Vector3(0, BODY_SEGMENT_UP, 0)
	if not _ray(space, start + up, dest + up).is_empty():
		body_refusals += 1
		return false
	var floor_hit := _ray(space, dest + Vector3(0, BODY_FLOOR_UP, 0), dest - Vector3(0, BODY_FLOOR_DOWN, 0))
	if not floor_hit.is_empty() and not Settings.original_actor_spacing() \
			and (floor_hit["position"] as Vector3).y - start.y > BODY_SEGMENT_UP and not (floor_hit.get("collider") is AnimatableBody3D):
		floor_hit = _ray(space, dest + Vector3(0, BODY_SEGMENT_UP, 0), dest - Vector3(0, BODY_FLOOR_DOWN, 0))
	if floor_hit.is_empty() or not Water.creature_step_ok((floor_hit["position"] as Vector3).y, Water.level):
		body_refusals += 1
		return false
	if _too_steep(floor_hit, start):
		body_refusals += 1
		return false
	var land := Vector3(dest.x, (floor_hit["position"] as Vector3).y, dest.z)
	var touch := _spheres_touch(space, land)
	if touch.is_empty() or _wedged(space, start):
		if _sigil_blocks(land):
			body_refusals += 1
			return false
		_land(land, floor_hit)
		return true
	# port: the contact normal, not the touched face's plane normal (+0x14 at 0x2BF9B). At an edge it points round the
	# edge, so a stride that lands just short of a low hump's top still gets over (the code's varying frame times free
	# it; the port's fixed 30 Hz stride would repeat the same refused step); in front of a pillar's corner it can slide
	# a step sideways and back.
	var n: Vector3 = touch["normal"]
	var d := dest - start
	var slid := start + d - n * n.dot(d)
	var slide_floor := _ray(space, start + Vector3(0, BODY_SLIDE_UP, 0), slid - Vector3(0, BODY_SLIDE_DOWN, 0))
	var land2 := Vector3(slid.x, (slide_floor["position"] as Vector3).y if not slide_floor.is_empty() else slid.y, slid.z)
	if float(MonsterAI.MonsterMath.dist3d(land2, start)) < BODY_SLIDE_MIN * 100.0 * minf(frames, 1.0) or not _spheres_touch(space, land2).is_empty() \
			or _sigil_blocks(land2):
		body_refusals += 1
		return false
	_land(land2, slide_floor)
	return true


## code (0x45DDF -> 0x5B4B8): a step ending within 120 units of a live sigil is refused (sigils.gd blocks_creature).
## Port: before this the step was taken and sigils.gd pushed the creature back out after it, so a creature chasing
## the player across a sigil stepped in and was pushed out on the spot for ever, never counting as blocked.
var _sigils_node: Node = null


func _sigil_blocks(p: Vector3) -> bool:
	if _sigils_node == null or not is_instance_valid(_sigils_node):
		var n := get_parent()
		while n != null and not (n.get("sigils") is Node):
			n = n.get_parent()
		_sigils_node = n.get("sigils") if n != null else null
	return _sigils_node != null and _sigils_node.blocks_creature(p)


func _land(at: Vector3, floor_hit: Dictionary) -> void:
	global_position = at
	body_moves += 1
	var c: Variant = floor_hit.get("collider")
	_floor_body = c if c is AnimatableBody3D else null
	if _floor_body != null:
		_floor_prev = _floor_body.global_position


func _ray(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	if _seg_query == null:
		_seg_query = PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, WORLD_LAYER)
	_seg_query.from = from
	_seg_query.to = to
	return space.intersect_ray(_seg_query)


## The first world contact of the body's spheres standing on `feet` ({} if none): its normal for the slide.
func _spheres_touch(space: PhysicsDirectSpaceState3D, feet: Vector3) -> Dictionary:
	if _sphere_queries.is_empty():
		for hr: Array in BODY_SPHERES:
			var sh := SphereShape3D.new()
			sh.radius = float(hr[1])
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = sh
			q.collision_mask = WORLD_LAYER
			_sphere_queries.append(q)
	for k in BODY_SPHERES.size():
		var q := _sphere_queries[k]
		q.transform = Transform3D(Basis.IDENTITY, feet + Vector3(0, float(BODY_SPHERES[k][0]), 0))
		var r := space.get_rest_info(q)
		if not r.is_empty():
			return r
	return {}


## Bug fix (cbody; the original's own): a creature whose spheres already touch a face where it stands (placed by
## the data inside a cage or between a bed's rails on play 6) can never move in GAME.EXE: every landing spot touches
## too and every slide is refused. Modern: while the spot it stands on touches, its steps skip the sphere test (the
## wall segment, floor probe and actor rule still hold, so it can't pass through anything); Original as the code.
func _wedged(space: PhysicsDirectSpaceState3D, at: Vector3) -> bool:
	return not Settings.original_wedged() and not _spheres_touch(space, at).is_empty()


## Rule 1 (0x2B502): another living actor's feet within 40 units of `p`; port rule: or a player's or bot's body (solid
## against this creature's cylinder) nearer than the two radii, at overlapping heights. Bug fix (as `_wedged`): an
## actor already that near at `start` (two creatures placed 30 units apart can never part in GAME.EXE) doesn't refuse
## a step that ends no nearer it.
func _actor_at(p: Vector3, start: Vector3) -> bool:
	var fix := not Settings.original_wedged()
	var bodies := not Settings.original_actor_spacing()
	for a: Node in get_tree().get_nodes_in_group("actors"):
		if a == self or a.get("dead") == true or not (a is CollisionObject3D) or (a as CollisionObject3D).collision_layer == 0:
			continue
		var at: Vector3 = (a as Node3D).global_position
		if absf(at.x - p.x) > 1.0 or absf(at.z - p.z) > 1.0:
			continue   # cheap reject: both rules are under a metre on either axis
		if bodies:
			# The two bodies' radii apart where their heights overlap; as `fix`, a step that ends no nearer an actor
			# already that close is allowed (so two placed together can part)
			if at.y < p.y + HitBody.height(self) and p.y < at.y + HitBody.height(a):
				var hb := Vector2(at.x - p.x, at.z - p.z).length()
				if hb < HitBody.radius(self) + HitBody.radius(a) \
						and not (fix and hb >= Vector2(at.x - start.x, at.z - start.z).length()):
					return true
		else:
			var d := MonsterAI.MonsterMath.dist3d(p, at)
			if d <= BODY_ACTOR_CLEAR:
				var d0 := MonsterAI.MonsterMath.dist3d(start, at)
				if not (fix and d0 <= BODY_ACTOR_CLEAR and d >= d0):
					return true
		var co := a as CollisionObject3D
		if co.collision_layer & MONSTER_LAYER == 0 and co.collision_mask & MONSTER_LAYER and absf(at.y - p.y) < HEIGHT:
			var r: Variant = a.get("body_radius")
			var reach := RADIUS + (float(r) if r is float else 0.0)
			var h := Vector2(at.x - p.x, at.z - p.z).length()
			if h < reach and not (fix and h >= Vector2(at.x - start.x, at.z - start.z).length()):
				return true
	return false


func sphere_radius() -> float:
	return float(BODY_SPHERES[BODY_SPHERES.size() - 1][1])


## Height of the creature's sprite standing (front walk frame), in metres.
func body_height() -> float:
	var w: Array = sprite.meta.get("anims", {}).get("walk", [])
	if w.is_empty():
		return HEIGHT
	return float(w[0]["size"][1]) * float(w[0]["scale"]) / 100.0 * SpriteBillboard.METRES_PER_PIXEL
