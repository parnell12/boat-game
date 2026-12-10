extends Node

class IntelContact:
	
	var is_live: bool = true
	
	signal expired(detection)
	signal detectionSelected(detection, selected_bool)
	
	var intel_node: Node2D
	var last_seen: float
	var heading: Vector2
	var speed: float
	var power: float
	var last_confirmed_position: Vector2
	var fleet_id: String
	var channels := {}        # { dtype: timestamp }
	var quality: float = 0.0
	var is_supply = true # TODO fix
	var selected = false
	var position: Vector2: 
		get:
			var age = (Time.get_ticks_msec() / 1000.0) - last_seen
			return last_confirmed_position +  age*speed*heading* (1440.0/2000.0)
	# New structure
	var ship_intel := {
		"min": {},      # code → count
		"max": {},      # code → count
		"specific": {}  # ship_id → { class, certainty, last_seen }
	}

	func _init():
		# Initialize min/max dictionaries for all classes
		for code in ["DD","SS","PT","CL","CA","CV","BB","Supply"]:
			ship_intel["min"][code] = 0
			ship_intel["max"][code] = 0

	func update_from_target(target, now: float, dtype: String, latest_quality: float):
		last_seen = now
		heading = target.heading
		speed = target.speed
		power = target.estimate_power()
		last_confirmed_position = target.position
		fleet_id = str(target.get_instance_id())
		channels[dtype] = now
		if intel_node != null:
			intel_node.set_live_state(true)
			intel_node.position = target.position
		# Radar minimum quality rule
		if dtype == "radar":
			quality = max(quality, 0.25)
		else:
			quality = 1 - ((1 - latest_quality) * (1 - quality))

		_update_ship_intel(target, now, dtype, latest_quality)

	func _update_ship_intel(target, now: float, dtype: String, latest_quality: float):
		var q = clamp(latest_quality, 0.0, 1.0)

		# 1) Count ships per class in THIS detection
		var counts := {}
		for ship in target.shipsIncluded:
			var code = ship.shipClass
			if not counts.has(code):
				counts[code] = 0
			counts[code] += 1

		# 2) Update min/max per class based on counts + quality
		_update_class_bounds_from_counts(counts, q, dtype, now, target)
		
	func _update_class_bounds_from_counts(counts: Dictionary, q: float, dtype: String, now: float, target):
		var UNCERTAINTY_FACTOR = 3.0  # how wide max can spread at q = 0

		for code in counts.keys():
			var observed = counts[code]

			# --- MIN ---
			var new_min := 0
			if dtype == "visual":
				new_min = observed  # you saw them
			else:
				# non-visual: only partially trust
				new_min = int(round(observed * q))

			ship_intel["min"][code] = max(ship_intel["min"][code], new_min)

			# --- MAX ---
			# At q=1 → max = observed
			# At q=0 → max = observed + UNCERTAINTY_FACTOR * observed (or at least +1)
			var spread = max(1, int(ceil(UNCERTAINTY_FACTOR * (1.0 - q) * observed)))
			var new_max = observed + spread

			# max is an upper bound, so take the max with previous
			ship_intel["max"][code] = max(ship_intel["max"][code], new_max)

		# Optional: specific ship tracking still done per ship, but only for visual
		if dtype == "visual":
			for ship in target.shipsIncluded:
				var sid = ship.get_instance_id()
				var code = ship.shipClass
				if not ship_intel["specific"].has(sid):
					ship_intel["specific"][sid] = {
						"class": code,
						"certainty": q,
						"last_seen": now
					}
				else:
					var entry = ship_intel["specific"][sid]
					entry["certainty"] = max(entry["certainty"], q)
					entry["last_seen"] = now
	
	func set_selected(select):
		selected = select
		intel_node.set_selected(selected)
	
@export var detectors: Array[Node] = []
@export var targets: Array[Node] = []
@export var memory_time: float = 10.0   # seconds to persist last known contact
@export var conflict_node_template: PackedScene
@export var navigation_region: NavigationRegion2D   # assign your ship navmesh region in the editor
var nav_map: RID
var active_conflicts := {}   # { conflict_id: conflict_node }

var detected_team0: Node
var detected_team1: Node
var playerTeam = 1

# Store intel by team: { target_id: { "intel": Node2D, "last_seen": float, "heading": Vector2, "speed": float } }
var intel_data := {0: {}, 1: {}}
@export var intel_node_template: PackedScene

var DETECTION_TYPES := {
	"radar": {
		"base_range": 48.0,
		"falloff": 1.0,
		"environment_factor": func(detector, target): return 1.0   # later: ECM, jamming, terrain masking
	},
	"sonar": {
		"base_range": 1.0,
		"falloff": 2.5,
		"environment_factor": func(detector, target): return 1.0   # later: depth, thermocline, noise
	},
	"aerial": {
		"base_range": 96.0,
		"falloff": 1.2,
		"environment_factor": func(detector, target): return 1.0   # later: altitude, cloud cover
	},
		"visual": {
		"base_range": 16.0,
		"falloff": 2.0,
		"environment_factor": func(detector, target): return 1.0   # later: night, weather, smoke, etc.
	}
}

signal new_detection(intel_contact, detecting_team)
signal detection_expired(intel_contact)
signal detector_scanned(detector, radius, dtype)


func _ready() -> void:
	detected_team0 = Node.new()
	detected_team0.name = "DetectedTeam0"
	add_child(detected_team0)

	detected_team1 = Node.new()
	detected_team1.name = "DetectedTeam1"
	add_child(detected_team1)
	if navigation_region:
		nav_map = navigation_region.get_navigation_map()

var counter :float= 0.0

func _process(delta: float) -> void:
	
	counter +=delta
	if counter >0.25:
		update_detections(counter)
		counter = 0

func add_other_detector(detector: Node2D):
	detectors.append(detector)
	
func remove_other_detector(detector: Node2D):
	detectors.erase(detector)

func update_detections(delta: float) -> void:
	var rng = RandomNumberGenerator.new()
	rng.randomize()
	var now = Time.get_ticks_msec() / 1000.0

	# Step 1: Try to detect
	for detector in detectors:

		for dtype in DETECTION_TYPES.keys():
			if detector.detection_capabilities.get(dtype, 0) < 0.1:
				continue
			var type_info = DETECTION_TYPES[dtype]
			var detector_strength = detector.detection_capabilities.get(dtype, 1)
			var base_range = type_info["base_range"]
			detector_scanned.emit(detector, base_range, dtype)
			var falloff = type_info["falloff"]
			for target in targets:
				if detector.team == target.team:
					continue

				var target_id = target.get_instance_id()

				# Loop over each detection type the detector support
				var dist = detector.global_position.distance_to(target.global_position)
				var env = type_info["environment_factor"].call(detector, target)
				var detectability = target.detectability_profile.get(dtype, 1.0)
				var max_range = base_range  * env
				if dist > max_range:
					continue
				var t = dist / max_range
				var probability = pow(1.0 - t, falloff)* detector_strength * detectability
				# Bonus for recent tracking
				if intel_data[detector.team].has(target_id):
					var last_seen = intel_data[detector.team][target_id]["last_seen"]
					if now - last_seen <= 1.0:
						probability += 0.5
				var chance = rng.randf()
				if chance < probability:
					var quality = probability-chance
					_register_detection(detector.team, target, dtype,quality)

	# Step 2: Update ghost drift + expire old intel
	_update_intel_positions(delta)
	_expire_old_intel()

	_update_conflicts(delta)

func _register_detection(team: int, target: Node, dtype: String, quality: float) -> void:
	var target_id = target.get_instance_id()
	var now = Time.get_ticks_msec() / 1000.0

	if target.team == team:
		return

	# If already tracked, refresh
	if intel_data[team].has(target_id):
		intel_data[team][target_id].update_from_target(target, now, dtype, quality)
		return

	# Otherwise create new contact
	# Radar minimum quality rule
	if dtype == "radar":
		quality = max(quality, 0.25)

	# Create new contact
	var newContact = IntelContact.new()
	newContact.last_seen = now
	newContact.heading = target.heading
	newContact.speed = target.speed
	newContact.power = target.estimate_power()
	newContact.last_confirmed_position = target.position
	newContact.fleet_id = str(target.get_instance_id())
	newContact.channels = { dtype: now }
	newContact.quality = quality
	newContact.is_live = true
	newContact.is_supply = target is supplyFleet

	if target.team != playerTeam:
		var intel = intel_node_template.instantiate()
		intel.set_live_state(true)
		intel.position = target.position
		intel.set_meta("target_id", target_id)
		intel.set_meta("type", target.name)
		intel.set_meta("intel_contact", true)
		intel.set_meta("team", team)
		newContact.intel_node = intel
		if team == 1:
			detected_team0.add_child(intel)
		else:
			pass

	new_detection.emit(newContact, team)

	# Populate ship intel immediately
	newContact._update_ship_intel(target, now, dtype, quality)

	intel_data[team][target_id] = newContact
	
func _update_intel_positions(delta: float) -> void:
	# Drift ghost contacts along last known heading
	var now = Time.get_ticks_msec() / 1000.0
	for team in [0, 1]:
		for entry in intel_data[team].values():
			var age = now - entry.last_seen
			var fade = clamp(1.0 - (age / memory_time), 0.0, 1.0)
			if age > 0.25:
				entry.is_live = false
				if entry.intel_node!=null:
					entry.intel_node.set_live_state(false)
					var drifted = entry.intel_node.global_position \
						+ entry.heading * entry.speed * delta * (1440.0/2000.0)
					entry.intel_node.global_position = _clamp_to_navmesh(drifted)
					entry.intel_node.add_trail_point(entry.intel_node.global_position)

func _expire_old_intel() -> void:
	var now = Time.get_ticks_msec() / 1000.0
	for team in [0, 1]:
		var to_remove := []
		for target_id in intel_data[team].keys():
			var entry = intel_data[team][target_id]
			if now - entry.last_seen > memory_time:
				if entry.intel_node:
					detection_expired.emit(entry)
					entry.intel_node.queue_free()
				to_remove.append(target_id)
		for id in to_remove:
			intel_data[team].erase(id)
			
func _update_conflicts(delta: float) -> void:
	var now = Time.get_ticks_msec() / 1000.0
	var proximity_threshold = 25.0   # tweakable distance for "nearby"

	# Only evaluate conflicts for playerTeam
	for detector in detectors:
		if detector.team != playerTeam:
			continue
		if detector is not mil_fleet:
			continue

		# Collect all valid nearby targets for this detector
		var nearby_targets: Array = []
		for target in targets:
			if target.team == playerTeam:
				continue

			var target_id = target.get_instance_id()
			if !intel_data[playerTeam].has(target_id):
				continue   # player not aware of target

			var dist = detector.position.distance_to(target.position)
			if dist <= proximity_threshold:
				nearby_targets.append(target)
			
			#if the detector is attacking and the target is the order target, immediately spawn an attack

		# If no nearby targets, remove any existing conflict for this detector
		var conflict_id = str(detector.get_instance_id())
		if nearby_targets.is_empty():
			if active_conflicts.has(conflict_id):
				active_conflicts[conflict_id].queue_free()
				active_conflicts.erase(conflict_id)
			continue

		# Spawn conflict if not already tracked
		if !active_conflicts.has(conflict_id):
			var conflict = conflict_node_template.instantiate()
			add_child(conflict)
			active_conflicts[conflict_id] = conflict

		var conflict = active_conflicts[conflict_id]

		# Position midpoint between detector and average of all targets
		var avg_pos = Vector2.ZERO
		for t in nearby_targets:
			avg_pos += t.position
		avg_pos /= nearby_targets.size()
		conflict.position = (detector.position + avg_pos) * 0.5

		# Ambush check: if ANY target hasn’t detected the detector, mark ambush
		for t in nearby_targets:
			if !intel_data[t.team].has(detector.get_instance_id()):
				conflict.ambushing = true
				break

		# Engagement side: compare detector speed vs fastest target
		var fastest_target_speed = 0.0
		var fastest_target_team = null
		for t in nearby_targets:
			if t.max_speed > fastest_target_speed:
				fastest_target_speed = t.max_speed
				fastest_target_team = t.team
		var engaging_side = detector.team if detector.max_speed > fastest_target_speed else fastest_target_team

		# Update conflict node properties
		conflict.engagingTeam = engaging_side
		conflict.distance = detector.position.distance_to(avg_pos)
		conflict.fleets = [detector] + nearby_targets

func add_fleet(fleet):
	detectors.append(fleet)
	targets.append(fleet)

func add_port(port):
	detectors.append(port)

func remove_fleet(fleet):
	detectors.erase(fleet)
	targets.erase(fleet) 

func _clamp_to_navmesh(point: Vector2) -> Vector2:
	if not nav_map.is_valid():
		return point
	return NavigationServer2D.map_get_closest_point(nav_map, point)
