class_name Background
## Runs slow work on a thread so the window keeps drawing: `await Background.run(self, callable)`.

static func run(node: Node, work: Callable) -> Variant:
	var result := []
	var task := WorkerThreadPool.add_task(func(): result.append(work.call()))
	while not WorkerThreadPool.is_task_completed(task): await node.get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	return result[0]
