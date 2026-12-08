@tool
extends McpTestSuite
## 变形相关测试：变形后的新实体应触发入场异（含需要选目标的入场异）。suite = "transform"。

const CardDatabaseScript := preload("res://scripts/core/card_database.gd")

var cards: Node = null
var p_hero: HeroData = null
var z_hero: HeroData = null


func suite_name() -> String:
	return "transform"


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


func _make_card(card_id: String, ability: String = "", attack: int = 2, health: int = 3) -> CardData:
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
	card.keywords = [] as Array[String]
	card.keyword_values = {}
	card.tribes = [] as Array[String]
	card.ability = ability
	card.ability_script = CardEffectScript.parse(ability)
	cards.cards[card_id] = card
	return card


func _deck(card_id: String, count: int) -> Array[String]:
	var ids: Array[String] = []
	for _index: int in range(count):
		ids.append(card_id)
	return ids


func _started_engine() -> BattleEngine:
	_make_card("pvzh:transform_filler", "", 0, 1)
	var engine := BattleEngine.new(cards, 246810)
	engine.setup(
		"p",
		p_hero,
		_deck("pvzh:transform_filler", 12),
		z_hero,
		_deck("pvzh:transform_filler", 12),
		GameModeConfig.default_config(),
	)
	engine.confirm_mulligan("p")
	engine.confirm_mulligan("z")
	engine.phase = BattleEngine.PHASE_HAND
	engine.active_side = "p"
	return engine


func _entity_in_column(engine: BattleEngine, side: String, column: int) -> BattleEntity:
	for entity: BattleEntity in engine.entities:
		if entity.alive and entity.side == side and entity.column == column:
			return entity
	return null


func test_transformed_entity_fires_enter_ability() -> void:
	# 模仿者：友方实体入场时变形为它；变形出的新实体应触发自己的入场异。
	var engine: BattleEngine = _started_engine()
	_make_card("pvzh:probe_mimic", "when enter(side == 'ally'):\n\ttransform_into(self, event)")
	_make_card("pvzh:probe_tick", "when enter:\n\tgain_energy(2)")
	var mimic: BattleEntity = engine.summon_card("p", cards.cards["pvzh:probe_mimic"], 0, BattleEngine.SLOT_NORMAL)
	engine.call("_fire_event", "enter", mimic)
	assert_true(mimic.alive, "模仿者应入场")
	assert_eq(mimic.card.card_id, "pvzh:probe_mimic", "模仿者自己入场时不应变形")
	assert_false(cards.cards["pvzh:probe_mimic"].ability_script.has_errors(), "模仿者伪代码应能解析")
	var energy_before: int = engine.players["p"].energy
	var tick_entity: BattleEntity = engine.summon_card("p", cards.cards["pvzh:probe_tick"], 1, BattleEngine.SLOT_NORMAL)
	engine.call("_fire_event", "enter", tick_entity)
	var transformed: BattleEntity = _entity_in_column(engine, "p", 0)
	assert_true(transformed != null, "第 1 列应还有实体")
	assert_eq(transformed.card.card_id, "pvzh:probe_tick", "模仿者应变形为 probe_tick")
	# 原玉米投手 + 变形出来的玉米投手各触发一次入场异（各 +2 费用）。`n	assert_eq(engine.players["p"].energy, energy_before + 4, "变形后的入场异应触发（两次 +2 费用）")


func test_transformed_entity_choice_enter_engine_picks_target() -> void:
	# 变形后入场异里要选目标时，引擎应自动选出目标（而不是静默什么都不做）。
	var engine: BattleEngine = _started_engine()
	_make_card("pvzh:probe_mimic2", "when enter(side == 'ally'):\n\ttransform_into(self, event)")
	_make_card("pvzh:probe_chooser", "when enter:\n\tchoose(1, 'enemy_entities')\n\tbuff_stats(chosen, -1, -1)")
	var enemy: BattleEntity = engine.summon_card("z", cards.cards["pvzh:transform_filler"], 2, BattleEngine.SLOT_NORMAL)
	engine.call("_fire_event", "enter", enemy)
	enemy.attack = 3
	enemy.health = 4
	enemy.max_health = 4
	var mimic2: BattleEntity = engine.summon_card("p", cards.cards["pvzh:probe_mimic2"], 0, BattleEngine.SLOT_NORMAL)
	engine.call("_fire_event", "enter", mimic2)
	var chooser: BattleEntity = engine.summon_card("p", cards.cards["pvzh:probe_chooser"], 1, BattleEngine.SLOT_NORMAL)
	engine.call("_fire_event", "enter", chooser)
	var transformed: BattleEntity = _entity_in_column(engine, "p", 0)
	assert_true(transformed != null and transformed.card.card_id == "pvzh:probe_chooser", "应变成 probe_chooser")
	# 原 probe_chooser 和变形出来的副本各触发一次入场异（都自动选中同一个敌人）→ -2/-2。`n	assert_eq(enemy.attack, 1, "需要选目标的入场异应真的生效（两次攻击 -1）")
	assert_eq(enemy.health, 2, "需要选目标的入场异应真的生效（两次生命 -1）")
