extends CanvasLayer
## The team picture (GAME.EXE's play keys 0x40F3D): while "1" is held, S, P, I, R and E held in turn step a counter
## (0xEF1A8, each key checked every frame in that order); at the fifth the greeting goes on the message line, sound
## 0xDA plays and the picture loads (0x41014-0x4103E); 0x41966 then draws it centred on the 640 x 480 view each frame
## with its four lines centred at x 320 in font 8, until "1" is let go (0x40FD8 / 0x41974). The picture, the lines,
## their places, the font and the sound come from GAME.EXE and BSI.BSA (text/team.json, text/TEAMPIX_0_0.png).

const BsFont := preload("res://scripts/bs_font.gd")
const LAYOUT := Vector2(640, 480)
const KEYS := [KEY_S, KEY_P, KEY_I, KEY_R, KEY_E]   # scancodes 0x1F, 0x19, 0x17, 0x13, 0x12 (0xF1DAF ...)

var messages: Node = null          # the level's message line
var _data := {}
var _step := 0                     # code: [0xEF1A8]
var _shown := false                # code: [0xEF1A4] = 1000 while the picture is up
var _root := Node2D.new()
var _pic := Sprite2D.new()
var _text := Node2D.new()


func _ready() -> void:
	layer = 3   # code: drawn into the play view's frame, under the screens and the bars
	visible = false
	var d: Variant = Data.read_json(Data.build_dir.path_join("text/team.json"))
	_data = d if d is Dictionary else {}
	_root.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_pic.centered = false
	var png := Data.build_dir.path_join("text/%s_0_0.png" % str(_data.get("picture", "")))
	if not _data.is_empty() and FileAccess.file_exists(png):
		_pic.texture = Data.load_png(png)
	_root.add_child(_pic)
	_text.draw.connect(_draw_lines)
	_root.add_child(_text)
	add_child(_root)
	_layout()
	get_viewport().size_changed.connect(_layout)


func _layout() -> void:
	var vp := get_viewport().get_visible_rect().size
	var k := minf(vp.x / LAYOUT.x, vp.y / LAYOUT.y)
	_root.scale = Vector2(k, k)
	_root.position = (vp - LAYOUT * k) / 2.0
	if _pic.texture != null:
		# code (0x41999-0x419BE): x = 320 - w / 2, y = 240 - h / 2
		_pic.position = Vector2(320 - (_pic.texture.get_width() >> 1), 240 - (_pic.texture.get_height() >> 1))


func showing() -> bool:
	return _shown


func line_texts() -> Array:
	return (_data.get("lines", []) as Array).map(func(l: Dictionary) -> String: return str(l.get("text", "")))


## One frame of the play keys (the level's physics frame, not under a paused tree).
func poll() -> void:
	if _data.is_empty():
		return
	if not Input.is_physical_key_pressed(KEY_1):
		_step = 0
		if _shown:
			_shown = false   # code: 1000 -> 666, and the next draw lets the picture go
			visible = false
		return
	for i in KEYS.size():
		if Input.is_physical_key_pressed(KEYS[i]) and _step == i:
			_step = i + 1
	if _step == KEYS.size():
		_step = 0
		if not _shown:
			_shown = true
			visible = true
			if messages != null and messages.has_method("show_message"):
				messages.show_message(str(_data.get("greeting", "")))
			Sound.play(int(_data.get("sound", 0)))
			_text.queue_redraw()


func _draw_lines() -> void:
	var f: RefCounted = BsFont.load_font(int(_data.get("font", 8)))
	if f == null:
		return
	for l: Dictionary in _data.get("lines", []):
		var t := str(l.get("text", ""))
		f.draw(_text, Vector2(float(l.get("x", 320)) - f.measure(t) / 2.0, float(l.get("y", 0))), t)
