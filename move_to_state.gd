extends Node

var move_target:Vector2
var planes
var move_complete_planes = []

func exit(coordinator: plane_squadron_coordinator):
	pass
	
func enter(coordinator: plane_squadron_coordinator):
	move_target = coordinator.move_target
	planes = coordinator.planes
	for p in planes:
		p.report_to_position(move_target)
		
	
func update(coordinator: plane_squadron_coordinator, delta):
	planes = coordinator.planes

func plane_reported_complete(coordinator: plane_squadron_coordinator, mission:String, p:plane):
	if p not in move_complete_planes:
		move_complete_planes.append(p)
	if move_complete_planes.size() != planes.size(): return
	for item in planes:
		if !move_complete_planes.has(item): return
	coordinator._change_state('cap')
