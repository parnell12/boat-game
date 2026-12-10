# spawn_ship_event.gd
extends StoryEvent
class_name SpawnShipEvent

@export var ship: ShipCharacteristics
@export var spawn_at_team_port: bool = true
@export var fallback_position: Vector2 = Vector2.ZERO

func _on_fire(ctx: Node) -> void:
	if ship == null:
		push_warning("SpawnShipEvent '%s': no ship resource set" % id)
		return
	var new_ship = ctx.ShipSpawner.spawn(ship)
	print("Spawned")
	var pos := _get_spawn_position(ctx, new_ship.team)
	ctx.FleetManager.createMilFleet([new_ship], pos)

func _get_spawn_position(ctx: Node, team: int) -> Vector2:
	if spawn_at_team_port:
		for port in ctx.get_tree().get_nodes_in_group("dockyards"):
			if port.team == team:
				return port.global_position
	return fallback_position
