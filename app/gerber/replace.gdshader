shader_type canvas_item;
// What is clear takes away what is below it in the same layer, so the new color replaces the old one, also where it is nothing.
render_mode blend_disabled, unshaded;

// Not the modulate of the node: Godot does not draw what is transparent.
uniform vec4 ink = vec4(1.0);

void fragment() { COLOR = ink; }
