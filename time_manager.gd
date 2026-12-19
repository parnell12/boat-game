extends Node2D

var time:int #seconds
var date:int # days since june 10 1940
@export var day_night: CanvasModulate
@export var UIparent: Control
var timeText
var dateText

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	var t := Timer.new()
	t.wait_time = 1.0
	t.autostart = true
	t.timeout.connect(func(): WorldState.set_fact("days_passed", date))
	t.timeout.connect(func(): WorldState.set_fact("seconds_in_day", time))
	add_child(t)
	time = 0
	date =0
	timeText = UIparent.timeText
	dateText = UIparent.dateText
	pass # Replace with function body.
	
# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	time += delta * 1440  # 1 real second = 1 game minute

	# --- Handle day rollover ---
	if time >= 86400.0:
		var days_passed := int(time / 86400)
		time -= days_passed * 86400
		date += days_passed

	# --- Convert time to H:M:S ---
	var hours := int(time / 3600)
	var minutes := int((time % 3600) / 60)

	# --- Convert date offset to real calendar date ---
	var date_arr := date_from_offset(date)
	var y: int = date_arr[0]
	var m: int = date_arr[1]
	var d: int = date_arr[2]

	# --- Update UI labels ---
	timeText.text = "%02d:%02d" % [hours, minutes]
	var month_names := [
		"Jan", "Feb", "Mar", "Apr", "May", "Jun",
		"Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
	]
	dateText.text = "%02d-%s-%04d" % [d, month_names[m - 1], y]


	update_day_night_cycle(time, date, day_night)

func date_from_offset(offset_days: int) -> Array:
	var year := 1940
	var month := 6
	var day := 11

	day += offset_days

	while true:
		var dim := days_in_month(year, month)
		if day <= dim:
			break
		day -= dim
		month += 1
		if month > 12:
			month = 1
			year += 1

	return [year, month, day]


func days_in_month(year: int, month: int) -> int:
	match month:
		1, 3, 5, 7, 8, 10, 12:
			return 31
		4, 6, 9, 11:
			return 30
		2:
			return 29 if is_leap_year(year) else 28
	return 30


func is_leap_year(year: int) -> bool:
	return (year % 4 == 0 and year % 100 != 0) or (year % 400 == 0)

func update_day_night_cycle(time_seconds: int, days_since_june_10: int, canvas_modulate: CanvasModulate) -> void:
	# Normalize time to a 24-hour cycle
	var seconds_in_day := 86400
	var normalized_time = float(time_seconds % seconds_in_day) / float(seconds_in_day)

	# Estimate day of year (June 10 = day 161)
	var day_of_year := 161 + days_since_june_10
	if day_of_year > 365:
		day_of_year = day_of_year % 365

	# Calculate daylight duration (in fraction of day)
	# Peak at summer solstice (~June 21), trough at winter solstice (~Dec 21)
	var daylight_fraction := 0.5 + 0.2 * cos((day_of_year - 172) * PI * 2 / 365.0)
	var sunrise := 0.5 - daylight_fraction / 2.0
	var sunset := 0.5 + daylight_fraction / 2.0

	# Seasonal color temperature adjustment
	var season_factor := cos((day_of_year - 172) * PI * 2 / 365.0) # 1 in summer, -1 in winter
#	var warmth := 0.5 + 0.5 * season_factor # 1 in summer, 0 in winter

	# Define base colors
	var dawn_color := Color(0.6,0.6,0.6)
	var day_color := Color(1.0, 1.0, 1.0)
	var dusk_color := Color(0.6,0.6,0.6)
	var night_color := Color(0.25, 0.25, 0.25)

	# Determine which phase of the day we're in
	var color := Color()
	if normalized_time < sunrise:
		# Pre-dawn
		var t = normalized_time / sunrise
		color = night_color.lerp(dawn_color, t)
	elif normalized_time < 0.5:
		# Morning
		var t = (normalized_time - sunrise) / (0.5 - sunrise)
		color = dawn_color.lerp(day_color, t)
	elif normalized_time < sunset:
		# Afternoon
		var t = (normalized_time - 0.5) / (sunset - 0.5)
		color = day_color.lerp(dusk_color, t)
	else:
		# Evening to night
		var t = (normalized_time - sunset) / (1.0 - sunset)
		color = dusk_color.lerp(night_color, t)

	# Apply the color to the CanvasModulate node
	canvas_modulate.color = color
	
