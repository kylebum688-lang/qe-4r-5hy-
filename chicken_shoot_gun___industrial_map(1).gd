extends Node3D
## Generates StaticBody3D collisions for imported Sketchfab .glb/.gltf meshes.
## Attach to the imported model root (or call apply_collision(root_node) from code).

@export var target_root_path: NodePath
@export var use_convex_for_small_props: bool = true
@export var small_prop_max_extent: float = 4.0
@export var collision_layer: int = 1
@export var collision_mask: int = 1
@export var auto_apply_on_ready: bool = true

func _ready() -> void:
	if auto_apply_on_ready:
		var root := get_node_or_null(target_root_path) as Node3D
		if root == null:
			root = self
		apply_collision(root)

func apply_collision(root: Node3D) -> int:
	if root == null:
		return 0
	var count: int = 0
	_walk_and_bake(root, count)
	return count

func _walk_and_bake(node: Node, count: int) -> void:
	for child in node.get_children():
		if child is MeshInstance3D:
			var mi := child as MeshInstance3D
			if mi.mesh != null and not _has_collision_sibling_or_parent(mi):
				_attach_static_collision(mi)
				count += 1
		_walk_and_bake(child, count)

func _has_collision_sibling_or_parent(mi: MeshInstance3D) -> bool:
	var p := mi.get_parent()
	if p is CollisionObject3D:
		return true
	if p != null:
		for c in p.get_children():
			if c is CollisionShape3D or c is StaticBody3D:
				return true
	for c in mi.get_children():
		if c is CollisionShape3D or c is StaticBody3D:
			return true
	return false

func _attach_static_collision(mi: MeshInstance3D) -> void:
	var mesh := mi.mesh
	var aabb := mesh.get_aabb()
	var max_dim: float = maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z))

	var shape: Shape3D = null
	if use_convex_for_small_props and max_dim <= small_prop_max_extent:
		shape = mesh.create_convex_shape(true, false)
	else:
		shape = mesh.create_trimesh_shape()

	if shape == null:
		return

	var body := StaticBody3D.new()
	body.name = mi.name + "_Col"
	body.collision_layer = collision_layer
	body.collision_mask = collision_mask

	var col := CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)

	# Keep exact local alignment with the MeshInstance3D
	body.transform = mi.transform
	var parent := mi.get_parent()
	if parent != null:
		parent.add_child(body)
