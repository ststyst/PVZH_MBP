extends Control
## 牌组编辑界面：可选卡牌列表（get_available_cards）+ 当前牌组列表。
##
## 点击“可选卡牌”中的卡牌 → 下拉菜单：选中 / 信息
## 点击“当前牌组”中的卡牌 → 下拉菜单：移除 / 信息
## “信息”会弹出 CardInfoDialog（外形、名称、数值、简介、关闭按钮）。

const CARD_TILE_SCENE: PackedScene = preload("res://scenes/cards/CardTile.tscn")

const MENU_ACTION_PRIMARY: int = 0
const MENU_ACTION_INFO: int = 1

## 牌组下拉菜单素材；缺图时回退为纯文字。
const ICON_ADD: String = "res://assets/ui/deck_menu/add.png"
const ICON_REMOVE: String = "res://assets/ui/deck_menu/remove.png"
const ICON_INFO: String = "res://assets/ui/deck_menu/info.png"

@onready var back_button: Button = %BackButton
@onready var deck_name_label: Label = %DeckNameLabel
@onready var hero_label: Label = %HeroLabel
@onready var count_label: Label = %CountLabel
@onready var tag_label: Label = %TagLabel
@onready var save_button: Button = %SaveButton
@onready var delete_button: Button = %DeleteButton
@onready var available_hint: Label = %AvailableHint
@onready var available_grid: GridContainer = %AvailableGrid
@onready var deck_grid: GridContainer = %DeckGrid
@onready var status_label: Label = %StatusLabel
@onready var card_menu: PopupMenu = %CardMenu
@onready var info_dialog: CardInfoDialog = %CardInfoDialog
@onready var deck_background_image: TextureRect = %DeckBackgroundImage
@onready var hero_portrait_area: TextureRect = %HeroPortraitArea
@onready var deck_header_art_area: TextureRect = %DeckHeaderArtArea

var _deck: DeckData = null
var _menu_card_id: String = ""
var _menu_from_deck: bool = false


func set_deck_background(texture: Texture2D) -> void:
	if deck_background_image != null:
		deck_background_image.texture = texture


func set_deck_background_path(path: String) -> void:
	if path.is_empty():
		set_deck_background(null)
		return
	var texture: Texture2D = load(path) as Texture2D
	if texture != null:
		set_deck_background(texture)


func set_hero_portrait(texture: Texture2D) -> void:
	if hero_portrait_area != null:
		hero_portrait_area.texture = texture


func set_hero_portrait_path(path: String) -> void:
	if path.is_empty():
		set_hero_portrait(null)
		return
	var texture: Texture2D = load(path) as Texture2D
	if texture != null:
		set_hero_portrait(texture)


func set_deck_header_art(texture: Texture2D) -> void:
	if deck_header_art_area != null:
		deck_header_art_area.texture = texture


func _ready() -> void:
	back_button.pressed.connect(_on_back_pressed)
	save_button.pressed.connect(_on_save_pressed)
	delete_button.pressed.connect(_on_delete_pressed)
	card_menu.id_pressed.connect(_on_menu_id_pressed)
	card_menu.add_theme_constant_override("icon_max_width", 24)
	_load_deck()


func _load_deck() -> void:
	_deck = DeckManager.get_editing_deck()
	if _deck == null:
		_set_status("请先在牌组列表选择一个牌组。", true)
		_refresh_header()
		return
	_refresh_all()


func _refresh_all() -> void:
	_refresh_header()
	_rebuild_available_grid()
	_rebuild_deck_grid()


func _refresh_header() -> void:
	if _deck == null:
		deck_name_label.text = "未选择牌组"
		hero_label.text = ""
		count_label.text = ""
		tag_label.text = ""
		delete_button.disabled = true
		return
	delete_button.disabled = false
	deck_name_label.text = _deck.deck_name
	var hero: HeroData = HeroDatabase.get_hero(_deck.hero_id)
	hero_label.text = hero.display_name() if hero != null else "无英雄"
	var mode: GameModeConfig = ModeManager.get_mode()
	count_label.text = "%d/%d" % [_deck.card_count(), mode.deck_max_size]
	tag_label.text = "默认牌组" if _deck.has_tag(DeckRules.TAG_DEFAULT) else ""


func _rebuild_available_grid() -> void:
	_clear_grid(available_grid)
	if _deck == null:
		return
	var entries: Array[Dictionary] = DeckManager.get_available_cards(_deck.deck_id)
	available_hint.text = "点击卡牌可选择“选中”或查看“信息”（共 %d 张可选）" % entries.size()
	for entry: Dictionary in entries:
		var card: CardData = entry.get("card")
		if card == null:
			continue
		var tile: CardTile = CARD_TILE_SCENE.instantiate()
		available_grid.add_child(tile)
		var owned: int = int(entry.get("owned", 0))
		# 牌组界面只显示：背景 / 边框 / 卡面（缺失时居中中文名） / 攻血费用。
		tile.setup(card, owned, "", false, true)
		tile.pressed.connect(_open_available_menu.bind(entry, tile))


func _rebuild_deck_grid() -> void:
	_clear_grid(deck_grid)
	if _deck == null:
		return
	var counts: Dictionary = _deck.get_card_counts()
	var cards: Array[CardData] = []
	for card_id: Variant in counts.keys():
		var card: CardData = CardDatabase.get_card(str(card_id))
		if card != null:
			cards.append(card)
	cards.sort_custom(_sort_cards)
	for card: CardData in cards:
		var tile: CardTile = CARD_TILE_SCENE.instantiate()
		deck_grid.add_child(tile)
		# 同上：牌组界面只显示素材与数值（是否在牌组里由该格子本身表示）。
		tile.setup(card, 0, "", false, true)
		tile.pressed.connect(_open_deck_menu.bind(card.card_id, tile))


func _sort_cards(first: CardData, second: CardData) -> bool:
	if first.cost != second.cost:
		return first.cost < second.cost
	return first.display_name() < second.display_name()


func _open_available_menu(entry: Dictionary, tile: CardTile) -> void:
	_menu_card_id = str(entry.get("card_id", ""))
	_menu_from_deck = false
	card_menu.clear()
	_add_menu_item("编入", MENU_ACTION_PRIMARY, ICON_ADD)
	card_menu.set_item_disabled(
		card_menu.get_item_index(MENU_ACTION_PRIMARY),
		not bool(entry.get("can_add", false)),
	)
	_add_menu_item("信息", MENU_ACTION_INFO, ICON_INFO)
	_popup_menu_at(tile)


func _open_deck_menu(card_id: String, tile: CardTile) -> void:
	_menu_card_id = card_id
	_menu_from_deck = true
	card_menu.clear()
	_add_menu_item("移出", MENU_ACTION_PRIMARY, ICON_REMOVE)
	_add_menu_item("信息", MENU_ACTION_INFO, ICON_INFO)
	_popup_menu_at(tile)


func _add_menu_item(label: String, id: int, icon_path: String) -> void:
	if ResourceLoader.exists(icon_path):
		var texture: Texture2D = load(icon_path) as Texture2D
		if texture != null:
			card_menu.add_icon_item(texture, label, id)
			return
	card_menu.add_item(label, id)


func _popup_menu_at(tile: CardTile) -> void:
	card_menu.reset_size()
	card_menu.position = Vector2i(
		int(tile.global_position.x),
		int(tile.global_position.y + tile.size.y),
	)
	card_menu.popup()


func _on_menu_id_pressed(id: int) -> void:
	if _deck == null or _menu_card_id.is_empty():
		return
	if id == MENU_ACTION_INFO:
		var card: CardData = CardDatabase.get_card(_menu_card_id)
		if card != null:
			info_dialog.show_card(card)
		return
	if id != MENU_ACTION_PRIMARY:
		return
	var result: Dictionary
	if _menu_from_deck:
		result = DeckManager.remove_card(_deck.deck_id, _menu_card_id)
	else:
		result = DeckManager.add_card(_deck.deck_id, _menu_card_id)
	_set_status(str(result.get("message", "")), not bool(result.get("ok", false)))
	_refresh_all()


func _on_save_pressed() -> void:
	if _deck == null:
		return
	var result: Dictionary = DeckManager.save_deck(_deck.deck_id)
	_set_status(str(result.get("message", "")), false)
	_refresh_header()


func _on_back_pressed() -> void:
	GameState.go_to_deck_list()


## 删除当前正在编辑的牌组：先弹确认框，确认后删除并返回牌组列表。
func _on_delete_pressed() -> void:
	if _deck == null:
		_set_status("当前没有可删除的牌组。", true)
		return
	var deck_id: String = _deck.deck_id
	var deck_name: String = _deck.deck_name
	delete_button.disabled = true
	var confirmed: bool = await ConfirmService.ask_yes_no(
		"确定删除牌组「%s」吗？删除后无法恢复。" % deck_name,
		"删除牌组",
		"删除",
		"取消",
	)
	if not is_inside_tree():
		return
	delete_button.disabled = false
	if not confirmed:
		_set_status("已取消删除。")
		return
	var result: Dictionary = DeckManager.delete_deck(deck_id)
	if not bool(result.get("ok", false)):
		_set_status(str(result.get("message", "删除牌组失败。")), true)
		return
	_deck = null
	GameState.go_to_deck_list()


func _set_status(message: String, is_error: bool = false) -> void:
	status_label.text = message
	status_label.add_theme_color_override(
		"font_color",
		Color(0.941, 0.549, 0.549) if is_error else Color(0.749, 0.780, 0.859),
	)


func _clear_grid(grid: GridContainer) -> void:
	for child: Node in grid.get_children():
		grid.remove_child(child)
		child.queue_free()
