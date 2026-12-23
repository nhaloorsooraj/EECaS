@tool
extends PartNode

## Such as 220, 4.7k, 4k7 or 1M.
@export var ohms := "220"

func resistors() -> Array: return [["1", "2", Sheet.ohms(ohms)]]
func value_text() -> String: return ohms + " Ω"
