extends PanelContainer
## In the corner of the drawing while something long is worked on: how far it is, and an x that stops it.

signal stopped

## `keeps`: what happens to the result when it is stopped, for the tip.
func start(title: String, keeps: String) -> void:
	$Rows/Top/Title.text = title
	$Rows/Top/Stop.tooltip_text = "Stop (Esc). " + keeps
	$Rows/Top/Stop.disabled = false
	$Rows/Bar.value = 0
	show()

func step(title: String, done: int, all: int) -> void:
	if $Rows/Top/Stop.disabled: return
	$Rows/Top/Title.text = title
	$Rows/Bar.max_value = maxi(all, 1)
	$Rows/Bar.value = done

func stop() -> void:
	if not visible or $Rows/Top/Stop.disabled: return
	$Rows/Top/Stop.disabled = true
	$Rows/Top/Title.text = "Stopping"
	stopped.emit()
