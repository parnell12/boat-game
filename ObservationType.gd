
class_name ObservationProfile
@export var type: ObservationType
@export var period: float #how often an update is provided in seconds 
@export var accuracy: float
@export var detectionRange: float
@export var applicable_to: Array # e.g. ["position", "bearing", "size"] -> what can be observed directly
enum ObservationType { VISUAL, RADAR, SONAR, LIGHT } # LIGHT means detect visually if the ship emits light (guns or searchlights)

var radar_angle_offset: float = 0.0

func get_next_radar_refresh_time(angle: float, current_time: float) -> float:
	# Normalize angle into [0, 2π)
	var normalized_angle = fmod(angle - radar_angle_offset, TAU)
	if normalized_angle < 0:
		normalized_angle += TAU
	# Fraction of sweep completed
	var fraction = normalized_angle / TAU
	var sweep_time = fraction * period
	# Find next occurrence relative to current_time
	var cycle_start = floor(current_time / period) * period
	return cycle_start + sweep_time if cycle_start + sweep_time <current_time else cycle_start + sweep_time*2 
