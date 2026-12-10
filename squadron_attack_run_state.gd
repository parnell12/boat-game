extends Node

class_name squadron_attack_run_state

@export var planes: Array = []         # plane Node references (actual plane script nodes)
@export var ground_targets: Array = []        # target Node2D references (ships)
@export var air_targets: Array = []

@export var rendezvous_distance := 3000.0
@export var spacing_time := 2.0        # seconds between staggered run starts
@export var approach_radius := 500.0   # when planes should switch from rendezvous -> approach

var current_rendezvous_point: Vector2
var ready_planes = []
var force_attack_time

func enter(coordinator: plane_squadron_coordinator) -> void:
	planes = coordinator.planes
	ground_targets = coordinator.ground_targets
	print(ground_targets)
	current_rendezvous_point= _compute_rendezvous()
	_request_planes_rendezvous()

func exit(coordinator: plane_squadron_coordinator):
	pass

	
func update(coordinator: plane_squadron_coordinator, delta):
	planes = coordinator.planes
	var rendezvous = _compute_rendezvous()
	if (rendezvous-current_rendezvous_point).length()>750 and ready_planes.size()==0:
		current_rendezvous_point = rendezvous
		_request_planes_rendezvous()
	
func _compute_rendezvous() -> Vector2:
	var rendezvous_point = Vector2.ZERO
	if ground_targets.size() ==0:
		return rendezvous_point
	var sum = Vector2.ZERO
	for t in ground_targets:
		sum += t.global_position
	var target_center = sum / ground_targets.size()
	var selfSum = Vector2.ZERO
	for p in planes:
		selfSum += p.global_position
	var planes_centre = selfSum/planes.size()
	if (planes_centre-target_center).length()>rendezvous_distance:
		rendezvous_point = target_center + (planes_centre-target_center).normalized()*rendezvous_distance
	else:
		rendezvous_point = planes_centre + (target_center-planes_centre)/5.0
	return rendezvous_point

func _request_planes_rendezvous() -> void:
	print(current_rendezvous_point)
	for p in planes:
		p.report_to_position(current_rendezvous_point)


func assign_targets_and_attack():
	for i in range(planes.size()):
		var p :plane= planes[i]
		var target = ground_targets[i % ground_targets.size()]
		p.change_mission('attack_ground')
		p.activeMission.target = target
		#the planes should fan out to attack from different angles
		#some planes will be torpedo bombers, some will be dive bombers (check plane.weapon is torpedo)
		#torpedo bombers need to lead their shots
		
func plane_reported_complete(coordinator: plane_squadron_coordinator, mission:String, p:plane):
	print(p)
	if p not in ready_planes:
		ready_planes.append(p)
	if ready_planes.size() != planes.size(): return
	for item in planes:
		if !ready_planes.has(item): return
	assign_targets_and_attack()
