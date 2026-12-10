extends Control
class_name detections_roster_line

@export var fleet_type_icons: Dictionary
var detection

var detection_name: RichTextLabel
var ships_list: RichTextLabel
var location_text: RichTextLabel 
var selected: TextureRect
#@onready var order_icon = 
func _ready():
	detection_name = $VBoxContainer/HBoxContainer/VBoxContainer/Detection_Name
	location_text = $VBoxContainer/HBoxContainer/VBoxContainer/Position_Label
	ships_list = $VBoxContainer/HBoxContainer2/Ships_Label
	selected = $Selected

func Setup(detection, detectionName):
	detection.expired.connect(removed)
	detection.detectionSelected.connect(fleet_selected)
	detection_name.text = detectionName
	self.detection = detection
	
func removed(detection):
	queue_free()
	
func _on_button_pressed() -> void: 
	detection.set_selected(!detection.selected) # Replace with function body.
	
func fleet_selected(fleet, is_selected):
	selected.visible = is_selected
	
