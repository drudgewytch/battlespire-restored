// The modkit's special/sky faces while the volumetric fog is on (sky_face.gdshaderinc): Godot fogs each pixel as at
// the background's distance, as it fogs the background itself.
shader_type spatial;
render_mode unshaded, shadows_disabled, cull_back, skip_vertex_transform;

#define SKY_FACE_FAR
#include "res://shaders/sky_face.gdshaderinc"
