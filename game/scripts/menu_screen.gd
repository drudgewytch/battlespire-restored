extends CanvasLayer
## One 640 x 480 menu screen, as GAME.EXE's menu machinery runs them (code 0x32927 front end / 0x32A3D in game):
## a BSI picture plus a table of 23-byte buttons (x0, y0, x1, y1, flags, hot-key scancode, handler) and a parallel
## tooltip table, read from the player's GAME.EXE into build/menus/menus.json. Hit boxes are inclusive rects in
## layout units. Hot keys are scancodes (bindings.gd's map). Buttons with flag 0x04 are sliders (drag).
## Tooltips (0x125BD): after the mouse has stayed within 4 px for more than 18 BIOS ticks (about 989 ms), shown
## once per hover (0x170070), hidden on a 4 px move or any click; drawn in the grey box near the cursor (S28).
## The game cursor (CURS00) replaces the system arrow; it stays through play (app.gd's _swap puts the arrow back
## only for the developer tools). A full 640 x 480 picture comes in with
## the sparkle fade (sparkle_fade.gd); smaller ones (the options bar, SCREEN00, SURE00) are hard cuts.

signal pressed(index: int)
signal dragged(index: int, x: float)
signal other_key(e: InputEventKey)   # a key press no hot key took (screens' own keys)
signal clicked_empty(at: Vector2)    # a left click no button took (lists and pickers drawn by the screen)
signal right_pressed(index: int)     # a right click on a button (the class sheet's x10 steps)
signal released                      # a mouse button came up (hold-repeat ends)
signal wheel(step: int)              # the mouse wheel: -1 up, +1 down (lists scroll by it)
signal press_started(index: int)     # the pressed look began on a button (tests)

const Backdrop := preload("res://scripts/backdrop.gd")
const Bindings := preload("res://scripts/bindings.gd")
const MenuMessages := preload("res://scripts/menu_messages.gd")
const MessageLine := preload("res://scripts/message_line.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const SparkleFade := preload("res://scripts/sparkle_fade.gd")
const Hud := preload("res://scripts/hud.gd")
const UiStack := preload("res://scripts/ui_stack.gd")
const TipBox := preload("res://scripts/tip_box.gd")

const LAYOUT := Vector2(640, 480)
const TICK_MS := 54.925             # one BIOS tick
const TOOLTIP_TICKS := 18           # code (0x125BD): more than 18 ticks at rest
const TOOLTIP_MOVE := 4.0           # code: |dx| < 4 and |dy| < 4
const FLAG_DRAG := 0x04
const CURSOR_HOTSPOT := Vector2(12, 13)   # the centre of CURS00's "+" (its bars: x 10-14, y 11-15); assumed: the original's hot spot
const CURSOR_SHADOW := 7                  # code (0x123AE / 0x123F8): the menus' cursor shadow, 7 px down and right

## The pressed look (port screens only: press_fx): a clicked or keyed button sinks (shrinks a little and darkens inside
## its round-ended outline) and springs back over PRESS_MS, drawn over the screen's art through the screen texture so
## it works on any art (baked pictures, drawn pills, text buttons).
const PRESS_MS := 150.0
const PRESS_IN := 0.3                # the share of PRESS_MS spent going down; the rest springs back
const PRESS_SHRINK := 0.05           # at the bottom: 5 % smaller
const PRESS_DARK := 0.28             # at the bottom: 28 % darker
const PRESS_SHADER := """shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
uniform vec4 rect;
uniform float amount;
uniform float px;
uniform float shrink;
uniform float dark;
varying vec2 local;
void vertex() { local = VERTEX; }
void fragment() {
	vec2 c = rect.xy + rect.zw * 0.5;
	float k = 1.0 - shrink * amount;
	vec2 src = c + (local - c) / k;
	vec4 col = texture(screen_tex, SCREEN_UV + (src - local) * px * SCREEN_PIXEL_SIZE);
	vec2 half_size = rect.zw * 0.5 * k;
	float r = min(half_size.x, half_size.y);
	vec2 q = abs(local - c) - (half_size - vec2(r));
	float d = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
	float inside = 1.0 - smoothstep(-1.0, 0.5, d);
	COLOR = vec4(col.rgb * (1.0 - dark * amount * inside), 1.0);
}
"""

enum Place { FULL, OVERLAY, HUD }   # 640 x 480 fitted with black bars / fitted, no bars / with the HUD's scale

static var cursor_set := false      # the game cursor is in use (tests)
static var cursor_shadow := false
static var _shadow_cursor: Texture2D = null
static var _shadow_cursor_of: Texture2D = null
static var _ui: Variant = null
static var _tex_cache := {}
static var _press_shader: Shader = null

var place := Place.FULL
var pause_world := false
var modal := true
var picture := ""
var buttons: Array = []             # {rect: Rect2 (x0, y0, w, h; inclusive ends), key, flags, tooltip}
var is_open := false
var tooltip := ""
var tooltip_at := Vector2.ZERO
var root := Node2D.new()
var art := Sprite2D.new()
var messages := MenuMessages.new()
var fade: CanvasLayer = null
var _top := Node2D.new()            # the tooltip, on its own top layer
var _tip_layer := CanvasLayer.new()
var _tip_root := Node2D.new()
var _backdrop: ColorRect = null
var _mouse := Vector2(-100, -100)
var _anchor := Vector2(-100, -100)
var _hover := -1
var _still_ms := 0.0
var _last_shown := -1
var _drag := -1
var _paused_by_me := false
var _vp_override := Vector2.ZERO    # tests: lay out for this window size
var last_click := Vector2.ZERO      # the layout point of the last click (buttons that read x)
var text_entry := false             # a field is being typed in; keys skip the hot keys (the editor is modal)
var press_fx := false               # the pressed look on this screen's buttons (port screens)
var _press := Node2D.new()          # draws the pressed look, above the screen's art (the tooltip's old place)
var _press_rect := Rect2()
var _press_i := -1
var _press_ms := 0.0
var press_hold := false             # comparison shots: the pressed look held where it is


static func ui_meta() -> Dictionary:
	if _ui == null:
		var m: Variant = Data.read_json(Data.build_dir.path_join("menus/ui/images.json"))
		_ui = m if m is Dictionary else {}
		for extra: String in ["creation_images.json", "saveload_images.json", "multi_images.json"]:
			var c: Variant = Data.read_json(Data.build_dir.path_join("menus/ui").path_join(extra))
			if c is Dictionary:
				for k: String in c:
					if not (_ui as Dictionary).has(k):
						_ui[k] = c[k]
	return _ui


static func entry(nm: String) -> Dictionary:
	var e: Array = ui_meta().get(nm, [])
	return e[0] if not e.is_empty() else {}


static func texture(nm: String, frame := 0) -> Texture2D:
	var e := entry(nm)
	if e.is_empty():
		return null
	var frames: Array = e["frames"]
	var f := str(frames[clampi(frame, 0, frames.size() - 1)])
	if not _tex_cache.has(f):
		_tex_cache[f] = Data.load_png(Data.build_dir.path_join("menus/ui").path_join(f))
	return _tex_cache[f]


static func offset_of(nm: String) -> Vector2:
	var e := entry(nm)
	return Vector2(e["offset"][0], e["offset"][1]) if not e.is_empty() else Vector2.ZERO


static func size_of(nm: String) -> Vector2i:
	var e := entry(nm)
	return Vector2i(e["size"][0], e["size"][1]) if not e.is_empty() else Vector2i.ZERO


## A button table from menus.json by screen name.
static func table(nm: String) -> Array:
	return Bindings.menus().get("tables", {}).get(nm, {}).get("buttons", [])


## A sprite at its BSI offset, added under the screen's root (overlays: lamps, tags, fills).
func add_art(nm: String, frame := 0) -> Sprite2D:
	var s := Sprite2D.new()
	s.centered = false
	s.texture = texture(nm, frame)
	s.position = offset_of(nm)
	root.add_child(s)
	root.move_child(s, root.get_child_count() - 3)   # under the messages and the tooltip
	return s


func _init() -> void:
	layer = 14
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false


func _ready() -> void:
	if place == Place.FULL:
		_backdrop = Backdrop.add_to(self)
	root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF   # screens move in whole frames
	art.centered = false
	root.add_child(art)
	root.add_child(messages)
	_top.draw.connect(_draw_top)
	_tip_layer.layer = Hud.TIP_LAYER   # tooltips draw above every screen and bar
	_tip_layer.visible = visible
	visibility_changed.connect(func() -> void: _tip_layer.visible = visible)   # a nested layer doesn't follow its parent
	_tip_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_tip_root.add_child(_top)
	_tip_layer.add_child(_tip_root)
	if _press_shader == null:
		_press_shader = Shader.new()
		_press_shader.code = PRESS_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = _press_shader
	_press.material = mat
	_press.draw.connect(_draw_press)
	root.add_child(_press)   # the tooltip's old place: screens insert their art at get_child_count() - 3
	add_child(root)
	add_child(_tip_layer)
	_layout()
	get_viewport().size_changed.connect(_layout)


## picture = a BSI name in build/menus/ui; tbl = menus.json button records.
func setup(pic: String, tbl: Array) -> void:
	picture = pic
	_end_press()
	art.texture = texture(pic)
	if pic.begins_with("CHAR") or pic.begins_with("CSCR"):   # the sheets' attribute pills in capitals
		var relettered: Texture2D = load("res://scripts/stat_labels.gd").texture(pic)
		if relettered != null:
			art.texture = relettered
	art.position = offset_of(pic)
	buttons = []
	for b: Dictionary in tbl:
		var r: Array = b["rect"]
		buttons.append({"rect": Rect2(r[0], r[1], r[2] - r[0], r[3] - r[1]),
			"key": b.get("key"), "flags": int((b.get("flags", [0]) as Array)[0]), "tooltip": str(b.get("tooltip", ""))})


func _layout() -> void:
	var vp := _vp_override if _vp_override != Vector2.ZERO else get_viewport().get_visible_rect().size
	var k: float
	if place == Place.HUD:
		k = float(Hud.scale_for(vp))
		root.position = Vector2(roundf((vp.x - LAYOUT.x * k) / 2.0), vp.y - LAYOUT.y * k)
	else:
		k = minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
		root.position = (vp - LAYOUT * k) / 2.0
	root.scale = Vector2(k, k)
	_tip_root.position = root.position
	_tip_root.scale = root.scale


func layout_for(vp: Vector2) -> void:
	_vp_override = vp
	_layout()


func to_layout(screen: Vector2) -> Vector2:
	return (screen - root.position) / root.scale.x


func to_screen(p: Vector2) -> Vector2:
	return root.position + p * root.scale.x


## Where the 640 x 480 layout sits in the window (screen pixels).
func layout_rect() -> Rect2:
	return Rect2(root.position, LAYOUT * root.scale.x)


func open(with_fade := true) -> void:
	if is_open:
		return
	var old: Texture2D = null
	var fading := with_fade and SparkleFade.wanted(size_of(picture)) and is_inside_tree()
	if fading:
		old = SparkleFade.capture(get_viewport())
	is_open = true
	visible = true
	_hover = -1
	_last_shown = -1
	tooltip = ""
	_top.queue_redraw()
	UiStack.push(self)
	use_game_cursor(true)
	if pause_world and not get_tree().paused:
		get_tree().paused = true
		_paused_by_me = true
	if fading:
		if fade == null:
			fade = SparkleFade.new()
			add_child(fade)
		fade.start(old, layout_rect())


## A picture change while open: the sparkle fade from `old` when the new picture is 640 x 480, else a cut.
func start_fade(old: Texture2D) -> void:
	tooltip = ""
	_hover = -1
	_last_shown = -1
	_top.queue_redraw()
	if not SparkleFade.wanted(size_of(picture)) or not is_inside_tree():
		return
	if fade == null:
		fade = SparkleFade.new()
		add_child(fade)
	fade.start(old, layout_rect())


func close() -> void:
	if not is_open:
		return
	is_open = false
	visible = false
	hide_tooltip()
	UiStack.remove(self)
	_drag = -1
	_end_press()
	if _paused_by_me:
		_paused_by_me = false
		# another pausing screen still up (one that opened while this one held the pause: the options bar a load from
		# it reopens on the new level before the old level's bar goes) takes the pause over instead of losing it
		UiStack._prune()
		for n: Variant in UiStack._up:
			if n != self and n.get("pause_world") == true and n.get("is_open") == true:
				n.set("_paused_by_me", true)
				return
		get_tree().paused = false


## A screen freed with its level (a level change underneath) never leaves the game paused or the cursor changed.
func _exit_tree() -> void:
	close()


## GAME.EXE's cursor routine (0x12351) draws CURS00 twice while play isn't running (the in-play flag 0x16FFBB clear:
## the front end, a window or bar over the view): first 7 px down and right with the shadow flag 0xEC06C, whose blit
## (0x15100) halves the screen's colour under each of its non-zero pixels (the table 0xEBFFB: every channel / 2), then
## the cursor itself. In play (the + over the bar, Enter held, cursor mode: 0x124BB) CURS00 alone. Half the colour
## under it is black at alpha 0.5 over it, so the shadow is baked into the cursor's image (cursor_texture); the hot
## spot stays, the shadow only reaching right and down.
static func use_game_cursor(on: bool, shadow := true) -> void:
	if on:
		var t := cursor_texture(shadow)
		if t != null:
			Input.set_custom_mouse_cursor(t, Input.CURSOR_ARROW, CURSOR_HOTSPOT)
		cursor_set = true
		cursor_shadow = shadow
	else:
		Input.set_custom_mouse_cursor(null)
		cursor_set = false
		cursor_shadow = false


## CURS00, with the menus' shadow under it when `shadow` (use_game_cursor).
static func cursor_texture(shadow: bool) -> Texture2D:
	var t := texture("CURS00")
	if t == null or not shadow:
		return t
	if _shadow_cursor_of != t:
		var a := t.get_image()
		a.convert(Image.FORMAT_RGBA8)
		var img := Image.create_empty(a.get_width() + CURSOR_SHADOW, a.get_height() + CURSOR_SHADOW, false, Image.FORMAT_RGBA8)
		for y in a.get_height():
			for x in a.get_width():
				if a.get_pixel(x, y).a > 0.0:
					img.set_pixel(x + CURSOR_SHADOW, y + CURSOR_SHADOW, Color(0, 0, 0, 0.5))
		for y in a.get_height():
			for x in a.get_width():
				var c := a.get_pixel(x, y)
				if c.a > 0.0:
					img.set_pixel(x, y, c)
		_shadow_cursor = ImageTexture.create_from_image(img)
		_shadow_cursor_of = t
	return _shadow_cursor


func button_at(p: Vector2) -> int:
	for i in buttons.size():
		var r: Rect2 = buttons[i]["rect"]
		if p.x >= r.position.x and p.x <= r.end.x and p.y >= r.position.y and p.y <= r.end.y:
			return i
	return -1


## A left click at a layout point: true when a button took it.
func click(p: Vector2) -> bool:
	hide_tooltip()
	last_click = p
	var i := button_at(p)
	if i < 0:
		clicked_empty.emit(p)
		return false
	if int(buttons[i]["flags"]) & FLAG_DRAG:
		_drag = i
		dragged.emit(i, p.x)
	else:
		press_look(i)
		pressed.emit(i)
	return true


## A right click at a layout point: right_pressed for the button under it.
func right_click(p: Vector2) -> bool:
	hide_tooltip()
	last_click = p
	var i := button_at(p)
	if i >= 0:
		press_look(i)
		right_pressed.emit(i)
	return i >= 0


func release() -> void:
	_drag = -1
	released.emit()


## A key or mouse event against the hot keys: true when one matched.
func hot_key(e: InputEvent) -> bool:
	var code := Bindings.code_for_event(e)
	if code <= 0:
		return false
	for i in buttons.size():
		if buttons[i]["key"] != null and int(buttons[i]["key"]) == code:
			hide_tooltip()
			press_look(i)
			pressed.emit(i)
			return true
	return false


func hide_tooltip() -> void:
	if tooltip != "":
		tooltip = ""
		_top.queue_redraw()
	_still_ms = 0.0


## The mouse at a layout point (tooltip rule).
func mouse_at(p: Vector2) -> void:
	_mouse = p
	if _drag >= 0:
		dragged.emit(_drag, p.x)
	var h := button_at(p)
	if h != _hover:
		_hover = h
		if h != _last_shown:
			_last_shown = -1
	if absf(p.x - _anchor.x) >= TOOLTIP_MOVE or absf(p.y - _anchor.y) >= TOOLTIP_MOVE:
		_anchor = p
		hide_tooltip()


func advance(ms: float) -> void:
	messages.tick(ms)
	if _press_i >= 0:
		if not press_hold:
			_press_ms += ms
		if _press_ms >= PRESS_MS:
			_end_press()
		else:
			(_press.material as ShaderMaterial).set_shader_parameter("amount", press_amount())
	if not UiStack.is_top(self):
		hide_tooltip()   # a screen (or help page) over this one hides its hotspots
		return
	if _hover < 0 or tooltip != "" or _last_shown == _hover:
		return
	_still_ms += ms
	if _still_ms > TOOLTIP_TICKS * TICK_MS:
		tooltip = str(buttons[_hover]["tooltip"])
		_last_shown = _hover
		tooltip_at = _mouse
		_top.queue_redraw()


func message(text: String) -> void:
	messages.add(text)


## The pressed look on button i (a click, a right click, its hot key, or a screen's own Enter): it sinks and springs
## back over PRESS_MS. Only on screens with press_fx; a slider (drag) button has none.
func press_look(i: int) -> void:
	if not press_fx or i < 0 or i >= buttons.size() or int(buttons[i]["flags"]) & FLAG_DRAG:
		return
	var r: Rect2 = buttons[i]["rect"]
	_press_rect = Rect2(r.position, r.size + Vector2.ONE)   # inclusive ends
	_press_i = i
	_press_ms = 0.0
	var mat := _press.material as ShaderMaterial
	mat.set_shader_parameter("rect", Vector4(_press_rect.position.x, _press_rect.position.y, _press_rect.size.x, _press_rect.size.y))
	mat.set_shader_parameter("px", root.scale.x)
	mat.set_shader_parameter("shrink", PRESS_SHRINK)
	mat.set_shader_parameter("dark", PRESS_DARK)
	mat.set_shader_parameter("amount", press_amount())
	_press.queue_redraw()
	press_started.emit(i)


## The button showing the pressed look, -1 when none (at rest).
func press_index() -> int:
	return _press_i


## How far down the pressed button is: 0 at rest, 1 at the bottom (an ease in, then a spring back).
func press_amount() -> float:
	if _press_i < 0:
		return 0.0
	var t := clampf(_press_ms / PRESS_MS, 0.0, 1.0)
	if t < PRESS_IN:
		return ease(maxf(t / PRESS_IN, 0.35), 0.5)   # it goes down at once (a third of the way on the first frame)
	return ease(1.0 - (t - PRESS_IN) / (1.0 - PRESS_IN), 0.6)


func _end_press() -> void:
	if _press_i >= 0:
		_press_i = -1
		_press_ms = 0.0
		_press.queue_redraw()


func _draw_press() -> void:
	if _press_i >= 0 and is_open:
		_press.draw_rect(_press_rect, Color.WHITE)


func _process(delta: float) -> void:
	if is_open:
		advance(delta * 1000.0)


## The tooltip box and its drawing (0x126B5): tip_box.gd's box_rect / draw_box, shared with the screens that are
## not menus.
func tooltip_rect() -> Rect2:
	return TipBox.box_rect(tooltip, tooltip_at)


func _draw_top() -> void:
	if tooltip == "" or not is_open:
		return
	TipBox.draw_box(_top, tooltip, tooltip_rect())


func _input(e: InputEvent) -> void:
	if not is_open:
		return
	if e is InputEventMouseMotion:
		mouse_at(to_layout((e as InputEventMouseMotion).position))
		if modal:
			get_viewport().set_input_as_handled()
		return
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				click(to_layout(mb.position))
			else:
				release()
		elif mb.pressed:
			hide_tooltip()
			if mb.button_index == MOUSE_BUTTON_RIGHT:
				right_click(to_layout(mb.position))
			elif mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				wheel.emit(-1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1)
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			release()
		if modal:
			get_viewport().set_input_as_handled()
		return
	if e is InputEventKey and e.pressed and not e.echo:
		var took := false if text_entry else hot_key(e)   # an open text field takes every key
		if not took:
			other_key.emit(e as InputEventKey)
		if took or modal:
			get_viewport().set_input_as_handled()
