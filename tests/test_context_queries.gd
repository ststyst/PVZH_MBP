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
