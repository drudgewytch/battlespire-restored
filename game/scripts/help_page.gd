extends CanvasLayer
## Help pages (GAME.EXE 0x20D33(topic, pages, forced) section 5). Each page is HELP%02d.BSI (topic + page), a full 640
## x 480 picture with the text baked in.
## - Close is the reverse.
## - Hit boxes (code): YES (275-294, 451-462) / NO (301-318, 451-462) set the one global auto pop-up flag at once
##   (0x16FFCD, Settings.auto_help; HYES00 / HNO000 show the choice); DONE (567-634, 436-467); NEXT (494-560,
##   438-467) while more pages follow; PREVIOUS (368-489, 438-469) after the first; Esc closes.
## - Auto pop-ups (0x20C5D): queue_auto fires 12 ticks after a screen opens, unless the flag is off or the character's
##   help_seen has the topic (player +0x242, one bit per topic); every display sets it. Port: turning AUTO HELP on
##   clears it (Settings.help_epoch); creation's screens (no character) remember it for the run. the flag is on by
##   default (it was off).
## - Pauses like the inventory, and unpauses once on close (only if it paused).
## - Frees the mouse while it's up and hands mouselook back on close (the auto pop-up at level start came up over
##   mouselook with no cursor, so NEXT / DONE couldn't be clicked).

signal closed

const Backdrop := preload("res://scripts/backdrop.gd")
const Settings := preload("res://scripts/settings.gd")
const SparkleFade := preload("res://scripts/sparkle_fade.gd")
const MouseMode := preload("res://scripts/mouse_mode.gd")
const UiStack := preload("res://scripts/ui_stack.gd")
const HelpKeys := preload("res://scripts/help_keys.gd")
const HelpText := preload("res://scripts/help_text.gd")
const LAYOUT := Vector2(640, 480)
const SHRINK_MS := 660.0                 # code: 12 ticks x 55 ms, time-based
const AUTO_DELAY_MS := 12 * 54.925       # code (0x20CBE): 12 ticks after the screen opens
const YES := Rect2(275, 451, 19, 11)     # code: inclusive x0..x1 / y0..y1
const NO := Rect2(301, 451, 17, 11)
const DONE := Rect2(567, 436, 67, 31)
const NEXT := Rect2(494, 438, 66, 29)
const PREVIOUS := Rect2(368, 438, 121, 31)

var topic := -1
var page := 0
var pages := 1
var opening_ms := -1.0   # counting up 0 -> 660 while opening, -1 when idle
var closing_ms := -1.0
var _root := Node2D.new()
var _art := Sprite2D.new()
var _thumb := Sprite2D.new()
var _yes := Sprite2D.new()
var _no := Sprite2D.new()
var _paused_by_me := false
var _queued := []        # [topic, pages, ms left, player]
var _who: Node = null      # whose help_seen the page marks
var _mouse_before := -1  # the mouse mode found on opening (-1: none taken)
var _vp_override := Vector2.ZERO   # tests: lay out for this window size
var capture_override: Image = null    # tests: stands in for the window's frame (a 640 x 480 layout image)
var hold_auto := Callable()           # true while a due auto pop-up must wait (level_viewer: not in play yet)
var capture_filter := Callable()      # the screen under the help: fn(img: Image, k: float), k = pixels per layout unit


func _ready() -> void:
	layer = 15
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	Backdrop.add_to(self)
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF   # the shrink is per frame, time-based
	for s: Sprite2D in [_art, _thumb, _yes, _no]:
		s.centered = false
		_root.add_child(s)
	_yes.position = Vector2(274, 450)
	_no.position = Vector2(300, 450)
	add_child(_root)
	_layout()
	get_viewport().size_changed.connect(_layout)


## Fitted and centred like the other 640 x 480 screens (menu_screen.gd's FULL place).
func _layout() -> void:
	var vp := _vp_override if _vp_override != Vector2.ZERO else get_viewport().get_visible_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	_root.scale = Vector2(k, k)
	_root.position = (vp - LAYOUT * k) / 2.0


func layout_for(vp: Vector2) -> void:
	_vp_override = vp
	_layout()


## Where the 640 x 480 page sits in the window (screen pixels).
func layout_rect() -> Rect2:
	return Rect2(_root.position, LAYOUT * _root.scale.x)


func to_screen(p: Vector2) -> Vector2:
	return _root.position + p * _root.scale.x


static func _png(nm: String) -> String:
	for dir: String in ["menus/ui", "spells/ui"]:
		var p := Data.build_dir.path_join(dir).path_join(nm + "_0_0.png")
		if FileAccess.file_exists(p):
			return p
	return ""


static func rect_at(t: float) -> Rect2:
	var x0 := 160.0 - t * 160.0 / SHRINK_MS
	var y0 := 121.0 - t * 121.0 / SHRINK_MS
	var x1 := 479.0 + t * 160.0 / SHRINK_MS
	var y1 := 360.0 + t * 119.0 / SHRINK_MS
	return Rect2(x0, y0, x1 - x0 + 1.0, y1 - y0 + 1.0)


func thumb_rect() -> Rect2:
	var t := 0.0
	if opening_ms >= 0.0:
		t = SHRINK_MS - opening_ms
	elif closing_ms >= 0.0:
		t = closing_ms
	return rect_at(clampf(t, 0.0, SHRINK_MS))


## Show a topic (0x20D33). False when its page isn't exported. `who` = the player whose help_seen bit is set.
func show_topic(n: int, page_count := 1, who: Node = null) -> bool:
	var png := _png("HELP%02d" % n)
	if png == "":
		return false
	var cap: Texture2D = _capture_layout() if not visible else _thumb.texture
	if not visible:
		_mouse_before = MouseMode.get_mode()
		MouseMode.set_mode(Input.MOUSE_MODE_VISIBLE)
	topic = n
	_who = who
	pages = maxi(page_count, 1)
	page = 0
	_thumb.texture = cap
	_show_page()
	mark_seen(who, n)
	visible = true
	UiStack.push(self)
	_gate_on()
	opening_ms = 0.0
	closing_ms = -1.0
	_place_thumb()
	if not get_tree().paused:
		get_tree().paused = true
		_paused_by_me = true
	return true


## Creation's screens have no character yet: their pages count as seen for this run of the game.
static var _run_seen := []
static var _run_epoch := -1


static func mark_seen(who: Node, n: int) -> void:
	if who == null:
		if not _run_seen.has(n):
			_run_seen.append(n)
		return
	if not (who.get("stats") is Dictionary):
		return
	var seen_ids: Array = who.stats.get("help_seen", [])
	if not seen_ids.has(n):
		seen_ids.append(n)
	who.stats["help_seen"] = seen_ids


static func seen(who: Node, n: int) -> bool:
	if who == null:
		return _run_seen.has(n)
	return who.get("stats") is Dictionary and (who.stats.get("help_seen", []) as Array).has(n)


## A character (or creation's run list) seen under an older AUTO HELP epoch starts over (Settings.help_epoch).
static func catch_up(who: Node) -> void:
	var epoch := Settings.help_epoch()
	if who == null:
		if _run_epoch != epoch:
			_run_epoch = epoch
			_run_seen.clear()
		return
	if who.get("stats") is Dictionary and int(who.stats.get("help_epoch", 0)) != epoch:
		who.stats["help_seen"] = []
		who.stats["help_epoch"] = epoch


## A page's art. Modern (any switch modern, Settings.help_pages_original): the scrolls that name keys or describe changed screens re-lettered with the
## port's words and the player's keys (help_text.gd), the other keys painted over (help_keys.gd). Original: the
## painted page (every switch original), with only rebound keys painted over (none with the original's keys).
static func page_texture(n: int) -> Texture2D:
	var tex: Texture2D = Data.load_png(_png("HELP%02d" % n))
	if tex == null or Settings.original_help_keys():
		return tex
	var img := tex.get_image()
	var ctrl := Settings.controls()
	var out := img
	if not Settings.help_pages_original():
		out = HelpText.patch(img, n, ctrl)
	out = HelpKeys.patch(out, n, ctrl, HelpText.blocks_for(n) if out != img else [])
	return tex if out == img else ImageTexture.create_from_image(out)


## no automatic help in multiplayer flows: a network session, or the multiplayer menus (multi_front.gd) up.
## The "?" buttons still open help.
func multiplayer_flow() -> bool:
	var net: Node = get_node_or_null("/root/Net")
	if net != null and net.has_method("active") and bool(net.active()):
		return true
	return is_inside_tree() and not get_tree().get_nodes_in_group("multi_front").is_empty()


## Queue an automatic pop-up (0x20C5D): 12 ticks later, unless auto help is off or the character has seen it.
func queue_auto(n: int, page_count: int, who: Node) -> void:
	if not Settings.auto_help() or multiplayer_flow():
		return
	catch_up(who)
	if seen(who, n):
		return
	_queued = [n, page_count, AUTO_DELAY_MS, who]


func _show_page() -> void:
	_art.texture = page_texture(topic + page)
	var on := Settings.auto_help()
	_yes.texture = Data.load_png(_png("HYES00")) if on else null
	_no.texture = null if on else Data.load_png(_png("HNO000"))


func _place_thumb() -> void:
	var r := thumb_rect()
	_thumb.position = r.position
	if _thumb.texture != null:
		var ts := _thumb.texture.get_size()
		if ts.x > 0.0 and ts.y > 0.0:
			_thumb.scale = r.size / ts


## The window now, cropped to the part where the 640 x 480 layout sits (the port's 3D view is wider than 4:3);
## null in a headless run. The screen under the help may take a layer out of it (capture_filter: the character
## sheet's list box, which the original's snapshot 0x20BCE does not hold).
func _capture_layout() -> Texture2D:
	var crop: Image = null
	if capture_override != null:
		crop = capture_override.duplicate()
	elif DisplayServer.get_name() != "headless":
		var img := get_viewport().get_texture().get_image()
		if img == null:
			return null
		var vp := get_viewport().get_visible_rect().size
		var f := Vector2(img.get_size()) / vp   # the image can be larger than the window's units (screen scale)
		var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
		var r := Rect2(((vp - LAYOUT * k) / 2.0) * f, LAYOUT * k * f)
		crop = img.get_region(Rect2i(r.position.round(), r.size.round()).intersection(Rect2i(Vector2i.ZERO, img.get_size())))
	if crop == null or crop.is_empty():
		return null
	if capture_filter.is_valid():
		capture_filter.call(crop, float(crop.get_width()) / LAYOUT.x)
	return ImageTexture.create_from_image(crop)


func is_open() -> bool:
	return visible


## Start the close (the reverse shrink); the page goes after 660 ms.
func close() -> void:
	if not visible or closing_ms >= 0.0:
		return
	opening_ms = -1.0
	closing_ms = 0.0


func _finish_close() -> void:
	visible = false
	_gate_off()
	UiStack.remove(self)
	closing_ms = -1.0
	topic = -1
	if _paused_by_me:
		_paused_by_me = false
		get_tree().paused = false
	if _mouse_before == Input.MOUSE_MODE_CAPTURED and MouseMode.get_mode() == Input.MOUSE_MODE_VISIBLE:
		MouseMode.set_mode(Input.MOUSE_MODE_CAPTURED)   # mouselook back (a screen under the help keeps it free)
	_mouse_before = -1
	closed.emit()


## Close at once (the screen underneath is going away).
func close_now() -> void:
	if visible:
		_finish_close()
	_queued = []


func advance(ms: float) -> void:
	if not _queued.is_empty():
		_queued[2] = maxf(float(_queued[2]) - ms, 0.0)
		# due: shown now, unless this page is already up or the maintainer holds it (the level's play view while a room,
		# a menu or another screen is up): then it waits, and shows once the way is clear
		if _queued[2] <= 0.0 and not visible and not (hold_auto.is_valid() and bool(hold_auto.call())):
			var q := _queued
			_queued = []
			show_topic(int(q[0]), int(q[1]), q[3])
	if opening_ms >= 0.0:
		opening_ms += ms
		if opening_ms >= SHRINK_MS:
			opening_ms = -1.0
		_place_thumb()
	elif closing_ms >= 0.0:
		closing_ms += ms
		_place_thumb()
		if closing_ms >= SHRINK_MS:
			_finish_close()


func _process(delta: float) -> void:
	advance(delta * 1000.0)


static func _in(r: Rect2, p: Vector2) -> bool:
	return p.x >= r.position.x and p.x <= r.end.x and p.y >= r.position.y and p.y <= r.end.y


## A left click at a layout point.
func click(p: Vector2) -> void:
	if _in(YES, p):
		Settings.set_auto_help(true)   # code: written at once (0x2EEFD)
		catch_up(_who)   # a new epoch (off -> on): this page, on screen now, stays seen
		mark_seen(_who, topic)
		_show_page()
	elif _in(NO, p):
		Settings.set_auto_help(false)
		_show_page()
	elif _in(DONE, p):
		close()
	elif _in(NEXT, p) and page < pages - 1:
		page += 1
		_show_page()
	elif _in(PREVIOUS, p) and page > 0:
		page -= 1
		_show_page()


## Modal (DONE also hit the room's Quit underneath): while a page is up it takes every key and click first.
## Screens read input in their own _input, and those added after the help's owner get it before the help does, so a
## gate node kept last under the root (the first to see input) hands each event to the page on top.
class Gate extends Node:
	var page: CanvasLayer = null

	func _input(e: InputEvent) -> void:
		if page != null and is_instance_valid(page) and page.visible:
			get_viewport().set_input_as_handled()
			page.take(e)


static var _gate: Gate = null


func _gate_on() -> void:
	if not is_inside_tree():
		return
	var root := get_tree().root
	if _gate == null or not is_instance_valid(_gate):
		_gate = Gate.new()
		_gate.name = "help_gate"
		_gate.process_mode = Node.PROCESS_MODE_ALWAYS
		root.add_child.call_deferred(_gate)   # deferred: a page may open while the tree is busy
	elif _gate.get_parent() == root:
		root.move_child(_gate, root.get_child_count() - 1)   # still the last: the first to see input
	_gate.page = self


func _gate_off() -> void:
	if _gate != null and is_instance_valid(_gate) and _gate.page == self:
		_gate.page = null


func _input(e: InputEvent) -> void:
	if not visible:
		return
	get_viewport().set_input_as_handled()
	take(e)


## An input event while the page is up: Esc or a left click act, everything else just stops here.
func take(e: InputEvent) -> void:
	if closing_ms >= 0.0:
		return
	if e is InputEventKey and e.pressed and not e.echo and (e as InputEventKey).keycode == KEY_ESCAPE:
		close()
	elif e is InputEventMouseButton and e.pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		click(((e as InputEventMouseButton).position - _root.position) / _root.scale.x)
