class_name PixelHeart
extends SubViewportContainer
## A heart of small cubes that turns.

# === CONTROL KNOBS ===
const TURN := 3.2                 ## s for once around
const PIXELS := [
	".oo...oo.",
	"oWWo.oRRo",
	"oWRRoRRRo",
	"oRRRRRRRo",
	"oRRRRRRRo",
	".oRRRRRo.",
	"..oRRRo..",
	"...oRo...",
	"....o....",
]
const COLORS := { "o": Color("8f1030"), "R": Color("ee2f52"), "W": Color("ffc2cd") }
const THICK := { "o": 1, "R": 3, "W": 3 }      ## cubes from front to back

func _ready() -> void:
	var cube := BoxMesh.new()
	cube.size = Vector3.ONE * 0.94      # a thin line stays between the cubes
	for y in PIXELS.size():
		for x in PIXELS[y].length():
			var kind: String = PIXELS[y][x]
			if kind == ".": continue
			var skin := StandardMaterial3D.new()
			skin.albedo_color = COLORS[kind]
			skin.roughness = 0.6
			for z in THICK[kind]:
				var part := MeshInstance3D.new()
				part.mesh = cube
				part.material_override = skin
				part.position = Vector3(x - PIXELS[y].length() / 2, PIXELS.size() / 2 - y, z - (THICK[kind] - 1) / 2.0)
				%Heart.add_child(part)

func _process(delta: float) -> void:
	if is_visible_in_tree(): %Heart.rotate_y(delta * TAU / TURN)
