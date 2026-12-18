extends RefCounted
## Past the newest it carries on along the last velocity for up to EXTRAP ms, then holds. When a fresh snapshot moves
## the drawn position (after an extrapolation that guessed wrong), the step is blended out over BLEND ms instead of
## jumping; a step over SNAP metres (a teleport, a respawn) is taken at once. The original has none of this: it sets
## the avatar on every packet (0x60F3F) and relies on local floor snapping.

const DELAY := 100.0
const EXTRAP := 200.0
const SNAP := 3.0
const BLEND := 100.0
const KEEP := 32
const MOVING := 0.05   # m/s: slower than this counts as standing (the receiver's 8 / 0 pose split)
const RESYNC := 400.0  # ms: a play clock this far from the stream jumps back onto it

var buf: Array = []      # {t, pos, yaw}, oldest first
var clock := -INF        # sender time being drawn
var pos := Vector3.ZERO
var yaw := 0.0
var moving := false
var extrapolating := false
var _err := Vector3.ZERO
var _err_rate := 0.0     # metres per ms


func empty() -> bool:
	return buf.is_empty()


## Forget the stream (a respawn): nothing is drawn until the next snapshot, which is taken as it is.
func reset() -> void:
	buf.clear()
	clock = -INF
	_err = Vector3.ZERO
	_err_rate = 0.0
	extrapolating = false


## A snapshot at sender time `t` (ms). Older or repeated ones are dropped (unreliable ordered never reorders, but a
## sender's clock can restart with a new level).
func push(t: float, p: Vector3, y: float) -> void:
	if not buf.is_empty() and t <= float(buf[-1]["t"]):
		if float(buf[-1]["t"]) - t < 5000.0:
			return
		buf.clear()   # the sender's clock went back a long way: a new stream
	var before: Variant = null
	if not buf.is_empty() and clock > -INF:
		before = _at(clock)
	# A step over SNAP metres from the last snapshot (a teleport, a respawn) is a jump: drawn at the old spot until
	# its time, then at the new one, never slid across the map between the two
	var jump := not buf.is_empty() and (buf[-1]["pos"] as Vector3).distance_to(p) > SNAP
	buf.append({"t": t, "pos": p, "yaw": y, "jump": jump})
	if buf.size() > KEEP:
		buf.pop_front()
	if clock == -INF or absf((t - DELAY) - clock) > RESYNC:
		clock = t - DELAY
		_err = Vector3.ZERO
		pos = p
		yaw = y
		return
	if before != null:
		var after: Dictionary = _at(clock)
		var step: Vector3 = (before as Dictionary)["pos"] - after["pos"]
		_err += step
		if _err.length() > SNAP:
			_err = Vector3.ZERO   # a jump: taken at once
		_err_rate = _err.length() / BLEND


## Advance by `dt_ms` of local time and return the drawn {pos, yaw, moving}; {} before the first snapshot.
func sample(dt_ms: float) -> Dictionary:
	if buf.is_empty():
		return {}
	clock += dt_ms
	var newest := float(buf[-1]["t"])
	# drift back onto the stream: the play clock leans towards newest - DELAY (both clocks run at the same rate)
	clock += ((newest - DELAY) - clock) * minf(dt_ms / 1000.0, 1.0) * 0.5
	var s := _at(clock)
	if _err != Vector3.ZERO:
		_err = _err.move_toward(Vector3.ZERO, _err_rate * dt_ms)
	pos = s["pos"] + _err
	yaw = s["yaw"]
	moving = float(s["speed"]) > MOVING
	extrapolating = bool(s["extra"])
	return {"pos": pos, "yaw": yaw, "moving": moving}


## Position and yaw at sender time `t`.
func _at(t: float) -> Dictionary:
	var first: Dictionary = buf[0]
	if t <= float(first["t"]) or buf.size() == 1:
		return {"pos": first["pos"] if t <= float(first["t"]) else buf[-1]["pos"], "yaw": first["yaw"] if t <= float(first["t"]) else buf[-1]["yaw"], "speed": 0.0, "extra": t > float(buf[-1]["t"])}
	for i in range(buf.size() - 1, 0, -1):
		var a: Dictionary = buf[i - 1]
		var b: Dictionary = buf[i]
		var ta := float(a["t"])
		var tb := float(b["t"])
		if t >= ta and t <= tb:
			if bool(b.get("jump", false)):
				return {"pos": a["pos"] if t < tb else b["pos"], "yaw": a["yaw"] if t < tb else b["yaw"], "speed": 0.0, "extra": false}
			var u := (t - ta) / maxf(tb - ta, 0.001)
			var spd := ((b["pos"] as Vector3) - (a["pos"] as Vector3)).length() / maxf((tb - ta) / 1000.0, 0.001)
			return {"pos": (a["pos"] as Vector3).lerp(b["pos"], u), "yaw": lerp_angle(float(a["yaw"]), float(b["yaw"]), u), "speed": spd, "extra": false}
	# past the newest: along the last velocity, at most EXTRAP ms
	var a2: Dictionary = buf[-2]
	var b2: Dictionary = buf[-1]
	var span := maxf(float(b2["t"]) - float(a2["t"]), 0.001)
	var vel: Vector3 = ((b2["pos"] as Vector3) - (a2["pos"] as Vector3)) / span if not bool(b2.get("jump", false)) else Vector3.ZERO
	var ahead := minf(t - float(b2["t"]), EXTRAP)
	var spd2 := vel.length() * 1000.0 if t - float(b2["t"]) < EXTRAP else 0.0
	return {"pos": (b2["pos"] as Vector3) + vel * ahead, "yaw": b2["yaw"], "speed": spd2, "extra": true}
