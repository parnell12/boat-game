# cond_fact_compare.gd  (e.g. progress_band >= 7)
extends Condition
class_name CondFactCompare
@export var key: String
@export_enum("<", "<=", ">", ">=") var op: String = ">="
@export var threshold: float

func depends_on() -> Array[String]: return [key]
func is_met() -> bool:
	var v = WorldState.get_fact(key)
	if v == null: return false
	match op:
		"<": return v < threshold
		"<=": return v <= threshold
		">": return v > threshold
		_: return v >= threshold
