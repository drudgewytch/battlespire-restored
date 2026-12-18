// The modkit's special/sky faces (not original; sky_face.gd): each pixel is what the level's background shows in
// that direction from the eye, so the face can't be told from the sky and hides everything behind it (it is drawn
// opaque and writes depth). Outdoors that is the sky (level_sky.gdshaderinc, the sky shader's own code and values);
// with a plain background (no sky, an interior, under water) it is the background colour. Unlit, takes no shadows
// and casts none.
//
// Fog: the background gets Godot's fog as if infinitely far (fog_sky_affect of it), not the fog at the face's depth.
// sky_face.gdshader (fog_disabled) redoes that fog itself (fog_amount); sky_face_far.gdshader, used while the
// volumetric fog is on (modern lighting under water), lets Godot fog the face at a far depth instead, as it fogs
// the background.

#include "res://shaders/level_sky.gdshaderinc"

uniform bool use_sky = false;                          // the background is the sky (else bg_colour)
uniform vec3 bg_colour : source_color = vec3(0.0);     // Environment.background_color
uniform float energy = 1.0;                            // Environment.background_energy_multiplier
uniform vec3 fog_colour : source_color = vec3(0.0);    // Environment.fog_light_color
uniform float fog_amount = 0.0;                        // fog_sky_affect while the fog is on, else 0

void vertex() {
#ifdef SKY_FACE_FAR
	// (skip_vertex_transform) drawn and depth-tested where it is, but the position Godot's fog reads is far out
	// along the same line of sight, as the background is
	vec3 at = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	POSITION = PROJECTION_MATRIX * vec4(at, 1.0);
	VERTEX = at * 1000.0;
	NORMAL = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	if (IN_SHADOW_PASS) {
		POSITION = vec4(0.0, 0.0, 0.0, 1.0);
	}
#endif
	if (IN_SHADOW_PASS) {
		VERTEX = vec3(0.0);   // casts no shadow: nothing drawn into the shadow maps
	}
}

void fragment() {
	// the world direction from the eye through this pixel, worked out as Godot's sky pass does (from the pixel's
	// place on the screen, not the face's interpolated position) so both land on the same sky texel
	vec2 ndc = SCREEN_UV * 2.0 - 1.0;
	vec3 view = vec3((ndc.x + PROJECTION_MATRIX[2][0]) / PROJECTION_MATRIX[0][0],
		(ndc.y + PROJECTION_MATRIX[2][1]) / PROJECTION_MATRIX[1][1], -1.0);
	vec3 d = normalize(mat3(INV_VIEW_MATRIX) * view);
	vec3 col = use_sky ? level_sky_colour(d, CAMERA_POSITION_WORLD, -INV_VIEW_MATRIX[2].xyz) : bg_colour;
#ifdef SKY_FACE_FAR
	ALBEDO = col * energy;   // Godot's fog follows (at the far position the vertex stage gave it)
#else
	ALBEDO = mix(col * energy, fog_colour, fog_amount);
#endif
}
