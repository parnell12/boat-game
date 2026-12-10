# cond_all.gd  (AND). Make cond_any.gd (OR) and cond_not.gd the same way.
extends Condition
class_name CondAll
@export var children: Array[Condition] = []

func depends_on() -> Array[String]:
	var keys: Array[String] = []
	for c in children:
		keys.append_array(c.depends_on())
	return keys

func is_met() -> bool:
	for c in children:
		if not c.is_met():
			return false
	return true
