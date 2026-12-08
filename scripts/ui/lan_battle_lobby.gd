extends Control
## 局域网对战大厅：
## 1. 选择出战牌组（必须是带 default 标签、非空的牌组）；
## 2. 「允许同阵营英雄匹配」开关（同阵营需要双方都打开才能互相挑战）；
## 3. 搜索到的对手列表（ScrollContainer）→ 每行一个「确认战斗」按钮；
## 4. 挑战成功后带着 match_info 进入 Battle 场景（双端锁步）。
##
## 发现/握手/掉线检测都在 LanBattle（autoload）里，本界面只负责交互与显示。

@onready var back_button: Button = %BackButton
@onready var deck_button: Button = %DeckButton
@onready var deck_hint: Label = %DeckHint
@onready var allow_same_check: CheckButton = %AllowSameCheck
@onready var room_label: Label = %RoomLabel
@onready var search_button: Button = %SearchButton
@onready var peer_count_label: Label = %PeerCountLabel
@onready var manual_address_edit: LineEdit = %ManualAddressEdit
@onready var manual_connect_button: Button = %ManualConnectButton
@onready var settings_hint: Label = %SettingsHint
@onready var opponent_list: VBoxContainer = %OpponentList
@onready var opponent_scroll: ScrollContainer = %OpponentScroll
@onready var status_label: Label = %StatusLabel
@onready var deck_popup: PanelContainer = %DeckPopup
@onready var popup_backdrop: ColorRect = %PopupBackdrop
@onready var deck_list_box: VBoxContainer = %DeckList
@onready var popup_close_button: Button = %PopupCloseButton

var _selected_deck: DeckData = null
## 正在切场景去战斗：此时 _exit_tree 不能把大厅关掉。
var _starting_battle: bool = false


func _ready() -> void:
	back_button.pressed.connect(_on_back_pressed)
	deck_button.pressed.connect(_open_deck_popup)
	popup_close_button.pressed.connect(_close_deck_popup)
	popup_backdrop.gui_input.connect(_on_backdrop_input)
	search_button.pressed.connect(_on_search_pressed)
	manual_connect_button.pressed.connect(_on_manual_connect_pressed)
	manual_address_edit.text_submitted.connect(_on_manual_address_submitted)
	allow_same_check.toggled.connect(_on_allow_same_toggled)
	LanBattle.peers_changed.connect(_on_peers_changed)
	LanBattle.status_changed.connect(_on_lan_status_changed)
	LanBattle.match_ready.connect(_on_match_ready)
	LanBattle.match_rejected.connect(_on_match_rejected)
	_select_default_deck()
	_update_deck_button()
	_update_search_ui()
	_show_static_hint()
	_set_status("选择一套带「默认」标签的牌组，然后开始搜索。")
	settings_hint.text = "固定端口 / 房间口令：%s（tcp_port=0 自动选端口；room_password 留空=不要口令）" % LanBattle.get_settings_path()


func _exit_tree() -> void:
	if _starting_battle:
		return
	LanBattle.end_match()


# ----- 牌组 -----

func _select_default_deck() -> void:
	var decks: Array[DeckData] = BattleManager.get_available_player_decks()
	if decks.is_empty():
		_selected_deck = null
		return
	if _selected_deck != null and decks.has(_selected_deck):
		return
	_selected_deck = decks[0]


func _update_deck_button() -> void:
	if _selected_deck == null:
		deck_button.text = "选择牌组（没有带默认标签的牌组）"
		deck_hint.text = "没有满足默认规则的牌组：请先在牌组编辑器里配满 40 张并保存。"
		search_button.disabled = true
		return
	var hero: HeroData = HeroDatabase.get_hero(_selected_deck.hero_id)
	var hero_name: String = hero.display_name() if hero != null else "无英雄"
	var faction_text: String = "（P 植物）" if hero != null and hero.faction == "p" else "（Z 僵尸）"
	if hero == null:
		faction_text = ""
	deck_button.text = "%s — %s%s（%d 张）" % [
		_selected_deck.deck_name, hero_name, faction_text, _selected_deck.card_count()
	]
	var has_default: bool = _selected_deck.has_tag(DeckRules.TAG_DEFAULT)
	var empty: bool = _selected_deck.card_count() == 0
	search_button.disabled = empty or not has_default
	if not has_default:
		deck_hint.text = "该牌组没有「默认」标签，不能出战。"
	elif empty:
		deck_hint.text = "该牌组是空的，不能出战。"
	else:
		deck_hint.text = "对局会按牌组英雄的阵营分配 P/Z；同阵营对战需要双方都允许。"


func _open_deck_popup() -> void:
	_rebuild_deck_list()
	deck_popup.visible = true
	popup_backdrop.visible = true


func _close_deck_popup() -> void:
	deck_popup.visible = false
	popup_backdrop.visible = false


func _on_backdrop_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		_close_deck_popup()


func _rebuild_deck_list() -> void:
	for child: Node in deck_list_box.get_children():
		deck_list_box.remove_child(child)
		child.queue_free()
	var decks: Array[DeckData] = BattleManager.get_available_player_decks()
	if decks.is_empty():
		var empty_label := Label.new()
		empty_label.text = "暂无可用牌组（需要「默认」标签）。"
		empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		deck_list_box.add_child(empty_label)
		return
	for deck: DeckData in decks:
		var button := Button.new()
		var hero: HeroData = HeroDatabase.get_hero(deck.hero_id)
		var hero_name: String = hero.display_name() if hero != null else "无英雄"
		button.text = "%s — %s（%d 张）" % [deck.deck_name, hero_name, deck.card_count()]
		button.custom_minimum_size = Vector2(0, 52)
		button.pressed.connect(_on_deck_selected.bind(deck))
		deck_list_box.add_child(button)


func _on_deck_selected(deck: DeckData) -> void:
	_selected_deck = deck
	_close_deck_popup()
	_update_deck_button()
	_update_search_ui()
	if LanBattle.is_lobby_active():
		LanBattle.update_profile(_build_profile())
		_rebuild_opponents()
	_set_status("已选择：%s" % deck.deck_name)


# ----- 搜索 / 开关 -----

func _build_profile() -> Dictionary:
	var player_name: String = "玩家"
	if GameState.profile != null and not GameState.profile.player_name.strip_edges().is_empty():
		player_name = GameState.profile.player_name
	if _selected_deck == null:
		return {}
	var hero: HeroData = HeroDatabase.get_hero(_selected_deck.hero_id)
	return {
		"name": player_name,
		"hero_id": _selected_deck.hero_id,
		"faction": hero.faction if hero != null else "",
		"deck_id": _selected_deck.deck_id,
		"deck_name": _selected_deck.deck_name,
		"deck_count": _selected_deck.card_count(),
		"deck_ids": _selected_deck.card_ids.duplicate(),
		"allow_same": allow_same_check.button_pressed,
	}


func _on_search_pressed() -> void:
	if LanBattle.is_lobby_active():
		LanBattle.stop_lobby()
		_update_search_ui()
		_set_status("已停止搜索。")
		return
	if _selected_deck == null:
		_set_status("请先选择牌组。", true)
		return
	if not _selected_deck.has_tag(DeckRules.TAG_DEFAULT):
		_set_status("该牌组没有「默认」标签，不能出战。", true)
		return
	if _selected_deck.card_count() == 0:
		_set_status("该牌组是空的，不能出战。", true)
		return
	var profile: Dictionary = _build_profile()
	var result: Dictionary = LanBattle.start_lobby(profile)
	if not bool(result.get("ok", false)):
		_set_status(str(result.get("message", "开始搜索失败。")), true)
		_update_search_ui()
		return
	_remove_static_hint()
	_update_search_ui()
	_rebuild_opponents()


func _on_allow_same_toggled(pressed: bool) -> void:
	if LanBattle.is_lobby_active():
		LanBattle.update_profile({"allow_same": pressed})
		_rebuild_opponents()
	_set_status("同阵营英雄匹配已%s。" % ("允许" if pressed else "禁止"))


# ----- 手动连接（内网穿透 / 直连） -----

func _on_manual_address_submitted(_text: String) -> void:
	_on_manual_connect_pressed()


func _on_manual_connect_pressed() -> void:
	var address_text: String = manual_address_edit.text.strip_edges()
	if address_text.is_empty():
		_set_status("请填写对方地址，例如 192.168.1.10:45800 或 1.2.3.4:7001#口令。", true)
		return
	if not LanBattle.is_lobby_active():
		# 手动连接也要先进入大厅（需要本机牌组资料 + TCP 监听）。
		var start_result: Dictionary = LanBattle.start_lobby(_build_profile())
		if not bool(start_result.get("ok", false)):
			_set_status(str(start_result.get("message", "进入大厅失败。")), true)
			return
		_remove_static_hint()
		_update_search_ui()
		_rebuild_opponents()
	var result: Dictionary = LanBattle.challenge_address(address_text)
	_set_status(str(result.get("message", "")), not bool(result.get("ok", false)))
	if bool(result.get("ok", false)):
		_rebuild_opponents()


func _update_search_ui() -> void:
	var active: bool = LanBattle.is_lobby_active()
	search_button.text = "停止搜索" if active else "开始搜索对手"
	allow_same_check.disabled = not active
	deck_button.disabled = active
	if active:
		var room: Dictionary = LanBattle.get_my_room()
		var notes: String = ""
		if bool(room.get("fixed_port", false)):
			notes += "（固定端口）"
		if bool(room.get("password_locked", false)):
			notes += "（需要口令）"
		room_label.text = "本机房间：%s:%d%s" % [
			str(room.get("ip", "127.0.0.1")), int(room.get("port", 0)), notes,
		]
	else:
		room_label.text = "未开始搜索"
		peer_count_label.text = ""


func _on_peers_changed() -> void:
	if LanBattle.is_lobby_active():
		_rebuild_opponents()


func _on_lan_status_changed(text: String, is_error: bool) -> void:
	_set_status(text, is_error)


func _on_match_rejected(reason: String) -> void:
	_set_status(reason, true)
	_update_search_ui()


# ----- 对手列表 -----

func _rebuild_opponents() -> void:
	for child: Node in opponent_list.get_children():
		opponent_list.remove_child(child)
		child.queue_free()
	var peers: Array[Dictionary] = LanBattle.get_peers()
	var my_faction: String = ""
	if _selected_deck != null:
		var hero: HeroData = HeroDatabase.get_hero(_selected_deck.hero_id)
		if hero != null:
			my_faction = hero.faction
	var shown: int = 0
	for peer: Dictionary in peers:
		var same_faction: bool = str(peer.get("faction", "")) == my_faction
		if same_faction and not allow_same_check.button_pressed:
			continue
		shown += 1
		opponent_list.add_child(_make_opponent_row(peer, same_faction))
	peer_count_label.text = "已发现 %d 位对手" % shown
	if shown == 0:
		var hint := Label.new()
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.add_theme_color_override("font_color", Color(0.65, 0.68, 0.76))
		hint.text = "正在搜索局域网内的对手…\n同一台机器也可以开两个游戏实例互相测试。"
		opponent_list.add_child(hint)


func _make_opponent_row(peer: Dictionary, same_faction: bool) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var label := Label.new()
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var faction_text: String = "P" if str(peer.get("faction", "")) == "p" else "Z"
	label.text = "%s · %s（%s）· %s（%d 张）" % [
		str(peer.get("name", "对手")),
		str(peer.get("hero_name", "")),
		faction_text,
		str(peer.get("deck_name", "")),
		int(peer.get("deck_count", 0)),
	]
	if same_faction:
		label.text += "　[同阵营]"
	row.add_child(label)
	var button := Button.new()
	button.text = "确认战斗"
	button.custom_minimum_size = Vector2(120, 48)
	var password_locked: bool = bool(peer.get("password_locked", false))
	var allowed: bool = LanBattle.can_challenge(peer)
	button.disabled = not allowed
	if password_locked:
		button.tooltip_text = "对方设了房间口令，请用「手动连接」输入 IP:端口#口令"
	elif not allowed and same_faction:
		button.tooltip_text = "对方没有开启「允许同阵营英雄匹配」"
	button.pressed.connect(_on_challenge_pressed.bind(str(peer.get("id", ""))))
	row.add_child(button)
	return row


func _on_challenge_pressed(peer_key: String) -> void:
	if LanBattle.is_challenging():
		_set_status("已经发出挑战，请等待对方响应。", true)
		return
	var result: Dictionary = LanBattle.challenge(peer_key)
	if not bool(result.get("ok", false)):
		_set_status(str(result.get("message", "挑战失败。")), true)
		return
	_set_status(str(result.get("message", "已发起挑战。")), false)
	_rebuild_opponents()


func _on_match_ready(match_info: Dictionary) -> void:
	var result: Dictionary = BattleManager.start_network_battle(match_info)
	if not bool(result.get("ok", false)):
		_set_status(str(result.get("message", "进入对局失败。")), true)
		LanBattle.end_match()
		return
	_starting_battle = true
	GameState.go_to_battle()


# ----- 其它 -----

func _on_back_pressed() -> void:
	LanBattle.end_match()
	GameState.go_to_main()


func _show_static_hint() -> void:
	_remove_static_hint()
	var hint := Label.new()
	hint.name = "IdleHint"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", Color(0.65, 0.68, 0.76))
	hint.text = "点击「开始搜索对手」后，会向局域网广播你的房间；搜索到的对手会显示在列表里。"
	opponent_list.add_child(hint)


func _remove_static_hint() -> void:
	var node: Node = opponent_list.get_node_or_null("IdleHint")
	if node != null:
		opponent_list.remove_child(node)
		node.queue_free()


func _set_status(message: String, is_error: bool = false) -> void:
	status_label.text = message
	status_label.add_theme_color_override(
		"font_color",
		Color(0.941, 0.549, 0.549) if is_error else Color(0.749, 0.780, 0.859),
	)
