// A flat cap over a room the level leaves open to the void (L1's bones room), drawn in the level's haze colour, unlit,
// so it reads as the original's black void in modern lighting (where nothing is cut off at the far distance). See
// ceiling_caps.gd.
shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled;

uniform vec4 colour : source_color = vec4(0.0, 0.0, 0.0, 1.0);   // the haze colour (sRGB)

void vertex() {
	// a hair farther from the camera than its true depth, so geometry that meets it at the same height (the
	// alcove's ceiling at the room's wall tops) wins instead of flickering against it
	vec4 v = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	v.xyz *= 1.0015;
	POSITION = PROJECTION_MATRIX * v;
}

void fragment() {
	ALBEDO = colour.rgb;
}
