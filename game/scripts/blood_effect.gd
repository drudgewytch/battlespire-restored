extends Sprite3D
## Hit blood (code, 0x438A9 -> 0x1D8DF): BLOD00, or BLOD90 with Childguard on (read at each hit, childguard.gd), spawned at the target's position
## `height` up (the original: 40 units; monsters pass ~60% of their height, the design call) and 10 units
## towards the camera, 100 ms a frame, gone after the last frame. It doesn't move.

const Childguard := preload("res://scripts/childguard.gd")
const SpriteBillboard := preload("res://scripts/sprite_billboard.gd")
const FRAME_MS := 100.0
const METRES_PER_PIXEL := 0.0049   # same sprite scale as creatures (measured; sprite_billboard.gd)

var _frames: Array = []
var effect_name := "BLOD00"
var _ms := 0.0
## The struck figure's sprite: WALL CLIP (sprite_billboard.gd) draws it nearer the camera than it stands, up to half its
## width, which put the blood behind it. The blood is drawn as much nearer, on the same pixels.
var _over: Node3D = null
var _at := Vector3.ZERO        # where the blood is
static var _tex := {}


func _init() -> void:
	billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	shaded = false
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF   # effects cast no shadows
	pixel_size = METRES_PER_PIXEL
	add_to_group("blood")
	add_to_group("effect")


## `effect` "" = the hit blood (Childguard's choice); other effects (TWINKLE) by name.
static func spawn(parent: Node, target_pos: Vector3, cam_pos: Vector3, height := 0.40, effect := "", over: Node3D = null) -> Node:
	var b: Sprite3D = load("res://scripts/blood_effect.gd").new()
	var blood := effect == ""
	if blood:
		effect = Childguard.blood()
	b.effect_name = effect
	if not blood:
		b.remove_from_group("blood")
	var fx: Variant = Data.read_json(Data.build_dir.path_join("effects/effects.json"))
	if fx is Dictionary and fx.has(effect):
		b._frames = fx[effect][0]["frames"]
	var to_cam := cam_pos - target_pos
	to_cam.y = 0.0
	var toward := to_cam.normalized() * 0.10 if to_cam.length() > 0.001 else Vector3.ZERO
	parent.add_child(b)
	b._at = target_pos + Vector3(0, height, 0) + toward
	b.global_position = b._at
	b._over = over
	b._place(cam_pos)
	b._show(0)
	return b


## Call before moving the body; `to` is the destination's floor point.
const TELEPORT_SOUND := 420   # 413 (magicka impact) sounded like a fireball; 420 is the original's
                               # sparkle sound (the sparkle fade, sparkle_fade.gd), heard for teleports and item respawns
const TELEPORT_AT := 0.9   # m above the feet


static func teleport_fx(body: Node3D, to: Vector3) -> void:
	if body == null or not body.is_inside_tree():
		return
	var parent := body.get_parent()
	var cam := body.get_viewport().get_camera_3d()
	var from := body.global_position
	spawn(parent, from, cam.global_position if cam else from, TELEPORT_AT, "TWINKLE")
	spawn(parent, to, cam.global_position if cam else to, TELEPORT_AT, "TWINKLE")
	# the traveller hears it wherever it lands (placed at the landing
	# before the move, a far teleport was out of range and never started); everyone else hears it at the landing
	if body == Sound.listener or (Sound.listener == null and body.get("is_player") == true):
		Sound.play(TELEPORT_SOUND)
	else:
		Sound.play_at(TELEPORT_SOUND, to)


func _place(cam_pos: Vector3) -> void:
	var k := 1.0
	if _over != null and is_instance_valid(_over) and float(_over.get("wall_pull")) > 0.0:
		var centre := _over.global_position + Vector3(0, _over.offset.y * _over.pixel_size, 0)
		k = SpriteBillboard.pull_scale(cam_pos, centre, float(_over.wall_pull))
	global_position = cam_pos + (_at - cam_pos) * k
	pixel_size = METRES_PER_PIXEL * k


func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam != null and _over != null:
		_place(cam.global_position)
	_ms += delta * 1000.0
	var f := int(_ms / FRAME_MS)
	if f >= maxi(_frames.size(), 1):
		queue_free()
		return
	_show(f)


func _show(f: int) -> void:
	if _frames.is_empty():
		return
	var path := Data.build_dir.path_join("effects").path_join(_frames[f])
	if not _tex.has(path):
		_tex[path] = Data.load_png(path)
	texture = _tex[path]
