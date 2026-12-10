extends Condition
class_name CondAny
@export var children: Array[Condition] = []

func depends_on() -> Array[String]:
	var keys: Array[String] = []
	for c in children:
		keys.append_array(c.depends_on())
	return keys

func is_met() -> bool:
	for c in children:
		if  c.is_met():
			return true
	return false
