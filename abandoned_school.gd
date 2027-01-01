@tool
extends Node3D

enum CollisionMode {
	TRIMESH_EXACT,      # StaticBody3D + ConcavePolygonShape3D (best for rooms/buildings/terrain)
	CONVEX_SINGLE,      # StaticBody3D + ConvexPolygonShape3D (fast for props/drones/crates)
	CONVEX_DECOMPOSED,  # StaticBody3D + multiple convex hulls (better for hollow/curved props)
	BOX_BOUNDS          # StaticBody3D + BoxShape3D from AABB (lightest for mobile/low-end)
}

@export var target_root: NodePath = NodePath(".")
@export var collision_mode: CollisionMode = CollisionMode.TRIMESH_EXACT
@export var clear_existing_generated: bool = true
@export var collision_layer: int = 1
@export var collision_mask: int = 1
@export var generated_group_name: String = "sketchfab_auto_collision"
@export var generate_now: bool = false:
	set(value):
		if value:
			generate_now = false
			run_generation()

func run_generation() -> void:
	var root := get_node_or_null(target_root) as Node
	if root == null:
		root = self

	var created_count := 0
	var cleared_count := 0

	if clear_existing_generated:
		cleared_count = _remove_existing_collisions(root)

	var mesh_instances: Array[MeshInstance3D] = []
	_collect_mesh_instances(root, mesh_instances)

	for mi in mesh_instances:
		if mi.mesh == null:
			continue
		if _is_generated_collision(mi):
			continue

		var body := _create_collision_body_for_mesh(mi)
		if body == null:
			continue

		_attach_body_preserving_world_transform(mi, body)
		created_count += 1

	if Engine.is_editor_hint():
		var scene_root := get_tree().edited_scene_root if get_tree() != null else self
		_set_owner_recursive(root, scene_root)

	print("[SketchfabCollisionGen] Cleared: ", cleared_count, " | Created: ", created_count)

func _collect_mesh_instances(node: Node, out: Array[MeshInstance3D]) -> void:
	for child in node.get_children():
		if child is MeshInstance3D:
			out.append(child as MeshInstance3D)
		_collect_mesh_instances(child, out)

func _is_generated_collision(node: Node) -> bool:
	return node.is_in_group(generated_group_name) or node.name.begins_with("ColBody_")

func _remove_existing_collisions(root: Node) -> int:
	var to_remove: Array[Node] = []
	_collect_generated_bodies(root, to_remove)
	for n in to_remove:
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.queue_free()
	return to_remove.size()

func _collect_generated_bodies(node: Node, out: Array[Node]) -> void:
	for child in node.get_children():
		if _is_generated_collision(child):
			out.append(child)
		else:
			_collect_generated_bodies(child, out)

func _create_collision_body_for_mesh(mi: MeshInstance3D) -> StaticBody3D:
	var mesh := mi.mesh
	var body := StaticBody3D.new()
	body.name = "ColBody_%s" % mi.name
	body.collision_layer = collision_layer
	body.collision_mask = collision_mask
	body.add_to_group(generated_group_name)

	match collision_mode:
		CollisionMode.TRIMESH_EXACT:
			var shape := mesh.create_trimesh_shape()
			if shape == null:
				body.free()
				return null
			var cs := CollisionShape3D.new()
			cs.name = "ColShape_%s" % mi.name
			cs.shape = shape
			body.add_child(cs)

		CollisionMode.CONVEX_SINGLE:
			var shape := mesh.create_convex_shape(true, false)
			if shape == null:
				body.free()
				return null
			var cs := CollisionShape3D.new()
			cs.name = "ColShape_%s" % mi.name
			cs.shape = shape
			body.add_child(cs)

		CollisionMode.CONVEX_DECOMPOSED:
			var settings := MeshConvexDecompositionSettings.new()
			settings.max_convex_hulls = 16
			settings.max_num_vertices_per_convex_hull = 32
			var hulls: Array = mesh.convex_decompose(settings)
			if hulls.is_empty():
				body.free()
				return null
			for i in range(hulls.size()):
				var hull_mesh := hulls[i] as Mesh
				if hull_mesh == null:
					continue
				var hull_shape := ConvexPolygonShape3D.new()
				hull_shape.points = hull_mesh.get_faces()
				var cs := CollisionShape3D.new()
				cs.name = "ColHull_%s_%02d" % [mi.name, i]
				cs.shape = hull_shape
				body.add_child(cs)

		CollisionMode.BOX_BOUNDS:
			var aabb := mesh.get_aabb()
			var box := BoxShape3D.new()
			box.size = aabb.size.max(Vector3(0.01, 0.01, 0.01))
			var cs := CollisionShape3D.new()
			cs.name = "ColBox_%s" % mi.name
			cs.shape = box
			cs.position = aabb.get_center()
			body.add_child(cs)

	return body

func _attach_body_preserving_world_transform(mi: MeshInstance3D, body: StaticBody3D) -> void:
	var target_parent := mi.get_parent()
	if target_parent == null:
		target_parent = self
	var world_xf := mi.global_transform
	target_parent.add_child(body)
	body.global_transform = world_xf

func _set_owner_recursive(node: Node, owner_node: Node) -> void:
	if owner_node == null:
		return
	for child in node.get_children():
		if child.owner == null and child != owner_node:
			child.owner = owner_node
		_set_owner_recursive(child, owner_node)
