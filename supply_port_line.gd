extends Panel

@export var portname : Control
@export var supply : Control
@export var supplyUse : Control
var my_port

func Setup(port):
	portname.text = port.name
	supply.text = str(port.supply)
	supplyUse.text = str(port.supply_per_tick*50.0, " /day")
	my_port = port
		
func _process(_delta: float) -> void:
	if self.visible and my_port != null:
		Setup(my_port)
