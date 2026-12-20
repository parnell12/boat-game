class_name Ship
extends RigidBody2D

signal rightClicked(Ship)
signal Ship_Selected(RigidBody2D, bool)

#gameplay
@export var team:int 
var admiral :battle_admiral
var fleet: basic_fleet = null
@export var hp:float = 500:
	set(value):
		hp = min(value, maxHP)
@export var maxHP: float = 500
var shellImpactable = true
var controllable:bool = true
@export var selection_sprites: Array[Sprite2D]
var fuel = 1.0

#movement variables
enum Mode { IDLE, DRAG, MOVE_POINT, MOVE_PATH, FOLLOW, ESCORT,MOVE_DIRECTION,MAINTAIN_FORMATION }

var mode: Mode = Mode.IDLE:
	set(value):
		mode = value
		
var command_target: Vector2 = Vector2.ZERO:
	set(value):
		command_target= value
var command_path: Array = []                       # array of Vector2 for MOVE_PATH
var path_index: int = 0                            # current node on path
var targetDirection: Vector2
var targetSpeed:float:
	set(value): 
		targetSpeed = min(value, maxSpeed)
@export var maxSpeed: int   #m/s
var maxPower: int 	#W = KG,m/s
var targetPower: int:
	set(value): 
		targetPower = value
enum {speedMode, powerMode}
var speedSettingMethod = speedMode
var follow_target: Node2D = null
var follow_distance: float = 600.0  # how close to stay behind
var escort_target: Node2D = null
var escort_radius:float = 1000
var formation_center: Node2D
var formation_centre_start_rotation: float
var formation_vector: Vector2 #Vector from the formation_centre
var followers = []
var escorters = []
var wake_id := str(self.get_instance_id())
#pathing 
const AVOID_RADIUS := 500
const PREDICT_HORIZON := 2.0        # seconds to predict collisions
const MAX_HEADING_BEND := deg_to_rad(45)  # max radians we will steer away
const MAX_SPEED_REDUCTION := 0.25    # fraction to multiply desired_speed by (min speed factor)
const MIN_SPEED := 3.0             # absolute minimum speed to keep maneuverable
const STARBOARD_SLOW_FACTOR := 0.6 

var power:float:
	set(value): 
		power = min(value,maxPower)
@export var hull_drag_forward: int    # m/s² per unit speed
@export var hull_drag_side:int        # m/s² per unit speed (keel resists sideways slip)
@export var rudder_effectiveness : float #scaling for rudder force
@export var align_strength : float        # proportional constant for hydrodynamic alignment
@export var angular_damping_coeff : float # resist yaw rotation
@export var length: float
var armour: float
var idlePower

#interaction variables
var has_mouse:bool = false
var dragging:int = 0
var selected: bool = false:
	set(value):
		for sprite in selection_sprites:
			sprite.visible = value
		#if change in status, tell everyone
		if value != selected:
			Ship_Selected.emit(self, value)
		selected = value
var attackTarget


#observationDeckVariables
var observationProfiles = []
var firing_solution_computers = []
var revealRadius = 18000 # needs to be visual range - this is a clear day
var detections = {} #informed by admiral
var ships_in_firing_range = []
var ships_in_visual_range = []
var ships_in_radar_range = []
var alightTime: float = 0.0

#temp
var maxRange = 32000 #TODO replace with a callable function which returns threat at a given distance
var label

#control/action related variables
var availablePlanes = []
var torpedo_spread_angle_deg: float = 15.0  # Total spread across all torpedoes
var torpedo_salvo_interval: float = 2     # Time between launches


#children
@onready var move_target_arrow = $MoveTargetArrow
var torpedo_tubes = []
var guns = []
var depth_charge_throwers = [] #includes basic drop rack which is just chucking over the side
var sprites = {}
var aaGuns: Array = []


#ui related variables
@export var ShipSimpleDrawing: Texture
var GunCount: int
var GunPositions = []
var GunSimpleDrawings:Array = []
@export var shipClass: String
@export var shipSideDrawing:Texture2D
#potentialInGameInstantiations

#heuristics
var torpedo_weight: float
var aa_rating: float
var gunnery_rating: float

func _on_mouse_exited() -> void:
	has_mouse = false

func _on_mouse_entered() ->  void:
	has_mouse = true
	
func _on_power_set(power_val):
	targetPower = power_val
	speedSettingMethod = powerMode
# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	#temp
	power = 0
	MyFunctions.findByClass(self, GunTurret,guns)
	MyFunctions.findByClass(self, aa_gun,aaGuns)
	MyFunctions.findByClass(self, TorpedoTube,torpedo_tubes)
	label = get_node("Label") 
	setup_observation()
	if (torpedo_tubes.size() == 0):
		torpedo_weight =0
	else:
		torpedo_weight = float(torpedo_tubes.size())/float((torpedo_tubes.size()+guns.size()))
	aa_rating = aaGuns.size()
	#gunnery_rating = guns.reduce(func(accum, gun): return accum + gun.powervalue, 0.0)#todo accum from turret
	var children = get_children()
	while children.size()>0:
		var child = children[0]
		children.append_array(child.get_children())
		if child is Sprite2D:
			sprites[child]= child.scale
		children.erase(child)
	print(estimate_top_speed_and_turn_rate_and_acceleration())

func setup_observation():
	var radarProfile = ObservationProfile.new()
	radarProfile.type = ObservationProfile.ObservationType.RADAR
	radarProfile.period = 20
	radarProfile.radar_angle_offset = randf_range(0.0, 6.25)
	radarProfile.accuracy = 0.5
	radarProfile.detectionRange = 48000.0
	radarProfile.applicable_to = ["position"]
	observationProfiles.append(radarProfile)
	
	var visualProfile = ObservationProfile.new()
	visualProfile.type = ObservationProfile.ObservationType.VISUAL
	visualProfile.period = 0.0
	visualProfile.accuracy = 3
	visualProfile.detectionRange = 18000.0
	visualProfile.applicable_to = ["position", "speed", "bearing"]	
	observationProfiles.append(visualProfile)
	create_observation_areas()

func create_observation_areas():
	for profile in observationProfiles:
		var area = Area2D.new()
		area.monitoring = true
		#area.collision_mask = 1 << 1     # detect bodies on layer 1 (ships)
		var collision_shape = CollisionShape2D.new()
		var shape = CircleShape2D.new()
		shape.radius = profile.detectionRange
		collision_shape.shape = shape
		area.input_pickable = false
		add_child(area)
		area.add_child(collision_shape)
		# Connect signals
		if profile.type == ObservationProfile.ObservationType.RADAR:
			if !area.is_connected("body_entered", _on_body_entered_radar_range):
				area.connect("body_entered", _on_body_entered_radar_range)
				area.connect("body_exited", _on_body_exited_radar_range)
		elif profile.type == ObservationProfile.ObservationType.VISUAL:
			if !area.is_connected("body_entered", _on_body_entered_visual_range):
				area.connect("body_entered", _on_body_entered_visual_range)
				area.connect("body_exited", _on_body_exited_visual_range)
		#amke sure signals are attached first
		if is_inside_tree():
			var scene_tree = get_tree()
			await scene_tree.process_frame
			await scene_tree.physics_frame
			for body in area.get_overlapping_bodies():
				if profile.type == ObservationProfile.ObservationType.RADAR:
					_on_body_entered_radar_range(body)
				elif profile.type == ObservationProfile.ObservationType.VISUAL:
					_on_body_entered_visual_range(body)

func _on_body_entered_radar_range(body: Node):
	if body is RigidBody2D:
		for profile in observationProfiles:
			if profile.type == ObservationProfile.ObservationType.RADAR:
				ships_in_radar_range.append(body)
				ship_entered_range.emit(body, self, profile)

func _on_body_exited_radar_range(body: Node):
	if body in ships_in_radar_range:
		for profile in observationProfiles:
			if profile.type == ObservationProfile.ObservationType.RADAR:
				ships_in_radar_range.erase(body)
				ship_left_range.emit(body,self,profile)

func _on_body_entered_visual_range(body: Node):
	if body is RigidBody2D:
		for profile in observationProfiles:
			if profile.type == ObservationProfile.ObservationType.VISUAL:
				ships_in_visual_range.append(body)
				ship_entered_range.emit(body, self, profile)
		
func _on_body_exited_visual_range(body: Node):
	if body in ships_in_visual_range:
		for profile in observationProfiles:
			if profile.type == ObservationProfile.ObservationType.VISUAL:
				ships_in_visual_range.erase(body)
				ship_left_range.emit(body,self,profile)

func setup():
	get_viewport().get_camera_2d().zoomed.connect(on_zoom)


func set_selected(is_selected: bool) -> void:
	if selected == is_selected:
		return
	selected = is_selected


func issue_move_point(point: Vector2, speed: float) -> void:
	clear_orders()
	command_target = point
	targetSpeed = speed
	speedSettingMethod = speedMode
	mode = Mode.MOVE_POINT

func issue_attack(target_ship: Node) -> void:
	attackTarget = target_ship
	
# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	if alightTime>0:
		alightTime-=delta
	process_weapons(delta)
	if mode == Mode.FOLLOW:
		if follow_target:
			var lead_pos := follow_target.global_position
			var lead_forward := follow_target.transform.y.normalized()
			var desired_pos := lead_pos - lead_forward * follow_distance
			var to_target = desired_pos - position
			var dist = to_target.length()
				# Desired direction is towards the follow target
			targetDirection = targetDirection.lerp(lead_forward, 0.3).normalized()
				# Adjust speed depending on distance
			if dist > follow_distance * 1.5:
				targetSpeed = maxSpeed
			elif dist > follow_distance*0.5:
				targetSpeed = follow_target.linear_velocity.length()
			else:
				targetSpeed = 0.0  # stop if within follow distance
	if mode == Mode.ESCORT:
		if escort_target:
			var escorts = escort_target.escorting_ships
			var index = escorts.find(self)
			var escort_pos = get_escort_position(index, escorts.size(), escort_radius, escort_target)

			var to_pos = escort_pos - position
			targetDirection = to_pos.normalized()
			targetSpeed = maxSpeed if to_pos.length() > escort_radius * 0.8 else 0			
	if mode == Mode.MOVE_POINT:
		var to_target = command_target - global_position
		var dist = to_target.length()
		targetDirection = to_target.normalized()
		if dist < 25.0:
			targetSpeed = 0
			mode = Mode.IDLE
	elif mode == Mode.MOVE_PATH:
		if command_path.size() == 0:
			mode = Mode.MOVE_DIRECTION
			targetDirection = transform.y
			return
		var direction_to_target = global_position.direction_to(command_path[0])
		targetDirection = direction_to_target.normalized()
		if (global_position-command_path[0]).length() <20:
			command_path.pop_front()		
	elif mode == Mode.MOVE_DIRECTION:
		pass
	elif mode == Mode.MAINTAIN_FORMATION:
		speedSettingMethod = speedMode
	# If the formation center no longer exists, just keep current heading
		if !is_instance_valid(formation_center):
			targetDirection = transform.y
			mode = Mode.MOVE_DIRECTION
			return
	# Desied position relative to formation center
		var rotated_offset = formation_vector.rotated(formation_center.rotation - formation_centre_start_rotation)
		var aimForPos = formation_center.global_position - rotated_offset
		var toTarget = aimForPos - global_position
		var distance = toTarget.length()
		# --- Direction logic ---
		# If we're generally facing toward the target, steer directly toward it
		if transform.y.normalized().dot(toTarget.normalized()) > 0.0:
			targetDirection = toTarget.normalized()
			if distance > 50:  
			# Far away: push harder to catch up
				targetSpeed = maxSpeed
			elif distance > 25:
			# Mid-range: scale speed proportionally
				targetSpeed = lerp(formation_center.targetSpeed, float(maxSpeed), (distance - 25) / 25.0)
			else:
				# Close: match formation center’s speed
				if transform.y.dot(formation_center.transform.y) > 0:
					# If aligned, slow down to avoid overshooting
					targetSpeed = formation_center.targetSpeed * 0.5
				else:
					# If misaligned, keep pace to rejoin
					targetSpeed = formation_center.targetSpeed
		else:
		# Otherwise, align with formation center's facing direction
			targetDirection = formation_center.transform.y.normalized()
			targetSpeed = formation_center.targetSpeed/3
	queue_redraw()


func _draw():
# Existing debug/temp lines
	for i in range(tempLineStarts.size()):
		if i == 0:
			draw_line(to_local(tempLineStarts[i]), to_local(tempLineEnds[i]), Color.WHITE)
		else:
			draw_line(to_local(tempLineStarts[i]), to_local(tempLineEnds[i]), Color.BLUE_VIOLET)

	if !selected:
		return

	# Firing solution uncertainty circles
	for computer in firing_solution_computers:
		if !computer.target:
			continue
		var target = computer.target
		var accuracy = computer.uncertainty_factor
		var local_pos = to_local(target.positionEstimate)
		var radius = accuracy * 500.0
		draw_circle(local_pos, radius, Color(1, 0, 0, 0.5))

	# Intended movement overlay
	match mode:
		Mode.MOVE_POINT:
			var local_target := to_local(command_target)
			_draw_arrow_segment(Vector2.ZERO, local_target, Color(0.25, 1.0, 0.65, 0.85), 2.5)
			draw_arc(local_target, 14.0, 0.0, TAU, 24, Color(0.25, 1.0, 0.65, 0.9), 2.0)

		Mode.MOVE_PATH:
			var prev := Vector2.ZERO
			var start_idx := clampi(path_index, 0, command_path.size())
			for i in range(start_idx, command_path.size()):
				var pt := to_local(command_path[i])
				draw_line(prev, pt, Color(0.25, 1.0, 0.65, 0.8), 2.5)
				draw_circle(pt, 5.0, Color(0.25, 1.0, 0.65, 0.9))
				prev = pt
			if command_path.size() > start_idx:
				draw_arc(prev, 14.0, 0.0, TAU, 24, Color(0.25, 1.0, 0.65, 0.95), 2.0)

		Mode.MOVE_DIRECTION:
			var dir := targetDirection.normalized() if targetDirection.length_squared() > 0.0001 else Vector2.RIGHT
			var length := clampf(targetSpeed * 4.0, 80.0, 450.0)
			var local_tip := to_local(global_position + dir * length)
			_draw_arrow_segment(Vector2.ZERO, local_tip, Color(0.2, 0.9, 1.0, 0.85), 2.5)

		Mode.FOLLOW:
			if is_instance_valid(follow_target):
				var local_target := to_local(follow_target.global_position)
				_draw_dashed_line(Vector2.ZERO, local_target, Color(1.0, 0.8, 0.2, 0.75), 2.0, 18.0, 10.0)
				draw_arc(local_target, follow_distance, 0.0, TAU, 48, Color(1.0, 0.8, 0.2, 0.25), 1.5)

		Mode.ESCORT:
			if is_instance_valid(escort_target):
				var local_target := to_local(escort_target.global_position)
				_draw_dashed_line(Vector2.ZERO, local_target, Color(0.4, 0.75, 1.0, 0.75), 2.0, 18.0, 10.0)
				draw_arc(local_target, escort_radius, 0.0, TAU, 48, Color(0.4, 0.75, 1.0, 0.35), 1.5)

		Mode.MAINTAIN_FORMATION:
			if is_instance_valid(formation_center):
				var rot_delta := formation_center.rotation - formation_centre_start_rotation
				var slot_world := formation_center.global_position - formation_vector.rotated(rot_delta)
				var local_slot := to_local(slot_world)
				var local_center := to_local(formation_center.global_position)
				_draw_dashed_line(Vector2.ZERO, local_slot, Color(0.7, 0.9, 1.0, 0.85), 2.0, 14.0, 8.0)
				draw_line(local_slot, local_center, Color(0.7, 0.9, 1.0, 0.3), 1.5)
				draw_circle(local_slot, 6.0, Color(0.7, 0.9, 1.0, 0.9))

		Mode.IDLE, _:
			pass


func _draw_arrow_segment(from_pt: Vector2, to_pt: Vector2, color: Color, width: float) -> void:
	draw_line(from_pt, to_pt, color, width)
	var delta := to_pt - from_pt
	if delta.length_squared() < 16.0:
		return
	var dir := delta.normalized()
	var head_len := minf(22.0, delta.length() * 0.35)
	draw_line(to_pt, to_pt - dir.rotated(0.45) * head_len, color, width)
	draw_line(to_pt, to_pt - dir.rotated(-0.45) * head_len, color, width)


func _draw_dashed_line(from_pt: Vector2, to_pt: Vector2, color: Color, width: float, dash: float, gap: float) -> void:
	var total := from_pt.distance_to(to_pt)
	if total < 0.001:
		return
	var dir := (to_pt - from_pt) / total
	var dist := 0.0
	while dist < total:
		var seg_end := minf(dist + dash, total)
		draw_line(from_pt + dir * dist, from_pt + dir * seg_end, color, width)
		dist += dash + gap


func process_weapons(_delta: float) -> void:
	if detections.size()==0:
		return
	var possibleTargets = detections.values()
	possibleTargets= possibleTargets.filter(func(element): return element.positionEstimate != null )
	possibleTargets.sort_custom(func(a,b): return (a.positionEstimate-position).length_squared()<(b.positionEstimate-position).length_squared())

	for computer in firing_solution_computers:
		if computer.target ==null:
			for possibleTarget in possibleTargets:
				if (possibleTarget.positionEstimate-position).length()<computer.firing_range:
					computer.assign_target(possibleTarget,self)
					break
		if computer.target != null:
			var solution = computer.compute_solution(computer.target, self)
			for turret in computer.controlled_guns:
				turret.solution = solution 
	if torpedo_tubes.size()>0:
		for target in possibleTargets:
			if (target.positionEstimate-position).length()>3000:
				return
			var valid_torpedo_shots = []
			for tube in torpedo_tubes:
				if tube.can_hit(target):
					valid_torpedo_shots.append(tube)
			if valid_torpedo_shots.size() >= torpedo_tubes.size()/4.0:
				fire_torpedo_salvo(valid_torpedo_shots, target)
				
var tempLineStarts = []
var tempLineEnds = []

func _physics_process(delta) -> void:
	# Cache frequently used values
	var cur_target_dir = targetDirection
	var cur_target_speed = targetSpeed
	var cur_speed_method = speedSettingMethod
	var cur_target_power = targetPower
	var local_power = power
	# allow sleeping if ship is nearly stopped and no orders
	# (tune thresholds to game)
	var speed2 = linear_velocity.length_squared()
	if speed2 < 0.01 and abs(angular_velocity) < 0.01:
		can_sleep = true
	else:
		can_sleep = false
	# Cache transform axes (avoid repeated property access)
	var forward_dir = transform.y
	var right_dir = -transform.x
	# Local avoidance — only compute when needed (mode or captain)
	if mode == Mode.MAINTAIN_FORMATION or self is AICaptain:
		tempLineEnds.clear()
		tempLineStarts.clear()
		var avoid = compute_local_avoidance(cur_target_dir, cur_target_speed, delta)
		var obs = avoid
		if( transform.y -cur_target_dir).length()<0.1:
			obs = obstacle_avoidance(avoid.heading, avoid.speed)

		cur_target_speed = obs.speed
		cur_target_dir = obs.heading

		if obs.speed != targetSpeed:
			cur_speed_method = speedMode
		tempLineStarts.append(global_position)
		tempLineStarts.append(global_position)
		tempLineEnds.append(global_position+(targetDirection)*targetSpeed*100)
		tempLineEnds.append(global_position+(obs.heading)*targetSpeed*100)
	# Speed-based power selection
	var speed = sqrt(speed2)
	if cur_speed_method == speedMode:
		# use squared speed comparisons if calculateNecessaryPower expects speed scalar
		if speed < cur_target_speed:
			cur_target_power = maxPower
		else:
			cur_target_power = calculateNecessaryPower(cur_target_speed)

	# Smooth power change
	var power_change_rate = 50.0
	local_power = move_toward(local_power, cur_target_power, power_change_rate * delta)
	power = local_power
	# Build total force in local variable and apply once
	power = move_toward(power, cur_target_power, power_change_rate * delta)
	# 1. Engine thrust — acts in forward direction
	apply_force(forward_dir * (power))
	# 2. Hull water resistance: apply different drag forward vs sideways
	var v_forward = forward_dir.dot(linear_velocity) * forward_dir
	var v_side = right_dir.dot(linear_velocity) * right_dir
	var drag_force = -v_forward * hull_drag_forward - v_side * hull_drag_side
	apply_force(drag_force)
	# 3. Rudder force — proportional to forward speed² and rudder angle to target
	if speed > 0.1:
		if transform.y.dot(cur_target_dir)<0.9999:
			var turn_dir = sign(forward_dir.cross(cur_target_dir))
			var rudder_force = rudder_effectiveness * speed*5
			# Apply force at offset from center to generate yaw torque
			apply_force(-forward_dir.rotated(turn_dir * PI/6) *rudder_force, forward_dir*-length/2)
	# 4. Passive hydrodynamic alignment — torque to rotate bow towards velocity
	if speed > 0.1:
		var vel_dir = linear_velocity.normalized()
		var angle_diff = forward_dir.angle_to(vel_dir)
		var align_torque = clamp(-angle_diff * align_strength * speed * speed,-0.5,0.5)
		apply_torque(align_torque)
	# 5. Angular damping — resist yaw rate
	apply_torque(-angular_velocity*angular_velocity * angular_damping_coeff*300)
	if label:
		label.text = str(snapped(linear_velocity.length(),0.1))
	
func set_follow_target(ship: Node2D) -> void:
	follow_target = ship
	ship.followers.append(self)
	
func set_escort_target(target: Node2D):
	escort_target = target
	target = null
	if not target.escorting_ships.has(self):
		target.escorting_ships.append(self)

func clear_orders() -> void:
	if follow_target != null:
		follow_target.followers.erase(self)
	if escort_target != null:
		escort_target.escorting_ships.erase(self)
	escort_target = null
	follow_target = null
	command_target = position
	
func get_escort_position(index: int, total: int, radius: float, target: Node2D) -> Vector2:
	var angle_step = PI * 1.5 / max(total - 1, 1)  # spread in front arc
	var base_angle = -PI * 0.75  # start from front-left
	var angle = base_angle + angle_step * index
	var offset = Vector2(cos(angle), sin(angle)) * radius
	return target.global_position + offset

func fire_torpedo_salvo(tubes, target: ShipInfo):
	var target_velocity = target.speedEstimate * target.bearingEstimate
	var lead_dir = tubes[0].compute_lead_direction(target.positionEstimate, target_velocity, torpedo_tubes[0].launch_speed)
	# Generate spread directions
	var directions = get_spread_directions(lead_dir, torpedo_tubes.size(), torpedo_spread_angle_deg)

	# Fire each tube in its assigned direction
	for i in tubes.size():
		var tube = torpedo_tubes[i]
		var dir = directions[i]
		await get_tree().create_timer(i * torpedo_salvo_interval).timeout
		tube.fire_direction(dir)

func get_spread_directions(center_dir: Vector2, count: int, total_angle_deg: float) -> Array[Vector2]:
	var directions: Array[Vector2] = []
	if count <= 1:
		return [center_dir]

	var half_angle = deg_to_rad(total_angle_deg) / 2.0
	for i in count:
		var t = float(i) / (count - 1)  # 0 to 1
		var angle = lerp(-half_angle, half_angle, t)
		directions.append(center_dir.rotated(angle))
	return directions

func compute_local_avoidance(desired_dir: Vector2, desired_speed: float, _delta: float) -> Dictionary:
	# Returns { "heading": bector2, "speed": float }
	var final_dir = desired_dir.normalized() if desired_dir.length() > 0.001 else Vector2.RIGHT
	var final_speed = desired_speed

	if !admiral:
		return {"heading": final_dir, "speed":final_speed}
	var neighbors = admiral.query_nearby_ships(position, 300.0)
	var heading_weight := 0.0
	var heading_offset_sum := 0.0
	var speed_factor := 1.0

	for other in neighbors:
		if other == self:
			continue
		var rel = other.global_position - global_position
		var dist = rel.length()
		if dist < 0.01:
			continue
		if dist > AVOID_RADIUS:
			continue

		# Relative velocity along line-of-centers (closing speed)
		var rel_dir = rel / dist
		var rel_vel = (other.linear_velocity - linear_velocity)
		var closing_speed = rel.dot(rel_vel) / max(dist, 0.0001)

		# Estimate time-to-collision (simple)
		var ttc := INF
		if closing_speed < -0.01:
			ttc = dist / max(-closing_speed, 0.0001)
		elif rel.length() < 30.0 and rel_vel.length() < 1.0:
			# nearly stationary close object -> immediate
			ttc = 0.0

		# Prefer to turn away: if other ahead-ish, steer away more strongly
		var aheadness = clamp(
			(1.0 - dist / AVOID_RADIUS) * max(final_dir.dot(rel_dir), 0.0),
			0.0,
			1.0
		)

		var ttc_influence = 0.0
		if ttc != INF:
			# stronger influence when TTC small
			if ttc <= 0.0:
				ttc_influence = 1.0
			else:
				ttc_influence = clamp((PREDICT_HORIZON - ttc) / PREDICT_HORIZON, 0.0, 1.0)

		if ttc_influence <= 0.0 and aheadness < 0.15:
			continue
		var perp = Vector2(-rel_dir.y, rel_dir.x)

		var angle_to_other = final_dir.angle_to(rel_dir)  # positive => other on left (port)
		var dodge_sign =  -1.0 if angle_to_other < 0.0 else  1.0
		var lateral_dir = perp * dodge_sign

		var lateral_angle = clamp(final_dir.angle_to(lateral_dir), -MAX_HEADING_BEND, MAX_HEADING_BEND)
		# Weight influence by aheadness and TTC
		var influence = aheadness * ttc_influence
		if influence > 0.0:
			heading_offset_sum += lateral_angle * influence
			heading_weight += influence

		# Speed reduction: if predicted collision soon, slow down. Bias extra slow if the other is on our starboard.
		if ttc_influence > 0.0:
			var base_slow = lerp(1.0, MAX_SPEED_REDUCTION, ttc_influence) # closer -> larger reduction
			if angle_to_other < 0.0:
				base_slow *= STARBOARD_SLOW_FACTOR
			# Apply multiplicatively, but ensure we don't reduce to zero
			speed_factor = min(speed_factor, base_slow)

	if heading_weight > 0.0:
		var avg_delta = heading_offset_sum / heading_weight
		avg_delta = clamp(avg_delta, -MAX_HEADING_BEND, MAX_HEADING_BEND)
		# rotate the desired direction by avg_delta
		final_dir = final_dir.rotated(avg_delta).normalized()
	else:
		final_dir = final_dir.normalized()

	final_speed = max(desired_speed * speed_factor, MIN_SPEED)
	return {"heading": final_dir, "speed": final_speed}

func obstacle_avoidance(desired_dir: Vector2, desired_speed: float) -> Dictionary:
	# Returns { "direction": Vector2, "speed": float }
	var final_dir = desired_dir.normalized() if desired_dir.length() > 0.001 else Vector2.RIGHT
	var final_speed = desired_speed

	var space = get_world_2d().direct_space_state
	var look_dist = clamp(desired_speed * 50, 50.0, AVOID_RADIUS)
	var ray_start_offsets = [Vector2(0,0),Vector2(30,0),Vector2(-30,0),Vector2(-50,0),Vector2(50,0)]
	var hit_count = 0	
	var heading_offset_sum = 0.0

	for offset in ray_start_offsets:
		var dir = transform.y
		var from = (to_global(offset))
		var to = (from) + dir * look_dist
		var params = PhysicsRayQueryParameters2D.create(from, to)
		params.exclude = [self.get_rid()]
		params.collide_with_areas = false
		params.collide_with_bodies = true
		params.collision_mask = 1 << 1 - 1
		var col = space.intersect_ray(params)
		if col:
			if col.collider == follow_target:
				continue
			hit_count += 1
			var normal = col.normal

			# away_dir: combine forward and the collision normal to push away
			var away_dir = transform.y.bounce(normal).normalized()
		
			var away_angle = final_dir.angle_to(away_dir)
			var d = from.distance_to(col.position)
			var prox = clamp(1.0 - (d / look_dist), 0.0, 1.0)
			heading_offset_sum += away_angle * prox

	if hit_count > 0:
		var avg_offset = heading_offset_sum / hit_count
		avg_offset = clamp(avg_offset, -MAX_HEADING_BEND, MAX_HEADING_BEND)
		final_dir = final_dir.rotated(avg_offset).normalized()
		var slow_factor = 1.0 - clamp(abs(avg_offset) / MAX_HEADING_BEND, 0.0, 0.9)
		final_speed = max(desired_speed * slow_factor, MIN_SPEED)
	else:
		final_dir = final_dir
		final_speed = desired_speed

	return {"heading": final_dir, "speed": final_speed}

func estimate_top_speed_and_turn_rate_and_acceleration() -> Dictionary:
	var result = {}

	# 1. Estimate top speed
	result["name"] =name
	var top_speed = maxPower / hull_drag_forward
	result["estimated_top_speed"] = top_speed

	# 2. Estimate turning rate at top speed
	var rudder_force = rudder_effectiveness * top_speed * top_speed
	var lever_arm = length/2  # from apply_force offset
	var torque = rudder_force * lever_arm
	var turn_rate = torque / angular_damping_coeff
	result["estimated_turn_rate_at_top_speed"] = turn_rate

	# 3. Estimate forward acceleration from rest
	# Net force = thrust - drag (drag is 0 at rest)
	# Acceleration = net_force / mass
	var net_force = maxPower  # since drag is zero at rest
	var acceleration = net_force / mass
	result["estimated_acceleration_from_rest"] = acceleration
	return result

func calculateNecessaryPower(target_speed):
	var drag_force_magnitude = target_speed * hull_drag_forward

	var required_power = drag_force_magnitude
	return required_power

func on_zoom(zoom: Vector2):
	for sprite in sprites:
		sprite.scale = sprites[sprite]/sqrt(sqrt(zoom.x))
	
signal ship_entered_range(otherShip, me,rangeType)
signal ship_left_range(otherShip, me, rangeType) 

func _on_firing_range_zone_body_entered(body: Node2D) -> void:
	if "team" in body and body.team != team:
		#ship information stores this ship's understanding of the other ship
		ships_in_firing_range.append(body)
		#ship_entered_range.emit(body, self, "firing")

func _on_firing_range_zone_body_exited(body: Node2D) -> void:
	ships_in_firing_range.erase(body)
	#ship_left_range.emit(body,self,"firing")

func _on_aa_firing_range_zone_area_exited(_area: Area2D) -> void:
	if aaGuns.size() == 0:
		return
	#if area == aaGuns[0].target:
	#	aaGuns[0].target = null
		
func _on_aa_firing_range_zone_area_entered(_area: Area2D) -> void:
	if aaGuns.size() == 0:
		return

	#if area is plane and aaGuns[0].target == null:
	#	aaGuns[0].target = area
