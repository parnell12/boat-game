extends Control
class_name fleet_roster_line

@export var fleet_type_icons: Dictionary
@export var fleet: mil_fleet

var fleet_text: RichTextLabel
var admiral_text: RichTextLabel
var order_text: RichTextLabel 
var selected: TextureRect
#@onready var order_icon = 
func _ready():
	fleet_text = $VBoxContainer/HBoxContainer/VBoxContainer/Fleet_Name
	admiral_text = $VBoxContainer/HBoxContainer/VBoxContainer/Admiral_Name
	order_text = $VBoxContainer/HBoxContainer2/Order_Label
	selected = $Selected

func Setup(fleet, fleet_name, admiral_name, fleet_type):
	fleet.orderRecieved.connect(update)
	fleet.fleetSelected.connect(fleet_selected)
	fleet.tree_exiting.connect(_on_fleet_tree_exiting)

	fleet_text.text = fleet_name
	admiral_text.text = admiral_name
	if fleet.current_order != null:
		order_text.text = fleet.current_order.OrderType.keys()[fleet.current_order.type]
	else:
		order_text.text = "None"
	self.fleet = fleet
	
func _on_fleet_tree_exiting():
	if is_instance_valid(fleet) and fleet.is_queued_for_deletion():
		queue_free()	
	
func update(newOrderType):
	order_text.text = fleet.current_order.OrderType.keys()[fleet.current_order.type]
	
func _on_button_pressed() -> void: 
	fleet.set_selected(!fleet.isSelected)
	
func fleet_selected(fleet, is_selected):
	selected.visible = is_selected
	
