# cond_fact_equals.gd
extends Condition
class_name CondFactEquals

@export var key: String
@export var value: String   # expected value, written as text: "success", "0", "true"

func depends_on() -> Array[String]:
	return [key]

func is_met() -> bool:
	var current = WorldState.get_fact(key)
	if current == null:
		return false
	return str(current) == value
