extends Control
class_name NavyCommandPanel

## Assign this in the editor (drag your HighCommand node in),
## or fetch it another way in _ready() if it's an autoload/elsewhere.
var high_command: HighCommand

var reinforcement_costs:
	get:
		return high_command.reinforcement_costs
var benefit_costs:
	get:
		return high_command.benefit_costs
var benefit_labels:
	get:
		return high_command.benefit_labels

# The panel doesn't know which port / ShipCharacteristics resource to use
# for a purchase (that's game-specific), so it just requests and lets
# whatever owns that context handle the actual spend_on_* call.
signal reinforcement_requested(ship_type: String, team: int)
signal benefit_requested(benefit: String, team: int)

@export var points_label: Label 
@onready var objectives_list: VBoxContainer = %ObjectivesList
@onready var history_list: VBoxContainer = %HistoryList
@onready var reinforcements_list: VBoxContainer = %ReinforcementsList
@onready var benefits_list: VBoxContainer = %BenefitsList
@export var close_button: Button 

func _ready() -> void:
	visible = false
	close_button.pressed.connect(func(): hide())
	high_command = get_parent().get_parent().highCommand

	if high_command:
		high_command.points_changed.connect(_on_points_changed)
		high_command.goal_started.connect(_on_goal_started)
		high_command.goal_completed.connect(_on_goal_resolved)
		high_command.goal_failed.connect(_on_goal_resolved)
		high_command.goal_progress.connect(_on_goal_progress)

	_build_shop()
	_refresh_points()
	_refresh_objectives()
	_refresh_history()


func open_panel() -> void:
	show()
	_refresh_points()
	_refresh_objectives()
	_refresh_history()
	_update_shop_affordability()


func toggle_panel() -> void:
	if visible:
		hide()
	else:
		open_panel()


# ---------------- Points ----------------

func _on_points_changed(_new_total: int) -> void:
	_refresh_points()
	_update_shop_affordability()


func _refresh_points() -> void:
	if high_command:
		points_label.text = "Points: %d" % high_command.points


# ---------------- Objectives / missions ----------------

func _on_goal_started(_goal) -> void:
	_refresh_objectives()


func _on_goal_resolved(_goal) -> void:
	_refresh_objectives()
	_refresh_history()


func _on_goal_progress(_goal, _amount: float, _points_awarded: int) -> void:
	_refresh_objectives()


func _refresh_objectives() -> void:
	if not high_command:
		return
	for child in objectives_list.get_children():
		child.queue_free()

	var all_active := high_command.active_objectives + high_command.active_missions
	if all_active.is_empty():
		var empty_label := Label.new()
		empty_label.text = "No active objectives."
		empty_label.modulate = Color(1, 1, 1, 0.6)
		objectives_list.add_child(empty_label)
		return

	for goal in all_active:
		objectives_list.add_child(_build_goal_row(goal, false))


func _refresh_history() -> void:
	if not high_command:
		return
	for child in history_list.get_children():
		child.queue_free()

	if high_command.history.is_empty():
		var empty_label := Label.new()
		empty_label.text = "No past objectives yet."
		empty_label.modulate = Color(1, 1, 1, 0.6)
		history_list.add_child(empty_label)
		return

	# Most recent first.
	var recent := high_command.history.duplicate()
	recent.reverse()
	for goal in recent:
		history_list.add_child(_build_goal_row(goal, true))


func _build_goal_row(goal, is_history: bool) -> Control:
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 2)

	var header := HBoxContainer.new()
	var title := Label.new()
	title.text = goal.title
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	if is_history:
		var status := Label.new()
		status.text = goal.status.capitalize()
		status.modulate = Color.GREEN if goal.status == "completed" else Color.INDIAN_RED
		header.add_child(status)
	row.add_child(header)

	if goal.description != "":
		var desc := Label.new()
		desc.text = goal.description
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD
		desc.modulate = Color(1, 1, 1, 0.7)
		row.add_child(desc)

	if not is_history:
		if not goal.is_open_ended():
			var bar := ProgressBar.new()
			bar.max_value = goal.target_value
			bar.value = goal.progress
			bar.show_percentage = false
			row.add_child(bar)

			var progress_label := Label.new()
			progress_label.text = "%d / %d" % [int(goal.progress), int(goal.target_value)]
			progress_label.modulate = Color(1, 1, 1, 0.6)
			row.add_child(progress_label)
		else:
			var open_label := Label.new()
			open_label.text = "Ongoing — %d progress" % int(goal.progress)
			open_label.modulate = Color(1, 1, 1, 0.6)
			row.add_child(open_label)

	row.add_child(HSeparator.new())
	return row


# ---------------- Shop ----------------

func _build_shop() -> void:
	for ship_type in reinforcement_costs.keys():
		reinforcements_list.add_child(_build_shop_row(
			ship_type, reinforcement_costs[ship_type], true, ship_type
		))

	for benefit in benefit_costs.keys():
		var display: String = benefit_labels.get(benefit, benefit.capitalize())
		benefits_list.add_child(_build_shop_row(
			benefit, benefit_costs[benefit], false, display
		))


func _build_shop_row(key: String, cost: int, is_reinforcement: bool, display_name: String) -> Control:
	var row := HBoxContainer.new()
	row.name = "ShopRow_%s" % key

	var label := Label.new()
	label.text = display_name
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)

	var cost_label := Label.new()
	cost_label.text = "%d pts" % cost
	row.add_child(cost_label)

	var buy_button := Button.new()
	buy_button.text = "Buy"
	buy_button.name = "BuyButton"
	buy_button.set_meta("cost", cost)
	if is_reinforcement:
		buy_button.pressed.connect(_on_buy_reinforcement.bind(key))
	else:
		buy_button.pressed.connect(_on_buy_benefit.bind(key))
	row.add_child(buy_button)

	return row


func _update_shop_affordability() -> void:
	if not high_command:
		return
	for list in [reinforcements_list, benefits_list]:
		for row in list.get_children():
			var button := row.get_node_or_null("BuyButton") as Button
			if button:
				button.disabled = not high_command.can_afford(button.get_meta("cost"))


func _on_buy_reinforcement(ship_type: String) -> void:
	reinforcement_requested.emit(ship_type, 1)


func _on_buy_benefit(benefit: String) -> void:
	benefit_requested.emit(benefit, 1)
