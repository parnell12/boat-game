# cond_time_after.gd
extends Condition
class_name CondTimeAfter
@export var seconds: float

func depends_on() -> Array[String]: return ["clock"]
func is_met() -> bool: return WorldState.get_fact("clock", 0.0) >= seconds
