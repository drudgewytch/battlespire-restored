extends SubViewport
## "See what this player sees." (0x35D35 -> 0x36A3D): in the in-game chat room a click on a partner's
## face (co-op) or a teammate's (team) draws that player's live view, 128 x 128, in its face box (the original shrinks
## its 3D viewport to 128 x 128, 0x6EC18 / 0x6EB78). The port renders the level's world from the partner's figure: its
## interpolated place, the eye 72 units over its feet (0x3D0D9) and its heading (LocalData carries no pitch, so the
## view is level).

const PC := preload("res://scripts/player_constants.gd")
const BOX := Vector2i(128, 128)

var figure: Node3D = null
var slot := -1
var cam := Camera3D.new()


func start(fig: Node3D, s: int, world: World3D) -> void:
	figure = fig
	slot = s
	name = "net_peek"
	size = BOX
	world_3d = world
	render_target_update_mode = SubViewport.UPDATE_ALWAYS
	process_mode = Node.PROCESS_MODE_ALWAYS
	cam.fov = PC.FOV_V_DEG
	add_child(cam)
	cam.current = true
	follow()


## The camera at the figure's eye with its heading (false when the figure is gone).
func follow() -> bool:
	if figure == null or not is_instance_valid(figure) or not cam.is_inside_tree():
		return false
	cam.global_transform = Transform3D(Basis(Vector3.UP, float(figure.get("yaw"))), figure.global_position + Vector3(0, PC.EYE_HEIGHT, 0))
	return true


func _process(_delta: float) -> void:
	follow()
