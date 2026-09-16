# port_raid_event.gd
extends StoryEvent
class_name PortRaidEvent

var target_port: Node2D
@export var min_power_required: float = 15.0
var raid_fleet: mil_fleet
var raid_landed := false

func _on_fire(ctx: Node):
	var ai = ctx.AI
	raid_fleet = ai.request_fleet_for_story(
		id,
		func(f): return f.estimate_power() >= min_power_required,
		func(f): return f.position.distance_to(target_port.global_position)
	)
	if raid_fleet == null:
		ctx.complete_objective(self, false)   # no fleet available — bail immediately
		return
	OrderDispatcher.dispatch(raid_fleet, OrderFactory.move(target_port.global_position))
	ctx.objective_started.emit(self)

func _on_tick(ctx: Node, elapsed: float, delta: float) -> int:
	if not is_instance_valid(raid_fleet):
		return 0   # fleet destroyed en route — raid fails
	if raid_fleet.position.distance_to(target_port.global_position) < 15.0 and not raid_landed:
		raid_landed = true
		#battle starts - 
		return 1
	if elapsed > objective_time_limit:
		return 0
	return -1
