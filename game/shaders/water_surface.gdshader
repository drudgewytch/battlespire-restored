// The water surface (water_view.gd, water.gd's surface functions). The code enables a renderer plane at the water
// height (0x71370, re-set every frame 0x3D473) and a span hook (0x6B400): for every span of every polygon drawn, the
// part where the plane lies nearer than the polygon gets the water drawer (0xC0880) over the pixels already there,
// then the haze pass again at the plane's depth (0x6B4DA). So the surface shows from above and below, over whatever
// lies beyond it. The drawer: texel t of WATER2.BSI (8 frames of 142 ms by the game clock, 0x8A090) at u = (dx + dz) /
// 4, v = (dz - dx) / 4 (code axes, 8.8 fixed point, wrapped at 128); each 5-bit channel c of the pixel behind is
// replaced by WATER.001's entry t x 16 + c of that channel's block (water_001.png's 32 x 32 view). The texels are
// 2..24, so texel 22 keeps the blue and texel 24 reads an empty row: black specks. Original look: the texture is
// anchored at the camera (the anchor term's multiplier, the float at 0xF4B40, is about 1e-36), and one lookup serves
// two pixels (the left one is read, both written). Modern look: anchored in the world, every pixel.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_always, shadows_disabled;

uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
uniform sampler2D frames : filter_nearest;        // WATER2's raw texel values, the frames stacked (128 x 1024)
uniform sampler2D blend_table : filter_nearest;   // WATER.001: x = entry % 32, y = entry / 32, R / G / B blocks
uniform float time_ms = 0.0;
uniform float frame_ms = 142.0;
uniform float frame_count = 8.0;
uniform bool original_look = false;   // Settings.original_water_look()
uniform bool haze_pass = false;       // the original lighting's haze tables (modern lighting: Godot's fog)
uniform vec4 tint = vec4(0.0);        // a modkit map's water_color (a blood pit); alpha 0 = the game's own colours
uniform float tint_opacity = 0.6;     // coloured map water: how solid it is over what lies beneath (0 = the original's)

global uniform float bs_fog_start;
global uniform float bs_far;
global uniform int bs_original_fog;
global uniform float bs_ground_low;
global uniform float bs_ground_band;
global uniform sampler2D bs_haze : filter_nearest;

varying vec3 world;

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

vec3 to_srgb(vec3 c) {
	return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// The plane point seen through screen pixel `px` (the original reads each pair's left pixel).
vec3 plane_point(vec2 px, vec2 vp, mat4 inv_proj, mat4 inv_view, float plane_y) {
	vec4 v = inv_proj * vec4((px / vp) * 2.0 - 1.0, 0.5, 1.0);
	vec3 dir = (inv_view * vec4(v.xyz / v.w, 0.0)).xyz;
	vec3 cam = inv_view[3].xyz;
	return cam + dir * ((plane_y - cam.y) / dir.y);
}

// water.gd surface_texel: Godot x = the code's x / 100, Godot z = -z / 100.
ivec2 texel_at(vec3 p, vec3 anchor) {
	float dx = (p.x - anchor.x) * 100.0;
	float dz = -(p.z - anchor.z) * 100.0;
	int u = int(floor(round(64.0 * (dx + dz)) / 256.0));
	int v = int(floor(round(64.0 * (dz - dx)) / 256.0));
	return ivec2(u & 127, v & 127);
}

// water.gd blend_entry: one channel's 5-bit output.
float entry(int t, int c, int ch) {
	int i = t * 16 + c;
	if (i >= 1024) {
		return 0.0;
	}
	vec3 e = texelFetch(blend_table, ivec2(i % 32, i / 32), 0).rgb;
	return floor((ch == 0 ? e.r : (ch == 1 ? e.g : e.b)) * 31.0 + 0.5);
}

// The haze row at view depth z (units), as original_light.gdshader's (the original fog's steps and cut-off, or the
// modern eased haze and ground fog).
float haze_row(float z, float wy) {
	float row = 31.0;
	if (z > bs_fog_start) {
		if (bs_original_fog == 1) {
			row = clamp(floor((3968.0 - 3840.0 * (z - bs_fog_start) / (bs_far - bs_fog_start)) / 128.0), 1.0, 31.0);
		} else {
			float t = clamp((z - bs_fog_start) / (bs_far - bs_fog_start), 0.0, 1.0);
			row = 31.0 * (1.0 - t * t);
		}
	}
	if (bs_original_fog == 0 && bs_ground_band > 0.0) {
		float low = 1.0 - smoothstep(bs_ground_low, bs_ground_low + bs_ground_band, wy);
		float away = smoothstep(bs_far * 0.15, bs_far * 0.6, z);
		row = min(row, 31.0 * (1.0 - low * away));
	}
	return row;
}

void fragment() {
	vec2 px = FRAGCOORD.xy;
	vec3 p = world;
	if (original_look) {
		float gp = VIEWPORT_SIZE.y / 480.0;   // screen pixels per game pixel (640 x 480, square pixels)
		px.x = floor(FRAGCOORD.x / (2.0 * gp)) * 2.0 * gp + 0.5;
		p = plane_point(px, VIEWPORT_SIZE, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX, world.y);
	}
	ivec2 uv = texel_at(p, original_look ? CAMERA_POSITION_WORLD : vec3(0.0));
	int f = int(time_ms / frame_ms) % max(int(frame_count), 1);   // whole numbers: mod() can give frame_count itself on AMD chips
	int t = int(floor(texelFetch(frames, ivec2(uv.x, uv.y + 128 * f), 0).r * 255.0 + 0.5));
	vec3 behind = floor(clamp(to_srgb(textureLod(screen_tex, px / VIEWPORT_SIZE, 0.0).rgb), 0.0, 1.0) * 31.0 + 0.5);
	vec3 o = vec3(entry(t, int(behind.r), 0), entry(t, int(behind.g), 1), entry(t, int(behind.b), 2));
	if (tint.a > 0.0) {
		// the same water, its blue made the map's colour: the grey part stays, the blue beyond it is carried by the
		// colour (normalised to its brightest channel), so it is exactly as bright as the original water
		float m = min(o.r, o.g);
		float e = max(o.b - m, 0.0);
		vec3 k = tint.rgb / max(max(tint.r, tint.g), max(tint.b, 0.001));
		o = clamp(floor(vec3(m) + e * k + 0.5), 0.0, 31.0);
		// and less see-through: mixed toward the solid colour, which still ripples with the water's texel
		vec3 solid = tint.rgb * 31.0 * (0.55 + 0.45 * float(t) / 24.0);
		o = clamp(floor(mix(o, solid, tint_opacity) + 0.5), 0.0, 31.0);
	}
	if (haze_pass) {
		float z = -VERTEX.z * 100.0;   // view depth, units
		if (bs_original_fog == 1 && z > bs_far) {
			discard;   // code: no polygon is drawn beyond the far distance, so no span carries the water there
		}
		float row = haze_row(z, world.y * 100.0);
		int r0 = int(floor(row));
		int r1 = min(r0 + 1, 31);
		ivec3 c5 = ivec3(o);
		vec3 h0 = vec3(texelFetch(bs_haze, ivec2(c5.r, r0), 0).r, texelFetch(bs_haze, ivec2(c5.g, r0), 0).g,
			texelFetch(bs_haze, ivec2(c5.b, r0), 0).b);
		vec3 h1 = vec3(texelFetch(bs_haze, ivec2(c5.r, r1), 0).r, texelFetch(bs_haze, ivec2(c5.g, r1), 0).g,
			texelFetch(bs_haze, ivec2(c5.b, r1), 0).b);
		ALBEDO = to_linear(mix(h0, h1, fract(row)));
	} else {
		ALBEDO = to_linear(o / 31.0);
	}
	ALPHA = 1.0;
}
