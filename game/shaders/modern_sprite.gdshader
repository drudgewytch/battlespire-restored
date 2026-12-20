// Modern lighting (not original): decorative flats as in original_sprite.gdshader (same uniforms and yaw-only
// billboard), lit by Godot's lights and fogged by the Environment. Flame flats glow (self_lit).
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap;

global uniform float bs_time_ms;
global uniform float bs_far;          // the far distance (game units)
global uniform int bs_original_fog;   // 1: the original fog, which draws nothing beyond the far distance

uniform sampler2D idx_tex : filter_nearest;
#include "res://shaders/smooth_texel.gdshaderinc"
uniform sampler2D lut_tex : filter_nearest;
uniform int frames = 1;
uniform float frame_ms = 0.0;
uniform bool masked = true;
uniform float self_lit = 0.0;   // flames are their own light

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

void vertex() {
	vec3 pos = MODEL_MATRIX[3].xyz;
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec3 dir = vec3(cam.x - pos.x, 0.0, cam.z - pos.z);
	dir = length(dir) > 0.0001 ? normalize(dir) : vec3(0.0, 0.0, 1.0);
	vec3 right = vec3(dir.z, 0.0, -dir.x);
	VERTEX = right * VERTEX.x + vec3(0.0, VERTEX.y, 0.0);   // yaw-only billboard
	NORMAL = dir;
}

void fragment() {
	if (-VERTEX.z * 100.0 > bs_far && bs_original_fog == 1) {
		discard;   // code: with the original fog nothing is drawn beyond the far distance (as original_light)
	}
	float frame = (frames > 1 && frame_ms > 0.0) ? float(int(bs_time_ms / frame_ms) % frames) : 0.0;   // whole numbers: mod() can give `frames` itself on AMD chips, a frame that is not there
	vec3 col;
	if (bs_smooth == 1) {
		float cover;
		col = bs_smooth_colour(idx_tex, lut_tex, UV, frame, frames, 31, false, masked, cover);
		if (cover < 0.5) {
			discard;
		}
	} else {
		float idx = float(bs_flat_texel(idx_tex, UV, frame, frames));   // clamped in its frame, no repeat
		if (masked && idx < 0.5) {
			discard;
		}
		col = texelFetch(lut_tex, ivec2(int(idx) / 2, 31), 0).rgb;
	}
	ALBEDO = to_linear(col);
	ROUGHNESS = 0.9;
	SPECULAR = 0.2;
	EMISSION = ALBEDO * self_lit;
}
