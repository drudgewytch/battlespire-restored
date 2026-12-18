extends CanvasLayer
## The "sparkle fade" (GAME.EXE 0x36367): used when a new picture is exactly 640 x 480 (0x36367's size check).
## Sound 420 at the start, then 8 steps, one per BIOS tick (54.9 ms, 0.44 s in all). GAMEDATA\FADE.DAT (copied to
## build/menus/fade.bin at conversion) holds 19,200 int16 x values, 8 steps of 2,400: entry k of a step gives x for
## row r = k mod 30, and pixel (x, r + 30 b) changes for all 16 bands b (code). The port builds a 640 x 480 mask
## (each pixel's step number) and a shader keeps the old screen where the step is still ahead.

signal finished

const LAYOUT := Vector2i(640, 480)
const TICK_MS := 54.925      # code: one BIOS tick (18.2 Hz) per step
const STEPS := 8
const STEP_LEN := 2400
const ROWS := 30
const SOUND := 420           # code (0x1CBD4 call in 0x36367)
const SHADER := preload("res://shaders/sparkle_fade.gdshader")

## Not original: in the menus outside play, a fade that starts while the last one's sound still plays is silent (a
## quick join ran the connecting screen's fade and the character screen's back to back: a doubled twinkle). Sound 420
## is 1.13 s. In play (no level running is the test: level_viewer.gd joins "summoner") the screens the player opens one
## after another keep a twinkle each.
const SOUND_GAP_MS := 1135
static var _sound_at := -100000

static var _mask: Image = null
static var _mask_tex: ImageTexture = null

var step := 0
var running := false
var _ms := 0.0
var _rect := ColorRect.new()


static func wanted(size: Vector2i) -> bool:
	return size == LAYOUT


## The step number (1-8) of every pixel of the 640 x 480 layout, as an R8 image (value = step x 255 / 8); null
## when build/menus/fade.bin is missing.
static func mask_image() -> Image:
	if _mask != null:
		return _mask
	var path := Data.build_dir.path_join("menus/fade.bin")
	if not FileAccess.file_exists(path):
		return null
	var raw := FileAccess.get_file_as_bytes(path)
	if raw.size() < STEPS * STEP_LEN * 2:
		return null
	var data := PackedByteArray()
	data.resize(LAYOUT.x * LAYOUT.y)
	for s in STEPS:
		var v := int(round(float(s + 1) * 255.0 / STEPS))
		for k in STEP_LEN:
			var x := raw.decode_s16((s * STEP_LEN + k) * 2)
			if x < 0 or x >= LAYOUT.x:
				continue
			var r := k % ROWS
			for b in LAYOUT.y / ROWS:
				data[(r + ROWS * b) * LAYOUT.x + x] = v
	_mask = Image.create_from_data(LAYOUT.x, LAYOUT.y, false, Image.FORMAT_R8, data)
	return _mask


static func step_of(img: Image, x: int, y: int) -> int:
	return int(round(img.get_pixel(x, y).r * STEPS))


## The window as it is now (null in a headless run). (one frame of 20-30 ms when the room opened after a death at 5120
## x 1440): copied on the graphics card (gpu_copy) instead of read back to the CPU, which waited for the GPU; the
## read-back stays the fallback.
static func capture(vp: Viewport) -> Texture2D:
	if DisplayServer.get_name() == "headless":
		return null
	var t := gpu_copy(vp)
	if t != null:
		return t
	var img := vp.get_texture().get_image()
	return ImageTexture.create_from_image(img) if img != null else null


static var _copy_rid := RID()   # the last copy (one fade at a time): freed when the next one is made
static var _copy_size := Vector2i.ZERO
static var _handed: Array[WeakRef] = []   # the textures over it that were handed out


## The viewport's picture copied into a texture of its own on the GPU (Texture2DRD); null when the renderer can't.
static func gpu_copy(vp: Viewport) -> Texture2D:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return null
	var src := RenderingServer.texture_get_rd_texture(vp.get_texture().get_rid())
	if not src.is_valid():
		return null
	var f := rd.texture_get_format(src)
	if f == null or (f.usage_bits & RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT) == 0:
		return null
	var size := Vector2i(f.width, f.height)
	if not _copy_rid.is_valid() or _copy_size != size:
		if _copy_rid.is_valid():
			_let_go()
			rd.free_rid(_copy_rid)
		var nf := RDTextureFormat.new()
		nf.format = f.format
		nf.width = f.width
		nf.height = f.height
		nf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		_copy_rid = rd.texture_create(nf, RDTextureView.new())
		_copy_size = size
		if not _copy_rid.is_valid():
			return null
	if rd.texture_copy(src, _copy_rid, Vector3.ZERO, Vector3.ZERO, Vector3(f.width, f.height, 1), 0, 0, 0, 0) != OK:
		return null
	var t := Texture2DRD.new()
	t.texture_rd_rid = _copy_rid
	_handed = _handed.filter(func(w: WeakRef) -> bool: return w.get_ref() != null)
	_handed.append(weakref(t))
	return t


## Before the copy is freed (the window changed size): an earlier fade still holding a texture over it would be drawn
## with a freed one ("Texture (binding: 1, index 0) is not a valid texture").
static func _let_go() -> void:
	for w: WeakRef in _handed:
		var t := w.get_ref() as Texture2DRD
		if t != null:
			t.texture_rd_rid = RID()
	_handed.clear()


func _ready() -> void:
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	_rect.material = mat
	add_child(_rect)
	visible = false


## Start over `old` (the window before the change; black when null). `layout_rect` = where the 640 x 480 layout
## sits in the window, in screen pixels.
func start(old: Texture2D, layout_rect: Rect2) -> void:
	var img := mask_image()
	if img != null and _mask_tex == null:
		_mask_tex = ImageTexture.create_from_image(img)
	var mat := _rect.material as ShaderMaterial
	if old == null:
		var black := Image.create(4, 4, false, Image.FORMAT_RGB8)
		old = ImageTexture.create_from_image(black)
	mat.set_shader_parameter("old_screen", old)
	mat.set_shader_parameter("mask", _mask_tex)
	mat.set_shader_parameter("rect", Vector4(layout_rect.position.x, layout_rect.position.y, layout_rect.size.x, layout_rect.size.y))
	var vp := get_viewport().get_visible_rect().size if is_inside_tree() else Vector2(LAYOUT)
	mat.set_shader_parameter("window", vp)
	step = 0
	_ms = 0.0
	running = true
	visible = true
	mat.set_shader_parameter("step", 0.0)
	var now := Time.get_ticks_msec()
	var in_play: bool = is_inside_tree() and get_tree().get_first_node_in_group("summoner") != null
	if in_play or now - _sound_at >= SOUND_GAP_MS:
		_sound_at = now
		Sound.play(SOUND)


func advance(ms: float) -> void:
	if not running:
		return
	_ms += ms
	step = mini(int(_ms / TICK_MS), STEPS)
	(_rect.material as ShaderMaterial).set_shader_parameter("step", float(step))
	if step >= STEPS:
		running = false
		visible = false
		(_rect.material as ShaderMaterial).set_shader_parameter("old_screen", null)   # done with the old screen
		finished.emit()


func _process(delta: float) -> void:
	advance(delta * 1000.0)
