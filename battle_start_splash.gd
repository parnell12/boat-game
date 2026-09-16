extends Control

var team1Ships
var team2Ships

@export var t1Text: RichTextLabel
@export var t2Text: RichTextLabel

@export var StartBattleButton: TextureButton
@export var autoResolveButton :TextureButton

func setup(fleets):
	var team1classes = {}
	var team2classes = {}
	for fleet in fleets:
		for ship in fleet.shipsIncluded:
			if fleet.team == 1:
				if team1classes.has(ship.shipClass):
					team1classes[ship.shipClass] +=1
				else:
					team1classes[ship.shipClass] =1
			else:
				if team2classes.has(ship.shipClass):
					team2classes[ship.shipClass] +=1
				else:
					team2classes[ship.shipClass] =1
		
	var t1text = ""
	var t2text = ""
	for key in team1classes.keys():
		t1text += str(team1classes[key])
		t1text +=  " " + key + "
		"
	for key in team2classes.keys():
		t2text += str(team2classes[key])
		t2text +=  " " + key + "
		"
	t1Text.text = t1text
	t2Text.text = t2text

func tester():
	print("test")
