extends RefCounted
## Window-wide display settings (port; the design notes): the window mode, the minimum window size, MSAA, vsync and the
## frame-rate cap. Applied at launch (app.gd) and whenever MORE OPTIONS changes a row (options_screen.gd). Level-wide
## ones (brightness, smooth textures) go through apply_level, from level_viewer.gd.

const Settings := preload("res://scripts/settings.gd")

## The smallest window the 640x480 layouts are drawn for.
const MIN_SIZE := Vector2i(640, 480)
## Brightness steps: the 3D view's Environment adjustment per step of Settings.brightness().
const BRIGHTNESS_STEP := 0.15

static var applied_mode := ""      # the last window mode asked for (headless runs ignore the real window)
static var splash_closed := false  # the launch window has become the game window
static var applied_resolution := "" # the last RESOLUTION a window was sized for (a change resizes it once)


static func window_mode_for(s: String) -> DisplayServer.WindowMode:
	match s:
		"fullscreen":
			return DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
		"borderless":
			return DisplayServer.WINDOW_MODE_FULLSCREEN   # Godot's "fullscreen" is a borderless window over the screen
	return DisplayServer.WINDOW_MODE_WINDOWED


## RESOLUTION's size: the window's size in Window mode (Native: none, the window keeps its size).
static func window_size_for(r: String) -> Vector2i:
	if r == "low":
		return Vector2i(640, 480)
	var p := r.split("x")
	if p.size() == 2 and p[0].is_valid_int() and p[1].is_valid_int():
		return Vector2i(int(p[0]), int(p[1]))
	return Vector2i.ZERO


## The lines the 3D view is drawn at (0: the window's own).
static func lines_for(r: String) -> int:
	return window_size_for(r).y


## The 3D view's render scale for a window `h` rows high: drawn at RESOLUTION's lines and scaled up (never above the
## window's own). Godot can't switch the monitor's mode, so in Monitor and Fill this is what a resolution is.
static func scale_3d_for(r: String, h: float) -> float:
	var lines := lines_for(r)
	if lines <= 0 or h <= 0.0:
		return 1.0
	return minf(1.0, float(lines) / h)


## How the 3D view is scaled up: 640x480 is the crunchy 1997 look, hard pixels (nearest); every other size is filtered.
## Only the 3D view is scaled: text, the HUD and help stay at the window's own size.
static func scaling_mode_for(r: String) -> Viewport.Scaling3DMode:
	return Viewport.SCALING_3D_MODE_NEAREST if r == "low" else Viewport.SCALING_3D_MODE_BILINEAR


## MSAA as drawn: none at 640x480 (its hard edges are the look), else the MSAA setting.
static func msaa_drawn(r: String = Settings.resolution()) -> Viewport.MSAA:
	return Viewport.MSAA_DISABLED if r == "low" else msaa_for(Settings.msaa())


## Window mode: a window of `size`, shrunk to fit the screen, centred where it was.
static func size_window(win: Window, size: Vector2i) -> void:
	var area := DisplayServer.screen_get_usable_rect(win.current_screen)
	var k := minf(1.0, minf(float(area.size.x) / size.x, float(area.size.y) / size.y))
	var s := Vector2i(Vector2(size) * k)
	var centre := win.position + win.size / 2
	var pos := centre - s / 2
	if area.has_point(centre):
		pos = pos.clamp(area.position, area.end - s)
	win.size = s
	win.position = pos


static func msaa_for(n: int) -> Viewport.MSAA:
	return {2: Viewport.MSAA_2X, 4: Viewport.MSAA_4X, 8: Viewport.MSAA_8X}.get(n, Viewport.MSAA_DISABLED)


static func _headless() -> bool:
	return DisplayServer.get_name() == "headless"


## The window: its mode and its minimum size. A change of mode only when it differs (no flicker on every apply).
static func apply_window(win: Window) -> void:
	if win == null:
		return
	close_splash(win)
	win.min_size = MIN_SIZE
	var mode := Settings.window_mode()
	var res := Settings.resolution()
	if mode == applied_mode and res == applied_resolution:
		return
	var res_changed := res != applied_resolution
	applied_mode = mode
	applied_resolution = res
	if _headless():
		return
	var want := window_mode_for(mode)
	if win.mode != want:
		win.mode = want as Window.Mode
	if mode == "windowed" and res_changed and window_size_for(res) != Vector2i.ZERO:
		size_window(win, window_size_for(res))   # RESOLUTION sizes the window once per change; dragging it still works


## The game starts in a plain window (no splash picture). At launch it takes the viewport size (or RESOLUTION's),
## shrunk to fit the screen, centred where it opened.
static func close_splash(win: Window) -> void:
	if splash_closed:
		return
	splash_closed = true
	if _headless() or win.mode != Window.MODE_WINDOWED:
		return   # no splash picture; the first window is still fitted to the screen and centred
	var area := DisplayServer.screen_get_usable_rect(win.current_screen)
	var want := Vector2(ProjectSettings.get_setting("display/window/size/viewport_width", 1600),
		ProjectSettings.get_setting("display/window/size/viewport_height", 900))
	if window_size_for(Settings.resolution()) != Vector2i.ZERO:
		want = Vector2(window_size_for(Settings.resolution()))   # RESOLUTION's size
	var k := minf(1.0, minf(area.size.x * 0.9 / want.x, area.size.y * 0.9 / want.y))
	var size := Vector2i(want * k)
	var centre := win.position + win.size / 2   # the splash is centred on its screen: so is the game window
	var pos := centre - size / 2
	if area.has_point(centre):   # kept on the screen (a window placed off the screen on purpose stays there)
		pos = pos.clamp(area.position, area.end - size)
	win.borderless = false
	win.size = size
	win.position = pos


## MSAA on the 3D view, vsync and the frame-rate cap.
static func apply_render(vp: Viewport) -> void:
	if vp != null:
		vp.msaa_3d = msaa_drawn()
	Engine.max_fps = Settings.fps_limit()
	if not _headless() and not preload("res://scripts/launch_args.gd").current().has("--perf"):
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if Settings.vsync() else DisplayServer.VSYNC_DISABLED)


static func apply_all(tree: SceneTree) -> void:
	if tree == null:
		return
	apply_window(tree.root)
	apply_render(tree.root)


## Level-wide: the brightness adjustment on the level's Environment and the smooth-textures shader switch.
static func apply_level(env: Environment) -> void:
	var b := Settings.brightness()
	if env != null:
		env.adjustment_enabled = b != 0
		env.adjustment_brightness = 1.0 + BRIGHTNESS_STEP * b
		env.adjustment_contrast = 1.0
		env.adjustment_saturation = 1.0
	set_smooth(Settings.smooth_textures())


## The global shader switch read by the level's texture shaders (bs_smooth, declared in project.godot's
## [shader_globals] so the shaders always compile; smooth_texel.gdshaderinc).
static func set_smooth(on: bool) -> void:
	RenderingServer.global_shader_parameter_set("bs_smooth", 1 if on else 0)
