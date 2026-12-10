# OrderDispatcher.gd
class_name OrderDispatcher

static func dispatch(fleet, order: FleetOrder, delayed := false):
	if delayed:
		fleet.pending_orders.append(order)
	else:
		fleet.accept_order(order)
