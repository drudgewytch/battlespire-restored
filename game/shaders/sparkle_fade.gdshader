shader_type canvas_item;
// The "sparkle fade" (GAME.EXE 0x36367, GAMEDATA\FADE.DAT): the old screen stays where a pixel's step number is above
// the current step, the new one shows through elsewhere. The mask is 640 x 480 (one step number 1-8 per pixel, stored
// as step / 8 in the red channel); `rect` is where the 640 x 480 layout sits in the window (screen pixels). (a wide
// window kept the level on its sides until the last step): the mask (a left-to-right sweep) is stretched over the
// whole window, so one sweep crosses it edge to edge; at 4:3 that is the layout exactly, as in the original.
uniform sampler2D old_screen : filter_nearest;
uniform sampler2D mask : filter_nearest;
uniform float step = 0.0;
uniform vec4 rect = vec4(0.0, 0.0, 640.0, 480.0);
uniform vec2 window = vec2(640.0, 480.0);

void fragment() {
	float s = floor(texture(mask, clamp(UV, vec2(0.0), vec2(0.9999))).r * 8.0 + 0.5);
	if (s <= step) {
		discard;
	}
	COLOR = vec4(texture(old_screen, UV).rgb, 1.0);   // opaque: the GPU copy keeps the frame's alpha (0 where the sky is)
}
