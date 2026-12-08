@tool
extends McpTestSuite
## 环境光环授予（environment_grant_stats / _keyword / _keyword_persistent）的实体筛选测试。suite = "environment_grants"。

const CardDatabaseScript := preload("res://scripts/core/card_database.gd")

var cards: Node = null
var p_hero: HeroData = null
var z_hero: HeroData = null


func suite_name() -> String:
	return "environment_grants"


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


func _make_card(
	card_id: String,
	keywords: Array = [],
	keyword_values: Dictionary = {},
	tribes: Array = [],
) -> CardData:
	var card := CardData.new()
	card.card_id = card_id
	card.card_namespace = "pvzh"
	card.english_name = card_id.get_slice(":", 1)
	card.chinese_name = card.english_name
	card.kind = "entity"
	card.cost = 1
	card.attack = 2
	card.health = 3
	card.shield = 0
	card.card_class = "grow"
	card.rarity = "rare"
	var typed_keywords: Array[String] = []
	for keyword: Variant in keywords:
		typed_keywords.append(str(keyword))
	var typed_tribes: Array[String] = []
	for tribe: Variant in tribes:
		typed_tribes.append(str(tribe))
	card.keywords = typed_keywords
	card.keyword_values = keyword_values.duplicate(true)
	card.tribes = typed_tribes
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
	_make_card("pvzh:test_grant_filler")
	_make_card("pvzh:test_grant_deadly", ["deadly"])
	_make_card("pvzh:test_grant_pea", [], {}, ["pea"])
	_make_card("pvzh:test_grant_first_strike", ["first_strike"], {"first_strike": 2})
	var engine := BattleEngine.new(cards, 424242)
	engine.setup(
		"p",
		p_hero,
		_deck("pvzh:test_grant_filler", 12),
		z_hero,
		_deck("pvzh:test_grant_filler", 12),
		GameModeConfig.default_config(),
	)
	engine.confirm_mulligan("p")
	engine.confirm_mulligan("z")
	engine.phase = BattleEngine.PHASE_HAND
	engine.active_side = "p"
	return engine


func _summon(engine: BattleEngine, card_id: String) -> BattleEntity:
	return engine.summon_card("p", cards.cards[card_id], 0, BattleEngine.SLOT_NORMAL)


func test_grant_stats_filtered_by_keyword() -> void:
	var engine: BattleEngine = _started_engine()
	var deadly: BattleEntity = _summon(engine, "pvzh:test_grant_deadly")
	var pea: BattleEntity = _summon(engine, "pvzh:test_grant_pea")
	var context := EnvironmentEffectContext.new(engine, "p", 0)
	var deadly_attack_before: int = deadly.attack
	var pea_attack_before: int = pea.attack
	context.environment_grant_stats(1, 1, 0, "ally", "keyword == 'deadly'")
	assert_eq(deadly.attack, deadly_attack_before + 1, "带 deadly 的实体应获得 +1 攻")
	assert_eq(deadly.max_health, 4, "带 deadly 的实体应获得 +1 生命上限")
	assert_eq(pea.attack, pea_attack_before, "不带 deadly 的实体不应获得加成")
	assert_eq(pea.max_health, 3)


func test_grant_keyword_filtered_by_tribe() -> void:
	var engine: BattleEngine = _started_engine()
	var deadly: BattleEntity = _summon(engine, "pvzh:test_grant_deadly")
	var pea: BattleEntity = _summon(engine, "pvzh:test_grant_pea")
	var context := EnvironmentEffectContext.new(engine, "p", 0)
	context.environment_grant_keyword("amphibious", 1, "ally", "tribe == 'pea'")
	assert_true(pea.has_keyword("amphibious"), "豌豆实体应获得两栖")
	assert_false(deadly.has_keyword("amphibious"), "非豌豆实体不应获得两栖")


func test_grant_stats_filtered_by_keyword_value() -> void:
	var engine: BattleEngine = _started_engine()
	var first_strike: BattleEntity = _summon(engine, "pvzh:test_grant_first_strike")
	var pea: BattleEntity = _summon(engine, "pvzh:test_grant_pea")
	var context := EnvironmentEffectContext.new(engine, "p", 0)
	context.environment_grant_stats(0, 0, 2, "ally", "first_strike >= 2")
	assert_eq(first_strike.shield, 2, "先攻数值 >= 2 的实体应获得 2 防御")
	assert_eq(pea.shield, 0, "没有该词缀数值的实体不受影响")
	var too_high := EnvironmentEffectContext.new(engine, "p", 0)
	var before: int = first_strike.shield
	too_high.environment_grant_stats(0, 0, 2, "ally", "first_strike >= 3")
	assert_eq(first_strike.shield, before, "数值不满足的实体不受影响")


func test_persistent_grant_filtered_by_tribe() -> void:
	var engine: BattleEngine = _started_engine()
	var deadly: BattleEntity = _summon(engine, "pvzh:test_grant_deadly")
	var pea: BattleEntity = _summon(engine, "pvzh:test_grant_pea")
	var context := EnvironmentEffectContext.new(engine, "p", 0)
	context.environment_grant_keyword_persistent("invisible", 1, "ally", "tribe == 'pea'")
	assert_true(pea.has_keyword("invisible"), "豌豆实体应获得永久隐形")
	assert_false(deadly.has_keyword("invisible"))


func test_grant_stats_new_entity_gets_filtered_bonus() -> void:
	# 光环定义会残留：后来入场的实体也要按筛选条件吃加成。
	var engine: BattleEngine = _started_engine()
	var context := EnvironmentEffectContext.new(engine, "p", 0)
	context.environment_grant_stats(1, 0, 0, "ally", "keyword == 'deadly'")
	var later_pea: BattleEntity = _summon(engine, "pvzh:test_grant_pea")
	var later_deadly: BattleEntity = _summon(engine, "pvzh:test_grant_deadly")
	assert_eq(later_pea.attack, 2, "后入场的非 deadly 实体不吃加成")
	assert_eq(later_deadly.attack, 3, "后入场的 deadly 实体应吃加成")


func test_pseudocode_grant_with_filter() -> void:
	var engine: BattleEngine = _started_engine()
	var deadly: BattleEntity = _summon(engine, "pvzh:test_grant_deadly")
	var pea: BattleEntity = _summon(engine, "pvzh:test_grant_pea")
	var context := EnvironmentEffectContext.new(engine, "p", 0)
	var script: CardEffectScript = CardEffectScript.parse(
		"environment_grant_stats(1, 1, 0, 'ally', \"keyword == 'deadly'\")"
	)
	assert_false(script.has_errors(), "伪代码应能解析：%s" % [script.errors])
	var errors: Array[String] = script.run_on_play(context)
	assert_eq(errors.size(), 0, "运行不应报错：%s" % [errors])
	assert_eq(deadly.attack, 3, "带 deadly 的实体应 +1 攻")
	assert_eq(pea.attack, 2, "不带 deadly 的实体不变")


func test_card_filter_keyword_value_comparison() -> void:
	var card: CardData = _make_card("pvzh:test_grant_fs_filter", ["first_strike"], {"first_strike": 2})
	var filter := CardFilter.new()
	assert_true(filter.parse("first_strike >= 2"), "词缀数值比较应能解析：%s" % [filter.errors])
	assert_true(filter.matches(card), "先攻 2 应满足 >= 2")
	var strict := CardFilter.new()
	assert_true(strict.parse("first_strike >= 3"))
	assert_false(strict.matches(card), "先攻 2 不满足 >= 3")
	var with_keyword := CardFilter.new()
	assert_true(with_keyword.parse("keyword == 'first_strike' and first_strike == 2"))
	assert_true(with_keyword.matches(card), "词缀与数值可组合")
