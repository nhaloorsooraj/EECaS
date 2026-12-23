class_name LineCalculations
## The pages for transmission lines. KiCad's code does the work, see thirdparty/kicad/calculator.

const BOARD := [["er", "Permittivity of the board", "", "4.5"], ["tand", "Loss factor of the board", "", "0.02"], ["rho", "Resistivity of the metal, in Ohm m", "", "1.72e-8"], ["f", "Frequency", "GHz", "1"], ["length", "Length", "mm", "50"]]
const H := ["h", "Height of the board", "mm", "0.2"]
const T := ["t", "Copper thickness", "um", "35"]
const W := ["w", "Width", "mm", "0.3"]
const S := ["s", "Gap", "mm", "0.2"]
const Z := ["z", "Impedance", "Ohm", "50"]
const MASK := ["mask", "Solder mask on it, thickness", "um", "0"]
const PAIR := ["zd", "Differential impedance", "Ohm", "90"]
## Our key -> KiCad's
const KEYS := { "er": "EPSILONR", "tand": "TAND", "f": "FREQUENCY", "length": "PHYS_LEN", "h": "H", "t": "T", "w": "PHYS_WIDTH", "s": "PHYS_S", "z": "Z0", "din": "PHYS_DIAM_IN", "dout": "PHYS_DIAM_OUT", "a": "STRIPLINE_A", "twist": "TWISTEDPAIR_TWIST", "env": "TWISTEDPAIR_EPSILONR_ENV", "rough": "ROUGH", "cover": "H_T" }
const NAMES := { "EPSILON_EFF": "Effective permittivity", "EPSILON_EFF_EVEN": "Effective permittivity, even", "EPSILON_EFF_ODD": "Effective permittivity, odd", "Z0_E": "Even impedance", "Z0_O": "Odd impedance", "Z_COMM": "Common impedance", "COUPLING_K": "Coupling" }
const DELAYS := { "UNIT_PROP_DELAY": "Delay", "UNIT_PROP_DELAY_EVEN": "Delay, even", "UNIT_PROP_DELAY_ODD": "Delay, odd" }
const LOSSES := { "LOSS_CONDUCTOR": "Loss in the metal", "ATTEN_COND": "Loss in the metal", "ATTEN_COND_EVEN": "Loss in the metal, even", "ATTEN_COND_ODD": "Loss in the metal, odd", "LOSS_DIELECTRIC": "Loss in the insulator", "ATTEN_DILECTRIC": "Loss in the insulator", "ATTEN_DILECTRIC_EVEN": "Loss in the insulator, even", "ATTEN_DILECTRIC_ODD": "Loss in the insulator, odd" }

static func pages() -> Dictionary:
	var width := [["Impedance", "z"], ["Width", "w"]]
	var pair := [["Impedance", "zd"], ["Width", "w"], ["Gap", "s"]]
	var cable := [["Impedance", "z"], ["Inner diameter", "din"], ["Outer diameter", "dout"]]
	var out := {}
	for p in [["Track over a plane", "microstrip", "A track on the outside, with a ground plane under it (microstrip).", [Z, W, H, T, MASK, ["rough", "Roughness of the copper", "um", "0"], ["cover", "Height of a metal cover, if there is one", "mm", ""]], width],
		["Track between planes", "stripline", "A track inside the board, between two ground planes (stripline).", [Z, W, ["h", "Distance between the planes", "mm", "0.4"], ["a", "From the track to the nearer plane", "mm", "0.18"], T], width],
		["Pair over a plane", "coupled_microstrip", "Two tracks for a differential signal such as USB, over a ground plane.", [PAIR, W, S, H, T, MASK], pair],
		["Pair between planes", "coupled_stripline", "Two tracks for a differential signal, between two ground planes.", [PAIR, W, S, ["h", "Distance between the planes", "mm", "0.4"], ["a", "From the tracks to the nearer plane", "mm", "0.18"], T], pair],
		["Track beside ground", "coplanar", "A track with ground on both sides (coplanar waveguide).", [Z, W, S, H, T, ["ground", "Under it", "", "1", ["Nothing", "Ground plane"]], MASK], width + [["Gap", "s"]]],
		["Coaxial cable", "coax", "", [Z, ["din", "Inner diameter", "mm", "0.9"], ["dout", "Outer diameter", "mm", "2.95"]], cable],
		["Twisted pair", "twistedpair", "", [Z, ["din", "Diameter of the wire", "mm", "0.5"], ["dout", "With its insulation", "mm", "1"], ["twist", "Turns for each m", "", "50"], ["env", "Permittivity around it", "", "1"]], cable],
		["Waveguide", "rectwaveguide", "A rectangular metal tube.", [Z, ["w", "Width", "mm", "22.86"], ["s", "Height", "mm", "10.16"]], width.slice(0, 1)]]:
		var fields: Array = p[3] + BOARD.map(func(f): return f if p[1] in ["microstrip", "stripline", "coupled_microstrip", "coupled_stripline", "coplanar"] or f[0] not in ["er", "tand"] else [f[0], f[1].replace("of the board", "inside"), f[2], { "coax": "2.25", "twistedpair": "2.3" }.get(p[1], "1") if f[0] == "er" else "0.0004"])
		if p[1] == "rectwaveguide": fields = fields.map(func(f): return ["f", "Frequency", "GHz", "10"] if f[0] == "f" else f)
		out[p[0]] = { "group": "Lines", "about": p[2], "solve": p[4], "fields": fields, "run": _run.bind(p[1]) }
	return out

static func _run(v: Dictionary, kind: String) -> Dictionary:
	if v.rho <= 0 or v.f <= 0: return { "problem": "Resistivity and frequency must be above 0" }
	var given := { "MURC": 1, "SIGMA": 1 / v.rho }
	for key in KEYS: if v.has(key) and is_finite(v[key]): given[KEYS[key]] = v[key]
	match kind:
		"microstrip", "coupled_microstrip":
			if not given.has("H_T"): given.H_T = 1e20
			given.merge({ "ROUGH": 0, "MUR": 1 } if kind == "microstrip" else { "ROUGH": 0 })
		"coupled_stripline", "coax", "rectwaveguide": given.MUR = 1
		"coplanar": given.merge({ "CPW_BACKMETAL": v.ground, "SOLDERMASK_FILLS_GAPS": 1 })
	if v.get("mask", 0.0) > 0: given.merge({ "SOLDERMASK_PRESENT": 1, "SOLDERMASK_THICKNESS": v.mask, "SOLDERMASK_EPSILONR": 3.5, "SOLDERMASK_TAND": 0.025 })
	if v.has("zd"): given.merge({ "Z0_O": v.zd / 2, "Z0_E": v.zd / 2 * 1.2 })
	var arguments := given.keys().map(func(k): return "%s=%s" % [k, String.num_scientific(given[k])])
	if v.solve not in ["z", "zd"]: arguments.append("solve=" + KEYS[v.solve])
	var r := Calculations.ask(["line", kind] + arguments)
	if r.has("problem"): return { "problem": "No size gives this impedance" if v.solve not in ["z", "zd"] else r.problem }
	var result: float = r.get({ "z": "Z0", "zd": "Z_DIFF" }.get(v.solve, KEYS.get(v.solve, "")), NAN)
	if v.solve == "zd" and not result > 0: result = 2 * r.Z0_O
	if not is_finite(result) or result <= 0: return { "problem": "No such line: check the sizes" }
	var rows := []
	for key in NAMES: if r.get(key, 0.0) > 0: rows.append([NAMES[key], Quantity.digits(r[key], 4) + (" Ohm" if key.begins_with("Z") else "")])
	for key in DELAYS: if r.get(key, 0.0) > 0: rows.append([DELAYS[key], "%s ps/cm, %s in all" % [Quantity.digits(r[key], 4), Quantity.text(r[key] * 1e-10 * v.length, "s")]])
	for key in LOSSES: if r.has(key): rows.append([LOSSES[key], "%s dB" % Quantity.digits(r[key], 3)])
	if r.has("SKIN_DEPTH"): rows.append(["Skin depth", Quantity.text(r.SKIN_DEPTH, "m")])
	if r.has("ANG_L"): rows.append(["Electrical length", "%.1f°" % rad_to_deg(r.ANG_L)])
	if r.get("CUTOFF_FREQUENCY", 0.0) > 0: rows.append(["Other modes from" if kind == "coax" else "Works from", Quantity.text(r.CUTOFF_FREQUENCY * (1 if r.CUTOFF_FREQUENCY > 1e6 else 1e9), "Hz")])
	return { "rows": rows, "set": { v.solve: result } }
