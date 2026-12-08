extends Node
## 战斗入口管理：推荐卡组加载、可用牌组筛选、开始“电脑随机卡组”对局。

const RECOMMENDED_FILE: String = "res://data/battle/recommended_decks.csv"
const DIFFICULTY_EASY: String = "easy"

var recommended_decks: RecommendedDecks = null
var current_battle: Dictionary = {}
## 当前正在进行的战斗界面（开发者测试接口用它找到战斗引擎）。
var active_battle_screen: Node = null


func _ready() -> void:
	reload_recommended_decks()


func reload_recommended_decks() -> void:
	recommended_decks = RecommendedDecks.new()
	recommended_decks.load_file(RECOMMENDED_FILE, CardDatabase, HeroDatabase)


## 可出战的玩家牌组：必须带有 default 标签。
func get_available_player_decks() -> Array[DeckData]:
	var result: Array[DeckData] = []
	var profile: PlayerProfile = GameState.profile
	if profile == null:
		return result
	for deck: DeckData in profile.decks:
		if deck.has_tag(DeckRules.TAG_DEFAULT):
			result.append(deck)
	return result


## 开始“电脑随机卡组对战”。成功时写入 current_battle，供战斗场景读取。
func start_vs_ai(player_deck_id: String, difficulty: String = DIFFICULTY_EASY) -> Dictionary:
	if difficulty != DIFFICULTY_EASY:
		return {"ok": false, "message": "暂只支持简单难度。"}
	var deck: DeckData = DeckManager.get_deck(player_deck_id)
	if deck == null:
		return {"ok": false, "message": "牌组不存在。"}
	if not deck.has_tag(DeckRules.TAG_DEFAULT):
		return {"ok": false, "message": "该牌组未满足默认规则，不能出战。"}
	if deck.card_count() == 0:
		return {"ok": false, "message": "该牌组为空，不能出战。"}
	var hero: HeroData = HeroDatabase.get_hero(deck.hero_id)
	if hero == null:
		return {"ok": false, "message": "牌组英雄不存在。"}
	var enemy: Dictionary = _pick_enemy_deck(hero.faction, hero.hero_id)
	if enemy.is_empty():
		return {"ok": false, "message": "没有可用的电脑推荐卡组（需要不同阵营）。"}
	current_battle = {
		"player_deck_id": deck.deck_id,
		"player_side": hero.faction,
		"player_hero_id": hero.hero_id,
		"player_deck_ids": deck.card_ids.duplicate(),
		"enemy_side": "z" if hero.faction == "p" else "p",
		"enemy_hero_id": str(enemy.get("hero_id", "")),
		"enemy_deck_ids": enemy.get("card_ids", []).duplicate(),
		"difficulty": difficulty,
		"is_ai": true,
	}
	return {"ok": true, "message": "对局已准备：%s vs %s" % [deck.deck_name, enemy.get("deck_name", "")]}


func clear_current_battle() -> void:
	current_battle = {}


## 开始局域网对战：match_info 来自 LanBattle 握手结果（双方各自已算好阵营/牌组）。
## 双端用同一个 battle_seed 跑同一套引擎（锁步），所以这里只做校验与写入 current_battle。
func start_network_battle(match_info: Dictionary) -> Dictionary:
	if not bool(match_info.get("is_network", false)):
		return {"ok": false, "message": "这不是联机对局信息。"}
	if not LanBattle.is_in_match():
		return {"ok": false, "message": "网络连接已断开。"}
	var player_hero: HeroData = HeroDatabase.get_hero(str(match_info.get("player_hero_id", "")))
	var enemy_hero: HeroData = HeroDatabase.get_hero(str(match_info.get("enemy_hero_id", "")))
	if player_hero == null or enemy_hero == null:
		return {"ok": false, "message": "英雄数据缺失，无法开始对局。"}
	var player_deck: Array = match_info.get("player_deck_ids", [])
	var enemy_deck: Array = match_info.get("enemy_deck_ids", [])
	if player_deck.is_empty() or enemy_deck.is_empty():
		return {"ok": false, "message": "牌组为空，无法开始对局。"}
	if str(match_info.get("player_side", "")) == "":
		return {"ok": false, "message": "没有分配到阵营。"}
	current_battle = match_info.duplicate(true)
	current_battle["is_ai"] = false
	return {
		"ok": true,
		"message": "对局开始：%s vs %s" % [
			player_hero.display_name(), enemy_hero.display_name(),
		],
	}


func _pick_enemy_deck(player_faction: String, player_hero_id: String = "") -> Dictionary:
	if recommended_decks == null:
		return {}
	var candidates: Array[Dictionary] = recommended_decks.decks_for_enemy(player_faction)
	# 开发者存档：允许相同阵营英雄对战，便于测试；优先选不同英雄，其次同英雄，最后回退跨阵营。
	if DeveloperTools.is_enabled():
		var same_faction: Array[Dictionary] = recommended_decks.decks_for_faction(player_faction)
		var other_hero: Array[Dictionary] = []
		for deck: Dictionary in same_faction:
			if str(deck.get("hero_id", "")) != player_hero_id:
				other_hero.append(deck)
		if not other_hero.is_empty():
			candidates = other_hero
		elif not same_faction.is_empty():
			candidates = same_faction
	if candidates.is_empty():
		return {}
	return candidates[randi() % candidates.size()]
