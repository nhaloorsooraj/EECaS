shader_type canvas_item;
// Picture of a display: dark pixels of the texture show `back`, bright ones `front`.

uniform vec4 back : source_color = vec4(0.02, 0.03, 0.05, 1.0);
uniform vec4 front : source_color = vec4(0.75, 0.92, 1.0, 1.0);

void fragment() {
	// A margin around the picture, half of it on each side.
	vec2 margin = 6.0 * TEXTURE_PIXEL_SIZE;
	vec2 at = (UV - 0.5) * (1.0 + margin) + 0.5;
	float lit = at == clamp(at, vec2(0.0), vec2(1.0)) ? texture(TEXTURE, at).r : 0.0;
	COLOR = mix(back, front, lit);
}
