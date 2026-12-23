shader_type canvas_item;
// Dot grid of the schematic sheet. Change the colours on Canvas/Grid in the Inspector.

uniform vec4 background : source_color = vec4(0.067, 0.082, 0.114, 1.0);
uniform vec4 dots : source_color = vec4(0.20, 0.24, 0.32, 1.0);
uniform vec4 major_dots : source_color = vec4(0.36, 0.42, 0.54, 1.0);
uniform float grid = 10.0;
uniform bool show_grid = true;
uniform vec2 origin;
uniform float zoom = 1.0;
uniform vec2 canvas_size = vec2(800.0, 600.0);

float dot_mask(vec2 px, float spacing, float radius) {
	vec2 d = (fract(px / spacing + 0.5) - 0.5) * spacing;
	return 1.0 - smoothstep(radius - 0.5, radius + 0.5, length(d));
}

void fragment() {
	vec2 px = UV * canvas_size - origin;
	float spacing = grid * zoom;
	while (spacing < 9.0) { spacing *= 2.0; }
	vec3 col = background.rgb;
	if (show_grid) {
		col = mix(col, dots.rgb, dot_mask(px, spacing, 0.8));
		col = mix(col, major_dots.rgb, dot_mask(px, spacing * 5.0, 1.2));
	}
	COLOR = vec4(col, 1.0);
}
