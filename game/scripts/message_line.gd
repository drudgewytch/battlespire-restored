extends CanvasLayer
## The original message area (GAME.EXE 0x1D211 add / 0x1D3A8 draw): up to 16 lines,
## each shown for 10 000 ms; the same text isn't added twice (its timer isn't refreshed); lines from y 5, 18 px
## apart, centred on x 320 of the 640x480 screen. Two looks, picked by the in-play flag 0x16FFBB:
## - in play (flag set, 0x1D52C): one band per line, every band as wide as the widest line + 8 and 18 high from y - 1,
##   so the lines sit on one dark block; the view behind is halved (0x11973 through the table 0x119E2 builds); the text
##   in font 1 only. That is original mode; the modern default is one soft see-through panel round the whole block,
##   with the font 3 shadow kept (Settings.original_text_panel).
## - Plaques put their lines up "sticky" until the next mouse press or Space (0x4DBD2 / 0x134E7). Scaled with the
##   window like the other 640x480 screens (port).

const BsFont := preload("res://scripts/bs_font.gd")
const BsText := preload("res://scripts/bs_text.gd")
const SLOTS := 16
const LIFE_MS := 10000.0
const LAYOUT := Vector2(640, 480)
const Settings := preload("res://scripts/settings.gd")
const TOP := 5.0
const LINE_H := 18.0           # code: font height + 2
const TEXT_H := 16.0
const DARK_ALPHA := 0.5        # code 0x119E2: each channel halved = black at 50%
## The modern panel (port): black at 60%, padded, rounded and feathered at its edges.
const PANEL_ALPHA := 0.6
const HIGH_CONTRAST_ALPHA := 0.9   # CONTRAST HIGH
const PANEL_PAD := Vector2(10, 4)
const PANEL_RADIUS := 6
const PANEL_FEATHER := 6

## Port (co-op): pixels of the screen's right side under the watched conversation's panel; the lines centre in the rest.
var covered := 0.0:
	set(v):
		if v != covered:
			covered = v
			_view.queue_redraw()
var last := ""
var _lines: Array = []          # {text, left_ms (INF = sticky)}
var _sticky := false
var _view := Control.new()


func _ready() -> void:
	layer = 6
	process_mode = Node.PROCESS_MODE_ALWAYS
	_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view.draw.connect(_draw_lines)
	add_child(_view)


const CHAT_GOLD := Color(1.0, 0.82, 0.35)   # a chat line's name is gold, its words white
const NOTICE_GREY := Color(0.8, 0.8, 0.8)   # every other line in play is a light grey (modern TEXT PANEL)


## `name_len`: a chat line's leading "name:" length (drawn gold, the rest white); 0 = a notice (light grey in modern).
func show_message(text: String, tint := Color.WHITE, name_len := 0) -> void:
	last = text
	for i in _lines.size():
		if _lines[i]["text"] == text:
			if Settings.original_message_repeat() or _lines[i]["left_ms"] == INF:
				return   # code: the same text isn't added twice (its timer isn't refreshed)
			_lines.remove_at(i)   # a repeat (each arrow hit) moves to the newest spot, a fresh 10 s
			break
	if _lines.size() >= SLOTS:
		return   # code: all slots full, the message is dropped
	_lines.append({"text": text, "left_ms": LIFE_MS, "tint": tint, "name_len": name_len})
	if net_cap():
		while _lines.size() > NET_LINES:
			_lines.pop_front()   # the oldest goes for the newest
	_view.queue_redraw()


## In a network game the line shows the newest NET_LINES lines, the oldest leaving early for a new one (chat, kills and
## pickups come fast). Single player keeps the code's 16; Settings.original_message_lines keeps them in network play
## too.
const NET_LINES := 6


static func net_cap() -> bool:
	return preload("res://scripts/spell_caster.gd").network_game and not Settings.original_message_lines()


## A plaque's lines: everything else is cleared, the lines stay until a mouse press or Space.
func show_sticky(lines: Array) -> void:
	clear()
	for t in lines.slice(0, SLOTS):
		_lines.append({"text": str(t), "left_ms": INF})
	_sticky = not _lines.is_empty()
	_view.queue_redraw()


## Take one line down early (port: the spellbook bar's modern bind confirmation replaces the HotKey hint).
func remove(text: String) -> void:
	for i in range(_lines.size() - 1, -1, -1):
		if _lines[i]["text"] == text:
			_lines.remove_at(i)
	_view.queue_redraw()


func clear() -> void:
	_lines.clear()
	_sticky = false
	_view.queue_redraw()


func boxed() -> bool:   # modern TEXT PANEL keeps its panel under a window too (consistent); original as the code
	return is_inside_tree() and get_tree().paused and Settings.original_text_panel()


## One line in the boxed style (code 0x1D3A8): a darkened shadow (x-8, y+3, w+8, 18), a grey box 0x4210
## (x-4, y-1, w+8, 18) with light 0x6318 top/left and dark 0x2108 bottom/right edges, font 3 at (+2, +2), then
## font 1. Also the tooltips' style (spellbook_bar.gd). The shadow halves what's behind it (0x11973).
const BOX := Color8(132, 132, 132)
const BOX_LIGHT := Color8(198, 198, 198)
const BOX_DARK := Color8(66, 66, 66)


## a line in the modern style (the soft dark panel, font 3 shadow, font 1), for menu screens' messages when
## TEXT PANEL is modern; the same box size as draw_boxed so layouts don't move.
static func draw_modern(ci: CanvasItem, at: Vector2, text: String, max_w := 0.0, tint := Color.WHITE, name_len := 0) -> void:
	var f1: RefCounted = BsFont.load_font(1)
	var f3: RefCounted = BsFont.load_font(3)
	var w: float = f1.measure(text) if f1 else text.length() * 8.0
	var sx := 1.0
	if max_w > 0.0 and w > max_w:
		sx = max_w / w
		w = max_w
	draw_panel(ci, Rect2(at.x - 6, at.y - 2, w + 12, 20))
	if f1 and f3:
		f3.draw_scaled(ci, at + Vector2(2, 2), text, sx)
		if name_len > 0:   # a chat line's name gold, its words white
			var head := text.substr(0, name_len)
			f1.draw_scaled(ci, at, head, sx, CHAT_GOLD)
			f1.draw_scaled(ci, at + Vector2(f1.measure(head) * sx, 0), text.substr(name_len), sx, Color.WHITE)
		else:
			f1.draw_scaled(ci, at, text, sx, tint)


static func draw_boxed(ci: CanvasItem, at: Vector2, text: String, max_w := 0.0, tint := Color.WHITE) -> void:
	var f1: RefCounted = BsFont.load_font(1)
	var f3: RefCounted = BsFont.load_font(3)
	var w: float = f1.measure(text) if f1 else text.length() * 8.0
	var sx := 1.0
	if max_w > 0.0 and w > max_w:   # port: squeezed across to fit (list_fit.gd's crisp squeeze)
		sx = max_w / w
		w = max_w
	ci.draw_rect(Rect2(at.x - 8, at.y + 3, w + 8, 18), Color(0, 0, 0, DARK_ALPHA))
	var r := Rect2(at.x - 4, at.y - 1, w + 8, 18)
	ci.draw_rect(r, BOX)
	ci.draw_rect(Rect2(r.position, Vector2(r.size.x, 1)), BOX_LIGHT)
	ci.draw_rect(Rect2(r.position, Vector2(1, r.size.y)), BOX_LIGHT)
	ci.draw_rect(Rect2(r.position + Vector2(0, r.size.y - 1), Vector2(r.size.x, 1)), BOX_DARK)
	ci.draw_rect(Rect2(r.position + Vector2(r.size.x - 1, 0), Vector2(1, r.size.y)), BOX_DARK)
	if f1 and f3:
		f3.draw_scaled(ci, at + Vector2(2, 2), text, sx)
		f1.draw_scaled(ci, at, text, sx, tint)


## Saved games (SAVEVARS 0x0433 / 0x0933): the lines with their time left (a plaque's sticky lines too).
func snapshot() -> Dictionary:
	return {"lines": _lines, "sticky": _sticky, "last": last}


func restore(d: Dictionary) -> void:
	_lines = d.get("lines", [])
	_sticky = bool(d.get("sticky", false))
	last = str(d.get("last", ""))
	_view.queue_redraw()


## `text` in rows that fit the free part of the screen, at most `most` (the last then ends in "...").
func rows_of(text: String, most: int) -> Array:
	var f1: RefCounted = BsFont.load_font(1)
	var measure := func(t: String) -> float: return f1.measure(t) if f1 else t.length() * 8.0
	var vp := _view.get_viewport_rect().size
	var w := clampf((vp.x - covered) / draw_scale(vp, layout()) - 32.0, 160.0, 600.0)
	var rows: Array = BsText.wrap_words(text, measure, int(w), false)
	if rows.size() > most:
		rows = rows.slice(0, most)
		rows[most - 1] = str(rows[most - 1]).strip_edges() + "..."
	return rows


## Take a line down early (a co-op pick's, when the next one comes).
func forget(text: String) -> void:
	_lines = _lines.filter(func(l: Dictionary) -> bool: return l["text"] != text)
	_view.queue_redraw()


func messages() -> Array:
	return _lines.map(func(l: Dictionary) -> String: return l["text"])


func tick(ms: float) -> void:
	var before := _lines.size()
	for l: Dictionary in _lines:
		l["left_ms"] -= ms
	_lines = _lines.filter(func(l: Dictionary) -> bool: return l["left_ms"] > 0.0)
	if _lines.size() != before:
		_view.queue_redraw()


var _was_boxed := false


func _process(delta: float) -> void:
	tick(delta * 1000.0)
	if boxed() != _was_boxed:
		_was_boxed = boxed()
		_view.queue_redraw()


func _input(e: InputEvent) -> void:
	if not _sticky:
		return
	var press := e is InputEventMouseButton and (e as InputEventMouseButton).pressed
	var space := e is InputEventKey and (e as InputEventKey).pressed and (e as InputEventKey).keycode == KEY_SPACE
	if press or space:
		clear()
		if press and is_inside_tree():
			get_viewport().set_input_as_handled()   # the dismissing click doesn't also use what's in front


## What goes on screen now, in 640x480 units: style "boxed" / "original" / "modern"; the original's bands, the
## modern panel (Rect2() when none), whether the font 3 shadow is drawn, and each line's text and position.
func layout() -> Dictionary:
	var style := "boxed" if boxed() else ("original" if Settings.original_text_panel() else "modern")
	var f1: RefCounted = BsFont.load_font(1)
	var widths := []
	for l: Dictionary in _lines:
		var t: String = l["text"]
		widths.append(f1.measure(t) if f1 else t.length() * 8)
	var out := {"style": style, "bands": [], "panel": Rect2(), "shadow": style != "original", "lines": []}
	var rects := line_rects(widths, TOP)
	for i in _lines.size():
		out["lines"].append({"text": _lines[i]["text"], "at": rects[i].position, "tint": _lines[i].get("tint", Color.WHITE),
			"name_len": int(_lines[i].get("name_len", 0))})
	if _lines.is_empty():
		return out
	if style == "original":
		out["bands"] = original_bands(widths, TOP)
	elif style == "modern":
		out["panel"] = panel_around(rects)
	return out


## The lines' scale on a window: fitted like the 640x480 screens, times TEXT SIZE, but never wider than the window (the
## widest line and its panel stay inside) and never smaller than the fit, but for SMALL.
static func draw_scale(vp: Vector2, lay: Dictionary) -> float:
	var fit := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	var widest := 0.0
	for l: Dictionary in lay.get("lines", []):
		widest = maxf(widest, 640.0 - 2.0 * float((l["at"] as Vector2).x))
	var room := (vp.x - 8.0) / maxf(widest + 2.0 * PANEL_PAD.x, 1.0)
	var ts := Settings.text_scale()
	return maxf(fit * minf(ts, 1.0), minf(fit * ts, room))   # SMALL is under the fit


## Each line's text box (x 320 - w / 2, 18 px apart, 16 high).
static func line_rects(widths: Array, top: float) -> Array:
	var out := []
	for i in widths.size():
		var w: int = int(widths[i])
		out.append(Rect2(320 - int(w / 2.0), top + LINE_H * i, w, TEXT_H))
	return out


## Code 0x1D52C: (320 - (widest + 8) / 2, y - 1, widest + 8, font height + 2) for every line.
static func original_bands(widths: Array, top: float) -> Array:
	var bw := 0
	for w: Variant in widths:
		bw = maxi(bw, int(w))
	bw += 8
	var out := []
	for i in widths.size():
		out.append(Rect2(320 - (bw >> 1), top + LINE_H * i - 1, bw, LINE_H))
	return out


## The modern panel: the union of the text boxes, padded; Rect2() for none.
static func panel_around(rects: Array) -> Rect2:
	if rects.is_empty():
		return Rect2()
	var r: Rect2 = rects[0]
	for x: Rect2 in rects:
		r = r.merge(x)
	return r.grow_individual(PANEL_PAD.x, PANEL_PAD.y, PANEL_PAD.x, PANEL_PAD.y)


static var _panel_box: StyleBoxFlat = null


## One soft see-through black panel (port): rounded corners and a feathered edge.
static func draw_panel(ci: CanvasItem, r: Rect2) -> void:
	if r.size == Vector2.ZERO:
		return
	if _panel_box == null:
		_panel_box = StyleBoxFlat.new()
		_panel_box.set_corner_radius_all(PANEL_RADIUS)
		_panel_box.shadow_color = Color(0, 0, 0, PANEL_ALPHA * 0.5)
		_panel_box.shadow_size = PANEL_FEATHER
		_panel_box.anti_aliasing = true
	_panel_box.bg_color = Color(0, 0, 0, HIGH_CONTRAST_ALPHA if Settings.high_contrast() else PANEL_ALPHA)
	ci.draw_style_box(_panel_box, r)


func _draw_lines() -> void:
	var f1: RefCounted = BsFont.load_font(1)
	var f3: RefCounted = BsFont.load_font(3)
	var vp := _view.get_viewport_rect().size
	var lay := layout()
	var k := draw_scale(vp, lay)   # TEXT SIZE (the fit to the window x 1 / 1.25 / 1.5)
	_view.draw_set_transform(Vector2((vp.x - covered) / 2.0 - 320.0 * k, 0), 0.0, Vector2(k, k))
	for b: Rect2 in lay["bands"]:
		_view.draw_rect(b, Color(0, 0, 0, DARK_ALPHA))
	draw_panel(_view, lay["panel"])
	var outline: bool = Settings.high_contrast() and lay["style"] != "boxed"   # CONTRAST HIGH
	for l: Dictionary in lay["lines"]:
		var t: String = l["text"]
		var at: Vector2 = l["at"]
		var tint: Color = l.get("tint", Color.WHITE)
		var name_len := int(l.get("name_len", 0))
		if name_len <= 0 and tint == Color.WHITE and not Settings.original_text_panel():
			tint = NOTICE_GREY
		if f1 and f3 and lay["style"] == "boxed":
			draw_boxed(_view, at, t, 0.0, tint)
		elif f1 and f3:
			if outline:
				for o: Vector2 in [Vector2(-1, 0), Vector2(1, 0), Vector2(0, -1), Vector2(0, 1)]:
					f3.draw(_view, at + o, t)
			if lay["shadow"] or outline:
				f3.draw(_view, at + Vector2(2, 2), t)
			if name_len > 0:   # the name gold, the words white
				var head := t.substr(0, name_len)
				f1.draw(_view, at, head, CHAT_GOLD)
				f1.draw(_view, at + Vector2(f1.measure(head), 0), t.substr(name_len), Color.WHITE)
			else:
				f1.draw(_view, at, t, tint)
		else:
			_view.draw_string(ThemeDB.fallback_font, at + Vector2(0, 13), t)


func _notification(what: int) -> void:
	if what == NOTIFICATION_READY:
		get_viewport().size_changed.connect(func() -> void: _view.size = _view.get_viewport_rect().size; _view.queue_redraw())
		_view.size = _view.get_viewport_rect().size
