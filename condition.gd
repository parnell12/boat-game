# condition.gd
extends Resource
class_name Condition

# Keys this condition reads. The manager uses this to avoid re-checking
# events whose inputs haven't changed.
func depends_on() -> Array[String]:
	return []

func is_met() -> bool:
	return false	
