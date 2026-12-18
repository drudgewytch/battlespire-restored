extends CanvasLayer
## Full-screen playback of the original's videos (GAME.EXE 0x1EB53 / 0x1ED0A; decoded from the CD image's Smacker files
## by bsre.smacker into build/videos/<NAME>/: the first frame whole, then the rectangle that changed per frame,
## clip.json and audio.wav). The game is paused while one plays; a mouse click skips it (keys don't). A video that
## isn't there (no CD image) finishes at once so the flow goes on. Captions (build/videos/captions.json, read from
## GAME.EXE 0x1E897; only the intro has them) are drawn over the picture as the original does (0x1EB11), on by default
## (Settings.captions()).

signal finished

const Backdrop := preload("res://scripts/backdrop.gd")
const BsFont := preload("res://scripts/bs_font.gd")
const Settings := preload("res://scripts/settings.gd")
const LAYOUT := Vector2(640, 480)

var clip_name := ""
var frame := 0
var skippable := true
var restore_state := true      # false when embedded in a screen that owns the pause and mouse state
var hold_last := false         # true: the last frame shown stays up after the end (the ending screen, code 0x1ED0A)
var playing := false
var skip_grace_ms := 0.0      # port: clicks this soon after the start don't skip (REPLAY INTRO's double click)
var _meta := {}
var _dir := ""
var _ms := 0.0
var _canvas: Image = null
var _tex := ImageTexture.new()
var _picture := TextureRect.new()
var _audio := AudioStreamPlayer.new()
var _paused_before := false
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _captions: Variant = null       # this video's entry in captions.json (GAME.EXE 0x1E897), or null
var _caption_view := Control.new()
var _shown_caption: Variant = null
static var _captions_all: Variant = null


func _ready() -> void:
	layer = 12
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	Backdrop.add_to(self)
	_picture.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.set_anchors_preset(Control.PRESET_FULL_RECT)
	_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_picture)
	_caption_view.name = "captions"
	_caption_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	_caption_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caption_view.visible = false
	_caption_view.draw.connect(_draw_caption)
	add_child(_caption_view)
	_audio.bus = Sound.VIDEO_BUS   # SOUND lowers the videos too
	add_child(_audio)


## Start video `name`; false (and `finished` at once) if it isn't there.
func play(name_: String) -> bool:
	clip_name = name_
	_dir = Data.build_dir.path_join("videos").path_join(name_)
	var meta: Variant = Data.read_json(_dir.path_join("clip.json"))
	if not (meta is Dictionary) or meta.get("frames", []).is_empty():
		finished.emit()
		return false
	_meta = meta
	playing = true
	_captions = _load_captions(name_)
	frame = 0
	_ms = 0.0
	_canvas = null
	_paused_before = get_tree().paused
	_mouse_before = preload("res://scripts/mouse_mode.gd").get_mode()
	get_tree().paused = true
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_VISIBLE)
	visible = true
	_draw(0)
	_shown_caption = null
	_update_caption()
	var wav := _dir.path_join("audio.wav")
	if meta.get("audio", false) and FileAccess.file_exists(wav):
		_audio.stream = preload("res://scripts/sound.gd").load_wav(wav)
		_audio.play()
	return true


func stop() -> void:
	if not playing:
		return
	playing = false
	if not hold_last:
		visible = false
	_caption_view.visible = false
	_audio.stop()
	if restore_state:
		get_tree().paused = _paused_before
		preload("res://scripts/mouse_mode.gd").set_mode(_mouse_before)
	finished.emit()


func tick(ms: float) -> void:
	if not playing:
		return
	_ms += ms
	var speed := maxf(float(_meta.get("speed_ms", 66.0)), 1.0)
	var target := int(_ms / speed)
	var count: int = _meta["frames"].size()
	while frame < mini(target, count - 1):   # every frame is drawn, the last one too (code: 0x1ED0A's loop)
		frame += 1
		_draw(frame)
	_update_caption()
	if target >= count:
		stop()


func _process(delta: float) -> void:
	tick(delta * 1000.0)


func _draw(n: int) -> void:
	var r: Array = _meta["frames"][n]
	if int(r[2]) == 0:
		return
	var img := Image.load_from_file(_dir.path_join("%d.png" % n))
	if img == null:
		return
	img.convert(Image.FORMAT_RGB8)
	if _canvas == null or (int(r[2]) == _canvas.get_width() and int(r[3]) == _canvas.get_height()):
		_canvas = img
	else:
		_canvas.blit_rect(img, Rect2i(0, 0, img.get_width(), img.get_height()), Vector2i(int(r[0]), int(r[1])))
	if _tex.get_image() == null or _tex.get_size() != Vector2(_canvas.get_size()):
		_tex.set_image(_canvas)
	else:
		_tex.update(_canvas)
	_picture.texture = _tex


func _input(e: InputEvent) -> void:
	if not playing or not skippable or _ms < skip_grace_ms:
		return
	# Only a mouse click skips a video, so stray keys don't
	if e is InputEventMouseButton and (e as InputEventMouseButton).pressed \
			and (e as InputEventMouseButton).button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		get_viewport().set_input_as_handled()
		stop()


## The video's captions ([start, end, text] in frames, half-open; "" = the bare box), [] if it has none.
func caption_lines() -> Array:
	return _captions.get("lines", []) if _captions is Dictionary else []


## The caption for frame `n`: its text, "" for the bare box, null for nothing.
func caption_at(n: int) -> Variant:
	for ln: Array in caption_lines():
		if n >= int(ln[0]) and n < int(ln[1]):
			return str(ln[2])
	return null


## What shows now (null when the setting is off or no line is due).
func current_caption() -> Variant:
	if not visible or not Settings.captions():
		return null
	return caption_at(frame)


func caption_view() -> Control:
	return _caption_view


## The black box on the 640 x 480 screen. The captions' transform: fitted to the window like the picture, then TEXT
## SIZE about the box's centre, kept inside the 640x480 frame.
static func caption_transform(vs: Vector2, box: Rect2) -> Transform2D:
	var k := minf(vs.x / LAYOUT.x, vs.y / LAYOUT.y)
	var s := minf(Settings.text_scale(), minf(LAYOUT.x / maxf(box.size.x, 1.0), 2.0 * (LAYOUT.y - box.get_center().y) / maxf(box.size.y, 1.0)))
	s = maxf(s, 1.0)
	var c := box.get_center()
	return Transform2D(0.0, Vector2(k, k), 0.0, (vs - LAYOUT * k) / 2.0) * Transform2D(0.0, Vector2(s, s), 0.0, c - c * s)


func caption_box() -> Rect2:
	var b: Array = _captions.get("box", [120, 440, 400, 22]) if _captions is Dictionary else [120, 440, 400, 22]
	return Rect2(b[0], b[1], b[2], b[3])


static func _load_captions(name_: String) -> Variant:
	if _captions_all == null:
		var all: Variant = Data.read_json(Data.build_dir.path_join("videos/captions.json"))
		_captions_all = all if all is Dictionary else {}
	return _captions_all.get(name_)


func _update_caption() -> void:
	var c: Variant = current_caption()
	if c != _shown_caption:
		_shown_caption = c
		_caption_view.queue_redraw()
	_caption_view.visible = c != null


## Code 0x1EB11: the box in colour 0, then the line centred on x 320 in the current font (font 1), top at y 445.
func _draw_caption() -> void:
	if _shown_caption == null:
		return
	var vs := _caption_view.size
	_caption_view.draw_set_transform_matrix(caption_transform(vs, caption_box()))
	_caption_view.draw_rect(caption_box(), Color.BLACK)
	var text := str(_shown_caption)
	if text == "":
		return
	var font: RefCounted = BsFont.load_font(int(_captions.get("font", 1)))
	if font == null:
		return
	var x := float(_captions.get("centre_x", 320)) - floorf(font.measure(text) / 2.0)
	font.draw(_caption_view, Vector2(x, float(_captions.get("text_y", 445))), text)
