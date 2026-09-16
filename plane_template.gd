extends Area2D
class_name plane

signal Plane_Selected(thisPlane, selected)
signal Plane_Destroyed(thisPlane)

var team
var pilotSkill: float = 1
var minSpeed: float
var canFloat: bool
var canCatapult: bool
var revealRadius: float = 2000

# --- Tunable parameters ---
var base_manoeuvrability := 0.5      # Turn rate at stall speed (rad/s)
var max_manoeuvrability := 2.0       # Turn rate at or above optimal_turn_speed (rad/s)
var optimal_turn_speed := 100.0      # Speed at which max turn rate is reached (m/s)

var max_engine_power := 500.0        # Max thrust acceleration (px/s²)
var drag_coefficient := 0.05         # Air drag factor
var lift_damping := 0.02             # Damping in vertical motion
var hp = 10:
	set(value):
		hp = value
		print(hp)
		if hp<1:
			print("emitted")
			Plane_Destroyed.emit(self)
			queue_free()
			
var land_acceleration = 10
var land_deceleration = 30
var required_takeoff_speed = 60

var cruise_speed = 100
var cruise_altitude = 1500 

# --- State variables ---
var velocity := Vector2.ZERO         # Current horizontal velocity (px/s)
var altitude := 0.0                  # Current altitude (m)
var vertical_speed := 0.0            # Climb/descent rate (m/s)
var nose_angle = 0.0        # radians, 0 = level, positive = climb, negative = dive
var activeMission: Node
var squadron_coodinator: plane_squadron_coordinator
@export var selection_sprites: Array[Sprite2D]
var selected:= false:
	set(value):
		for selection_sprite in selection_sprites:
			selection_sprite.visible = value
		#if change in status, tell everyone
		if value != selected:
			print(self, value)
			Plane_Selected.emit(self, value)
		selected = value
@onready var mission_map = {
	'attack_ground':$Missions/AttackGroundBehaviour,
	'circle_around':$Missions/CircleAroundBehaviour,
	'report_to':$Missions/ReportToBehaviour
	}
@export var weapons: Array[Node] = []
@export var enemies: Array[Node] = []
var friendlies = []

var target:Node
var base:Node

# --- Control inputs ---
var target_speed := 100.0            # Desired horizontal speed (px/s)
var target_altitude := 1500.0          # Desired altitude (m)
var target_direction := 0.0          # Desired heading (radians)
var force_dive = false

#for enemy targetting
var erraticness: float = 0.0

# --- Tunable parameters ---
var erratic_sample_time := 1.0   # seconds over which to measure changes
var max_heading_change := 60.0  # degrees per second considered "max erratic"
var max_speed_change := 50.0     # units/sec change considered "max erratic"
var max_pitch_rate = deg_to_rad(35.0)            # how fast the nose can actually rotate
var max_desired_pitch_rate = deg_to_rad(40.0)    # how fast the *command* can change
var pitch_damping_gain = 0.18                 # aerodynamic damping
	  # rad/s, how fast nose can change
var altitude_to_pitch_gain := 0.0055
var max_dive_angle: float = 1.2      # ~80 degrees down
var max_climb_angle: float = 0.7     # ~40 degrees up
var lift_strength: float = 1     # scales how strongly pitch affects vertical accel
var vertical_response: float = 0.05   # smoothing factor for vertical_speed (0–1)
var energy_coupling: float = 0.4     # how much vertical motion changes horizontal speed
var altitude_P_gain = 0.0012
var altitude_D_gain = 0.010


const SAMPLE_INTERVAL := 0.15
const HISTORY_SIZE := 16
var _history_dirs := PackedFloat32Array() # stores rotation radians
var _history_speeds := PackedFloat32Array()
var _history_times := PackedFloat32Array()
var _history_write := 0
var _history_count := 0
var _sample_acc := 0.0
var desired_nose_angle_prev = 0.0
var prev_nose_angle =0.0
var sprite = Sprite2D

func _ready() -> void:
	if activeMission == null:
		change_mission('circle_around')
	_history_dirs.resize(HISTORY_SIZE)
	_history_speeds.resize(HISTORY_SIZE)
	_history_times.resize(HISTORY_SIZE)
	sprite = $Sprite2D

func _process(_delta):
	queue_redraw()

func _physics_process(delta: float) -> void:
	simulate_plane_physics(delta)

func take_off_from(pos,direction):
	position = pos
	velocity = direction*required_takeoff_speed
	
func land_on():
	#play landing animation
	#wait
	self.queue_free()

func simulate_plane_physics(delta: float) -> void:
	# --- 0. Cache time once ---
	var now := Time.get_ticks_msec() * 0.001
	var gravity_strength := -9.81
	# --- 1. Heading control (horizontal turn) ---
	var forward_dir := Vector2.RIGHT.rotated(rotation)
	var current_speed := velocity.dot(forward_dir)

	var speed_factor = clamp(current_speed / optimal_turn_speed, 0.0, 1.0)
	var current_manoeuvrability = lerp(base_manoeuvrability, max_manoeuvrability, speed_factor)

	var heading_error := wrapf(target_direction - rotation, -PI, PI)
	var turn_rate = clamp(heading_error * current_manoeuvrability, -current_manoeuvrability, current_manoeuvrability)
	rotation += turn_rate * delta

	# Recompute forward_dir after rotation change
	forward_dir = Vector2.RIGHT.rotated(rotation)

	# --- 2. Altitude → Pitch Control (WWII PD controller) ---
	var desired_nose_angle
	if force_dive:
		desired_nose_angle = -max_dive_angle
	else: 
		# 2.1 Compute altitude error and vertical rate
		var altitude_error := target_altitude - altitude
		var altitude_rate := vertical_speed  # positive = climbing

		# 2.2 Deadzone to prevent micro‑oscillation
		if abs(altitude_error) < 20:
			altitude_error = 0.0

		# 2.3 PD altitude controller → desired pitch
		var desired_nose_angle_raw =altitude_error * altitude_P_gain- altitude_rate * altitude_D_gain

		# 2.4 Clamp to aircraft pitch limits
		desired_nose_angle_raw = clamp(
				desired_nose_angle_raw,
				-max_dive_angle,
				max_climb_angle
		)

		# 2.5 Rate‑limit desired pitch (heavy elevator feel)
		var desired_change = desired_nose_angle_raw - desired_nose_angle_prev
		desired_change = clamp(
				desired_change,
				-max_desired_pitch_rate * delta,
				+max_desired_pitch_rate * delta
		)
		desired_nose_angle = desired_nose_angle_prev + desired_change
	desired_nose_angle_prev = desired_nose_angle

	# 2.6 Nose angle smoothing + aerodynamic damping
	var nose_error = desired_nose_angle - nose_angle
	var nose_step = clamp(nose_error, -max_pitch_rate, max_pitch_rate)

	# aerodynamic pitch damping (WWII planes had strong damping)
	var nose_angle_rate = (nose_angle - prev_nose_angle) / delta
	var pitch_damping = -nose_angle_rate * pitch_damping_gain

	nose_angle += (nose_step + pitch_damping) * delta
	prev_nose_angle = nose_angle

	# --- 3. Thrust / speed control ---
	var speed_error := target_speed - current_speed
	var thrust_accel = clamp(
		speed_error * (max_engine_power / max(0.0001, target_speed)),
		-max_engine_power,
		max_engine_power
	)
	velocity += forward_dir * thrust_accel * delta

	# --- 4. Horizontal drag ---
	var vlen := velocity.length()
	if vlen > 0.001:
		var drag_force := -velocity * drag_coefficient * vlen
		velocity += drag_force * delta

	# --- 5. Vertical physics (altitude & vertical_speed) ---

	# Lift from pitch and speed
	var lift := sin(nose_angle + deg_to_rad(4.0)) * lift_strength * vlen 

	# Vertical acceleration
	var vertical_accel := lift + gravity_strength

	# Smooth vertical response
	vertical_speed += vertical_accel * delta

	# Update altitude
	altitude += vertical_speed * delta
	altitude = max(altitude, 0.0)

	# --- 6. Energy coupling (dive/climb affects horizontal speed) ---
	if abs(vertical_speed) > 0.01:
		var energy_change := -vertical_speed * energy_coupling
		velocity += forward_dir * energy_change * delta

	# --- 7. Horizontal movement ---
	position += velocity * delta

	# --- 8. Sample history into circular buffer ---
	_sample_acc += delta
	if _sample_acc >= SAMPLE_INTERVAL:
		_sample_acc = 0.0
		_history_dirs[_history_write] = rotation
		_history_speeds[_history_write] = vlen
		_history_times[_history_write] = now
		_history_write = (_history_write + 1) % HISTORY_SIZE
		_history_count = min(_history_count + 1, HISTORY_SIZE)

	# --- 9. Compute erraticness ---
	if _history_count > 1:
		var heading_change := 0.0
		var speed_change := 0.0
		var idx := (_history_write - _history_count + HISTORY_SIZE) % HISTORY_SIZE
		var prev_dir := _history_dirs[idx]
		var prev_speed := _history_speeds[idx]

		for i in range(1, _history_count):
			idx = (idx + 1) % HISTORY_SIZE
			var curr_dir := _history_dirs[idx]
			var curr_speed := _history_speeds[idx]

			var d_heading_rad = abs(wrapf(curr_dir - prev_dir, -PI, PI))
			heading_change += rad_to_deg(d_heading_rad)
			speed_change += abs(curr_speed - prev_speed)

			prev_dir = curr_dir
			prev_speed = curr_speed

		var denom := float(_history_count)
		var heading_factor = clamp(heading_change / (max_heading_change * denom), 0.0, 1.0)
		var erratic_speed_factor = clamp(speed_change / (max_speed_change * denom), 0.0, 1.0)
		erraticness = clamp(heading_factor * 0.7 + erratic_speed_factor * 0.3, 0.0, 1.0)

	# --- 10. Visual scaling ---
	sprite.scale.x = clamp(altitude / 30000.0, 0.05, 0.15)
	#print(self, " ", target_altitude, " ", altitude, " ", nose_angle, " " , desired_nose_angle)
		
func change_mission(mission: String):
	print(self, mission)
	activeMission = mission_map[mission]
	for possibleMission in mission_map.values():
		if possibleMission != activeMission:
			possibleMission.process_mode = Node.PROCESS_MODE_DISABLED
		else: 
			possibleMission.process_mode = Node.PROCESS_MODE_INHERIT
	if squadron_coodinator:
		friendlies = squadron_coodinator.planes

func report_to_position(order_pos):
	if activeMission != mission_map['report_to']:
		change_mission('report_to')
	activeMission.destination = order_pos

var firepoint 
var hitpoint 
var firepoint2 
var hitpoint2 
func _draw():
	if firepoint2 != null:
		draw_line(get_transform().affine_inverse()*firepoint,get_transform().affine_inverse()*hitpoint,Color.BLACK)
		draw_line(get_transform().affine_inverse()*firepoint2,get_transform().affine_inverse()*hitpoint2,Color.BLACK)
