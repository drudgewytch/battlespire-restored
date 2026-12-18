extends RefCounted
## A character's carried and worn items by GAME.EXE's rules: weight limit Str x 4 half
## units, so 2 x Str kg (0x5484D), six armour slots + clothes + arrows, one ready weapon and one alternate (swap key), armour per
## hit location, wear and destruction (0x51230).

const Items := preload("res://scripts/items.gd")
const MagicItems := preload("res://scripts/magic_items.gd")
const Advantages := preload("res://scripts/advantages.gd")
const PaperDoll := preload("res://scripts/paper_doll.gd")

var _strength := 50
## The carrier's current Strength: the code reads it live at each test (0x5484D, 0x5493B: [0x16BF90] +0x20), so a
## drained or boosted Strength moves the limit. The wearer's record when bound, else the value given at creation.
var strength: int:
	get:
		var a: Variant = owner_stats.get("attributes")
		return int(a.get("str", _strength)) if a is Dictionary else _strength
	set(v):
		_strength = v
var items: Array = []          # every carried item (worn ones too)
var worn := {}                 # slot -> item (slot_for: armour types, clothes per kind, arrows)
var weapon: Variant = null     # the ready weapon (an item) or null = bare hands
var alternate: Variant = null  # the alternate weapon


func _init(str_attr: int) -> void:
	strength = str_attr


func weight_half() -> int:
	var w := 0
	for it: Dictionary in items:
		w += weight_of(it)
	return w


## An item's weight in half units with what it holds (code 0x5484D: a bag's contents count): arrows qty/2 + 1.
static func weight_of(it: Dictionary) -> int:
	var w := int(it.get("qty", 1)) / 2 + 1 if int(it.get("type", -1)) == Items.ARROWS else int(it.get("weight_half", 0))
	for c: Variant in it.get("contents", []):
		if c is Dictionary:
			w += weight_of(c)
	return w


## Would the item fit under the limit (0x5484D): the half-unit total, the item included, <= Str x 4 (2 x Str kg, the
## sheet's "/ 2 x Str").
func fits(item: Dictionary) -> bool:
	return weight_half() + weight_of(item) <= strength * 4


## Pick something up: "" or the original's refusal message (nothing is lost on refusal).
func add(item: Dictionary) -> String:
	if not fits(item):
		return "You cannot carry any more stuff."
	items.append(item)
	return ""


func remove(item: Dictionary) -> void:
	items.erase(item)
	for slot in worn.keys():
		if worn[slot] == item:
			worn.erase(slot)
	if weapon == item:
		weapon = null
	if alternate == item:
		alternate = null


## Saved games: plain values; a worn or ready item is the same instance as its pack entry (the save codec keeps shared
## instances). owner_stats and on_equip are re-wired by the player, not saved.
func snapshot() -> Dictionary:
	return {"strength": strength, "items": items, "worn": worn, "weapon": weapon, "alternate": alternate}


static func from_snapshot(d: Dictionary) -> RefCounted:
	var inv: RefCounted = load("res://scripts/inventory.gd").new(int(d.get("strength", 50)))
	inv.items = d.get("items", [])
	inv.worn = d.get("worn", {})
	inv.weapon = d.get("weapon")
	inv.alternate = d.get("alternate")
	return inv


var owner_stats: Dictionary = {}   # the wearer's stats (advantages for can_use; set by player.gd)
var on_warn: Callable = Callable()    # player.gd: the message line (WEAR WARNING)
var on_equip: Callable = Callable()   # player.gd: the worn spell at equip, called (item, replaced)


## 0x54984: may the wearer use this item? Artifacts always; a weapon not of a forbidden class (ADV 31-35, by the
## skill's class bit from 0xEFE91) and not over the material limit (ADV 40); armour within the armour limit
## (ADV 36-38: AC/2 capped at 3) and the material limit.
func can_use(item: Dictionary) -> bool:
	if _can_use(item, owner_stats):
		return true
	if preload("res://scripts/settings.gd").original_equip_rules():
		return false
	# not original: the worn item this one replaces doesn't count against it (boots that only allow light armour
	# refused the heavier boots going on in their place)
	var replaced: Variant = _replaced_by(item)
	if not (replaced is Dictionary) or not MagicItems.is_magic(replaced):
		return false
	var others := _worn_magic().filter(func(it: Dictionary) -> bool: return not is_same(it, replaced))
	return _can_use(item, _rules_with(others))


## The worn or ready item `item` would take the place of, or null.
func _replaced_by(item: Dictionary) -> Variant:
	return weapon if Items.is_weapon(item) else worn.get(slot_for(item))


func _worn_magic() -> Array:
	return (worn.values() + [weapon]).filter(func(it: Variant) -> bool: return it is Dictionary and MagicItems.is_magic(it))


## The wearer's own rules with what the magic items `with` add (Advantages.merge, as player.gd _rebuild_worn).
func _rules_with(with: Array) -> Dictionary:
	var own: Variant = owner_stats.get("advantages_own")
	if not (own is Dictionary):
		return owner_stats
	var adv: Dictionary = (own as Dictionary).duplicate()
	for it: Dictionary in with:
		Advantages.merge(adv, Advantages.from_codes(it["magic"]["adv"]))
	var rules := {"material_limit": int(adv.get("material_limit", 10)), "forbidden_weapons": int(adv.get("forbidden", 0))}
	if adv.has("armour_limit"):
		rules["armour_limit"] = int(adv["armour_limit"])
	return rules


## What a refused equip says: the original's line for the class's own rules, and the worn item's name when that is
## what stops it (not original).
func refusal(item: Dictionary) -> String:
	if preload("res://scripts/settings.gd").original_equip_rules() or not can_use_own(item):
		return NOT_ALLOWED
	var replaced: Variant = _replaced_by(item)
	for it: Dictionary in _worn_magic():
		if not is_same(it, replaced) and not _can_use(item, _rules_with([it])):
			return BLOCKED_BY % [str(it["name"]), str(it["magic"]["suffix"])]
	return NOT_ALLOWED


## can_use by the character's own (class) rules alone, without what worn magic items merge in (advantages_own;
## the stat keys when the record has none).
func can_use_own(item: Dictionary) -> bool:
	var own: Variant = owner_stats.get("advantages_own")
	if not (own is Dictionary):
		return can_use(item)
	var rules := {"material_limit": int(own.get("material_limit", 10)), "forbidden_weapons": int(own.get("forbidden", 0))}
	if own.has("armour_limit"):
		rules["armour_limit"] = int(own["armour_limit"])
	return _can_use(item, rules)


## Whatever is worn or readied that the character isn't allowed to use goes back to the pack (it stays carried). Run
## when a player is given an inventory (a new game, a level change, a class change, a load). The class's own rules
## decide (can_use_own), so a worn magic item's restriction never strips the rest. Arrows have no class rule. Returns
## the items taken off.
func unwear_forbidden() -> Array:
	var off := []
	for slot: Variant in worn.keys():
		var it: Variant = worn[slot]
		if it is Dictionary and int((it as Dictionary).get("type", -1)) != Items.ARROWS and not can_use_own(it):
			worn.erase(slot)
			off.append(it)
	if weapon is Dictionary and not can_use_own(weapon):
		off.append(weapon)
		weapon = null
	if alternate is Dictionary and not can_use_own(alternate):
		if not off.has(alternate):
			off.append(alternate)
		alternate = null
	return off


func _can_use(item: Dictionary, rules: Dictionary) -> bool:
	if MagicItems.is_artifact(item):
		return true
	var t := int(item["type"])
	var mat_limit := int(rules.get("material_limit", 10))
	if mat_limit <= 0:
		mat_limit = 10
	if t >= 0 and t <= 14:
		var skill := int(_weapon_types()[t]["skill"]) if t < _weapon_types().size() else 14
		var bits: Array = MagicItems.tables().get("weapon_class_bits", [0, 1, 0, 3, 2, 4])
		var k := skill - 14
		if k >= 0 and k < bits.size() and int(rules.get("forbidden_weapons", 0)) & (1 << int(bits[k])):
			return false
		return int(item["material"]) + 1 <= mat_limit   # item +0x33 = material 1-10
	if t in Items.ARMOUR_SLOTS:
		var limit := int(rules.get("armour_limit", 3))
		if rules.has("armour_limit") and limit == 0:
			return false
		var cls := mini(Items.armour_value(int(item["material"]), int(item.get("digit", 0))) / 2, 3)
		if limit < cls:
			return false
		return int(item["material"]) + 1 <= mat_limit
	return true


static var _wt: Array = []


static func _weapon_types() -> Array:
	if _wt.is_empty():
		var c: Variant = Data.read_json(Data.build_dir.path_join("weapons/combat.json"))
		_wt = preload("res://scripts/combat.gd").weapon_types(c.get("weapon_types", [])) if c is Dictionary else []
	return _wt


## Equip an item: "" or the original's message (code 0x50EAE -> 0x52A00). Refusals in the code's order: the class
## rules (0x54984), a bow (8-10) with no worn arrows, then anything but weapons, clothes, arrows and armour. The item
## replaces the one worn in its slot (weapon for weapon, else the stem's kind: clothes one per kind), which just goes
## back to the pack; the new one moves to the end of the pack (0x52A00).
func equip(item: Dictionary) -> String:
	var t := int(item["type"])
	if not can_use(item):
		return refusal(item)
	if t in [8, 9, 10] and not worn.has(Items.ARROWS):
		if preload("res://scripts/settings.gd").original_bow_arrows():
			return "You have no arrows ready."
		# No need to wear arrows first: the carried arrows are worn with the bow (missile.gd's order); with none
		# carried the original's refusal stands
		var next: Variant = load("res://scripts/missile.gd").next_arrows(self, {})
		if next == null or equip(next) != "":
			return "You have no arrows ready."
	if Items.is_weapon(item):
		var old: Variant = weapon
		weapon = item
		if is_same(alternate, item):
			alternate = null
		_to_end(item)
		_equipped(item, old)
		return ""
	if t in Items.ARMOUR_SLOTS or t == Items.CLOTHES or t == Items.ARROWS:
		var slot := slot_for(item)
		var old: Variant = worn.get(slot)
		worn[slot] = item   # one worn item per slot; the old one stays in the pack
		_to_end(item)
		_equipped(item, old)
		return ""
	return NOT_ALLOWED


const CLOTHES_SLOT := 1900   # clothes are worn one per kind: 1900 + kind (arm bands, cape, pants, shirt)


## The worn slot of an item: its type, or for clothes 1900 + the stem's kind (0x52A00 compares the stems' kinds).
static func slot_for(item: Dictionary) -> int:
	var t := int(item.get("type", -1))
	if t != Items.CLOTHES:
		return t
	return CLOTHES_SLOT + maxi(PaperDoll.CLOTHES_KINDS.find(PaperDoll.stem_of(item).left(4)), 0)


func _to_end(item: Dictionary) -> void:
	for i in items.size():
		if is_same(items[i], item):
			items.remove_at(i)
			items.append(item)
			return


## Off the body: a worn piece or the ready weapon (bare hands), and the alternate flag cleared (drag start 0x4FF4F).
func unequip(item: Dictionary) -> void:
	if is_same(weapon, item):
		weapon = null
	if is_same(alternate, item):
		alternate = null
	for slot: Variant in worn.keys():
		if is_same(worn[slot], item):
			worn.erase(slot)


## Worn or ready (object +0x14 bit 0x20).
func is_worn(item: Variant) -> bool:
	if not (item is Dictionary):
		return false
	if is_same(weapon, item):
		return true
	for w: Variant in worn.values():
		if is_same(w, item):
			return true
	return false


const BLOCKED_BY := "Your %s %s won't let you equip this."
const NOT_ALLOWED := "You are not allowed to equip this."   # code (0xE86B1)


func _equipped(item: Dictionary, old: Variant) -> void:
	if on_equip.is_valid() and not is_same(item, old):
		on_equip.call(item, old)


## The switch key: ready weapon and alternate trade places; an empty alternate means bare hands.
func swap_alternate() -> void:
	var w: Variant = weapon
	weapon = alternate
	alternate = w


## Armour at a hit location 0-5 (head, arms, chest, legs, hands, feet) from the piece worn there.
func armour_at(location: int) -> int:
	var piece: Variant = worn.get(Items.ARMOUR_SLOTS[location])
	if piece == null:
		return 0
	return Items.armour_value(int(piece["material"]), int(piece["digit"]))


func piece_at(location: int) -> Variant:
	return worn.get(Items.ARMOUR_SLOTS[location])


## Wear an item by n; at 0 it is destroyed and removed ("%s is destroyed..."), else "". The 13 artifacts never
## wear (0x51230 returns at once for them, 0x5459A).
func wear(item: Dictionary, n: int) -> String:
	if MagicItems.is_artifact(item):
		return ""
	var before := int(item["condition"])
	item["condition"] = before - n
	if int(item["condition"]) > 0:
		var warn := wear_warning(item, before)
		if warn != "" and on_warn.is_valid():
			on_warn.call(warn)
		return ""
	remove(item)
	return "%s is destroyed..." % item["name"]



## "<item> is badly worn." when the condition first drops to 10% or below (again after a repair above it); ""
## otherwise, and always "" in ORIGINAL (the original says nothing until it breaks).
const WORN_SHARE := 10
static func wear_warning(item: Dictionary, before: int) -> String:
	if preload("res://scripts/settings.gd").original_wear_warning():
		return ""
	var mx := maxi(int(item.get("max_condition", 1)), 1)
	var now := int(item.get("condition", 0))
	if now > 0 and now * 100 <= mx * WORN_SHARE and before * 100 > mx * WORN_SHARE:
		return "%s is badly worn." % str(item.get("name", "Your gear"))
	return ""


## The equip toggle (0x50EAE), as an item hot key runs it: a worn or ready item comes off (a weapon leaves bare
## hands), anything else is equipped with equip()'s refusals. "" or the message.
func toggle_equip(item: Dictionary) -> String:
	if weapon != null and is_same(weapon, item):
		weapon = null
		return ""
	for slot: Variant in worn.keys():
		if is_same(worn[slot], item):
			worn.erase(slot)
			return ""
	return equip(item)


## True while the item is still carried (0x22C77 finds the handle in the player's list; 0x548DE).
func carries(item: Variant) -> bool:
	if not (item is Dictionary):
		return false
	for it: Dictionary in items:
		if is_same(it, item) or (item.has("uid") and it.get("uid") == item["uid"]):
			return true
	return false
