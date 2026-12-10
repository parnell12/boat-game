extends Panel

@export var fleetname : Control
@export var task : Control
@export var destination : Control
var my_fleet

func Setup(fleet):
	fleetname.text = str(fleet.name.right(5), " ", fleet.shipsIncluded.size(), " ",fleet.supplyCarried, "/", fleet.supplyCapacity)
	if fleet.mission == null or fleet.mission.type == "idle":
		task.text = "holding"
	else:
		task.text = fleet.mission.type
	if fleet.mission == null or fleet.mission.type == "idle":
		destination.text = "position"
	else:
		destination.text = fleet.mission.port.name
	my_fleet = fleet
		
func _process(_delta: float) -> void:
	if self.visible and my_fleet != null:
		Setup(my_fleet)
