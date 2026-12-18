// Modern lighting (not original): a starfield ceiling (VIEW02) is a window onto a distant sky. The texture is sampled
// by the world view direction, not the surface's UVs, so the stars stay put as the player moves (parallax-free,
// infinitely far). Projection: onto a far plane above the eye, softened towards the horizon (uv = dir.xz / (|dir.y| +
// horizon_bend)), seamless and without a pole pinch; the faces using it all face down, so only upward directions are
// seen. Full bright (the texture's light row 31), unlit, no shadows, no fog; texel-exact (nearest) for the pixel-art
// look. Original mode keeps the flat textured ceiling (original_light.gdshader). Same uniforms as the other level
// shaders, so level_lighting.gd swaps it in place.
shader_type spatial;
render_mode unshaded, cull_back, fog_disabled, shadows_disabled;

uniform sampler2D idx_tex : filter_nearest;   // palette indexes
uniform sampler2D lut_tex : filter_nearest;   // 128 colours x 32 light rows (row 31 = full bright)
uniform int frames = 1;
uniform float frame_ms = 0.0;
uniform bool masked = false;
uniform bool textured = true;
uniform vec4 flat_colour = vec4(0.5, 0.5, 0.5, 1.0);
uniform float tiles_per_unit = 1.25;   // texture repeats per unit of the projected plane (~4 screen px per texel)
uniform float horizon_bend = 0.5;

// each tile gets one of the 8 rotations/mirrors (a fixed hash of its cell), so the repeat doesn't read as a grid;
// the image's edges are near-black sky, so the joins don't show
vec2 tile_uv(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = fract(p);
	float h = fract(sin(dot(cell, vec2(127.1, 311.7))) * 43758.5453);
	int k = int(h * 8.0);
	if ((k & 1) != 0) { f.x = 1.0 - f.x; }
	if ((k & 2) != 0) { f.y = 1.0 - f.y; }
	if ((k & 4) != 0) { f = f.yx; }
	return f;
}

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

void fragment() {
	vec3 dir = normalize(mat3(INV_VIEW_MATRIX) * -VIEW);   // world direction from the eye through this pixel
	vec2 p = dir.xz / (abs(dir.y) + horizon_bend) * tiles_per_unit;
	ivec2 size = textureSize(idx_tex, 0);
	ivec2 frame_size = ivec2(size.x, size.y / max(frames, 1));
	ivec2 texel = clamp(ivec2(tile_uv(p) * vec2(frame_size)), ivec2(0), frame_size - 1);   // texelFetch: no mip seam at the tile wrap
	float idx = floor(texelFetch(idx_tex, texel, 0).r * 255.0 + 0.5);
	vec3 col = textured ? texelFetch(lut_tex, ivec2(int(idx) / 2, 31), 0).rgb : flat_colour.rgb;
	ALBEDO = to_linear(col);
}
