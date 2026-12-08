@tool
extends McpTestSuite
## 标志物测试：`坚不可摧`（英雄免伤 + 回合开始清零）与 `turn_number()` 查询。suite = "markers"。

const CardDatabaseScript := preload("res://scripts/core/card_database.gd")

var cards: Node = null
var p_hero: HeroData = null
var z_hero: HeroData = null


func suite_name() -> String:
	return "markers"


func setup() -> void:
	cards = CardDatabaseScript.new()
	p_hero = HeroData.new()
	p_hero.hero_id = "test_p_hero"
	p_hero.english_name = "test_p_hero"
	p_hero.chinese_name = "测试 P 英雄"
	p_hero.faction = "p"
	z_hero = HeroData.new()
	z_hero.hero_id = "test_z_hero"
	z_hero.english_name = "test_z_hero"
	z_hero.chinese_name = "测试 Z 英雄"
	z_hero.faction = "z"


func teardown() -> void:
	if is_instance_valid(cards):
		cards.free()
	cards = null
	p_hero = null
	z_hero = null


func _make_card(card_id: String, attack: int = 1, health: int = 3) -> CardData:
	var card := CardData.new()
	card.card_id = card_id
	card.card_namespace = "pvzh"
	card.english_name = card_id.get_slice(":", 1)
	card.chinese_name = card.english_name
	card.kind = "entity"
	card.cost = 1
	card.attack = attack
	card.health = health
	card.shield = 0
	card.card_class = "grow"
	card.rarity = "rare"
	card.keywords = []
	card.keyword_values = {}
	card.tribes = []
	card.ability = ""
	card.ability_script = CardEffectScript.parse("")
	cards.cards[card_id] = card
	return card


func _deck(card_id: String, count: int) -> Array[String]:
	var ids: Array[String] = []
	for _index: int in range(count):
		ids.append(card_id)
	return ids


func _started_engine() -> BattleEngine:
	_make_card("pvzh:test_filler_marker", 0, 1)
	var engine := BattleEngine.new(cards, 12345)
	engine.setup(
		"p",
		p_hero,
		_deck("pvzh:test_filler_marker", 12),
		z_hero,
		_deck("pvzh:test_filler_marker", 12),
		GameModeConfig.default_config(),
	)
	engine.confirm_mulligan("p")
	engine.confirm_mulligan("z")
	engine.phase = BattleEngine.PHASE_HAND
	engine.active_side = "p"
	return engine


func test_unbreakable_blocks_hero_damage() -> void:
	var engine: BattleEngine = _started_engine()
	var state: BattlePlayerState = engine.players["p"]
	var health_before: int = state.hero_health
	state.add_marker(BattleEngine.MARKER_UNBREAKABLE, 1)
	engine.damage_hero("p", 5)
	assert_eq(state.hero_health, health_before, "坚不可摧层数 > 0 时英雄不掉血")
	# 护盾也不该被消耗
	state.hero_shield = 3
	engine.damage_hero("p", 5)
	assert_eq(state.hero_shield, 3, "坚不可摧时护盾不消耗")
	assert_eq(state.hero_health, health_before)
	assert_eq(state.marker_count(BattleEngine.MARKER_UNBREAKABLE), 1, "伤害不会消耗坚不可摧层数")


func test_without_unbreakable_damage_applies() -> void:
	var engine: BattleEngine = _started_engine()
	var state: BattlePlayerState = engine.players["p"]
	var health_before: int = state.hero_health
	engine.damage_hero("p", 3)
	assert_eq(state.hero_health, health_before - 3, "没有坚不可摧时正常掉血")


func test_turn_start_clears_both_sides() -> void:
	var engine: BattleEngine = _started_engine()
	engine.players["p"].add_marker(BattleEngine.MARKER_UNBREAKABLE, 2)
	engine.players["z"].add_marker(BattleEngine.MARKER_UNBREAKABLE, 1)
	assert_eq(engine.players["p"].marker_count(BattleEngine.MARKER_UNBREAKABLE), 2)
	engine._resolve_turn_start()
	assert_eq(engine.players["p"].marker_count(BattleEngine.MARKER_UNBREAKABLE), 0, "回合开始清空 P 的坚不可摧")
	assert_eq(engine.players["z"].marker_count(BattleEngine.MARKER_UNBREAKABLE), 0, "回合开始清空 Z 的坚不可摧")


func test_unbreakable_added_by_turn_start_ability_survives() -> void:
	# 回合开始先清零、再派发 turn_start 事件：本回合新获得的坚不可摧要留到下一个回合开始。
	var engine: BattleEngine = _started_engine()
	var ability: String = "when turn_start:\n\tadd_marker('坚不可摧', 1)"
	var card: CardData = _make_card("pvzh:test_turn_marker", 1, 3)
	card.ability = ability
	card.ability_script = CardEffectScript.parse(ability)
	assert_false(card.ability_script.has_errors(), "测试能力应能解析")
	engine.summon_card("p", card, 0, BattleEngine.SLOT_NORMAL)
	# 模拟“上一回合留下的层数”。
	engine.players["p"].add_marker(BattleEngine.MARKER_UNBREAKABLE, 2)
	engine._resolve_turn_start()
	assert_eq(
		engine.players["p"].marker_count(BattleEngine.MARKER_UNBREAKABLE), 1,
		"旧层数应被清零，回合开始新加的 1 层应保留"
	)


func test_turn_number_query() -> void:
	var engine: BattleEngine = _started_engine()
	var context := BattleEffectContext.new(engine, "p")
	assert_eq(context.turn_number(), engine.turn, "turn_number() 返回引擎当前回合数")
	assert_eq(engine.turn, 1)
	var script: CardEffectScript = CardEffectScript.parse(
		"if turn_number() >= 1:\n\tadd_marker('探针回合', 1)"
	)
	assert_false(script.has_errors(), "turn_number() 应能解析：%s" % [script.errors])
	var errors: Array[String] = script.run_on_play(context)
	assert_eq(errors.size(), 0, "运行不应报错：%s" % [errors])
	assert_eq(engine.players["p"].marker_count("探针回合"), 1, "伪代码里应能按回合数做判断")
