// palette-correct bilinear filtering. The level textures hold palette indexes lit through a light table, so the
// hardware can't filter them (it would blend indexes, not colours): the four texels round the sample point are each
// lit through the table, then blended. Off (bs_smooth 0) = the original's nearest texel, exactly as before.
global uniform int bs_smooth;

// The colour at fuv (0-1 within one frame) of frame `frame` of `nframes` stacked frames, lit by row `shade`;
// wrap = tile repeat (walls), else clamp (sprites). cover = the share of the four texels that aren't index 0 when
// masked (index 0 is transparent), else 1.
vec3 bs_smooth_colour(sampler2D idx, sampler2D lut, vec2 fuv, float frame, int nframes, int shade, bool wrap, bool masked_, out float cover) {
	ivec2 ts = textureSize(idx, 0);
	int fh = max(ts.y / max(nframes, 1), 1);
	vec2 p = fuv * vec2(float(ts.x), float(fh)) - 0.5;
	vec2 b = floor(p);
	vec2 f = p - b;
	vec3 acc = vec3(0.0);
	float wsum = 0.0;
	for (int k = 0; k < 4; k++) {
		ivec2 o = ivec2(k % 2, k / 2);
		ivec2 t = ivec2(b) + o;
		if (wrap) {
			t.x = ((t.x % ts.x) + ts.x) % ts.x;
			t.y = ((t.y % fh) + fh) % fh;
		} else {
			t = clamp(t, ivec2(0), ivec2(ts.x - 1, fh - 1));
		}
		t.y += int(frame) * fh;
		float w = (o.x == 1 ? f.x : 1.0 - f.x) * (o.y == 1 ? f.y : 1.0 - f.y);
		int id = int(floor(texelFetch(idx, t, 0).r * 255.0 + 0.5));
		if (masked_ && id == 0) {
			continue;
		}
		acc += w * texelFetch(lut, ivec2(id / 2, shade), 0).rgb;
		wsum += w;
	}
	cover = masked_ ? wsum : 1.0;
	return wsum > 0.0 ? acc / wsum : vec3(0.0);
}

int bs_flat_texel(sampler2D idx, vec2 fuv, float frame, int nframes) {
	ivec2 ts = textureSize(idx, 0);
	int fh = max(ts.y / max(nframes, 1), 1);
	ivec2 t = clamp(ivec2(floor(fuv * vec2(float(ts.x), float(fh)))), ivec2(0), ivec2(ts.x - 1, fh - 1));
	t.y += int(frame) * fh;
	return int(floor(texelFetch(idx, t, 0).r * 255.0 + 0.5));
}
