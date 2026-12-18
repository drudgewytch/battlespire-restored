extends CanvasLayer
## The active-effect icons at the top left of the view, as GAME.EXE draws them every frame in 0x28F11 (the same
## routine that rebuilds the effects). Numbers are code unless marked.
## - Start at (5,5) of the 640x480 screen (0x28F1F / 0x28F26). Each effect in the list (built by the object scan
##   0x453E0, which drops an expired one) with an icon (+0x1A0 = the spell's icon + 1, set by the handlers from
##   the cast copy's +0x22; 0 = none, as the race bonus) draws SYMB[icon] at (x, y), then x += its width.
## - Past the right edge (x + width > 635, 0x290C2) the row wraps: x = 5, y += the icon's height + 20. The code then
##   skips that icon (0x290DF jumps to the next effect), so it never shows; the port draws it on the new row
##   (bug fix, kept in original mode).
## - A timed effect is drawn when its expiry time (absolute, +0x1A4) is 5000 or more; else, with under 5000 ms left, it
##   blinks (drawn while clock mod 1000 < 500). As compiled, the first test makes the blink unreachable once the clock
##   passes 5 s (it reads like a slip for "time left >= 5000"). **Original behaviour (bug fixed in the port):** modern
##   blinks in the last 5 s as meant; original mode keeps the compiled test. A blink keeps its slot (x still advances).
## - Then Shield (player +0x16E > 0): SYMB[the Shield template's icon] ([0xDB1D5], not the book copy's), blinking
##   while the pool is under 15 (0x291A8).
## - Modern extra (Settings.original_effect_icons hides it): each icon's remaining time ("12s") or, for Shield, the
##   pool left, in the small yellow font under it. Not with the original effect icons nor the original spell effects.

const Spells := preload("res://scripts/spells.gd")
const Settings := preload("res://scripts/settings.gd")
const BsFont := preload("res://scripts/bs_font.gd")

const LAYOUT := Vector2(640, 480)
const START := Vector2(5, 5)          # code (0x28F1F, 0x28F26)
const RIGHT := 635                    # code (0x290C2: 0x27B)
const ROW_GAP := 20                   # code (0x290D9)
const BLINK_MS := 5000                # code (0x290E4, 0x290FF)
const SHIELD_LOW := 15                # code (0x291A8)
## Modern; Settings.original_effect_icons keeps the art's own sizes, 27-50 wide: every icon fits one smaller slot, its
## proportions kept (the flame was half the skull's width).
const SLOT := Vector2(30, 28)
const SLOT_GAP := 3
const TEXT_FONT := 8                  # port: the inventory's small yellow font (labels, 0x4F29A)
const DIM := 0.45                     # a Shadow / Chameleon icon whose condition doesn't hide the player now
const CLOAK_FLAGS := 0x40 | 0x80      # Spells.F_SHADOW | Spells.F_CHAMELEON

## Port: with the cursor free, resting the pointer on an icon shows what the effect does, as the Command Bar's tooltips
## do (the menu rule: 18 ticks still, on a layer above every screen).
const TIP_MS := 18 * 54.925
const TIP_LAYER := 40
const BLURBS := {
	Spells.DETECT_SPELL: "You sense magic nearby.", Spells.DETECT_ENEMY: "You sense enemies nearby.",
	Spells.DETECT_INVISIBILITY: "You can see invisible things.", Spells.INVISIBILITY: "Enemies can't see you until you attack.",
	Spells.SHADOW: "You are hidden while in the dark.", Spells.CHAMELEON: "You are hidden while close to a wall.",
	Spells.SLOW_FALL: "You fall gently.", Spells.CONTINUOUS_DAMAGE: "You are losing health.",
	Spells.POISON: "You are poisoned and losing health.", Spells.CONFUSION: "You are confused.",
	Spells.DELAYED_DAMAGE: "Damage is on its way.", Spells.SPELL_REFLECTION: "Spells cast at you bounce back.",
	Spells.SPELL_RESISTANCE: "Spells cast at you may fail.", Spells.SPELL_ABSORPTION: "Spells cast at you give you spell points.",
	Spells.FIRE_SHIELD: "Burns whoever strikes you.", Spells.JUMPING: "You jump higher.", Spells.RUNNING: "You run faster.",
	Spells.ETHEREALNESS: "Blows pass through you, and you can't attack.", Spells.SHIELD: "Soaks up damage.",
	Spells.RESISTANCE: "You resist elemental harm.", Spells.SLOW: "You are slowed.", Spells.HASTE: "You move faster.",
	Spells.STRENGTH: "You are stronger.",
}

var player: Node = null
var tooltip := ""
var _tip_layer := CanvasLayer.new()
var _tip_node := Node2D.new()
var _tip_at := Vector2(-100, -100)   # the pointer, in the 640 x 480 layout
var _tip_still := 0.0
var _tip_key := ""
var _tip_shown := ""
var _view := Control.new()
## The spawn shield's icon and countdown stay up over the in-play screens (the spellbook bar, the inventory... which
## pause the tree and hide the rest of the row): drawn on a layer of their own above them.
const SHIELD_LAYER := 30
var _shield_layer := CanvasLayer.new()
var _shield_view := Control.new()
var _tex := {}
static var _sprites := {}


func _ready() -> void:
	layer = 5
	process_mode = Node.PROCESS_MODE_ALWAYS   # the shield's layer redraws under a screen that pauses the tree
	_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	_view.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF   # no slide-in on first show (as chat_bar.gd)
	_view.draw.connect(_draw_icons)
	add_child(_view)
	_shield_layer.layer = SHIELD_LAYER
	add_child(_shield_layer)
	_shield_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shield_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_shield_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	_shield_view.draw.connect(_draw_shield)
	_shield_layer.add_child(_shield_view)
	_tip_layer.layer = TIP_LAYER
	add_child(_tip_layer)
	_tip_node.draw.connect(_draw_tip)
	_tip_layer.add_child(_tip_node)


func _process(delta: float) -> void:
	_view.queue_redraw()
	_shield_view.queue_redraw()
	_tip_tick(delta)


## The tooltip text for an effect entry (or Shield's pool): its name, what it does, the time or pool left.
static func blurb(nm: String, id: int, left: String) -> String:
	var what := str(BLURBS.get(id, ""))
	var t := nm if nm != "" else str(Spells.template(id).get("name", ""))
	if what != "":
		t += ". " + what.trim_suffix(".")
	return t + (" (%s left)." % left if left != "" else ".")


func _layout_k() -> Array:
	var vp := get_viewport().get_visible_rect().size if is_inside_tree() else LAYOUT
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	return [k, Vector2.ZERO]   # the icon row hangs off the window's top-left corner (widescreen too)


## The pointer at a layout point (tests call it directly).
func hover(at: Vector2) -> void:
	var key := _key_at(at)
	if key != _tip_key:
		_tip_key = key
		if key != _tip_shown:
			_tip_shown = ""
	if absf(at.x - _tip_at.x) >= 4.0 or absf(at.y - _tip_at.y) >= 4.0:
		_tip_at = at
		_tip_still = 0.0
		if tooltip != "":
			tooltip = ""
			_tip_node.queue_redraw()


## The icon under a layout point: "<icon>@<place>" ("" for none), and its tooltip text now.
func _key_at(at: Vector2) -> String:
	for i: Dictionary in placed():
		if Rect2(i["at"], i["size"]).has_point(at):
			return "%d@%s" % [int(i["icon"]), i["at"]]
	return ""


func _tip_text(key: String) -> String:
	for i: Dictionary in placed():
		if "%d@%s" % [int(i["icon"]), i["at"]] == key:
			return str(i["tip"])
	return ""


func _input(e: InputEvent) -> void:
	if e is InputEventMouseMotion and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		var lk := _layout_k()
		hover(((e as InputEventMouseMotion).position - (lk[1] as Vector2)) / float(lk[0]))


func _tip_tick(delta: float) -> void:
	var off := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or placed().is_empty()
	if off or _tip_key == "":
		_tip_key = "" if off else _tip_key
		if tooltip != "":
			tooltip = ""
			_tip_node.queue_redraw()
		return
	if tooltip != "":
		var now_text := _tip_text(_tip_key)   # the time left counts down while it is up
		if now_text != tooltip:
			tooltip = now_text
			_tip_node.queue_redraw()
		return
	if _tip_shown == _tip_key:
		return
	_tip_still += delta * 1000.0
	if _tip_still > TIP_MS:
		tooltip = _tip_text(_tip_key)
		_tip_shown = _tip_key
		_tip_node.queue_redraw()


func _draw_tip() -> void:
	if tooltip == "":
		return
	var lk := _layout_k()
	var k: float = lk[0]
	var f1: RefCounted = BsFont.load_font(1)
	var tw := float(f1.measure(tooltip)) if f1 else tooltip.length() * 8.0
	var at := _tip_at + Vector2(12, 14)   # below and right of the pointer: the icons sit at the top edge
	at.x = clampf(at.x, 4.0, maxf(4.0, LAYOUT.x - 8.0 - tw))
	_tip_node.draw_set_transform((lk[1] as Vector2) + at * k, 0.0, Vector2(k, k))
	preload("res://scripts/message_line.gd").draw_boxed(_tip_node, Vector2.ZERO, tooltip)
	_tip_node.draw_set_transform(Vector2.ZERO)


static func sprite(icon: int) -> Dictionary:
	if _sprites.is_empty():
		var j: Variant = Data.read_json(Data.build_dir.path_join("spells/sprites.json"))
		_sprites = j if j is Dictionary else {"_": []}
	var e: Array = _sprites.get("SYMB%02d" % posmod(icon, Spells.ICON_COUNT), [])
	return e[0] if not e.is_empty() and e[0] is Dictionary else {}


## The icons to draw for a player record at `now` (the effects' clock, player game_ms) with the frame clock
## `clock` (the blink, [0x421FBC]): [{"icon", "at" (640x480 point), "size", "shown", "text"}]. `original` drops
## the port's extras (the text, the wrapped icon).
static func icons(stats: Dictionary, now: int, clock: int, original: bool, shield_ms := 0.0, locked := false) -> Array:
	var out := []
	var cur := {"at": START}   # a lambda captures locals by value: the pen lives in a dictionary
	var blink_on := posmod(clock, 1000) < 500
	var place := func(icon: int, shown: bool, text: String, dim := false, tip := "") -> void:
		var e := sprite(icon)
		var size := Vector2(e["size"][0], e["size"][1]) if not e.is_empty() else Vector2(48, 44)
		var fit := 0.0   # modern: the image's scale inside its slot (0 = drawn as it is, the original's)
		if not original:
			fit = minf(SLOT.x / size.x, SLOT.y / size.y)
			size = SLOT + Vector2(SLOT_GAP, 0)
		var at: Vector2 = cur["at"]
		if at.x + size.x > RIGHT:
			cur["at"] = Vector2(START.x, at.y + size.y + ROW_GAP)
			if original:
				return   # code (0x290DF): the wrapping icon is skipped
			at = cur["at"]
		out.append({"icon": icon, "at": at, "size": size, "shown": shown, "text": "" if original else text, "dim": dim, "tip": tip,
			"fit": fit})
		cur["at"] = at + Vector2(size.x, 0)
	var fx: Variant = stats.get("effects")
	if fx != null:
		for e: Dictionary in fx.list:
			if bool(e.get("permanent", false)) or not e.has("icon"):
				continue   # icon 0: the race bonus (0x3BA94 passes none)
			var expires := int(e["expires"])
			if expires <= now:
				continue   # gone at the next object scan (0x453E0)
			var shown := (expires >= BLINK_MS if original else expires - now >= BLINK_MS) or (expires - now < BLINK_MS and blink_on)
			var cf := int(e.get("flags", 0)) & CLOAK_FLAGS
			var dim := cf != 0 and not original and not Spells.original_effects() and int(stats.get("cloak", 0)) & cf == 0
			var secs := ceili(float(expires - now) / 1000.0)
			place.call(int(e["icon"]), shown, "%ds" % secs, dim, blurb(str(e.get("name", "")), int(e.get("id", 0)), "%d s" % secs))
	var pool := int(stats.get("shield", 0))
	if pool > 0:
		var t := Spells.template(Spells.SHIELD)
		place.call(int(t.get("icon", 0)), pool >= SHIELD_LOW or blink_on, str(pool), false,
			blurb(str(t.get("name", "Shield")), Spells.SHIELD, "%d points" % pool))
	if shield_ms > 0.0:   # the spawn shield, with its time left (in either icon mode: it is the port's)
		var secs := ceili(shield_ms / 1000.0)
		var n0 := out.size()
		place.call(int(Spells.template(Spells.INVISIBILITY).get("icon", 0)), true, "%ds" % secs, false, (SETUP_TIP % secs) if locked else SHIELD_TIP % [load("res://scripts/player.gd").attack_key_word(), secs])
		if out.size() > n0:
			out[-1]["text"] = "%ds" % secs
			out[-1]["shield"] = true
	return out


## The spawn shield (player.gd) as an effect icon (Invisibility's art) and, in its last COUNTDOWN_MS, a centred
## countdown line in the message font. Both go the moment the shield ends.
const SHIELD_TIP := "Spawn shield. You stay here unseen and unhurt until it ends. %s to unshield (%d s left)."
const SETUP_TIP := "Get ready. You stay here and nobody can be hurt until the match begins (%d s left)."
const COUNTDOWN_MS := 5000.0
const COUNTDOWN_Y := 150.0


## The countdown line for `shield_ms` left ("" outside the last 5 s).
## At a match start (`locked`) it reads "The match begins in 5", "4"...; after a respawn "Shield: 5"...
static func countdown(shield_ms: float, locked := false) -> String:
	if shield_ms <= 0.0 or shield_ms > COUNTDOWN_MS:
		return ""
	return ("The match begins in %d" if locked else "Shield: %d") % ceili(shield_ms / 1000.0)


func _shield_locked() -> bool:
	return player != null and is_instance_valid(player) and player.get("spawn_shield_locked") == true


func _shield_ms() -> float:
	var v: Variant = player.get("spawn_shield_ms") if player != null and is_instance_valid(player) else null
	return float(v) if v != null else 0.0


## Hidden while the options bar or a window that pauses the game (the spellbook bar, SAVE / LOAD) is up.
func hidden() -> bool:
	if player == null or not is_instance_valid(player):
		return true
	if is_inside_tree() and get_tree().paused:
		return true
	var bar: Variant = player.get("options_bar")
	return bar != null and is_instance_valid(bar) and bool(bar.get("is_open"))


## What is drawn now (tests).
func current() -> Array:
	return placed().filter(func(i: Dictionary) -> bool: return i["shown"])


## Every icon in its place, blinking ones too while they are off: the tooltip goes by these (a running-out icon's
## tooltip went away, or never came, in the blink's off half).
func placed() -> Array:
	var shield_up := shield_visible()
	if (hidden() and not shield_up) or not (player.get("stats") is Dictionary):
		return []
	var ms := int(player.get("game_ms")) if player.get("game_ms") != null else 0
	var list := icons(player.stats, ms, ms, Settings.original_effect_icons(), _shield_ms(), _shield_locked())
	if hidden():   # a screen is up: only the shield's icon stays (its place in the row kept)
		list = list.filter(func(i: Dictionary) -> bool: return bool(i.get("shield", false)))
	return list


## The spawn shield is up for a live player: its icon and countdown show whatever screen is open.
func shield_visible() -> bool:
	return player != null and is_instance_valid(player) and _shield_ms() > 0.0 and not bool(player.get("dead"))


## The countdown line shown now (tests): "" outside the last 5 s of a shield.
func countdown_now() -> String:
	return countdown(_shield_ms(), _shield_locked()) if shield_visible() else ""


func _draw_icons() -> void:
	_draw_list(_view, current().filter(func(i: Dictionary) -> bool: return not bool(i.get("shield", false))))


func _draw_shield() -> void:
	var view := _shield_view
	var list := current().filter(func(i: Dictionary) -> bool: return bool(i.get("shield", false)))
	var cd := countdown_now()
	if list.is_empty() and cd == "":
		return
	var vp := view.get_viewport_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	view.draw_set_transform(Vector2(roundf((vp.x - LAYOUT.x * k) / 2.0), 0), 0.0, Vector2(k, k))
	var f1: RefCounted = BsFont.load_font(1)
	if cd != "" and f1 != null:
		f1.draw(view, Vector2(roundf((LAYOUT.x - f1.measure(cd)) / 2.0) + 1, COUNTDOWN_Y + 1), cd, Color(0, 0, 0, 0.8))
		f1.draw(view, Vector2(roundf((LAYOUT.x - f1.measure(cd)) / 2.0), COUNTDOWN_Y), cd)
	_draw_list(view, list)


func _draw_list(view: Control, list: Array) -> void:
	if list.is_empty():
		return
	var vp := view.get_viewport_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	view.draw_set_transform(Vector2.ZERO, 0.0, Vector2(k, k))   # anchored to the window's top-left corner
	var font: RefCounted = BsFont.load_font(TEXT_FONT)
	for i: Dictionary in list:
		var e := sprite(int(i["icon"]))
		if e.is_empty():
			continue
		var file: String = e["frames"][0]
		if not _tex.has(file):
			_tex[file] = Data.load_png(Data.build_dir.path_join("spells").path_join(file))
		var at: Vector2 = i["at"] + Vector2(e["offset"][0], e["offset"][1])   # assumed: the BSI offset, as the bar
		var tint := Color(DIM, DIM, DIM) if bool(i.get("dim", false)) else Color.WHITE
		var fit := float(i.get("fit", 0.0))
		if _tex[file] != null and fit > 0.0:   # modern: scaled to fit its slot, centred in it
			var sz := (_tex[file] as Texture2D).get_size() * fit
			view.draw_texture_rect(_tex[file], Rect2(i["at"] + ((SLOT - sz) / 2.0).round(), sz), false, tint)
		elif _tex[file] != null:
			view.draw_texture(_tex[file], at, tint)
		if font != null and str(i["text"]) != "":
			var t := str(i["text"])
			var box: Vector2 = SLOT if fit > 0.0 else i["size"]
			var tx: Vector2 = i["at"] + Vector2((float(box.x) - font.measure(t)) / 2.0, float(box.y) + 1.0)
			font.draw(view, tx + Vector2(1, 1), t, Color(0, 0, 0, 0.8))
			font.draw(view, tx, t)
