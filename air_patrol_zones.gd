extends Node2D

@onready var ui_popup = $PatrolPopup  # a Control node you create
var airstrips = []  # reference to the airstrip nodes

var _selected_zone_id: int = -1
var _selected_zone: Node = null
var active_orders = []
var _currently_highlighted_zone: Node = null

var repeat_intervals

signal air_recon_order_created(patrolOrder)

var playerTeam

func _ready():
	for zone in get_tree().get_nodes_in_group("air_patrol_zones"):
		zone.connect("zone_clicked", Callable(self, "_on_zone_clicked"))
	airstrips = get_tree().get_nodes_in_group("airstrips")
	playerTeam = get_tree().current_scene.get_node("%DetectionManager").playerTeam

func _show_popup_for_zone(zone):
	ui_popup.visible = true
	ui_popup.get_node("Label").text = zone.zone_name
	# set default values in popup controls
	# show range circle from airstrip for visual feedback
	#TODO _draw_range_from_airstrip()

func _on_confirm_pressed():
	var order = PatrolOrder.new()
	order.zone = _selected_zone
	order.zone_id = _selected_zone.zone_id
	order.zone_center = _selected_zone.centrepoint
	order.loiter_time = 15*24
	order.loiter_radius = _selected_zone.loiter_radius
	order.frequency = ui_popup.get_child(0).get_node("Repeat").selected
	_hide_all_outlines()
	_selected_zone.hide_highlight()
	_currently_highlighted_zone = null
	process_mode = Node.PROCESS_MODE_DISABLED
	for airstrip in airstrips:
		if airstrip.ControllingTeam != playerTeam:
			continue
		if airstrip.request_patrol(order):
			active_orders.append(order)
			air_recon_order_created.emit(order)
			ui_popup.visible = false
			return


func _find_zone_by_id(zone_id: int) -> Area2D:
	for zone in get_tree().get_nodes_in_group("air_patrol_zones"):
		if zone.zone_id == zone_id:
			return zone
	return null

func _on_order_frequency_changed(order, new_frequency: int) -> void:
	print("zones parent cancelling")
	for airstrip in airstrips:
		airstrip.cancel_patrol(order)
	order.frequency = new_frequency
	order.is_cancelled = false
	for airstrip in airstrips:
		if airstrip.ControllingTeam != playerTeam:
			continue
		airstrip.request_patrol(order)
		break

func order_cancelled(order):
	for airstrip in airstrips:
		airstrip.cancel_patrol(order)
		order.is_cancelled = true

func _hide_all_outlines() -> void:
	for zone in get_tree().get_nodes_in_group("air_patrol_zones"):
		zone.hide_outline()

func _on_zone_clicked(zone_id):
	_selected_zone = _find_zone_by_id(zone_id)
	_selected_zone_id = zone_id
	_selected_zone.show_highlight()
	_currently_highlighted_zone = _selected_zone
	ui_popup.visible = true

func _on_order_info_pressed(order) -> void:
	if _currently_highlighted_zone and is_instance_valid(_currently_highlighted_zone):
		_currently_highlighted_zone.hide_highlight()
	var zone = _find_zone_by_id(order.zone_id)
	if zone:
		if _currently_highlighted_zone != zone:
			zone.show_highlight()
			_currently_highlighted_zone = zone
		else: 
			zone.hide_highlight()
			_currently_highlighted_zone = null
			
func _on_new_flight_button_pressed(toggledOn) -> void:
	for zone in get_tree().get_nodes_in_group("air_patrol_zones"):
		if toggledOn:
			zone.show_outline()
			visible = true
		else:
			visible = false
			zone.hide_outline()
