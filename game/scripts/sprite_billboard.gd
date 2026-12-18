extends Sprite3D
## A creature sprite that turns to face the camera and shows the stored facing for the viewing angle,
## like the original's 2D monsters. Frames come from build/sprites/<prefix>_*.png
## with <prefix>.json (exported by bsre.sprites): per animation, five facings (0 front .. 4 back); the
## right-hand side is the left-hand art mirrored.

## measured: world size of one sprite pixel at 100% scale, in metres. (A first fit with a 480-px focal gave 0.0039,
## which the maintainer saw as too small.) Not yet found in the drawing code.
const METRES_PER_PIXEL := 0.0049
## The code's own size (0x8B747): pixels x the scale word x [0xF5968] (1/256) units, + the draw call's 7th argument (0
## for player figures): word 100 = 1/256 unit = 0.0039 m a pixel.
const CODE_METRES_PER_PIXEL := 0.01 / 2.56
var metres_per_pixel := METRES_PER_PIXEL
## Frame time: code divides elapsed ms by a per-image u16 (taken to be the exported "timing" header value, e.g. Scamp
## walk 142 ms; that mapping is a assumed). FRAME_TIME is the fallback when it is 0.
const FRAME_TIME := 0.125

static var _cache := {}  # png path -> texture, shared by every monster

var prefix := ""
var meta: Dictionary = {}
var anim := "walk"
var looping := true
var ping_pong := false   # back and forth (the game's idle plays the 's' set this way)
var _dir_step := 1
var facing := 0
var frame_index := 0
var starts := 0   # plays (re)started: net_world.gd sends it so a repeated swing replays on the other machines
var finished := false
var _clock := 0.0


func _init() -> void:
	billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	shaded = false
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF   # original mode; monster.gd turns it on in modern mode


## Facing to show and whether to mirror it, for a viewer at `angle` radians counter-clockwise from the
## monster's front (seen from above). 45-degree sectors centred on the eight directions.
static func facing_for_angle(angle: float) -> Array:
	var sector := int(floor(fposmod(angle, TAU) / (PI / 4) + 0.5)) % 8
	return [sector, false] if sector <= 4 else [8 - sector, true]


## Angle of the viewer at `cam_pos` around a monster with transform `at` (front = -z), counter-clockwise
## from its front seen from above.
static func view_angle(at: Transform3D, cam_pos: Vector3) -> float:
	var to := cam_pos - at.origin
	var front := -at.basis.z
	to.y = 0.0
	front.y = 0.0
	return atan2(front.cross(to).y, front.dot(to))


## Load <prefix>.json from the build folder. False if this creature's sprites weren't exported.
func setup(sprite_prefix: String) -> bool:
	prefix = sprite_prefix
	var m: Variant = Data.read_json(_dir().path_join(prefix + ".json"))
	meta = m if m is Dictionary else {}
	return meta.has("anims")


## Load every frame of a creature's sprites into the shared cache (at level load), so the first time a
## monster comes into view doesn't stall the game while its images load.
static func preload_frames(sprite_prefix: String) -> int:
	var dir := Data.build_dir.path_join("sprites")
	var m: Variant = Data.read_json(dir.path_join(sprite_prefix + ".json"))
	if not m is Dictionary:
		return 0
	var n := 0
	for a_name: String in m.get("anims", {}):
		for f: Dictionary in m["anims"][a_name]:
			for file: String in f["frames"]:
				var path := dir.path_join(file)
				if not _cache.has(path):
					_cache[path] = Data.load_png(path)
				n += 1
	return n


func play(nm: String, loop := true, back_and_forth := false) -> void:
	if nm == anim and looping == loop and ping_pong == back_and_forth and not finished:
		return
	anim = nm
	looping = loop
	ping_pong = back_and_forth
	starts += 1
	_dir_step = 1
	frame_index = 0
	finished = false
	_clock = 0.0


func frame_count() -> int:
	var f := _facings()
	if anim == "death" and not f.is_empty():
		return (f[0]["frames"] as Array).size()
	return (f[mini(facing, f.size() - 1)]["frames"] as Array).size() if not f.is_empty() else 0


func advance(delta: float) -> void:
	_clock += delta
	var ft := _frame_time()
	while _clock >= ft:
		_clock -= ft
		var n := frame_count()
		if ping_pong and n > 1:
			if frame_index + _dir_step < 0 or frame_index + _dir_step >= n:
				_dir_step = -_dir_step
			frame_index += _dir_step
		elif frame_index + 1 < n:
			frame_index += 1
		elif looping:
			frame_index = 0
		else:
			finished = true


const DEATH_FRAME_TIME := 0.1


func _frame_time() -> float:
	if anim == "death":
		return DEATH_FRAME_TIME
	var f := _facings()
	if f.is_empty():
		return FRAME_TIME
	var ms := float(f[mini(facing, f.size() - 1)].get("timing", 0))
	return ms / 1000.0 if ms > 0.0 else FRAME_TIME


## Pick facing, mirroring and frame for a camera at `cam_pos`, and set the texture; then the WALL CLIP pull.
func update_view(cam_pos: Vector3) -> void:
	_update_frame(cam_pos)
	update_pull(cam_pos)


func _update_frame(cam_pos: Vector3) -> void:
	# the stagger pose has no animation of its own: handle it before looking up "stun" frames
	if anim == "stun":
		# code: the stagger pose is d00 frame 0 from every side, mirrored when seen from the right
		var dset: Array = meta.get("anims", {}).get("death", [])
		if dset.is_empty():
			texture = null
			return
		var side := facing_for_angle(view_angle(global_transform if is_inside_tree() else transform, cam_pos))
		facing = 0
		if flip_h != side[1]:
			flip_h = side[1]
		visible = true
		_set_frame(dset[0], 0)
		return
	var f := _facings()
	if f.is_empty():
		texture = null
		return
	if anim == "death":
		# code: death is the d00 file only (16 frames dissolving into light), whatever the view; the
		# exported d01-d04 aren't referenced by the game's code
		facing = 0
		if flip_h:
			flip_h = false
		visible = not finished
	else:
		var pick := facing_for_angle(view_angle(global_transform if is_inside_tree() else transform, cam_pos))
		facing = mini(pick[0], f.size() - 1)
		var flip: bool = pick[1] and f.size() > 1
		if flip_h != flip:
			flip_h = flip
	_set_frame(f[facing], frame_index)


## The image _set_frame last put up (perf: a creature shows the same image for several frames; the path lookup and
## the setters, each of which rebuilds the sprite's quad, are skipped while it stays the same).
var _shown_entry: Dictionary = {}
var _shown_index := -1
var _shown_tex: Texture2D = null


func _set_frame(entry: Dictionary, index: int) -> void:
	var frames: Array = entry["frames"]
	var i := mini(index, frames.size() - 1)
	if i == _shown_index and is_same(entry, _shown_entry) and texture != null and is_same(texture, _shown_tex):
		return   # the same frame of the same set: everything below would set what is already set
	var path := _dir().path_join(frames[i])
	if not _cache.has(path):
		_cache[path] = Data.load_png(path)
	texture = _cache[path]
	var ps := metres_per_pixel * scale_of(entry) / 100.0
	if pixel_size != ps:
		pixel_size = ps
	if not centered:
		centered = true
	var off := Vector2(0, float(entry["size"][1]) / 2.0)   # feet on the floor (assumed: anchor at the bottom)
	if offset != off:
		offset = off
	_shown_entry = entry
	_shown_index = i
	_shown_tex = texture


## The image's scale word (header u16 +0x16): the code sizes every drawn sprite by it, word / 256 units per pixel
## (0x8B747, constant 0xF5968 = 1/256), per image, players included. Exports before "scale_word" carry only its low
## byte as "scale"; 0 there is the word 256 (BFE Z, the only one in BSI.BSA).
static func scale_of(entry: Dictionary) -> float:
	if entry.has("scale_word"):
		return float(entry["scale_word"])
	var s := int(entry.get("scale", 100))
	return 256.0 if s == 0 else float(s)


## ---- WALL CLIP (multiplayer videos; not original) ---- The picture is far wider than the body (radius 0.16 m), so a
## wall behind a figure seen at an angle cut its side away. Modern (Settings.original_figure_clip false) draws the
## sprite with PULL_SHADER: every point moved toward the camera along its own line of sight (so it covers the same
## pixels) until the sprite's centre is `wall_pull` metres nearer: half the picture's width, but never past a wall
## between the figure and the camera (rays from the sprite's centre, feet and both sides; a side that is inside the
## wall behind starts at that wall's face). Light and shadows are worked out where the figure stands (LIGHT_VERTEX),
## and the shadow passes draw the sprite unpulled, so lighting and shadows are the original's. Original: Godot's own
## sprite material, unpulled.
const Settings := preload("res://scripts/settings.gd")
const PULL_LAYER := 1          # the world (level_collision.gd, doors)
const PULL_MARGIN := 0.05      # metres kept clear of a wall in front
const PULL_MAX := 1.0
const PULL_RANGE := 25.0       # metres: farther figures are drawn where they stand (a cut there is a few pixels; no rays)
const PULL_SHADER := """shader_type spatial;
render_mode cull_disabled%s;
%s
// sprite_billboard.gd WALL CLIP: Godot's Sprite3D material (Y billboard keeping scale, sRGB vertex colour, alpha
// cut at 0.5), with the sprite moved toward the camera.
uniform float fade = 1.0;      // DRAW_FADE: the opacity (a Chameleon / Shadow cloak fading in and out)
uniform float glow = 0.0;      // the picture's own light (modern lighting: Fire and Frost Daedra)
uniform float far_cut = 0.0;   // m: with the original fog nothing is drawn beyond the far distance (0 = no cut)
uniform float pull = 0.0;      // metres the sprite's centre comes toward the camera
uniform float centre_y = 0.0;  // the sprite's centre above its origin (metres)
varying flat float pull_k;     // the pull's scale toward the camera (1 = none)

void vertex() {
	if (!OUTPUT_IS_SRGB) {
		COLOR.rgb = mix(pow((COLOR.rgb + vec3(0.055)) * (1.0 / (1.0 + 0.055)), vec3(2.4)), COLOR.rgb * (1.0 / 12.92),
				lessThan(COLOR.rgb, vec3(0.04045)));
	}
	mat4 world = mat4(
			vec4(normalize(cross(vec3(0.0, 1.0, 0.0), MAIN_CAM_INV_VIEW_MATRIX[2].xyz)), 0.0),
			vec4(0.0, 1.0, 0.0, 0.0),
			vec4(normalize(cross(MAIN_CAM_INV_VIEW_MATRIX[0].xyz, vec3(0.0, 1.0, 0.0))), 0.0),
			MODEL_MATRIX[3]) * mat4(
			vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
			vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
			vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
			vec4(0.0, 0.0, 0.0, 1.0));
	pull_k = 1.0;
	// the camera's view only: a shadow pass (another eye) draws the sprite where it stands
	if (pull > 0.0 && distance(INV_VIEW_MATRIX[3].xyz, MAIN_CAM_INV_VIEW_MATRIX[3].xyz) < 0.001) {
		// every point toward the camera along its own line of sight: p' = cam + (p - cam) * k
		vec3 cam = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
		float dist = distance((world * vec4(0.0, centre_y, 0.0, 1.0)).xyz, cam);
		// a figure right in front drew over the swinging blade: never pulled nearer than 0.5 m
		pull_k = max(dist - pull, min(dist, 0.5)) / max(dist, 0.05);
		world = mat4(vec4(pull_k, 0.0, 0.0, 0.0), vec4(0.0, pull_k, 0.0, 0.0), vec4(0.0, 0.0, pull_k, 0.0),
				vec4(cam * (1.0 - pull_k), 1.0)) * world;
	}
	MODELVIEW_MATRIX = VIEW_MATRIX * world;
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	// the original's far plane holds for every polygon, sprites too (0x6EE2A sets 1 / F for the frame): view depth
	// where the figure stands (the pull moves it nearer)
	if (far_cut > 0.0 && -VERTEX.z / pull_k > far_cut) {
		discard;
	}
	vec4 c = texture(texture_albedo, UV);
#ifdef DRAW_TINT
	// the original's blend table TINT.002 (BHDR u7 = 2: Ghost, Wraith): a grey pixel lays the table's colour over
	// what is behind it, white fully, black not at all (the picture's black surround is clear). Index 0 is the
	// ramp's brightest step (the skull's crown, the joints), drawn through the table like the rest, not keyed out as
	// in a plain masked picture: the export marks it transparent, so it counts as white here (1128: holes in the skull)
	float g = c.a < 0.5 ? 1.0 : c.r;
	if (g < 0.02) {
		discard;
	}
	ALBEDO = tint_colour;
	ALPHA = g * fade;
#else
	c *= COLOR;
	if (c.a < 0.5) {
		discard;
	}
	ALBEDO = c.rgb;
	EMISSION = c.rgb * glow;
#ifdef DRAW_FADE
	ALPHA = fade;
#endif
	LIGHT_VERTEX = VERTEX / pull_k;   // lit and shadowed where the figure stands (view space: the camera is the origin)
#endif
}
"""

## How the sprite is drawn: DRAW_CUT the cut-out (Godot's own material when nothing else needs the shader), DRAW_FADE
## the cut-out see-through by `fade` (a Chameleon / Shadow cloak, monster.gd), DRAW_TINT the original's translucent
## blend table (Ghost, Wraith).
enum { DRAW_CUT, DRAW_FADE, DRAW_TINT }
## TINT.002's full colour (its row 0, about (9, 11, 13) of 31): the blend table the Ghost and Wraith pictures use.
const TINT_COLOUR := Color8(74, 90, 107)
## Sprite sets drawn through a blend table in exports made before "blend" was exported (BHDR u7 = 2 in BSI.BSA).
const TINT_PREFIXES := ["ght", "wth"]

static var _pull_shaders := {}   # [shaded, mode] -> Shader, shared by every figure
var fade := 1.0                  # opacity, DRAW_FADE below 1 (monster.gd: a cloak fading in and out)
var glow := 0.0                  # the picture's own light, as a share of its colour (monster.gd: modern lighting)
var far_cut := 0.0               # m: not drawn beyond this view depth (the original fog's far distance; 0 = none)
var wall_pull := 0.0             # metres the sprite is drawn toward the camera (0 = where it stands)
var _pull_mat: ShaderMaterial = null
var _pull_tex: Texture2D = null
var _pull_shown := -1.0
var _fade_shown := 1.0
var _glow_shown := 0.0
var _far_shown := 0.0
var _pull_query: PhysicsRayQueryParameters3D = null


static func pull_shader(lit: bool, mode := DRAW_CUT) -> Shader:
	if mode == DRAW_TINT:
		lit = false   # the blend table ignores the light (as the original's)
	var key := [lit, mode]
	if not _pull_shaders.has(key):
		var sh := Shader.new()
		var head := "uniform sampler2D texture_albedo : source_color, filter_nearest, repeat_disable;"
		match mode:
			DRAW_FADE:
				head = "#define DRAW_FADE\n" + head
			DRAW_TINT:
				# the raw grey (not linearised): it is the table row, as in the original
				head = "#define DRAW_TINT\nuniform sampler2D texture_albedo : filter_nearest, repeat_disable;\n" \
					+ "uniform vec3 tint_colour : source_color = vec3(%f, %f, %f);" % [TINT_COLOUR.r, TINT_COLOUR.g, TINT_COLOUR.b]
		sh.code = PULL_SHADER % ["" if lit else ", unshaded", head]
		_pull_shaders[key] = sh
	return _pull_shaders[key]


## The set now shown is drawn through a blend table (Ghost, Wraith).
func translucent() -> bool:
	if _shown_entry.has("blend"):
		return int(_shown_entry["blend"]) != 0
	return prefix in TINT_PREFIXES


func draw_mode() -> int:
	if translucent():
		return DRAW_TINT
	return DRAW_FADE if fade < 0.999 else DRAW_CUT


## Where the shader draws point `p` of a sprite whose centre is `centre`, pulled `pull` metres, for a camera at `cam`
## (the shader's formula: every point scaled toward the camera by the centre's factor).
static func pulled_point(p: Vector3, cam: Vector3, centre: Vector3, pull: float) -> Vector3:
	return cam + (p - cam) * pull_scale(cam, centre, pull)


## The shader's pull_k: never drawn nearer than 0.5 m.
static func pull_scale(cam: Vector3, centre: Vector3, pull: float) -> float:
	var dist := centre.distance_to(cam)
	return maxf(dist - pull, minf(dist, 0.5)) / maxf(dist, 0.05)


## Keep the material and the pull up to date for a camera at `cam_pos` (every frame, from update_view).
func update_pull(cam_pos: Vector3) -> void:
	var mode := draw_mode()
	var clip := Settings.original_figure_clip()
	if clip and mode == DRAW_CUT and glow <= 0.0 and far_cut <= 0.0:
		if _pull_mat != null and material_override == _pull_mat:
			material_override = null
		wall_pull = 0.0
		return
	if _pull_mat == null:
		_pull_mat = ShaderMaterial.new()
	var sh := pull_shader(shaded, mode)
	if _pull_mat.shader != sh:
		_pull_mat.shader = sh
	if material_override != _pull_mat:
		material_override = _pull_mat
	if texture != _pull_tex:
		_pull_tex = texture
		_pull_mat.set_shader_parameter("texture_albedo", texture)
	if far_cut != _far_shown:
		_far_shown = far_cut
		_pull_mat.set_shader_parameter("far_cut", far_cut)
	if glow != _glow_shown:
		_glow_shown = glow
		_pull_mat.set_shader_parameter("glow", glow)
	if fade != _fade_shown:
		_fade_shown = fade
		_pull_mat.set_shader_parameter("fade", fade)
	wall_pull = _clear_pull(cam_pos) if not clip and visible and texture != null and is_inside_tree() else 0.0
	if wall_pull != _pull_shown:
		_pull_shown = wall_pull
		_pull_mat.set_shader_parameter("pull", wall_pull)
		_pull_mat.set_shader_parameter("centre_y", offset.y * pixel_size)


## Half the picture's width, cut short by any wall between the sprite and the camera.
func _clear_pull(cam_pos: Vector3) -> float:
	var hw := texture.get_width() * pixel_size * 0.5
	var c := global_position + Vector3(0, offset.y * pixel_size, 0)
	var dist := c.distance_to(cam_pos)
	var want := minf(minf(hw, PULL_MAX), dist - 0.2)
	if want <= 0.0 or dist > PULL_RANGE:
		return 0.0
	var flat := Vector3(cam_pos.x - c.x, 0.0, cam_pos.z - c.z)
	var side := Vector3(flat.z, 0.0, -flat.x).normalized() if flat.length_squared() > 0.000001 else Vector3.RIGHT
	var space := get_world_3d().direct_space_state
	if _pull_query == null:
		_pull_query = PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ONE, PULL_LAYER)
		var body := get_parent()
		if body is CollisionObject3D:
			_pull_query.exclude = [(body as CollisionObject3D).get_rid()]
	var best := want
	var foot := c - Vector3(0, offset.y * pixel_size * 0.6, 0)
	for p: Vector3 in [c, foot, c + side * hw, c - side * hw]:
		var start := p
		if p != c and p != foot:
			# a side inside the wall behind: look from that wall's face instead
			var h := _ray(space, c, p)
			if not h.is_empty():
				start = (h["position"] as Vector3) + (c - p).normalized() * 0.02
		var to := (cam_pos - start).normalized()
		var hit := _ray(space, start, start + to * (want + PULL_MARGIN))
		if not hit.is_empty():
			best = minf(best, start.distance_to(hit["position"]) - PULL_MARGIN)
	return maxf(best, 0.0)


func _ray(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	_pull_query.from = from
	_pull_query.to = to
	return space.intersect_ray(_pull_query)


const _NO_ANIMS := {}   # read-only defaults for _facings (perf: no new empty dictionary and array per call)
const _NO_FRAMES := []


func _facings() -> Array:
	return meta.get("anims", _NO_ANIMS).get(anim, _NO_FRAMES)


func _dir() -> String:
	return Data.build_dir.path_join("sprites")
