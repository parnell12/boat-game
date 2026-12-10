# front_manager.gd (autoload)
extends Node

var active_fronts: Array[front_base] = []
const LINKUP_RADIUS := 20.0   # how close a beachhead must get to a frontline's territory to merge

func register(front: front_base) -> void:
	active_fronts.append(front)
	add_child(front)

func create_beachhead(landing_pos: Vector2, invading_team: int, max_radius := 60.0) -> beachhead_front:
	var b = beachhead_front.new()
	register(b)
	b.setup(landing_pos, invading_team, max_radius)
	return b

func _process(_delta):
	_check_beachhead_resolution()

func _check_beachhead_resolution() -> void:
	for front in active_fronts.duplicate():
		if not front is beachhead_front:
			continue
		if front.progress <= 0.001:
			_eliminate(front)
			continue
		if front.progress >= 1.0:
			var linked = _find_linkup_target(front)
			if linked:
				_merge(front, linked)

func _find_linkup_target(beachhead: beachhead_front) -> front_base:
	for front in active_fronts:
		if front == beachhead or not front is frontline:
			continue
		# crude check: any point of the beachhead polygon within
		# LINKUP_RADIUS of the linear front's same-team polygon
		var territory = front.get_control_polygon(beachhead.invading_team)
		for pt in beachhead.polygon.polygon:
			for tp in territory:
				if pt.distance_to(tp) < LINKUP_RADIUS:
					return front
	return null

func _eliminate(front: front_base) -> void:
	front.eliminated.emit(front)
	active_fronts.erase(front)
	front.queue_free()

func _merge(beachhead: beachhead_front, into: front_base) -> void:
	# minimal version: hand the beachhead's captured ports over to the
	# linear front's applicable_ports and remove the pocket node.
	# a full version could nudge `into`'s nearest guidance path outward.
	for port in beachhead.applicable_ports:
		if not into.applicable_ports.has(port):
			into.applicable_ports.append(port)
	beachhead.linked_up.emit(beachhead, into)
	active_fronts.erase(beachhead)
	beachhead.queue_free()
