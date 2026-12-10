extends VBoxContainer
@export var shipName: RichTextLabel
@export var shipClass: RichTextLabel
@export var shipImg: TextureRect
@export var shipFlag: TextureRect
var selected: bool

func setup(ship: Ship, friendly:bool):
	shipName.text = ship.name
	shipClass.text = ship.shipClass
	shipImg.texture = ship.shipSideDrawing
	if !friendly:
		get_child(1).visible = false

func setup_group(ships: Array, friendly: bool,onscreen:bool):
	shipName.text = str(ships.size())+ "ships"
	var classString = ""
	var classes = {}
	for nextClass in ships.map(func(element):return element.shipClass):
		if classes.has(nextClass):
			classes[nextClass] +=1
		else:
			classes[nextClass] = 1
	for groupedClass in classes.keys():
		classString += str(classes[groupedClass]) +" "+ groupedClass
	
	shipClass.text = classString
	shipImg.texture = ships[0].shipSideDrawing
	if !onscreen:
		get_child(1).visible = false
	if !friendly:
		get_child(1).visible = false

func on_ship_selected():
	pass
	#TODO maybe higlight around the flag
