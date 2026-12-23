class_name MeasureTable
extends Tree
## What the rulers of a PlotView say about its curves, or their size and frequency while there are no rulers.

func show_curves(view: PlotView) -> void:
	clear()
	var root := create_item()
	var on := not is_nan(view.rulers[0])
	var heads := ["Signal", "A", "B", "B - A"] if on else ["Signal", "Lowest", "Highest", "Mean", "RMS", "Frequency", "THD"]
	columns = heads.size()
	for i in heads.size(): set_column_title(i, heads[i])
	if on:
		var row := create_item(root)
		var by: float = view.rulers[1] - view.rulers[0]
		for i in 4: row.set_text(i, ["x", PlotView.label(view.rulers[0], view.x_unit), PlotView.label(view.rulers[1], view.x_unit), PlotView.label(by, view.x_unit) + ("  (%s)" % Quantity.text(1 / absf(by), "Hz") if view.x_unit == "s" and by else "")][i])
	for c in view.curves:
		var row := create_item(root)
		row.set_text(0, c.name)
		row.set_custom_color(0, c.color.darkened(0.15))
		var cells: Array
		if on:
			var a := PlotView.value_at(c, view.rulers[0])
			var b := PlotView.value_at(c, view.rulers[1])
			cells = [a, b, b - a].map(func(v): return PlotView.label(v, c.unit) if is_finite(v) else "-")
		else:
			var m := measures(c)
			var wide: float = maxf(absf(m.high), absf(m.low)) * 100      # rounding errors are no values
			cells = [m.low, m.high].map(func(v): return PlotView.label(v, c.unit, wide)) + ([PlotView.label(m.mean, c.unit, wide), PlotView.label(m.rms, c.unit, wide), Quantity.text(m.frequency, "Hz") if m.frequency else "-", String.num(100 * thd(c, m.frequency), 3) + " %" if m.frequency else "-"] if view.x_unit == "s" else ["", "", "", ""])
		for i in cells.size(): row.set_text(i + 1, cells[i])

## The harmonics up to the ninth against the tone itself, over the last whole periods.
static func thd(c: Dictionary, frequency: float) -> float:
	const POINTS := 1024
	const PERIODS := 4
	var whole: float = c.x[-1] - c.x[0]
	var periods := clampi(int(whole * frequency + 0.01), 1, PERIODS)
	var wide := periods / frequency
	var re := PackedFloat64Array()
	var im := PackedFloat64Array()
	re.resize(10)
	im.resize(10)
	for i in POINTS:
		var y := PlotView.value_at(c, maxf(c.x[0], c.x[-1] - wide + wide * i / POINTS))
		for h in range(1, 10):
			re[h] += y * cos(TAU * h * periods * i / POINTS)
			im[h] += y * sin(TAU * h * periods * i / POINTS)
	var sum := 0.0
	for h in range(2, 10): sum += re[h] * re[h] + im[h] * im[h]
	var tone := re[1] * re[1] + im[1] * im[1]
	return sqrt(sum / tone) if tone > 0 else 0.0

## Of the whole curve. The mean and the RMS take the uneven steps into account.
static func measures(c: Dictionary) -> Dictionary:
	var n: int = c.y.size()
	if n == 0: return { "low": NAN, "high": NAN, "mean": NAN, "rms": NAN, "frequency": 0.0 }
	var low := INF
	var high := -INF
	for v in c.y:
		low = minf(low, v)
		high = maxf(high, v)
	var sum := 0.0
	var square := 0.0
	var middle := (low + high) / 2
	var band := (high - low) * 0.1
	var rises := []
	var is_low: bool = c.y[0] < middle
	for i in range(1, n):
		var a: float = c.y[i - 1]
		var b: float = c.y[i]
		var wide: float = c.x[i] - c.x[i - 1]
		sum += (a + b) / 2 * wide
		square += (a * a + a * b + b * b) / 3 * wide
		if is_low and b > middle + band:
			is_low = false
			var k := i
			while k > 1 and c.y[k - 1] > middle: k -= 1
			var up: float = c.y[k] - c.y[k - 1]
			rises.append(lerpf(c.x[k - 1], c.x[k], clampf((middle - c.y[k - 1]) / up, 0, 1)) if up else c.x[k])
		elif b < middle - band: is_low = true
	var whole: float = c.x[-1] - c.x[0]
	return { "low": low, "high": high, "mean": sum / whole if whole else c.y[0], "rms": sqrt(square / whole) if whole else absf(c.y[0]),
		"frequency": (rises.size() - 1) / (rises[-1] - rises[0]) if rises.size() > 1 and rises[-1] > rises[0] else 0.0 }
