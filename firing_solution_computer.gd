extends RefCounted

class_name firing_solution_computer

var range_table: Array #dicts of range, angle, time
var controlled_guns: Array # turrets 
var uncertainty_factor: float = 0.1  # 0 = perfect, 1 = max error
var target: ShipInfo
var firing_range
var gun_type

func load_range_table(filename: String) -> void:
	var file = FileAccess.open(filename, FileAccess.READ)
	if file == null:
		print("no firing table for ", filename)
		return
	var text = file.get_as_text()
	range_table = JSON.parse_string(text)
	firing_range = range_table[-1].range
	print(firing_range)
	file.close()

func assign_target(assigning_target: ShipInfo, _parentShip:Ship):
	#TODO assign uncertainty factor based on detection type and range 
	target = assigning_target
	uncertainty_factor = 0.3
	
func _on_shell_impacted(_position,_vector_to_target):
	#improve the uncertainty, maybe add a bit of interest (to promote ladderign type tactics) and juice later
	pass

func setup(gun_res, shell_res):
	load_range_table( "res://tables/firingtables/%s_%s.json" % [gun_res.resource_path.get_file(), shell_res.resource_path.get_file()])
	gun_type = gun_res
	#called when creating the ship



func compute_solution(computation_target:ShipInfo, ship: Node) -> Dictionary:
	var target_samples = computation_target.last5Positions
	var vel = estimate_target_velocity(target_samples)
	var last_sample = target_samples[0]
	var target_pos = last_sample[0]

	# Predict range
	var predicted = target_pos + vel * 5.0
	var rel_pos = predicted - ship.global_position
	var target_range = rel_pos.length()

	# Interpolate firing table
	var interp = interpolate_table(target_range)

	# Refine predicted position using interpolated time
	predicted = target_pos + vel * interp.time

	# --- Apply uncertainty ---
	if uncertainty_factor > 0.0:
		var radius = uncertainty_factor * 500.0
		predicted += random_point_in_circle(radius)

	var rel_vec = predicted - ship.global_position
	var rotation = rel_vec.angle()

	return {
		"rotation": rotation,
		"elevation": interp.elev,
		"time_to_impact": interp.time,
		"predicted_target": predicted
	}

func estimate_target_velocity(samples: Array) -> Vector2:
	if samples.size() < 2:
		return Vector2.ZERO
	var s1 = samples[0]
	var s2 = samples[1]
	var dt = float(s2[1] - s1[1])
	if dt <= 0:
		return Vector2.ZERO
	return (s2[0] - s1[0]) / dt

func interpolate_table(target_range: float) -> Dictionary:
	var lower_index = null
	var upper_index = null
	for i in range(range_table.size()):
		var d = range_table[i].range
		if d <= target_range:
			lower_index = i
		if d >= target_range and upper_index == null:
			upper_index = i
	if lower_index != null and upper_index != null and lower_index != upper_index:
		var lower_entry = range_table[lower_index]
		var upper_entry = range_table[upper_index]
		var t = (target_range - lower_entry.range) / float(upper_entry.range - lower_entry.range)
		return {
			"time": lerp(lower_entry.time, upper_entry.time, t),
			"elev": lerp(lower_entry.angle, upper_entry.angle, t)
		}
	elif lower_index != null:
		var e = range_table[lower_index]
		return {"time": e.time, "elev": e.angle}
	elif upper_index != null:
		var e = range_table[upper_index]
		return {"time": e.time, "elev": e.angle}
	return {"time": 0.0, "elev": 0.0}

func random_point_in_circle(radius: float) -> Vector2:
	var angle = randf() * TAU
	var r = sqrt(randf()) * radius
	return Vector2(cos(angle), sin(angle)) * r
