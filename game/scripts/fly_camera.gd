extends Camera3D
## Free-fly camera. Hold right mouse (or press Tab) to look around.
## WASD move, Space/E up, Q/Ctrl down, Shift = 4x speed, mouse wheel changes speed.

var speed := 5.0
var yaw := 0.0
var pitch := 0.0
var captured := false
var sensitivity := 0.0025


func _ready() -> void:
	# moved per frame (_process) and placed by the level outside physics (markers, respawns): not interpolated,
	# so Godot doesn't warn "Interpolated Camera3D triggered from outside physics process" on every move
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	fov = 75.0
	near = 0.05
	far = 3000.0


func look(new_yaw: float, new_pitch: float) -> void:
	yaw = new_yaw
	pitch = clampf(new_pitch, -1.55, 1.55)
	basis = Basis.from_euler(Vector3(pitch, yaw, 0.0))


func set_captured(on: bool) -> void:
	captured = on
	preload("res://scripts/mouse_mode.gd").set_mode(Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE)


func _unhandled_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			set_captured(mb.pressed)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			speed = minf(speed * 1.25, 500.0)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			speed = maxf(speed / 1.25, 0.2)
	elif e is InputEventMouseMotion and captured:
		var mm := e as InputEventMouseMotion
		look(yaw - mm.relative.x * sensitivity, pitch - mm.relative.y * sensitivity)
	elif e is InputEventKey and e.pressed and not e.echo and (e as InputEventKey).keycode == KEY_TAB:
		set_captured(not captured)


func _process(delta: float) -> void:
	var dir := Vector3.ZERO
	if Input.is_key_pressed(KEY_W):
		dir.z -= 1.0
	if Input.is_key_pressed(KEY_S):
		dir.z += 1.0
	if Input.is_key_pressed(KEY_A):
		dir.x -= 1.0
	if Input.is_key_pressed(KEY_D):
		dir.x += 1.0
	var up := 0.0
	if Input.is_key_pressed(KEY_SPACE) or Input.is_key_pressed(KEY_E):
		up += 1.0
	if Input.is_key_pressed(KEY_Q) or Input.is_key_pressed(KEY_CTRL):
		up -= 1.0
	var mult := 4.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0
	var move := basis * dir.normalized() + Vector3.UP * up
	position += move * speed * mult * delta
