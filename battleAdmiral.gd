extends Node2D
class_name battle_admiral

var detectedShips: Dictionary = {}
@onready var ShipInfoNode: PackedScene = load("res://ship_info_node.tscn")
@onready var fleetMoveCentre: PackedScene=  load("res://false_center.tscn")
@export var BattleManager: Node2D 
var enemyShips: = []
var friendlyShips: = []
var friendlyPlanes = []
@export var team:int 

@export var observation_scan_interval: float = 10 # seconds between scheduler passes
@export var max_observation_distance: float = 2000.0 # default fallback range

var visibilityModifiers = {
	"clear_day": { "visual": 1.0, "radar": 1.0 },
	"fog": { "visual": 0.3, "radar": 0.9 },
	"night": { "visual": 0.5, "radar": 1.0 }
}
const DETECTION_PRIORITY = {
	ObservationProfile.ObservationType.VISUAL: 4,
	ObservationProfile.ObservationType.LIGHT: 3,
	ObservationProfile.ObservationType.RADAR: 2,
	ObservationProfile.ObservationType.SONAR: 1
}

#for collision avoidance queries
var spatial_buckets := {}
var bucket_size := 200.0


func _process(_delta): 
	rebuild_buckets(friendlyShips)
	for ship in friendlyShips:
		ship.detections = detectedShips

func setup(ships: Array):
	for ship in ships:
		if ship.team == team:
			ship.connect("ship_entered_range", _on_new_ship_spotted)
			ship.connect("ship_left_range", _on_spotted_ship_left)
			ship.admiral = self

func on_plane_destroyed(p:plane):
	print("admiral called")
	friendlyPlanes.erase(p)


func _on_new_ship_spotted(ship, spottingShip:Ship, detectionType):
	if ship.team == team:
		return
	if !detectedShips.has(ship):
		detectedShips[ship] = ShipInfoNode.instantiate()
		detectedShips[ship].ship = ship
		add_child(detectedShips[ship])
	detectedShips[ship].add_detection_method([spottingShip, detectionType])
	


func _on_spotted_ship_left(ship, spottingShip:Ship, detectionType):
	if detectedShips.has(ship):
		detectedShips[ship].remove_detection_method([spottingShip, detectionType])
		detectedShips[ship].queue_free()
		
func assign_move_point(selected_ships: Array, target_point: Vector2) -> void:
	if selected_ships.is_empty():
		return
	# Step 1: centroid of current formation
	var centroid := compute_centroid(selected_ships)
	# Step 2: average forward direction (assuming ships have a 'forward' basis vector)
	var avg_forward := Vector2.ZERO
	for s in selected_ships:
		# Assuming each ship has a rotation property (radians)
		avg_forward += Vector2.RIGHT.rotated(s.rotation)
	if avg_forward == Vector2.ZERO:
		avg_forward = Vector2.RIGHT
	avg_forward = avg_forward.normalized()
	# Step 3: desired forward direction (from centroid to target)
	var desired_forward := (target_point - centroid).normalized()
	# Step 4: rotation angle needed
	var angle := avg_forward.angle_to(desired_forward)
	# Step 5: assign rotated offsets
	var moveSpeed = selected_ships.reduce(func(accum, number):return min(accum, number.maxSpeed),110)*0.75
	for s in selected_ships:
		var offset = s.global_position - centroid
		var rotated_offset = offset.rotated(angle)
		var ship_target = target_point + rotated_offset

		s.mode = s.Mode.MOVE_POINT
		s.command_target = ship_target
		s.targetSpeed = moveSpeed

func assign_move_path(selected_ships: Array, path_points: Array) -> void:
	if selected_ships.size() == 0:
		return
	var centroid := compute_centroid(selected_ships)
	# choose formation rotation from most central ship
	var moveSpeed = selected_ships.reduce(func(accum, number):return min(accum, number.maxSpeed),110)*0.75
	#if there are multiple ships,step 1 is to check if all are escorting or following another
	if selected_ships.size()>1:
		var leadShip = null
		var has_leader = true
		for s in selected_ships:
			if (s.mode == s.Mode.ESCORT) or (s.mode == s.Mode.FOLLOW):
				if leadShip == null:
					s.target = leadShip
				elif s.target !=leadShip:
					has_leader=false
					break
			else:
				has_leader = false
				break
		#if no natural leader, create one
		if !has_leader:
			leadShip = fleetMoveCentre.instantiate()
			add_child(leadShip)
			leadShip.top_level = true
			leadShip.position = centroid
			leadShip.rotation = (leadShip.global_position.direction_to(path_points[0])).angle() - PI/2
		leadShip.targetSpeed = moveSpeed
		leadShip.mode = leadShip.Mode.MOVE_PATH
		leadShip.command_path = path_points.duplicate()
				
		for s in selected_ships:
			if leadShip == s:
				continue
			else: 
				s.mode = s.Mode.MAINTAIN_FORMATION
				s.formation_center = leadShip
				s.formation_vector = (leadShip.global_position-s.global_position)
				s.formation_centre_start_rotation = leadShip.rotation
	#if one ship just send it along the path
	else:
		var s = selected_ships[0]
		s.targetSpeed = moveSpeed
		s.mode = s.Mode.MOVE_PATH
		s.command_path = path_points.duplicate()

func compute_centroid(selected_ships: Array) -> Vector2:
	if selected_ships.size() == 0:
		return Vector2.ZERO
	var c := Vector2.ZERO
	for s in selected_ships:
		c += s.global_position
	return c / selected_ships.size()
	
func rotated_offset_for(ship, current_heading_angle) -> Vector2:
	var delta_rot = current_heading_angle - ship.formation_origin_rotation
	return ship.formation_offset.rotated(delta_rot)

func _param_staleness_score(ship_info: ShipInfo, param: String) -> float:
	match param:
		"position":
			return (Time.get_ticks_msec()-ship_info.lastPositionUpdate)*0.01 + (1.0 - clamp(ship_info.accuracy, 0.0, 1.0)) * 50.0
		"bearing":
			return (Time.get_ticks_msec()-ship_info.lastBearingUpdate)*0.01 + (1.0 - clamp(ship_info.accuracy, 0.0, 1.0)) * 40.0
		"speed":
			return (Time.get_ticks_msec()-ship_info.lastSpeedUpdate)*0.01 + (1.0 - clamp(ship_info.accuracy, 0.0, 1.0)) * 30.0
	return 0.0

func _can_observe(source_ship: Node, target_info: ShipInfo, profile: ObservationProfile) -> bool:
	var src_pos = source_ship.global_position
	var tgt_pos = target_info.ship.global_position
	var dist = src_pos.distance_to(tgt_pos)
	var effective_range = profile.range if profile.range > 0.0 else max_observation_distance
	return dist <= effective_range


func query_nearby_ships(pos: Vector2, radius: float) -> Array:
	var results := []
	var bx = int(pos.x / bucket_size)
	var by = int(pos.y / bucket_size)
	for ox in range(bx-1,bx+1):
		for oy in range(by-1,by+1):
			var key = Vector2(ox, oy)
			if not spatial_buckets.has(key):
				continue
			for ship in spatial_buckets[key]:
				if ship.global_position.distance_to(pos) <= radius:
					results.append(ship)
	return results

func rebuild_buckets(ships: Array) -> void:
	spatial_buckets.clear()
	for s in ships:
		var bx = int(s.global_position.x / bucket_size)
		var by = int(s.global_position.y / bucket_size)
		var key = Vector2(bx, by)
		if not spatial_buckets.has(key):
			spatial_buckets[key] = []
		spatial_buckets[key].append(s)
