extends Node3D
## Some rooms are open to the void above (L1's bones room: walls 10.24 m tall, no roof). The original shows nothing
## there because it draws nothing beyond its far distance; the modern fog draws far rooms, so they showed overhead.
## Each cap is a flat polygon at the room's wall tops, facing down, unshaded in the level's haze colour (the
## background's colour, so it reads as the void): no shadows, no collision, only in modern lighting and in its own
## zone. Authored data (Godot metres).

const SHADER := preload("res://shaders/ceiling_cap.gdshader")
## level, zone ("" = the level's own), y (wall tops), outline [x, z] round the wall tops.
const CAPS := [
	# L1 bones room: the top edges of 1LAIR2 (y -5.12), closed straight across the lit alcove's mouth (the alcove's
	# own ceiling, at the same height, starts there)
	{"level": "L1", "zone": "", "y": -5.12, "outline": [
		[-40.96, 35.84], [-35.84, 30.72], [-30.72, 30.72], [-25.6, 35.84], [-15.36, 35.84], [-10.24, 30.72],
		[-5.12, 30.72], [0.0, 35.84], [10.24, 35.84], [10.24, 61.44], [0.0, 61.44], [0.0, 66.56], [-5.12, 71.68],
		[-30.72, 71.68], [-35.84, 66.56], [-35.84, 46.08], [-40.96, 40.96]]},
]
const OVERLAP := 0.02   # m: the cap reaches this far under the wall tops, so no crack shows along the seam

var caps: Array[MeshInstance3D] = []
var _material: ShaderMaterial = null
var _modern := false
var _zone := ""


static func caps_for(level: String) -> Array:
	return CAPS.filter(func(c: Dictionary) -> bool: return str(c["level"]) == level)


func setup(level: String, haze: Color) -> void:
	_material = ShaderMaterial.new()
	_material.shader = SHADER
	_material.set_shader_parameter("colour", haze)
	for c: Dictionary in caps_for(level):
		var mi := MeshInstance3D.new()
		mi.name = "cap_%d" % caps.size()
		mi.mesh = build_mesh(c["outline"], float(c["y"]))
		mi.material_override = _material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_meta("zone", str(c["zone"]))
		add_child(mi)
		caps.append(mi)
	_refresh()


## A flat polygon at height y, wound to face down (Godot: clockwise front faces, so seen from below).
static func build_mesh(outline: Array, y: float) -> ArrayMesh:
	var pts := PackedVector2Array()
	for p: Array in outline:
		pts.append(Vector2(float(p[0]), float(p[1])))
	var grown := Geometry2D.offset_polygon(pts, OVERLAP, Geometry2D.JOIN_MITER)
	if not grown.is_empty():
		pts = grown[0]
	var idx := Geometry2D.triangulate_polygon(pts)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	for i in range(0, idx.size(), 3):
		var tri := [pts[idx[i]], pts[idx[i + 1]], pts[idx[i + 2]]]
		var a := Vector3(tri[0].x, y, tri[0].y)
		var b := Vector3(tri[1].x, y, tri[1].y)
		var c := Vector3(tri[2].x, y, tri[2].y)
		if (b - a).cross(c - a).y < 0.0:   # (b-a)x(c-a) up = clockwise seen from below
			var t := b
			b = c
			c = t
		for v: Vector3 in [a, b, c]:
			verts.append(v)
			normals.append(Vector3.DOWN)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	if not verts.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Modern lighting shows the caps; the original lighting doesn't need them (its far cut-off gives the void).
func set_modern(on: bool, haze: Color) -> void:
	_modern = on
	if _material:
		_material.set_shader_parameter("colour", haze)
	_refresh()


func set_zone(zone: String) -> void:
	_zone = zone
	_refresh()


func _refresh() -> void:
	for mi: MeshInstance3D in caps:
		mi.visible = _modern and str(mi.get_meta("zone")) == _zone
