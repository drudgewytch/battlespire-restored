// Modern lighting (not original): energy-type textures (the energy column, glows, sigil faces, lava) shine at their
// full-bright colour, unaffected by lighting, in the Environment's fog. opacity < 1 for the textures the original
// draws translucent (BHDR blend table != 0, e.g. ENERGY); a see-through surface casts no shadow. Same uniforms as
// original_light.gdshader.
shader_type spatial;
render_mode unshaded, cull_back, blend_mix, depth_draw_opaque, shadows_disabled;

global uniform float bs_time_ms;
global uniform float bs_far;          // the far distance (game units)
global uniform int bs_original_fog;   // 1: the original fog, which draws nothing beyond the far distance

uniform sampler2D idx_tex : filter_nearest;
uniform sampler2D lut_tex : filter_nearest;
uniform int frames = 1;
uniform float frame_ms = 0.0;
uniform bool masked = false;
uniform bool textured = true;
uniform vec4 flat_colour = vec4(0.5, 0.5, 0.5, 1.0);
uniform float opacity = 1.0;
// Drawn brighter than white so the Environment's glow (bloom) picks these surfaces out
uniform float glow_boost = 1.6;

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

void fragment() {
	if (-VERTEX.z * 100.0 > bs_far && bs_original_fog == 1) {
		discard;   // code: with the original fog nothing is drawn beyond the far distance (as original_light)
	}
	float frame = (frames > 1 && frame_ms > 0.0) ? float(int(bs_time_ms / frame_ms) % frames) : 0.0;   // whole numbers: mod() can give `frames` itself on AMD chips, a frame that is not there
	vec2 uv = vec2(fract(UV.x), (frame + fract(UV.y)) / float(frames));
	vec3 col = flat_colour.rgb;
	if (textured) {
		float idx = floor(texture(idx_tex, uv).r * 255.0 + 0.5);
		if (masked && idx < 0.5) {
			discard;
		}
		col = texelFetch(lut_tex, ivec2(int(idx) / 2, 31), 0).rgb;
	}
	ALBEDO = to_linear(col) * glow_boost;
	ALPHA = opacity;
}
