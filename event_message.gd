# event_message.gd
extends Resource
class_name EventMessage

@export var title: String
@export_multiline var body: String
@export var pause_game: bool = true
@export var button_text: String = "Acknowledge"
