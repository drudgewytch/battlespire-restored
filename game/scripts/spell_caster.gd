extends RefCounted
## The player's casting as GAME.EXE runs it (; addresses are GAME.EXE linear addresses, numbers code unless marked
## assumed):
## - A hot key F1-F8 holds a spell id (player +0x1FE[8]). With nothing ready and no cast animation playing
##   (0x2A960) it readies that book spell (0x27AEB): refused while ethereal, refused when the spell points are
##   short (no failure roll), else the cost is paid. A caster-only spell takes effect at once instead.
## - With a spell ready, its own hot key or the left mouse button releases it (0x423A0 -> 0x411F8); any other
##   hot key does nothing. A touch spell instead makes the click a select: a creature picked under the crosshair
##   gets it (0x4CF6D -> 0x27CE5); anything else leaves it ready. Other spells launch a projectile (0x274BE).
## - Casting trains the school skill: +1 experience (0x1E4FB adds to the skill's counter, capped at 20000).
## - The hand: CASTnn frame 0 while a spell is ready, then the whole animation once (0x2A698). nn is the element
##   of the last spell cast (0x2A808 sets it only on a cast), so a ready spell shows the previous one's hand.

const Spells := preload("res://scripts/spells.gd")
const ActiveEffects := preload("res://scripts/active_effects.gd")
const Character := preload("res://scripts/character.gd")
const Projectile := preload("res://scripts/spell_projectile.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const MonsterMath := preload("res://scripts/monster_math.gd")
const Settings := preload("res://scripts/settings.gd")

const LAUNCH_HEIGHT := 0.50    # code (0xD5A40): the projectile starts 50 units above the caster's position
const ETHEREAL_MSG := "You cannot cast spells while ethereal."   # code (0xE8AA5)
const NO_SP_MSG := "Not enough spell points to cast!"            # code (0xE83F9)
const FIZZLE_MSG := "Spell fizzles..."                           # code (0xE8C8D)
const POTION_SPELL_POINTS := 40   # code (0x50318)
const POTION_WATER_BREATHING := 39   # code (0x50385)
const WATER_BREATHING_MS := 300000   # code (0x50391)
const SP_REFUSED_MSG := "You are not able to regenerate spell points this way."   # code (0xE868D)
const SP_FULL_MSG := "You are already at full spell point strength."              # code (0xE8691)
const SP_RESTORED_MSG := "Your spell points have been restored."                  # code (0xE8695)
const WATER_MSG := "You now have water breathing ability."                        # code (0xE8979)
const DRINK_MSG := "You drink the potion."                                        # code (0xE897D)
## Bug fix (complaints-list rule: game-logic mistakes are fixed by default). code: 0x296C4, which runs touch and
## caster-only spells, skips the effect when the target is a creature (object type 0x12, 0x29771). Creatures get
## it only through the network-game path (0x29769 -> 0x66161, whose host applies 0x28A1E + 0x27F4C to a creature),
## which runs only when the network flag (0xF219F, set by a network driver's start) is on. Offline the touch pick
## (0x27CE5) accepts only creatures (0x12) and remote players (0x43), so a touch spell could never affect anything
## in single play. The port applies a player's touch spell to the creature, as a network host does. A monster's own
## caster-only spells stay skipped (0x66161 runs only for the local player's casts): see monster_caster.gd.
const TOUCH_AFFECTS_CREATURES := true

var p: Node                    # the player body
var book := {}                 # spell id -> the book's copy of the template (element, delivery, impact chosen)
var hot_keys := [0, 0, 0, 0, 0, 0, 0, 0]   # F1-F8 (+0x1FE[8]): 0 none, 1-31 a book spell id, 100 + n an item
var item_keys: Array = [null, null, null, null, null, null, null, null]   # +0x2E7[8]: the item on key n
var readied: Dictionary = {}   # the ready spell (cost paid), {} when none
var level_number := 1          # the level's play number (0xDA43A): magnitudes use it
## The player's caster level (+0x176), which durations use. Network players would carry the level number.
var caster_level := 0
var hand_element := 0          # CASTnn shown (0x3DA348)
var cast_ms := -1.0            # time into the cast animation, -1 when it isn't playing (0x3DA334)
var last_projectile: Node = null   # for tests
var roll: Callable = func(lo: int, hi: int) -> int: return randi_range(lo, hi)   # tests pass their own
var rng := RandomNumberGenerator.new()   # the magic-item delivery coin (0x50614); tests seed it
static var _sprites := {}


func _init(player: Node) -> void:
	p = player


## The known spells: [{"id", "element", "delivery", "impact", "key" (1-8, optional)}].
func set_known(list: Array) -> void:
	book.clear()
	hot_keys = [0, 0, 0, 0, 0, 0, 0, 0]
	item_keys = [null, null, null, null, null, null, null, null]
	readied = {}
	for e: Variant in list:
		if not (e is Dictionary):
			continue
		var t := Spells.template(int(e.get("id", 0)))
		if t.is_empty() or int(t["id"]) == Spells.DISPEL_SIGIL:
			continue   # never from a saved book: net_world.gd begin adds it, last, on a map with sigils
		var s := t.duplicate(true)
		for k in ["element", "delivery", "impact"]:
			if e.has(k):
				s[k] = int(e[k])
		book[int(s["id"])] = s
		var key := int(e.get("key", 0))
		if key >= 1 and key <= 8:
			hot_keys[key - 1] = int(s["id"])


## A castable copy of a book spell: its cost for this caster and the caster filled in.
func make_spell(id: int) -> Dictionary:
	if not book.has(id):
		return {}
	var s: Dictionary = book[id].duplicate(true)
	s["cost"] = Spells.cost_for(s, p.stats)
	s["caster"] = p.stats
	return s


## Hot key n (0-7 = F1-F8). Returns true when the slot holds a spell or an item (the key is the game's then).
func hot_key(n: int) -> bool:
	if n < 0 or n >= hot_keys.size() or int(hot_keys[n]) <= 0:
		return false
	var id := int(hot_keys[n])
	if id >= KEY_ITEM_BASE:
		if readied.is_empty():   # code: an item key works only with no spell ready
			use_item_key(n)
		return true
	if not readied.is_empty():
		if int(readied["id"]) == id:
			click()
		return true
	if cast_ms >= 0.0:
		return true   # 0x2A960: not while the cast animation plays
	ready_spell(id)
	return true


## Ready a book spell and pay for it. A caster-only spell takes effect at once. Returns true if paid.
func ready_spell(id: int) -> bool:
	if not _hand_free():
		return false
	var s := make_spell(id)
	if s.is_empty():
		return false
	if int(p.stats.get("flags", 0)) & Spells.F_ETHEREAL:
		p.message.emit(ETHEREAL_MSG)
		return false
	var c := int(s["cost"])
	if int(p.stats.get("spell_points", 0)) < c:
		p.message.emit(NO_SP_MSG)
		return false
	if int(s["id"]) == Spells.TELEPORT and p.has_method("in_interior") and p.in_interior():
		# code (0x27B86): Teleport fizzles inside an interior ([0x16C1AC], read as "on a moving object";
		# checked before paying: assumed). Not ported: the same for a level whose record letter is 'C' (that letter
		# isn't decoded in the port's level data yet).
		p.message.emit(FIZZLE_MSG)
		return false
	p.stats["spell_points"] = int(p.stats["spell_points"]) - c
	if int(s["delivery"]) == Spells.CASTER:
		_direct(s, p)
	else:
		readied = s
	return true


const SETUP_MSG := "The match hasn't begun yet."   # no spells during the match start's setup time
const SHIELDED_MSG := "Not while your spawn shield is up."   # nor while a respawn shield is up


## no readying while sprinting; readying while holstered draws the hand again (player.gd).
func _hand_free() -> bool:
	if float(p.get("spawn_shield_ms") if p.get("spawn_shield_ms") != null else 0.0) > 0.0:
		p.message.emit(SETUP_MSG if p.get("spawn_shield_locked") == true else SHIELDED_MSG)
		return false
	if p.get("sprinting") == true:
		return false
	if p.get("holstered") == true:
		p.set("holstered", false)
	return true


## The left mouse button (0x411F8). True when a ready spell took the click (no select happens then).
func click() -> bool:
	if readied.is_empty():
		return false
	if int(readied["delivery"]) != Spells.TOUCH:
		_launch(null)
		return true
	var t := _creature_under_crosshair()
	if t != null:
		var s := readied
		readied = {}
		_released(s)
		_direct(s, t)
	return true   # 0x4CF7D: with a spell ready, a click on anything else does nothing


## Drink a potion (0x501B4): the item's potion type (item +0x39) decides. Returns the message to show. The
## potion is used up whatever happens (the caller removes it).
## - 40 restores all spell points (refused with the advantage flag +0x1A1, or when already full)
## - 39 gives water breathing until now + 300 s (player +0x2C0)
## - any other type casts template[type - 1] on the drinker through 0x296C4 (the cast hand plays, the school
##   trains, the effect lands with no pool checks).
## Not ported: a Dispel Magic potion also closes the inventory first (0x4E676), for the dispel menu (not built).
func drink(item: Dictionary) -> String:
	var kind := int(item.get("potion", 0))
	var st: Dictionary = p.stats
	match kind:
		POTION_SPELL_POINTS:
			if bool(st.get("no_spell_point_potions", false)):
				return SP_REFUSED_MSG
			if int(st.get("spell_points", 0)) == int(st.get("spell_points_max", 0)):
				return SP_FULL_MSG
			st["spell_points"] = int(st.get("spell_points_max", 0))
			return SP_RESTORED_MSG
		POTION_WATER_BREATHING:
			st["water_breathing_until"] = int(p.game_ms) + WATER_BREATHING_MS
			return WATER_MSG
	var t := Spells.template(kind)   # template[type - 1]: ids are 1-based
	if not t.is_empty():
		var s := t.duplicate(true)
		s["cost"] = Spells.cost_for(s, st)   # code (0x50408): worked out, never paid
		s["caster"] = st
		_direct(s, p)
	return DRINK_MSG


## Drop the ready spell and give its cost back, up to the maximum (0x289AF).
func cancel() -> void:
	if readied.is_empty():
		return
	var sp := int(p.stats.get("spell_points", 0)) + int(readied.get("cost", 0))
	p.stats["spell_points"] = mini(sp, int(p.stats.get("spell_points_max", sp)))
	readied = {}


## The original has no cancel: there the button does nothing while a spell is ready (0x494F0 / 0x48A8F skip the swing).
## Modern: the spell is put away and its cost given back as cancel() does; no hand animation, no sound. Returns true
## when a spell was put away.
func put_away() -> bool:
	if readied.is_empty() or Settings.original_spell_cancel():
		return false
	cancel()
	return true


func update(delta: float) -> void:
	if cast_ms < 0.0:
		return
	cast_ms += delta * 1000.0
	var a := cast_anim(hand_element)
	if a.is_empty() or cast_ms >= float(a["frames"].size()) * float(a["timing"]):
		cast_ms = -1.0


func hand_visible() -> bool:
	return not readied.is_empty() or cast_ms >= 0.0


## The CASTnn frame to show: 0 while ready, else by the animation's timing.
func hand_frame() -> int:
	if cast_ms < 0.0:
		return 0
	var a := cast_anim(hand_element)
	if a.is_empty():
		return 0
	return mini(int(cast_ms / float(a["timing"])), a["frames"].size() - 1)


## CASTnn's entry in build/spells/sprites.json: {"offset", "size", "frames", "timing"}; {} when missing.
static func cast_anim(element: int) -> Dictionary:
	return sprite_entry("CAST%02d" % element)


static func sprite_entry(name: String) -> Dictionary:
	if _sprites.is_empty():
		var j: Variant = Data.read_json(Data.build_dir.path_join("spells/sprites.json"))
		_sprites = j if j is Dictionary else {"_": []}
	var e: Array = _sprites.get(name, [])
	return e[0] if not e.is_empty() and e[0] is Dictionary else {}


## Casting trains the spell's school skill: +1 experience (0x1E4FB).
func _train(s: Dictionary) -> void:
	Character.train(p.stats, Spells.school_skill(s))


func _animate(s: Dictionary) -> void:
	hand_element = int(s.get("element", 0))   # 0x2A808
	cast_ms = 0.0


## 0x296C4: a touch or caster-only spell. The hand plays and the skill trains; the effect is computed and
## applied with no pool checks (on a creature too: see TOUCH_AFFECTS_CREATURES).
func _direct(s: Dictionary, target: Node) -> void:
	_animate(s)
	_train(s)
	if target.has_method("creature_type") and not TOUCH_AFFECTS_CREATURES:
		return
	s["duration_ms"] = Spells.duration_ms(s, caster_level)   # 0x29779: the caster's +0x176
	s["magnitude_value"] = Spells.magnitude(s, level_number, roll)
	var nw: Node = p.get_tree().get_first_node_in_group("net_world") if p.is_inside_tree() else null
	if nw != null and nw.route_direct(s, target, p):
		return   # InternalSpell (0x66161) to the target's authority
	Projectile.affect(s, target, p, level_number, roll)


## A magic item's spell element from its record's e (SPELL e). The item files number the elements 1 fire, 2 frost,
## 3 magicka, 4 poison, 5 shock; GAME.EXE's elements are 0 fire, 1 frost, 2 poison, 3 shock, 4 magicka.
## **Original behaviour (bug fixed in the port):** the use spell (0x505BD-0x505EF) copies the byte as it is and
## takes e >= 5 mod 5 (so -1 = 255 is fire), which shuffles them: fire -> frost, frost -> poison, magicka ->
## shock, poison -> magicka, shock -> fire. Default: 1-5 map to the named element; other values read as the code
## does. Settings.original_item_elements keeps the shuffle.
const ITEM_ELEMENTS := {1: 0, 2: 1, 3: 4, 4: 2, 5: 3}


static func item_element(e: int) -> int:
	if not Settings.original_item_elements() and ITEM_ELEMENTS.has(e):
		return int(ITEM_ELEMENTS[e])
	var b := posmod(e, 256)
	return b % 5 if b >= 5 else b   # code (0x505CC): e >= 5 -> mod 5


## Modern casts that spell; original mode (Settings.original_spell_effects) the record's own.
const ITEM_STEALTH_SPELLS := {6202: Spells.SHADOW, 6211: Spells.CHAMELEON}


static func item_use_spell(magic: Dictionary) -> int:
	var b := int(magic["spells"][1])
	var meant: Variant = ITEM_STEALTH_SPELLS.get(int(magic.get("id", -1)))
	if meant != null and b == Spells.INVISIBILITY and not Spells.original_effects():
		return int(meant)
	return b


## A magic item's use spell (SPELL b, 0x501B4; item_use_spell for the Chameleon / Shadow items). Returns {message,
## charge}: charge = false only for the three refusals the code skips the charge on; the caller (player.gd use_item)
## spends it otherwise, even when readying was refused (kept quirk).
func use_magic_item(it: Dictionary) -> Dictionary:
	var m: Dictionary = it["magic"]
	var b := item_use_spell(m)
	var st: Dictionary = p.stats
	if p.get("sprinting") == true:
		return {"message": "", "charge": false}   # no casting while sprinting
	if not readied.is_empty():
		return {"message": MagicItems.message("already_ready"), "charge": false}   # 0xE8699, before any charge
	if b == POTION_WATER_BREATHING:
		st["water_breathing_until"] = int(p.game_ms) + WATER_BREATHING_MS
		return {"message": MagicItems.message("water_breathing"), "charge": true}   # 0xE869D
	if b == POTION_SPELL_POINTS:
		if bool(st.get("no_spell_point_potions", false)):
			return {"message": SP_REFUSED_MSG, "charge": false}   # no charge (the code jumps past 0x5055F)
		if int(st.get("spell_points", 0)) == int(st.get("spell_points_max", 0)):
			return {"message": SP_FULL_MSG, "charge": false}
		st["spell_points"] = int(st.get("spell_points_max", 0))
		return {"message": SP_RESTORED_MSG, "charge": true}
	var t := Spells.template(b)
	if t.is_empty():
		return {"message": "", "charge": true}
	var s := t.duplicate(true)
	s["element"] = item_element(int(m["spells"][4]))
	if int(s["delivery"]) != Spells.CASTER and b != Spells.TELEPORT:
		s["delivery"] = Spells.AT_RANGE if rng.randi_range(0, 100) < 50 else Spells.AREA_AT_RANGE   # 0x50614
	var said := ""
	var inv_open: bool = p.inventory_screen != null and is_instance_valid(p.inventory_screen) and p.inventory_screen.visible
	if (int(s["delivery"]) != Spells.CASTER or b == Spells.TELEPORT) and inv_open:
		said = MagicItems.message("leave_inventory")   # 0xE86A1; still readied (0x5064F)
	s["cost"] = 0   # code: 0x27AEB with pay = 0 (no spell points)
	s["caster"] = st
	if int(st.get("flags", 0)) & Spells.F_ETHEREAL:
		p.message.emit(ETHEREAL_MSG)
		return {"message": said, "charge": true}
	if b == Spells.TELEPORT and p.has_method("in_interior") and p.in_interior():   # 0x27B86
		p.message.emit(FIZZLE_MSG)
		return {"message": said, "charge": true}
	if int(s["delivery"]) == Spells.CASTER:
		_direct(s, p)
	else:
		readied = s
	return {"message": said, "charge": true}


## A magic item's worn spell at equip (0x52A00 -> 0x296C4): template id, normal formulas, the school trained,
## applied to the wearer with no pool checks. No hand animation (the equip happens in the inventory). Returns the
## link to the active-effect entry it made, or to the share it added to one (the item's link, +0x2DE), or null.
func apply_item_spell(id: int) -> Variant:
	var t := Spells.template(id)
	if t.is_empty() or int(t.get("handler", -1)) == 0 and str(t.get("name", "")) == "":
		return null   # code: ids past the 31 templates read zeros; handler 0 is the default no-op (a = 39)
	var s := t.duplicate(true)
	s["cost"] = Spells.cost_for(s, p.stats)   # worked out, never paid
	s["caster"] = p.stats
	_train(s)
	s["duration_ms"] = Spells.duration_ms(s, caster_level)
	s["magnitude_value"] = Spells.magnitude(s, level_number, roll)
	var fx0: Variant = p.stats.get("effects")
	var before: Array = []   # [entry, expires] pairs (entries compared by identity)
	if fx0 != null:
		for e: Dictionary in fx0.list:
			before.append([e, int(e["expires"])])
	Projectile.affect(s, p, p, level_number, roll)
	var fx: Variant = p.stats.get("effects")
	if fx == null:
		return null
	# the link (+0x2DE): a new entry, or the share this cast added to an entry of the same spell (0x295A0)
	for e: Dictionary in fx.list:
		var found := false
		for b: Array in before:
			if is_same(b[0], e):
				found = true
				var added := int(e["expires"]) - int(b[1])
				if added > 0:
					return {"entry": e, "new": false, "added_ms": added}
		if not found:
			return {"entry": e, "new": true, "added_ms": 0}
	return null


## Releasing a harmful spell (template rule bit 0) ends the caster's Invisibility.
func _released(s: Dictionary) -> void:
	if int(s.get("delivery_rule", 0)) & Spells.RULE_HARMFUL and p.has_method("break_invisibility"):
		p.break_invisibility()


## 0x274BE: launch the ready spell from 50 units above the feet along the view's heading and pitch.
func _launch(target: Node) -> void:
	var s := readied
	readied = {}
	_released(s)
	_animate(s)
	_train(s)
	Sound.spell_launch(int(s.get("element", 0)), p)   # code (0x274BE): sound 0x194 + {0,1,3,2,4}[element]
	var from: Vector3 = p.global_position + Vector3(0, LAUNCH_HEIGHT, 0)
	var dir: Vector3 = -p.cam.global_basis.z
	if target != null:
		dir = (target.global_position - from).normalized()
	var nw: Node = p.get_tree().get_first_node_in_group("net_world") if p.is_inside_tree() else null
	if nw != null:
		nw.user_spell(s, from, dir, caster_level, p)   # UserSpell (0x65F45), flown on every machine
	last_projectile = Projectile.launch(p.get_parent(), p, s, from, dir, level_number, roll, caster_level)
	last_projectile.launch_steps(p.get_physics_process_delta_time())


## The select under the crosshair, when it's a creature that is still alive.
func _creature_under_crosshair() -> Node:
	var cam: Camera3D = p.cam
	var from := cam.global_position
	var to: Vector3 = from - cam.global_basis.z * float(p.USE_RAY)
	var q := PhysicsRayQueryParameters3D.create(from, to, 0xFFFFFFFF, [p.get_rid()])
	var hit: Dictionary = p.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return null
	return touch_target(hit["collider"], p, from.distance_to(hit["position"]))


## What a touch spell's click may land on: 0x27CE5 releases it on a creature (0x12) or another player (0x43). The
## port's other players are a network figure (group "net_remote") or a bot on this machine (player.gd with `bot`):
## touch spells did nothing in deathmatch, as only creatures were accepted. **Original behaviour (bug fixed in the
## port):** the click pick (render pick [0x16BF18] -> 0x4CF0A -> 0x27CE5) has no distance test, so a touch spell lands
## on whatever is drawn under the cursor at any range. Modern: within TOUCH_RANGE of the eye. Original mode
## (Spells.original_effects) keeps the unlimited pick.
const TOUCH_RANGE := 1.92   # port: the code's reach for using an object (192 units, 0x4D153)


static func touch_target(o: Object, by: Node, dist: float) -> Node:
	if o == null or o == by or not (o is Node) or o.get("dead") == true:
		return null
	if dist > TOUCH_RANGE and not Spells.original_effects():
		return null
	if o.has_method("creature_type") or (o as Node).is_in_group("net_remote") or o.get("bot") == true:
		return o as Node
	return null


# --- the book and the hot keys --------------------------------------------------------------- The book is one edited
# template copy per spell (a type-9 object under the player, the copy at +0x3D), in learning order (assumed; Godot
# dictionaries keep insertion order). Keys hold spell ids, never copies, so a later edit on the bar applies to the
# key's cast (0x2A1EA looks the id up).

const KEY_ITEM_BASE := 100      # code (0x54F9F): an item key holds 100 + n, its item in +0x2E7[n]
const BOUND := "bound"
const CONFIRM := "confirm"      # the OVER00 dialog must say yes first
const NA := "N/A"               # code (0xE8401)
const NONE := "NONE"            # code (0xE8405)
const SCROLL_TYPE := 21         # code (0x501B4): item type 21 with id >= 10000 is a spell scroll
const SCROLL_BASE := 10000
const SPELL_ADDED_MSG := "Spell has been added to your spell list."   # code (0xE8689)
const ALREADY_HAVE_MSG := "You already have that spell."              # code (0xE8685)
const NOTHING_MSG := "Nothing assigned."                              # code (0xE8AC1)
const KEY_LINE := "%s : %s"                                           # code (0xD6974: "F%d: %s"; the key as last pressed)


## The book (as edited, with learned spells) and the keys, carried to the next level (app.gd advance_from).
func snapshot() -> Dictionary:
	return {"book": book, "hot_keys": hot_keys.duplicate(), "item_keys": item_keys.duplicate()}


func restore(snap: Dictionary) -> void:
	book = snap.get("book", book)
	hot_keys = snap.get("hot_keys", hot_keys).duplicate()
	item_keys = snap.get("item_keys", item_keys).duplicate()
	readied = {}


func book_list() -> Array:
	return book.values()


## Add a template copy at the end of the book. False when the spell is already there or doesn't exist.
func learn(id: int) -> bool:
	if book.has(id) or (id == Spells.DISPEL_SIGIL and not network_game):
		return false
	var t := Spells.template(id)
	if t.is_empty():
		return false
	book[id] = t.duplicate(true)
	return true


## A spell scroll (0x501B4): learned once, not cast, no key. {"message", "used"}: used = the scroll goes.
func learn_scroll(item: Dictionary) -> Dictionary:
	var id := int(item.get("id", 0)) - SCROLL_BASE
	if book.has(id):
		return {"message": ALREADY_HAVE_MSG, "used": false}
	if not learn(id):
		return {}
	return {"message": SPELL_ADDED_MSG, "used": true}


## F1-F8 on the bar (0x29FF5): an empty slot or one holding this spell is bound at once; another spell or an
## item asks first (CONFIRM; call again with confirmed = true on yes). Binding clears the spell from every other
## slot and the slot's item handle.
func bind_key(n: int, id: int, confirmed := false) -> String:
	var cur := int(hot_keys[n])
	if cur != 0 and cur != id and not confirmed:
		return CONFIRM
	hot_keys[n] = id
	item_keys[n] = null
	for k in hot_keys.size():
		if k != n and int(hot_keys[k]) == id:
			hot_keys[k] = 0
	return BOUND


## F1-F8 in the inventory (0x54F12) with an item selected: whatever is on key n is overwritten without asking;
## an item already on another key asks first, and on yes that key is freed. Bug fix (complaints-list rule:
## game-logic mistake): the original frees the key after it (0x5505D returns the slot + 1 and 0x54F7B indexes
## with it), leaving the item on two keys and clearing an unrelated one.
func bind_item(n: int, item: Dictionary, confirmed := false) -> String:
	var old := _item_key(item)
	if old >= 0:
		if not confirmed:
			return CONFIRM
		hot_keys[old] = 0
		item_keys[old] = null
	hot_keys[n] = KEY_ITEM_BASE + n
	item_keys[n] = item
	return BOUND


func _item_key(item: Dictionary) -> int:
	for k in item_keys.size():
		if item_keys[k] != null and is_same(item_keys[k], item):
			return k
	return -1


## The HotKey field (0x29C92): "F%d" for the last slot holding the id, else NONE.
func key_label(id: int) -> String:
	var label := NONE
	for k in hot_keys.size():
		if int(hot_keys[k]) == id:
			label = preload("res://scripts/bindings.gd").hot_key_name(k)   # F1 or 1, as last pressed
	return label


## The bar's bottom line (0x29C92): [cost, duration, magnitude] as drawn.
## - cost: recomputed for the copy (0x29791)
## - duration: the raw count base + caster level (0 in single player) / per x plus, in 5-second units, or N/A when per
##   is 0
## - magnitude: "min-max + L/per x minPlus-L/per x maxPlus" (L the level number), or N/A when per is 0.
func info_line(s: Dictionary) -> Array:
	var d: Dictionary = s["duration"]
	var dur := NA
	if int(d["per_levels"]) != 0:
		dur = str(int(d["base"]) + caster_level / int(d["per_levels"]) * int(d["plus"]))
	var m: Dictionary = s["magnitude"]
	var mag := NA
	if int(m["per_levels"]) != 0:
		var q := level_number / int(m["per_levels"])
		mag = "%d-%d + %d-%d" % [int(m["min"]), int(m["max"]), q * int(m["min_plus"]), q * int(m["max_plus"])]
	return [str(Spells.cost_for(s, p.stats)), dur, mag]



## An item key in play (0x55222). The item is looked up by its handle: gone, no longer carried or deleted, the
## key clears itself. Otherwise "use item" runs (player.gd use_item); when nothing was used, the equip toggle
## (0x50EAE) with its usual refusals. Not ported: the 2000 ms ready delay after a weapon change (0x49738; the
## same delay at equip comes with missile weapons). Returns true when the key did something.
func use_item_key(n: int) -> bool:
	var it: Variant = item_keys[n]
	if it == null or p.inventory == null or not p.inventory.carries(it):
		hot_keys[n] = 0
		item_keys[n] = null
		return false
	var r: Dictionary = p.use_item(it)
	var msg: String = r.get("message", "")
	if not r.get("used", false):
		var before: Variant = p.inventory.weapon
		msg = p.inventory.toggle_equip(it)
		p.sync_weapon()
		# code (0x552C5 -> 0x50EAE, 0x552E0): an equip that changes the weapon starts the 2000 ms ready delay; a
		# melee weapon raises over its 1000 ms plus the delay (0x48C9F sets state 2)
		# arrows taken off by a key outside the inventory: the bow is swapped out as on closing the inventory
		if p.inventory.weapon != null and p.combat.missile.is_bow(int(p.inventory.weapon["type"])) \
				and not p.inventory.worn.has(22) and not p.window_open() and not p.combat.missile.auto_wear(p, p.inventory):
			p.combat.missile.swap_out_bow(p, p.inventory)   # AUTO ARROWS wears the carried arrows instead
		elif not is_same(before, p.inventory.weapon) and p.get("combat") != null:
			p.combat.ready_delay_ms = 2000.0
			if p.inventory.weapon != null and not p.combat.missile.is_bow(p.combat.weapon_type):
				p.combat.begin_raise()
	if msg != "":
		p.message.emit(msg)
	return true


## A key's name for the compass list (0x550D4): "Nothing assigned." for an empty key, a spell not in the book or
## a lost item (whose key is cleared); a book spell's name; an item's display name (item_name, 0x4F37D).
func key_name(n: int, item_name: Callable) -> String:
	var v := int(hot_keys[n])
	if v >= KEY_ITEM_BASE:
		var it: Variant = item_keys[n]
		if it == null or p.inventory == null or not p.inventory.carries(it):
			hot_keys[n] = 0
			item_keys[n] = null
			return NOTHING_MSG
		return str(item_name.call(it))
	if v > 0 and book.has(v):
		return str(book[v]["name"])
	return NOTHING_MSG


## The compass list (0x551C5): eight lines "F%d: %s" (format 0xD6974).
func key_lines(item_name: Callable) -> Array:
	var out := []
	for n in hot_keys.size():
		out.append(KEY_LINE % [preload("res://scripts/bindings.gd").hot_key_name(n), key_name(n, item_name)])
	return out


# --- Dispel Sigil (case 31 -> 0x2892F, 0x5BDEF) ------------------------------------------------------------- Per
# player, on the 18.2 Hz BIOS tick (real time, running while paused too): 5460 ticks (about 300 s) after a success it
# is refused. It dispels every live sigil within 500 units across and 250 up or down and kills the caster.
const SIGIL_COOLDOWN_TICKS := 5460                  # code
const BIOS_HZ := 18.2065                            # the PC's timer tick
const SIGIL_RANGE := 500                            # code: across (2D)
const SIGIL_RANGE_Y := 250                          # code: up or down
const SIGIL_DONE_MSG := "Your life blood negates the power of the sigil."        # code (0xE8AE1)
const SIGIL_NONE_MSG := "There are no sigils within range of your spell."        # code (0xE8AE5)
const SIGIL_TIRED_MSG := "You are still exhausted from your last sigil dispel."  # code (0xE8AE9)
static var network_game := false
var bios_ms: Callable = func() -> int: return Time.get_ticks_msec()   # tests pass their own


func dispel_sigil(sg: Node) -> String:
	var now_ticks := int(float(bios_ms.call()) * BIOS_HZ / 1000.0)
	if p.stats.has("sigil_dispel_tick") and now_ticks - int(p.stats["sigil_dispel_tick"]) < SIGIL_COOLDOWN_TICKS:
		return SIGIL_TIRED_MSG
	var hit := []
	if sg != null:
		for id: int in sg.sigils:
			var s: Dictionary = sg.sigils[id]
			if not s.get("live", false):
				continue
			var at: Vector3 = s["pos"]
			var me: Vector3 = (p as Node3D).global_position
			if MonsterMath.dist2d(at, me) <= SIGIL_RANGE and absf(at.y - me.y) * 100.0 <= SIGIL_RANGE_Y:
				hit.append(id)
	if hit.is_empty():
		return SIGIL_NONE_MSG
	var nw: Node = (p as Node).get_tree().get_first_node_in_group("net_world") if (p as Node).is_inside_tree() else null
	for id: int in hit:
		if network_game and sg.has_method("dispel_for_good"):
			sg.dispel_for_good(id)   # in network play for good (0x5BDEF)
		else:
			sg.dispel(id)
	if nw != null:
		nw.dispel_sigil((p as Node3D).global_position)   # DispelSigil (0x68A97), the same sigils everywhere
		var nf: Node = (p as Node).get_tree().get_first_node_in_group("net_flow")
		if nf != null:
			for id: int in hit:
				nf.score_event("dispel")   # -500 for each sigil (0x5BEFD)
	p.stats["sigil_dispel_tick"] = now_ticks
	p.take_damage(int(p.stats.get("wounds", 0)), null)   # the death sequence (0x1355C)
	return SIGIL_DONE_MSG
