@tool
extends McpTestSuite
## 双端确定性测试：同一副牌 + 同一颗种子，无论自己是 p 还是 z，两端的牌库/手牌顺序必须一致。suite = "determinism"。

const CardDatabaseScript := preload("res://scripts/core/card_database.gd")

var cards: Node = null
var p_hero: HeroData = null
var z_hero: HeroData = null


func suite_name() -> String:
	return "determinism"


func setup() -> void:
	cards = CardDatabaseScript.new()
	p_hero = HeroData.new()
	p_hero.hero_id = "test_p"
	p_hero.english_name = "test_p"
	p_hero.chinese_name = "测试P"
	p_hero.faction = "p"
	z_hero = HeroData.new()
	z_hero.hero_id = "test_z"
	z_hero.english_name = "test_z"
	z_hero.chinese_name = "测试Z"
	z_hero.faction = "z"


func teardown() -> void:
	if is_instance_valid(cards):
		cards.free()
	cards = null
	p_hero = null
	z_hero = null


func _make_card(card_id: String) -> void:
	var card := CardData.new()
	card.card_id = card_id
	card.card_namespace = "pvzh"
	card.english_name = card_id.get_slice(":", 1)
	card.chinese_name = card.english_name
	card.kind = "entity"
	card.cost = 1
	card.attack = 1
	card.health = 2
	card.shield = 0
	card.card_class = "grow"
	card.rarity = "rare"
	card.keywords = [] as Array[String]
	card.keyword_values = {}
	card.tribes = [] as Array[String]
	card.ability = ""
	card.ability_script = CardEffectScript.parse("")
	cards.cards[card_id] = card


func _deck(prefix: String) -> Array[String]:
	var ids: Array[String] = []
	for index: int in range(20):
		ids.append("pvzh:%s_%d" % [prefix, index % 5])
	return ids


func _hand_ids(engine: BattleEngine, side: String) -> Array:
	var state: BattlePlayerState = engine.players[side]
	var ids: Array = []
	for instance: BattleCardInstance in state.hand:
		ids.append(str(instance.card_id))
	return ids


func _deck_ids(engine: BattleEngine, side: String) -> Array:
	var state: BattlePlayerState = engine.players[side]
	var ids: Array = []
	for instance: BattleCardInstance in state.deck:
		ids.append(str(instance.card_id))
	return ids


func _make_engines(seed_value: int) -> Array[BattleEngine]:
	for index: int in range(5):
		_make_card("pvzh:alpha_%d" % index)
		_make_card("pvzh:beta_%d" % index)
	var alpha_deck: Array[String] = _deck("alpha")
	var beta_deck: Array[String] = _deck("beta")
	# host 视角：自己是 z，对手是 p。
	var host_engine := BattleEngine.new(cards, seed_value)
	host_engine.setup("z", z_hero, alpha_deck, p_hero, beta_deck, GameModeConfig.default_config())
	# challenger 视角：自己是 p，对手是 z。
	var peer_engine := BattleEngine.new(cards, seed_value)
	peer_engine.setup("p", p_hero, beta_deck, z_hero, alpha_deck, GameModeConfig.default_config())
	return [host_engine, peer_engine]


func test_deck_order_is_independent_of_player_side() -> void:
	var engines: Array = _make_engines(20261208)
	var host_engine: BattleEngine = engines[0]
	var peer_engine: BattleEngine = engines[1]
	assert_eq(
		_hand_ids(host_engine, "p"), _hand_ids(peer_engine, "p"),
		"p 方手牌顺序两端必须一致（否则联机一定分叉）"
	)
	assert_eq(_hand_ids(host_engine, "z"), _hand_ids(peer_engine, "z"), "z 方手牌顺序两端必须一致")
	assert_eq(_deck_ids(host_engine, "p"), _deck_ids(peer_engine, "p"), "p 方牌库顺序两端必须一致")
	assert_eq(_deck_ids(host_engine, "z"), _deck_ids(peer_engine, "z"), "z 方牌库顺序两端必须一致")


func test_setup_heroes_follow_side() -> void:
	var engines: Array = _make_engines(7)
	var host_engine: BattleEngine = engines[0]
	var peer_engine: BattleEngine = engines[1]
	assert_eq(host_engine.players["p"].hero.hero_id, "test_p", "p 方英雄应与阵营对应")
	assert_eq(host_engine.players["z"].hero.hero_id, "test_z")
	assert_eq(peer_engine.players["p"].hero.hero_id, "test_p")
	assert_eq(peer_engine.players["z"].hero.hero_id, "test_z")
	assert_eq(int(host_engine.players["p"].energy), int(peer_engine.players["p"].energy))
