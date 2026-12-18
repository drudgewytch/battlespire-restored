shader_type canvas_item;
// A Sigil of Entry glows in its inventory slot (item_model_view.gd). Drawn on the slot's own picture, pixel-art style
// (the maintainer found a blurred glow out of place next to the game's sharp art):
// - the model's pixels brighten toward white and back with `pulse`
// - a halo follows its outline: its strength falls off smoothly with the distance to the nearest model pixel, out to
//   `reach_game_px` game pixels (`game_px` = picture pixels per game pixel), measured in picture pixels so its edge is
//   smooth (whole game pixels looked blocky), and narrow so it hugs the shape (a wide blur read as a smear).

uniform vec4 glow_colour : source_color = vec4(0.75, 0.88, 1.0, 1.0);
uniform vec4 halo_colour : source_color = vec4(0.55, 0.78, 1.0, 1.0);
uniform float pulse = 0.5;          // 0..1, set every frame
uniform float shimmer_min = 0.0;
uniform float shimmer_max = 0.70;
uniform float game_px = 1.0;
uniform float halo_min = 0.55;      // the halo's strength at the pulse's low and high
uniform float halo_max = 1.0;
uniform float reach_game_px = 5.0;
uniform float halo_peak = 0.9;      // its strength at the model's edge

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	vec3 model = min(c.rgb + glow_colour.rgb * mix(shimmer_min, shimmer_max, pulse), vec3(1.0));
	// the halo: the nearest model pixel within the reach, in picture pixels
	float reach = reach_game_px * game_px;
	int r = int(ceil(reach));
	float near = 1e6;
	if (c.a < 0.99) {
		for (int x = -r; x <= r; x++) {
			for (int y = -r; y <= r; y++) {
				float d = length(vec2(float(x), float(y)));
				if (d <= reach && d < near && texture(TEXTURE, UV + vec2(float(x), float(y)) * TEXTURE_PIXEL_SIZE).a > 0.5) {
					near = d;
				}
			}
		}
	}
	float h = near <= reach ? halo_peak * pow(1.0 - near / reach, 1.3) : 0.0;
	h *= mix(halo_min, halo_max, pulse);
	float out_a = c.a + h * (1.0 - c.a);
	vec3 rgb = out_a > 0.0 ? (model * c.a + halo_colour.rgb * h * (1.0 - c.a)) / out_a : vec3(0.0);
	COLOR = vec4(rgb, out_a);
}
