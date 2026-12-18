extends RefCounted
## Sharp bilinear scaling for the 2D screens: menus, the inventory, the character sheet, talk, books, the automap,
## the spellbook bar, the HUD bar, the message lines and the tooltips. Their 640 x 480 art is drawn scaled by
## k = min(w / 640, h / 480), which is rarely whole (1920 x 1080: 2.25). With plain nearest sampling some texel
## columns then come out 2 px wide and others 3, and font strokes look uneven. This material keeps the inside of
## each texel solid and blends a short ramp (edge_px, 1.75 screen pixels) where two texels meet, so strokes read as
## one even width at any window size, softened a little as DOSBox's scaled window shows them. At 1:1 and when
## shrunk it samples exactly as before. Positions, sizes and
## hotspots are untouched: only the sampling of each texture changes.
##
## Installed once on the scene tree (app.gd): every CanvasItem of the main window that samples with nearest and has
## no material of its own gets it, including items added later. Items with their own shader, linear filtering or
## in a SubViewport (the 3D item views' insides) are left alone.
## Original look (each texel snapped to the nearest pixel): Settings.original_ui_scaling(), no menu row.

const SHADER := """
shader_type canvas_item;
uniform bool sharp = true;
uniform float edge_px = 1.75;   // the blend between two texels, in screen pixels (closest to the DOSBox look)
varying vec4 tint;

void vertex() {
	tint = COLOR;
}

vec4 premul(vec4 c) {
	return vec4(c.rgb * c.a, c.a);   // premultiplied, so a transparent neighbour adds no dark fringe
}

void fragment() {
	ivec2 sz = textureSize(TEXTURE, 0);
	vec2 p = UV * vec2(sz);
	vec2 d = fwidth(p);   // texels per screen pixel
	if (!sharp || d.x > 0.99 || d.y > 0.99 || d.x <= 0.0 || d.y <= 0.0) {
		COLOR = texture(TEXTURE, UV) * tint;   // not magnified: the plain nearest sample
	} else {
		vec2 seam = floor(p + 0.5);
		vec2 q = seam + clamp((p - seam) / (d * edge_px), -0.5, 0.5) - 0.5;   // flat inside a texel, a short ramp at its edge
		vec2 f = q - floor(q);
		ivec2 i = ivec2(floor(q));
		ivec2 hi = sz - 1;
		// TEXTURE is read here, not passed to a function: Godot's canvas shaders can't take it as an argument
		vec4 c00 = premul(texelFetch(TEXTURE, clamp(i, ivec2(0), hi), 0));
		vec4 c10 = premul(texelFetch(TEXTURE, clamp(i + ivec2(1, 0), ivec2(0), hi), 0));
		vec4 c01 = premul(texelFetch(TEXTURE, clamp(i + ivec2(0, 1), ivec2(0), hi), 0));
		vec4 c11 = premul(texelFetch(TEXTURE, clamp(i + ivec2(1, 1), ivec2(0), hi), 0));
		vec4 c = mix(mix(c00, c10, f.x), mix(c01, c11, f.x), f.y);
		c.rgb = c.a > 0.0 ? c.rgb / c.a : vec3(0.0);
		COLOR = c * tint;
	}
}
"""

const Settings := preload("res://scripts/settings.gd")

static var material: ShaderMaterial = null


## Gives the material to every eligible CanvasItem now in the tree and to each one added later.
static func install(tree: SceneTree) -> void:
	if material != null:
		return
	material = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = SHADER
	material.shader = sh
	refresh()
	tree.node_added.connect(func(n: Node) -> void: apply(n))
	_walk(tree.root)


## The setting's current value into the shared material (Settings.set_original_ui_scaling calls it).
static func refresh() -> void:
	if material != null:
		material.set_shader_parameter("sharp", not Settings.original_ui_scaling())


static func _walk(n: Node) -> void:
	apply(n)
	if n is Viewport and n != n.get_tree().root:
		return
	for c in n.get_children():
		_walk(c)


static func apply(n: Node) -> void:
	if material == null or not (n is CanvasItem) or not n.is_inside_tree():
		return
	var ci := n as CanvasItem
	if ci.material != null or ci.use_parent_material or ci.get_viewport() != ci.get_tree().root:
		return
	if not samples_nearest(ci):
		return
	ci.material = material


## True when the item's effective filter is nearest (its own, a parent's, or the project default).
static func samples_nearest(ci: CanvasItem) -> bool:
	var n: Node = ci
	while n is CanvasItem:
		var f := (n as CanvasItem).texture_filter
		if f != CanvasItem.TEXTURE_FILTER_PARENT_NODE:
			return f == CanvasItem.TEXTURE_FILTER_NEAREST
		n = n.get_parent()
	return int(ProjectSettings.get_setting("rendering/textures/canvas_textures/default_texture_filter", 1)) == 0
