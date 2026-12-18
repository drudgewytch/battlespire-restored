extends RefCounted
## Full-screen 640x480 menus (inventory, conversation, books) keep their art unstretched and centred; the rest of a
## wide (or tall) window is black so the game world doesn't show around them.


static func add_to(layer: CanvasLayer) -> ColorRect:
	var bd := ColorRect.new()
	bd.name = "backdrop"
	bd.color = Color.BLACK
	bd.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bd.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(bd)
	layer.move_child(bd, 0)
	return bd
