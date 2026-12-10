class_name MyFunctions
extends RefCounted



static func findByClass(node: Node, className : Variant, result : Array) -> void:
	if is_instance_of(node, className):
		result.push_back(node)
	for child in node.get_children():
		findByClass(child, className, result)
