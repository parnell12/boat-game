extends NinePatchRect

@export var max_fuel: float = 10000.0

@export_group("Thresholds")
@export var warn_fraction := 0.3
@export var critical_fraction := 0.1

@export_group("Colours")
@export var colour_ok := Color(0.35, 0.8, 0.4)
@export var colour_warn := Color(0.95, 0.75, 0.2)
@export var colour_critical := Color(0.9, 0.25, 0.2)
@export var colour_gain := Color(0.4, 0.8, 1.0)

@export_group("Smoothing")
@export var sample_interval := 0.5            # seconds between rate samples
@export var rate_smoothing := 0.35            # 0..1, higher = snappier rate readout
@export var bar_smoothing := 10.0             # higher = bar follows fuel faster

@onready var bar: ProgressBar = %FuelBar
@onready var rate_label: Label = %RateLabel
@onready var eta_label: Label = %EtaLabel

var _last_fuel := 0.0
var _sample_timer := 0.0
var _rate := 0.0                              # fuel per second, negative = draining


var player: Node

func _ready() -> void:
	player = get_tree().get_first_node_in_group("player_manager")
	if player == null:
		push_warning("FuelDisplay: no node in group 'player_manager'")
		set_process(false)
		return
	if "max_fuel" in player:
		max_fuel = player.max_fuel

	bar.min_value = 0.0
	bar.max_value = max_fuel
	bar.show_percentage = false
	bar.value = player.team_fuel
	_last_fuel = player.team_fuel
	_update_colour(player.team_fuel / max_fuel)


func _process(delta: float) -> void:
	var fuel: float = player.team_fuel

	# Smooth bar movement (the raw value jitters as fleets start/stop)
	bar.value = lerp(bar.value, fuel, clamp(bar_smoothing * delta, 0.0, 1.0))
	_update_colour(fuel / max_fuel)

	# Sample the rate of change at a fixed interval
	_sample_timer += delta
	if _sample_timer >= sample_interval:
		var instant_rate := (fuel - _last_fuel) / _sample_timer
		_rate = lerp(_rate, instant_rate, rate_smoothing)
		_last_fuel = fuel
		_sample_timer = 0.0
		_update_labels(fuel)


func _update_labels(fuel: float) -> void:
	# Rate readout
	if abs(_rate) < 0.05:
		rate_label.text = "±0/s"
		rate_label.modulate = Color.WHITE
	else:
		rate_label.text = "%+.1f/s" % _rate
		rate_label.modulate = colour_gain if _rate > 0.0 else colour_critical

	# Time until empty (only meaningful when draining)
	if _rate < -0.05:
		var secs := int(fuel / -_rate)
		eta_label.text = "%d:%02d" % [secs / 60, secs % 60]
	else:
		eta_label.text = "--:--"


func _update_colour(fraction: float) -> void:
	if fraction <= critical_fraction:
		bar.self_modulate = colour_critical
	elif fraction <= warn_fraction:
		bar.self_modulate = colour_warn
	else:
		bar.self_modulate = colour_ok
