extends fleet_roster_line



func _ready():
	fleet_text = $Example_Fleet/VBoxContainer/HBoxContainer/VBoxContainer/Fleet_Name
	admiral_text = $Example_Fleet/VBoxContainer/HBoxContainer/VBoxContainer/Admiral_Name
	order_text = $Example_Fleet/VBoxContainer/HBoxContainer2/Order_Label
	selected = $Example_Fleet/Selected
