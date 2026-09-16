extends Node
@onready var thisPlane: plane = get_parent().get_parent()
var destination

func _physics_process(delta: float) -> void:
	thisPlane.target_direction = (destination-thisPlane.global_position).angle()
	thisPlane.target_speed = thisPlane.cruise_speed
	thisPlane.target_altitude = thisPlane.cruise_altitude
	if(destination-thisPlane.global_position).length()<20:
		thisPlane.change_mission('circle_around')
		thisPlane.activeMission.set_new_point(thisPlane.global_position)
		thisPlane.squadron_coodinator.plane_reported_complete('report_to',thisPlane)
 
