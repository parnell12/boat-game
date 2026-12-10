extends Node

@onready var aa_shell = load("res://premade scenes/AA Shells/aa_shell.tscn")
var pool_size: int = 128   # global pool size

var _pool: Array = []
var _active: Array = []

func _ready() -> void:
	for i in pool_size:
		var shell = aa_shell.instantiate()
		shell.top_level = true
		shell.visible = false
		
		add_child(shell)
		shell.set_physics_process(false)
		shell.connect("exploded", Callable(self, "_recycle_shell").bind(shell))
		_pool.append(shell)

func get_shell() -> Node2D:
	if _pool.is_empty():
		# Optional: expand dynamically
		var shell = aa_shell.instantiate()
		shell.top_level = true
		add_child(shell)
		shell.set_physics_process(true)
		shell.connect("exploded", Callable(self, "_recycle_shell").bind(shell))
		return shell
	else:
		var shell = _pool.pop_back()
		_active.append(shell)
		shell.visible = true
		shell.set_physics_process(true)
		return shell

func _recycle_shell(shell: Node2D) -> void:
	shell.visible = false
	_active.erase(shell)
	_pool.append(shell)
	shell.set_physics_process(false)
