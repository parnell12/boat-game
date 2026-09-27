extends Node2D
class_name basic_fleet

@onready var navigation_agent: NavigationAgent2D = $NavigationAgent2D
@onready var ship_sprite: Sprite2D = $Sprite2D
var shipsIncluded: Array[Node2D] #references to all of the ships (tactical) included in this fleet
var max_speed: float
var speed: float #max of all included ships
var heading = Vector2(0.0,0.0)
var team 
var engaged: bool = false
var following: bool
var follow_target: Node2D

var detection_strength = 100
@export var detectability_profile := {
	"visual": 1.0,
	"radar": 0.8,
	"sonar": 0.2,
	"aerial": 1.5
}

@export var detection_capabilities := {
	"visual": 1.0,
	"radar": 0.0,
	"sonar": 0.0,
	"aerial": 0.0
}


func _ready() -> void:
	# These values need to be adjusted for the actor's speed
	# and the navigation layout.
	navigation_agent.path_desired_distance = 4.0
	navigation_agent.target_desired_distance = 4.0

	# Make sure to not await during _ready.
	actor_setup.call_deferred()
	max_speed = 19999
	for existingship in shipsIncluded:
		if existingship.maxSpeed*2.88<max_speed*2.88: #m/s to px per in game second
			max_speed = existingship.maxSpeed
	update_observation_capabilities()
	


func actor_setup():
	# Wait for the first physics frame so the NavigationServer can sync.
	await get_tree().physics_frame
	# Now that the navigation map is no longer empty, set the movement target.
	set_movement_target(position)

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _physics_process(delta: float) -> void:
	if navigation_agent.is_navigation_finished():
		speed = 0.0
		heading = Vector2.ZERO
		if set_destination():
			return
		return

	var current_agent_position: Vector2 = global_position
	var next_path_position: Vector2 = navigation_agent.get_next_path_position()
	var movement_direction: Vector2 = current_agent_position.direction_to(next_path_position)
	var effective_speed = max_speed * 1440.0 / 2000.0   # px per in-game second, same scaling as movement below

	position += movement_direction * effective_speed * delta
	if movement_direction.length() > 0.01:
		ship_sprite.rotation = movement_direction.angle()
	heading = movement_direction
	speed = effective_speed
	

func set_destination():
	return false

func set_movement_target(movement_target: Vector2):
	navigation_agent.target_position = movement_target

func spawnInTactical():
	#create the list of ships
	pass
	
func spawnInStrategic():
	#handledbyfleetmanager
	pass

func addShip(ship: Node2D):
	shipsIncluded.append(ship)
	ship.fleet = self
	max_speed	 = 19999
	for existingship in shipsIncluded:
		if existingship.maxSpeed*2.88<max_speed*2.88: #m/s to px per in game second
			max_speed = existingship.maxSpeed
	update_observation_capabilities()
	
func removeShip(ship: Node2D):
	shipsIncluded.erase(ship)
	max_speed = 19999
	for existingship in shipsIncluded:
		if existingship.maxSpeed*2.88<max_speed*2.88: #m/s to px per in game second
			max_speed = existingship.maxSpeed
	update_observation_capabilities()


func update_observation_capabilities() -> void:
	var strongest_radar := 0.0
	var strongest_sonar := 0.0

	for ship in shipsIncluded: 
		if !"observationProfiles" in ship:
			continue

		var profiles = ship.observationProfiles

		for profile in profiles:
			var ptype = profile.type
			var prange = profile.detectionRange
			match ptype:
				ObservationProfile.ObservationType.RADAR:
					if prange/(2000.0*48.0) > strongest_radar:
						strongest_radar = prange/(2000*48.0) #converting radar range to px, divide by 48 to normalise (see detection manager)
						
				ObservationProfile.ObservationType.RADAR:
					if prange/2000.0 > strongest_sonar:
						strongest_sonar = prange/(2000.0)

				_:
					# ignore other types for now
					pass

	# Store results on the fleet
	self.detection_capabilities.radar = strongest_radar
	self.detection_capabilities.sonar = strongest_sonar
