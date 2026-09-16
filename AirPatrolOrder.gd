extends Resource
class_name PatrolOrder

enum Frequency {ONCE, CONSTANT, DAILY}

signal deleted

@export var zone_id: int
var zone
@export var zone_center: Vector2
@export var loiter_time: float = 10.0
@export var loiter_radius: float = 20.0
@export var frequency: Frequency = Frequency.ONCE
@export var max_range: float = 250.0  # px

var is_cancelled: bool = false:
	set (value):
		is_cancelled = value
		emit_changed()
