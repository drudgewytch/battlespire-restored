extends Node3D
## A named talker flat: a flat (not a creature spawn) with a STRU 108 talk code. Code: the per-frame pass lists every
## flat within the activation radius (0x450F8, kind 0x21 -> 0x45519 -> 0x4553C, list 0xFDC04), and the player's
## attack (0x498C9) acts on those whose id has a STRU 108 code (0x4697B): the final rule's "ZZ1" ends the game, any
## other knocks the player back (level_scripts.gd final_check). Port: these nodes, in the group "coded_flats" while
## they count (interiors.gd: the current zone's; Settings.original_coded_flats: every group's).

var talk_code := ""
var zone := ""        # its interior ("" = the level)
var flat_id := -1
var body: CollisionObject3D = null   # flats have no body (final_check skips it in the sight test)


## One node per named talker flat of `flats` (the level JSON's, interiors' included), under `parent`.
static func build_all(parent: Node3D, flats: Array) -> Array:
	var out := []
	for f: Dictionary in flats:
		var file := str(f.get("file", "")).to_lower()
		if str(f.get("talk", "")) == "" or file in ["monster1", "monster2"] or not (f.get("pos") is Array):
			continue
		if preload("res://scripts/level_collision.gd").removed_here(f):
			continue   # multiplayer-only (STRU 122 = 1)
		var n: Node3D = load("res://scripts/coded_flat.gd").new()
		n.name = "coded_flat_%d" % int(f.get("id", 0))
		n.talk_code = str(f["talk"]).to_upper()
		n.zone = str(f.get("zone", ""))
		n.flat_id = int(f.get("id", -1))
		parent.add_child(n)
		var p: Array = f["pos"]
		n.global_position = Vector3(p[0], p[1], p[2])
		out.append(n)
	return out
