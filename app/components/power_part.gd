@tool
extends PartNode
## Power symbol: drives its pin, and joins every symbol with the same net name.

@export var net := "GND"
@export var voltage := 0.0

func sources() -> Dictionary: return {"1": voltage}
func net_name() -> String: return net
func value_text() -> String: return net
