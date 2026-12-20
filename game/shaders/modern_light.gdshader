// Modern lighting (not original): the same palette-indexed textures as original_light.gdshader (same uniforms, so
// level_lighting.gd swaps the shader on the same materials), but lit by Godot's own lights and fogged by the
// Environment's fog. The albedo is the texture's full-bright light row. Flame textures emit on their flame's pixels
// only (emission_mask: the pixels that change between frames).
shader_type spatial;
render_mode cull_back, diffuse_lambert_wrap;   // wrapped diffuse: softer, closer to the original's normal-free light

global uniform float bs_time_ms;
global uniform float bs_far;          // the far distance (game units)
global uniform int bs_original_fog;   // 1: the original fog, which draws nothing beyond the far distance

uniform sampler2D idx_tex : filter_nearest;   // palette indexes, all frames stacked
#include "res://shaders/smooth_texel.gdshaderinc"
uniform sampler2D lut_tex : filter_nearest;   // 128 colours x 32 light rows (row 31 = full bright)
uniform int frames = 1;
uniform float frame_ms = 0.0;
uniform bool masked = false;
uniform bool textured = true;
uniform vec4 flat_colour = vec4(0.5, 0.5, 0.5, 1.0);   // raw sRGB
uniform bool emissive = false;                          // a flame texture
uniform sampler2D emission_mask : filter_nearest;       // 1 where the flame is (one frame's size)
uniform float emission_strength = 1.4;
// Matte by default with a gentle bump worked out from the texture's own light and dark detail; metal and polished
// stone (shiny) keep a sheen
uniform bool shiny = false;
uniform float bump_strength = 1.6;
// code (0x8D010): a face's own light (plane header byte 1, 0-63, exported as UV2.x) raises its light total by
// byte1 << 8 of the 16128 cap; here it shows as that share of the full-bright colour, emitted (e.g. L4's starry
// ceiling, potions, glow strips)
uniform float own_light_scale = 1.0;

float lum_at(vec2 tile, float frame) {
	vec2 uv = vec2(fract(tile.x), (frame + fract(tile.y)) / float(frames));
	float idx = floor(texture(idx_tex, uv).r * 255.0 + 0.5);
	vec3 c = texelFetch(lut_tex, ivec2(int(idx) / 2, 31), 0).rgb;
	return dot(c, vec3(0.299, 0.587, 0.114));
}

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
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

// The first-person weapon wears copies with in_front set (weapon_view.gd, level_lighting.gd front_material), and its
// depth is squeezed into the slice just behind the near plane (reverse Z: 1 = near), so it draws over the world while
// its own faces still sort among themselves.
uniform bool in_front = false;

void vertex() {
	POSITION = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	if (in_front) {
		POSITION.z = POSITION.w * (1.0 - (1.0 - POSITION.z / POSITION.w) * 0.02);
	}
}

void fragment() {
	if (-VERTEX.z * 100.0 > bs_far && bs_original_fog == 1) {
		discard;   // code: with the original fog nothing is drawn beyond the far distance (as original_light)
	}
	float frame = (frames > 1 && frame_ms > 0.0) ? float(int(bs_time_ms / frame_ms) % frames) : 0.0;   // whole numbers: mod() can give `frames` itself on AMD chips, a frame that is not there
	vec2 tile = vec2(fract(UV.x), fract(UV.y));
	vec2 uv = vec2(tile.x, (frame + tile.y) / float(frames));
	vec3 col;
	if (textured && bs_smooth == 1) {
		float cover;
		col = bs_smooth_colour(idx_tex, lut_tex, tile, frame, frames, 31, true, masked, cover);
		if (cover < 0.5) {
			discard;
		}
	} else if (textured) {
		float idx = floor(texture(idx_tex, uv).r * 255.0 + 0.5);
		if (masked && idx < 0.5) {
			discard;
		}
		col = texelFetch(lut_tex, ivec2(int(idx) / 2, 31), 0).rgb;
	} else {
		col = flat_colour.rgb;
	}
	col = item_tint(col);
	ALBEDO = to_linear(col);
	ROUGHNESS = shiny ? 0.45 : 1.0;
	SPECULAR = shiny ? 0.5 : 0.04;
	if (textured && bump_strength > 0.0) {
		vec2 ts = vec2(textureSize(idx_tex, 0));
		vec2 px = vec2(1.0 / ts.x, float(frames) / ts.y);   // one texel of one frame, in tile units
		float dx = lum_at(tile + vec2(px.x, 0.0), frame) - lum_at(tile - vec2(px.x, 0.0), frame);
		float dy = lum_at(tile + vec2(0.0, px.y), frame) - lum_at(tile - vec2(0.0, px.y), frame);
		NORMAL_MAP = normalize(vec3(-dx * bump_strength, -dy * bump_strength, 1.0)) * 0.5 + 0.5;
	}
	EMISSION = ALBEDO * clamp(floor(UV2.x + 0.5) / 63.0, 0.0, 1.0) * own_light_scale;
	if (emissive && textured) {
		EMISSION += ALBEDO * texture(emission_mask, tile).r * emission_strength;
	}
}
