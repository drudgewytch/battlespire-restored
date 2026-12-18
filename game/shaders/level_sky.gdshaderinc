// The level sky's colour by view direction, shared by the sky itself (original_sky.gdshader)
// and the modkit's special/sky faces (sky_face.gdshader), so a sky face is the same pixel the sky would draw there.
// level_sky.gd sets the same values on both materials.
//
// The original (GAME.EXE 0x6A1C0 / 0x71C00): a horizontal plane `height_m` above the eye, the 256x256 sky image tiled
// across it (texel u = x/2 - z/2, v = -x/2 - z/2 in game units, game z = -Godot z), drifting `scroll` texels in u
// and v; unlit, behind everything. It fades into the haze with the view depth as the walls do, so past the far
// distance, and below the horizon, the screen shows the haze colour: with the plane 600 units up and the far distance
// 1336 the clouds show only higher than 24 degrees.

uniform sampler2D sky_tex : source_color, filter_nearest, repeat_enable;
uniform float height_m = 6.0;
uniform float scroll = 0.0;
uniform float extent_m = 668.0;
uniform bool dome = false;        // the modern sky curves the image over a dome
uniform vec3 haze_colour : source_color = vec3(0.5);
uniform float fog_start = 824.0;  // units: the walls' fog, as it is now (level_sky.gd)
uniform float fog_far = 1336.0;

// `d`: the world direction from the eye (unit length); `eye`: the eye's world position (metres); `forward`: the way
// the camera looks (unit length), or 0 for no depth (the sky's cube map).
vec3 level_sky_colour(vec3 d, vec3 eye, vec3 forward) {
	if (dome) {
		// a dome: the direction over (elevation + 0.3) keeps the horizon from flattening into a ceiling
		vec2 p = d.xz / (max(d.y, 0.0) + 0.3);
		vec2 uv = vec2(p.x - p.y, -p.x - p.y) * 0.45 + vec2(scroll, scroll) / 256.0;
		return mix(haze_colour, texture(sky_tex, uv).rgb, smoothstep(0.0, 0.25, d.y));
	}
	if (d.y <= 0.0005) {
		return haze_colour;
	}
	float t = height_m / d.y;
	vec2 hit = eye.xz + d.xz * t;   // metres, Godot axes
	if (max(abs(hit.x), abs(hit.y)) > extent_m) {
		return haze_colour;
	}
	float gx = hit.x * 100.0;
	float gz = -hit.y * 100.0;
	vec2 uv = vec2(0.5 * gx - 0.5 * gz + scroll, -0.5 * gx - 0.5 * gz + scroll) / 256.0;
	vec3 c = texture(sky_tex, uv).rgb;
	if (dot(forward, forward) < 0.5) {
		return mix(haze_colour, c, smoothstep(0.0, 0.18, d.y));
	}
	float z = t * 100.0 * dot(d, forward);   // the view depth, as original_light.gdshader's
	float row = 31.0;
	if (z > fog_start) {
		row = clamp(floor((3968.0 - 3840.0 * (z - fog_start) / (fog_far - fog_start)) / 128.0), 0.0, 31.0);
	}
	// the haze tables mix the colours as they are stored, not as light
	return pow(mix(pow(haze_colour, vec3(1.0 / 2.2)), pow(c, vec3(1.0 / 2.2)), row / 31.0), vec3(2.2));
}
