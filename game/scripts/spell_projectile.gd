extends Node3D
## A spell in flight, as GAME.EXE moves it (0x274BE launch, 0x28AD0 each frame, 0x2786F detonation; numbers code unless
## marked assumed). Distances are the game's approximations (monster_math.gd, 1 unit = 1 cm).
## - The SPELe sprite flies 900 units/s (1000 on play number 5) along its direction. Organic Drop also falls
##   under the game's gravity and loses 150 units/s every second.
## - It is removed, with no effect, past 3072 units from its caster, after 10 s, or under 120 units/s.
## - Walls: Any explodes (any delivery but touch detonates there), Organic bounces (v - 2(v.n)n),
##   Organic Drop bounces too and turns its fall around on a floor. A blocked move isn't made: the blast or
##   bounce happens where the projectile was (0x28CC6). The move is a swept ray, so no frame
##   rate can carry it through a wall.
## - After moving it hits the first actor within 150 units; its caster is safe while it is within 100 units
##   (and on its first leg: see _first_leg).
## - Detonation: a single target at range gets it after the pool checks (Spells.precheck); anything else
##   (an area, or a wall) covers every actor within 192 units, sparing the caster for area-around-caster.
##   A reflection turns the projectile back at the reflector (moved two steps on) instead.
## - At launch (0x27798): an actor within 65 units of the caster-projectile midpoint is hit at once; else the
##   caster calls launch_steps(): two frames' moves at once, with a sight check back to the caster between.
## - Delayed Damage never flies: it waits where it is until another actor comes within 120 units, then goes off as
##   Cause Damage around itself (0x28AF5, 0x5B702).
## - Modern; Settings.original_hit_range: the hit takes the actor's body (HitBody), not 150 units of its feet.
## - Modern; Settings.original_spell_splash: a single target at range that strikes a wall fizzles there (its burst and
##   sound, no effect); the original covers 192 units round the wall as an area.
## - Modern; Settings.original_caster_aim: a wall blast spares its caster within the blast radius (192), not 100.

const Spells := preload("res://scripts/spells.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const PC := preload("res://scripts/player_constants.gd")
const Summoning := preload("res://scripts/summoning.gd")

const Settings := preload("res://scripts/settings.gd")
const SpriteBillboard := preload("res://scripts/sprite_billboard.gd")
const HitBody := preload("res://scripts/hit_body.gd")

const SPEED := 900.0            # code (0x275B8)
const SPEED_LEVEL_5 := 100.0    # code (0x275D7): +100 on play number 5
const CASTER_SAFE := 100        # code (0x28B74)
const MAX_RANGE := 3072         # code (0x28BDB)
const LIFE_MS := 10000.0        # code (0x28BEF)
const MIN_SPEED := 120.0        # code (0x28BFB)
const DROP_SLOW := 150.0        # code (0x28B9C): units/s lost per second
const POINT_BLANK := 65         # code (0x277D7): at launch, an actor this close to the caster-projectile midpoint
const FLOOR_NORMAL_Y := 0.5     # assumed: the code compares the wall normal's height with -128 (scale not decoded)
const SCALE_WORD := 256         # BSI.BSA: the scale word of every SPEL / EXPL image (exports before "scale_word")
const FLIGHT_METRES_PER_PIXEL := 0.0049
const IMPACT_SCALE := 1.0       # tunable: the burst's size over its scale-word size (1.0 = 0.0125 m a pixel)
const WORLD_LAYER := 1
const LOS_HEIGHT := 0.30        # code (0xD5B4C): the launch sight line runs 30 units above caster and projectile
const TRAP_HEIGHT := 0.40       # code (0xD5A44, 0x284DA): a Delayed Damage trap sits 40 units above the target

signal ended(why: String, at: Vector3)

var spell: Dictionary = {}
var caster: Node = null
var dir := Vector3.FORWARD
var speed := SPEED              # units/s
var vspeed := 0.0               # units/s downwards (Organic Drop)
var age_ms := 0.0
var level_number := 1
var caster_level := 1           # the player's +0x176 (0 in single player); a creature's record +0x6C
var roll: Callable = func(lo: int, hi: int) -> int: return randi_range(lo, hi)
var trap := false
var gone := ""                  # why it ended: "exploded", "hit", "range", "expired", "slow"
var origin := Vector3.ZERO
var _step_len := 0.0
## The caster is also safe on the projectile's first leg, until it bounces. Read literally, 0x28AD0 drops the caster's
## safety past 100 units (the launch's two steps pass the caster as the one to skip, 0x27803 / 0x27835, but every later
## frame passes none, 0x133CC) and its 150-unit hit test would then catch the caster on the next frame or two of every
## cast; the game plainly didn't do that, so a part of it is not decoded yet. A bounced spell coming back can still hit
## its caster, as in the original.
var _first_leg := true
var _sprite := Sprite3D.new()
var _frames: Array = []
var _timing := 85.0
var _anim_ms := 0.0
static var _tex := {}


## Start a projectile at `from` (metres) along `direction`. spell: a castable copy (cost and caster stats set).
## by_level: the caster's level for durations (a creature's record +0x6C); -1 = the level number.
static func launch(parent: Node, by: Node, s: Dictionary, from: Vector3, direction: Vector3, level: int,
		rng: Callable, by_level := -1) -> Node:
	var n: Node3D = load("res://scripts/spell_projectile.gd").new()
	n.spell = s
	n.caster = by
	n.dir = direction.normalized() if direction.length() > 0.0001 else Vector3.FORWARD
	n.level_number = level
	n.caster_level = by_level if by_level >= 0 else level   # set before _point_blank() may detonate
	n.roll = rng
	n.speed = SPEED + (SPEED_LEVEL_5 if level == 5 else 0.0)
	n.trap = int(s.get("id", 0)) == Spells.DELAYED_DAMAGE
	parent.add_child(n)
	n.global_position = from
	n.origin = from
	if not n.trap and by != null:
		n._point_blank()
	return n


## The rest of the launch (0x27803-0x2783B), for the casters to call after launch(): the projectile moves on
## one frame (its caster excluded), then, if a wall stands between the caster and it (0x2B703: a line 30 units
## above each), goes off where it is; else it moves on a second frame.
func launch_steps(delta: float) -> void:
	if trap or gone != "" or not step(delta):
		return
	if not _sees_caster():
		if _fizzles():
			_end("exploded", true)
			return
		detonate(null, MonsterMath.dist3d(global_position, _caster_pos()) <= caster_safe())
		if bool(spell.get("reflected", false)):
			spell.erase("reflected")
			return
		_end("exploded", false)   # no burst of its own here (0x27821): only the blast's
		return
	step(delta)


## code (0x2B703): nothing of the level between a point 30 units above the caster and 30 above the projectile.
func _sees_caster() -> bool:
	if caster == null or not is_instance_valid(caster):
		return true
	var up := Vector3(0, LOS_HEIGHT, 0)
	return _sweep((caster as Node3D).global_position + up, global_position + up).is_empty()


## A Delayed Damage trap 40 units above `at` (the handler's request: a trap at the target's position).
static func place_trap(parent: Node, by: Node, s: Dictionary, at: Vector3, level: int, rng: Callable) -> Node:
	var t := s.duplicate()   # shallow: "caster" stays the caster's own record
	t["id"] = Spells.DELAYED_DAMAGE
	return launch(parent, by, t, at + Vector3(0, TRAP_HEIGHT, 0), Vector3.FORWARD, level, rng)


func _ready() -> void:
	_sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	_sprite.shaded = false
	add_child(_sprite)
	var e := _entry("SPEL%02d" % int(spell.get("element", 0)))
	_sprite.pixel_size = FLIGHT_METRES_PER_PIXEL   # (wave 2): not the scale word, the size before it
	_frames = e.get("frames", [])
	_timing = maxf(float(e.get("timing", 85)), 1.0)
	_show(0)
	add_to_group("spell_projectile")


func _process(delta: float) -> void:
	if trap:   # code (0x3DB3A): a Delayed Damage trap is drawn only for a player with Detect Spell
		_sprite.visible = Spells.viewer_flags & Spells.F_DETECT_SPELL != 0
	_anim_ms += delta * 1000.0
	if not _frames.is_empty():
		_show(int(_anim_ms / _timing) % _frames.size())


func _physics_process(delta: float) -> void:
	step(delta)


## One frame of flight. Returns false once the projectile has ended (it frees itself then).
func step(delta: float) -> bool:
	if gone != "":
		return false
	if trap:
		_trap_step()
		return gone == ""
	age_ms += delta * 1000.0
	var d := MonsterMath.dist3d(global_position, _caster_pos())
	var exclude: Node = caster if d <= CASTER_SAFE or _first_leg else null
	var impact := int(spell.get("impact", Spells.IMPACT_ANY))
	if impact == Spells.IMPACT_ORGANIC_DROP:
		speed -= DROP_SLOW * delta
	if d > MAX_RANGE:
		return _end("range", false)
	if age_ms > LIFE_MS:
		return _end("expired", false)
	if speed < MIN_SPEED:
		return _end("slow", false)
	var move := dir * speed * delta / 100.0
	if impact == Spells.IMPACT_ORGANIC_DROP:
		vspeed = minf(vspeed + PC.GRAVITY * 100.0 * delta, PC.MAX_FALL * 100.0)   # the game's fall (0x3FA97)
		move.y -= vspeed * delta / 100.0
	_step_len = move.length()
	var hit := _sweep(global_position, global_position + move)
	if not hit.is_empty():
		# code (0x28CC6): a blocked move isn't made; the blast or the bounce happens where the projectile was
		var n: Vector3 = hit["normal"]
		if impact == Spells.IMPACT_ANY:
			if int(spell.get("delivery", 0)) != Spells.TOUCH:
				if _fizzles():
					return _end("exploded", true)
				detonate(null, d <= caster_safe())
				if bool(spell.get("reflected", false)):
					spell.erase("reflected")
					return true
			return _end("exploded", true)
		if impact == Spells.IMPACT_ORGANIC_DROP and n.y > FLOOR_NORMAL_Y:
			vspeed = -vspeed
		dir = dir.bounce(n).normalized()   # v - 2(v.n)n (0x2A9BB)
		_first_leg = false
		return true
	var before := global_position
	global_position += move
	var target := _actor_within(Spells.HIT_RANGE, exclude, before)
	if target != null:
		detonate(target)
		if bool(spell.get("reflected", false)):
			spell.erase("reflected")
			return true
		return _end("hit", true)
	return true


## The spell takes effect (0x2786F): on `target` for a single target at range, else on every actor within 192
## units. from_wall_at_caster: the bug fix (complaints list) -- a blast set off by clipping a wall or
## the ground while still within 100 units of its caster spares the caster (the original hurts it).
func detonate(target: Node, from_wall_at_caster := false) -> void:
	Sound.spell_impact(int(spell.get("element", 0)), self)   # code (0x2786F): 0x199 + {0,1,3,2,4}[element]
	var s := spell
	s["duration_ms"] = Spells.duration_ms(s, caster_level)   # recomputed at impact (0x278B1)
	s["magnitude_value"] = Spells.magnitude(s, level_number, roll)
	var nw: Node = get_tree().get_first_node_in_group("net_world") if is_inside_tree() else null
	if int(s.get("delivery", 0)) == Spells.AT_RANGE and target != null:
		if _ethereal(target):
			return
		if nw != null and not nw.is_authority(target):
			if bool(s.get("net_reflected", false)):
				nw.route_direct(s, target, caster)   # this machine's reflection lands on another's target
			return   # the pools, the reflection and the effect are the target's authority's
		match Spells.precheck(target.stats, s, roll):
			Spells.APPLY:
				affect(s, target, caster, level_number, roll, dir)
			Spells.REFLECTED:
				_reflect(target)
		return
	var spare: Node = caster if int(s.get("delivery", 0)) == Spells.AREA_AROUND or from_wall_at_caster else null
	var any := false
	for a: Node in _actors():
		if a == spare or MonsterMath.dist3d(a.global_position, global_position) > Spells.AREA_RADIUS:
			continue
		if nw != null and not nw.is_authority(a):
			if bool(s.get("net_reflected", false)):
				nw.route_direct(s, a, caster)
			continue   # decided on the target's authority
		if _ethereal(a):
			# Bug fix (complaints-list rule): the original runs the pool checks first (0x27962) and skips an ethereal
			# player only after them (0x27976), so a blast it is immune to could still drain or fill its pools, or be
			# reflected by it. The port skips it before the pools.
			continue
		var r := Spells.precheck(a.stats, s, roll)
		if r == Spells.APPLY:
			var out_dir: Vector3 = a.global_position - global_position
			out_dir.y = 0.0
			affect(s, a, caster, level_number, roll, out_dir if out_dir.length() > 0.05 else dir)   # out from the blast
			any = true
		if r == Spells.REFLECTED:
			_reflect(a)
			break
	if any:
		Impact.spawn(get_parent(), global_position, int(s.get("element", 0)))


static func caster_safe() -> int:
	return CASTER_SAFE if Settings.original_caster_aim() else Spells.AREA_RADIUS


## Modern: a single target at range that strikes the level fizzles: the impact sound, no effect.
func _fizzles() -> bool:
	if Settings.original_spell_splash() or int(spell.get("delivery", 0)) != Spells.AT_RANGE:
		return false
	Sound.spell_impact(int(spell.get("element", 0)), self)
	return true


## Apply a prepared spell (duration and magnitude computed) to an actor node and carry out what the handler asks of the world. Damage goes
## through the actor's take_damage (blood, AI reactions, death) after the element save.
## `knock_dir`: the way a creature it hurts is knocked in modern (the missile's flight, or out from a blast); zero:
## the caster's facing (a touch spell; the original's rule for every spell).
static func affect(s: Dictionary, target: Node, by: Node, level: int, rng: Callable, knock_dir := Vector3.ZERO) -> Dictionary:
	# In a network game only the target's authority applies a spell (the host for creatures, the maintainer for
	# players); every other machine's copy of the missile just goes off
	if target.is_inside_tree():
		var nw: Node = target.get_tree().get_first_node_in_group("net_world")
		if nw != null and not nw.is_authority(target):
			return {}
	var source: Node = by if by != null and is_instance_valid(by) else null
	var hurt := func(t: Dictionary, amount: int, element: int) -> int:
		var dmg := amount * Spells.save_percent(element, t, int(rng.call(1, 100))) / 100
		if dmg > 0:
			preload("res://scripts/bot_stats.gd").source = preload("res://scripts/bot_stats.gd").spell_source(s)   # 8-bots
			if "hit_dir" in target:
				target.hit_dir = knock_dir   # not the caster's last melee swing drag (bug fix)
			target.take_damage(dmg, source)
		return maxi(dmg, 0)
	var ctx := {"now": int(target.get("game_ms")) if target.get("game_ms") != null else 0, "roll": rng,
		"player": _player_stats(target, source), "hurt": hurt, "by_id": source.get_instance_id() if source != null else 0}
	if target.get("pvp_shield") == true:
		ctx["shield_cap"] = int(target.get("PVP_SHIELD_CAP"))   # PvP Shield stacks to 2x its magnitude
	if target.is_inside_tree():   # no Ethereal while carrying a flag
		var flags: Node = target.get_tree().get_first_node_in_group("net_flags")
		ctx["carrying_flag"] = flags != null and flags.carries(target)
	if target.is_inside_tree():   # PvP keeps Vampiric Drain on Wounds (Spells.drain_attribute)
		var nfl: Node = target.get_tree().get_first_node_in_group("net_flow")
		ctx["pvp"] = nfl != null and bool(nfl.call("competitive"))
	# a player's lasting spells on a creature (spells.gd LASTING), worked out by the creature's authority
	ctx["lasting"] = target.has_method("spell_slow") and source != null and Spells.is_player(source.get("stats")) and not Spells.original_effects()
	var r := Spells.apply(s, target.stats, ctx)
	if r.has("message") and target.has_signal("message"):
		target.message.emit(str(r["message"]))   # the player's message line (0x1D211)
	if int(r.get("drained", 0)) > 0:
		_drained(r, target, source)
	match str(r.get("request", "")):
		"confuse_monster":
			if target.get("ai") != null and target.ai.has_method("confuse"):
				target.ai.confuse(int(s.get("duration_ms", 0)))
		"lasting_damage":
			if int(r["damage"]) > 0:
				if "hit_dir" in target:
					target.hit_dir = knock_dir
				target.spell_damage_over_time(int(r["id"]), int(r["damage"]), int(Spells.LASTING[int(r["id"])][0]), source)
		"lasting_slow":
			target.spell_slow(int(r["amount"]), int(r["duration_ms"]), source)
		"trap":
			place_trap(target.get_parent(), source, r["spell"], target.global_position, level, rng)
		"dispel_menu", "teleport_dialog", "dispel_sigil":
			if target.has_method("spell_request"):   # the player's (a creature has none of these)
				target.spell_request(r)
		"summon":
			# Monster Summoning (caster delivery): the level brings the creature (level_viewer.gd summon)
			var lv: Node = target.get_tree().get_first_node_in_group("summoner")
			var said := Summoning.NONE_MSG
			if lv != null:
				said = lv.summon(target, int(r.get("duration_ms", 0)), rng)
			if said != "" and target.has_signal("message"):
				target.message.emit(said)
	return r


## Vampiric Drain took attribute points (Spells._drain_attribute). The creature knows it was attacked (as a blow tells
## it), a drained Speed slows it, and the caster's message line says what was taken (the game's own attribute names,
## creation.json attr_names).
const DRAIN_MSG := "You drain %d %s."


static func _drained(r: Dictionary, target: Node, source: Node) -> void:
	if target.has_method("attributes_changed"):
		target.attributes_changed()
	var ai: Variant = target.get("ai")
	if source != null and ai != null and (ai as Object).has_method("on_hurt") and target.get("dead") != true:
		(ai as Object).call("on_hurt", source)
	if source != null and source.has_signal("message") and Spells.is_player(source.get("stats")):
		var maker: GDScript = load("res://scripts/character_maker.gd")
		var tables: Dictionary = maker.call("tables")
		var names: Array = tables.get("strings", {}).get("attr_names", {}).get("texts", [])
		var i: int = Spells.Character.ATTRIBUTES.find(str(r["drain"]))
		var nm: String = str(names[i]) if i >= 0 and i < names.size() else str(r["drain"])
		source.emit_signal("message", DRAIN_MSG % [int(r["drained"]), nm])


## Delayed Damage: another actor within 120 units sets it off as Cause Damage around itself.
func _trap_step() -> void:
	for a: Node in _actors():
		if a == caster or MonsterMath.dist3d(a.global_position, global_position) > Spells.TRAP_TRIGGER_RANGE:
			continue
		spell["id"] = Spells.CAUSE_DAMAGE
		spell["delivery"] = Spells.AREA_AROUND
		detonate(null)
		_end("exploded", true)
		return


## code (0x27798): at launch, an actor beside the caster (within 65 units of the caster-projectile midpoint)
## is hit at once.
func _point_blank() -> void:
	var mid: Vector3 = ((caster as Node3D).global_position + global_position) * 0.5
	for a: Node in _actors():
		if a != caster and MonsterMath.dist3d(a.global_position, mid) <= POINT_BLANK:
			detonate(a)
			if bool(spell.get("reflected", false)):
				spell.erase("reflected")
				return
			_end("hit", false)
			return


func _reflect(by: Node) -> void:
	if is_inside_tree() and get_tree().get_first_node_in_group("net_world") != null:
		spell["net_reflected"] = true   # the reflecting authority's copy now decides where it lands
	caster = by
	_first_leg = true   # now leaving the reflector
	dir = -dir
	global_position += dir * _step_len * 2.0   # code (0x28E6E): moved on twice


func _end(why: String, burst: bool) -> bool:
	gone = why
	ended.emit(why, global_position)
	if burst:
		Impact.spawn(get_parent(), global_position, int(spell.get("element", 0)))
	set_physics_process(false)
	set_process(false)
	visible = false
	queue_free()
	return false


func _caster_pos() -> Vector3:
	return caster.global_position if caster != null and is_instance_valid(caster) else origin


## The first actor within range (the game walks its actor list, the player first), skipping the excluded one, the dead
## and an ethereal player.
func _actor_within(units: int, exclude: Node, from := Vector3.INF) -> Node:
	var bodies := not Settings.original_hit_range()
	if from == Vector3.INF:
		from = global_position
	for a: Node in _actors():
		if a == exclude or _ethereal(a):
			continue
		var hit: bool = HitBody.segment_touches(a, from, global_position, HitBody.SPELL_RADIUS) if bodies \
				else MonsterMath.dist3d(a.global_position, global_position) <= units
		if hit:
			return a
	return null


func _actors() -> Array:
	var out := []
	for a: Node in get_tree().get_nodes_in_group("actors"):
		if a.get("dead") == true or not (a.get("stats") is Dictionary) or (a.stats as Dictionary).is_empty():
			continue
		if a is Node3D and not (a as Node3D).visible:
			continue   # hidden (TELEPORT_n)
		out.append(a)
	return out


static func _ethereal(a: Node) -> bool:
	return Spells.is_player(a.stats) and int(a.stats.get("flags", 0)) & Spells.F_ETHEREAL != 0


static func _player_stats(target: Node, by: Node) -> Dictionary:
	for n: Node in [by, target]:
		if n != null and n.get("stats") is Dictionary and Spells.is_player(n.stats):
			return n.stats
	for a: Node in target.get_tree().get_nodes_in_group("actors"):
		if a.get("stats") is Dictionary and Spells.is_player(a.stats):
			return a.stats
	return {}


## The level's walls and floors between two points; world items lying about don't stop a spell (assumed).
func _sweep(from: Vector3, to: Vector3) -> Dictionary:
	return sweep_in(get_world_3d().direct_space_state, from, to)


## _sweep in a given space (monster_caster.gd clear_shot tests a flight line before casting).
static func sweep_in(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var skip: Array[RID] = []
	for i in 4:
		var q := PhysicsRayQueryParameters3D.create(from, to, WORLD_LAYER, skip)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return {}
		var o: Object = hit["collider"]
		if o != null and o.has_meta("world_items"):
			skip.append(hit["rid"])
			continue
		return hit
	return {}


func _show(f: int) -> void:
	if _frames.is_empty():
		return
	_sprite.texture = _texture(_frames[f])


static func _texture(file: String) -> Texture2D:
	var path := Data.build_dir.path_join("spells").path_join(file)
	if not _tex.has(path):
		_tex[path] = Data.load_png(path)
	return _tex[path]


static func _entry(nm: String) -> Dictionary:
	return load("res://scripts/spell_caster.gd").sprite_entry(nm)


## A spell image's world size per pixel from its scale word (as the creatures: SpriteBillboard).
static func pixel_size_of(entry: Dictionary) -> float:
	return SpriteBillboard.METRES_PER_PIXEL * float(entry.get("scale_word", SCALE_WORD)) / 100.0


## The impact sprite EXPLe: plays once where the spell went off, then goes.
class Impact extends Sprite3D:
	var frames: Array = []
	var timing := 114.0
	var ms := 0.0

	static func spawn(parent: Node, at: Vector3, element: int) -> Node:
		if parent == null:
			return null
		var b := Impact.new()
		var e: Dictionary = load("res://scripts/spell_caster.gd").sprite_entry("EXPL%02d" % element)
		b.frames = e.get("frames", [])
		b.timing = maxf(float(e.get("timing", 114)), 1.0)
		b.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		b.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		b.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
		b.shaded = false
		var sp: Script = load("res://scripts/spell_projectile.gd")
		b.pixel_size = sp.pixel_size_of(e) * float(sp.IMPACT_SCALE)   # its scale word, larger
		b.add_to_group("spell_impact")
		b.add_to_group("effect")
		parent.add_child(b)
		b.global_position = at
		b._frame(0)
		return b

	func _process(delta: float) -> void:
		ms += delta * 1000.0
		var f := int(ms / timing)
		if f >= maxi(frames.size(), 1):
			queue_free()
			return
		_frame(f)

	func _frame(f: int) -> void:
		if f < frames.size():
			texture = load("res://scripts/spell_projectile.gd")._texture(frames[f])
