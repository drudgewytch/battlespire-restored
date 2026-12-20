// Decorative flats as the original draws them (GAME.EXE 0x89C60 / 0x8B6F0):
// an upright billboard turning only about the vertical axis, centred on its position, lit once at its centre
// with the same light list, then the level's haze. Frame = (clock / frame ms) mod frames on one global clock.
shader_type spatial;
render_mode unshaded, cull_disabled;

global uniform sampler2D bs_lights : filter_nearest;
global uniform int bs_light_count;
global uniform float bs_ambient;
global uniform float bs_fog_start;
global uniform float bs_far;
global uniform int bs_original_fog;
global uniform float bs_ground_low;    // ground fog from the level's lowest point (units) ...
global uniform float bs_ground_band;   // ... up through this band // 1: the original's band and cut-off; 0: modern
global uniform sampler2D bs_haze : filter_nearest;
global uniform float bs_time_ms;

uniform sampler2D idx_tex : filter_nearest;
#include "res://shaders/smooth_texel.gdshaderinc"
uniform sampler2D lut_tex : filter_nearest;
uniform int frames = 1;
uniform float frame_ms = 0.0;
uniform bool masked = true;

varying flat float shade;
varying flat float base_y;   // the sprite's centre height (units), for the ground fog

void vertex() {
	vec3 pos = MODEL_MATRIX[3].xyz;
	base_y = pos.y * 100.0;
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec3 dir = vec3(cam.x - pos.x, 0.0, cam.z - pos.z);
	dir = length(dir) > 0.0001 ? normalize(dir) : vec3(0.0, 0.0, 1.0);
	vec3 right = vec3(dir.z, 0.0, -dir.x);
	VERTEX = right * VERTEX.x + vec3(0.0, VERTEX.y, 0.0);   // yaw-only billboard (no tilt when looking up/down)
	vec3 c = pos * 100.0;
	float total = bs_ambient;
	for (int i = 0; i < bs_light_count; i++) {
		vec4 a = texelFetch(bs_lights, ivec2(i, 0), 0);
		vec4 b = texelFetch(bs_lights, ivec2(i, 1), 0);
		vec3 d = c - a.xyz;
		float d2 = dot(d, d);
		float r2 = a.w * a.w;
		if (d2 < r2) {
			total += b.x * (1.0 - d2 / r2);
		}
	}
	shade = floor(min(total, 16128.0) / 512.0);
}

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

void fragment() {
	float frame = (frames > 1 && frame_ms > 0.0) ? float(int(bs_time_ms / frame_ms) % frames) : 0.0;   // whole numbers: mod() can give `frames` itself on AMD chips, a frame that is not there
	vec3 col;
	if (bs_smooth == 1) {
		float cover;
		col = bs_smooth_colour(idx_tex, lut_tex, UV, frame, frames, int(shade), false, masked, cover);
		if (cover < 0.5) {
			discard;
		}
	} else {
		float idx = float(bs_flat_texel(idx_tex, UV, frame, frames));   // clamped in its frame, no repeat
		if (masked && idx < 0.5) {
			discard;
		}
		col = texelFetch(lut_tex, ivec2(int(idx) / 2, int(shade)), 0).rgb;
	}
	float z = -VERTEX.z * 100.0;
	if (z > bs_far && bs_original_fog == 1) {
		discard;
	}
	float row = 31.0;
	if (z > bs_fog_start) {
		// A soft fade that reaches the full haze colour at the far distance (the original steps 31 -> 1 and then cuts
		// off, which reads as a hard black wall)
		if (bs_original_fog == 1) {
			// code (0x8BD3D): 31 -> 1 in 32 steps over the band, then nothing is drawn beyond the far distance
			row = clamp(floor((3968.0 - 3840.0 * (z - bs_fog_start) / (bs_far - bs_fog_start)) / 128.0), 1.0, 31.0);
		} else {
			// Eased in, full haze colour at the far distance and beyond (nothing is cut off)
			float t = clamp((z - bs_fog_start) / (bs_far - bs_fog_start), 0.0, 1.0);
			row = 31.0 * (1.0 - t * t);
		}
	}
	if (bs_original_fog == 0 && bs_ground_band > 0.0) {
		// low-lying ground fog, thick at the level's base and away from the camera
		float low = 1.0 - smoothstep(bs_ground_low, bs_ground_low + bs_ground_band, base_y);
		float away = smoothstep(bs_far * 0.15, bs_far * 0.6, z);
		row = min(row, 31.0 * (1.0 - low * away));
	}
	ivec3 c5 = ivec3(floor(col * 31.0 + 0.5));
	int r0 = int(floor(row));
	int r1 = min(r0 + 1, 31);
	vec3 h0 = vec3(texelFetch(bs_haze, ivec2(c5.r, r0), 0).r, texelFetch(bs_haze, ivec2(c5.g, r0), 0).g, texelFetch(bs_haze, ivec2(c5.b, r0), 0).b);
	vec3 h1 = vec3(texelFetch(bs_haze, ivec2(c5.r, r1), 0).r, texelFetch(bs_haze, ivec2(c5.g, r1), 0).g, texelFetch(bs_haze, ivec2(c5.b, r1), 0).b);
	vec3 hazed = mix(h0, h1, fract(row));   // smooth between the table's 32 steps
	ALBEDO = to_linear(hazed);
}
