extends StoryEvent
class_name InvasionEvent

@export var landing_zone: Vector2
@export var invading_ships: Array  # ship resources/scenes to spawn
@export var invasion_team: int
@export var required_defense_power: float = 10.0
var invasion_fleet
var FrontManager

func _on_fire(ctx: Node):
	# ctx is the StoryEventManager, giving access to FleetManager etc.
	invasion_fleet = ctx.FleetManager.createMilFleet(invading_ships, landing_zone)
	ctx.AI.friendly_fleets.append(invasion_fleet) if invasion_team == ctx.AI.team else null
	# Push it toward the landing zone
	OrderDispatcher.dispatch(invasion_fleet, OrderFactory.move(landing_zone))
	ctx.objective_started.emit(self)

# invasion_event.gd
var beachhead: beachhead_front

func _on_tick(ctx: Node, elapsed: float, delta: float) -> int:
	if not is_instance_valid(invasion_fleet):
		return 0
	if beachhead == null and invasion_fleet.position.distance_to(landing_zone) < 15.0:
		beachhead = FrontManager.create_beachhead(landing_zone, invasion_fleet.team, 60.0)
		beachhead.applicable_ports.append(invasion_fleet)   # landed force counts as an influence source
	if beachhead:
		if not is_instance_valid(beachhead):
			return 0   # eliminated
		if beachhead.progress >= 1.0:
			return 1   # established / linked up
	if elapsed > objective_time_limit:
		return 0
	return -1
	
