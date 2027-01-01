extends Node3D

@export var player_scene: PackedScene
@export var port: int = 8910
@export var max_clients: int = 8

@onready var players_root: Node3D = $Players
@onready var hud: CanvasLayer = $HUD
@onready var ip_input: LineEdit = $HUD/VBoxContainer/IPInput
@onready var status_label: Label = _find_status_label()

var peer: ENetMultiplayerPeer

func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

func host_game() -> void:
	_close_peer()
	peer = ENetMultiplayerPeer.new()
	var err := peer.create_server(port, max_clients)
	if err != OK:
		_fail("ERR_HOST", "Host failed on port %d (err %d)" % [port, err])
		return
	multiplayer.multiplayer_peer = peer
	_set_status("HOST OK: port %d" % port)
	if hud:
		hud.visible = false
	_spawn_player(1)

func join_game(ip: String = "") -> void:
	var target := ip.strip_edges()
	if target == "" and ip_input != null:
		target = ip_input.text.strip_edges()
	if target == "":
		target = "127.0.0.1"

	_close_peer()
	peer = ENetMultiplayerPeer.new()
	var err := peer.create_client(target, port)
	if err != OK:
		_fail("ERR_JOIN_INIT", "Join init failed for %s:%d (err %d)" % [target, port, err])
		return
	multiplayer.multiplayer_peer = peer
	_set_status("Joining %s:%d..." % [target, port])

func _on_connected_to_server() -> void:
	_set_status("JOIN OK: connected to host")
	if hud:
		hud.visible = false

func _on_connection_failed() -> void:
	_close_peer()
	_fail("ERR_JOIN_FAIL", "Could not connect to host on port %d" % port)

func _on_server_disconnected() -> void:
	_close_peer()
	if hud:
		hud.visible = true
	_fail("ERR_HOST_LOST", "Host disconnected")

func _on_peer_connected(id: int) -> void:
	if multiplayer.is_server():
		_spawn_player(id)

func _on_peer_disconnected(id: int) -> void:
	if players_root == null:
		return
	var p := players_root.get_node_or_null(str(id))
	if p != null:
		p.queue_free()

func _spawn_player(id: int) -> void:
	if player_scene == null or players_root == null:
		_fail("ERR_SETUP", "Missing player_scene or Players node")
		return
	if players_root.has_node(str(id)):
		return
	var p := player_scene.instantiate() as Node3D
	p.name = str(id)
	p.set_multiplayer_authority(id)
	p.position = Vector3(float(id % 4) * 2.5, 2.0, 0.0)
	players_root.add_child(p, true)

func _close_peer() -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	peer = null

func _find_status_label() -> Label:
	var found := find_child("*Status*", true, false)
	if found is Label:
		return found as Label
	return null

func _set_status(msg: String) -> void:
	print(msg)
	if status_label:
		status_label.text = msg

func _fail(code: String, msg: String) -> void:
	var full := "[%s] %s" % [code, msg]
	push_error(full)
	_set_status(full)
