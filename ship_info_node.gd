extends Node2D
class_name ShipInfo

var ship: RigidBody2D
@export var radarSprite: Sprite2D
@export var SonarSprite: Sprite2D
@export var lightSprite: Sprite2D

var last5Positions = [] #Array of [position + time] where most recent is first  

var assumedClass: String
var assumedWeight: int

var accuracy: float #0.0 to 1.0 (completely accurate)
var best_detection_method = null: # visual better than radar better than sonar
	set (value):
		best_detection_method = value
		radarSprite.visible = false
		SonarSprite.visible = false
		lightSprite.visible = false
		if is_inside_tree():
			ship.visible = false
		match(value):
			ObservationProfile.ObservationType.VISUAL:
				ship.visible = true
			ObservationProfile.ObservationType.LIGHT:
				lightSprite.visible = true
			ObservationProfile.ObservationType.RADAR:
				radarSprite.visible = true
				schedule_next_radar_refresh()
			ObservationProfile.ObservationType.SONAR:
				SonarSprite.visible = true
var count_best_detectors = 0
var next_radar_refresh = 0
var detection_methods = [] # contains array of [spotting ship,detection type]

var positionEstimate:
	get:
		if last5Positions.size()>1:
			return last5Positions[0][0]
		else:
			return null

func add_detection_method(method: Array):
		detection_methods.append(method)
		var rank := {ObservationProfile.ObservationType.VISUAL:3,ObservationProfile.ObservationType.LIGHT:2, ObservationProfile.ObservationType.RADAR:1, ObservationProfile.ObservationType.SONAR:0}
				
		var best = null
		var best_rank = -1
		
		for item in detection_methods:
			if rank.has(item[1].type):
				var r = rank[item[1].type]
				if r > best_rank:
					best_rank = r
					best = item[1].type
		best_detection_method = best

func remove_detection_method(method:Array):
		detection_methods.erase(method)
		var rank := {ObservationProfile.ObservationType.VISUAL:3,ObservationProfile.ObservationType.LIGHT:2, ObservationProfile.ObservationType.RADAR:1, ObservationProfile.ObservationType.SONAR:0}
		
		var best = null
		var best_rank = -1
		
		for item in detection_methods:
			if rank.has(item[1].type):
				var r = rank[item[1].type]
				if r > best_rank:
					best_rank = r
					best = item[1].type
		best_detection_method = best
		
func schedule_next_radar_refresh():
	var current_time = Time.get_ticks_msec() / 1000.0
	
	var refresh_times = []
	for method in detection_methods.filter(func(element): return element[1].type ==  ObservationProfile.ObservationType.RADAR):
		var radar = method[1]
		var angle = get_angle_from_radar_base(method[0])  
		refresh_times.append(radar.get_next_radar_refresh_time(angle, current_time))
	next_radar_refresh = refresh_times.min()

func _process(_delta):
	if best_detection_method == ObservationProfile.ObservationType.RADAR:
		var current_time = Time.get_ticks_msec() / 1000.0
		if current_time >= next_radar_refresh:
			refresh_radar_reading()
			schedule_next_radar_refresh() 
	else:
		last5Positions.insert(0, [ship.global_position, Time.get_ticks_msec()/1000.0])
		if last5Positions.size() > 5:
			last5Positions.resize(5)

func refresh_radar_reading():
	global_position = ship.global_position
	last5Positions.insert(0, [ship.global_position,Time.get_ticks_msec()/1000.0])
	if last5Positions.size() > 5:
		last5Positions.resize(5)

func get_angle_from_radar_base(sourceShip) -> float:
	var dir = ship.global_position - sourceShip.global_position
	return atan2(dir.y, dir.x)
