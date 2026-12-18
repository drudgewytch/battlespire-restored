extends Node
## The menus' tooltip for a screen that is not a menu_screen.gd (the conversation and book screens), by the same
## rule (0x125BD): after the mouse has stayed within 4 px for more than 18 BIOS ticks over a hotspot, its tooltip
## shows, once per hover (0x170070); a 4 px move or any click hides it. The text comes from the screen's own tooltip
## slot when it shows (0x121AC: the menu's copy of the table); an empty slot shows nothing. Drawn by box_rect /
## draw_box (menu_screen.gd uses the same two) on its own layer above every screen, as the menus' tooltips are.

const Hud := preload("res://scripts/hud.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const MessageLine := preload("res://scripts/message_line.gd")

const TICK_MS := 54.925             # one BIOS tick
const TOOLTIP_TICKS := 18           # code (0x125BD): more than 18 ticks at rest
const TOOLTIP_MOVE := 4.0           # code: |dx| < 4 and |dy| < 4
const TIP_RIGHT := 639.0            # code: [0xE94C4], the screen's last column
const TIP_BOTTOM := 479.0           # code: [0xE94C8], the screen's last row
const TIP_SHADOW := Color(0, 0, 0, 0.4)   # assumed: 0x11973's darkening (as menu_screen.gd's)

## {rect: Rect2 (x0, y0, w, h; inclusive ends, as menu_screen.gd's buttons), tooltip: String}
var spots: Array = []
var tooltip := ""
var tooltip_at := Vector2.ZERO
var enabled := true                 # false: nothing shows (a page over the screen, a watched copy)
var _layer := CanvasLayer.new()
var _root := Node2D.new()
var _top := Node2D.new()
var _mouse := Vector2(-100, -100)
var _anchor := Vector2(-100, -100)
var _hover := -1
var _still_ms := 0.0
var _last_shown := -1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_layer.layer = Hud.TIP_LAYER
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_top.draw.connect(_draw_top)
	_root.add_child(_top)
	_layer.add_child(_root)
	add_child(_layer)


## Spots from an export's hotspot list ({rect: [x0, y0, x1, y1], tooltip}).
static func spots_from(list: Array) -> Array:
	var out := []
	for h: Variant in list:
		if h is Dictionary and (h as Dictionary).get("rect") is Array and (h["rect"] as Array).size() == 4:
			var r: Array = h["rect"]
			out.append({"rect": Rect2(r[0], r[1], float(r[2]) - float(r[0]), float(r[3]) - float(r[1])),
				"tooltip": str(h.get("tooltip", ""))})
	return out


## Where the 640 x 480 layout sits on the screen (the screen's own fit).
func place(at: Vector2, k: float) -> void:
	_root.position = at
	_root.scale = Vector2(k, k)


func spot_at(p: Vector2) -> int:
	for i in spots.size():
		var r: Rect2 = spots[i]["rect"]
		if p.x >= r.position.x and p.x <= r.end.x and p.y >= r.position.y and p.y <= r.end.y:
			return i
	return -1


## Set spot `i`'s tooltip slot (the next showing reads it).
func set_tip(i: int, text: String) -> void:
	if i >= 0 and i < spots.size():
		spots[i]["tooltip"] = text


## The mouse at a layout point.
func mouse_at(p: Vector2) -> void:
	_mouse = p
	var h := spot_at(p)
	if h != _hover:
		_hover = h
		if h != _last_shown:
			_last_shown = -1
	if absf(p.x - _anchor.x) >= TOOLTIP_MOVE or absf(p.y - _anchor.y) >= TOOLTIP_MOVE:
		_anchor = p
		hide_tooltip()


func hide_tooltip() -> void:
	if tooltip != "":
		tooltip = ""
		_top.queue_redraw()
	_still_ms = 0.0


## A new showing of the screen: nothing shown, nothing remembered.
func reset() -> void:
	hide_tooltip()
	_hover = -1
	_last_shown = -1
	_anchor = Vector2(-100, -100)


func advance(ms: float) -> void:
	if not enabled:
		hide_tooltip()
		return
	if _hover < 0 or tooltip != "" or _last_shown == _hover:
		return
	_still_ms += ms
	if _still_ms > TOOLTIP_TICKS * TICK_MS:
		tooltip = str(spots[_hover]["tooltip"])
		_last_shown = _hover
		tooltip_at = _mouse
		_top.queue_redraw()


func set_visible(on: bool) -> void:
	_layer.visible = on
	if not on:
		hide_tooltip()


func tooltip_rect() -> Rect2:
	return box_rect(tooltip, tooltip_at)


## The tooltip box (0x126B5): w = the text width + 8 (0x126CD); x = the mouse x [0xEC0BC], and when x + w >
## [0xE94C4] - 9 it moves to [0xE94C4] - 10 - w (0x126E1-0x12703); y = the mouse y [0xEC0C0] + 14, and when y + 20 >
## [0xE94C8] - 9 it moves to [0xE94C8] - 30 (0x12706-0x12739). [0xE94C4] / [0xE94C8] are the screen's last column /
## row, 639 / 479 (S35: the Exit tooltip's box at x 509..628, y 449..469). The box 0x20867(x, y, w, 20) spans rows
## y .. y + 20 (its dark row is at y + 20), so the rect is 21 rows tall.
static func box_rect(text: String, at: Vector2) -> Rect2:
	var f1: RefCounted = BsFont.load_font(1)
	var w := (float(f1.measure(text)) if f1 else text.length() * 8.0) + 8.0
	var x := at.x
	var y := at.y + 14.0
	if x + w > TIP_RIGHT - 9.0:
		x = TIP_RIGHT - 10.0 - w
	if y + 20.0 > TIP_BOTTOM - 9.0:
		y = TIP_BOTTOM - 30.0
	return Rect2(x, y, w, 21.0)


## 0x126B5: with [0x16FFBB] clear (it is set only while the 3D view's frame draws, 0x12BB2 / 0x13012, so clear on a
## menu screen) the shadow 0x11973(x + 8, y + 8, w, 20) and font 3 at (x + 6, y + 6); then the box 0x20867: fill
## RGB555 0x4210, light 0x6318 on the top row and the left column, dark 0x2108 on the bottom row (y + 20) and the
## right column (x + w - 1); then font 1 at (x + 4, y + 4). The shadow's darkening and its height (as the box's)
## are guesses.
static func draw_box(ci: CanvasItem, text: String, r: Rect2) -> void:
	ci.draw_rect(Rect2(r.position + Vector2(8, 8), r.size), TIP_SHADOW)
	ci.draw_rect(r, MessageLine.BOX)
	ci.draw_rect(Rect2(r.position, Vector2(r.size.x, 1)), MessageLine.BOX_LIGHT)
	ci.draw_rect(Rect2(r.position, Vector2(1, r.size.y)), MessageLine.BOX_LIGHT)
	ci.draw_rect(Rect2(r.position + Vector2(0, r.size.y - 1), Vector2(r.size.x, 1)), MessageLine.BOX_DARK)
	ci.draw_rect(Rect2(r.position + Vector2(r.size.x - 1, 0), Vector2(1, r.size.y)), MessageLine.BOX_DARK)
	var f1: RefCounted = BsFont.load_font(1)
	var f3: RefCounted = BsFont.load_font(3)
	if f1 != null and f3 != null:
		f3.draw(ci, r.position + Vector2(6, 6), text)
		f1.draw(ci, r.position + Vector2(4, 4), text)


func _draw_top() -> void:
	if tooltip != "" and _layer.visible:
		draw_box(_top, tooltip, tooltip_rect())
