extends "res://scripts/walker.gd"
## First-person player body (walking from walker.gd). Extra intents:
##   look: float (-1..1, + = up), pitch_delta: float (radians, one-shot), use: bool,
##   swing: Vector2 (one-shot: a right-mouse drag past the threshold, or ZERO for a click),
##   switch_weapon: bool (one-shot; the game's A key), hot_key: int (one-shot; 0-7 = F1-F8, spell_caster.gd),
##   lantern: bool (one-shot; L flips the lantern)
##   sneak: bool (one-shot; SNEAK MODE flips sneak mode)
## The camera sits at EYE_HEIGHT.

var pitch := 0.0
var cam := Camera3D.new()
var inventory: RefCounted = null:   # inventory.gd (carried and worn items)
	set(v):
		inventory = v
		if v != null:   # a carried inventory is re-bound to this player (worn spells, can_use)
			v.owner_stats = stats
			v.on_equip = _on_equip
			v.on_warn = func(t: String) -> void: message.emit(t)   # WEAR WARNING
			for it: Dictionary in v.unwear_forbidden():   # what the class can't use goes to the pack
				message.emit(UNWEAR_MSG % preload("res://scripts/magic_items.gd").display_name(it))
				if combat:
					sync_weapon()
const UNWEAR_MSG := "You are not allowed to use the %s. It is back in your pack."
var inventory_screen: CanvasLayer = null   # set by the level viewer for a local player
var conversation: CanvasLayer = null       # the level's conversation screen (set by the level viewer)
var book_screen: CanvasLayer = null        # reads books and scrolls from the inventory
var spellbook_bar: CanvasLayer = null      # spellbook_bar.gd (F12 / B; set by the level viewer)
var stub_page: CanvasLayer = null          # stub_page.gd: the character sheet placeholder
var automap_screen: CanvasLayer = null     # automap_screen.gd, made by the level on first use
var character_sheet: Node = null           # character_sheet.gd, made by the level on first use
var options_bar: CanvasLayer = null        # options_bar.gd: up without pausing; the keys go to it
var spell_dialogs: CanvasLayer = null      # spell_dialogs.gd: Dispel Magic and Teleport (set by the level viewer)
var sigils: Node = null                    # the level's sigils.gd, for Dispel Sigil (set by the level viewer)
var vehicles: Node = null                  # the level's vehicles.gd (set by the level viewer)
var riding_id := -1                        # the ridden vehicle's object id (code 0x16C064 boats / 0x16C214 the balloon)
var floor_body: Object = null              # what the feet stood on last step (the balloon's "standing on it", 0x21A53)
var talk_cooldown_ms := 0.0                # code +0x2DA: 3000 ms after a conversation closes
var level_scripts: Node = null             # level_scripts.gd (per-level rules)
var _floor_node := ""
var controls_locked := false               # a riddle is being answered (code: player control skipped)
var chat_bar: CanvasLayer = null           # the network chat bar; its keys are the editor's while open
var stats: Dictionary = {}:   # character.gd record (wounds, attributes, skills)
	set(v):
		stats = v
		if not v.is_empty():
			preload("res://scripts/items.gd").player_sex = str(v.get("sex", "M"))   # items made from now on (0x52CB4)
			inventory = Inventory.new(int(v["attributes"]["str"]))
			_starting_gear(v.get("inventory", []))
		if not v.is_empty():
			var w := int(v.get("weapon_type", -1))
			weapon_cycle = [-1] if w < 0 else [-1, w]
			if combat:
				combat.ready_weapon(-1)
			if caster:
				caster.set_known(v.get("spells", []))
## The lantern (code: player +0x227 flag 0x04; control 0x19, default L, flips it at 0x4119C with no message or sound;
## game start sets it at 0x3741B). Kept in the carried record so the same player keeps it across levels.
var lantern: bool:
	get:
		return bool(stats.get("lantern", Settings.lantern_lit_at_start(Net.active(), Net.settings)))   # unlit at the start of PvP games
	set(v):
		stats["lantern"] = v
## Sneak mode (code: player +0x226 bit 0x40). The SNEAK MODE action flips it (0x4109E, a xor: a toggle, as the code has
## it). Kept in the carried record, so it goes on to the next level and into a save. While it is on: the movement
## speeds are halved (0x3F59D, 0x3F792, 0x3F8B5, 0x3F9B7, 0x41CBF: sar 1), steps make no sound (0x417A4), Stealth
## trains at the 5 s tick after moving (0x40CBA), and the HUD shows SNEK00 (0x12E47).
var sneak: bool:
	get:
		return bool(stats.get("sneak", false))
	set(v):
		stats["sneak"] = v
## code [0x16FFD2] (0x40D87, at the toggle and at each 5 s tick): meant as "sneak on, and not moved in the window or
## rand(1..100) < Stealth". The compare reads the address of the Stealth slot, not its value (0x40DBB: `add edx, 0x96`
## with no load), so it always passes and the flag equals sneak. Its one reader, 0x460A9 (creature AI, 0x44CEB),
## returns +30 or -30, and the caller only tests for non-zero: in the original sneaking changes nothing for creatures.
## Kept as the code computes it; the port's notice check (by default) is monster_ai.gd _noticed.
var hidden := false
## code [0x3F7C28]: footstep points passed since the last 5 s tick (0x41759, every 128 units), reset at the tick.
var moved_steps := 0
## The previous 5 s window's count (Stealth): the notice check's "not moved" pass needs both windows empty, so
## a sneaker who stops just after a tick does not pass free (monster_ai.gd _noticed).
var moved_last_window := 0
## Test override for the water flag [0x16FFAF] (the real one is in_water).
var test_water := false
var team := 0                # code: players are team 0/1, monsters 8
## A computer player's body on the network host (bot_body.gd). It is driven by its brain's intents only and leaves the
## own player's screen-wide state alone: no weapon view, no footsteps of its own (its figure plays them), no automap
## reveal, no renderer Detect flags.
var bot := false
var bot_slot := -1

## A bot's collision move runs on every bot_move_every-th physics frame (the original updates everything at most 30
## times a second), half the bots on each frame by slot, with the time since its last move. Its turning (the aim) still
## runs every frame, so what it does and where it looks are unchanged; its figure is drawn between its last two moves
## (bot_drawn_position). 1: every frame.
static var bot_move_every := 2
var bot_full_rate := false   # set by bot_brain.gd tick: on a link (ride), every frame
var _bot_acc := 0.0
var _bot_frame := -1
var _bot_from := Vector3.INF
var _bot_to := Vector3.INF


func _bot_walk(delta: float) -> void:
	_bot_acc += delta
	# on a moving object (lift, platform, door) every frame: it carries the body each frame (_ride), and a body
	# stepped every other frame slipped off a rising lift (_bot_lift_fight_tests)
	# and while its brain uses a link (a lift, a leap, a drop: bot_full_rate): boarding a lift is timed to the frame
	var due := _on_mover or bot_full_rate or (Engine.get_physics_frames() + maxi(bot_slot, 0)) % bot_move_every == 0
	if not due:
		# turning only, exactly as _walk does it, so the aim keeps its every-frame rate
		yaw += float(intents.get("turn", 0.0)) * turn_speed * delta + float(intents.get("yaw_delta", 0.0))
		rotation = Vector3(0, yaw, 0)
		intents.erase("yaw_delta")
		return
	var turn: Variant = intents.get("turn")
	yaw += float(intents.get("turn", 0.0)) * turn_speed * delta + float(intents.get("yaw_delta", 0.0))
	intents.erase("turn")
	intents.erase("yaw_delta")
	var from := global_position
	var frames := clampi(Engine.get_physics_frames() - _bot_frame, 1, bot_move_every) if _bot_frame >= 0 else 1
	slide_frames = frames
	_walk(_bot_acc)
	slide_frames = 1
	if turn != null:
		intents["turn"] = turn
	_bot_acc = 0.0
	# drawn from where the last move ended (or from here, after a move made outside one: a teleport, a push)
	_bot_from = from if _bot_to == Vector3.INF or from.distance_to(_bot_to) > 0.001 else _bot_to
	_bot_to = global_position
	_bot_frame = Engine.get_physics_frames()


## Where a bot's figure is drawn this frame: between its last two moves (net_world.gd). A move made outside one is
## drawn at once.
func bot_drawn_position(frac: float) -> Vector3:
	if bot_move_every <= 1 or _bot_frame < 0 or global_position.distance_to(_bot_to) > 0.001:
		return get_global_transform_interpolated().origin
	var t := (float(Engine.get_physics_frames() - _bot_frame) + frac) / bot_move_every
	return _bot_from.lerp(_bot_to, clampf(t, 0.0, 1.0))
var dead := false
## HOLSTER puts the weapon or the ready spell away (its cost given back) and draws it again; holstered the player moves
## HOLSTER_FACTOR x as fast. SPRINT, held while moving forward, holsters at once and moves SPRINT_FACTOR x as fast;
## while sprinting there is no swinging, readying or casting, and the swing button doesn't draw the weapon. No stamina
## (the game has no fatigue to spend). Sneaking turns sprinting off (sneak halves every speed, 0x3F59D). Swinging,
## switching weapons or readying a spell draws again. The keys are bound in the WASD preset only (bindings.gd), so the
## original keys never meet them.
const HOLSTER_FACTOR := 1.25
const SPRINT_FACTOR := 1.75
const SPRINT_HIT_MS := [2000, 5000]   # a blow from an enemy means walking for 2-5 s (sprinting or not)
var holstered := false
var sprinting := false
var sprint_drew := false   # the weapon was out when SPRINT put it away; it comes back after
var sprint_block_until := 0   # ticks (ms): no sprinting before this, after a blow taken while sprinting

signal hurt(amount: int, by: Node)
signal message(text: String)   # feedback for the message line ("You are too far away.")

const Difficulty := preload("res://scripts/difficulty.gd")
const Jump := preload("res://scripts/jump.gd")
const BotStats := preload("res://scripts/bot_stats.gd")
const Thrown := preload("res://scripts/thrown.gd")
const LevelCollision := preload("res://scripts/level_collision.gd")
const Settings := preload("res://scripts/settings.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const Automap := preload("res://scripts/automap.gd")
const Character := preload("res://scripts/character.gd")
const JUMPING := 1             # skill id (code)
const STEALTH := 3             # skill id (code)
const SWIMMING := 4            # skill id (code)
var _charging := false
var _held_ms := 0.0
var _full_ms := 0.0
var _jump_blocked := false
var _jump_prev := Vector3.ZERO     # code: a cancelled charge needs the key released first
var _marker: Node3D = null
var _marker_ms := 0.0

const USE_RAY := 30.0          # the crosshair pick reaches far; using needs USE_RANGE (code)
const TALK_RANGE := 3.84       # code (0x4D005): talking to a creature needs it within 384 units
const REFUSE_TALK := "The %s will not talk to you now."   # Port: an angry or fleeing creature
var _floor_id := -1            # the machinery object stood on last step (step-on triggers on change)
var _touch_id := -1            # the machinery object touched last step

const PlayerCombat := preload("res://scripts/player_combat.gd")
const SpecialMoves := preload("res://scripts/special_moves.gd")
const Combat := preload("res://scripts/combat.gd")
var eye_units := SpecialMoves.EYE_STAND   # code [0xDA610]: 72 standing, 35 ducked (camera: SpecialMoves.eye_metres)
var _lunge := {}                          # the lunge's step-script state (special_moves.gd lunge_step)
var lunge_running := false                # code [0x3F7BDC] != 0
var lunge_rng := RandomNumberGenerator.new()   # the contact's 1-100 roll (tests seed it)
const LUNGE_HIT_SOUND := 444                   # code (0x40411): any contact during a lunge
const LUNGE_SCRAPE := 3                        # code (0x403FA): rand(1, 100) < 20 -> 3 damage to the player
const LUNGE_WALL := 5                          # code (0x404EC): a level object -> 5 damage, the lunge ends
const LUNGE_PUSH_F := 200                      # code (0x40460): a creature is knocked back 0x439B8(F 200, v 20)
const LUNGE_PUSH_V := 20
const Inventory := preload("res://scripts/inventory.gd")
const TalkFlags := preload("res://scripts/talk_flags.gd")
const POTION := 15            # code (0x5030A): the potion item type
const Spells := preload("res://scripts/spells.gd")
const Stealth := preload("res://scripts/stealth.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const Advantages := preload("res://scripts/advantages.gd")
const MoveSpeed := preload("res://scripts/move_speed.gd")
var _wear_rng := RandomNumberGenerator.new()
const WeaponView := preload("res://scripts/weapon_view.gd")
var combat: RefCounted
var weapon_view := WeaponView.new()
## Weapons the player can switch between with A: bare hands, then the character's readied weapon.
var weapon_cycle: Array = [-1]
const SpellCaster := preload("res://scripts/spell_caster.gd")
const NetRules := preload("res://scripts/net_rules.gd")
var caster: RefCounted
var game_ms := 0.0
var _frame := 0                 # the game's frame counter (Confusion's scramble)
var recent_positions: Array = []
var _track_ms := 0.0
const TRACK_MS := 500.0
const CONFUSION_FPS := 35


func _init() -> void:
	turns_with_floor = true   # code (0x4C0CF): a rotator under the local player turns its heading
	collision_layer = PLAYER_LAYER
	collision_mask = WORLD_LAYER | MONSTER_LAYER
	# The body is the code's (0x2C299): the three spheres of 0xED6EA over a thin foot (the centre floor probe), the
	# step under the 30-unit wall ray (0x2C43A) and no slope test but the spheres' (PC.PLAYER_SLOPE_DEG)
	_make_spheres(PC.SPHERES, PC.FOOT_RADIUS, PC.FOOT_TOP)
	climb_height = PC.CLIMB
	floor_max_angle = deg_to_rad(PC.PLAYER_SLOPE_DEG)
	catch_floors = true   # code 0x2C5E1-0x2C75F (walker.gd)
	cam.position.y = PC.EYE_HEIGHT
	cam.fov = PC.FOV_V_DEG
	cam.keep_aspect = Camera3D.KEEP_HEIGHT  # wider windows show more at the sides
	cam.near = 0.05
	cam.far = 3000.0
	add_child(cam)
	add_to_group("actors")
	landed.connect(_on_landed)
	combat = PlayerCombat.new(self)
	caster = SpellCaster.new(self)
	weapon_view.combat = combat
	cam.add_child(weapon_view)


func _physics_process(delta: float) -> void:
	if dev_invincible and invincible_now() and not stats.is_empty() and not dead and int(stats.get("wounds", 0)) < int(stats.get("wounds_max", 0)) \
			and not is_bot_body():
		stats["wounds"] = int(stats["wounds_max"])   # the developer's invincibility: health topped up
	if not _passing.is_empty():
		prune_exceptions()   # a deleted body passed through leaves nothing stale (walker.gd)
	_settle()   # a pending floor search (teleport_to)
	if dead:
		intents = {}   # a dead player doesn't act; the level ends the session (level_viewer.gd)
	var i := intents
	if lunge_running:
		for k in ["move", "turn", "look", "yaw_delta", "pitch_delta"]:
			i.erase(k)   # code (0x40080): no controls while the lunge runs
	if knocked_back():
		i.erase("move")   # code (0x400A4-0x400C9): no walking while knocked back (turning still runs, 0x3F19F)
	talk_cooldown_ms = maxf(talk_cooldown_ms - delta * 1000.0, 0.0)
	pitch = clampf(pitch + float(i.get("look", 0.0)) * PC.TURN_SPEED * delta + float(i.get("pitch_delta", 0.0)), -1.4, 1.4)
	cam.rotation = Vector3(pitch, 0, 0) + _cam_fx(delta)
	if dead:
		_death_fall(delta)
	game_ms += delta * 1000.0
	_frame = int(game_ms * CONFUSION_FPS / 1000.0)   # the game's frame counter, not the 60 Hz physics tick
	_track_ms += delta * 1000.0
	if _track_ms >= TRACK_MS:   # the last four positions (Monster Summoning's fallback spots; assumed: every 500 ms)
		_track_ms = 0.0
		recent_positions.push_front(global_position)
		recent_positions.resize(mini(recent_positions.size(), 4))
	if not dead:
		worn_tick(game_ms)
		_spell_effects()
		if Settings.skills_rise(Net.active(), Net.settings):   # no skill rises in PvP games
			for said: String in Character.advance(stats):   # code (0x1E3DF, 31 of every 32 frames: at once)
				message.emit(said)
	if dead or not stats.has("effects"):
		Stealth.clear(stats)   # stealth.gd: no Chameleon / Shadow without live effects (_effect_consumers updates it)
	if int(stats.get("confused_until", -1)) > int(game_ms) and i.has("move"):
		i["move"] = confused_move(i["move"], _frame)
	var held := spawn_shield_ms > 0.0 and not dead
	if held:
		for k in ["move", "jump", "special", "sprint"]:
			i.erase(k)   # held on the spawn spot while shielded; looking and menus still work
		_shield_attack_presses(i)
	_holster_step(i)
	if i.has("hot_key") and not dead and not sprinting:
		caster.hot_key(int(i["hot_key"]))
	if i.get("exit_vehicle", false) and riding_id >= 0 and vehicles != null and not dead:
		vehicles.get_off(self)   # code (0x41151): EXIT VEHICLE, edge-triggered; a boat first, else the balloon
	if i.get("use", false) and not dead and not caster.click():
		use_target(i.get("use_at"))
	if spawn_shield_ms > 0.0:
		_spawn_shield_tick(delta, i)
	if i.has("swing") and not dead and riding_id < 0 and (holstered or sprinting):
		if not sprinting and not combat.putting_away():
			draw()   # the swing button draws the weapon (no blow this press)
	elif i.has("swing") and not dead and riding_id < 0:   # code (0x48A9C, 0x48AA5): no weapon routine while riding
		if caster.readied.is_empty():
			combat.start(i["swing"])
		else:
			# code: with a spell ready the swing button does nothing (0x494F0 bare-handed, 0x48A8F armed and bows);
			# modern default: it puts the spell away with its cost given back
			caster.put_away()
	if i.get("switch_weapon", false) and not combat.busy() and not sprinting:
		holstered = false   # switching draws
		switch_weapon()
	if i.get("lantern", false):
		lantern = not lantern   # code (0x4119C): xor of the flag, nothing else
	if i.get("sneak", false) and not dead:
		sneak = not sneak   # code (0x4109E): xor of +0x226 bit 0x40, then 0x40D87
		_update_hidden()
	if not dead:
		if riding_id < 0:
			combat.update(delta)   # a swing in progress doesn't land after death; riding freezes it (0x48A9C)
		_special_step(delta)
	weapon_view.visible = riding_id < 0 and not bot and (not holstered or combat.putting_away())   # code (0x48A9C): the weapon in hand isn't drawn while riding; nor holstered
	if riding_id >= 0:
		in_water = false   # a rider is never 50 under the surface with the shipped vehicles (data); not tested
		swimming = false
	else:
		_water_step(delta)
	_water_bob(delta)
	_eye_under_ceiling()
	if in_water or riding_id >= 0:
		intents.erase("jump")   # code (0x3FC85): in water the vertical speed is zeroed every frame; riding (0x40887)
	_jump_step(delta)
	var ws := walk_speed
	walk_speed = move_speed()
	var y_before := global_position.y
	var grounded_before := standing_on_floor() and not airborne
	if thrown != null:
		_thrown_step()
	elif riding_id >= 0:
		_ride_step(delta)
	else:
		_net_push_step(delta)
		if bot and bot_move_every > 1:
			_bot_walk(delta)
		else:
			_walk(delta)
	if held and thrown == null and riding_id < 0:
		_hold_step()
	walk_speed = ws
	_smooth_steps(delta, y_before, grounded_before)
	_breath()
	if riding_id < 0:   # riding: no floor object and no wall contacts (0x2C354); the last walk's are stale
		_lunge_contacts()
	_footsteps()
	if riding_id < 0:
		_floor_hazard(delta)
		_report_contacts()
	else:
		floor_body = null
	caster.update(delta)
	for k in ["pitch_delta", "use", "use_at", "aim_at", "swing", "switch_weapon", "hot_key", "lantern", "sneak", "exit_vehicle"]:
		intents.erase(k)


## "Use item" (0x501B4), shared by the inventory and the item hot keys: a book or plain scroll is read, a spell scroll
## (type 21, id >= 10000) is learned (spell_caster.gd learn_scroll), a potion is drunk (one of the stack goes).
## {"used": bool, "message": String}; used = false for anything else (the caller equips it instead). Magic items'
## spells wait. A spell handler's request for the player's world (spell_projectile.gd affect): Dispel Magic's list,
## Teleport's dialog, Dispel Sigil.
func spell_request(r: Dictionary) -> void:
	match str(r.get("request", "")):
		"dispel_menu":
			if spell_dialogs != null:
				_close_inventory_for_dialog()
				spell_dialogs.open_dispel(self)   # an empty list does nothing (the cost stays paid)
		"teleport_dialog":
			if spell_dialogs != null:
				_close_inventory_for_dialog()
				spell_dialogs.open_teleport(self)
		"dispel_sigil":
			var said: String = caster.dispel_sigil(sigils)
			if said != "":
				message.emit(said)


## code (0x4E676): a potion's Dispel Magic or Teleport closes the inventory before its dialog opens.
func _close_inventory_for_dialog() -> void:
	if inventory_screen != null and is_instance_valid(inventory_screen) and inventory_screen.visible:
		inventory_screen.close()


## Standing on a moving object (lift, platform, door) on the last step (walker.gd).
func on_mover() -> bool:
	return _on_mover


## Teleport fizzles (0x27B86), its anchor fails (0x2B2E7) and Monster Summoning is too crowded (0x47BDB) while it is
## set.
var in_interior_test := false   # tests: a synthetic room counts as an interior


func in_interior() -> bool:
	if in_interior_test:
		return true
	var lv: Node = get_parent()
	var ints: Variant = lv.get("interiors") if lv != null else null
	return ints != null and str(ints.get("zone")) != ""


func use_item(it: Dictionary) -> Dictionary:
	var t := int(it.get("type", -1))
	var id := int(it.get("id", -1))
	if t in [21, 32] and id >= 0 and id < caster.SCROLL_BASE:
		if book_screen != null and book_screen.open_book(id, self) and it.has("script_flag"):
			TalkFlags.session().set_flag(str(it["script_flag"]), -1)   # code: once, on the first read
			it.erase("script_flag")
		return {"used": true, "message": ""}
	if t == caster.SCROLL_TYPE and id >= caster.SCROLL_BASE:
		var r: Dictionary = caster.learn_scroll(it)
		if r.is_empty():
			return {"used": false, "message": ""}
		if r["used"]:
			inventory.remove(it)
			_net_consumed(it)
		return {"used": true, "message": r["message"]}
	if t != POTION and MagicItems.is_magic(it) and int(it["magic"]["spells"][1]) >= 0 and shield_takes_attack():
		return {"used": true, "message": ""}   # the press only ends the shield (no charge, no spell)
	if t != POTION and MagicItems.is_magic(it) and int(it["magic"]["spells"][1]) >= 0:
		# code (0x501B4): a magic item's use spell, worn or not; then a charge in every case except "a spell is
		# already ready" and the two spell-point refusals (a refused readying still costs one)
		var res: Dictionary = caster.use_magic_item(it)
		var said: String = res["message"]
		if res["charge"]:
			var gone := MagicItems.spend_charge(inventory, it, 1)
			sync_weapon()
			if gone != "":
				message.emit(gone)
		return {"used": true, "message": said}
	if t == POTION and int(it.get("potion", 0)) != 0:
		var said: String = caster.drink(it)   # code: drunk, then one of the stack is used up or the item goes
		_net_consumed(it)
		if int(it.get("qty", 1)) > 1:
			it["qty"] = int(it["qty"]) - 1
		else:
			inventory.remove(it)
		return {"used": true, "message": said}
	return {"used": false, "message": ""}


## The Full Screen View (code 0x2ECA3: the player object's flag bit 0; TAB / the options bar's FULLSCREEN). Kept in the
## stats, so it goes on to the next level (and into saves).
func toggle_fullscreen() -> void:
	stats["fullscreen"] = not bool(stats.get("fullscreen", false))


## True while a screen that takes the keys is open (spellbook bar, inventory, conversation, book).
func window_open() -> bool:
	for w: Variant in [spellbook_bar, inventory_screen, conversation, book_screen, stub_page, automap_screen, character_sheet]:
		if w != null and is_instance_valid(w) and (w.is_open() if w.has_method("is_open") else w.visible):
			return true
	return false


## Modern co-op's node (net_coop.gd), else null (single player, the original's co-op, other modes).
func _net_coop() -> Node:
	return get_tree().get_first_node_in_group("net_coop") if is_inside_tree() else null


## A conversation with `with_speaker`: in modern co-op through the host's talk lock (net_coop.gd).
func _talk(with_speaker: Node) -> bool:
	var nc := _net_coop()
	if nc != null:
		return nc.request_talk(with_speaker, self)
	return conversation != null and conversation.start(with_speaker, self)


## The manual says the odds of impressing someone in conversation are directly proportional to the player's
## Personality; GAME.EXE's scripts have no rolls. A creature that would refuse Select because it is angry or hunting
## (not fleeing) gets one roll against the speaker's Personality: PER % (clamped 5..95). On a failure it can't be
## rolled again for TALK_REROLL_MS.
const TALK_REROLL_MS := 10000.0
static var talk_roll_override: Variant = null   # tests: the d100 roll (1..100) instead of a random one


## The d100 roll against Personality: true at or under the chance.
static func talk_roll_wins(per: int, roll: int) -> bool:
	return roll <= clampi(per, 5, 95)


## One Personality roll at a creature refusing Select (use_target): true when it talks anyway.
func talk_round(target: Node) -> bool:
	if Settings.original_talk_personality():
		return false
	var ai: Variant = target.get("ai")
	var rollable := false
	if target.get("net_mirror") == true:
		rollable = bool(target.get_meta("no_talk", false)) and not bool(target.get_meta("no_talk_fled", false))   # the host's say
	elif ai != null and (ai as Object).has_method("refusal_rollable"):
		rollable = bool((ai as Object).call("refusal_rollable"))
	if not rollable or game_ms < float(target.get_meta("talk_roll_until", -1.0)):
		return false
	var roll: int = int(talk_roll_override) if talk_roll_override != null else randi_range(1, 100)
	if talk_roll_wins(int(stats.get("attributes", {}).get("per", 0)), roll):
		return true
	target.set_meta("talk_roll_until", game_ms + TALK_REROLL_MS)
	return false


## The game's "Select": the front-most thing at the centre of the view; a level object further than
## USE_RANGE (code: 192 units) says "You are too far away." instead. Returns true if something started.
## `at` (a window position): the "+" cursor's pick, through the pointer instead of the centre (player_input.gd).
func use_target(at: Variant = null) -> bool:
	var from := cam.global_position
	var to := from - cam.global_basis.z * USE_RAY
	if at is Vector2 and cam.is_inside_tree():
		from = cam.project_ray_origin(at)
		to = from + cam.project_ray_normal(at) * USE_RAY
	var q := PhysicsRayQueryParameters3D.create(from, to, 0xFFFFFFFF, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return false
	var target: Object = hit["collider"]
	if target != null and target.has_meta("net_flags"):
		# A flag or base takes the click before any other use, within reach
		if from.distance_to(hit["position"]) > PC.USE_RANGE:
			message.emit("You are too far away.")
			return false
		return target.get_meta("net_flags").use(str(target.get_meta("flag_kind")), self)
	if target != null and target.has_method("remote_name"):
		message.emit(target.remote_name())   # another player is named, never talked to
		return true
	if target != null and target.has_method("creature_type") and not target.get("dead") and SpellCaster.network_game \
			and _net_coop() == null:
		# code (0x5852D / 0x58056): never a conversation in network play
		message.emit(NetRules.text("no_talk", "No talking to the locals in multiplayer mode."))
		return false
	if target != null and target.has_method("creature_type") and not target.get("dead"):
		# assumed: the original's select distance is between the two positions (not to the sprite's surface)
		if global_position.distance_to((target as Node3D).global_position) > TALK_RANGE:
			message.emit("You are too far away.")
			return false
		var ai: Variant = target.get("ai")
		var refused: bool = (ai != null and (ai as Object).has_method("refuses_talk") and ai.refuses_talk()) \
				or (target.get("net_mirror") == true and bool(target.get_meta("no_talk", false)))   # the host's say
		if refused and str(target.get("talk_code")) != "" and talk_round(target as Node):
			refused = false   # the Personality roll talked it round
		if refused and str(target.get("talk_code")) != "":
			# Modern; Settings.original_talk_hostile: just hurt by the player, or fleeing
			var who: Variant = target.get("creature")
			message.emit(REFUSE_TALK % (str((who as Dictionary).get("name", "creature")) if who is Dictionary else "creature"))
			return false
		return _talk(target)
	if target != null and target.has_meta("talker"):
		var talker: Node = target.get_meta("talker")
		var far: bool = not talker.in_pick_range(from, (to - from).normalized()) if talker.get("flat") \
			else from.distance_to(hit["position"]) > PC.USE_RANGE
		if far:
			message.emit("You are too far away.")
			return false
		if level_scripts != null and level_scripts.has_method("last_talk_refused") and level_scripts.last_talk_refused(str(talker.get("talk_code")), self):
			message.emit(level_scripts.NOT_READY_MSG)
			return false
		if talker.get("flat") and level_scripts and level_scripts.machinery and conversation != null and conversation.can_start(self):
			level_scripts.machinery.trigger(int(talker.spawn.get("id", -1)), 16, self)   # code (0x4D5D5): its use trigger first
		return _talk(talker)
	if target != null and target.has_meta("object_id") and (target.has_meta("world_items") or target.has_meta("machinery") or target.has_meta("level_text") or target.has_meta("interiors") or target.has_meta("vehicles")):
		if from.distance_to(hit["position"]) > PC.USE_RANGE:
			message.emit("You are too far away.")
			return false
		var id := int(target.get_meta("object_id"))
		if level_scripts and level_scripts.refuses_use(id, self):
			return true   # code (0x4D1BB): the per-level hook runs first; an item-only object fires nothing, riddle included
		var text: Node = target.get_meta("level_text") if target.has_meta("level_text") else null
		if text and text.asks(id):
			return text.ask(id, self)   # code: a riddle asks instead of firing the links
		if target.has_meta("world_items"):
			var said: String = target.get_meta("world_items").use(id, self)
			if said != "":
				message.emit(said)
			return true
		var did := false
		if target.has_meta("machinery"):
			did = target.get_meta("machinery").trigger(id, 16, self)
		if text:
			did = text.read(id, self) or did   # code: links first, then the plaque
		if level_scripts:
			level_scripts.on_use(id, self)     # code: every use runs the per-level hook
		if target.has_meta("vehicles"):
			did = target.get_meta("vehicles").use(id, self) or did   # code: boats (0x4D1F9), then the balloon (0x4D21A)
		if target.has_meta("interiors"):
			did = target.get_meta("interiors").use(id, self) or did   # code: an interior door, last (0x4D287)
		return did
	return false



## Step-on and touch triggers (code, 0x40716 / 0x4074F): fire when the object stood on (or bumped into)
## changes to a machinery object.
func _report_contacts() -> void:
	var floor_id := -1
	var touch_id := -1
	var floor_obj: Object = null
	var touch_obj: Object = null
	var floor_node := ""
	for k in get_slide_collision_count():
		var col := get_slide_collision(k)
		var o := col.get_collider()
		if col.get_normal().y > 0.7 and o != null:
			var sh: Object = col.get_collider_shape()
			if sh != null and sh.has_meta("node"):
				floor_node = str(sh.get_meta("node"))
			elif o is Node and (o as Node).get_parent() != null and o.has_meta("object_id"):
				floor_node = String((o as Node).get_parent().name)
		if o == null or not o.has_meta("object_id") or not o.has_meta("machinery"):
			continue
		if col.get_normal().y > 0.7:
			floor_id = int(o.get_meta("object_id"))
			floor_obj = o
		else:
			touch_id = int(o.get_meta("object_id"))
			touch_obj = o
	floor_body = null
	if is_on_floor() and riding_id < 0:
		floor_body = _floor_under()   # a ray, not the slide contacts: those are stale after a teleport (the idle shortcut)
	if is_on_floor() and riding_id < 0:
		# The object stood on is the probe's plane (code [0x16BF48], as level_scripts.gd), not whichever contact came
		# last: a step plate flush with the floor around it (play 2's rug) was missed
		var probe := _probe_floor_object()
		if probe != null:   # else the contacts' answer stands (a plate whose top the one-sided probe can't see)
			floor_id = int(probe.get_meta("object_id"))
			floor_obj = probe
	if is_on_floor() or floor_id >= 0:
		if floor_id != _floor_id and floor_obj:
			floor_obj.get_meta("machinery").trigger(floor_id, 5, self)
		_floor_id = floor_id
	if floor_node != "" and floor_node != _floor_node:
		_floor_node = floor_node
		if level_scripts:
			level_scripts.on_floor(floor_node, self)   # code: the per-level hook runs when the floor object changes
	if touch_id != _touch_id and touch_obj:
		touch_obj.get_meta("machinery").trigger(touch_id, 0, self)
	_touch_id = touch_id


## The body under the feet (a short ray, as _standing): a floor snap leaves no contact, and standing still after a
## teleport keeps the old place's contacts.
var _probe_q: PhysicsRayQueryParameters3D = null


## The machinery object owning the floor plane under the player's centre (a ray that skips back faces, as the level
## rules' floor probe), or null when that floor is no machinery object.
func _probe_floor_object() -> Object:
	if _probe_q == null:
		_probe_q = PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, WORLD_LAYER, [get_rid()])
		_probe_q.hit_back_faces = false
	_probe_q.from = global_position + Vector3(0, 0.3, 0)
	_probe_q.to = global_position - Vector3(0, 0.6, 0)
	_probe_q.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(_probe_q)
	for i in 3:   # a sack or item lying there is not the floor: look past it
		if hit.is_empty() or not (hit["collider"] as Object).has_meta("world_items"):
			break
		_probe_q.exclude = _probe_q.exclude + [(hit["collider"] as CollisionObject3D).get_rid()]
		hit = get_world_3d().direct_space_state.intersect_ray(_probe_q)
	var o: Object = hit.get("collider") if not hit.is_empty() else null
	return o if o != null and o.has_meta("object_id") and o.has_meta("machinery") else null


func _floor_under() -> Object:
	var q := PhysicsRayQueryParameters3D.create(global_position + Vector3(0, 0.05, 0), global_position - Vector3(0, 0.15, 0), WORLD_LAYER, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit.get("collider") if not hit.is_empty() else null


## Floor hazards (code, 0x41817, called every frame at the end of the player's movement, right after the landing
## damage): standing on a floor whose texture is one of GAME.EXE's seven (0x418C2: lava and other burning floors) costs
## frame ms x 50 / 1000 (0x4184D) through the damage routine 0x42E2F with no attacker and element 0 (fire): the element
## save (Resist Fire, immunity, Wil), then the wounds, the red flash and the hurt cry as any hit. No sound of its own,
## no message; creatures never take it. The game's 200 Hz timer made that 0 for frames under 20 ms and whole points
## above; the port keeps the leftover ms so the 50 per second holds at any frame rate (port fix: at 60 fps the
## original's sum would always be 0). Each point batch is one call, one save roll. Modern default: the hurt cry from a
## hazard floor at most once per HAZARD_CRY_MS (the original rolls one on every damaging frame, filling the channels);
## Settings.original_sound() keeps the original.
const HAZARD_PER_S := 50
const HAZARD_CRY_MS := 600.0
var _hazard_cry_at := -INF
var hazard_roll: Callable = Callable(Spells, "_roll")   # the save's 1-100 roll (tests pass their own)
var _hazard_ms := 0.0


## On a burning floor: on the floor (code: the floor flag 0x16BF48, not in the air) and the floor straight under
## the player's centre (the code's probe point) is a hazard surface.
func on_hazard_floor() -> bool:
	if airborne or not is_on_floor():
		return false
	var up := Vector3.UP * PC.STEP_HEIGHT
	var q := PhysicsRayQueryParameters3D.create(global_position + up, global_position - Vector3.UP * PC.STEP_DOWN,
		WORLD_LAYER, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return not hit.is_empty() and LevelCollision.is_hazard(hit["collider"], int(hit["shape"]))


func _floor_hazard(delta: float) -> void:
	if dead or stats.is_empty() or not on_hazard_floor():
		_hazard_ms = 0.0
		return
	_hazard_ms += delta * 1000.0
	var n := int(_hazard_ms * HAZARD_PER_S / 1000.0)
	if n <= 0:
		return
	_hazard_ms -= n * 1000.0 / HAZARD_PER_S
	var dealt := n * Spells.save_percent(Spells.FIRE, stats, int(hazard_roll.call(1, 100))) / 100
	if dealt > 0:
		var cry := Settings.original_sound() or game_ms - _hazard_cry_at >= HAZARD_CRY_MS
		if cry:
			_hazard_cry_at = game_ms
		take_damage(dealt, null, cry)


## SPECIAL MOVES (code 0x41240-0x4163C; special_moves.gd). Intent "special" = the held key's drag sum (absent when
## the key is up, the swing button is held or the cursor is up). A drag down ducks (the eye drops to 35, sound 402
## on reaching it); a drag up starts the lunge if none is running (grunt 400 / 401). With the key up and no swing
## held the eye rises back to 72. The lunge runs to its end whatever the keys do, and while it runs no walking,
## turning or looking is read (0x40080). Each frame's step is added to the position (0x4160D) before the frame's
## collision (0x2C299); the port passes it to the walking step (walker.gd forced_velocity). Contacts: _lunge_contacts.
const SNEAK_CROUCH := 0.14        # metres the eye drops while sneaking (a port touch, assumed: "a bit")
const SNEAK_CROUCH_RATE := 0.7    # metres a second, down and back up
var sneak_crouch := 0.0


func _special_step(delta: float) -> void:
	var ms := delta * 1000.0
	if intents.has("special"):
		var drag: Vector2 = intents["special"]
		var mv := SpecialMoves.move_for(drag)
		if mv == SpecialMoves.DUCK:
			if eye_units > SpecialMoves.EYE_DUCK and eye_units - drag.y / 3.0 < SpecialMoves.EYE_DUCK:
				Sound.play(SpecialMoves.DUCK_SOUND, self)   # code (0x41424): sound 402 when it goes below 35
			eye_units = SpecialMoves.duck_eye(eye_units, drag.y)
		elif mv == SpecialMoves.LUNGE and not lunge_running and not combat.putting_away():
			Sound.play(SpecialMoves.GRUNT_F if sex() == "F" else SpecialMoves.GRUNT_M, self)   # code (0x41461)
			_lunge = {}
			lunge_running = true
	elif not intents.get("swing_held", false):
		eye_units = SpecialMoves.rise_eye(eye_units, ms)
	cam.position.y = SpecialMoves.eye_metres(eye_units)
	# Port: sneaking crouches the view a little; the body and the original's rules are unchanged
	var want := SNEAK_CROUCH if sneak and riding_id < 0 and not in_water else 0.0
	sneak_crouch = move_toward(sneak_crouch, want, SNEAK_CROUCH_RATE * delta)
	cam.position.y -= sneak_crouch
	if not lunge_running:
		return
	for k in ["move", "turn", "yaw_delta"]:
		intents.erase(k)   # the start frame too (0x40080)
	var spd := int(stats.get("attributes", {}).get("spd", 50))
	var r := SpecialMoves.lunge_step(_lunge, spd, ms)
	if r.is_empty():
		lunge_running = false   # code (0x414D3)
		return
	yaw -= float(r["turn"]) * TAU / 2048.0   # assumed at the sense (no shipped step turns)
	rotation = Vector3(0, yaw, 0)
	var dir := (-transform.basis.z).rotated(Vector3.UP, -float(r["offset"]) * TAU / 2048.0)
	dir.y = 0.0
	# this frame's step goes through the walking collision (steps, slopes, gravity) as its horizontal move
	forced_velocity = dir.normalized() * float(r["d"]) / 100.0 / maxf(delta, 0.0001)


## The code's headroom (0x2C55A, 0x4033D-0x40364): the ceiling probe runs straight up at the centre from 62 over the
## feet before the move (`from_y`, 0x2C571-0x2C5B6); a face under `h` over the floor found (`feet`: 90 standing, 45
## ducked) refuses the move. The spheres reach only 81 up (PC.BODY_TOP) and the duck never shrinks them, so the ducked
## 45 only matters under openings between 81 and 90.
func _ceiling_under(feet: Vector3, h: float, from_y := INF) -> bool:
	if not is_inside_tree():
		return false
	var from := Vector3(feet.x, (feet.y if from_y == INF else from_y) + PC.CEILING_PROBE, feet.z)
	var to := feet + Vector3(0, h - PC.HEADROOM_SLACK, 0)
	if to.y <= from.y:
		return false
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, WORLD_LAYER, [get_rid()]))
	return not hit.is_empty()


## A step whose new spot has a ceiling under the headroom over its floor is refused (code 0x4033D: the move result is
## dropped; on foot or carried, skipped only in the balloon). The new floor is the one under the spot within a step
## up or the snap down; with none (a step off a ledge) the feet's height is used.
## The code's no-floor branch (0x2C770-0x2C7FF): when the floor probe finds nothing within 25 under the centre and the
## player isn't jumping, a sphere of r 16 at the feet (list 0xED6C0) is tested; touching anything, the player keeps
## its height (the old floor object stays its floor). So a body holds at a ledge until its feet are 16 units past the
## edge (or beside a wall reaching that low) and only then falls.
## The hold keeps the floor the body stood on: only a body whose feet are still at the height it last stood at, and not
## yet falling, is held. Once falling there is no floor object to keep, so a body falling beside a ledge's face or
## under its lip (pressed into it or strafing along it) falls on to the floor below or is caught on top by the step:
## the r 16 sphere touching the face used to hold it there in the air for good (bodies hanging on ledges in play).
func _edge_hold() -> bool:
	_held = false
	if airborne or swimming or riding_id >= 0 or dead or not is_inside_tree() or velocity.y != 0.0:
		return false
	if is_nan(stood_y) or absf(global_position.y - stood_y) > 0.005:
		return false
	var sp := get_world_3d().direct_space_state
	var down := sp.intersect_ray(PhysicsRayQueryParameters3D.create(global_position + Vector3(0, PC.STEP_HEIGHT, 0), global_position - Vector3(0, PC.STEP_DOWN, 0), WORLD_LAYER, [get_rid()]))
	if not down.is_empty():
		return false   # a floor under the centre: the ordinary landing
	if _hold_sphere == null:
		_hold_sphere = SphereShape3D.new()
		_hold_sphere.radius = PC.RADIUS
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = _hold_sphere
	q.collision_mask = WORLD_LAYER
	q.transform = Transform3D(Basis(), global_position)
	q.exclude = [get_rid()]
	_held = not sp.intersect_shape(q, 1).is_empty() and _floor_at_feet(sp)
	return _held


var _hold_sphere: SphereShape3D = null


## The floor the hold keeps: a face at the feet's height within the r 16 sphere's reach (the edge just walked off), or
## one under the centre within HOLD_DROP (an interior door's arrival beside its wall, the code's height kept over a
## floor just below: L5's tomb). Port bug fix (bloodpit bot matches): the sphere touching only walls (a door jamb's
## corner 113 units over the floor, the inside of a solid the body was pushed into) held a body in the air for good,
## and as every move from there was refused (the lintel over it was its "ceiling") it never got out; with no floor
## near, the body falls.
const HOLD_DROP := 0.6


func _floor_at_feet(sp: PhysicsDirectSpaceState3D) -> bool:
	if not sp.intersect_ray(PhysicsRayQueryParameters3D.create(global_position + Vector3(0, 0.02, 0), global_position - Vector3(0, HOLD_DROP, 0), WORLD_LAYER, [get_rid()])).is_empty():
		return true
	for k in 8:
		var a := k * TAU / 8.0
		for r: float in [PC.RADIUS * 0.5, PC.RADIUS - 0.005]:
			var at := global_position + Vector3(sin(a), 0, cos(a)) * r
			var hit := sp.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0, 0.03, 0), at - Vector3(0, 0.03, 0), WORLD_LAYER, [get_rid()]))
			if not hit.is_empty() and (hit["normal"] as Vector3).y > 0.05:
				return true
	return false


## The code never lifts the body off its floor by a sphere's contact: the slide (0x2CAC9-0x2CB4D) takes the contact
## normal out of the move, then the floor is probed again (0x2CBB4) and the spheres tested there; still touching, the
## move is refused. Godot's slide along a sphere's tilted contact (an edge a little under the r 16 sphere's centre)
## climbs instead, so a walking step that rose with no floor under the centre is undone.
func _after_slide(pre: Vector3) -> void:
	if _onto_floor_over_feet():
		return
	if airborne or swimming or riding_id >= 0 or dead or _on_mover or global_position.y <= pre.y + 0.004:
		return
	var sp := get_world_3d().direct_space_state
	var down := sp.intersect_ray(PhysicsRayQueryParameters3D.create(global_position + Vector3(0, 0.02, 0), global_position - Vector3(0, 0.02, 0), WORLD_LAYER, [get_rid()]))
	if not down.is_empty():
		return
	# A seam between two floor faces a few millimetres apart (play 1's upper walk by its first wards) leaves the
	# centre ray with nothing to hit while the foot rides the lip: the floor beside the centre counts (the code's
	# polygon probe has no gaps between faces that share an edge)
	if global_position.y - pre.y < 0.02:
		for o: Vector3 in [Vector3(0.03, 0, 0), Vector3(-0.03, 0, 0), Vector3(0, 0, 0.03), Vector3(0, 0, -0.03)]:
			var near := sp.intersect_ray(PhysicsRayQueryParameters3D.create(global_position + o + Vector3(0, 0.02, 0), global_position + o - Vector3(0, 0.03, 0), WORLD_LAYER, [get_rid()]))
			if not near.is_empty():
				return
	# the code keeps the slid x, z and puts the feet back on the floor its probe finds (0x2CBB4): the rise goes, and
	# only if the spheres then still touch is the move refused
	var rise := global_position.y - pre.y
	var floor_hit := sp.intersect_ray(PhysicsRayQueryParameters3D.create(global_position + Vector3(0, 0.02, 0), global_position - Vector3(0, rise + PC.STEP_DOWN, 0), WORLD_LAYER, [get_rid()]))
	var slid := global_position
	if not floor_hit.is_empty():
		global_position = Vector3(slid.x, (floor_hit["position"] as Vector3).y + 0.002, slid.z)
		if not _spheres_touch():
			velocity.y = 0.0
			return
	# With no floor in reach the rise still goes and the slid x, z stays when the spheres are clear there: a body set
	# down touching a door (L5's INTOMB arrival, 13 units from its door and 48 over the floor) was put back against it
	# on every step and could never leave.
	if not _spheres_touch_at(Vector3(slid.x, pre.y, slid.z)):
		global_position = Vector3(slid.x, pre.y, slid.z)
		velocity.y = 0.0
		return
	global_position = pre
	velocity = Vector3.ZERO


## The code's floor probe (0x2C5E1) starts 32 units over the feet and puts them on the first floor it meets, so no
## floor face is ever left over the feet. Port bug fix ("Enemy got stuck in the ground"): a body that came to rest with
## the top of its foot or its lowest sphere just under a step's top face (27-28 units: off a ledge beside the step,
## pushed under a lip, inside the step's brush) was held there for good, as the two-sided level collision counts that
## face's contact as a floor from below too: drawn sunk to the knees in the step. Such a body is set on that floor when
## its spheres have room there. True if it was.
func _onto_floor_over_feet() -> bool:
	if airborne or swimming or riding_id >= 0 or dead or _on_mover or velocity.y > 0.0:
		return false
	var sp := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(global_position + Vector3(0, PC.STEP_HEIGHT, 0), global_position + Vector3(0, 0.01, 0), WORLD_LAYER, [get_rid()])
	q.hit_back_faces = false   # a floor's top, met from above
	var hit := sp.intersect_ray(q)
	if hit.is_empty() or (hit["normal"] as Vector3).angle_to(Vector3.UP) > floor_max_angle + 0.01:
		return false
	var to := Vector3(global_position.x, (hit["position"] as Vector3).y + 0.002, global_position.z)
	if _spheres_touch_at(to):
		return false
	global_position = to
	velocity.y = 0.0
	stood_y = to.y
	return true


## The step up: the code climbs a riser only when nothing crosses its wall ray 30 units over the feet (0x2C43A) and the
## spheres have room (0x2C833). So the body is lifted only when the foot alone is blocked (a sphere blocked is a wall:
## the code slides along it, never over it) and the same move from just under 30 higher is clear; the walker then sets
## it down on the riser. In water the port's floating climb (water.gd) is kept.
func _try_step_up(motion: Vector3) -> bool:
	if swimming:
		return _swim_climb(motion)
	if not (is_on_floor() or _held or (catch_floors and _launch_vy <= 0.0)) or motion.length() < 0.0001:
		return false
	if not test_move(global_transform, motion):
		return false
	var sp := get_world_3d().direct_space_state
	var here := sp.intersect_ray(PhysicsRayQueryParameters3D.create(global_position + Vector3(0, 0.05, 0), global_position - Vector3(0, 0.05, 0), WORLD_LAYER, [get_rid()]))
	var base: float = (here["position"] as Vector3).y if not here.is_empty() else global_position.y
	# The code tests its spheres where the move lands, on the floor its probe finds there (0x2C5E1 from 32 over the
	# feet, then 0x2C833), not swept at the old height: a riser of 27-29 units meets the r 7 sphere (bottom 27) only
	# before the lift. A sphere still touching at the landed spot is a wall (the code slides along it, never over it).
	# The code moves a game frame's distance at once (30 frames a second at most): the spot tested is that far ahead,
	# so its centre is past the riser's face where the port's thin foot stops it short
	var to := global_position + motion.normalized() * maxf(motion.length(), walk_speed / CODE_FPS)
	var land := sp.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(to.x, base + PC.STEP_HEIGHT, to.z), Vector3(to.x, base - PC.STEP_DOWN, to.z), WORLD_LAYER, [get_rid()]))
	var land_y: float = (land["position"] as Vector3).y if not land.is_empty() else base
	var in_air := here.is_empty() and not is_on_floor() and not _held
	if _spheres_touch_at(Vector3(to.x, land_y, to.z)):
		# 7l: the code slides along the contact (0x2CAC9-0x2CB4D: its normal projected out of the move, the floor
		# probed again, the spheres again): a wall the body slides along doesn't refuse a riser beside it (play 1's lip
		# at the foot of the ramp up to the rock, beside the rock face)
		var n := _sphere_contact_normal(Vector3(to.x, land_y, to.z))
		n.y = 0.0
		if n.length() < 0.5:
			return false
		var slid := motion.slide(n.normalized())
		if slid.length() < motion.length() * 0.2:
			return false
		motion = slid
		to = global_position + motion.normalized() * maxf(motion.length(), walk_speed / CODE_FPS)
		land = sp.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(to.x, base + PC.STEP_HEIGHT, to.z), Vector3(to.x, base - PC.STEP_DOWN, to.z), WORLD_LAYER, [get_rid()]))
		land_y = (land["position"] as Vector3).y if not land.is_empty() else base
		if _spheres_touch_at(Vector3(to.x, land_y, to.z)):
			return false
	# off the floor only a floor its probe finds at or above the feet takes the body (0x2C70E-0x2C75F). With
	# none, a body pressed against a steep face was lifted a step again and again, up the whole face.
	# Below the floor it last stood on it may: a body caught just under a ledge it stepped off gets clear
	if in_air and not global_position.y < stood_y - 0.05 and (land.is_empty() or land_y < global_position.y - 0.05):
		return false
	# the code's wall ray, 30 over the floor the feet stand on, out to the foot's edge: a riser reaching it refuses
	var wy := base + PC.WALL_RAY - 0.002   # a riser whose top reaches the ray's 30 units is crossed (not grazed)
	var reach := global_position + motion + motion.normalized() * (PC.FOOT_RADIUS + 0.01)
	if not sp.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(global_position.x, wy, global_position.z), Vector3(reach.x, wy, reach.z), WORLD_LAYER, [get_rid()])).is_empty():
		return false
	var up := Vector3.UP * (base + climb_height - global_position.y)   # from the floor stood on (a sphere's edge contact may hold the feet a little over it)
	if up.y <= 0.0:
		return false
	# the lift itself meets only a ceiling: a face under the feet's sides that faces up (a steep lip the thin foot leans on,
	# play 3's arch) is left behind by the lift (the code has no foot, only the centre's floor probe)
	# 7l: nor a wall face the body touches (a straight lift runs along it; the recovery reports the contact with a level
	# normal: play 1's ramp foot): only a face that faces down is a ceiling over the lift
	# 7m: and the lift is the spheres' alone: the thin foot (a port device for the centre's floor probe) met the riser
	# under its own top face where that face overhangs by a unit (play 3's threshold under ward 265) and its lift caught
	# the lip; the code has no foot (the floor probe and the spheres at the landed spot, 0x2C5E1 / 0x2C833)
	var lift_col := KinematicCollision3D.new()
	if foot_shape:
		foot_shape.disabled = true
	var lift_hit := test_move(global_transform, up, lift_col)
	if foot_shape:
		foot_shape.disabled = false
	if (lift_hit and lift_col.get_normal().y < -0.25) or test_move(global_transform.translated(up), motion):
		# The code always lifts the full 30 units, so a low step under a low beam (Caitiff's last stairs: a 10-unit
		# riser, the beam 110 over the floor) is refused though the body fits on it. Lift to the riser's own top
		# instead when that is clear.
		if Settings.original_low_steps() or land.is_empty():
			return false
		var low := Vector3.UP * (land_y + 0.002 - global_position.y)
		if low.y <= 0.0 or low.y >= up.y:
			return false
		if foot_shape:
			foot_shape.disabled = true
		var low_hit := test_move(global_transform, low)
		if foot_shape:
			foot_shape.disabled = false
		if low_hit or test_move(global_transform.translated(low), motion):
			return false
		up = low
	global_position += up
	return true


var _step_spheres: Array = []
const CODE_FPS := 30.0   # code: the game's frame rate is clamped to 8-30 (monster_ai.gd GAME_FPS); a move is one frame's distance


## In water a refused move is tried once more from 35 units ahead along its heading (0x40206-0x40263: 0x16C1E0 =
## position + 35; 0x2C8A7-0x2C92D re-runs the probe from there): the floating probe (from 110 over the feet, 0x2C64C)
## finds a ledge up to 60 over the surface and the player is put on it there, the spheres permitting.
## Port bug fix: at 60 steps a second the 35 units could come again at once along an uneven tunnel floor, in jumps ahead.
## Under water the body is now lifted onto the floor ahead at its own swimming speed; the jump ahead is kept for a ledge
## over the surface and for a wall it slips past, and no sooner again than swimming 35 units takes.
var _swim_hop_at := -1.0e9   # game_ms of the last one


func _swim_climb(motion: Vector3) -> bool:
	if motion.length() < 0.0001 or not test_move(global_transform, motion):
		return false
	var dir := Vector3(motion.x, 0, motion.z).normalized()
	var at := global_position + dir * 0.35
	var sp := get_world_3d().direct_space_state
	var hit := sp.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0, climb_height, 0), at, WORLD_LAYER, [get_rid()]))
	if hit.is_empty() or absf((hit["normal"] as Vector3).y) < 0.269:
		return false
	var land: Vector3 = hit["position"]
	if land.y <= Water.float_feet(Water.level) + 0.001:
		var top := minf(PC.CLIMB, Water.float_feet(Water.level) - global_position.y)   # over a lip higher than the floor behind it
		for rise: float in [maxf(land.y - global_position.y, 0.0) + 0.003, top]:
			var up := Vector3(0, rise, 0)
			if rise > 0.0 and not test_move(global_transform, up) and not test_move(global_transform.translated(up), motion):
				global_position += up
				return true
	if float(game_ms) - _swim_hop_at < 350.0 / maxf(swim_speed, 0.1):
		return false
	var xf := Transform3D(global_basis, land + Vector3(0, 0.003, 0))
	if test_move(xf, Vector3(0, 0.001, 0)):
		return false   # the spheres have no room there
	_swim_hop_at = float(game_ms)
	global_position = land + Vector3(0, 0.003, 0)
	velocity = Vector3.ZERO
	return true


## Whether one of the code's spheres overlaps something where the body stands now.
func _spheres_touch() -> bool:
	return _spheres_touch_at(global_position)


## Whether one of the code's spheres would overlap something with the feet at `feet`.
func _spheres_touch_at(feet: Vector3) -> bool:
	if _step_spheres.is_empty():
		_sphere_blocked(Vector3(0.001, 0, 0))
	var sp := get_world_3d().direct_space_state
	for e: Array in _step_spheres:
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = e[0]
		q.collision_mask = WORLD_LAYER
		q.exclude = [get_rid()]
		q.transform = Transform3D(Basis(), feet + Vector3(0, float(e[1]), 0))
		if not sp.intersect_shape(q, 1).is_empty():
			return true
	return false


## 7l: the normal of the first contact of the code's spheres standing at `feet` (ZERO if none touches).
func _sphere_contact_normal(feet: Vector3) -> Vector3:
	var sp := get_world_3d().direct_space_state
	for e: Array in _step_spheres:
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = e[0]
		q.collision_mask = WORLD_LAYER
		q.exclude = [get_rid()]
		q.transform = Transform3D(Basis(), feet + Vector3(0, float(e[1]), 0))
		var info := sp.get_rest_info(q)
		if not info.is_empty():
			return info["normal"]
	return Vector3.ZERO


## Whether one of the code's spheres (not the foot) meets something on `motion` from here.
func _sphere_blocked(motion: Vector3) -> bool:
	if _step_spheres.is_empty():
		for hr: Array in PC.SPHERES:
			var sh := SphereShape3D.new()
			sh.radius = float(hr[1])
			_step_spheres.append([sh, float(hr[0])])
	var sp := get_world_3d().direct_space_state
	for e: Array in _step_spheres:
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = e[0]
		q.collision_mask = collision_mask
		q.exclude = [get_rid()]
		q.transform = Transform3D(Basis(), global_position + Vector3(0, float(e[1]), 0))
		q.motion = motion
		var r := sp.cast_motion(q)
		if r.size() > 0 and r[0] < 1.0:
			return true
	return false


func _step_allowed(motion: Vector3) -> bool:
	if riding_id >= 0 or swimming or dead:
		return true
	var to := global_position + Vector3(motion.x, 0, motion.z)
	var space := get_world_3d().direct_space_state
	var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(to + Vector3(0, PC.STEP_HEIGHT, 0), to - Vector3(0, PC.STEP_DOWN, 0), WORLD_LAYER, [get_rid()]))
	var feet := to
	if not down.is_empty() and absf((down["normal"] as Vector3).y) > 0.05:
		feet.y = (down["position"] as Vector3).y   # the code's floor probe takes any face (0x2C5E1)
	elif airborne:
		# In a jump the headroom is the floor's under the spot, not the flying feet's. The code measures from where
		# the move puts the object (0x4033D-0x40364: [0x16C218] against the result's y - 90), so a jump whose head
		# comes within 90 units of a low ceiling has every move dropped and hangs there until it falls away; the
		# maintainer wants it to slide along the ceiling. The spheres still stop at the ceiling itself.
		var below := space.intersect_ray(PhysicsRayQueryParameters3D.create(to + Vector3(0, PC.STEP_HEIGHT, 0), to - Vector3(0, 20.0, 0), WORLD_LAYER, [get_rid()]))
		if below.is_empty():
			return true
		feet.y = (below["position"] as Vector3).y
	var h: float = PC.DUCK_HEIGHT if eye_units <= SpecialMoves.EYE_DUCK else PC.HEIGHT
	return not _ceiling_under(feet, h, global_position.y)


## UserKnock received (0x61B9D -> 0x61BD6): 0x439B8(own char, F 200, angle, v 20) on the own player; with the
## player's mass 150 that is speed 35 for 5 x 35 ms. Each game frame moves speed x (1 - elapsed / duration) units
## (0x43B31, per frame: about 100-110 units at 30 frames a second), along the attacker's facing; the state word
## shows pose 2 meanwhile (0x643B7).
const NET_PUSH_FPS := 30.0
var net_push_ms := 0.0
var _net_push_len := 0.0
var _net_push_kb := 0
var _net_push_dir := Vector3.ZERO


func net_push(push_yaw: float, kb: int) -> void:
	if kb <= 0 or dead:
		return
	_net_push_kb = kb
	_net_push_len = 5.0 * kb
	net_push_ms = _net_push_len
	_net_push_dir = Vector3(-sin(push_yaw), 0, -cos(push_yaw))


func _net_push_step(delta: float) -> void:
	if net_push_ms <= 0.0:
		return
	var s := float(_net_push_kb) * net_push_ms / _net_push_len   # units per game frame
	forced_velocity = _net_push_dir * s * NET_PUSH_FPS / 100.0
	net_push_ms = maxf(net_push_ms - delta * 1000.0, 0.0)


## Code 0x43B31 (record +0x28C over +0x290 .. +0x294): a knockback is moving the player this frame. The port's
## pushes: a network UserKnock, a ward's push (sigils.gd) and a machinery spot's (level_machinery.gd).
func knocked_back() -> bool:
	if net_push_ms > 0.0:
		return true
	if sigils != null and sigils.get("_pushes") is Dictionary and (sigils._pushes as Dictionary).has(get_instance_id()):
		return true
	var mach: Node = level_scripts.machinery if level_scripts != null and level_scripts.get("machinery") != null else null
	return mach != null and mach.get("_spot_pushes") is Dictionary and (mach._spot_pushes as Dictionary).has(get_instance_id())


## The water bob's rate: x 2 while 0x16FFB3 is set (0x3D1C2), i.e. while walking is skipped for a knockback (a jump
## can't be in progress in water or a boat: 0x40374, 0x4D8F6).
func bob_rate_scale() -> float:
	return 2.0 if knocked_back() else 1.0


## Port presentation: the body is the code's 90 units of headroom but the measured eye sits at 95, so under a low
## lintel the camera would poke through it; it dips to stay 6 cm under the ceiling. Which point the code's 90 is
## measured from (the feet or the object 23 units over them) is an open question.
const EYE_CEILING_GAP := 0.06


func _eye_under_ceiling() -> void:
	if dead or riding_id >= 0 or not is_inside_tree():
		return
	var body_top := PC.HEIGHT - PC.HEADROOM_SLACK   # the body itself keeps clear of anything lower
	if cam.position.y + EYE_CEILING_GAP <= body_top:
		return
	var from := global_position + Vector3(0, body_top - 0.01, 0)
	var top := global_position + Vector3(0, cam.position.y + EYE_CEILING_GAP, 0)
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, top, WORLD_LAYER, [get_rid()]))
	if not hit.is_empty() and (hit["normal"] as Vector3).y < -0.5:   # a ceiling's underside only
		cam.position.y = maxf((hit["position"] as Vector3).y - global_position.y - EYE_CEILING_GAP, body_top - EYE_CEILING_GAP)


## The camera eases over a step instead of jumping with the body. The body's physics are unchanged (a step up lifts it
## at once, the floor snap drops it); only the eye lags and catches up. A rise or drop in one frame on the floor,
## steeper than a walkable slope, goes into an offset that decays away.
const STEP_SMOOTH_RATE := 14.0    # 1/s: the offset falls to a third in about 80 ms
const STEP_SMOOTH_MAX := 0.35     # m: never more than about a step behind
var step_smooth := 0.0            # m, added to the eye (negative = below it, going up)
var _smooth_xz := Vector3.INF


func _smooth_steps(delta: float, y_before: float, grounded_before: bool) -> void:
	var here := Vector3(global_position.x, 0.0, global_position.z)
	var flat := here.distance_to(_smooth_xz) if _smooth_xz != Vector3.INF else 0.0
	_smooth_xz = here
	if dead or riding_id >= 0 or swimming or _on_mover:
		step_smooth = 0.0   # a lift carries the eye with it
		return
	var dy := global_position.y - y_before
	# a step, not a slope: the rise beyond what the floor's own slope gives over this frame's distance. The first cut
	# (|dy| > 0.02 + 1.5 x the distance) let low risers through at holstered and sprint speeds (8 cm steps read as a
	# slope once a frame covered 4 cm or more): the jitter while sprinting. Jumps and falls are the body's own
	# motion (nothing added), but an offset already there keeps easing out rather than snapping to 0.
	if grounded_before and not airborne and standing_on_floor() and absf(dy) < 0.5:
		var n := get_floor_normal() if is_on_floor() else Vector3.UP
		var slope_dy := flat * sqrt(maxf(1.0 - n.y * n.y, 0.0)) / maxf(n.y, 0.27)
		if absf(dy) > slope_dy * 1.25 + 0.01:
			step_smooth = clampf(step_smooth - dy, -STEP_SMOOTH_MAX, STEP_SMOOTH_MAX)
	step_smooth *= exp(-STEP_SMOOTH_RATE * delta)
	if absf(step_smooth) < 0.001:
		step_smooth = 0.0
	if step_smooth != 0.0:
		cam.position.y += step_smooth
		_eye_under_ceiling()   # eased up above the eye, the camera still keeps under a ceiling


## Fully ducked ([0xDA610] == 35): creatures' blows hit half as often (code 0x4289C, combat.gd hit_chance).
func ducked() -> bool:
	return eye_units <= SpecialMoves.EYE_DUCK


## The lunge's contacts (code 0x403B7-0x404FD; after the frame's collision, not while carried by a mover): anything
## touched -> rand(1, 100) < 20 deals 3 to the player, and sound 444; a creature (kind 0x12) ends the lunge and is
## knocked back along the player's facing (0x439B8, F 200, v 20); a level object (kind 6: walls, doors) ends it and
## deals 5 to the player. Floors don't count (0x16BF94 is the touched actor or wall, not the floor).
func _lunge_contacts() -> void:
	if not lunge_running or dead or _on_mover:
		return
	var hit: Object = null
	for k in get_slide_collision_count():
		var col := get_slide_collision(k)
		if absf(col.get_normal().y) < 0.7:
			hit = col.get_collider()
			break
	if hit == null:
		return
	if lunge_rng.randi_range(1, 100) < 20:
		take_damage(LUNGE_SCRAPE, null)
	Sound.play(LUNGE_HIT_SOUND, self)
	if hit.has_method("push") and hit.get("creature") != null:
		lunge_running = false   # code (0x40429)
		hit.push(Combat.knockback_force(LUNGE_PUSH_F, LUNGE_PUSH_V, int(hit.creature.get("mass", 0))), -global_basis.z)
	elif hit.has_method("net_knock"):
		lunge_running = false   # another player (kind 0x43): UserKnock (0x674D9), the victim pushes itself
		hit.net_knock(global_rotation.y)
	elif hit is StaticBody3D:
		lunge_running = false   # code (0x404DE)
		take_damage(LUNGE_WALL, null)


## Wounds from a blow. On death the view drops to the floor and tips over in about a second (the level fades to black
## meanwhile; the death screen follows at 2 s as in the original).
const DEATH_FALL_S := 0.9
const DEATH_EYE := 0.15
const DEATH_ROLL := 0.7
var _death_s := 0.0


## Original mode (Settings.original_death_view): the code's drop (0x3D117), linear over 1000 ms from the eye at death
## (a ducked eye stays ducked: [0xDA610] isn't restored while dead) to 20 units above the origin, then held; the pitch
## stays and nothing rolls.
const ORIGINAL_DEATH_S := 1.0
var _death_from := -1.0


func _death_fall(delta: float) -> void:
	_death_s += delta
	if _death_from < 0.0:
		_death_from = SpecialMoves.eye_metres(eye_units)   # a ducked eye falls from where it is
	if Settings.original_death_view():
		var u := clampf(_death_s / ORIGINAL_DEATH_S, 0.0, 1.0)
		cam.position.y = lerpf(_death_from, SpecialMoves.eye_metres(SpecialMoves.EYE_DEATH), u)
		cam.rotation = Vector3(pitch, 0, 0)
		return
	var t := clampf(_death_s / DEATH_FALL_S, 0.0, 1.0)
	var e := t * t   # falls faster as it goes
	cam.position.y = lerpf(_death_from, DEATH_EYE, e)
	cam.rotation = Vector3(lerpf(pitch, 0.25, e), 0, DEATH_ROLL * e)


## The player's sex for conversation tables and flags ("M" / "F"); character creation sets it.
func sex() -> String:
	return str(stats.get("sex", "M"))


## `cry` false skips the hurt cry (the hazard floor's modern limit); everything else is the same. (modern; off with
## DEATH VIEW: ORIGINAL, so ALL ORIGINAL, or with REDUCED FLASHING): two camera moves on the own view. A jolt when a
## critical lands on this player (a player's or bot's, carried in U2UAttack a[5]) or a creature's strong hit
## (Combat.strong_hit: a creature has no critical): a sideways roll of JOLT_ROLL that settles over JOLT_MS. A stagger
## while "Your opponent's dodge caught you off balance." holds the swing (player_combat.gd fumble_effect, the 2 s ready
## delay): a lurch to one side and a wobble back to level.
const JOLT_MS := 450.0
const JOLT_ROLL := 0.07        # rad (4 degrees)
const STAGGER_ROLL := 0.10     # rad (6 degrees)
const STAGGER_PITCH := 0.05    # rad: the head dips
var _heavy_next := false       # set by heavy_hit just before the blow's take_damage
var _jolt_ms := 0.0
var _jolt_sign := 1.0
var _stagger_ms := 0.0
var _stagger_len := 0.0
var _stagger_sign := 1.0


## The next take_damage is a critical or a strong hit (the camera jolts if it lands).
func heavy_hit() -> void:
	_heavy_next = true


static func cam_fx_on() -> bool:
	return not Settings.original_death_view() and not Settings.reduced_flashing()


func cam_jolt() -> void:
	if cam_fx_on():
		_jolt_ms = JOLT_MS
		_jolt_sign = -1.0 if randi() % 2 == 0 else 1.0


func cam_stagger(ms: float) -> void:
	if cam_fx_on():
		_stagger_ms = ms
		_stagger_len = ms
		_stagger_sign = -1.0 if randi() % 2 == 0 else 1.0


## This frame's camera offset (roll z, pitch x) from the jolt and the stagger; zero when neither runs or once dead.
func _cam_fx(delta: float) -> Vector3:
	var out := Vector3.ZERO
	if dead:
		_jolt_ms = 0.0
		_stagger_ms = 0.0
		return out
	if _jolt_ms > 0.0:
		_jolt_ms = maxf(_jolt_ms - delta * 1000.0, 0.0)
		var u := 1.0 - _jolt_ms / JOLT_MS          # 0 -> 1
		# a quick snap out (first 15%), then a damped settle back
		var amp := u / 0.15 if u < 0.15 else exp(-4.0 * (u - 0.15)) * cos((u - 0.15) * 9.0)
		out.z += JOLT_ROLL * _jolt_sign * amp * (1.0 - u)
	if _stagger_ms > 0.0 and _stagger_len > 0.0:
		_stagger_ms = maxf(_stagger_ms - delta * 1000.0, 0.0)
		var v := 1.0 - _stagger_ms / _stagger_len   # 0 -> 1 over the 2 s
		var env := sin(minf(v / 0.2, 1.0) * PI * 0.5) * (1.0 - smoothstep(0.55, 1.0, v))   # lurch in, hold, ease out
		out.z += STAGGER_ROLL * _stagger_sign * env * (0.75 + 0.25 * cos(v * TAU * 2.0))
		out.x -= STAGGER_PITCH * env * (0.5 + 0.5 * sin(v * TAU * 1.5))
	return out


## FRIENDLY FIRE off (the host's): `by` (a player, a bot, another machine's figure or a creature it summoned) is a
## partner or teammate of this player in a network game.
func _friend_spared(by: Node) -> bool:
	var net: Node = get_node_or_null("/root/Net") if is_inside_tree() else null
	if net == null or not net.active() or bool(net.settings.get("friendly_fire", true)):
		return false
	var me := bot_slot if bot else int(net.my_slot)
	var them := -1
	if by.get("bot") == true:
		them = int(by.get("bot_slot"))
	elif by.has_meta("summoner_slot"):
		them = int(by.get_meta("summoner_slot"))
	elif by.is_in_group("net_remote") and by.get("slot") != null:
		them = int(by.get("slot"))
	elif by.get("bot") == false and by.has_method("take_damage"):
		them = int(net.my_slot)   # this machine's own player
	return NetRules.ff_spared(net.settings, net.players, me, them)


## The combat and its missile point at each other (combat.missile, missile.combat), and RefCounted objects in a loop
## are never freed: break it with the player.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and combat != null and combat.get("missile") != null:
		combat.missile.set("combat", null)
		combat.missile = null


## The developer's invincibility (app.gd toggle_invincible, Ctrl+Shift+I in debug builds only).
static var dev_invincible := false


## Whether it counts now: never in a network game another machine hosts, where everyone's health must be real.
static func invincible_now() -> bool:
	if not dev_invincible:
		return false
	var tree := Engine.get_main_loop() as SceneTree
	var net: Node = tree.root.get_node_or_null("Net") if tree != null else null
	return net == null or not net.active() or net.is_host()


## Only the own player is invincible, never a bot (bots are player.gd bodies with `bot` set).
func is_bot_body() -> bool:
	return bot


func take_damage(n: int, by: Node, cry := true) -> void:
	var heavy := _heavy_next
	_heavy_next = false
	if stats.is_empty() or dead:
		return
	if dev_invincible and invincible_now() and n > 0 and not is_bot_body():
		return
	var lvl_ss: Node = get_tree().get_first_node_in_group("summoner") if is_inside_tree() else null
	if lvl_ss != null and n > 0:
		lvl_ss.note_strike(by, self)   # the striker's summons take this one on
	if spawn_shield_ms > 0.0 and n > 0:
		return   # shielded after a network spawn
	if n > 0 and by != null and by != self and _friend_spared(by):
		return   # FRIENDLY FIRE off, a partner's or teammate's hit
	if n > 0 and by != null and by != self:
		sprint_block_until = maxi(sprint_block_until, Time.get_ticks_msec() + randi_range(SPRINT_HIT_MS[0], SPRINT_HIT_MS[1]))
	if Difficulty.is_creature(by):
		n = Difficulty.taken(n)   # DIFFICULTY (single player; NORMAL = the original)
	stats["wounds"] = int(stats["wounds"]) - n
	hurt.emit(n, by)
	if heavy and n > 0:
		cam_jolt()
	if stats["wounds"] <= 0:
		_die()
	elif cry:
		Sound.play(Sound.hurt_id(sex()), self)   # code (0x4382C / 0x43846): a blow that doesn't kill, 91.5%
	if n > 0 and by != null and by != self and is_inside_tree():
		_net_hit_blood(by)


## In a network game a blow or arrow that landed on this body (the own player, or a host's bot) shows the hit blood on
## every machine, as a creature's: net_world.gd sends PLAYER_HURT (a bot also bleeds here). Only the blood is new; the
## hurt cry stays the code's above. A shielded or missed blow never gets here.
func _net_hit_blood(by: Node = null) -> void:
	var nw: Node = get_tree().get_first_node_in_group("net_world")
	if nw != null and nw.has_method("player_hurt"):
		nw.player_hurt(self, by)


## Back at `pos` with health and spell points full, the death fall undone; the inventory and the effects as they were
## (death ended the timed ones).
func respawn_at(pos: Vector3) -> void:
	dead = false
	lunge_running = false
	_death_s = 0.0
	_death_from = -1.0
	stats["wounds"] = int(stats.get("wounds_max", stats.get("wounds", 1)))
	stats["spell_points"] = int(stats.get("spell_points_max", stats.get("spell_points", 0)))
	stamina = 1.0   # the sprint meter and a blow's lockout don't carry over a respawn
	stamina_spent = false
	sprint_block_until = 0
	eye_units = SpecialMoves.EYE_STAND
	sneak = false   # sneak mode is on the record, so the player came back still crouched
	sneak_crouch = 0.0
	_update_hidden()
	cam.position.y = SpecialMoves.eye_metres(eye_units)
	cam.rotation = Vector3(pitch, 0, 0)
	spawn_at(pos)


## A used-up item goes to the network host's regeneration pool (net_shared.gd consumed).
func _net_consumed(it: Dictionary) -> void:
	var ns: Node = get_tree().get_first_node_in_group("net_shared") if is_inside_tree() else null
	if ns != null:
		ns.consumed(it)


## Death drops a ready spell and ends timed effects, so nothing stays stuck on the record.
func _die() -> void:
	if dev_invincible and invincible_now() and not is_bot_body():
		stats["wounds"] = maxi(1, int(stats.get("wounds_max", 1)))   # falls, lava, drowning, effects: never dies
		return
	dead = true
	lunge_running = false
	if combat != null:
		combat.drop_swing()   # the weapon at rest, not frozen mid-swing, while the body falls
	_death_s = 0.0
	_death_from = -1.0
	caster.readied = {}
	if stats.has("effects"):
		stats["effects"].clear(stats)
	stats.erase("shield")   # the Shield spell's points go with the death (a respawn starts with none)
	if not bot:
		Spells.viewer_flags = int(stats.get("flags", 0))   # the renderers' Detect flags go with the effects
	_sync_ethereal(false)
	_end_timed_states()


## A new match starts clean. Following a dedicated server to its next map, the character came with the last match's
## buffs and debuffs still running. Its timed effects end (the race bonus, permanent, stays) and so do Confusion and
## water breathing.
static func clear_timed(st: Dictionary) -> void:
	if st.get("effects") != null:
		st["effects"].clear(st)
	st.erase("confused_until")
	st.erase("shield")   # the Shield spell's points
	st.erase("water_breathing_until")
	st.erase("air_stamp")


## Confusion and water breathing are held as absolute game_ms times: death ends them (a level change moves them
## onto the next level's clock, shift_clock; a personal save drops them, personal_save.clean_record).
func _end_timed_states() -> void:
	stats.erase("confused_until")
	stats.erase("water_breathing_until")
	stats.erase("air_stamp")   # the clock restarts with the level


## Footsteps (code, 0x417C3): every 128 units from the last step point, a step sound when on the floor, the two
## feet alternating (53 / 74). Distance: the game's 3D approximation (code: 0x46022 is dist2d then the dy fold).
var _step_from := Vector3.INF
var _foot := 0


## The distance counted a lift's or platform's own travel, so a player standing still on a moving lift heard steps.
## Modern: the step point moves with the floor (walker.gd ride_moved), so only the player's own movement counts.
func _footsteps() -> void:
	if _step_from == Vector3.INF:
		_step_from = global_position
	elif ride_moved != Vector3.ZERO and not Settings.original_lift_steps():
		_step_from += ride_moved
	var d := MonsterMath.dist3d(_step_from, global_position)
	_automap_reveal(d)
	if d < Sound.FOOTSTEP_EVERY:
		return
	moved_steps += 1   # code (0x41759): before the floor test, so it counts every frame while off the floor
	if in_water and not Settings.original_swim_training():
		_step_from = global_position   # bug fix: a swimmer's point follows it, so floating still trains nothing
	if airborne or dead or not is_on_floor() or riding_id >= 0:
		return   # code (0x4175F): the point moves only on the floor, so a landing after a long jump plays a step
	_step_from = global_position
	if not sneak and not bot:   # code (0x417A4): sneaking steps are silent; the feet still alternate (0x417C8); 8-bots: the figure's
		Sound.play(Sound.footstep_id(_foot), self)
	_foot ^= 1


## The automap's reveal (code, 0x4171B): at a distance from the footstep point of at least the map's reveal step
## (0x16C25C), the 3 x 3 cells around the player are marked in the current map's mask (0x57AC2). The record and
## mask follow the level, the interior and (on L2) the height; nothing happens where the file has no map.
func _automap_reveal(d: int) -> void:
	if bot:
		return   # 8-bots: the automap is the own player's
	var lv := get_parent()
	if lv == null or not ("level_name" in lv):
		return
	var file := str(lv.level_name).to_lower() + ".bs6"
	var ints: Variant = lv.get("interiors")
	var zone: String = str(ints.zone) if ints != null and is_instance_valid(ints) else ""
	var y := Automap.y_units(global_position)
	var rec := Automap.map_for(file, zone, y)
	if rec.is_empty() or d < Automap.reveal_step(rec):
		return
	var u := Automap.units(global_position)
	Automap.reveal_at(stats, Automap.mask_key(file, zone, y), Automap.to_map(rec, u.x, u.y))


## The original's jump (code): hold the jump key on a floor to charge, release to
## leap along the facing. Standing still a full charge takes 2 s, moving 1 s; held at full for over 1 s it is
## cancelled. A spinning marker (jumper.3d) shows the predicted landing point on flat ground.
func _jump_step(delta: float) -> void:
	var held: bool = intents.get("jump", false) and not dead
	if in_water:
		_jump_extra = 0.0   # came down in water: no landing to spend it on
	# code (0x4077A): "moving" means the position changed this frame, not that a movement key is held
	var moving := Vector2(global_position.x - _jump_prev.x, global_position.z - _jump_prev.z).length() > 0.0005
	_jump_prev = global_position
	if not held:
		if _charging:
			_launch_jump(moving)
		_charging = false
		_jump_blocked = false
		_held_ms = 0.0
		_full_ms = 0.0
		_show_marker(false, moving)
		return
	if airborne or not _standing():
		if _charging:   # walked off an edge while charging: no mid-air jump on release
			_charging = false
			_jump_blocked = true
			_held_ms = 0.0
			_full_ms = 0.0
			_show_marker(false, moving)
		return
	if _jump_blocked:
		return
	_charging = true
	_held_ms += delta * 1000.0
	if _held_ms >= Jump.charge_time(moving):
		_full_ms += delta * 1000.0
		if _full_ms > Jump.CANCEL_MS and Settings.original_jump_charge():
			_charging = false   # code: cancelled; release needed
			_jump_blocked = true
	_show_marker(_charging, moving)


## On a floor with no vertical speed (code: no slope test). A short probe, not just is_on_floor(), so slopes
## and floor seams don't stop a jump.
func _standing() -> bool:
	if is_on_floor() or _held:   # held at an edge the code keeps the old floor object (0x2C7D6), so a jump starts
		return true
	if absf(velocity.y) > 0.05:
		return false
	var q := PhysicsRayQueryParameters3D.create(global_position + Vector3(0, 0.05, 0), global_position - Vector3(0, 0.15, 0), WORLD_LAYER, [get_rid()])
	return not get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _jump_stats() -> Array:
	var a: Dictionary = stats.get("attributes", {"str": 50, "spd": 50})
	var jumping := int(stats.get("skills", {}).get(JUMPING, 0))
	var v := Jump.vertical_speed(int(a["str"]), int(a["spd"]), jumping)
	var b := Jump.base_speed(int(a["spd"]), jumping)
	if stats.get("athleticism", false):   # ADV 24: horizontal x 0x136/256 (0x408F8), vertical + v/2 (0x4094B)
		b = b * 0x136 / 256
		v = v + v / 2
	var k := Spells.jumping_factor(stats)
	return [int(v * k), int(b * k)] if k > 1.0 else [v, b]


func _launch_jump(moving: bool) -> void:
	var js := _jump_stats()
	var h := Jump.launch_speed(js[1], _held_ms, moving) / 100.0
	var fwd := -global_basis.z
	fwd.y = 0.0
	var leap := fwd.normalized() * h
	# the walking movement carries into the jump (code mentions "carried-over speed"; how it combines with the charge
	# isn't decoded: assumed = the faster of the two), so a tap hops the way you're moving
	var walk := Vector3(velocity.x, 0.0, velocity.z)
	launch(js[0] / 100.0, walk if walk.length() > leap.length() else leap)
	_jump_extra = float(js[0]) * (1.0 - 1.0 / Spells.jumping_factor(stats))
	Character.train(stats, JUMPING)   # code (0x40B96): each jump launch
	Sound.play(400 if sex() == "F" else 401, self)   # code (0x40BD6): the jump grunt, 400 female / 401 male


## The Jumping spell's own share of the launch speed (units/s): it never adds landing damage.
var _jump_extra := 0.0


func _on_landed(speed: float) -> void:
	_slow_fall_said = false   # code (0x3FBE9-0x3FBFF): the message comes again on the next fall
	var dmg := Jump.fall_damage(maxf(speed - _jump_extra, 0.0))
	_jump_extra = 0.0
	if dmg > 0:
		BotStats.source = "fall"   # 8-bots: the balance harness's counts (nothing in play reads it)
		take_damage(dmg, null)
		Sound.play(431, self)   # code (0x40C79): after the landing damage


## A catapult's throw (thrown.gd): the flight's state while it runs.
var thrown: RefCounted = null


## Fly to the floor under `to` over `ms` (thrown.gd), then land.
func throw_to(to: Vector3, ms: float) -> void:
	_on_teleported()   # a throw ends a ride and a jump in progress, as the teleport does
	var q := PhysicsRayQueryParameters3D.create(to + Vector3(0, 0.1, 0), to - Vector3(0, 20, 0), WORLD_LAYER, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	var land: Vector3 = (hit["position"] as Vector3) + Vector3(0, 0.01, 0) if not hit.is_empty() else to
	thrown = Thrown.new(global_position, land, ms)
	airborne = true


func _thrown_step() -> void:
	var th: RefCounted = thrown
	if th.step(get_physics_process_delta_time()) or dead:
		thrown = null
		spawn_at(th.to)
		if not dead:
			_on_landed(Thrown.LAND_SPEED)   # a light fall: a few points and the grunt
		return
	velocity = Vector3.ZERO
	air_velocity = Vector3.ZERO
	global_position = th.current()
	airborne = true
	# The view turns in flight as on foot (the walk's turn, walker.gd), so the player can look round, aim and swing or
	# cast while thrown; the turn used to be dropped (only the walk and the ride applied it)
	yaw += float(intents.get("turn", 0.0)) * turn_speed * get_physics_process_delta_time() + float(intents.get("yaw_delta", 0.0))
	rotation = Vector3(0, yaw, 0)
	intents.erase("yaw_delta")


## Not original: after a deathmatch, team or flag game's start and each respawn the player can't be hurt and isn't seen
## (the state word's invisible bit, net_codec.gd) for SPAWN_SHIELD_MS, to ready gear and set hot keys. A swing or a
## spell cast ends it at once. At a match's start it is mandatory (the setup time, spawn_shield_locked): nothing ends
## it early, and the player can't hurt creatures or take a flag (monster.gd, net_flags.gd) until it runs out.
const SPAWN_SHIELD_MS := 10000.0   # 10 s after a respawn (the match start's is net_flow.gd SETUP_MS)
## The line names the player's own attack key (SWING WEAPON: right-click by default), since "attacking frees you"
## didn't say how to go; %s is attack_key_word().
const SPAWN_SHIELD_MSG := "You are shielded and held here for 10 seconds. %s to unshield."
const SPAWN_SHIELD_END := "Your spawn shield is gone."
var spawn_shield_ms := 0.0
var spawn_shield_locked := false
var spawn_hold_at := Vector3.INF   # the spawn spot the shield holds the body on
var shield_wait_clock := false   # a drop-in's shield before the host's clock (net_flow.gd): held


## The body stays where the shield began: no walk, jump, lunge or push moves it (turning still runs). No
## reset_physics_interpolation here ("the frame rate drops while shielded"): the spot sits a little over the floor, so
## the walk's fall moves the body every tick and the reset ran every tick, the body and its camera then drawn at the
## physics rate only (the view turning in steps). The body is back on the spot before the tick ends, so its
## interpolation runs from the spot to the spot and only the turn is smoothed.
func _hold_step() -> void:
	if spawn_hold_at == Vector3.INF:
		spawn_hold_at = global_position
	if global_position != spawn_hold_at:
		global_position = spawn_hold_at
	velocity = Vector3.ZERO
	air_velocity = Vector3.ZERO
	net_push_ms = 0.0


## `locked`: the match start's setup time; `msg` the line shown ("" = the respawn's, SPAWN_SHIELD_MSG).
## `quiet`: no line yet (a drop-in's shield waits for the host's clock first, net_flow.gd).
func start_spawn_shield(ms := SPAWN_SHIELD_MS, locked := false, msg := "", quiet := false) -> void:
	spawn_shield_ms = ms
	spawn_shield_locked = locked
	spawn_hold_at = global_position if is_inside_tree() else Vector3.INF
	lunge_running = false
	if not bot and not quiet:
		message.emit(msg if msg != "" else SPAWN_SHIELD_MSG % attack_key_word())


## The attack key (SWING WEAPON) as the help says it: "Right-click", "Left-click", "Space", "E".
static func attack_key_word() -> String:
	var Bindings: GDScript = load("res://scripts/bindings.gd")
	var keys: Array = Settings.controls().get("keys", [])
	var i: int = Bindings.ACTIONS.find("swing_weapon")
	var code := int(keys[i]) if i >= 0 and i < keys.size() else 0
	return load("res://scripts/help_text.gd").key_word(code) if code != 0 else "Attack"


## `force`: also the match start's locked shield (its own run-out). Locked, it says nothing (net_flow.gd says Fight!).
func end_spawn_shield(force := false) -> void:
	if spawn_shield_ms <= 0.0 or (spawn_shield_locked and not force):
		return
	var was_locked := spawn_shield_locked
	spawn_shield_ms = 0.0
	spawn_shield_locked = false
	shield_wait_clock = false
	if not bot and not was_locked:
		message.emit(SPAWN_SHIELD_END)


## While shielded an attack press doesn't attack. A swing, a click or a hot key that would cast the readied spell, or a
## magic item's use (use_item) is taken before combat, the missile or the caster see it: at a match start (locked) it
## does nothing; after a respawn it ends the shield, and the next press attacks. The readied spell stays ready, nothing
## is paid.
func _shield_attack_presses(i: Dictionary) -> void:
	var attack := i.has("swing")
	if i.get("use", false) and not caster.readied.is_empty():
		attack = true
		i.erase("use")
		i.erase("use_at")
	if i.has("hot_key"):
		var n := int(i["hot_key"])
		var id := int(caster.hot_keys[n]) if n >= 0 and n < caster.hot_keys.size() else 0
		var item_key: bool = id >= int(caster.KEY_ITEM_BASE)
		var it: Variant = caster.item_keys[n] if item_key else null
		if (not item_key and not caster.readied.is_empty() and int(caster.readied.get("id", -1)) == id) \
				or (item_key and caster.readied.is_empty() and it is Dictionary and int((it as Dictionary).get("type", -1)) != POTION
					and MagicItems.is_magic(it) and int(it["magic"]["spells"][1]) >= 0):
			attack = true
			i.erase("hot_key")
	i.erase("swing")
	if attack:
		shield_takes_attack()


## An attack press while shielded: true when it was taken (locked: nothing; else the shield ends).
func shield_takes_attack() -> bool:
	if spawn_shield_ms <= 0.0 or dead:
		return false
	if not spawn_shield_locked and not shield_wait_clock:
		end_spawn_shield(true)
	return true


func _spawn_shield_tick(delta: float, _i: Dictionary) -> void:
	spawn_shield_ms -= delta * 1000.0
	if spawn_shield_ms <= 0.0 or (not spawn_shield_locked and dead):
		spawn_shield_ms = maxf(spawn_shield_ms, 0.001)
		end_spawn_shield(true)


## A teleport ends any jump in progress, and a ride: the vehicle stays where it was (vehicles.gd release).
func _on_teleported() -> void:
	step_smooth = 0.0
	_smooth_xz = Vector3.INF
	if riding_id >= 0:
		if vehicles != null:
			vehicles.release(self)
		riding_id = -1
		_ride_body = null
	_charging = false
	_held_ms = 0.0
	_full_ms = 0.0
	_show_marker(false, false)
	_step_from = Vector3.INF   # a teleport isn't a step


func jump_marker_visible() -> bool:
	return _marker != null and _marker.visible


## The marker, loaded with the level (the first jump hitched on a slower PC: it was read from the disk as the jump
## key went down). A copy too small to see is drawn for a few frames, so the graphics card has its shaders ready too.
func prepare_marker() -> void:
	if _marker != null:
		return
	_marker = Data.load_glb(Data.build_dir.path_join("weapons/JUMPER.glb"))   # textured export
	if _marker == null:
		_marker = Node3D.new()
	_marker.top_level = true
	_marker.visible = false
	add_child(_marker)
	if DisplayServer.get_name() != "headless":
		_draw_marker_small()


func _draw_marker_small() -> void:
	var warm := _marker.duplicate() as Node3D
	warm.top_level = false
	warm.visible = true
	warm.scale = Vector3.ONE * 0.001
	warm.position = Vector3(0, 0, -2)
	cam.add_child(warm)
	get_tree().create_timer(1.0).timeout.connect(warm.queue_free)


func _show_marker(on: bool, moving: bool) -> void:
	if not on or bot:   # only the jumping player sees the marker (a host's bots drew theirs for it)
		if _marker:
			_marker.visible = false
		return
	prepare_marker()
	var js := _jump_stats()
	var d := Jump.marker_distance(js[1], js[0], _held_ms, moving) * 200.0 / 256.0 / 100.0   # code: x 200/256
	var fwd := -global_basis.z
	fwd.y = 0.0
	_marker_ms += get_physics_process_delta_time() * 1000.0
	_marker.global_position = marker_ground(global_position + fwd.normalized() * d) + Vector3(0, 0.5, 0)   # code: 50 units up
	_marker.rotation = Vector3(0, fposmod(_marker_ms / 2.0, 2048.0) / 2048.0 * TAU, 0)   # code: spins every 4.1 s
	_marker.visible = true


const MARKER_REACH_UP := 1.0    # port: ground up to this far over the feet counts (a ledge to jump onto)
const MARKER_REACH_DOWN := 30.0
const MARKER_ROOM := 0.5       # port: ground needs this much room over it (else it is a ceiling the probe started in)


## The jump marker sits on the ground it points at (a ledge's top, the floor below an edge), not at the feet's height.
## The code draws it at the feet's height (50 units up, flat ground assumed); Modern snaps it. `at` is the spot at the
## feet's height; with no ground under it within reach it stays there.
func marker_ground(at: Vector3) -> Vector3:
	if Settings.original_jump_charge() or not is_inside_tree():
		return at
	var sp := get_world_3d().direct_space_state
	var top := at + Vector3(0, MARKER_REACH_UP, 0)
	for k in 3:
		var hit := sp.intersect_ray(PhysicsRayQueryParameters3D.create(top, at - Vector3(0, MARKER_REACH_DOWN, 0), WORLD_LAYER, [get_rid()]))
		if hit.is_empty():
			return at
		var g: Vector3 = hit["position"]
		# ground with room over it; a face with something just over it is a ceiling the ray started in: look under it
		if sp.intersect_ray(PhysicsRayQueryParameters3D.create(g + Vector3(0, 0.05, 0), g + Vector3(0, MARKER_ROOM, 0), WORLD_LAYER, [get_rid()])).is_empty():
			return g
		top = g - Vector3(0, 0.02, 0)
	return at


## Armour at a hit location 0-5 (head, arms, chest, legs, hands, feet) from the worn piece.
func armour_at(location: int) -> int:
	return inventory.armour_at(location) if inventory else 0


## Struck at a location: the piece worn there loses rand(1..2) condition (code, 0x5540D).
func struck_at(location: int) -> void:
	if inventory == null:
		return
	var piece: Variant = inventory.piece_at(location)
	if piece != null:
		var msg: String = inventory.wear(piece, _wear_rng.randi_range(1, 2))
		if msg != "":
			message.emit(msg)


## The switch key: the ready weapon and the alternate trade places (code 0x48C9F); none = bare hands.
## To a bow (0x48C3B / 0x48C69): refused with "You have no arrows ready." when no arrows are worn, else an instant
## swap and the 2000 ms ready delay (the bow appears in one frame after it). To another weapon from a weapon: state 3
## "lower" (1000 ms), the swap, state 2 "raise" (1000 ms). To or from bare hands: instant.
func switch_weapon() -> void:
	if inventory == null:
		return
	var w: Variant = inventory.alternate
	if w != null and not inventory.can_use(w):
		message.emit(inventory.refusal(w))   # code (0x55374 -> 0x54984): the swap refuses a forbidden weapon
		return
	var k := bow_switch_k() * speed_switch_k()
	if w != null and combat.missile.is_bow(int(w["type"])):
		if not inventory.worn.has(MagicItems.Items.ARROWS) and not combat.missile.auto_wear(self, inventory):
			message.emit("You have no arrows ready.")
			return
		if Settings.original_combat_feel():
			_swap_now()
			combat.ready_delay_ms = 2000.0 * k   # code: the bow appears in one frame after the 2000 ms
			return
		if inventory.weapon == null:
			_swap_now()
			combat.ready_delay_ms = 1000.0 * k   # begin_raise adds it to the raise's 1000 ms (both by the share)
			combat.begin_raise(k)
			return
		combat.begin_lower(_swap_now, k)
		return
	if w == null or inventory.weapon == null:
		_swap_now()
		return
	var from_bow: bool = combat.missile.is_bow(int(inventory.weapon["type"]))
	combat.begin_lower(_swap_now_raising, k if from_bow else speed_switch_k())


## (not original; PVP BOWS): in a deathmatch, team or flag game (net_flow.gd pvp_bows sets this for its player and
## bots, the host's rule not original) a switch to or from a bow takes PVP_BOW_SWITCH of its 2 s, and the arrows fly
## faster and hit players harder (arrow_projectile.gd). Archers lost every bot match.
var pvp_bows := false
const PVP_BOW_SWITCH := 0.5


## The share of the 2 s a switch to or from a bow takes.
func bow_switch_k() -> float:
	return PVP_BOW_SWITCH if pvp_bows else 1.0


## Not original: Speed, Haste's included, shortens (and Slow lengthens) the weapon switch as it does the bow's reload
## (missile.gd: 1000 - 10 (Spd - 50) ms against the base 1000), never below SWITCH_K_MIN. The original's fixed times
## under ORIGINAL COMBAT FEEL.
const SWITCH_K_MIN := 0.25


func speed_switch_k() -> float:
	if Settings.original_combat_feel():
		return 1.0
	var spd := int((stats.get("attributes", {}) as Dictionary).get("spd", 50))
	return maxf((1000.0 - 10.0 * (spd - 50)) / 1000.0, SWITCH_K_MIN)


func _swap_now() -> void:
	inventory.swap_alternate()
	combat.ready_weapon(int(inventory.weapon["type"]) if inventory.weapon != null else -1)


func _swap_now_raising() -> void:
	inventory.swap_alternate()
	combat.weapon_type = int(inventory.weapon["type"]) if inventory.weapon != null else -1
	if not stats.is_empty():
		stats["weapon_type"] = combat.weapon_type


## Iron (assumed: the starting material isn't decoded); the amulet is an inert placeholder until magic items.
const GEAR := {"helm": 24, "helmet": 24, "leather cuirass": 25, "cuirass": 25, "short sword": 1, "dagger": 0,
	"arrows": 22}


func _starting_gear(names: Array) -> void:
	const Items := preload("res://scripts/items.gd")
	for n in names:
		var key := str(n).to_lower()
		if GEAR.has(key):
			var it := Items.make(GEAR[key], 0, 0)
			if GEAR[key] == 22:
				it["qty"] = 12   # assumed: the recorded quiver count isn't known
			inventory.add(it)
		else:
			inventory.add({"type": -1, "name": str(n).capitalize(), "material": 0, "condition": 1, "max_condition": 1,
				"weight_half": 1, "qty": 1, "flags": 0, "digit": 0, "uid": Items.uid()})


## Keep combat's weapon in step with the inventory's ready weapon (after it's put away, dropped or broken).
func sync_weapon() -> void:
	if inventory == null:
		return
	var want := int(inventory.weapon["type"]) if inventory.weapon != null else -1
	if combat.weapon_type != want:
		combat.ready_weapon(want)


## Timed spell effects (active_effects.gd) run on the game clock; damage over time can kill.
func _spell_effects() -> void:
	if not stats.has("effects"):
		_update_walk_speed()
		return
	stats["effects"].last_dot_by = 0
	var lost: int = stats["effects"].tick(stats, int(game_ms))
	if lost > 0:
		# Poison and continuous damage are the caster's blows, so a death from them is their kill
		var by_id: int = stats["effects"].last_dot_by
		var by: Object = instance_from_id(by_id) if by_id != 0 and is_instance_id_valid(by_id) else null
		hurt.emit(lost, by as Node if by != self else null)
		if int(stats["wounds"]) <= 0:
			_die()
	_effect_consumers()


## What the effect flags do to the body each frame:
## - Slow Fall (0x3FBC2): the fall speed is held at 60 units/s, with "Slowfalling active." when it first holds
## - Running (not in GAME.EXE): Spells.running_factor on the walk speed
## - Etherealness (0x2C2BF): no collision with other actors either way
## - the renderers' Detect flags (Spells.viewer_flags).
var _slow_fall_said := false
var _ethereal_with: Array = []


## Worn magic items (magic_items.gd), each frame of world time (now_ms = game_ms):
## - APP (0x5370A -> 0x293EF): every worn magic item's skill bonuses added to the skills (tracked, so they leave with
##   the item)
## - ADV (0x53842): the character's own struct merged with every worn item's, written to the stat keys
## - the drain (0x5370A): a worn item with a worn spell spends a charge when now - its drain clock > 60 000 ms; the
##   clock starts at 0 and equip doesn't reset it (kept quirk)
## - consumers: regenerate health / spell points +1 per 5 s (0x40C9A, called from 0x13213 once per 5 s), the
##   spell-point multiplier (0x28F86: max = base x multiplier / 256), acute hearing (Sound's range). (not original): in
##   a deathmatch, team or flag game (net_flow.gd begin_match sets this for its player and bots, the host's MAGIC REGEN
##   rule not original) a character with a spellbook gets PVP_SP_PER_S of its maximum spell points back each second;
##   casters ran dry and lost every match.
var pvp_sp_regen := false
const PVP_SP_PER_S := 0.01
var _pvp_sp_ms := -1.0
var _pvp_sp_acc := 0.0


## In a deathmatch, team or flag game (net_flow.gd pvp_rules sets this, the host's rule not original) the Shield
## spell's soak (stats "shield", Spells.shield_absorb, as a creature's blow meets it: 0x42621) also takes another
## player's or bot's melee blow, and a cast tops the soak up to at most PVP_SHIELD_CAP x its magnitude
## (spell_projectile.gd affect). The original applies a player's blow straight (U2UAttack 0x616D7 -> 0x42E2F, no soak);
## an arrow is never soaked (0x4A127 never reads it), here neither.
var pvp_shield := false
const PVP_SHIELD_CAP := 2


## A player's or bot's melee blow of `n` on this body: what is left after the Shield soak (0: soaked whole, nothing
## more happens, as under a creature's blow).
func pvp_soak(n: int) -> int:
	if not pvp_shield or n <= 0 or stats.is_empty():
		return n
	return Spells.shield_absorb(stats, n)


## A player's or bot's melee blow that lands on this body while its Fire Shield is up burns the attacker too, the same
## damage less the attacker's armour at a rolled hit location; the burn is this body's blow (the kill credit). Sent to
## a figure, it travels as a blow without a hit location, so it never meets a Shield or burns back in turn.
func fire_shield_burn(n: int, attacker: Node) -> void:
	if not pvp_shield or dead or n <= 0 or attacker == null or not is_instance_valid(attacker) or attacker == self:
		return
	if not int(stats.get("flags", 0)) & Spells.F_FIRE_SHIELD or bool(attacker.get("dead")):
		return
	var loc := preload("res://scripts/items.gd").hit_location(randi_range(0, 99))
	var armour: int = int(attacker.armour_at(loc)) if attacker.has_method("armour_at") else 0
	var back := maxi(n - armour, 0)
	if back > 0:
		BotStats.source = "fire_shield"
		attacker.take_damage(back, self)


## (not original; PVP MAGIC): in PvP the frailest characters start with at least PVP_MIN_WOUNDS (the Sorcerer's 55 and
## the Mage's 60 rise to it), still the lowest of all (Bard, Nightblade, Spellsword: 65).
const PVP_MIN_WOUNDS := 64


func pvp_health_floor() -> void:
	if stats.is_empty():
		return
	var mx := int(stats.get("wounds_max", 0))
	if mx > 0 and mx < PVP_MIN_WOUNDS:
		stats["wounds"] = int(stats.get("wounds", mx)) + PVP_MIN_WOUNDS - mx
		stats["wounds_max"] = PVP_MIN_WOUNDS


func _pvp_spell_regen(now_ms: float) -> void:
	if not pvp_sp_regen or caster == null or (caster.book as Dictionary).is_empty() or bool(dead):
		_pvp_sp_ms = now_ms
		return
	var dt := clampf(now_ms - _pvp_sp_ms, 0.0, 1000.0) if _pvp_sp_ms >= 0.0 else 0.0
	_pvp_sp_ms = now_ms
	var mx := int(stats.get("spell_points_max", 0))
	if mx <= 0:
		return
	_pvp_sp_acc += float(mx) * PVP_SP_PER_S * dt / 1000.0
	var whole := int(_pvp_sp_acc)
	if whole > 0:
		_pvp_sp_acc -= whole
		stats["spell_points"] = mini(int(stats["spell_points"]) + whole, mx)


func worn_tick(now_ms: float) -> void:
	if inventory == null or stats.is_empty():
		return
	_pvp_spell_regen(now_ms)
	worn_refresh()
	for it: Variant in _worn_magic_list():
		var m: Dictionary = it["magic"]
		if int(m["spells"][0]) < 0:
			continue
		# code (0x537AA, ja): an unsigned compare, so a drain clock ahead of the clock (a new level's clock restarts)
		# counts as elapsed: a charge and a restart, never a stall
		if now_ms < float(m["drain_ms"]) or now_ms - float(m["drain_ms"]) > DRAIN_MS:
			m["drain_ms"] = now_ms
			_say_charge(MagicItems.spend_charge(inventory, it, 0))
	var crossed := int(now_ms / REGEN_MS) != int(_regen_ms / REGEN_MS)   # code: the clock entering a new 5 s
	_regen_ms = now_ms
	if crossed:
		training_tick()
		if stats.get("regen_health", false):
			stats["wounds"] = mini(int(stats["wounds"]) + 1, int(stats.get("wounds_max", stats["wounds"])))
		if stats.get("regen_sp", false):
			stats["spell_points"] = mini(int(stats["spell_points"]) + 1, int(stats.get("spell_points_max", stats["spell_points"])))


## The worn set rarely changes, so APP / ADV / the multiplier are rebuilt only when it (or the character's own struct)
## does; the per-frame part is worn_tick's drain and regeneration checks. The inventory screen calls this too: the game
## is paused under it, and a limit from boots already taken off stayed on until it was closed.
func worn_refresh() -> void:
	if inventory == null or stats.is_empty():
		return
	var worn_magic := _worn_magic_list()
	var sig := [Advantages.own(stats).hash(), _race_trait_on(), int(stats.get("race", -1))]
	for it: Variant in worn_magic:
		sig.append(int(it.get("uid", 0)))
	if sig != _worn_sig:
		_worn_sig = sig
		_rebuild_worn()


var _worn_sig: Array = []


## The 5 s tick's training part (0x40C9A, in its order): Stealth +1 when sneaking and the player moved in the window
## (0x40CD8); the hidden flag (0x40D87); Swimming +1 in water after moving (0x40D00). The regeneration follows in
## worn_tick; the moved count restarts (0x40D5E). The window runs whether or not sneak is on (the flag is read here).
func training_tick() -> void:
	if sneak and moved_steps > 0:
		Character.train(stats, STEALTH)
	_update_hidden()
	if _water() and moved_steps > 0:
		Character.train(stats, SWIMMING)
	moved_last_window = moved_steps
	moved_steps = 0


## code [0x16FFAF]: the player is in water (the water test; test_water stays as the tests' override).
func _water() -> bool:
	return in_water or test_water


## code (0x40D87), with the original's compare as it runs (see `hidden`).
func _update_hidden() -> void:
	hidden = sneak


# --- Stealth (rule: bug fixes by default; the notice check is monster_ai.gd _noticed) -------------------------------
var lighting: Node = null   # the level's level_lighting.gd (set by the level), for the light at the player


## Sneaking and moving at half the walking speed or less this frame (the manual's rule for Stealth: at most half
## speed; sneak mode halves the speed, 0x3F59D, so standing or sneaking qualifies; a jump or a push faster does not).
func stealthy() -> bool:
	return sneak and Vector2(velocity.x, velocity.z).length() <= walk_speed * 0.5 + 0.001


## The shade level at the player (0-31) by the original's light model, the lantern included when lit (port design,
## level_lighting.gd shade_at). Without the level's lighting (test rooms): 31 with the lantern lit, else 0.
func illumination() -> int:
	if lighting != null and is_instance_valid(lighting):
		return lighting.shade_at(global_position * 100.0, lantern)
	return 31 if lantern else 0


## The backstab's attacker level.
func character_level() -> int:
	var cl := int(stats.get("class_level", 0))
	if cl > 0:
		return cl
	var lv := get_parent()
	if lv != null and lv.has_method("play_number"):
		return maxi(int(lv.play_number()), 1)
	return 1


## The worn armour's weight in kg (the six armour slots, 0xEFD56; weight_half is in half kg).
func worn_armour_kg() -> int:
	if inventory == null:
		return 0
	var w := 0
	for slot: int in Inventory.Items.ARMOUR_SLOTS:
		var it: Variant = inventory.worn.get(slot)
		if it is Dictionary:
			w += int(it.get("weight_half", 0))
	return w / 2


## The walking speed this frame: halved while sneaking (code: sar 1 of the speeds at 0x3F5A6 / 0x3F79B / 0x3F8BE /
## 0x3F9C0 / 0x41CC8). Water halves again in the code (0x3F5CF).
func move_speed() -> float:
	var w := walk_speed
	# Bare hands (no weapon, no ready spell) move as holstered; punching still works
	var bare: bool = combat != null and combat.weapon_type < 0 and caster != null and caster.readied.is_empty() \
		and not Settings.original_bare_speed()
	if (holstered or bare) and riding_id < 0 and not swimming and (sprinting or Time.get_ticks_msec() >= sprint_block_until):
		# a blow's 2-5 s walk lockout holds the holstered bonus off too
		w *= SPRINT_FACTOR if sprinting else HOLSTER_FACTOR
	return w * 0.5 if sneak else w


## HOLSTER (a tap) and SPRINT (held, moving forward) for this frame's intents.
func _holster_step(i: Dictionary) -> void:
	if dead:
		sprinting = false
		return
	if i.get("holster", false) and not combat.putting_away():
		sprint_drew = false   # a HOLSTER tap decides for itself
		if holstered:
			draw()
		else:
			holster()
	var mv: Vector2 = i.get("move", Vector2.ZERO)
	var want: bool = i.get("sprint", false) and mv.y > 0.0 and riding_id < 0 and not swimming and not sneak \
		and not lunge_running and (not combat.busy() or combat.putting_away()) and Time.get_ticks_msec() >= sprint_block_until \
		and not stamina_spent
	if want and not holstered and holster():
		sprint_drew = true
	var was := sprinting
	sprinting = want and holstered
	_stamina_step(get_physics_process_delta_time())
	if was and not sprinting and sprint_drew and not dead:
		sprint_drew = false   # ready the weapon again at the usual readying speed (the switch's raise)
		draw()


## Sprinting drains a full meter in 5 s at Endurance 20 or less up to 10 s at 100 or more; empty, the sprint stops and
## can't start again until the meter is back to STAMINA_GATE. One second after sprinting stops it refills, a full
## refill taking 10 s at Running 5 down to 6 s at Running 100 (linear between). Sprinting trains Running (skill 7) by
## one experience every RUN_TRAIN_MS sprinted (Character.train, as the code's other skill uses). A blow's walk lockout
## (sprint_block_until) is apart: the meter refills through it.
const RUNNING := 7
const STAMINA_GATE := 0.25
const STAMINA_PAUSE_MS := 1000.0
const RUN_TRAIN_MS := 5000.0
var stamina := 1.0
var stamina_spent := false      # emptied: no sprint until the meter is back to STAMINA_GATE
var _stamina_rest_ms := 0.0
var _run_train_ms := 0.0


## Seconds a full meter lasts sprinting at Endurance `end`.
static func sprint_seconds(end: int) -> float:
	return lerpf(5.0, 10.0, clampf((end - 20) / 80.0, 0.0, 1.0))


## Seconds for an empty meter to refill at Running `running`.
static func refill_seconds(running: int) -> float:
	return lerpf(10.0, 6.0, clampf((running - 5) / 95.0, 0.0, 1.0))


func _stamina_step(dt: float) -> void:
	if sprinting:
		_stamina_rest_ms = 0.0
		stamina -= dt / sprint_seconds(int(stats.get("attributes", {}).get("end", 50)))
		_run_train_ms += dt * 1000.0
		if _run_train_ms >= RUN_TRAIN_MS:
			_run_train_ms -= RUN_TRAIN_MS
			Character.train(stats, RUNNING)
		if stamina <= 0.0:
			stamina = 0.0
			stamina_spent = true
			sprinting = false   # back to the holstered walk (the release below draws a weapon SPRINT put away)
		return
	_stamina_rest_ms += dt * 1000.0
	if _stamina_rest_ms >= STAMINA_PAUSE_MS and stamina < 1.0:
		stamina = minf(stamina + dt / refill_seconds(int(stats.get("skills", {}).get(RUNNING, 0))), 1.0)
	if stamina_spent and stamina >= STAMINA_GATE:
		stamina_spent = false


## Put the weapon away: a ready spell goes back with its cost (as cancel(), whatever SPELL CANCEL says); a
## swing in progress finishes first (false then).
func holster() -> bool:
	if combat.busy():
		return false
	caster.cancel()   # the cast hand has no lowering art: it goes down at once
	holstered = true
	if combat.weapon_type >= 0:
		combat.begin_put_away()   # a quick lower (the switch's state 3 at PUT_AWAY_MS), then hidden; bows too
	return true


## Draw again from holstered: a weapon (melee or bow) comes up with the switch's raise, from lowered; bare
## hands show nothing until a punch.
func draw() -> void:
	holstered = false
	if combat.weapon_type >= 0:
		combat.begin_raise()


## Forward / sideways / back from Speed, athleticism (ADV 24, 0x3F535) and the map's letter; Running (modern effects)
## multiplies them all.
func _update_walk_speed() -> void:
	var original := Settings.original_walk_speed()
	var sp := MoveSpeed.speeds(int(stats.get("attributes", {}).get("spd", 50)), MoveSpeed.letter(),
		bool(stats.get("athleticism", false)), original)
	walk_speed = float(sp["forward"]) * Spells.running_factor(stats)
	side_factor = float(sp["side"]) / float(sp["forward"])
	back_factor = float(sp["back"]) / float(sp["forward"])
	normalise_diagonal = not original


## The race's element trait (Advantages.RACE_TRAITS) counts in single player and co-op, never in a deathmatch, team or
## flag game.
func _race_trait_on() -> bool:
	return not Settings.original_race_traits() and not Combat.pvp_game(self)


## APP, ADV and the spell-point multiplier from the worn set (see worn_tick).
func _rebuild_worn() -> void:
	var adv := Advantages.own(stats).duplicate()
	var app := {}
	for it: Variant in inventory.worn.values():
		if not MagicItems.is_magic(it):
			continue
		var m: Dictionary = it["magic"]
		for k: Variant in m["app"]:
			app[int(k)] = int(app.get(int(k), 0)) + int(m["app"][k])
		Advantages.merge(adv, Advantages.from_codes(m["adv"]))
	if MagicItems.is_magic(inventory.weapon):   # a ready weapon is worn too (flag 0x20)
		var m: Dictionary = inventory.weapon["magic"]
		for k: Variant in m["app"]:
			app[int(k)] = int(app.get(int(k), 0)) + int(m["app"][k])
		Advantages.merge(adv, Advantages.from_codes(m["adv"]))
	_apply_app(app)
	if _race_trait_on():
		Advantages.add_race_trait(adv, int(stats.get("race", -1)))   # the race's element trait
	Advantages.write_stats(stats, adv)
	Sound.acute_hearing = bool(adv.get("acute_hearing", false))
	# the multiplier: while a worn item lowers it, max = base x multiplier / own; otherwise the max is the
	# character's own (and the base follows it, so other changes to the max stay)
	var own_mult := maxi(int(Advantages.own(stats).get("sp_mult", 0x100)), 1)
	var scaled := bool(stats.get("sp_scaled", false))   # kept in the stats, so it survives a level change
	if int(adv["sp_mult"]) == own_mult:
		if scaled:
			stats["spell_points_max"] = int(stats.get("spell_points_base", stats.get("spell_points_max", 0)))
			stats["sp_scaled"] = false
		stats["spell_points_base"] = int(stats.get("spell_points_max", 0))
	else:
		if not scaled:
			stats["spell_points_base"] = int(stats.get("spell_points_max", 0))
			stats["sp_scaled"] = true
		stats["spell_points_max"] = int(stats["spell_points_base"]) * int(adv["sp_mult"]) / own_mult
		stats["spell_points"] = mini(int(stats.get("spell_points", 0)), int(stats["spell_points_max"]))


const DRAIN_MS := 60000.0   # code (0x537AA): 0xEA60
const REGEN_MS := 5000.0    # code (0x13213): once per 5000 ms of the clock
var _regen_ms := 0.0


func _worn_magic_list() -> Array:
	var out := []
	for it: Variant in inventory.worn.values():
		if MagicItems.is_magic(it):
			out.append(it)
	if MagicItems.is_magic(inventory.weapon):
		out.append(inventory.weapon)
	return out


## Skill bonuses from worn items, added on top of whatever else changed the skills (tracked like the spell
## bonuses in active_effects.gd, so each source only takes back its own).
func _apply_app(app: Dictionary) -> void:
	var skills: Dictionary = stats.get("skills", {})
	stats["skills"] = skills
	# the tracker travels with the stats (a new level's player carries the same stats, already holding the bonus; a
	# tracker on the node started empty and added it again)
	if not stats.has("app_applied"):
		stats["app_applied"] = {}
	var _app_applied: Dictionary = stats["app_applied"]
	var keys := _app_applied.keys()
	for k: Variant in app:
		if not keys.has(k):
			keys.append(k)
	for k: Variant in keys:
		var base := int(skills.get(k, 0)) - int(_app_applied.get(k, 0))
		skills[k] = base + int(app.get(k, 0))
		if app.has(k):
			_app_applied[k] = int(app[k])
		else:
			_app_applied.erase(k)


## A spent charge's message, and bare hands if the ready weapon just went.
func _say_charge(said: String) -> void:
	if said != "":
		message.emit(said)
	sync_weapon()


func _on_equip(item: Dictionary, old: Variant) -> void:
	if MagicItems.is_magic(old) and int(old["magic"]["spells"][0]) >= 0:
		_drop_link(old)
	if not MagicItems.is_magic(item) or int(item["magic"]["spells"][0]) < 0:
		return
	var e: Variant = caster.apply_item_spell(int(item["magic"]["spells"][0]))
	item["magic"]["effect"] = e
	_say_charge(MagicItems.spend_charge(inventory, item, 1))
	if not inventory.carries(item):
		_drop_link(item)


## Takes back only this item's share: a new effect entry goes; an entry the item's spell extended (the same spell
## already running, 0x295A0) loses just the time the item added.
func _drop_link(it: Dictionary) -> void:
	var link: Variant = it["magic"].get("effect")
	it["magic"]["effect"] = null
	if not (link is Dictionary) or not stats.has("effects"):
		return
	var e: Variant = link.get("entry")
	if not (e is Dictionary):
		return
	if link.get("new", true):
		stats["effects"].remove(e)
	else:
		e["expires"] = int(e["expires"]) - int(link.get("added_ms", 0))
	stats["effects"].tick(stats, int(game_ms))


func _effect_consumers() -> void:
	var f := int(stats.get("flags", 0))
	if not bot:
		Spells.viewer_flags = f
	max_fall = Spells.SLOW_FALL_CAP / 100.0 if f & Spells.F_SLOW_FALL else PC.MAX_FALL
	_update_walk_speed()
	_sync_ethereal(f & Spells.F_ETHEREAL != 0)
	update_cloak(get_physics_process_delta_time() * 1000.0)


## Chameleon / Shadow (stealth.gd): the cloak at the body's middle (half the 90-unit height), the lantern at the eye
## when lit (the switch, whatever the atmosphere draws). Every physics frame.
func update_cloak(delta_ms: float) -> int:
	var under: bool = lighting != null and is_instance_valid(lighting) and bool(lighting.get("underwater"))
	var lamp: Variant = null
	if lantern and not under:
		lamp = (global_position + Vector3(0, PC.EYE_HEIGHT, 0)) * 100.0
	return Stealth.update(self, stats, delta_ms, global_position + Vector3(0, PC.HEIGHT * 0.5, 0), PC.RADIUS, lighting,
		lamp, Spells.original_effects(), not dead)


## A landed blow (melee or arrow) or a harmful spell released: no Chameleon / Shadow cloak for 3 s.
func reveal_cloak() -> void:
	Stealth.reveal(stats)


func _on_fall_capped() -> void:
	if not _slow_fall_said:
		_slow_fall_said = true
		message.emit(Spells.SLOW_FALL_MSG)


func _sync_ethereal(on: bool) -> void:
	if not on and _ethereal_with.is_empty():
		return
	var want: Array = []
	if on:
		for a: Node in get_tree().get_nodes_in_group("actors"):
			if a != self and a is PhysicsBody3D:
				want.append(a)
	prune_exceptions()   # an actor deleted while excepted (a load, a creature gone) leaves nothing stale
	for a: Variant in _ethereal_with:
		if is_instance_valid(a) and not want.has(a):
			stop_passing(a)
			_unpass(a, self)
	for a: Node in want:
		if not _ethereal_with.has(a):
			pass_through(a)
			_pass(a, self)
	_ethereal_with = want


## The other side of an exception: a walker keeps it with pass_through (pruned when this one is deleted), any other
## body plainly.
static func _pass(a: Node, b: PhysicsBody3D) -> void:
	if a.has_method("pass_through"):
		a.pass_through(b)
	else:
		(a as PhysicsBody3D).add_collision_exception_with(b)


static func _unpass(a: Node, b: PhysicsBody3D) -> void:
	if a.has_method("stop_passing"):
		a.stop_passing(b)
	else:
		(a as PhysicsBody3D).remove_collision_exception_with(b)


## The player's Invisibility ends when the player attacks or casts at a monster (a melee hit that lands, a harmful
## spell released, an arrow fired). Port simplification (labelled): any harmful spell released ends it, whether or not
## it reaches a monster. Nothing in original mode (GAME.EXE never ends it).
func break_invisibility() -> void:
	reveal_cloak()   # the same blows and spells reveal a Chameleon / Shadow bearer for 3 s
	if Spells.original_effects() or not stats.has("effects") or not int(stats.get("flags", 0)) & Spells.F_INVISIBILITY:
		return
	stats["effects"].remove_flagged(Spells.F_INVISIBILITY)
	stats["effects"].tick(stats, int(game_ms))


## Confusion (until +0x30B; code): only movement is scrambled. On frames where a bit of the frame counter f is set, a
## move direction turns by k x 45 degrees: forward on bit 0x10 with k = (f >> 4) & 7; back on 0x20 with (f >> 2) & 7;
## strafing right on bit 8 with (f >> 3) & 7, strafing left when bit 8 is clear with (f >> 4) & 7 (which strafe goes
## with the set bit is a assumed). Turning is untouched.
static func confused_move(move: Vector2, f: int) -> Vector2:
	var out := Vector2.ZERO
	var parts := [[Vector2(0, maxf(move.y, 0.0)), 0x10, (f >> 4) & 7, false],
		[Vector2(0, minf(move.y, 0.0)), 0x20, (f >> 2) & 7, false],
		[Vector2(maxf(move.x, 0.0), 0), 8, (f >> 3) & 7, false],
		[Vector2(minf(move.x, 0.0), 0), 8, (f >> 4) & 7, true]]
	for pt: Array in parts:
		var v: Vector2 = pt[0]
		if v == Vector2.ZERO:
			continue
		var bit_set := f & int(pt[1]) != 0
		if bit_set != bool(pt[3]):
			v = v.rotated(-int(pt[2]) * PI / 4.0)   # move space: y forward, x right; clockwise turns
		out += v
	return out


# --- vehicles (vehicles.gd) -----------------------------------------------------------------------------------------

## The ridden vehicle's entry (vehicles.gd), {} when not riding.
func riding() -> Dictionary:
	return vehicles.entry(riding_id) if vehicles != null and riding_id >= 0 else {}


## Boarding (vehicles.gd board): the feet go under the vehicle's origin (the code's object := origin), any jump or
## fall ends (0x16FFAD := 0).
func begin_ride(id: int, feet: Vector3, view_yaw: float) -> void:
	_on_teleported()   # a charging jump is dropped (before the ride is set: a teleport ends a ride)
	riding_id = id
	_ride_body = null   # walker's mover carry: the floor before boarding is no floor now
	global_position = feet
	yaw = view_yaw
	rotation = Vector3(0, yaw, 0)
	velocity = Vector3.ZERO
	airborne = false
	air_velocity = Vector3.ZERO
	_launch_vy = 0.0
	_was_falling = false
	floor_body = null
	reset_physics_interpolation()


## Getting off (vehicles.gd get_off): the player isn't moved by the code, and the next move's floor probe (from 30
## above the object, 0x2C5AA) finds the vehicle's own floor (a boat's seat, the basket floor), so the player stands in
## it. With no floor there the player falls from where the feet were.
func end_ride(object_pos: Vector3, _body: Object) -> void:
	riding_id = -1
	_ride_body = null
	var feet := object_pos - Vector3(0, Water.OBJECT_OVER_FEET, 0)
	var q := PhysicsRayQueryParameters3D.create(object_pos + Vector3(0, vehicles.OFF_PROBE if vehicles else 0.30, 0),
		feet - Vector3(0, 0.05, 0), WORLD_LAYER, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		feet = (hit["position"] as Vector3) + Vector3(0, 0.01, 0)
	global_position = feet
	velocity = Vector3.ZERO
	_was_falling = false
	_floor_static = false   # collide once before idling: the contacts are the old floor's
	reset_physics_interpolation()


## One frame of a ride (code 0x3FDA0 with a ride pointer set), instead of walker._walk: no gravity (0x3FC92) and no
## floor (0x2C354). TURN keys and the mouse turn the view only. A boat: LEFT / RIGHT turn it with the view at half the
## turn rate (0x3F1FC) and don't strafe (0x3F87B); forward / back go along its course (0x3F6A6) at walking speed. The
## balloon: half speed forward and sideways (0x3F5C6), MOVE UP / DOWN at 160 units/s (0x3FF8D), down only above the
## water (0x3FFD0; with no floor object, always so while riding) fractions carried. The whole move is refused when the
## vehicle's spheres or the rider's body meet something (vehicles.gd blocked), and a refused boat move undoes that
## frame's boat turn (0x4037B). The vehicle then follows (0x4DAA1 / 0x4DB30).
func _ride_step(delta: float) -> void:
	var e := riding()
	if e.is_empty():
		riding_id = -1
		return
	var i := intents
	var boat: bool = e["kind"] == "boat"
	var rate := float(stats.get("turn_rate", Settings.TURN_RATE_DEFAULT)) / 128.0
	var mv: Vector2 = i.get("move", Vector2.ZERO)
	var bt := 0.0
	if boat:
		bt = -mv.x * turn_speed * rate * vehicles.BOAT_TURN * delta
		mv.x = 0.0
	yaw += float(i.get("turn", 0.0)) * turn_speed * delta + float(i.get("yaw_delta", 0.0)) + bt
	var vyaw: float = float(e["yaw"]) + bt
	var dir := Basis(Vector3.UP, vyaw if boat else yaw) * Vector3(mv.x, 0.0, -mv.y)
	if dir.length() > 1.0:
		dir = dir.normalized()
	var step: Vector3 = dir * walk_speed * (1.0 if boat else float(vehicles.BALLOON_SPEED)) * delta
	if forced_velocity != Vector3.ZERO:
		step = forced_velocity * delta   # a lunge (special moves aren't gated by a ride: 0x41239)
		forced_velocity = Vector3.ZERO
	var obj := global_position + Vector3(0, Water.OBJECT_OVER_FEET, 0)
	if not boat:
		var v := float(i.get("vertical", 0.0))
		if v > 0.0:
			step.y = vehicles.CLIMB * delta
		elif v < 0.0 and (Water.level == Water.NONE or obj.y > Water.surface_y(Water.level)):
			step.y = -vehicles.CLIMB * delta
	if step != Vector3.ZERO or bt != 0.0:
		# ORIGINAL VEHICLES judges a move that starts touching by one original frame of it (vehicles.gd blocked): the
		# frame's time, cut by the frame splitter (0x3FCF0) when the forward step reaches 15 units; the turn runs on
		# the first sub-step (0x3F1DD), so it is cut the same way
		var k: float = vehicles.ORIGINAL_FRAME_S / maxf(delta, 0.0001)
		var per_frame: float = walk_speed * (1.0 if boat else float(vehicles.BALLOON_SPEED)) * vehicles.ORIGINAL_FRAME_S
		if per_frame >= vehicles.SUBSTEP:
			k *= vehicles.SUBSTEP / per_frame
		k = maxf(k, 1.0)
		# the turn at the code's speed (turn rate x 3 units of 2048 a second) rather than the port's turn_speed
		var kt: float = k
		if boat:
			var port_rate: float = turn_speed * rate * vehicles.BOAT_TURN
			var code_rate: float = float(stats.get("turn_rate", Settings.TURN_RATE_DEFAULT)) * vehicles.CODE_BOAT_TURN * TAU / 2048.0
			kt = k * code_rate / maxf(port_rate, 0.0001)
		if vehicles.blocked(riding_id, obj + step, vyaw, self, obj, float(e["yaw"]), k, kt):
			yaw -= bt   # code (0x40397): the boat's turn goes back with the refused move
			vyaw = float(e["yaw"])
		else:
			global_position += step
	rotation = Vector3(0, yaw, 0)
	velocity = Vector3.ZERO
	vehicles.follow(riding_id, global_position + Vector3(0, Water.OBJECT_OVER_FEET, 0), vyaw)
	intents.erase("yaw_delta")


# --- water (water.gd) -----------------------------------------------------------------------------------------------
const Water := preload("res://scripts/water.gd")
var in_water := false             # code 0x16FFAF
var bob_phase := 0.0              # code 0x3F79D4 (carried as a fraction)
const CLIMB_CLEAR := 0.02         # port: the raised probe clears a ledge exactly at the climb height


## The water test and swimming (0x3FB10 gravity routine, 0x3FDA0 movement): in water iff the feet are FLOAT_DEPTH or
## more under the surface. Entering zeroes the fall (no landing damage), snaps to the float depth and splashes (86); an
## overweight player gets the message line. In water: no gravity, MOVE UP / DOWN at 100 units/s (Up only while deeper
## than the float depth, Down only with no floor under the feet, on play 5 only to DIVE_CAP), an overweight player
## sinks at the same speed and Up is refused; half speed plus the Swimming bonus forwards; floating at the surface the
## player climbs onto ledges up to 60 above it.
func _water_step(delta: float) -> void:
	var w := Water.level
	var was := in_water
	in_water = not dead and Water.in_water(global_position.y, w)
	swimming = in_water
	climb_height = PC.CLIMB
	swim_vy = 0.0
	if not in_water:
		return
	airborne = false   # nothing launches a body in water (the code zeroes the vertical speed each frame)
	air_velocity = Vector3.ZERO
	var heavy := Water.overweight(inventory.weight_half() if inventory != null else 0,
		int(stats.get("attributes", {}).get("str", 50)))
	if not was:
		velocity.y = 0.0
		_launch_vy = 0.0   # code (0x40374): entering clears the jump flag; a charging jump is dropped
		_charging = false
		_jump_blocked = false
		_held_ms = 0.0
		_full_ms = 0.0
		_show_marker(false, false)
		_was_falling = false
		global_position.y = Water.float_feet(w)
		Sound.play(Water.SPLASH, self)
		if heavy:
			message.emit(Water.SINK_MSG)
	var float_y := Water.float_feet(w)
	var v := float(intents.get("vertical", 0.0))
	var step := maxf(delta, 0.0001)
	if v > 0.0 and not heavy and global_position.y < float_y - 0.0005:
		swim_vy = minf(Water.VERTICAL, (float_y - global_position.y) / step)
	elif (v < 0.0 or heavy) and not is_on_floor():
		swim_vy = -Water.VERTICAL
		if Water.play == Water.DIVE_CAP_PLAY:
			swim_vy = -clampf((global_position.y - Water.deepest_feet(w)) / step, 0.0, Water.VERTICAL)
	var mv: Vector2 = intents.get("move", Vector2.ZERO)
	swim_speed = Water.swim_speed(move_speed(), int(stats.get("skills", {}).get(Water.SWIMMING, 0)), mv.y > 0.0)
	if absf(global_position.y - float_y) < 0.01:
		climb_height = maxf(Water.climb_top(w) - global_position.y + CLIMB_CLEAR, PC.CLIMB)


var air_left := -1                # half-seconds of air left with the eye under water (-1 above: no bar)


## Breath (0x1E5E8, each frame of the running game; the port's clock pauses with the inventory, so time there uses no
## air: complaints list, bug fix). The air stamp (player +0x2C0, stats "air_stamp") follows the clock while the eye is
## above the surface; under it, End x 1000 ms of air count from the stamp, and at zero the player dies at once (no
## damage ticks). Water breathing (stats "water_breathing_until" = now + 300000) is the code's overwrite of the stamp:
## the later of the two counts.
func _breath() -> void:
	if dead or stats.is_empty():
		air_left = -1
		return
	var now := int(game_ms)
	var stamp := maxi(int(stats.get("air_stamp", 0)), int(stats.get("water_breathing_until", 0)))
	if Water.level == Water.NONE:
		stats["air_stamp"] = maxi(stamp, now)
		air_left = -1   # code (0x1E5F6): no water on the level, no bar
		return
	if cam.global_position.y >= Water.surface_y(Water.level):   # as water_view.gd's test
		stats["air_stamp"] = maxi(stamp, now)
		air_left = Water.air_half_seconds(int(stats.get("attributes", {}).get("end", 50)), now, stamp) if stamp > now else -1
		return
	air_left = Water.air_half_seconds(int(stats.get("attributes", {}).get("end", 50)), now, stamp)
	if air_left <= 0:
		air_left = 0
		_die()   # code: death stamp 0x16C258 := now, the ordinary death sequence


## The bob while in water (0x3D1AE-0x3D281): the phase runs all the time; in water the eye moves -7..+1 units.
func _water_bob(delta: float) -> void:
	bob_phase = Water.bob_advance(bob_phase, delta * 1000.0 * bob_rate_scale())
	var boat: bool = riding_id >= 0 and vehicles != null and vehicles.entry(riding_id).get("kind") == "boat"
	if boat and not dead:
		cam.position.y -= eye_units / 200.0   # code (0x3D0EA): in a boat the eye is half its height over the object
	if not (in_water or boat) or dead:   # code (0x3D1B7): the bob runs in water and in a boat
		return
	cam.position.y -= Water.bob(bob_phase).x / 100.0


## Saved games (SAVEVARS +0x000 player record, the tree's player subtree): the stats dictionary as it is (every key, so
## fields added later ride along; its timed effects separately), the inventory, the book and keys, the place and view,
## the game clock (SAVEVARS +0x41F) and the timers kept on the body. A ready spell isn't saved: its cost is given back
## in the saved record (assumed, as at the level end); the running game keeps it ready.
func snapshot() -> Dictionary:
	var st := stats.duplicate()
	st.erase("effects")
	if not caster.readied.is_empty():
		var sp := int(st.get("spell_points", 0)) + int(caster.readied.get("cost", 0))
		st["spell_points"] = mini(sp, int(st.get("spell_points_max", sp)))
	var fx: Variant = stats.get("effects")
	return {"stats": st, "effects": fx.snapshot() if fx != null else {}, "inventory": inventory.snapshot(),
		"caster": caster.snapshot(), "pos": global_position, "yaw": yaw, "pitch": pitch, "game_ms": game_ms,
		"talk_cooldown_ms": talk_cooldown_ms, "weapon_cycle": weapon_cycle, "regen_ms": _regen_ms,
		"in_water": in_water, "bob_phase": bob_phase,   # the air stamp rides in stats ("air_stamp")
		"riding": riding_id}   # the ridden vehicle (code: saved as the player's child, restored by 0x3137C)


## The saved player back on this body (LoadGame 0x303FE: the player record and subtree overwrite the new player).
## The record replaced first loses its automap masks (0x43CFD -> 0x43CAA); the saved record brings its own.
func restore(d: Dictionary) -> void:
	if not stats.is_empty():
		Automap.clear(stats)
	var st: Dictionary = d.get("stats", {})
	if st.is_empty():
		return
	var masks: Variant = st.get("automap")
	Automap.clear(st)
	if masks is Dictionary:
		st["automap"] = masks
	stats = st
	var fx: RefCounted = load("res://scripts/active_effects.gd").new()
	fx.restore(d.get("effects", {}))
	st["effects"] = fx
	inventory = Inventory.from_snapshot(d.get("inventory", {}))
	caster.restore(d.get("caster", {}))
	weapon_cycle = d.get("weapon_cycle", weapon_cycle)
	game_ms = float(d.get("game_ms", 0.0))
	_regen_ms = float(d.get("regen_ms", game_ms))
	talk_cooldown_ms = float(d.get("talk_cooldown_ms", 0.0))
	dead = false
	velocity = Vector3.ZERO
	airborne = false
	air_velocity = Vector3.ZERO
	_step_from = Vector3.INF
	in_water = bool(d.get("in_water", false))   # a save made under water loads there (no entering snap or splash)
	swimming = in_water
	bob_phase = float(d.get("bob_phase", 0.0))
	yaw = float(d.get("yaw", yaw))
	pitch = float(d.get("pitch", pitch))
	# The body and the eye take the saved heading and pitch here, before the interpolation reset, not on the next
	# physics frame (that frame turned the view from the level's free-fly heading under the project's physics
	# interpolation)
	rotation = Vector3(0, yaw, 0)
	if cam != null:
		cam.rotation = Vector3(pitch, 0, 0)
	if d.get("pos") is Vector3:
		global_position = d["pos"]
	reset_physics_interpolation()
	riding_id = int(d.get("riding", -1))   # the ride comes back; the vehicles are restored first
	var ride := riding()
	if ride.is_empty():
		riding_id = -1
	else:
		ride["rider"] = self
	sync_weapon()
	_worn_sig = []
	_effect_consumers()


## Leaving the level: a ready spell is dropped with its cost given back (0x289AF). The timed effects go on with their
## bonuses (code: after the sheet 0x26B20 walks the player's children with 0x26812 and re-links each active effect,
## kind 0x42, instead of deleting it; their expiry runs on the master clock, which no level load resets superseded).
## The next level's player moves their times onto its own clock (shift_clock).
func end_level() -> void:
	caster.cancel()


## The times held on game_ms (the effects' expiry and damage-over-time stamps, Confusion, water breathing, the air
## stamp) moved by `by_ms`: the advance carries them from the old level's clock to the next level's, so each keeps
## the time it had left. Permanent effects have no time.
func shift_clock(by_ms: int) -> void:
	if stats.has("effects"):
		stats["effects"].shift(by_ms)
	for k: String in ["confused_until", "water_breathing_until", "air_stamp"]:
		if stats.has(k):
			stats[k] = int(stats[k]) + by_ms
