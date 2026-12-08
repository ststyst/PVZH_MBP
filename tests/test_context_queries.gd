@tool
extends McpTestSuite
## 效果上下文查询测试：`column_abs()`（环境自身列 / 实体列 / 无基准列）。suite = "context_queries"。

const CardDatabaseScript := preload("res://scripts/core/card_database.gd")

var cards: Node = null
var engine: BattleEngine = null


func suite_name() -> String:
	return "context_queries"


func setup() -> void:
	cards = CardDatabaseScript.new()
	engine = BattleEngine.new(cards, 1)


func teardown() -> void:
	engine = null
	if is_instance_valid(cards):
		cards.free()
	cards = null


func test_environment_column_abs() -> void:
	# 环境落在第 4 列（0 基索引 3）→ column_abs() 应返回 4。
	var context := EnvironmentEffectContext.new(engine, "p", 3)
	assert_eq(context.column_abs(), 4, "环境不带参数时应返回自身所在列（绝对 1~5）")
	assert_eq(context.column_abs(), context.environment_column + 1)


func test_entity_target_column_abs() -> void:
	var context := BattleEffectContext.new(engine, "p")
	var entity := BattleEntity.new()
	entity.column = 2
	entity.alive = true
	assert_eq(context.column_abs(entity), 3, "传实体时返回该实体所在列")
	entity.alive = false
	assert_eq(context.column_abs(entity), 0, "已离场/死亡实体返回 0")


func test_no_base_column_returns_zero() -> void:
	var context := BattleEffectContext.new(engine, "p")
	assert_eq(context.column_abs(), 0, "没有基准列（例如手牌/牌库被动）时返回 0")


func test_entity_context_uses_own_column() -> void:
	# 实体异能里 base_column 会被设成自身列，所以 column_abs() 也等于自身列。
	var context := BattleEffectContext.new(engine, "p")
	var owner_entity := BattleEntity.new()
	owner_entity.column = 0
	owner_entity.alive = true
	context.set_self_target(owner_entity)
	context.set_base_column(owner_entity.column)
	assert_eq(context.column_abs(), 1, "实体异能不带参数时读自身列")

func _make_card(card_id: String, cost: int = 1) -> CardData:
	var card := CardData.new()
	card.card_id = card_id
	card.card_namespace = "pvzh"
	card.english_name = card_id.get_slice(":", 1)
	card.chinese_name = card.english_name
	card.kind = "entity"
	card.cost = cost
	card.attack = 1
	card.health = 2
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
	_make_card("pvzh:test_query_filler", 1)
	var p_hero := HeroData.new()
	p_hero.hero_id = "test_p"
	p_hero.english_name = "test_p"
	p_hero.chinese_name = "测试P"
	p_hero.faction = "p"
	var z_hero := HeroData.new()
	z_hero.hero_id = "test_z"
	z_hero.english_name = "test_z"
	z_hero.chinese_name = "测试Z"
	z_hero.faction = "z"
	var started := BattleEngine.new(cards, 998877)
	started.setup(
		"p",
		p_hero,
		_deck("pvzh:test_query_filler", 12),
		z_hero,
		_deck("pvzh:test_query_filler", 12),
		GameModeConfig.default_config(),
	)
	started.confirm_mulligan("p")
	started.confirm_mulligan("z")
	started.phase = BattleEngine.PHASE_HAND
	started.active_side = "p"
	return started


func test_summon_matching_other_column_skips_base_column() -> void:
	var started: BattleEngine = _started_engine()
	# 环境在第 3 列（0 基索引 2）。
	var environment_context := EnvironmentEffectContext.new(started, "p", 2)
	var before: int = started.entities.size()
	environment_context.summon_matching_other_column("cost <= 99")
	assert_eq(started.entities.size(), before + 1, "应召唤出 1 个实体")
	var summoned: BattleEntity = started.entities[started.entities.size() - 1]
	assert_true(summoned.alive, "召唤出的实体应存活")
	assert_true(summoned.side == "p", "召唤到环境拥有者一侧")
	assert_true(summoned.column != 2, "不能落在环境自己所在列（%d）" % summoned.column)
	assert_true(summoned.column >= 0 and summoned.column < BattleEngine.COLUMN_COUNT)


func test_summon_matching_other_column_from_pseudocode() -> void:
	var started: BattleEngine = _started_engine()
	var environment_context := EnvironmentEffectContext.new(started, "z", 0)
	var script: CardEffectScript = CardEffectScript.parse(
		"when enter(side == 'ally'):\n\tsummon_matching_other_column(\"cost <= 99\")"
	)
	assert_false(script.has_errors(), "伪代码应能解析：%s" % [script.errors])
	var ally := BattleEntity.new()
	ally.side = "z"
	ally.column = 0
	ally.alive = true
	var before: int = started.entities.size()
	var errors: Array[String] = script.run_event(environment_context, "enter", ally)
	assert_eq(errors.size(), 0, "运行不应报错：%s" % [errors])
	assert_eq(started.entities.size(), before + 1, "事件里应召唤出 1 个实体")
	var summoned: BattleEntity = started.entities[started.entities.size() - 1]
	assert_true(summoned.column != 0, "不能落在环境自己所在列")