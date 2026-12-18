extends RefCounted
## Bows and the crossbow as GAME.EXE fires them (0x49A92). Owned by player_combat.gd. Only weapon types 8-10 fire
## (0x4A878); the Javelin and the Sling swing as melee weapons. Fire (0x49C25): the right button newly pressed (one
## shot per click: player_input.gd gives one click intent per press), the bow up (angle A = 0), not ethereal, outside
## the ready delay. Then sound 414, Missile trained by 1 (0x1E4FB(19, 1)), the bow worn by 1 (0x51230), the arrow
## launched (0x4A4E1), A = 0x7FF. The bow's swing (0x49DD0): A falls by dt x 512 / (1000 - 10 (Spd - 50)) per frame
## down to 0x538, where the arrow is nocked again, then rises by dt x 512 / 1000 (not by Spd) to 0x800, which is 0 =
## ready. Near a wall (within 90 units ahead, [0x16C028]) the bow drops to 0x538 and stays there until the wall is
## gone. Port: A moves continuously (the original truncates each frame's step, which makes the reload depend on the
## frame rate; engine fix) and the divisor is kept at 1 or more (Spd 150 would divide by zero; engine fix).

const ArrowProjectile := preload("res://scripts/arrow_projectile.gd")
const Items := preload("res://scripts/items.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const Spells := preload("res://scripts/spells.gd")
const Character := preload("res://scripts/character.gd")
const Settings := preload("res://scripts/settings.gd")

const BOWS := [8, 9, 10]
const FIRED := 0x7FF            # code: A after a shot
const NOCK := 0x538             # code: the lowest point, where the arrow is nocked again
const UP := 0x800               # code: raised = 0
const RATE := 512.0             # code: angle units per second (at Spd 50 when lowering)
const WALL_REACH := 0.9         # code (0x2CC86): a wall within 90 units
const MELEE_WALL_REACH := 0.4   # Modern: the melee weapon draws back only from a wall this close
## (weapon_view.gd draws the blade within it); the original's 90 units under ORIGINAL COMBAT FEEL.
const BOW_WALL_REACH := 0.5     # (waves 1-2: "pushed away too far"), modern: the bow dips only for a wall this
const WALL_DIP := UP - 160.0    # close, and only this far (160/2048 of a turn, a short smooth dip at WALL_RETURN's
## pace), not to the reload's 0x538; ORIGINAL COMBAT FEEL keeps 90 units and 0x538.
const SHOT_SOUND := 414         # code (0x49C60)
const MISSILE := 19             # skill id
const LAUNCH_UP := 0.6          # code (0xEF828): the nocked arrow sits 60 units above the player's position
const LAUNCH_RIGHT := 0.1       # 10 right and 10 back, turned by the heading only
const LAUNCH_BACK := 0.1

var combat: RefCounted
var angle := 0.0                # A, in 2048ths of a turn ([0xEF820])
var lowering := 0               # -1 lowering, +1 raising, 0 still ([0x3F81D4])
var arrow_gone := false         # [0x3F81C8]
var near_wall := false
var last_arrow: Node = null     # for tests
var fired := 0                  # arrows loosed (tests, the bot harness)
var _fired := false
var _wall_dip := false          # the bow went down for a wall, not for a shot
const WALL_RETURN := 4.0        # the bow comes back 4x as fast after a wall
var rng := RandomNumberGenerator.new()


func _init(c: RefCounted) -> void:
	combat = c
	rng.randomize()


static func is_bow(type: int) -> bool:
	return type in BOWS


func ready_to_fire() -> bool:
	return angle == 0.0 and lowering == 0 and not arrow_gone


## Arrows worn in the arrows slot (no nocked arrow is drawn without any).
func has_arrows() -> bool:
	var inv: RefCounted = combat.p.get("inventory")
	return inv != null and inv.worn.has(Items.ARROWS) and int((inv.worn[Items.ARROWS] as Dictionary).get("qty", 0)) > 0


## A right click with a bow. True when an arrow left.
func try_fire() -> bool:
	var p: Node = combat.p
	if not is_bow(combat.weapon_type) or combat.ready_delay_ms > 0.0 or not ready_to_fire():
		return false
	if int(p.stats.get("flags", 0)) & Spells.F_ETHEREAL:
		return false
	var inv: RefCounted = p.get("inventory")
	if inv == null or not inv.worn.has(Items.ARROWS) or inv.weapon == null:
		return false   # can't happen in the original: closing the inventory swaps an arrowless bow out
	var bow: Dictionary = inv.weapon
	Sound.play(SHOT_SOUND, p)
	Character.train(p.stats, MISSILE)   # code (0x49C6F)
	var stack: Dictionary = inv.worn[Items.ARROWS]
	var shot := stack.duplicate(true)   # code (0x4A6E6): the projectile carries a copy of the stack, quantity 1
	shot["qty"] = 1
	shot["uid"] = Items.uid()
	stack["qty"] = int(stack["qty"]) - 1
	var a := p.stats.get("attributes", {}) as Dictionary
	# bug fix: the arrow keeps the damage of the bow that fired it (the original reads the weapon at impact)
	var info := {"type": int(bow["type"]), "bow_material": int(bow["material"]) + 1, "str": int(a.get("str", 50)),
		"dmg_bonus": int(p.stats.get("damage_bonus", 0)), "level_number": int(p.caster.level_number) if p.get("caster") else 1,
		"rng": rng, "gravity": ArrowProjectile.arc_gravity(Character.skill(p.stats, MISSILE)), "pvp": p.get("pvp_bows") == true}
	var from := launch_point(p)
	var dir: Vector3 = -(p.cam as Node3D).global_basis.z if p.get("cam") else -p.global_basis.z
	var it: Variant = p.get("intents")
	var aimed := ArrowProjectile.cursor_dir(p, from, (it as Dictionary).get("aim_at") if it is Dictionary else null)
	if aimed != Vector3.ZERO:
		dir = aimed   # the "+" cursor aims the shot (arrow_projectile.gd)
	else:
		dir = ArrowProjectile.aim_dir(p, from, dir)   # modern: at what the crosshair is on (wave 2)
	last_arrow = ArrowProjectile.launch(p.get_parent(), p, from, dir, shot, info)
	fired += 1
	if p.has_method("break_invisibility"):
		p.break_invisibility()
	var nw: Node = p.get_tree().get_first_node_in_group("net_world") if p.is_inside_tree() else null
	if nw != null:
		nw.fire_arrow(from, dir, shot, p, float(info["gravity"]), bool(info["pvp"]))   # FireArrow (0x67C59), drawn on every machine
	angle = FIRED
	lowering = -1
	arrow_gone = true
	_fired = true
	_wall_dip = false
	var worn_out: String = inv.wear(bow, 1)
	if worn_out != "":
		p.message.emit(worn_out)
		p.sync_weapon()
	if int(stack["qty"]) <= 0:
		_out_of_arrows(p, inv, stack)
	return true


## Modern: no higher than LAUNCH_UNDER_EYE under the eye; the original under ORIGINAL COMBAT FEEL.
const LAUNCH_UNDER_EYE := 0.1


static func launch_point(p: Node) -> Vector3:
	var b := Basis(Vector3.UP, float(p.get("yaw")) if p.get("yaw") != null else 0.0)
	var up := LAUNCH_UP
	var cam: Variant = p.get("cam")
	if cam is Node3D and not Settings.original_combat_feel():
		up = minf(up, (cam as Node3D).position.y - LAUNCH_UNDER_EYE)
	return p.global_position + Vector3(0, up, 0) + b * Vector3(LAUNCH_RIGHT, 0, LAUNCH_BACK)


## The stack ran out (0x4A76A-0x4A797): it goes, "You have no more arrows ready.", the bow becomes the alternate and
## the old alternate is readied (bare hands with none). Bug fix: an alternate that is also a bow leaves bare hands (the
## original keeps a bow type with nothing drawn). AUTO ARROWS (not original): the player's next stack (next_arrows) is
## worn at once and the bow stays up; computer players keep their own way (bot_body.gd equip_best). In a network game
## the shot carries its stack, so nothing else needs sending.
func _out_of_arrows(p: Node, inv: RefCounted, stack: Dictionary) -> void:
	inv.remove(stack)
	if Settings.auto_arrows() and p.get("bot") != true:
		var next: Variant = next_arrows(inv, stack)
		if next != null and inv.equip(next) == "":
			p.message.emit("Now using %s." % MagicItems.display_name(next))
			return
	p.message.emit(MagicItems.message("no_more_arrows"))
	swap_out_bow(p, inv)


## A bow readied with no arrows worn (the switch key, a hot key, the inventory closing) wears the carried arrows (the
## next_arrows order) and stays up. True when arrows are worn now. Off, or a computer player (bot_body.gd equip_best):
## nothing, and the callers keep the original's (the message, the bow swapped out).
static func auto_wear(p: Node, inv: RefCounted) -> bool:
	if inv == null or inv.worn.has(Items.ARROWS):
		return inv != null
	if not Settings.auto_arrows() or p.get("bot") == true:
		return false
	var next: Variant = next_arrows(inv, {})
	if next == null or inv.equip(next) != "":
		return false
	if p.has_signal("message"):
		p.message.emit("Now using %s." % MagicItems.display_name(next))
	return true


## AUTO ARROWS: the stack to wear when `used` runs out, or null. Another stack of the same kind (material, magic)
## first, then plain before magic, the lowest material first (the rare ones are kept for last), then the pack order.
static func next_arrows(inv: RefCounted, used: Dictionary) -> Variant:
	var best: Variant = null
	var best_key := 0
	for i in inv.items.size():
		var it: Dictionary = inv.items[i]
		if is_same(it, used) or int(it.get("type", -1)) != Items.ARROWS or int(it.get("qty", 0)) <= 0:
			continue
		var same: bool = int(it.get("material", 0)) == int(used.get("material", 0)) \
				and str(it.get("magic", "")) == str(used.get("magic", ""))
		var key: int = (((0 if same else 2) + (1 if MagicItems.is_magic(it) else 0)) * 100 + int(it.get("material", 0))) * 100000 + i
		if best == null or key < best_key:
			best = it
			best_key = key
	return best


## The bow goes to the alternate slot and the old alternate comes up (0x48BE6 / 0x48C9F; 0x4E7AD on closing the
## inventory with no arrows).
static func swap_out_bow(p: Node, inv: RefCounted) -> void:
	var bow: Variant = inv.weapon
	var alt: Variant = inv.alternate
	if alt != null and is_bow(int(alt["type"])):
		alt = null   # bug fix: never a bow type with nothing drawn
	var c: Variant = p.get("combat")
	if alt == null or c == null:   # to bare hands: instant (type 15)
		inv.alternate = bow
		inv.weapon = alt
		if p.has_method("sync_weapon"):
			p.sync_weapon()
		return
	# code (0x48BE6 -> 0x48C9F): the old alternate comes up through state 3 "lower", the swap, state 2 "raise"
	# (PVP BOWS: the bow's quicker switch, player.gd bow_switch_k)
	c.begin_lower(func() -> void:
		inv.alternate = bow
		inv.weapon = alt
		c.weapon_type = int(alt["type"])
		if not p.stats.is_empty():
			p.stats["weapon_type"] = c.weapon_type, float(p.bow_switch_k()) if p.has_method("bow_switch_k") else 1.0)


## While the cast hand is up (a spell ready or the cast playing) the bow is down with the arrow nocked, and afterwards
## it comes back up (the raise from 0x538), so no arrow leaves the moment a cast ends. The original skips the weapon
## routine while a spell is ready (0x48A8F) and leaves the bow where it was.
func hold_for_cast() -> void:
	angle = NOCK
	arrow_gone = false
	lowering = 1
	_fired = false
	_wall_dip = false


func update(delta: float) -> void:
	var p: Node = combat.p
	var dt := delta * 1000.0
	var modern := not Settings.original_combat_feel()
	near_wall = _wall_ahead(p, BOW_WALL_REACH if modern else WALL_REACH)
	if lowering < 0 and _wall_dip and modern:
		if angle == 0.0:
			angle = UP
		angle -= dt * RATE / 1000.0 * WALL_RETURN
		if angle <= WALL_DIP:
			angle = WALL_DIP
			lowering = 0
		return
	if lowering < 0:
		var spd := int((p.stats.get("attributes", {}) as Dictionary).get("spd", 50))
		var div := maxf(1000.0 - 10.0 * (spd - 50), 1.0)
		if angle == 0.0:
			angle = NOCK - 1.0   # code: from 0 the first step goes below 0x538 at once
		else:
			angle -= dt * RATE / div
		if angle < NOCK:
			angle = NOCK
			arrow_gone = false
			lowering = 1 if _fired else 0
			_fired = false
	elif lowering > 0:
		if near_wall:
			return
		var k := WALL_RETURN if _wall_dip and modern else 1.0
		angle += dt * RATE / 1000.0 * k
		if angle >= UP:
			angle = 0.0
			lowering = 0
			_wall_dip = false
	elif near_wall and angle == 0.0:
		lowering = -1
		_wall_dip = true
	elif not near_wall and (angle == NOCK or (_wall_dip and angle == WALL_DIP)):
		lowering = 1


## The aim test (0x4A90E): some actor (not the player) within 100/2048 of the heading and of the pitch, from the
## bow to the actor 40 units up, within 40 units of the line in both planes, and in line of sight. Drives LINE00.
func aim_target() -> Node:
	var p: Node = combat.p
	if not is_bow(combat.weapon_type) or combat.ready_delay_ms > 0.0 or not (p is Node3D) or not (p as Node3D).is_inside_tree():
		return null
	var from := launch_point(p)
	var yaw := float(p.get("yaw")) if p.get("yaw") != null else 0.0
	var pitch := float(p.get("pitch")) if p.get("pitch") != null else 0.0
	var space := (p as Node3D).get_world_3d().direct_space_state
	for a: Node in (p as Node3D).get_tree().get_nodes_in_group("actors"):
		if a == p or a.get("dead") == true or not (a is Node3D) or not (a as Node3D).visible or _out_of_sight(a, p):
			continue
		var to: Vector3 = (a as Node3D).global_position + Vector3(0, AIM_UP, 0) - from
		var flat := Vector2(to.x, to.z).length()
		if flat < 0.01:
			continue
		var dyaw := wrapf(atan2(-to.x, -to.z) - yaw, -PI, PI)
		var dpitch := wrapf(atan2(to.y, flat) - pitch, -PI, PI)
		if absf(dyaw) > AIM_ARC or absf(dpitch) > AIM_ARC:
			continue
		if absf(sin(dyaw)) * flat > AIM_OFF or absf(sin(dpitch)) * to.length() > AIM_OFF:
			continue   # code (0x4AB19): within 40 units of the line in both planes
		var q := PhysicsRayQueryParameters3D.create(from, from + to, 1)
		if space.intersect_ray(q).is_empty():
			return a
	return null


## Invisible or cloaked, to a player without Detect Invisibility: the symbol doesn't give it away. The original's test
## (0x4A90E) has no such check; its spell rules keep that.
static func _out_of_sight(a: Node, p: Node) -> bool:
	if Spells.original_effects() or int(p.stats.get("flags", 0)) & Spells.F_DETECT_INVISIBILITY:
		return false
	var st: Variant = a.get("stats")
	return st is Dictionary and (int(st.get("flags", 0)) & Spells.F_INVISIBILITY != 0 or int(st.get("cloak", 0)) != 0)


const AIM_ARC := 100.0 * TAU / 2048.0   # code (0x4A90E): 100/2048 of a turn
const AIM_OFF := 0.4                    # code (0x4AB19): 40 units
const AIM_UP := 0.4                     # code: to the actor's y - 40 (40 units up)


func _wall_ahead(p: Node, reach := WALL_REACH) -> bool:
	if not (p is Node3D) or not (p as Node3D).is_inside_tree():
		return false
	var b := Basis(Vector3.UP, float(p.get("yaw")) if p.get("yaw") != null else 0.0)
	var from: Vector3 = (p as Node3D).global_position + Vector3(0, LAUNCH_UP, 0)
	var q := PhysicsRayQueryParameters3D.create(from, from + b * Vector3(0, 0, -reach), 1)
	return not (p as Node3D).get_world_3d().direct_space_state.intersect_ray(q).is_empty()


## The melee weapon's wall test (0x48B06 / 0x2CC86, 90 units); modern, MELEE_WALL_REACH.
func melee_wall_ahead(p: Node) -> bool:
	return _wall_ahead(p, WALL_REACH if Settings.original_combat_feel() else MELEE_WALL_REACH)
