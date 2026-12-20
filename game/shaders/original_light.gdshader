// The original's shading and haze (GAME.EXE).
// Light = ambient + the face's own light (plane header byte 1 << 8, exported as UV2.x; code 0x8D010) + sum of lights within R of B' (1 - d^2/R^2) at each surface point, capped at 16128; shade = total >> 9
// picks the texture's own light row (index = pixel >> 1). Then the level's haze table by view depth.
shader_type spatial;
render_mode unshaded, cull_back;

global uniform sampler2D bs_lights : filter_nearest;   // row 0: x, y, z (units), R (units); row 1: B' (BRIT x 512)
global uniform int bs_light_count;
global uniform float bs_ambient;
global uniform float bs_fog_start;   // units
global uniform float bs_far;
global uniform int bs_original_fog;
global uniform float bs_ground_low;    // ground fog from the level's lowest point (units) ...
global uniform float bs_ground_band;   // ... up through this band // 1: the original's band and cut-off; 0: modern // units
global uniform sampler2D bs_haze : filter_nearest;     // x = 5-bit input, y = fog row (0 haze .. 31 clear)
global uniform float bs_time_ms;
global uniform sampler2D bs_glows : filter_nearest;   // faint blue sigil glows, x y z (units)
global uniform int bs_glow_count;

uniform sampler2D idx_tex : filter_nearest;   // palette indexes, all frames stacked
#include "res://shaders/smooth_texel.gdshaderinc"
uniform sampler2D lut_tex : filter_nearest;   // 128 colours x 32 light rows
uniform int frames = 1;
uniform float frame_ms = 0.0;
uniform bool masked = false;
uniform bool textured = true;
uniform vec4 flat_colour = vec4(0.5, 0.5, 0.5, 1.0);   // raw sRGB (converted once at the end)

varying vec3 world_units;

// The first-person weapon wears copies with in_front set (weapon_view.gd, level_lighting.gd front_material), and its
// depth is squeezed into the slice just behind the near plane (reverse Z: 1 = near), so it draws over the world while
// its own faces still sort among themselves.
uniform bool in_front = false;

void vertex() {
	POSITION = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	if (in_front) {
		POSITION.z = POSITION.w * (1.0 - (1.0 - POSITION.z / POSITION.w) * 0.02);
	}
	world_units = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz * 100.0;   // game units
}

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

// code (0xAFA80): point lights are evaluated at the surface point itself (the original samples every 8 px
// along a span and blends between; per pixel here), on top of the face's flat base (ambient + its own light)
float shade_here(float own) {
	float total = bs_ambient + own * 256.0;
	for (int i = 0; i < bs_light_count; i++) {
		vec4 a = texelFetch(bs_lights, ivec2(i, 0), 0);
		vec3 d = world_units - a.xyz;
		float d2 = dot(d, d);
		float r2 = a.w * a.w;
		if (d2 < r2) {
			total += texelFetch(bs_lights, ivec2(i, 1), 0).x * (1.0 - d2 / r2);
		}
	}
	return floor(min(total, 16128.0) / 512.0);
}

float row_haze_fraction(float r) {
	return 1.0 - clamp(r / 31.0, 0.0, 1.0);   // the glow fades with the haze too
}


// A run-time item model's metal coloured by its material (tint x the colour); a potion's liquid by its kind
// (tint_liquid: only the liquid's pixels, deep reds and oranges, recoloured by their brightness; the teal glass, the
// cork and the highlights keep theirs). White = as drawn.
uniform vec3 tint = vec3(1.0);
uniform bool tint_liquid = false;

bool is_liquid(vec3 c) {
	float hi = max(c.r, max(c.g, c.b));
	float lo = min(c.r, min(c.g, c.b));
	return hi > 0.02 && c.r >= hi && (hi - lo) / hi > 0.72 && c.g < 0.6 * c.r;
}

vec3 item_tint(vec3 c) {
	if (tint_liquid) {
		return is_liquid(c) ? clamp(tint * dot(c, vec3(0.3, 0.59, 0.11)) * 2.4, 0.0, 1.0) : c;
	}
	return clamp(c * tint, 0.0, 1.0);
}

void fragment() {
	float shade = shade_here(floor(UV2.x + 0.5));   // the face's own light, 0-63 (0 for meshes without it)
	float frame = (frames > 1 && frame_ms > 0.0) ? float(int(bs_time_ms / frame_ms) % frames) : 0.0;   // whole numbers: mod() can give `frames` itself on AMD chips, a frame that is not there
	vec2 uv = vec2(fract(UV.x), (frame + fract(UV.y)) / float(frames));
	vec3 col;
	if (textured && bs_smooth == 1) {
		float cover;
		col = bs_smooth_colour(idx_tex, lut_tex, vec2(fract(UV.x), fract(UV.y)), frame, frames, int(shade), true, masked, cover);
		if (cover < 0.5) {
			discard;
		}
	} else if (textured) {
		float idx = floor(texture(idx_tex, uv).r * 255.0 + 0.5);
		if (masked && idx < 0.5) {
			discard;
		}
		col = texelFetch(lut_tex, ivec2(int(idx) / 2, int(shade)), 0).rgb;
	} else {
		col = flat_colour.rgb * (shade / 31.0);
	}
	col = item_tint(col);
	float z = -VERTEX.z * 100.0;   // view depth, game units
	if (z > bs_far && bs_original_fog == 1) {
		discard;   // code: beyond the far distance nothing is drawn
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
		float low = 1.0 - smoothstep(bs_ground_low, bs_ground_low + bs_ground_band, world_units.y);
		float away = smoothstep(bs_far * 0.15, bs_far * 0.6, z);
		row = min(row, 31.0 * (1.0 - low * away));
	}
	ivec3 c5 = ivec3(floor(col * 31.0 + 0.5));
	int r0 = int(floor(row));
	int r1 = min(r0 + 1, 31);
	vec3 h0 = vec3(texelFetch(bs_haze, ivec2(c5.r, r0), 0).r, texelFetch(bs_haze, ivec2(c5.g, r0), 0).g, texelFetch(bs_haze, ivec2(c5.b, r0), 0).b);
	vec3 h1 = vec3(texelFetch(bs_haze, ivec2(c5.r, r1), 0).r, texelFetch(bs_haze, ivec2(c5.g, r1), 0).g, texelFetch(bs_haze, ivec2(c5.b, r1), 0).b);
	vec3 hazed = mix(h0, h1, fract(row));   // smooth between the table's 32 steps
	vec3 glow = vec3(0.0);
	for (int g = 0; g < bs_glow_count; g++) {
		vec3 gd = world_units - texelFetch(bs_glows, ivec2(g, 0), 0).xyz;
		float k = clamp(1.0 - length(gd) / 150.0, 0.0, 1.0);   // 1.5 m reach
		glow += vec3(0.06, 0.13, 0.33) * k * k;                 // faint blue, fading softly
	}
	ALBEDO = to_linear(hazed) + glow * (1.0 - row_haze_fraction(row));
}
