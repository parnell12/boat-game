# test_battle_log.gd — attach to a throwaway scene, or run from a button press
extends Node

func _ready() -> void:
	await get_tree().process_frame
	var viewer = get_parent() # adjust path to wherever you placed it
	var fake_log = [
		"HMS_Hood launches torpedo at Bismarck travel 4",
		"HMS_Hood hits Bismarck with MainGun for 45",
		"Bismarck depth‑charges U-99 for 12",
		"Torpedo from HMS_Hood misses Bismarck",
		"Prince_of_Wales intercepts torpedo aimed at Bismarck and takes 30",
		"Bismarck is sunk by torpedo",
		"Force_H retreats at tick 42",
		"Torpedo from HMS_Hood finds no valid target",
	]
	viewer.play_log(fake_log)
