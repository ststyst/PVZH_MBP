extends Node
## 局域网对战总线（autoload：LanBattle）。
##
## 三件事：
## 1. 发现：每个实例在 UDP 45790..45797 里挑一个空闲端口收广播，并把「我在找人」包广播到整段端口
##    （同一台机器开多个实例也能互相看见；TCP/UDP 端口空间独立，不和下面的对战端口冲突）。
## 2. 握手：每个实例在 TCP 45800..45811 里挑一个空闲端口监听；挑战方主动连过去，交换双方资料，
##    由**被挑战方**决定随机种子与 p/z 分边（同阵营时随机分边）。
## 3. 对局：同一条 TCP 连接上跑「长度前缀 + JSON」帧协议，转发命令、交换状态摘要、心跳测延迟。
##
## 对局采用「双端同引擎锁步」：两边用同一个随机种子跑同一个 BattleEngine，每条命令在两边各执行一次。
## UI 不用重写成纯视图；代价是双方内存里都有完整牌堆（局域网休闲对局可接受）。

signal peers_changed()
signal status_changed(text: String, is_error: bool)
signal match_ready(match_info: Dictionary)
signal match_rejected(reason: String)
signal opponent_lost(reason: String)
signal remote_command(action: String, payload: Dictionary)
signal latency_changed(milliseconds: int)
signal desync_detected(detail: String)
signal sync_state_changed(in_desync: bool)
signal lobby_closed()

enum Mode {
	IDLE,        ## 未进入大厅
	LOBBY,       ## 在大厅收广播、等挑战（同时开着 TCP 监听）
	CHALLENGING, ## 已发起挑战，等待对方接受
	MATCH,       ## 对局中
}

## 协议版本：引擎行为有破坏性变化时 +1（两端必须同版本才能联机）。
const PROTOCOL_VERSION: int = 2
const DISCOVERY_PORT_BASE: int = 45790
const DISCOVERY_PORT_COUNT: int = 8
const BATTLE_PORT_BASE: int = 45800
const BATTLE_PORT_COUNT: int = 12
const PRESENCE_INTERVAL_SECONDS: float = 1.0
const PEER_TIMEOUT_SECONDS: float = 4.0
const CHALLENGE_TIMEOUT_SECONDS: float = 6.0
const HEARTBEAT_INTERVAL_SECONDS: float = 1.0
const DISCONNECT_TIMEOUT_SECONDS: float = 8.0
const MAX_FRAME_BYTES: int = 512 * 1024
## 联机对局日志目录（每局一个文件，方便排查不同步）。
const LOG_DIR: String = "user://lan_logs"
## 联机设置文件（用户可编辑）：{"tcp_port": 0 或固定端口, "room_password": ""}
const SETTINGS_PATH: String = "user://lan_settings.json"

var _mode: int = Mode.IDLE
var _profile: Dictionary = {}
var _instance_id: String = ""
## 设置文件里指定的固定 TCP 端口（0 = 自动在 BATTLE_PORT_BASE..+COUNT 里挑空闲的）。
var _fixed_tcp_port: int = 0
## 房间口令（非空时，挑战方必须在 match_request 里带对的口令）。只在本机生效。
var _room_password: String = ""
## 本次挑战要发给对方的口令（手动连接时可填写；局域网自动挑战为空）。
var _challenge_password: String = ""
## 发现到的对手：key(实例 id) -> {id,name,ip,port,hero_id,hero_name,faction,allow_same,deck_name,deck_count,last_seen_msec}
var _peers: Dictionary = {}
var _peer_by_key: Dictionary = {}

var _udp: PacketPeerUDP = null
var _discovery_port: int = 0
var _presence_elapsed: float = 0.0

var _server: TCPServer = null
var _conn: StreamPeerTCP = null
var _battle_port: int = 0
## 我是被挑战方（握手时接受连接）。
var _is_server_peer: bool = false
var _connected: bool = false
var _conflict: bool = false
var _challenge_elapsed: float = 0.0
var _pending_target: Dictionary = {}
var _request_sent: bool = false

## 帧协议缓冲：先读 4 字节长度，再读体。
var _recv_expected: int = -1

var _match_info: Dictionary = {}
var _opponent_name: String = ""
var _last_rx_msec: int = 0
var _heartbeat_elapsed: float = 0.0
var _ping_sent_msec: int = 0
var _latency_ms: int = 0
var _applied_actions: int = 0
var _remote_hashes: Dictionary = {}
var _local_hashes: Dictionary = {}
## 战斗界面是否已挂上（挂上前收到的命令先排队，避免「计数了但没人执行」）。
var _battle_attached: bool = false
var _pending_commands: Array = []
## 当前是否处于「状态不一致」警告中（下次比对一致会自动恢复）。
var _desync_active: bool = false
## 当前对局日志文件（null 表示没在记录）。
var _log_file: FileAccess = null
var _log_path: String = ""

var _status_text: String = ""
var _status_is_error: bool = false


func _ready() -> void:
	set_process(true)
	load_settings()


# ----- 设置（固定端口 / 房间口令） -----

## 读取 user://lan_settings.json：tcp_port（0=自动）、room_password（留空=不带口令）。
## 文件不存在时会写一份默认值，方便用户拿着改。
func load_settings() -> void:
	_fixed_tcp_port = 0
	_room_password = ""
	if not FileAccess.file_exists(SETTINGS_PATH):
		_write_default_settings()
		return
	var file: FileAccess = FileAccess.open(SETTINGS_PATH, FileAccess.READ)
	if file == null:
		return
	var text: String = file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		push_warning("lan_settings.json 格式不对，已忽略。")
		return
	var data: Dictionary = parsed
	_fixed_tcp_port = clampi(int(data.get("tcp_port", 0)), 0, 65535)
	_room_password = str(data.get("room_password", "")).strip_edges()


func _write_default_settings() -> void:
	var file: FileAccess = FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({"tcp_port": 0, "room_password": ""}, "  "))
	file.close()


func get_settings_path() -> String:
	return SETTINGS_PATH


func get_fixed_tcp_port() -> int:
	return _fixed_tcp_port


func has_room_password() -> bool:
	return not _room_password.is_empty()


## 解析「IP[:端口][#口令]」；不带端口时用 BATTLE_PORT_BASE。返回 {} 表示格式不对。
static func parse_address(text: String) -> Dictionary:
	var raw: String = text.strip_edges()
	if raw.is_empty():
		return {}
	var password: String = ""
	var hash_index: int = raw.find("#")
	if hash_index >= 0:
		password = raw.substr(hash_index + 1).strip_edges()
		raw = raw.substr(0, hash_index).strip_edges()
	if raw.is_empty():
		return {}
	var host: String = raw
	var port: int = BATTLE_PORT_BASE
	var colon: int = raw.rfind(":")
	if colon > 0:
		var port_text: String = raw.substr(colon + 1).strip_edges()
		if port_text.is_valid_int():
			port = int(port_text)
			host = raw.substr(0, colon).strip_edges()
	if host.is_empty() or port <= 0 or port > 65535:
		return {}
	return {"ip": host, "port": port, "password": password}


func _process(delta: float) -> void:
	match _mode:
		Mode.LOBBY:
			_tick_discovery(delta)
			_expire_peers()
			_poll_lobby_server()
			_poll_connection()
		Mode.CHALLENGING:
			_tick_discovery(delta)
			_poll_lobby_server()
			_challenge_elapsed += delta
			if _challenge_elapsed > CHALLENGE_TIMEOUT_SECONDS:
				_abort_challenge("对方没有响应（超时）。")
				return
			_poll_connection()
			if _mode == Mode.CHALLENGING and _conn != null and not _request_sent \
					and _conn.get_status() == StreamPeerTCP.STATUS_CONNECTED:
				_request_sent = true
				_send_message(_build_match_request())
		Mode.MATCH:
			_poll_connection()
			if _mode == Mode.MATCH:
				_tick_match(delta)


# ----- 对外查询 -----

func is_lobby_active() -> bool:
	return _mode == Mode.LOBBY or _mode == Mode.CHALLENGING


func is_challenging() -> bool:
	return _mode == Mode.CHALLENGING


func is_in_match() -> bool:
	return _mode == Mode.MATCH


func get_peers() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for key: Variant in _peers.keys():
		result.append((_peers[key] as Dictionary).duplicate(true))
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("name", "")) < str(b.get("name", ""))
	)
	return result


func get_my_room() -> Dictionary:
	return {
		"ip": _local_ip_text(),
		"port": _battle_port,
		"discovery_port": _discovery_port,
		"fixed_port": _fixed_tcp_port > 0,
		"password_locked": has_room_password(),
		"settings_path": SETTINGS_PATH,
	}


func get_match_info() -> Dictionary:
	return _match_info.duplicate(true)


func get_latency_ms() -> int:
	return _latency_ms


func get_opponent_name() -> String:
	return _opponent_name


# ----- 大厅 -----

## 进入大厅：绑定发现端口 + 开 TCP 监听 + 开始广播。
## profile: {name, hero_id, faction, deck_id, deck_name, deck_count, deck_ids, allow_same}
func start_lobby(profile: Dictionary) -> Dictionary:
	close_all()
	if str(profile.get("name", "")).strip_edges().is_empty():
		return _fail("玩家名称为空。")
	if str(profile.get("hero_id", "")).strip_edges().is_empty():
		return _fail("请先选择牌组与英雄。")
	_profile = profile.duplicate(true)
	_instance_id = "%d-%d" % [Time.get_ticks_usec(), randi()]
	# UDP 发现端口
	_udp = PacketPeerUDP.new()
	var udp_port: int = 0
	for index: int in range(DISCOVERY_PORT_COUNT):
		var candidate: int = DISCOVERY_PORT_BASE + index
		if _udp.bind(candidate) == OK:
			udp_port = candidate
			break
	if udp_port == 0:
		_udp.close()
		_udp = null
		return _fail("发现端口 %d..%d 都被占用，无法搜索对手。" % [
			DISCOVERY_PORT_BASE, DISCOVERY_PORT_BASE + DISCOVERY_PORT_COUNT - 1,
		])
	_discovery_port = udp_port
	_udp.set_broadcast_enabled(true)
	# TCP 监听端口（别人来挑战我）：优先用设置里的固定端口，否则在端口段里挑空闲的。
	_server = TCPServer.new()
	var tcp_port: int = 0
	if _fixed_tcp_port > 0:
		if _server.listen(_fixed_tcp_port, "0.0.0.0") == OK:
			tcp_port = _fixed_tcp_port
		else:
			_server = null
			_close_sockets()
			return _fail("固定端口 %d 被占用（改 user://lan_settings.json 的 tcp_port，或改成 0 自动选）。" % _fixed_tcp_port)
	else:
		for index: int in range(BATTLE_PORT_COUNT):
			var candidate: int = BATTLE_PORT_BASE + index
			if _server.listen(candidate, "0.0.0.0") == OK:
				tcp_port = candidate
				break
	if tcp_port == 0:
		_close_sockets()
		return _fail("对战端口 %d..%d 都被占用。" % [
			BATTLE_PORT_BASE, BATTLE_PORT_BASE + BATTLE_PORT_COUNT - 1,
		])
	_battle_port = tcp_port
	_mode = Mode.LOBBY
	_presence_elapsed = PRESENCE_INTERVAL_SECONDS
	var port_note: String = "，固定端口" if _fixed_tcp_port > 0 else ""
	var password_note: String = "，需要口令" if has_room_password() else ""
	_set_status("正在搜索对手（本机房间 %s:%d%s%s）…" % [
		_local_ip_text(), _battle_port, port_note, password_note,
	], false)
	_emit_peers_changed()
	return {"ok": true, "message": "已进入大厅。", "port": _battle_port, "discovery_port": _discovery_port}


func stop_lobby() -> void:
	if _mode == Mode.MATCH:
		return
	close_all()
	lobby_closed.emit()


func update_profile(profile: Dictionary) -> void:
	_profile.merge(profile, true)
	_presence_elapsed = PRESENCE_INTERVAL_SECONDS


## 向大厅列表里的对手发起挑战（局域网自动发现）。
func challenge(peer_key: String) -> Dictionary:
	if _mode != Mode.LOBBY:
		return {"ok": false, "message": "当前不在大厅状态。"}
	var target: Dictionary = _peer_by_key.get(peer_key, {})
	if target.is_empty():
		return {"ok": false, "message": "该对手已离线。"}
	if bool(target.get("password_locked", false)):
		return {"ok": false, "message": "对方设了房间口令，请用「手动连接」输入 IP:端口#口令。"}
	if not can_challenge(target):
		return {"ok": false, "message": "无法挑战该对手（同阵营匹配需要双方都开启）。"}
	return _begin_challenge(target, "")


## 手动连接远程对手（内网穿透 / 直连）：address 支持 IP、IP:端口、IP:端口#口令。
func challenge_address(address_text: String, password_hint: String = "") -> Dictionary:
	if _mode != Mode.LOBBY:
		return {"ok": false, "message": "请先开始搜索（进入大厅）再手动连接。"}
	var target: Dictionary = parse_address(address_text)
	if target.is_empty():
		return {"ok": false, "message": "地址格式不对，应为 IP:端口（可加 #口令）。"}
	var password: String = str(target.get("password", ""))
	if password.is_empty():
		password = password_hint.strip_edges()
	var target_name: String = "%s:%d" % [str(target.get("ip", "")), int(target.get("port", 0))]
	var manual: Dictionary = {
		"id": "manual:%s" % target_name,
		"name": target_name,
		"ip": str(target.get("ip", "")),
		"port": int(target.get("port", 0)),
		"faction": "",
		"allow_same": true,
		"password_locked": false,
		"manual": true,
		"last_seen_msec": Time.get_ticks_msec(),
	}
	return _begin_challenge(manual, password)


func _begin_challenge(target: Dictionary, password: String) -> Dictionary:
	_pending_target = target.duplicate(true)
	_challenge_password = password
	_mode = Mode.CHALLENGING
	_challenge_elapsed = 0.0
	_request_sent = false
	# 不再接受别人挑战我。
	if _server != null:
		_server.stop()
		_server = null
	_conn = StreamPeerTCP.new()
	var error: Error = _conn.connect_to_host(str(target.get("ip", "")), int(target.get("port", 0)))
	if error != OK:
		_abort_challenge("无法连接对手（%s）。" % error)
		return {"ok": false, "message": "无法连接对手。"}
	_set_status("正在连接 %s…" % str(target.get("name", "对手")), false)
	return {"ok": true, "message": "已发起挑战。"}

## 结束对局：通知对手并断开。
func end_match() -> void:
	if _mode == Mode.MATCH:
		_send_message({"t": "bye"})
	close_all()


func close_all() -> void:
	end_match_log()
	_mode = Mode.IDLE
	_peers.clear()
	_peer_by_key.clear()
	_match_info.clear()
	_opponent_name = ""
	_last_rx_msec = 0
	_latency_ms = 0
	_applied_actions = 0
	_remote_hashes.clear()
	_local_hashes.clear()
	_battle_attached = false
	_pending_commands.clear()
	_desync_active = false
	_pending_target = {}
	_recv_expected = -1
	_request_sent = false
	_challenge_password = ""
	_close_sockets()
	_emit_peers_changed()


func _close_sockets() -> void:
	if _udp != null:
		_udp.close()
		_udp = null
	_discovery_port = 0
	if _server != null:
		_server.stop()
		_server = null
	if _conn != null:
		_conn.disconnect_from_host()
		_conn = null
	_connected = false
	_is_server_peer = false
	_conflict = false
	_battle_port = 0


# ----- 发现 -----

func _tick_discovery(delta: float) -> void:
	_presence_elapsed += delta
	if _presence_elapsed >= PRESENCE_INTERVAL_SECONDS:
		_presence_elapsed = 0.0
		_broadcast_presence()
	if _udp == null:
		return
	while _udp.get_available_packet_count() > 0:
		var packet: PackedByteArray = _udp.get_packet()
		var ip: String = _udp.get_packet_ip()
		var message: Dictionary = _decode(packet)
		if message.is_empty() or str(message.get("t", "")) != "presence":
			continue
		_ingest_presence(message, ip)


func _broadcast_presence() -> void:
	if _udp == null:
		return
	var payload: Dictionary = {
		"v": PROTOCOL_VERSION,
		"t": "presence",
		"id": _instance_id,
		"name": str(_profile.get("name", "")),
		"hero_id": str(_profile.get("hero_id", "")),
		"faction": str(_profile.get("faction", "")),
		"port": _battle_port,
		"allow_same": bool(_profile.get("allow_same", false)),
		"deck_name": str(_profile.get("deck_name", "")),
		"deck_count": int(_profile.get("deck_count", 0)),
		"password_locked": has_room_password(),
	}
	var bytes: PackedByteArray = JSON.stringify(payload).to_utf8_buffer()
	for index: int in range(DISCOVERY_PORT_COUNT):
		var port: int = DISCOVERY_PORT_BASE + index
		_udp.set_dest_address("255.255.255.255", port)
		_udp.put_packet(bytes)
		# 广播被防火墙拦掉时，同一台机器还能靠回环找到彼此。
		_udp.set_dest_address("127.0.0.1", port)
		_udp.put_packet(bytes)


func _ingest_presence(message: Dictionary, ip: String) -> void:
	if int(message.get("v", 0)) != PROTOCOL_VERSION:
		return
	var peer_id: String = str(message.get("id", ""))
	if peer_id.is_empty() or peer_id == _instance_id:
		return
	if str(message.get("name", "")).strip_edges().is_empty():
		return
	var hero_id: String = str(message.get("hero_id", ""))
	var hero: HeroData = HeroDatabase.get_hero(hero_id)
	_peer_by_key[peer_id] = {
		"id": peer_id,
		"name": str(message.get("name", "")),
		"ip": ip,
		"port": int(message.get("port", 0)),
		"hero_id": hero_id,
		"hero_name": hero.display_name() if hero != null else hero_id,
		"faction": str(message.get("faction", "")),
		"allow_same": bool(message.get("allow_same", false)),
		"deck_name": str(message.get("deck_name", "")),
		"deck_count": int(message.get("deck_count", 0)),
		"password_locked": bool(message.get("password_locked", false)),
		"last_seen_msec": Time.get_ticks_msec(),
	}
	_peers[peer_id] = _peer_by_key[peer_id]
	_emit_peers_changed()


func _expire_peers() -> void:
	var now: int = Time.get_ticks_msec()
	var timeout_ms: int = int(PEER_TIMEOUT_SECONDS * 1000.0)
	var changed: bool = false
	for key: Variant in _peers.keys():
		if now - int((_peers[key] as Dictionary).get("last_seen_msec", 0)) > timeout_ms:
			_peers.erase(key)
			_peer_by_key.erase(key)
			changed = true
	if changed:
		_emit_peers_changed()


## 我这边能不能挑战它：不同阵营随时可以；同阵营需要双方都打开开关。
func can_challenge(peer: Dictionary) -> bool:
	if peer.is_empty():
		return false
	# 设了口令的房间不解锁局域网一键挑战，要走「手动连接 IP:端口#口令」。
	if bool(peer.get("password_locked", false)) or bool(peer.get("manual", false)):
		return false
	var my_faction: String = str(_profile.get("faction", ""))
	var other_faction: String = str(peer.get("faction", ""))
	if my_faction.is_empty() or other_faction.is_empty():
		return false
	if my_faction != other_faction:
		return true
	return bool(_profile.get("allow_same", false)) and bool(peer.get("allow_same", false))


func _local_ip_text() -> String:
	for address: String in IP.get_local_addresses():
		if address.begins_with("192.") or address.begins_with("10.") or address.begins_with("172."):
			return address
	return "127.0.0.1"


# ----- 连接 / 帧协议 -----

func _poll_lobby_server() -> void:
	if _server == null:
		return
	if not _server.is_connection_available():
		return
	var conn: StreamPeerTCP = _server.take_connection()
	if conn == null:
		return
	if _mode != Mode.LOBBY or _conn != null:
		# 已经在处理另一条连接：拒绝后来的。
		conn.disconnect_from_host()
		return
	_conn = conn
	_is_server_peer = true
	_connected = true
	_last_rx_msec = Time.get_ticks_msec()
	_recv_expected = -1


func _poll_connection() -> void:
	if _conn == null:
		return
	_conn.poll()
	var status: int = _conn.get_status()
	if status == StreamPeerTCP.STATUS_ERROR or status == StreamPeerTCP.STATUS_NONE:
		var was_match: bool = _mode == Mode.MATCH
		var was_lobby: bool = _mode == Mode.LOBBY
		_connected = false
		if was_lobby:
			if _conn != null:
				_conn.disconnect_from_host()
				_conn = null
			_is_server_peer = false
			_recv_expected = -1
			return
		if was_match:
			_handle_opponent_lost("对手已断开连接。")
		elif _mode == Mode.CHALLENGING:
			_abort_challenge("对方取消了挑战。")
		return
	if status != StreamPeerTCP.STATUS_CONNECTED:
		return
	_connected = true
	_read_frames()


func _read_frames() -> void:
	while _conn != null and _conn.get_status() == StreamPeerTCP.STATUS_CONNECTED:
		if _recv_expected < 0:
			if _conn.get_available_bytes() < 4:
				return
			var header: Array = _conn.get_data(4)
			if int(header[0]) != OK:
				return
			var raw: PackedByteArray = header[1]
			if raw.size() < 4:
				return
			_recv_expected = raw.decode_u32(0)
			if _recv_expected <= 0 or _recv_expected > MAX_FRAME_BYTES:
				_recv_expected = -1
				return
		if _conn.get_available_bytes() < _recv_expected:
			return
		var body: Array = _conn.get_data(_recv_expected)
		if int(body[0]) != OK:
			return
		_recv_expected = -1
		var message: Dictionary = _decode(body[1])
		if message.is_empty():
			continue
		_last_rx_msec = Time.get_ticks_msec()
		_handle_message(message)


func _send_message(message: Dictionary) -> void:
	if _conn == null or not _connected:
		return
	if _conn.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return
	var body: PackedByteArray = JSON.stringify(message).to_utf8_buffer()
	var header: PackedByteArray = PackedByteArray()
	header.resize(4)
	header.encode_u32(0, body.size())
	_conn.put_data(header)
	_conn.put_data(body)


# ----- 握手 -----

func _build_match_request() -> Dictionary:
	return {
		"t": "match_request",
		"v": PROTOCOL_VERSION,
		"name": str(_profile.get("name", "")),
		"hero_id": str(_profile.get("hero_id", "")),
		"faction": str(_profile.get("faction", "")),
		"deck_id": str(_profile.get("deck_id", "")),
		"deck_name": str(_profile.get("deck_name", "")),
		"deck_ids": _profile.get("deck_ids", []),
		"allow_same": bool(_profile.get("allow_same", false)),
		"password": _challenge_password,
		"fingerprint": build_fingerprint(),
	}


func _handle_message(message: Dictionary) -> void:
	match str(message.get("t", "")):
		"match_request":
			_handle_match_request(message)
		"match_accept":
			_handle_match_accept(message)
		"match_reject":
			_abort_challenge(str(message.get("reason", "对方拒绝了挑战。")))
		"cmd":
			_handle_remote_command(message)
		"hash":
			_handle_remote_hash(message)
		"ping":
			_send_message({"t": "pong", "ts": int(message.get("ts", 0))})
		"pong":
			_ping_sent_msec = int(message.get("ts", 0))
			if _ping_sent_msec > 0:
				_latency_ms = maxi(Time.get_ticks_msec() - _ping_sent_msec, 0)
				latency_changed.emit(_latency_ms)
		"bye":
			if _mode == Mode.MATCH:
				_handle_opponent_lost("对手离开了对局。")


func _handle_match_request(message: Dictionary) -> void:
	if _mode != Mode.LOBBY:
		_send_message({"t": "match_reject", "reason": "对方正忙。"})
		return
	if int(message.get("v", 0)) != PROTOCOL_VERSION:
		_send_message({"t": "match_reject", "reason": "协议版本不一致。"})
		return
	# 版本/规则指纹：卡表、英雄表、玩法配置、服务器规则有任何不同都直接拒绝。
	var fingerprint_problem: String = fingerprint_mismatch(build_fingerprint(), str(message.get("fingerprint", "")))
	if not fingerprint_problem.is_empty():
		_send_message({"t": "match_reject", "reason": "双方版本不一致（%s不同），请两边更新到同一版本再联机。" % fingerprint_problem})
		return
	# 房间口令：设了口令的房间只接受口令正确的挑战。
	if not _room_password.is_empty() and str(message.get("password", "")) != _room_password:
		_send_message({"t": "match_reject", "reason": "房间口令不正确。"})
		return
	var challenger: Dictionary = {
		"name": str(message.get("name", "")),
		"hero_id": str(message.get("hero_id", "")),
		"faction": str(message.get("faction", "")),
		"deck_id": str(message.get("deck_id", "")),
		"deck_name": str(message.get("deck_name", "")),
		"deck_ids": message.get("deck_ids", []),
		"allow_same": bool(message.get("allow_same", false)),
	}
	if str(challenger.get("name", "")).is_empty() or str(challenger.get("hero_id", "")).is_empty():
		_send_message({"t": "match_reject", "reason": "对方资料不完整。"})
		return
	var my_faction: String = str(_profile.get("faction", ""))
	var their_faction: String = str(challenger.get("faction", ""))
	if my_faction == their_faction:
		if not (bool(_profile.get("allow_same", false)) and bool(challenger.get("allow_same", false))):
			_send_message({"t": "match_reject", "reason": "同阵营对战需要双方都开启“允许同阵营英雄匹配”。"})
			return
	var seed_value: int = randi()
	# 0 在 BattleEngine 里表示「随机种子」（会 randomize），联机必须给非 0 值。
	while seed_value == 0:
		seed_value = randi()
	var sides: Dictionary = resolve_sides(my_faction, their_faction, seed_value)
	if sides.is_empty():
		_send_message({"t": "match_reject", "reason": "无法分配阵营。"})
		return
	_send_message({
		"t": "match_accept",
		"v": PROTOCOL_VERSION,
		"seed": seed_value,
		"host_side": str(sides.get("host_side", "")),
		"challenger_side": str(sides.get("challenger_side", "")),
		"fingerprint": build_fingerprint(),
		"host": {
			"name": str(_profile.get("name", "")),
			"hero_id": str(_profile.get("hero_id", "")),
			"faction": my_faction,
			"deck_id": str(_profile.get("deck_id", "")),
			"deck_name": str(_profile.get("deck_name", "")),
			"deck_ids": _profile.get("deck_ids", []),
		},
	})
	_start_match(
		seed_value,
		str(sides.get("host_side", "")),
		str(challenger.get("name", "")),
		str(challenger.get("hero_id", "")),
		challenger.get("deck_ids", []),
		str(challenger.get("deck_name", "")),
		false,
	)


func _handle_match_accept(message: Dictionary) -> void:
	if _mode != Mode.CHALLENGING:
		return
	# 房主那侧也校验过；这里再核一次，防止房主是旧版本。
	var fingerprint_problem: String = fingerprint_mismatch(build_fingerprint(), str(message.get("fingerprint", "")))
	if not fingerprint_problem.is_empty():
		_abort_challenge("双方版本不一致（%s不同），请两边更新到同一版本再联机。" % fingerprint_problem)
		return
	var host: Dictionary = message.get("host", {})
	_start_match(
		int(message.get("seed", 0)),
		str(message.get("challenger_side", "")),
		str(host.get("name", "")),
		str(host.get("hero_id", "")),
		host.get("deck_ids", []),
		str(host.get("deck_name", "")),
		true,
	)


## 两边各自组装自己的 match_info：player_* 是自己，enemy_* 是对手。
func _start_match(
	seed_value: int,
	my_side: String,
	opponent_name: String,
	opponent_hero_id: String,
	opponent_deck_ids: Array,
	opponent_deck_name: String,
	is_challenger: bool,
) -> void:
	if my_side.is_empty():
		_abort_challenge("阵营分配失败。")
		return
	if _server != null:
		_server.stop()
		_server = null
	var my_hero_id: String = str(_profile.get("hero_id", ""))
	_match_info = {
		"is_network": true,
		"is_ai": false,
		"network_role": "client" if is_challenger else "host",
		"battle_seed": seed_value,
		"player_side": my_side,
		"player_hero_id": my_hero_id,
		"player_deck_ids": _profile.get("deck_ids", []),
		"player_deck_name": str(_profile.get("deck_name", "")),
		"enemy_side": "z" if my_side == "p" else "p",
		"enemy_hero_id": opponent_hero_id,
		"enemy_deck_ids": opponent_deck_ids,
		"enemy_deck_name": opponent_deck_name,
		"opponent_name": opponent_name,
	}
	_opponent_name = opponent_name
	_mode = Mode.MATCH
	_connected = true
	_is_server_peer = not is_challenger
	start_match_log()
	_last_rx_msec = Time.get_ticks_msec()
	_heartbeat_elapsed = 0.0
	_applied_actions = 0
	_remote_hashes.clear()
	_local_hashes.clear()
	_set_status("已连接：%s。对局开始…" % opponent_name, false)
	match_ready.emit(_match_info.duplicate(true))


func _abort_challenge(reason: String) -> void:
	var profile: Dictionary = _profile.duplicate(true)
	close_all()
	# 回到大厅继续搜索（除非本来就是被叫停）。
	if not profile.is_empty():
		start_lobby(profile)
	_set_status(reason, true)
	match_rejected.emit(reason)


# ----- 对局 -----

func _tick_match(delta: float) -> void:
	_heartbeat_elapsed += delta
	if _heartbeat_elapsed >= HEARTBEAT_INTERVAL_SECONDS:
		_heartbeat_elapsed = 0.0
		_ping_sent_msec = Time.get_ticks_msec()
		_send_message({"t": "ping", "ts": _ping_sent_msec})
	if _last_rx_msec <= 0:
		_last_rx_msec = Time.get_ticks_msec()
		return
	if Time.get_ticks_msec() - _last_rx_msec > int(DISCONNECT_TIMEOUT_SECONDS * 1000.0):
		_handle_opponent_lost("对手连接超时（%.0f 秒无响应）。" % DISCONNECT_TIMEOUT_SECONDS)


func send_command(action: String, payload: Dictionary = {}) -> void:
	if _mode != Mode.MATCH:
		return
	_applied_actions += 1
	append_match_log("→ cmd seq=%d %s %s" % [_applied_actions, action, str(payload)])
	_send_message({"t": "cmd", "seq": _applied_actions, "action": action, "payload": payload})


## 本地执行完一条命令后调用：登记摘要并同步给对手比对。
func send_state_hash(digest: String) -> void:
	if _mode != Mode.MATCH:
		return
	_local_hashes[_applied_actions] = digest
	append_match_log("→ hash n=%d %s" % [_applied_actions, digest])
	_send_message({"t": "hash", "n": _applied_actions, "digest": digest})
	_check_desync(_applied_actions)


## 战斗界面挂上/摘下。挂上前到达的命令先排队，避免「计数了但没人执行」导致双端错位。
func attach_battle() -> void:
	_battle_attached = true
	var queued: Array = _pending_commands.duplicate()
	_pending_commands.clear()
	for message: Dictionary in queued:
		_handle_remote_command(message)


func detach_battle() -> void:
	_battle_attached = false


func is_desync_active() -> bool:
	return _desync_active


## 外部（战斗界面）发现已经确定的分叉时调用：立刻置警告并记录。
func note_desync(detail: String) -> void:
	append_match_log("!! %s" % detail)
	print("[net] %s" % detail)
	if _desync_active:
		return
	_desync_active = true
	sync_state_changed.emit(true)
	desync_detected.emit(detail)


func _handle_remote_command(message: Dictionary) -> void:
	if not _battle_attached:
		_pending_commands.append(message.duplicate(true))
		return
	var expected: int = _applied_actions + 1
	var seq: int = int(message.get("seq", expected))
	if seq <= _applied_actions:
		# 重复命令（重连 / 重放）直接丢掉，不能重复执行也不能重复计数。
		print("[net] 忽略重复命令 seq=%d（本地已执行 %d 步）" % [seq, _applied_actions])
		return
	if seq != expected:
		print("[net] 命令跳号：收到 seq=%d，期望 %d（中间丢了命令，双方可能已经分叉）" % [seq, expected])
	_applied_actions = seq
	append_match_log("← cmd seq=%d %s %s" % [seq, str(message.get("action", "")), str(message.get("payload", {}))])
	remote_command.emit(str(message.get("action", "")), message.get("payload", {}))


func _handle_remote_hash(message: Dictionary) -> void:
	var n: int = int(message.get("n", -1))
	if n < 0:
		return
	_remote_hashes[n] = str(message.get("digest", ""))
	append_match_log("← hash n=%d %s" % [n, str(message.get("digest", ""))])
	_check_desync(n)


func _check_desync(n: int) -> void:
	if not _remote_hashes.has(n) or not _local_hashes.has(n):
		return
	var mine: String = str(_local_hashes[n])
	var theirs: String = str(_remote_hashes[n])
	_remote_hashes.erase(n)
	_local_hashes.erase(n)
	if mine == theirs:
		append_match_log("== 第 %d 步同步恢复正常" % n)
		# 同步恢复：清掉警告，别让一次瞬时不一致把状态条永久钉在「警告」上。
		if _desync_active:
			_desync_active = false
			sync_state_changed.emit(false)
		return
	append_match_log("!! 第 %d 步状态不一致：%s" % [n, describe_digest_diff(mine, theirs)])
	append_match_log("   本地=%s" % mine)
	append_match_log("   对方=%s" % theirs)
	print("[net] 第 %d 步状态不一致：%s" % [n, describe_digest_diff(mine, theirs)])
	if not _desync_active:
		_desync_active = true
		sync_state_changed.emit(true)
	desync_detected.emit("第 %d 步状态不一致：%s" % [n, describe_digest_diff(mine, theirs)])


## 找出两份摘要第一个不同的片段，便于定位是哪个字段分叉。
static func describe_digest_diff(mine: String, theirs: String) -> String:
	var a: PackedStringArray = mine.split("|")
	var b: PackedStringArray = theirs.split("|")
	var limit: int = maxi(a.size(), b.size())
	for index: int in range(limit):
		var left: String = a[index] if index < a.size() else "<缺>"
		var right: String = b[index] if index < b.size() else "<缺>"
		if left != right:
			return "第 %d 段不同：本地「%s」对方「%s」" % [index, left, right]
	return "内容一致（长度不同：%d/%d）" % [a.size(), b.size()]


func _handle_opponent_lost(reason: String) -> void:
	if _mode != Mode.MATCH:
		return
	_mode = Mode.IDLE
	_close_sockets()
	_set_status(reason, true)
	append_match_log("-- 对手断开：%s" % reason)
	opponent_lost.emit(reason)


# ----- 工具 -----

## 双方的版本/规则指纹：卡表 + 英雄表 + 玩法配置 + 服务器规则。
## 握手时交换，不一致直接拒绝，避免「打起来才发现不同步」。
func build_fingerprint() -> String:
	var card_segment: String = "0:0"
	var hero_segment: String = "0:0"
	var mode_segment: String = "none"
	if is_inside_tree():
		var database: Node = get_tree().root.get_node_or_null("CardDatabase")
		if database != null:
			var raw_cards: Variant = database.get("cards")
			if raw_cards is Dictionary:
				var card_ids: Array = []
				for card_id: Variant in (raw_cards as Dictionary).keys():
					card_ids.append(str(card_id))
				card_ids.sort()
				var card_parts: Array[String] = []
				for card_id: String in card_ids:
					var card: CardData = (raw_cards as Dictionary).get(card_id, null)
					if card == null:
						continue
					card_parts.append("%s|%s|%d|%d|%d|%d|%s|%s" % [
						card_id, card.kind, card.cost, card.attack, card.health, card.shield,
						",".join(card.keywords), ",".join(card.tribes),
					])
				card_segment = "%d:%d" % [card_ids.size(), hash("|".join(card_parts))]
		var hero_database: Node = get_tree().root.get_node_or_null("HeroDatabase")
		if hero_database != null:
			var hero_ids: Array = hero_database.call("all_hero_ids")
			var hero_parts: Array[String] = []
			for hero_id: Variant in hero_ids:
				var hero: HeroData = hero_database.call("get_hero", str(hero_id))
				if hero == null:
					continue
				hero_parts.append("%s|%s|%s" % [str(hero_id), hero.faction, ",".join(hero.classes)])
			hero_parts.sort()
			hero_segment = "%d:%d" % [hero_parts.size(), hash("|".join(hero_parts))]
		var mode_manager: Node = get_tree().root.get_node_or_null("ModeManager")
		if mode_manager != null:
			var mode: GameModeConfig = mode_manager.call("get_mode")
			if mode != null:
				mode_segment = str(hash("%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d" % [
					mode.player_hero_max_health, mode.enemy_hero_max_health,
					mode.player_initial_energy, mode.enemy_initial_energy,
					mode.player_initial_draw, mode.enemy_initial_draw,
					mode.hand_limit, mode.energy_cap, mode.phase_time_limit_seconds,
					mode.player_draw_per_turn, mode.enemy_draw_per_turn, mode.charge_shield_max,
				]))
	var server_segment: String = str(hash("%d|%s|%s" % [
		ServerConfig.effect_resolution_limit(),
		str(ServerConfig.protected_environments()),
		str(ServerConfig.environment_keyword_filters()),
	]))
	return "proto=%d|cards=%s|heroes=%s|mode=%s|server=%s" % [
		PROTOCOL_VERSION, card_segment, hero_segment, mode_segment, server_segment,
	]


## 比较两份指纹：返回空串表示一致，否则返回「哪几项不同」的中文描述。
static func fingerprint_mismatch(mine: String, theirs: String) -> String:
	if theirs.strip_edges().is_empty():
		return "对方客户端过旧（没有版本指纹）"
	if mine == theirs:
		return ""
	return describe_fingerprint_diff(mine, theirs)


static func describe_fingerprint_diff(mine: String, theirs: String) -> String:
	var labels: Dictionary = {
		"proto": "协议版本", "cards": "卡表", "heroes": "英雄表",
		"mode": "玩法配置", "server": "服务器规则",
	}
	var a: Dictionary = _fingerprint_segments(mine)
	var b: Dictionary = _fingerprint_segments(theirs)
	var diffs: Array[String] = []
	for key: String in ["proto", "cards", "heroes", "mode", "server"]:
		if str(a.get(key, "")) != str(b.get(key, "")):
			diffs.append(str(labels.get(key, key)))
	if diffs.is_empty():
		return "未知差异"
	return "、".join(diffs)


static func _fingerprint_segments(text: String) -> Dictionary:
	var result: Dictionary = {}
	for part: String in text.split("|"):
		var index: int = part.find("=")
		if index <= 0:
			continue
		result[part.substr(0, index)] = part.substr(index + 1)
	return result

# ----- 对局日志（debug 用） -----

## 开始记录一局联机日志（每局一个文件；dir_path 供测试覆盖目录）。
func start_match_log(tag: String = "", dir_path: String = LOG_DIR) -> void:
	end_match_log()
	DirAccess.make_dir_recursive_absolute(dir_path)
	var stamp: String = Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var role_tag: String = tag if not tag.is_empty() else ("host" if _is_server_peer else "challenger")
	_log_path = "%s/match_%s_%s.log" % [dir_path, stamp, role_tag]
	_log_file = FileAccess.open(_log_path, FileAccess.WRITE)
	if _log_file == null:
		_log_path = ""
		return
	append_match_log("=== 联机对局开始 ===")
	append_match_log("角色=%s 种子=%d 我方=%s 对手=%s" % [
		role_tag, int(_match_info.get("battle_seed", 0)),
		str(_match_info.get("player_side", "")), _opponent_name,
	])
	append_match_log("本地指纹=%s" % build_fingerprint())
	print("[net] 本局联机日志：%s" % ProjectSettings.globalize_path(_log_path))


## 往当前对局日志追加一行（没有在记录就忽略）。
func append_match_log(text: String) -> void:
	if _log_file == null:
		return
	_log_file.store_line("[%s] %s" % [Time.get_time_string_from_system(), text])
	_log_file.flush()


func get_match_log_path() -> String:
	return _log_path


func end_match_log() -> void:
	if _log_file != null:
		_log_file.store_line("[%s] === 对局日志结束 ===" % Time.get_time_string_from_system())
		_log_file.close()
		_log_file = null
	_log_path = ""

## 分边：阵营不同时各自用自己的阵营；同阵营时按种子随机分 p/z。
static func resolve_sides(host_faction: String, challenger_faction: String, seed_value: int) -> Dictionary:
	var host: String = host_faction.strip_edges().to_lower()
	var challenger: String = challenger_faction.strip_edges().to_lower()
	if host != "p" and host != "z":
		return {}
	if challenger != "p" and challenger != "z":
		return {}
	if host != challenger:
		return {"host_side": host, "challenger_side": challenger}
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var host_side: String = "p" if rng.randi_range(0, 1) == 0 else "z"
	return {"host_side": host_side, "challenger_side": "z" if host_side == "p" else "p"}


func _decode(packet: PackedByteArray) -> Dictionary:
	var json := JSON.new()
	if json.parse(packet.get_string_from_utf8()) != OK:
		return {}
	return json.data if json.data is Dictionary else {}


func _set_status(text: String, is_error: bool) -> void:
	append_match_log("status: %s%s" % [text, "（错误）" if is_error else ""])
	_status_text = text
	_status_is_error = is_error
	status_changed.emit(text, is_error)


func _emit_peers_changed() -> void:
	peers_changed.emit()


func _fail(message: String) -> Dictionary:
	_set_status(message, true)
	return {"ok": false, "message": message}
