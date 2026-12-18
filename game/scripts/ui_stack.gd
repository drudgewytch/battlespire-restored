extends RefCounted
## The screens up, in the order they opened: menu screens (menu_screen.gd) and help pages (help_page.gd). Only the
## top one's hotspots count (tooltips); the Command Bar's are covered while any is up. As in the original, where
## the menu stack (0x16FFD4) runs only its top menu. Tooltips draw on their own top layer (hud.gd TIP_LAYER), so a
## covered screen must not show one.

static var _up: Array = []


static func push(n: Object) -> void:
	_up.erase(n)
	_up.append(n)


static func remove(n: Object) -> void:
	_up.erase(n)


static func _prune() -> void:
	# untyped: a freed screen can't be passed as Object (the engine error the maintainer saw); is_instance_valid sorts it out
	_up = _up.filter(func(n) -> bool: return is_instance_valid(n) and (n as Node).is_inside_tree())


static func is_top(n: Object) -> bool:
	_prune()
	return not _up.is_empty() and _up.back() == n


static func any_up() -> bool:
	_prune()
	return not _up.is_empty()
