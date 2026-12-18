extends RefCounted
## The mouse mode, read back the same way on a real window and in a headless test run (the headless display
## server ignores Input.mouse_mode and always reports VISIBLE, so the last mode asked for is kept here).

static var _asked := Input.MOUSE_MODE_VISIBLE


static func _headless() -> bool:
	return DisplayServer.get_name() == "headless"


static func get_mode() -> Input.MouseMode:
	return _asked if _headless() else Input.mouse_mode


## Capturing the mouse puts it in the middle of the window, so a menu opened just after another closed back to
## play found its cursor there. Freed again within REOPEN_MS, the cursor goes back to where it was.
const REOPEN_MS := 1000
static var _left_at := Vector2i(-1, -1)     # the cursor in the window when the mouse was last captured (-1: nowhere)
static var _left_ms := 0
static var test_pointer: Variant = null     # tests: a Vector2i standing in for the real cursor (headless has none)


static func set_mode(m: Input.MouseMode) -> void:
	var was := get_mode()
	if m == Input.MOUSE_MODE_CAPTURED and was != m:
		_left_at = _pointer()
		_left_ms = Time.get_ticks_msec()
	_asked = m
	Input.mouse_mode = m
	if m == Input.MOUSE_MODE_VISIBLE and was == Input.MOUSE_MODE_CAPTURED:
		if _left_at.x >= 0 and Time.get_ticks_msec() - _left_ms < REOPEN_MS:
			_warp(_left_at)
		_left_at = Vector2i(-1, -1)


## The cursor in the window, (-1, -1) outside it or with the window not in front.
static func _pointer() -> Vector2i:
	if test_pointer is Vector2i:
		return test_pointer
	if _headless() or not DisplayServer.window_is_focused():
		return Vector2i(-1, -1)
	var at := DisplayServer.mouse_get_position() - DisplayServer.window_get_position()
	return at if Rect2i(Vector2i.ZERO, DisplayServer.window_get_size()).has_point(at) else Vector2i(-1, -1)


static func _warp(at: Vector2i) -> void:
	if test_pointer is Vector2i:
		test_pointer = at
	elif not _headless() and DisplayServer.window_is_focused():
		DisplayServer.warp_mouse(at)
