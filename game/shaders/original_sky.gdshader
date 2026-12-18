// The original's sky (GAME.EXE 0x6A1C0 / 0x71C00), drawn as the level's background. The
// colour for each view direction is level_sky.gdshaderinc's, which the modkit's sky faces (sky_face.gdshader) share.
shader_type sky;

#include "res://shaders/level_sky.gdshaderinc"

uniform vec3 look = vec3(0.0);   // the way the camera looks (level_sky.gd, every frame)

void sky() {
	COLOR = level_sky_colour(EYEDIR, POSITION, AT_CUBEMAP_PASS ? vec3(0.0) : look);
}
