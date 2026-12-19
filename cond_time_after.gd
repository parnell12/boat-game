# cond_time_after.gd
extends Condition
class_name CondTimeAfter
@export var days: int
@export var seconds: int

func depends_on() -> Array[String]: return ["days_passed", "seconds_in_day"]
func is_met() -> bool: 
	return (WorldState.get_fact("seconds_in_day", 0.0) >= seconds 
	and WorldState.get_fact("days_passed", 0.0) >= days)
