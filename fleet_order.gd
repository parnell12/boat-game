# FleetOrder.gd
extends Resource
class_name FleetOrder

enum OrderType { HOLD, MOVE, ESCORT, PATROL, ROAM, REPAIR, ENGAGE, INTERCEPT, SHADOW,MERGE,NONE }

var type: int = OrderType.NONE
var target: Node2D
var attackTarget: RefCounted
var position: Vector2 = Vector2.ZERO
var extra_data: Dictionary = {}
