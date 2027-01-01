extends CanvasLayer

@export var default_ip: String = "127.0.0.1"
@export var default_port: int = 8910
@export var discovery_port: int = 8911
@export var game_title: String = "LAN TACTICAL"
@export var studio_tag: String = "ARICCO DANI STUDIOS"
@export var preview_camera_path: NodePath
@export var orbit_radius: float = 28.0
@export var orbit_height: float = 12.0
@export var orbit_speed: float = 0.14

var host_btn: Button
var join_btn: Button
var ip_input: LineEdit
var port_input: LineEdit
var name_input: LineEdit
var status_label: Label
var menu_root: Control
var _preview_cam: Camera3D
var _orbit_angle: float = 0.0

var _is_hosting: bool = false
var _pending_join: bool = false
var _discovered_ip: String = ""
var _discovered_port: int = 0
var _beacon_timer: float = 0.0

var _udp_server: PacketPeerUDP
var _udp_client: PacketPeerUDP

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	_preview_cam = get_node_or_null(preview_camera_path) as Camera3D
	if _preview_cam == null:
		_preview_cam = _find_any_camera3d()

	_bind_or_build_ui()
	_apply_tactical_theme()
	_start_discovery_listener()
	_update_status("READY • AUTO-LAN ON PORT %d" % default_port, Color(0.65, 0.85, 1.0))

func _exit_tree() -> void:
	_stop_discovery_sockets()

func _process(delta: float) -> void:
	if _preview_cam != null and _preview_cam.current and _is_menu_visible():
		_orbit_angle += orbit_speed * delta
		var pos := Vector3(
			cos(_orbit_angle) * orbit_radius,
			orbit_height,
			sin(_orbit_angle) * orbit_radius
		)
		_preview_cam.global_position = pos
		_preview_cam.look_at(Vector3(0.0, 2.0, 0.0), Vector3.UP)

	if _is_hosting:
		_beacon_timer -= delta
		if _beacon_timer <= 0.0:
			_beacon_timer = 0.65
			_send_host_beacon()

	_poll_discovery_beacons()

func _start_discovery_listener() -> void:
	_stop_discovery_sockets()
	_udp_client = PacketPeerUDP.new()
	_udp_client.set_broadcast_enabled(true)
	if _udp_client.bind(discovery_port) != OK:
		_udp_client = null

func _start_host_beacon() -> void:
	_stop_discovery_sockets()
	_udp_server = PacketPeerUDP.new()
	_udp_server.set_broadcast_enabled(true)
	_udp_server.set_dest_address("255.255.255.255", discovery_port)
	_beacon_timer = 0.0

func _stop_discovery_sockets() -> void:
	if _udp_server != null:
		_udp_server.close()
		_udp_server = null
	if _udp_client != null:
		_udp_client.close()
		_udp_client = null

func _send_host_beacon() -> void:
	if _udp_server == null:
		return
	var port := _read_port()
	var payload := "ARICCO_LAN|%d" % port
	_udp_server.put_packet(payload.to_utf8_buffer())

func _poll_discovery_beacons() -> void:
	if _udp_client == null or _is_hosting:
		return
	while _udp_client.get_available_packet_count() > 0:
		var pkt := _udp_client.get_packet()
		var sender_ip := _udp_client.get_packet_ip()
		var text := pkt.get_string_from_utf8().strip_edges()
		if text.begins_with("ARICCO_LAN|"):
			var parts := text.split("|")
			var found_port := default_port
			if parts.size() >= 2 and parts[1].is_valid_int():
				found_port = clampi(int(parts[1]), 1024, 65535)
			if sender_ip != "":
				_discovered_ip = sender_ip
				_discovered_port = found_port
				if ip_input != null:
					ip_input.text = _discovered_ip
				if _pending_join:
					_pending_join = false
					_connect_to_host(_discovered_ip, _discovered_port)

func _is_menu_visible() -> bool:
	if menu_root != null:
		return menu_root.visible
	return visible

func _set_menu_visible(v: bool) -> void:
	if menu_root != null:
		menu_root.visible = v
	visible = v

func _find_any_camera3d() -> Camera3D:
	var root := get_tree().current_scene
	if root == null:
		return null
	return _search_cam(root)

func _search_cam(node: Node) -> Camera3D:
	if node is Camera3D:
		return node as Camera3D
	for child in node.get_children():
		var found := _search_cam(child)
		if found != null:
			return found
	return null

func _bind_or_build_ui() -> void:
	menu_root = find_child("VBoxContainer", true, false) as Control
	host_btn = get_node_or_null("VBoxContainer/HostButton") as Button
	if host_btn == null:
		host_btn = find_child("*Host*", true, false) as Button
	join_btn = get_node_or_null("VBoxContainer/JoinButton") as Button
	if join_btn == null:
		join_btn = find_child("*Join*", true, false) as Button
	ip_input = get_node_or_null("VBoxContainer/IPInput") as LineEdit
	if ip_input == null:
		ip_input = find_child("*IP*", true, false) as LineEdit
	port_input = get_node_or_null("VBoxContainer/PortInput") as LineEdit
	if port_input == null:
		port_input = find_child("*Port*", true, false) as LineEdit
	name_input = get_node_or_null("VBoxContainer/NameInput") as LineEdit
	if name_input == null:
		name_input = find_child("*Name*", true, false) as LineEdit
	status_label = get_node_or_null("VBoxContainer/StatusLabel") as Label
	if status_label == null:
		status_label = find_child("*Status*", true, false) as Label

	if host_btn == null or join_btn == null:
		_build_fallback_menu()

	# Hide manual IP entry so players never have to type an IP.
	if ip_input != null:
		ip_input.visible = false
		ip_input.text = default_ip
	if port_input != null and port_input.text.strip_edges() == "":
		port_input.text = str(default_port)

	if host_btn != null and not host_btn.pressed.is_connected(_on_host_pressed):
		host_btn.pressed.connect(_on_host_pressed)
	if join_btn != null and not join_btn.pressed.is_connected(_on_join_pressed):
		join_btn.pressed.connect(_on_join_pressed)

func _build_fallback_menu() -> void:
	var holder := Control.new()
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(holder)
	menu_root = holder

	var backdrop := ColorRect.new()
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.05, 0.08, 0.14, 0.58)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(backdrop)

	var card := PanelContainer.new()
	card.set_anchors_preset(Control.PRESET_CENTER)
	card.custom_minimum_size = Vector2(420, 0)
	card.position = Vector2(-210, -190)
	holder.add_child(card)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_bottom", 22)
	card.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	margin.add_child(vbox)

	var tag := Label.new()
	tag.text = studio_tag
	tag.add_theme_color_override("font_color", Color(0.45, 0.72, 1.0))
	vbox.add_child(tag)

	var title := Label.new()
	title.text = game_title
	title.add_theme_font_size_override("font_size", 32)
	vbox.add_child(title)

	name_input = LineEdit.new()
	name_input.placeholder_text = "Callsign (optional)"
	vbox.add_child(name_input)

	port_input = LineEdit.new()
	port_input.text = str(default_port)
	port_input.placeholder_text = "Port"
	vbox.add_child(port_input)

	host_btn = Button.new()
	host_btn.text = "HOST LAN MATCH"
	vbox.add_child(host_btn)

	join_btn = Button.new()
	join_btn.text = "AUTO-JOIN LAN"
	vbox.add_child(join_btn)

	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(status_label)

func _apply_tactical_theme() -> void:
	var panel_sb := StyleBoxFlat.new()
	panel_sb.bg_color = Color(0.08, 0.11, 0.17, 0.88)
	panel_sb.border_color = Color(0.24, 0.52, 0.96, 0.75)
	panel_sb.set_border_width_all(2)
	panel_sb.set_corner_radius_all(0)
	panel_sb.shadow_color = Color(0, 0, 0, 0.45)
	panel_sb.shadow_size = 10

	for child in get_children():
		if child is PanelContainer:
			(child as PanelContainer).add_theme_stylebox_override("panel", panel_sb)
		elif child is Control:
			for sub in child.get_children():
				if sub is PanelContainer:
					(sub as PanelContainer).add_theme_stylebox_override("panel", panel_sb)

	_style_minecraft_buttons()

func _style_minecraft_buttons() -> void:
	var btns: Array[Button] = []
	if host_btn != null:
		btns.append(host_btn)
	if join_btn != null:
		btns.append(join_btn)

	for b in btns:
		b.custom_minimum_size = Vector2(360, 58)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 24)
		b.add_theme_color_override("font_color", Color(0.98, 0.98, 0.98))
		b.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.45))
		b.add_theme_color_override("font_pressed_color", Color(0.92, 0.92, 0.92))
		b.add_theme_color_override("font_outline_color", Color(0.08, 0.08, 0.08))
		b.add_theme_constant_override("outline_size", 4)

		b.add_theme_stylebox_override("normal", _mc_btn_style(Color(0.42, 0.42, 0.44), 4))
		b.add_theme_stylebox_override("hover", _mc_btn_style(Color(0.48, 0.54, 0.66), 4))
		b.add_theme_stylebox_override("pressed", _mc_btn_style(Color(0.28, 0.28, 0.30), 2))

func _mc_btn_style(bg: Color, bottom_lip: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(0)
	sb.border_width_left = 3
	sb.border_width_right = 3
	sb.border_width_top = 3
	sb.border_width_bottom = bottom_lip
	sb.border_color = Color(0.07, 0.07, 0.08)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	return sb

func _on_host_pressed() -> void:
	var port := _read_port()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port)
	if err != OK:
		_update_status("HOST FAILED (%d)" % err, Color(1.0, 0.35, 0.35))
		return
	multiplayer.multiplayer_peer = peer
	_is_hosting = true
	_pending_join = false
	_start_host_beacon()
	_send_host_beacon()
	_apply_callsign_to_scene()
	print("HOST OK: port %d" % port)
	_update_status("HOST OK: port %d — BROADCASTING LAN" % port, Color(0.32, 0.92, 0.55))
	_set_menu_visible(false)

func _on_join_pressed() -> void:
	var port := _read_port()
	if _discovered_ip != "":
		_connect_to_host(_discovered_ip, _discovered_port if _discovered_port > 0 else port)
		return

	_pending_join = true
	_update_status("SCANNING LAN FOR HOST...", Color(0.98, 0.78, 0.25))
	await get_tree().create_timer(1.2).timeout
	if _pending_join and multiplayer.multiplayer_peer == null:
		_pending_join = false
		_connect_to_host(default_ip, port)

func _connect_to_host(ip: String, port: int) -> void:
	if multiplayer.multiplayer_peer != null:
		return
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip, port)
	if err != OK:
		_update_status("JOIN FAILED (%d)" % err, Color(1.0, 0.35, 0.35))
		return
	multiplayer.multiplayer_peer = peer
	_apply_callsign_to_scene()
	print("Joining %s:%d..." % [ip, port])
	_update_status("CONNECTING TO %s:%d..." % [ip, port], Color(0.98, 0.78, 0.25))
	if not multiplayer.connected_to_server.is_connected(_on_connected):
		multiplayer.connected_to_server.connect(_on_connected)

func _on_connected() -> void:
	print("JOIN OK: connected to host")
	_set_menu_visible(false)

func _apply_callsign_to_scene() -> void:
	if name_input == null:
		return
	var callsign := name_input.text.strip_edges()
	if callsign == "":
		return
	var root := get_tree().current_scene
	if root != null and "player_name" in root:
		root.set("player_name", callsign)

func _read_port() -> int:
	if port_input == null:
		return default_port
	var raw := port_input.text.strip_edges()
	if raw.is_valid_int():
		return clampi(int(raw), 1024, 65535)
	return default_port

func _update_status(msg: String, color: Color) -> void:
	if status_label == null:
		return
	status_label.text = msg
	status_label.add_theme_color_override("font_color", color)
