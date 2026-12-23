class_name PlotPane
extends VBoxContainer
## One plot of the simulation, with what belongs to it: its command, its results, and the signals that it shows.

signal chosen
signal closed

var kind := 0                 ## of the command, see SimulatorWindow.KINDS
var given := {}               ## kind -> name of the field -> text
var plots := []               ## of its last run: { title, plot, run }
var shown := {}               ## title of the plot kind ("time", "frequency") -> names of the signals that are shown
var spectrum := false
var phase := true
var scale_of := []            ## what the scales were made for
@onready var view: PlotView = $Plot

func _ready() -> void: $Plot.focus_entered.connect(chosen.emit)

## `alone`: then it needs no title.
func mark(title: String, active: bool, alone: bool) -> void:
	$Head.visible = not alone
	$Head/Title.text = title
	$Head/Title.theme_type_variation = &"TitleLabel" if active else &"MutedLabel"
