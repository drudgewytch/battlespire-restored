extends RefCounted
## The game's distance approximations, in level units (1 unit = 1 cm) from Godot metres (code).

const U := 100.0


## 2D (ground plane): |dx| + |dz| - min/2 (code, 0x1B900).
static func dist2d(a: Vector3, b: Vector3) -> int:
	var dx := absf(a.x - b.x) * U
	var dz := absf(a.z - b.z) * U
	return int(dx + dz - minf(dx, dz) / 2.0)


## 3D: max(d2, |dy|) + min(d2, |dy|)/4 (code, 0x1B91B).
static func dist3d(a: Vector3, b: Vector3) -> int:
	var d2 := float(dist2d(a, b))
	var dy := absf(a.y - b.y) * U
	return int(maxf(d2, dy) + minf(d2, dy) / 4.0)


## Yaw (Godot, radians) that faces from a towards b; front is -z.
static func yaw_to(a: Vector3, b: Vector3) -> float:
	return atan2(-(b.x - a.x), -(b.z - a.z))
