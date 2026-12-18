extends RefCounted
## JSON alone turns every number into a float and every dictionary key into a string, and knows nothing of vectors or
## shared references, so values are tagged where JSON would lose them:
## - an int is a plain JSON number (beyond 2^53: {"__i": "<digits>"}); a float is {"__f": var_to_str(v)} (INF and NaN
##   too), so a plain number always reads back as an int
## - a Dictionary whose keys are all Strings (none starting "__") is a JSON object with sorted keys; any other is
##   {"__map": [[key, value], ...]} sorted by the key's var_to_str
## - PackedByteArray is {"__b64": base64}; every other built-in value type (vectors, Basis, Transform3D, Color, the
##   other packed arrays, StringName) is {"__v": var_to_str(v)}
## - a float or value whose var_to_str text doesn't read back exactly is {"__x": base64 of var_to_bytes(v)}
## - a Dictionary or Array met more than once (the same instance: a worn item that is also in the pack, an item on a
##   hot key, an effect entry an item's link points at) is written in full the first time as {"__id": n, "__d" |
##   "__map" | "__a": ...} and as {"__ref": n, "k": "d" | "a"} after, and reads back as one instance
## - a Node, Resource, other Object, Callable, Signal or RID is never written: check() names its key path.
## Two encodes of equal data give identical text (keys sorted, references numbered in that order).

const MAX_PLAIN_INT := 9007199254740992   # 2^53: larger ints don't survive a JSON double
const _SELF := preload("res://scripts/save_codec.gd")   # inner classes call the outer statics through it
const TAGS := ["__f", "__i", "__v", "__x", "__b64", "__map", "__a", "__d", "__id", "__ref"]


## "" when every value can be written, else the key path of the first one that can't.
static func check(v: Variant, path := "") -> String:
	match typeof(v):
		TYPE_OBJECT, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
			return "%s (%s)" % [path if path != "" else "<root>", type_string(typeof(v))]
		TYPE_DICTIONARY:
			for k: Variant in v:
				var e := check(k, path + "/<key>")
				if e == "":
					e = check(v[k], path + "/" + str(k))
				if e != "":
					return e
		TYPE_ARRAY:
			for i in (v as Array).size():
				var e := check(v[i], path + "/" + str(i))
				if e != "":
					return e
	return ""


## The JSON text of `v` ("" and an error when check() refuses it).
static func to_text(v: Variant) -> String:
	var err := check(v)
	if err != "":
		push_error("save: can't write the value at " + err)
		return ""
	var counts := _Counts.new()
	counts.count(v)
	return JSON.stringify(_Encoder.new(counts).enc(v), "\t", true)


## The value of a to_text() string (null when it isn't one).
static func from_text(s: String) -> Variant:
	var j := JSON.new()
	if j.parse(s) != OK:
		return null
	return _Decoder.new().dec(j.data)


## What str_to_var may read from a file: a value type's constructor with plain numbers (vectors, Basis, Transform,
## Color, Quaternion, Rect, AABB, Plane, Projection, packed arrays of numbers, strings or vectors) or a StringName.
## Never Object(...), Resource(...) / ExtResource(...) (a resource file can carry a script), arrays or dictionaries.
static var _value_re := RegEx.create_from_string(
	"^(Vector[234]i?|Basis|Transform[23]D|Color|Quaternion|Rect2i?|AABB|Plane|Projection|Packed(Byte|Int32|Int64|Float32|Float64|Vector2|Vector3|Vector4|Color)Array)\\([-0-9., e+infa(),]*\\)$")
static var _float_re := RegEx.create_from_string("^(-?inf|nan|-?[0-9]+(\\.[0-9]+)?(e[-+]?[0-9]+)?)$")


static func value_text_ok(s: String) -> bool:
	if s.begins_with("&\"") and s.ends_with("\"") and s.count("\"") == 2:
		return true   # a StringName
	if s.begins_with("PackedStringArray(") and s.ends_with(")") and not s.contains("Object") and not s.contains("Resource"):
		return true   # strings only (str_to_var reads them as strings)
	return _value_re.search(s) != null


static func float_text_ok(s: String) -> bool:
	return _float_re.search(s) != null


static func _is_container(v: Variant) -> bool:
	return v is Dictionary or v is Array


## Identity of containers: a Dictionary or Array has no id, so instances are bucketed by content hash and told apart
## with is_same.
class _Ids:
	var _buckets := {}   # hash -> [[instance, value], ...]

	func find(c: Variant) -> Array:
		for e: Array in _buckets.get(c.hash(), []):
			if is_same(e[0], c):
				return e
		return []

	func add(c: Variant, value: Variant) -> Array:
		var e := [c, value]
		(_buckets.get_or_add(c.hash(), []) as Array).append(e)
		return e


class _Counts:
	var ids := _Ids.new()

	func count(v: Variant) -> void:
		if not (v is Dictionary or v is Array):
			return
		var e := ids.find(v)
		if not e.is_empty():
			e[1] = int(e[1]) + 1
			return
		ids.add(v, 1)
		if v is Dictionary:
			for k: Variant in v:
				count(k)
				count(v[k])
		else:
			for x: Variant in v:
				count(x)

	func shared(v: Variant) -> bool:
		var e := ids.find(v)
		return not e.is_empty() and int(e[1]) > 1


class _Encoder:
	var counts: _Counts
	var written := _Ids.new()   # shared instance -> its id
	var next_id := 0

	func _init(c: _Counts) -> void:
		counts = c

	func enc(v: Variant) -> Variant:
		match typeof(v):
			TYPE_NIL, TYPE_BOOL, TYPE_STRING:
				return v
			TYPE_INT:
				return v if absi(v) < MAX_PLAIN_INT else {"__i": str(v)}
			TYPE_FLOAT:
				return _exact("__f", v)
			TYPE_PACKED_BYTE_ARRAY:
				return {"__b64": Marshalls.raw_to_base64(v)}
			TYPE_DICTIONARY, TYPE_ARRAY:
				return _container(v)
		return _exact("__v", v)

	static func _exact(tag: String, v: Variant) -> Dictionary:
		var s := var_to_str(v)
		var ok := _SELF.float_text_ok(s) if tag == "__f" else _SELF.value_text_ok(s)
		var back: Variant = str_to_var(s) if ok else null
		if ok and typeof(back) == typeof(v) and (back == v or (v is float and is_nan(v) and is_nan(back))):
			return {tag: s}
		return {"__x": Marshalls.raw_to_base64(var_to_bytes(v))}

	func _container(v: Variant) -> Variant:
		var shared := counts.shared(v)
		if shared:
			var e := written.find(v)
			if not e.is_empty():
				return {"__ref": e[1], "k": "d" if v is Dictionary else "a"}
			written.add(v, next_id)
			next_id += 1
		var body: Variant
		var tag := "__a"
		if v is Array:
			body = (v as Array).map(enc)
		else:
			var plain := true
			for k: Variant in v:
				if not (k is String) or (k as String).begins_with("__"):
					plain = false
					break
			if plain:
				var keys: Array = (v as Dictionary).keys()
				keys.sort()
				var o := {}
				for k: String in keys:
					o[k] = enc(v[k])
				body = o
				tag = "__d"
			else:
				var pairs := []
				for k: Variant in v:
					pairs.append([var_to_str(k), k])
				pairs.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
				body = pairs.map(func(p: Array) -> Array: return [enc(p[1]), enc(v[p[1]])])
				tag = "__map"
		if shared:
			return {"__id": int(written.find(v)[1]), tag: body}
		return body if tag != "__map" else {"__map": body}


class _Decoder:
	var made := {}     # id -> instance
	var filled := {}   # id -> true once its body was read

	func _instance(id: int, kind: String) -> Variant:
		if not made.has(id):
			if kind == "a":
				made[id] = []
			else:
				made[id] = {}
		return made[id]

	func dec(v: Variant) -> Variant:
		match typeof(v):
			TYPE_FLOAT:
				return int(v)   # plain numbers are ints (floats are tagged)
			TYPE_ARRAY:
				return (v as Array).map(dec)
			TYPE_DICTIONARY:
				return _dict(v)
		return v

	static func _value(s: String) -> Variant:
		if not _SELF.value_text_ok(s):
			return null   # never build objects (or load resources) from a file
		return str_to_var(s)

	func _dict(d: Dictionary) -> Variant:
		if d.has("__f") and d.size() == 1:
			var ft := str(d["__f"])
			return float(str_to_var(ft)) if _SELF.float_text_ok(ft) else 0.0
		if d.has("__i") and d.size() == 1:
			return str(d["__i"]).to_int()
		if d.has("__v") and d.size() == 1:
			return _value(str(d["__v"]))
		if d.has("__x") and d.size() == 1:
			var x: Variant = bytes_to_var(Marshalls.base64_to_raw(str(d["__x"])))   # never decodes objects
			return null if typeof(x) == TYPE_OBJECT else x
		if d.has("__b64") and d.size() == 1:
			return Marshalls.base64_to_raw(str(d["__b64"]))
		if d.has("__ref"):
			return _instance(int(d["__ref"]), str(d.get("k", "d")))
		if d.has("__id"):
			var id := int(d["__id"])
			var c: Variant = _instance(id, "a" if d.has("__a") else "d")
			if not filled.has(id):
				filled[id] = true
				_fill(c, d)
			return c
		if d.has("__map"):
			var out := {}
			_fill(out, d)
			return out
		var o := {}
		for k: String in d:
			o[k] = dec(d[k])
		return o

	func _fill(c: Variant, d: Dictionary) -> void:
		if d.has("__a"):
			for x: Variant in d["__a"]:
				(c as Array).append(dec(x))
		elif d.has("__d"):
			for k: String in d["__d"]:
				c[k] = dec(d["__d"][k])
		elif d.has("__map"):
			for p: Array in d["__map"]:
				c[dec(p[0])] = dec(p[1])
