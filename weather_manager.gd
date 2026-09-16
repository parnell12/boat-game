extends CanvasLayer

"""@export var fog_overlay : ColorRect
var fog_material 

# Parameters
var fog_enabled := false
var fog_alpha := 0.0
var fog_target_alpha := 0.0
var fog_color := Color(0.8, 0.8, 0.85) # Slightly bluish-gray
var fog_change_speed := 0.1 # Alpha change per second

func _ready():
	fog_material = fog_overlay.material
	
func _process(delta: float) -> void:
	# Smoothly interpolate fog alpha
	if abs(fog_alpha - fog_target_alpha) > 0.01:
		fog_alpha = lerp(fog_alpha, fog_target_alpha, fog_change_speed * delta)
		fog_overlay.color = Color(fog_overlay.color,fog_alpha)
	var seconds_in_day := 1440
	if (Time.get_ticks_msec() / 1000) % seconds_in_day == 250:
		maybe_trigger_fog(50,RandomNumberGenerator.new())
	fog_material.set_shader_parameter("time", Time.get_ticks_msec() / 10000.0)


func maybe_trigger_fog(day_of_year: int, rng: RandomNumberGenerator) -> void:
	# Example: 10% chance of fog each morning
	if not fog_enabled and is_morning() and rng.randf() < seasonal_fog_chance(day_of_year):
		enable_fog(true)
	elif fog_enabled and is_afternoon():
		enable_fog(false)

func enable_fog(enable: bool) -> void:
	fog_enabled = enable
	fog_target_alpha = 0.4 if enable else 0.0

func is_morning() -> bool:
	var seconds_in_day := 1440
	var t := float((Time.get_ticks_msec() / 1000) % seconds_in_day) / float(seconds_in_day)
	return t > 0.2 and t < 0.35

func is_afternoon() -> bool:
	var seconds_in_day := 1440
	var t :=  float((Time.get_ticks_msec() / 1000) % seconds_in_day) / float(seconds_in_day)
	return t > 0.5

func seasonal_fog_chance(day_of_year: int) -> float:
	# More fog in autumn and spring
	return 0.1 + 0.1 * sin((day_of_year - 80) * PI * 2 / 365.0)"""
