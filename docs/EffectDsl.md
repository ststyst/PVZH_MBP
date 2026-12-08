# 卡牌能力 DSL 完整参考（方案 D）

> 本文件按「语法 → 作用域 → 事件 → 原语 → 目标选择 → 筛选 → 查询 → 词缀/Buff → 例子 → 约定与坑」分类组织。
> 写卡前先看第 2 节（作用域）和第 13 节（约定与坑），改 DSL 实现后请同步更新本文件。

## 事实来源（文档与代码不一致时以代码为准）

| 内容 | 文件 |
|---|---|
| 语法、事件/选择器/原语/查询名单 | `scripts/data/effects/effect_parser.gd`（`EVENTS` / `SELECTORS` / `PRIMITIVES` / `QUERIES` / `FACT_NAMES`） |
| 语句与原语的执行语义 | `scripts/data/effects/effect_runner.gd` |
| 目标解析、查询、场地与环境 | `scripts/battle/battle_effect_context.gd`（+ `environment_effect_context.gd` / `base_effect_context.gd` / `zone_card_effect_context.gd` / `recording_effect_context.gd`） |
| 按卡牌种类的校验规则 | `scripts/data/effects/card_effect_script.gd::validate_for_kind()` |
| 卡牌筛选 / 词缀筛选 | `scripts/data/effects/card_filter.gd`、`keyword_filter.gd` |
| 词缀注册表 / Buff 注册表 | `scripts/data/card_keywords.gd`、`scripts/data/card_buffs.gd` |
| 报错去处 | 载入时进 `CardDatabase.load_errors`；卡包编译时进 `CardSetCompiler` 的 `errors`（有错则该卡被丢弃、整包当作失败） |

---

## 目录

1. [语法基础](#1-语法基础)
2. [作用域：实体 / 锦囊 / 环境 / 区域被动](#2-作用域实体--锦囊--环境--区域被动)
3. [事件（`when`）](#3-事件when)
4. [原语目录（按用途分类）](#4-原语目录按用途分类)
5. [目标选择](#5-目标选择)
6. [条件筛选](#6-条件筛选)
7. [读取实体与场地信息（事实与查询）](#7-读取实体与场地信息事实与查询)
8. [词缀](#8-词缀)
9. [Buff / Debuff](#9-buff--debuff)
10. [标志物](#10-标志物)
11. [例子库](#11-例子库)
12. [与 UI / 拖拽出牌的约定](#12-与-ui--拖拽出牌的约定)
13. [书写规则与常见坑](#13-书写规则与常见坑)
14. [实现与校验](#14-实现与校验)

---

## 1. 语法基础

### 1.1 语句与块

- 一行一条语句；缩进块（推荐 4 空格或 1 个 Tab，同一块内保持一致）表示从属关系。
- `:` 后只写一条语句也算块（单行写法）。
- `;` **等价于换行**，可以把多条语句写在一行。
- `#` 到行尾是注释，注释行不影响缩进。
- 空行忽略。

```text
# 多行块
when enter:
	gain_energy(1)
	deal_damage(enemy_hero, 2)

# 单行块
when enter: gain_energy(1)

# 分号
x = 1; y = 2; deal_damage(chosen, x + y)
```

### 1.2 表达式与运算符

| 类别 | 写法 | 说明 |
|---|---|---|
| 四则运算 | `+ - * /` | 整数运算；`/` 为整除；除数为 0 记录运行错误 |
| 比较 | `== != < <= > >=` | 返回布尔 |
| 逻辑 | `and` `or` `not` | 可组合，`not` 优先级高 |
| 字面量 | `1`、`'enemy'`、`"enemy"`、`true`、`false` | 字符串单双引号都可以 |
| 括号 | `( ... )` | 改变优先级，例如 `2 + 3 * 2` = 8、`(2 + 3) * 2` = 10 |

### 1.3 变量

```text
x = 2 + 3 * 2          # 8
damage = 2
damage = damage + 1    # 3
target = chosen        # 保存目标句柄
selector = 'enemy_entities'
choose(1, selector)
destroy(chosen)
```

- 变量可以保存：数字、字符串、布尔、**实体句柄**、**目标数组**（如 `for_each` 的结果、`entities_matching(...)`）。
- 变量只在**同一次执行**内有效（一次打出 / 一次事件触发）；不同事件之间不共享。
- 同一个名字可重复赋值，后值覆盖前值。
- 循环变量名不能与关键字、选择器、事实变量重名（解析期直接报错）。

### 1.4 控制结构（属于语句，不是原语）

| 语句 | 语法 | 说明 |
|---|---|---|
| 条件分支 | `if 条件:` / `elif 条件:` / `else:` | `elif` 可连续；条件里可读事实变量与查询函数 |
| 循环（次数） | `repeat(n):` | 重复执行整块，n 夹在 0~100（`MAX_REPEAT`） |
| 循环（目标数组） | `for_each(目标数组) as 名称:` | 对数组里每个目标执行整块，块内可直接读该目标的事实变量；可嵌套（内层遮蔽外层） |

```text
for_each(all_enemies) as e:
	if health <= 3:          # 读的是 e 的当前生命
		destroy(e)
	else:
		deal_damage(e, 1)

repeat(3):
	deal_damage(random_enemy, 1)
```

---

## 2. 作用域：实体 / 锦囊 / 环境 / 区域被动

### 2.1 三种卡牌的区别

| 种类 | 能力写在哪 | 何时执行 | 允许的顶层声明 |
|---|---|---|---|
| **实体**（kind=`entity`） | 必须写在 `when` 事件块里 | 实体在场上触发对应事件时 | `evolve(...)` / `base()` / `aura_buff` / `aura_hand_cost` / `aura_spell_cost` / `double_death_effects()` / `in_hand()` / `in_deck()`；其他顶层语句会被判非法 |
| **锦囊**（kind=`spell`） | 顶层语句 | 打出时执行一次 | 只能是顶层语句；**禁止 `when` 事件块**；禁止 `evolve/base/aura/双亡语/in_hand/in_deck` |
| **环境**（kind=`environment`） | 顶层语句（放置时一次）+ `when` 事件块（该列事件） | 放置到某列时执行顶层；之后按列响应事件 | **允许 `when`**；禁止 `evolve/base/aura/双亡语/in_hand/in_deck`（这些是实体牌专属声明） |

> 环境牌可以理解为「**不占放置位置的实体**」：能写的原语、查询、筛选、事件与实体基本相同，区别只是它落在列上而不是格子上，且没有 `self` 实体句柄。
>
> 实体的「入场」指 `when enter:`；墓碑实体被埋时不触发 `enter`，埋入时触发 `when tombstone_enter:`，揭示后触发 `tombstone_reveal` 再触发 `enter`。

### 2.2 区域被动：`in_hand()` / `in_deck()`

实体牌可以用 `in_hand()` / `in_deck()` 声明「这张牌**在手牌/牌库里**时也监听战场事件」，声明写在顶层，之后跟 `when` 事件块：

```text
in_hand()

when ally_die(zone == 'hand' and side == 'ally'):
	gain_attack(1)
	reduce_cost(1)
```

规则与边界（都有 `tests/test_zone_passive.gd` 覆盖）：

- `zone` 事实是**监听者自己所在的区域**（`'hand'` / `'deck'`），不是事件目标所在的区域。`in_hand()` 里写 `zone == 'deck'` 永远不成立，反之亦然；不写 `zone` 时两种区域都会响应。
- 事件里的 `self` = **这张牌的区域实例**（`BattleCardInstance`）。`gain_attack` / `reduce_cost` / `buff_stats(self, ...)` 改的是实例的 `attack_bonus` / `cost_delta` / `health_bonus`，**打出时折进实体**（攻/血在召唤时生效），手牌显示与 UI 也会立刻带上。
- **同一张牌在场上时不响应这些事件**：`in_hand()` / `in_deck()` 的 `when` 块只由区域派发（`_fire_zone_event` / `_trigger_zone_ally_death`），`_fire_event` 会跳过带区域作用域的实体。所以「在手牌里加攻、打出后还想要别的能力」要分成两张牌。
- 区域被动能收到的事件：`hand_played`（打出任意手牌后，无事件目标）、`ally_attack_gained`（友方攻击力**提升**时）、`drawn` / `environment_played`（英雄句柄为目标）、以及所有以实体为目标的战场事件（`enter` / `die` / `ally_die` / `damaged` / `attack` / `turn_start` / `turn_end` …）。**无目标的阶段事件（`*_phase_start/end`）不会派发到区域被动**。
- 每个副本独立记账：手里有两张同名卡，只有实例自己会被加/减。

真实卡牌范例见 §11.10（芦荟队长）。

### 2.3 光环：`aura_*`

| 声明 | 参数 | 效果 |
|---|---|---|
| `aura_buff(...)` | `side, buff_id, min_offset, max_offset, exclude_self[, filter[, attack[, health[, shield[, source_filter]]]]]` | 给范围内实体挂 Buff 和/或提供攻击/生命/防御加成 |
| `aura_hand_cost(...)` | `side, filter, delta` | 修改手牌费用（按筛选，多个来源相加） |
| `aura_spell_cost(...)` | `side, delta` | 修改锦囊费用 |

### 2.4 进化、底座与双亡语

```text
evolve("name == 'gnoll'")
when evolved:
	apply_buff(self, "invincible")

base()
when mounted:
	apply_buff(mounted, "frozen")

double_death_effects()
```

- `evolve(filter)`：实体牌可放置到已有友方实体位置；**只有原实体满足筛选时**才触发新实体的 `when evolved`。
- `when evolved` 与 `when enter` 一样可以写 `choose(...)` 选目标：进化放置会先放下新实体、把 `enter` 与 `evolved` 一起挂起，等玩家选完目标再依次结算。
- `base()`：允许其他**非底座**实体打出到该位置；底座被移除、触发底座自己的 `when mounted`（`self`=底座、`mounted`/`event`=新实体）。**新实体不继承底座的攻击/生命/防御**（2026-11-29 起）。
- 进化放置到底座上时顺序：先结算底座 `mounted` → 再判断进化条件 → 触发 `evolved`；底座能力导致新实体离场/死亡时不再触发进化。
- `double_death_effects()`：自身存活时，同阵营实体死亡触发**两次** `die`。
- 进化/底座的「放到已有实体上」只对**打出**生效，移动仍走普通组队/合法位置规则。

### 2.5 环境的执行细节

- 放置成功 → `_run_script()` 执行环境牌顶层语句（`base_column` = 该列、阵营 = 放置方）→ 触发 `environment_played`（事件目标是打出方英雄）→ UI 收到 `environment_changed`。
- **`when` 事件**（2026-12-07 起开放）：引擎 `_fire_environment_event()` 按列读取该列的环境卡，`has_event(event_name)` 成立就构造 `EnvironmentEffectContext` 执行：
  - 实体事件（`enter` / `die` / `damaged` / `attack` / …）：只在**事件实体与环境同列**时触发；
  - `turn_start` / `turn_end`：每列触发一次（`_fire_environment_turn_event`）；
  - 英雄句柄/无目标事件：没有列的概念，**每个环境各响应一次**；`hero_damaged` 环境不监听（避免按列重复 5 次）。
- 环境的阵营基准 = 放置方（`environment_owners`）；初始环境没有打出者，`caster_side` 为空、视为中立，不能执行判断 ally/enemy 的效果。
- **阶段事件**（`hand_phase_start` / `spell_phase_start` / `combat_phase_start` / `turn_end_phase_*` / `special_phase_*`）：每个阶段边界整场派发一次，环境**每列各响应一次**（用 `phase` / `phase_side` 判断阶段与阵营）。
- 环境持续效果用 `environment_grant_keyword` / `environment_grant_keyword_persistent` / `environment_grant_stats`（见 4.4）；它们与 `when` 事件可以同时使用。
- 环境里没有实体 `self` 句柄；也没有目标选择界面，`chosen` 恒为空，所以 `choose(...)` 在环境里拿不到目标（可以写，但不会产生选择结果）。
- 初始环境（高地/水池）受 `protected_environments = ["highground", "water"]` 保护，不能被覆盖；`environment_keyword_filters = {"water": "amphibious"}` 限制水池列只能放两栖。

---

## 3. 事件（`when`）

### 3.1 事件全表（38 个）

| 事件 | 触发时机 | `event` 指向 | 备注 |
|---|---|---|---|
| `enter` | 实体入场（含召唤/揭示/变形后的入场） | 入场实体 | 延迟入场（见 12.3）在选完目标后触发 |
| `tombstone_enter` | 实体以墓碑形式入场 | 该实体 | 此时**不**触发 `enter` |
| `tombstone_reveal` | 墓碑被揭示 | 该实体 | 之后紧接着触发 `enter` |
| `die` | 实体死亡结算 | 死亡实体 | 被 `remove_entity` 移出战场不触发 |
| `ally_die` | 友方实体死亡 | 死亡实体 | 区域被动可用 `zone` 判断手牌/牌库 |
| `attack` | 攻击者开始一次攻击 | 攻击者 | 只触发一次（广域打击等多段也只一次） |
| `attacked` | 某个目标被攻击命中 | 被命中实体 | 多目标时每个存活目标各一次 |
| `after_attack` | 一次攻击动作结束 | 攻击者 | 攻击后结算 |
| `extra_attack` | 额外攻击开始（`force_attack`/狂热等） | 攻击者 | 双重打击第二段、普通攻击不触发 |
| `damaged` | 实体受到伤害 | 受伤实体 | 可读 `damage_source` / `damage_amount` / `damage_source_is_entity` |
| `damage_dealt` | 本次结算**确实造成了有效伤害**后 | 伤害来源实体 | 可读 `damage_targets`（被打中的目标数组） |
| `healed` | 实体被治疗 | 被治疗实体 | |
| `health_changed` | 实体生命变化 | 该实体 | |
| `attack_changed` | 实体攻击力变化 | 该实体 | |
| `hero_damaged` | 英雄实际受到伤害（已扣护盾/免疫后） | 英雄句柄（`hero:p` / `hero:z`） | 可读 `damage_source` / `damage_amount` |
| `turn_start` | 回合开始结算：按列（第 1 列→第 5 列）、每列 Z 先 P 后，对每个存活实体各触发一次 | 该实体 | 默认只响应自己；环境按列各触发一次 |
| `turn_end` | 回合结束结算：顺序同 `turn_start`（按列、Z 先 P 后，逐实体） | 该实体 | 之后才结算混乱进化、环境 `turn_end`、隐形 -1、临时 Buff 移除 |
| `position_changed` | 实体移动位置后 | 该实体 | |
| `buff_applied` | 实体获得 Buff | 该实体 | |
| `buff_removed` | 实体失去 Buff | 该实体 | |
| `evolved` | 进化成功 | 进化后的新实体 | 只有筛选匹配才触发 |
| `mounted` | 有实体打到 `base()` 实体上（或进化放置） | 新实体 | `self` 是底座（可能已离场），由底座能力监听 |
| `transformed` | 实体变形（`transform`）为新实体后 | 新实体 | |
| `hand_transformed` | 手牌变形（`transform_hand`）后 | 无（null） | |
| `drawn` | 抽牌后 | 抽牌方英雄句柄 | |
| `hand_played` | 打出任意手牌（含实体/锦囊/环境）后 | 无（null） | 区域事件 |
| `environment_played` | 环境牌成功打出/放置并改变某列环境 | 打出/放置方英雄句柄 | `clear_environment` 不触发 |
| `ally_attack_gained` | 友方实体攻击力**提升**（减攻不触发） | 该友方实体 | 由 `buff_stats` 一类改动触发；手牌/牌库被动常用 |
| `hand_phase_start` / `hand_phase_end` | 出牌阶段开始/结束（双方各一次，z 先 p 后） | 无（null） | 用 `phase_side` 判断是哪一方的阶段 |
| `spell_phase_start` / `spell_phase_end` | 锦囊与环境阶段开始/结束（z 方） | 无（null） | 同上 |
| `combat_phase_start` / `combat_phase_end` | 战斗阶段开始/结束 | 无（null） | `phase_side` 为空 |
| `turn_end_phase_start` / `turn_end_phase_end` | 回合结束阶段开始/结束 | 无（null） | `phase_side` 为空 |
| `special_phase_start` / `special_phase_end` | 特殊回合阶段开始/结束 | 无（null） | `phase_side` 为空 |

### 3.2 事件过滤

```text
when enter(side == 'enemy' and attack > 3):
	deal_damage(event, 2)

when damaged(damage_amount >= 3):
	apply_buff(self, "invincible")

when hero_damaged(side == 'ally'):
	gain_energy(1)
```

- 括号里是普通表达式，可用事实变量（见 7.2）与查询函数（见 7.1）。
- 过滤条件里的事实变量读的是**事件目标**（`event`）的当前值；`side` 相对技能拥有者（`'ally'` / `'enemy'`）。
- 事件默认只响应「自己」（`event == self`）；监听其他实体必须加过滤条件或使用 `ally_*` / `hero_*` 事件。
- 环境/底座是例外：环境监听自己所在列、底座监听挂载（见 2.4/2.5）。

### 3.3 连锁与结算顺序

- 每个事件触发都是一个独立的连锁节点，引擎有**连锁上限**（`effect_resolution_limit = 100`），超过会强制结束后续连锁并写日志。
- 有效伤害在结算过程中先记录、稍后统一触发 `damage_dealt`（`_flush_damage_dealt`）；`damage_targets` 里可能包含已被消灭的实体（效果里用 `is_entity` / `alive` 语义时自行判断）。
- 同一事件多个监听者按实体列表顺序执行；监听者执行中新增的实体不会在本轮事件里重复触发。

### 3.4 墓碑（`tombstone` / `buried`）完整写法

**生命周期**（对应 `docs/BattleRules.md`「墓碑」小节）：

1. 实体带 `tombstone` 词缀入场：`summon_card` 先结算入场词缀 → 施加 `buried`（1 层）→ 触发 `tombstone_enter`；**此时不触发 `enter`**。
2. 墓碑存在期间：`damage_entity` 返回 0、`can_target` 为 false；对手看不到实体信息（属性显示为 `buried`），只看到己方已花费费用（`hidden_energy_spent`）。
3. Z 方锦囊与环境阶段**开始时**（`spell_phase_start` 之后）统一揭示：所有墓碑按**列号升序**逐个处理；每个墓碑依次：
   - 移除 `buried`；
   - 若带 `frozen_tombstone`：移除该 Debuff，并施加 `frozen`（1 层）；
   - 触发 `tombstone_reveal`；
   - 触发 `enter`。
4. 全部揭示完后清空双方的隐藏费用显示，再统一结算死亡；揭示前已经死亡/离场的实体不会揭示。

**CSV 示例**（`keywords` 里写 `tombstone`）：

```csv
english_name,chinese_name,kind,cost,attack,health,shield,class,rarity,keywords,tribes,ability,description,deck_includable,art_path,animation
grave_filler,掘墓人,entity,3,2,2,0,guardian,unknown,tombstone,root,"when tombstone_enter: draw_cards(1)",,1,,
```

**能力示例**（三个事件各一段；每个事件块内要用 `chosen` 必须在本块里 `choose`）：

```text
# 埋入时（尚未入场，不触发 enter；可以抽牌、给标记等）
when tombstone_enter:
	draw_cards(1)

# 揭示时（先于 enter；此时 buried 已移除，可正常成为目标/结算）
when tombstone_reveal:
	deal_damage(all_enemies, 1)
	apply_buff(self, "invincible")

# 揭示后的正式入场（tombstone_reveal 之后）
when enter:
	gain_energy(1)

# 给自己挂“冻结墓碑”：揭示时先获得 frozen 再走入场结算
when tombstone_enter:
	apply_buff(self, "frozen_tombstone")
```

**墓碑相关查询/选择器**：

```text
# 我方所有墓碑（对方不可见，只能由己方效果使用）
for_each(buried_entities) as e:
	buff_stats(e, 1, 1)

# 双方所有墓碑（例如全场清墓）
for_each(all_buried) as e:
	destroy(e)

# 基准列上的墓碑（含敌方）；适合“本列有墓碑时”
for_each(buried_in_column) as e:
	draw_cards(1)

# 相对基准列的范围内、指定阵营的墓碑
for_each(buried_in_columns('enemy', -1, 1)) as e:
	deal_damage(e, 1)

# 打乱我方墓碑的位置（≥2 个才生效；直接交换 列/格位，不触发 position_changed）
shuffle_buried_positions(hero)
```

- `tombstone_enter` 触发时实体**已经在场上**（占位、会被 `entities_in_column` 等查询算进去），只是 `enter` 还没发生。
- 只有「带 `tombstone` 词缀入场」会自动触发 `tombstone_enter`；用 `apply_buff(target, 'buried')` 手动埋入**不**触发它（需要时自己在同一效果里补处理）。
- 墓碑不能攻击、不能被伤害/指定，也不会被选为普通攻击目标（该列只剩墓碑时攻击者打英雄）；`force_attack` 对墓碑失败；消灭类效果（`destroy`）仍可选中墓碑（用于清墓）。

---

## 4. 原语目录（按用途分类）

> 原语只能作为**语句**调用；查询函数（第 7 节）才能出现在表达式里。
> 参数下标从 1 开始；`[ ]` 表示可选参数；坐标/偏移约定见每行说明。

### 4.1 伤害 / 治疗 / 护盾 / 消灭

| 原语 | 参数 | 说明 |
|---|---|---|
| `deal_damage(target, amount)` | 目标、数值 | 造成伤害；目标可以是数组（逐个结算） |
| `heal(target, amount)` | 目标、数值 | 治疗，不超过上限 |
| `gain_shield(target, amount)` | 目标、数值 | 加防御（`shield`） |
| `gain_max_health(target, delta)` | 目标、增减值 | 修改生命上限（实体或英雄） |
| `destroy(target)` | 目标 | 消灭：把生命设为 0，该效果的事件结算完**立刻**判定死亡（触发 `die`） |
| `remove_entity(target)` | 目标 | 移出战场，**不触发死亡/亡语** |
| `deal_damage_each(target, d1[, d2, …])` | 目标数组、伤害序列 | 目标逐个承受对应伤害；伤害列表不够时重复最后一个 |
| `damage_column(amount[, offset])` | 数值、可选相对列偏移 | 对基准列偏移位置结算：该列没有敌方实体则打敌方英雄，否则打更靠前的敌方实体 |
| `damage_column_relative(amount, direction[, offset])` | 数值、`'front'`/`'back'`、可选相对列偏移 | 打「基准列 + 偏移」那一列的**前排**（普通位）或**后排**（组队位）实体；该列只有一个敌人时无论前后都命中 |

### 4.2 数值与词缀

| 原语 | 参数 | 说明 |
|---|---|---|
| `buff_stats(target, attack, health)` | 目标、攻/血增减 | 持久修改（进实体数值） |
| `give_keyword(target, keyword[, value])` | 目标、词缀 id、可选数值 | 赋予词缀；已有同词缀则累加数值（先攻 2 + 先攻 3 = 5）；受词缀白名单限制 |
| `apply_buff(target, buff_id[, amount])` | 目标、Buff id、可选层数 | 施加内置 Buff/Debuff |
| `remove_buff(target, buff_id)` | 目标、Buff id | 解除 Buff |
| `temp_buff(target, attack, health, shield[, keyword[, keyword_value]])` | 目标、三项增益、可选词缀 | 临时增益，**回合结束时整体移除**；与环境/持久增益分别记账 |
| `gain_attack(amount)` | 数值 | 修改**当前卡牌实例**的攻击（手牌/牌库被动用），打出后折进实体 |
| `reduce_cost(amount)` | 数值 | 修改当前卡牌实例的费用（最低 0，手牌被动用） |
| `force_attack(target)` | 实体 | 让该实体按当前列目标额外攻击一次（冰冻/墓碑时失败） |

### 4.3 召唤

| 原语 | 参数 | 说明 |
|---|---|---|
| `summon(card_name)` | 英文名 | 在合法位置召唤一个 |
| `summon(card_name, column)` | 英文名、列 | 法术/环境用**绝对列 1~5**；实体异能用**相对自身列偏移 -4~4**（0=本列） |
| `summon(card_name, min_column, max_column)` | 英文名、列范围 | 在范围内随机尝试合法列 |
| `summon(card_name, min_column, max_column, preference)` | 同上 + 偏好 | `'no_enemy'` 优先没有敌方实体的列、`'has_enemy'` 优先有敌方实体的列；找不到时回退随机 |
| `summon_matching(filter)` | 卡牌筛选表达式 | 在自身位置（实体列/格；锦囊选中列/格）召唤符合筛选的随机实体 |
| `summon_matching(filter, column)` | 筛选、列 | 指定列召唤（坐标约定同上） |
| `summon_matching(filter, min, max)` | 筛选、列范围 | 范围内随机顺序尝试 |
| `summon_matching(…, keyword_text)` | 末尾可选词缀（逗号分隔） | 先赋词缀再入场：词缀参与放置判定并持久保留 |
| `summon_matching_other_column(filter[, keyword_text])` | 筛选、可选词缀 | 在**基准列以外**的随机一列召唤（环境 = 自己所在列以外、实体 = 自身列以外、锦囊 = 选中列以外）；其它列按随机顺序逐个尝试，全都不合法就静默失败 |

### 4.4 环境

| 原语 | 参数 | 说明 |
|---|---|---|
| `place_environment(offset, card_name)` | 相对列偏移、环境英文名 | 在基准列偏移处放置环境；受保护环境不可覆盖；失败静默返回 false |
| `clear_environment([offset])` | 可选相对列偏移 | 把该列环境清回中立默认环境；不触发 `environment_played` |
| `environment_grant_stats(attack, health, shield, side_filter[, filter])` | 三项数值、`'ally'`/`'enemy'`/`'all'`、可选实体筛选 | 当前环境给**同列**符合条件的实体加数值（含上限/护盾），之后进入同列的实体自动获得；环境被覆盖/清除或实体离开时撤销。`filter` 是卡牌筛选表达式（词缀/词缀数值/流派等，见 §6），如 `"keyword == 'deadly'"`、`"tribe == 'pea'"`、`"first_strike >= 2"` |
| `environment_grant_keyword(keyword, value, side_filter[, filter])` | 词缀、数值、阵营过滤、可选实体筛选 | 同列临时授予词缀（内部 `temp_<keyword>` buff，`value` 层数）；撤销时机同上；`filter` 用法同上 |
| `environment_grant_keyword_persistent(keyword, value, side_filter[, filter])` | 同上 | 只给**当时**同列且满足 `filter` 的实体永久词缀，环境更换后仍保留 |

### 4.5 手牌 / 牌库 / 费用

| 原语 | 参数 | 说明 |
|---|---|---|
| `draw_cards(count[, cost_delta])` | 数量、可选费用修正 | 施放方从牌库顶抽牌 |
| `draw_cards(target, count[, cost_delta])` | 英雄（`hero`/`enemy_hero`）、数量、可选费用修正 | 指定阵营抽牌 |
| `draw_matching_cards(target, count, filter[, cost_delta])` | 英雄、数量、筛选、可选费用修正 | 从目标牌库随机搜寻符合条件的牌 |
| `add_random_cards_to_deck(target, count, filter[, cost_delta[, keyword[, attack[, health[, shield[, keyword_value]]]]]])` | 见左 | 从卡牌数据库筛随机牌塞进目标牌库（随机位置），可内联改费用/赋词缀/加数值 |
| `add_random_cards_to_hand(target, count, filter[, …同上])` | 同上 | 塞进目标手牌随机位置 |
| `put_card_on_deck_top(target, filter[, keyword[, attack[, health[, shield[, keyword_value]]]]])` | 见左 | 创造一张符合筛选的牌放到目标牌库顶 |
| `put_hand_card_on_deck_top(target, filter)` | 英雄、筛选 | 把目标手牌中符合筛选的一张移到牌库顶 |
| `reduce_hand_costs(side, filter, delta)` | 阵营、筛选（空字符串 = 全部）、增减值 | 修改某阵营手牌费用（`delta` 为负 = 减费），影响所有符合筛选的手牌实例 |
| `gain_energy(amount)` | 数值 | 获得费用 |

### 4.6 位置 / 变形 / 其他

| 原语 | 参数 | 说明 |
|---|---|---|
| `move_entity(target)` | 实体 | 出牌时由玩家选择移动位置（限该实体所属半场、排除当前位置） |
| `move_entity(target, column, slot)` | 实体、列(0~4)、位置(0 普通 / 1 组队) | 直接移动；成功触发 `position_changed` |
| `move_entity_by(target, column_delta)` | 实体、相对列偏移 | 沿列方向相对移动（负数向左），保持原格位；不合法时静默失败 |
| `set_attack(target, value)` | 实体、数值 | 直接把攻击力设为 value（不低于 0），用于“基础攻击力变为 X” |
| `transform_into(target, source)` | 目标实体、来源实体 | 把 target 变形为 source 这张牌（原位置召唤同名牌；target 与 source 相同则不做）。新实体会**正常触发 `enter` 异能** |
| `transform(target, filter)` | 实体、卡牌筛选 | 移除目标并在原位置召唤符合筛选的随机实体（触发 `transformed`） |
| `transform_hand(side, old_filter, new_filter)` | 阵营、旧筛选、新筛选 | 把符合旧筛选的手牌替换为新筛选的随机牌（触发 `hand_transformed`） |
| `shuffle_buried_positions(target)` | 英雄 | 随机打乱该阵营墓碑的列位置 |
| `choose_column()` | — | 锦囊：要求玩家选择一列（`chosen_column` 生效） |
| `choose(count, selector)` | 数量、选择器 | 声明由玩家选择最多 N 个目标（`chosen` 为目标数组），见第 5 节。**没有玩家选择流程的入场（变形 / 效果召唤 / AI）会自动随机选出 N 个**，不会静默失效 |

### 4.7 光环与特殊声明

| 声明 | 参数 | 说明 |
|---|---|---|
| `aura_buff(side, buff_id, min_offset, max_offset, exclude_self[, filter[, attack[, health[, shield[, source_filter]]]]])` | 见左 | 光环：范围内实体挂 Buff / 加数值 |
| `aura_hand_cost(side, filter, delta)` | 阵营、筛选、费用修正 | 光环：改手牌费用 |
| `aura_spell_cost(side, delta)` | 阵营、费用修正 | 光环：改锦囊费用 |
| `evolve(filter)` | 卡牌筛选 | 实体牌专属：可放置到已有友方实体位置 |
| `base()` | — | 实体牌专属：允许其他实体放下并触发 `mounted` |
| `double_death_effects()` | — | 双亡语 |
| `in_hand()` / `in_deck()` | — | 区域被动声明 |

---

## 5. 目标选择

### 5.1 `choose(count, selector)`

- `count` = **最多**选择数量（不是必须选满）。
- 玩家在 UI 上点选目标，结果数组放到 `chosen`。
- 锦囊的 `choose` 写在顶层；实体入场能力的 `choose` 写在 `when enter:` 里。
- 如果效果里用到 `chosen` 却没有任何 `choose(...)`，校验会报错（实体牌事件）；锦囊没有这个检查。
- 没有合法候选时：实体入场能力候选为空会**自动跳过**（见 12.3）；锦囊的 `choose` 必须拿到合法目标才能结算，候选为空或目标不在候选池时会报「目标无效」，**不扣费、牌留在手里**。

```text
choose(2, 'enemy_entities')
deal_damage(chosen, 3)
```

### 5.2 `chosen_if` / `choose_if` / `choose_column`

| 写法 | 说明 |
|---|---|
| `choose_if(条件)` | 先让玩家选，再按条件过滤（例如只保留最高攻击力目标） |
| `chosen_if(条件)` | 同上，作为目标参数用在原语里 |
| `choose_column()` | 锦囊要求选择一列；之后 `chosen_column` 生效，基准列变为该列 |

### 5.3 选择器全表（24 个）

| 选择器 | 含义 |
|---|---|
| `self` | 技能拥有者（实体） |
| `event` | 触发事件的实体/英雄句柄 |
| `chosen` | 玩家选择的目标数组 |
| `damage_source` | 伤害来源（`damaged` / `hero_damaged` 事件） |
| `damage_targets` | 本次有效伤害的目标数组（`damage_dealt`） |
| `hero` / `enemy_hero` | 我方英雄 / 敌方英雄句柄 |
| `all_enemies` | 所有存活敌方实体 |
| `random_enemy` | 随机一个存活敌方实体 |
| `all_allies` | 所有存活友方实体（含自身） |
| `other_allies` | 除自身外的存活友方实体 |
| `random_ally` | 随机一个存活友方实体 |
| `mounted` | 底座挂载事件里的新实体 |
| `all_allies_and_hero` | 所有友方实体 + 我方英雄 |
| `all_entities` | 所有存活实体（双方） |
| `all_heroes_and_entities` | 双方英雄 + 所有存活实体 |
| `enemy_entities` | 敌方实体（与 `all_enemies` 同义，用于筛选入口） |
| `enemy_hero_or_entities` | 敌方英雄 + 敌方实体 |
| `frozen_enemies` | 被冰冻的敌方实体 |
| `injured_allies` | 未满血的友方实体 |
| `buried_entities` | 所有墓碑实体 |
| `buried_in_column` | 基准列上的墓碑实体 |
| `all_buried` | 所有墓碑实体（与 `buried_entities` 同义，用于筛选入口） |
| `random_enemy_in_column_or_hero` | 基准列上的随机敌方实体；该列没有则敌方英雄 |

### 5.4 多目标与目标数量

- 多目标原语（`deal_damage` / `heal` / `buff_stats` / `give_keyword` / `apply_buff` 等）接受目标数组，会**逐个**结算。
- 只接受单目标的原语（`apply_buff` / `remove_buff` / `force_attack` / `move_entity` / `remove_entity` 等）在数组里有多项时会结算失败并记录运行错误。
- 空目标数组：什么都不发生，也不报错。
- `choose_if` / `chosen_if` / `highest` / `lowest` 返回的也是数组，可直接传给原语。

---

## 6. 条件筛选

### 6.1 卡牌筛选表达式（`CardFilter`）

用于 `evolve(filter)`、`transform(target, filter)`、`summon_matching(filter)`、`entities_matching(...)`、`add_random_cards_to_*`、`put_card_on_deck_top`、`aura_buff` 的 `filter` / `source_filter` 参数，以及 `environment_grant_stats` / `environment_grant_keyword` / `environment_grant_keyword_persistent` 的可选筛选参数。

**语法**：`字段 运算符 值`，支持 `and` / `or` / `not`（也接受 `&&` / `||`）与括号；字符串单双引号均可，比较不区分大小写。

| 字段 | 取值 | 说明 |
|---|---|---|
| `name` | 英文名 | `name == 'fireball'` |
| `kind` | `entity` / `spell` / `environment`（也接受英文名匹配） | 卡牌种类 |
| `rarity` | `normal` / `rare` / `super rare` / `legend` | 稀有度字符串 |
| `class` | 职业 id | 如 `'soldier'` |
| `category` / `class_category` | 职业类别 | 如 `'pea'` |
| `keyword` | 词缀 id | 含「拥有」语义 |
| `tribe` | 流派 id | 含「拥有」语义 |
| **词缀 id 直接当字段** | 该词缀的**数值** | 如 `first_strike >= 2`、`mole == 1`（没有该词缀数值按 0 处理，字段名必须是合法词缀 id） |
| `cost` | 整数 | 支持 `== != < <= > >=` |
| `attack` / `health` / `slot` | 整数 | **只对在场实体筛选有效**（`entities_matching` 等），卡牌数据库里没有这些字段时按 0 处理 |
| `deck_includable` | `true` / `false` | 是否可编入牌组 |

- **默认要求可编入牌组**：没有显式写 `deck_includable` 条件时，匹配会自动排除不可编入牌组的牌（令牌等）；要包含令牌子请显式写 `deck_includable == false`。环境光环/`aura_buff` 这类「在场筛选」不套这条限制。
- 筛选写法错误不会崩，能力不生效并在运行错误里记录原因。

```filter
kind == 'spell' and rarity == 'rare'
class == 'smarty' or class == 'guardian'
keyword == 'team_up' and not tribe == 'pet'
deck_includable == false
cost <= 3 and kind == 'entity'
first_strike >= 2 and tribe == 'pea'
```

### 6.2 词缀筛选（`KeywordFilter`）

用于场地关键词限制（`environment_keyword_filters`）等「只允许某类词缀」的场景：

```filter
amphibious
amphibious and not frozen
(amphibious or flying) and not demon
```

### 6.3 常用筛选入口

| 写法 | 说明 |
|---|---|
| `entities_matching(filter)` | 全场存活实体里筛 |
| `entities_matching(范围, filter)` | 先在范围（`all_allies` / `enemy_entities` / `entities_in_column(...)` / 事件数组等）里取候选，再按筛选 |
| `summon_matching(filter[, column])` | 召唤符合筛选的随机实体 |
| `summon_matching_other_column(filter)` | 在自身列以外的随机一列召唤（用于「另一条随机线」类效果） |
| `evolve(filter)` | 进化可放置的原实体筛选 |
| `highest(集合, 数值名[, 条件])` / `lowest(...)` | 收窄 + 取极值 |

```text
# 敌方里带寒霜且当前费用 <= 3 的
deal_damage(entities_matching(enemy_entities, "keyword == 'frost' and cost <= 3"), 2)
```

---

## 7. 读取实体与场地信息（事实与查询）

### 7.1 查询函数（可出现在表达式里，93 个）

| 查询 | 参数 | 说明 |
|---|---|---|
| `attack(t)` / `health(t)` / `max_health(t)` | 目标 | 当前攻击 / 当前生命 / 生命上限 |
| `shield(t)` / `defense(t)` | 目标 | 防御（两者等价） |
| `cost(t)` | 目标 | 当前费用 |
| `has_tribe(tribe[, t])` | 流派 id、可选目标 | 是否拥有该流派 |
| `has_keyword(keyword[, t])` | 词缀 id、可选目标 | 是否拥有该词缀 |
| `keyword_value(keyword[, t])` | 词缀 id、可选目标 | 词缀数值（没有为 0） |
| `has_buff(buff_id[, t])` | Buff id、可选目标 | 是否拥有该 Buff |
| `is_entity(t)` | 目标 | 是否为实体句柄 |
| `environment_kind([t])` | 可选目标 | 该列环境 id（`highground`/`water`/`default`/环境牌英文名） |
| `environment_owner([t])` | 可选目标 | 该列环境归属：`'ally'` / `'enemy'` / `'neutral'` |
| `entities_matching(filter)` / `entities_matching(范围, filter)` | 见 6.3 | 返回实体数组 |
| `highest(集合, 数值名[, 条件])` / `lowest(...)` | 见 7.3 | 极值目标数组 |
| `highest_attack(side)` / `lowest_attack(side)` / `highest_health(side)` / `lowest_health(side)` | `'ally'`/`'enemy'` | 该阵营极值实体 |
| `entities_in_column(min, max, side[, min_attack])` | 相对列范围、阵营、可选最低攻击 | 基准列偏移范围内的实体 |
| `buried_in_columns(side, min, max)` | 阵营、相对列范围 | 范围内的墓碑实体 |
| `count_buff_in_columns(side, min, max, buff_id)` | 阵营、列范围、Buff | 范围内带该 Buff 的实体数量 |
| `random_targets(count, selector)` | 数量、选择器 | 从选择器结果里随机取 N 个 |
| `marker_count(name[, target])` | 标志物名、可选英雄 | 英雄标志物数量 |
| `energy_gained()` | — | 本次结算中获得的费用量 |
| `hero_health([target])` | 可选英雄 | 英雄当前生命 |
| `turn_number()` | — | 当前回合数（从 1 开始）；任何上下文都能用，用于按回合数做条件 |
| `column_abs([target])` | 可选目标实体 | 绝对列 1~5：传实体 → 该实体所在列；**不传 → 「基准列」**（实体异能 = 自身列、**环境 = 它自己所在列**、锦囊 = 选中/打出的列）；无法确定返回 0 |
| `front_enemy()` | — | 基准列上“靠前”的敌方实体句柄；没有则返回 null（可用 `is_entity` 判空） |
| `min(a, b)` / `max(a, b)` | 数值 | 取小/取大 |

**单参数 vs 双参数**：单参数读「当前作用域目标」（事件触发者 / `for_each` 当前目标）；显式传第二个参数则读指定实体。

### 7.2 事实变量（事件过滤与 `for_each` 块内可直接读取，20 个 + `keyword_values`）

| 事实 | 含义 |
|---|---|
| `side` | 相对技能拥有者：`'ally'` / `'enemy'` |
| `class` | 职业 id |
| `tribes` | 流派数组 |
| `keywords` | 词缀数组 |
| `keyword_values` | 词缀数值字典 |
| `buffs` | Buff id 数组 |
| `attack` / `health` / `max_health` | 当前攻击 / 当前生命 / 生命上限 |
| `shield` / `defense` | 防御（等价） |
| `cost` | 当前费用 |
| `column` | 相对基准列（实体/环境以自身列或选中列为 0；无基准时为绝对 1~5） |
| `column_abs` | 绝对列 1~5 |
| `slot` | 0 = 普通位，1 = 组队位 |
| `turn` | 当前回合数 |
| `entered_this_turn` | 是否本回合入场 |
| `zone` | 触发区域（`'hand'` / `'deck'` / `'environment'` 等） |
| `loop_index` / `loop_count` / `loop_target` | `for_each` 的当前序号（0 起）/ 总数 / 当前目标 |

事件里额外可读：

| 事实 | 用于 |
|---|---|
| `damage_amount` | 本次伤害量（`damaged` / `hero_damaged`） |
| `damage_source_is_entity` | 伤害来源是否为实体 |
| `phase` | 阶段事件（`*_phase_start` / `*_phase_end`）里的阶段 id：hand / spell / combat / turn_end / special |
| `phase_side` | 阶段所属阵营相对本能力拥有者：`'ally'` / `'enemy'`；无阵营阶段（战斗/回合结束）为空字符串 |

### 7.3 `highest` / `lowest` 规则

```text
# 当前攻击力最高的敌方实体（并列全返回）
deal_damage(highest(enemy_entities, "attack"), 3)

# 只看当前生命 >= 5 的敌方，取防御最高的，冻住
apply_buff(highest(all_enemies, "shield", "health >= 5"), "frozen")

# 当前费用最低的敌方实体（并列全返回）
apply_buff(lowest(all_enemies, "cost"), "frozen")
```

- 第二个参数是数值名：`attack` / `health` / `max_health` / `shield`(=`defense`) / `cost` 等。
- 第三个参数是可选的**逐目标条件**，条件里可读该目标自己的事实。
- 并列极值的实体**全部返回**；空集合返回空数组（原语无操作）。
- 只按数值挑，不检查锦囊免疫等目标限制；具体原语仍按自身规则过滤。

---

## 8. 词缀

共 **27** 个（`scripts/data/card_keywords.gd`）。`value != true` 的条目表示该词缀可以带数值（如 `first_strike:2`、`mole:3`）。

| id | 中文 | 带数值 | 说明 |
|---|---|---|---|
| `first_strike` | 先攻 | 是 | 攻击时先对敌方英雄造成对应数值的伤害，再执行正常攻击 |
| `deadly` | 致命 | 否 | 伤害类型增加致命；命中没有无敌的实体时直接消灭 |
| `strikethrough` | 穿透 | 否 | 攻击时对其所在列的所有敌方实体以及敌方英雄造成伤害 |
| `bullseye` | 必中 | 否 | 造成的伤害增加必中；必中伤害不增加充能护盾充能 |
| `double_strike` | 双重打击 | 否 | 战斗回合攻击两次；第一次与效果/死亡结算完仍存活才攻击第二次 |
| `overshoot` | 溅射 | 是 | 攻击时同时对所在列相邻两列的所有实体造成对应数值的伤害 |
| `frenzy` | 狂热 | 否 | 攻击击杀被命中的敌方实体后再攻击一次 |
| `untrickable` | 免疫锦囊 | 否 | 不能被锦囊牌指定 |
| `spell_immune` | 锦囊免疫 | 否 | 不会成为锦囊目标，锦囊效果和伤害无法影响它 |
| `hero_counter` | 克制英雄 | 是 | 所在列没有敌方实体时获得对应数值的临时攻击加成 |
| `hero_guard` | 守护英雄 | 否 | 在场时我方英雄受到的伤害改由自身承受（选当前生命最高的守护实体） |
| `hero_ward` | 英雄壁垒 | 否 | 在场时我方英雄生命值不会低于 1 |
| `invincible` | 无敌 | 否 | 入场时获得无敌 Buff |
| `hunt` | 捕猎 | 否 | 敌方实体入场时尝试移动到该实体所在列 |
| `amphibious` | 两栖 | 否 | 可在水池等要求两栖的环境位置打出或移动 |
| `debuff_immune` | 免疫负面 | 否 | 不会获得 Debuff |
| `tombstone` | 墓碑 | 否 | 入场时埋入墓碑；Z 方锦囊阶段**开始**时按列揭示并结算入场 |
| `invisible` | 隐形 | 是 | 数值 > 0 时免疫不带必中的伤害；回合结束数值 -1 |
| `triple_strike` | 三连打 | 否 | 攻击时依次攻击左列、自身列、右列；不合法列跳过 |
| `frost` | 寒霜 | 否 | 伤害类型增加冰冻攻击；命中实体获得冰冻 Debuff |
| `wide_strike` | 广域打击 | 否 | 攻击时对所有列结算；只触发一次 `attack`；命中英雄只充能一次 |
| `mole` | 内鬼 | 是 | 攻击时先对我方英雄造成等同数值的伤害 |
| `thorns` | 反伤 | 是 | 受到实体攻击时对攻击来源造成对应数值的伤害 |
| `team_up` | 组队 | 否 | 可与已有友方实体同列；打出时可挤开原实体 |
| `spell_phase_entity` | 锦囊阶段可打出 | 否 | 允许在锦囊/环境阶段作为实体牌打出 |
| `chaos_evolution` | 混乱进化 | 否 | 回合结束时变形为费用 +1、职业类别相同的随机实体并保留该词缀 |
| `chaos_hand` | 混乱手牌 | 否 | 手牌中回合开始时变形为费用 +1、职业类别与类型相同的随机手牌并保留该词缀 |

- 词缀通过 CSV 的 `keywords` 列（逗号分隔）或 `give_keyword` / `summon_matching(..., keyword_text)` 赋予。
- 词缀叠加规则：同名词缀数值相加（先攻 2 + 先攻 3 = 先攻 5）；无词缀白名单限制的场合可任意赋予，非法组合记录运行错误。

---

## 9. Buff / Debuff

共 **8** 个内置（`scripts/data/card_buffs.gd`），用 `apply_buff` / `remove_buff` / `temp_buff` / `has_buff` 操作。

| id | 中文 | 类型 | 说明 |
|---|---|---|---|
| `frozen` | 冰冻 | Debuff | 无法攻击；战斗回合该列结算完成后解除 |
| `invincible` | 无敌 | Buff | 不受伤害；仍可被消灭效果选中并正常消灭；该列结算完成后解除 |
| `spell_immune` | 临时锦囊免疫 | Buff | 不会成为锦囊目标，锦囊效果和伤害无法影响 |
| `hatred` | 仇恨 | Buff | 受到实体伤害时消灭伤害来源 |
| `life_force` | 生命力量 | Buff | 提供额外生命值（具体见注册表） |
| `buried` | 墓碑 | 状态 | 实体以墓碑形式存在，按列揭示后才入场 |
| `bounce` | 弹回 | 状态 | 结算时被移出战场（用于弹回效果） |
| `frozen_tombstone` | 冰冻墓碑 | 状态 | 冰封的墓碑，揭示时额外结算 |

- `temp_buff` 施加的数值/词缀在**回合结束时整体移除**；与环境授予、持久增益分别记账。
- Debuff 会被 `debuff_immune` 免疫。

---

## 10. 标志物（Marker）

标志物是**挂在玩家英雄身上**的通用计数器：`BattlePlayerState.markers`（名称 → 整数），与 Buff 完全无关（Buff 挂在战场实体上）。

- 名称**不注册**，任意字符串；建议用稳定、可读的名字（内置常量见下表）。
- 数量可以为负；不会自动消耗，只能靠 `remove_marker` 或引擎自己的清理规则归零。
- `add_marker(name, amount[, target])` / `remove_marker(name, amount[, target])`：缺省我方英雄；`target` 可以是 `hero` / `enemy_hero` / 任意实体句柄（按所属阵营取英雄）。
- `marker_count(name[, target])` 查询；`engine.get_markers(side)` 可拿整份快照（调试/联机）。
- `add_marker` 会刷新界面（手牌数值可能随之变化），但**标志物本身不会自动显示**；需要展示时由 UI 自己读 `get_markers` / `marker_count`。

### 10.1 内置标志物

| 名称（代码常量） | 施加方式 | 效果 | 清理 |
|---|---|---|---|
| `fatigue`（`MARKER_FATIGUE`，疲劳） | 牌库为空导致 `draw_cards` / `draw_matching_cards` 抽牌失败时各 +1（手牌满/中止抽牌造成的不加） | 回合开始（含首回合）对己方英雄造成等同层数的伤害，走 `damage_hero`：守护实体会替英雄承受，护盾/免疫规则照常 | 不自动减少 |
| `中止抽牌`（`MARKER_DRAW_BLOCK`） | 卡牌效果 `add_marker('中止抽牌', n)`（如伞花） | 层数 > 0 时：`draw_cards`、`draw_matching_cards`、`add_random_cards_to_hand` 全部失败；不影响创造到牌库/牌库顶、超能力发放、弹回手牌、`put_hand_card_on_deck_top`、疲劳伤害 | 每个**非特殊**阶段结束时清零（z/p 出牌、锦囊、战斗、回合结束）；特殊回合阶段结束**不清零**；`clear_draw_block_markers()` 只把 >0 置 0 |
| `军阀点数`（`MARKER_WARLORD`） | 卡牌效果 `add_marker('军阀点数', n)` | 该阵营**手牌中的实体牌**实时获得等同层数的攻击/生命加成（界面显示用 `get_display_stats`；`effective_hand_attack` 只含实例加成、不含军阀点数）；打出时把层数加进实体攻击与生命上限（攻击 ≥0、生命上限 ≥1） | 不自动减少 |
| `坚不可摧`（`MARKER_UNBREAKABLE`） | 卡牌效果 `add_marker('坚不可摧', n)` | 层数 > 0 时该阵营**英雄不受任何伤害**（`damage_hero` 直接返回：先攻/疲劳/内鬼/普通伤害全免，护盾与充能护盾都不消耗）；对实体不生效 | 每次**回合开始**时双方英雄都清零（`_clear_unbreakable_markers()`，在 `turn_start` 事件派发之前，所以本回合新获得的层数能撑到下一回合开始） |

> 完整规则（含精确清理时机、疲劳伤害结算、军阀点数钳制）见 `docs/BattleRules.md`「标志物」；本文只列伪代码用法。

### 10.2 用法示例

```text
# 计数：每次友方实体死亡 +1
when ally_die:
	add_marker("死亡计数", 1)

# 读取/阈值
if marker_count("死亡计数") >= 3:
	draw_cards(1)

# 给敌方英雄加标记（适用于“给对手上压力”的卡）
add_marker("压力", 2, enemy_hero)

# 消耗：移除 1 层（remove_marker 内部 = 加负数）
remove_marker("压力", 1, enemy_hero)

# 实体句柄也可以作为 target（按该实体所属阵营）
add_marker("压力", 1, event)

# 内置标志物示例：军阀点数
add_marker("军阀点数", 1)
if marker_count("军阀点数") >= 3:
	add_marker("fatigue", 1)
```

### 10.3 未来新增标志物

1. **只给卡牌逻辑用**：直接用任意字符串 + `add_marker` / `remove_marker` / `marker_count`，无需改代码；但必须把名称、含义、施加者、清理规则登记到 `docs/BattleRules.md`「标志物」表。
2. **要引擎读取（像疲劳/中止抽牌/军阀点数）**：在 `battle_engine.gd` 增加 `MARKER_*` 常量与读写点，明确：
   - 存在哪一方（施放者/敌方/双方）；
   - 叠加规则（正负、上限、是否自动消耗）；
   - 清理时机（哪个阶段结束/回合结束/永不）；
   - 是否影响手牌展示或 UI 提示（需要时在 `add_marker` 后发 `changed`，必要时给界面加角标）；
   - 测试用例 + 文档（本文 §10.1 与 `docs/BattleRules.md`）。
3. 命名建议：内置用英文/固定中文常量；卡牌自定义用稳定中文或英文短名，避免与内置重名。

---

## 11. 例子库

### 11.1 锦囊：单体/群体伤害

```text
# 单体：打一个敌方实体 3 点
choose(1, 'enemy_entities')
deal_damage(chosen, 3)

# 全体：对所有敌方实体 2 点
deal_damage(all_enemies, 2)

# 按目标当前生命分流
choose(1, 'enemy_entities')
if health <= 3:
	destroy(chosen)
else:
	deal_damage(chosen, 4)
```

### 11.2 锦囊：治疗 / 护盾

```text
heal(all_allies, 2)
gain_shield(hero, 1)
heal(entities_matching(injured_allies, "tribe == 'pea'"), 3)
```

### 11.3 锦囊：召唤

```text
summon('gnoll')
summon('gnoll', 3)
summon('gnoll', 2, 4, 'has_enemy')
summon_matching("kind == 'entity' and cost <= 2")
summon_matching("tribe == 'pea'", 3, "amphibious")
```

```text
# 环境：本列有友方实体入场 → 在「另一条随机线」召唤一个符合筛选的随机实体
# 环境事件天然只监听自己所在列；side 以环境拥有者为基准。
when enter(side == 'ally'):
	summon_matching_other_column("kind == 'entity' and cost <= 2")
```

### 11.4 锦囊：多目标

```text
choose(2, 'enemy_entities')
deal_damage(chosen, 2)

choose(1, 'enemy_hero_or_entities')
if is_entity(chosen):
	deal_damage(chosen, 3)
else:
	deal_damage(chosen, 1)
```

### 11.5 实体：入场 / 死亡 / 攻击

```text
when enter:
	gain_energy(1)
	deal_damage(enemy_hero, 1)

when die:
	deal_damage(all_enemies, 2)

when attack:
	apply_buff(event, "frozen")

when attacked:
	deal_damage(damage_source, 1)
```

### 11.6 实体：入场选目标（入场能力需要玩家选目标）

```text
when enter:
	choose(2, 'other_allies')
	buff_stats(chosen, 1, 1)
```

> UI 约定：拖到空位先放下实体、`enter` 延迟；再选目标点「确认目标」。候选为空时自动跳过（见 12.3）。

### 11.7 实体：光环

```text
# 同列友方 +1 攻击
aura_buff('ally', '', 0, 0, true, "kind == 'entity'", 1, 0, 0)

# 手牌费用 -1（按筛选）
aura_hand_cost('ally', "kind == 'entity'", -1)

# 锦囊费用 -1
aura_spell_cost('ally', -1)
```

### 11.8 实体：进化 / 底座

```text
evolve("name == 'gnoll'")
when evolved:
	gain_attack(2)

base()
when mounted:
	apply_buff(mounted, "frozen")
```

### 11.9 环境

```text
# 本列友方 +1 攻击、+1 生命（环境存在时生效）
environment_grant_stats(1, 1, 0, 'ally')

# 本列全体获得致命
environment_grant_keyword('deadly', 1, 'all')

# 只给带 deadly 的友方 +1/+1；只给豌豆友方两栖；只给先攻 >= 2 的友方 +2 防御
environment_grant_stats(1, 1, 0, 'ally', "keyword == 'deadly'")
environment_grant_keyword('amphibious', 1, 'ally', "tribe == 'pea'")
environment_grant_stats(0, 0, 2, 'ally', "first_strike >= 2")

# 放置时顺手给本列友方回血
heal(entities_in_column(0, 0, 'ally'), 2)

# when 事件：敌方实体进入本列时受 2 点伤害（环境 = 不占位置的实体）
when enter(side == 'enemy'):
	deal_damage(event, 2)

# when 事件：每个回合结束治疗本列友方 1 点（每列触发一次）
when turn_end:
	heal(entities_in_column(0, 0, 'ally'), 1)

# 监听环境牌被打出（事件目标是打出方英雄）
when environment_played(side == 'enemy'):
	add_marker('敌方环境', 1)
```

### 11.10 手牌 / 牌库被动

芦荟队长（旧卡表 `aloe_captain`，2/3 稀有卡，`smarty`）——手牌被动的完整范例：

```text
in_hand()
when hand_played:
	gain_attack(1)
when ally_attack_gained:
	buff_stats(self, 0, 1)
```

- CSV 写法（`ability` 列，换行与缩进照抄）：

  ```csv
  aloe_captain,芦荟队长,entity,3,2,3,0,smarty,rare,"","","in_hand()
  when hand_played:
      gain_attack(1)
  when ally_attack_gained:
	  buff_stats(self, 0, 1)","在手牌中：我方打出手牌时攻击+1；友方实体加攻时生命+1。",1,"",""
  ```

- 效果：在手里每打出一张牌（实体/锦囊/环境都算）自己 +1 攻；每次友方实体攻击力提升自己 +1 生命；打出后按加成折进实体（例如触发两次后打出就是 4/5）。
- 只监听**自己这一方**：敌方实体死亡/加攻不会触发；`_trigger_zone_ally_death` 只扫死亡实体那一方的手牌与牌库。
- 完整回归：`tests/test_zone_passive.gd` 的 `test_aloe_captain_full_example`（打出一张牌 + 一次加攻 → 打出实体为 3/4）。

只读牌库、动手牌：

```text
in_deck()
when turn_start:
	gain_attack(1)
```

```text
in_hand()
when ally_die(zone == 'hand' and side == 'ally'):
	gain_attack(1)
	reduce_cost(1)
```

### 11.11 位置 / 变形

```text
move_entity(chosen)

transform(chosen, "kind == 'entity' and cost <= 3")

transform_hand('ally', "cost >= 5", "cost <= 2")
```

### 11.12 事件数组（`damage_dealt` / `damage_targets`）

```text
when damage_dealt:
	for_each(damage_targets) as t:
		if is_entity(t):
			deal_damage(t, 1)
```

### 11.13 循环 + 筛选 + 极值

```text
for_each(all_enemies) as e:
	if health <= 3:
		destroy(e)
	else:
		deal_damage(e, 2)

deal_damage(highest(enemy_entities, "attack"), 3)
apply_buff(lowest(all_enemies, "cost", "health >= 5"), "frozen")
heal(entities_matching(injured_allies, "tribe == 'pea'"), 2)
```

### 11.14 标志物 + 英雄事件

```text
# 自定义计数：每次友方实体死亡 +1，攒满 3 层换成抽 1 张
when ally_die:
	add_marker("死亡计数", 1)
	if marker_count("死亡计数") >= 3:
		remove_marker("死亡计数", 3)
		draw_cards(1)

# 内置“疲劳”：引擎在“牌库空导致抽牌失败”时自动 +1，
# 并在回合开始自动按层数对英雄造成伤害；卡牌不要重复结算，否则会双倍伤害。
# 需要读取时：if marker_count("fatigue") > 0: ...

# 内置“中止抽牌”：伞花这类卡写 add_marker('中止抽牌', 1)，
# 引擎负责在非特殊阶段结束时清零。
```

### 11.15 墓碑实体（`tombstone` / `buried`）

```text
# cards.csv 的 keywords 列写 tombstone；以下为 ability 示例
when tombstone_enter:
	draw_cards(1)

when tombstone_reveal:
	deal_damage(all_enemies, 1)

when enter:
	gain_energy(1)
```

- 完整生命周期与选择器见 §3.4；墓碑不会在 `tombstone_enter` 时触发 `enter`。
- 冻结墓碑：`when tombstone_enter: apply_buff(self, "frozen_tombstone")`（揭示时先获得 `frozen` 再入场）。

### 11.16 变量与多异能

```text
# 变量按顺序覆盖；可存数值、字符串、目标或目标数组
damage = 2
damage = damage + 1
deal_damage(chosen, damage)
```

```text
# if 的块没有独立作用域：if 里赋的值在外面仍然有效
x = 1
if attack(self) > 2:
	x = 3
deal_damage(chosen, x)
```

```text
# 变量决定循环次数
times = 2
repeat(times):
	deal_damage(random_enemy, 1)
```

```text
# 同一张卡可以写多个 when 块；也可以用 ; 写在同一行
when die: gain_energy(2); when enter: buff_stats(self, 2, 0)
```

### 11.17 召唤与按列 / 按位置操作

```text
# 法术（顶层）：列是绝对列 1~5
summon('gnoll', 1)
summon('gnoll', 2, 4)
summon('gnoll', 1, 5, 'no_enemy')
```

```text
# 实体异能：列参数是相对自身列的偏移，在 [-1, 1] 列范围内随机尝试合法位置
when die:
	summon_matching("kind == 'entity' and cost <= 3", -1, 1)
```

```text
# 按列伤害：基准列、基准列偏移 +1
when enter:
	damage_column(2)
	damage_column(2, 1)
```

```text
# 同列前后位：打基准列的普通位 / 打基准列左邻的组队位
when enter:
	damage_column_relative(2, 'front')
	damage_column_relative(3, 'back', -1)
```

```text
# 选一列后整列操作：该列双方全部消灭
choose_column()
destroy(entities_in_column(0, 0, 'both'))
```

```text
# 移动：固定位置 / 先选实体再让玩家选落点
when enter:
	move_entity(event, 2, 0)

choose(1, 'all_enemies')
move_entity(chosen)
```

### 11.18 环境读写

```text
# 读当前列的环境：种类与归属方（初始环境无主，environment_owner 返回 neutral）
when enter:
	if environment_kind(self) == 'highground':
		gain_energy(1)
	if environment_owner(self) == 'enemy':
		buff_stats(self, -1, 0)
```

```text
# 实体异能：在自身左侧一列放置环境（受保护环境不可覆盖）
when enter:
	place_environment(-1, 'sunny_field')

# 锦囊：选一列后清除该列环境（清回中立默认，不触发 environment_played）
choose_column()
clear_environment()
```

```text
# 锦囊选列后读取该列环境种类
choose_column()
if environment_kind() == 'water':
	deal_damage(entities_in_column(0, 0, 'both'), 2)
```

```text
# 环境按自身所在列（1~5）做不同效果：column_abs() 不传参就是环境自己的列
when turn_start:
	if column_abs() <= 2:
		heal(entities_in_column(0, 0, 'ally'), 1)
	else:
		deal_damage(entities_in_column(0, 0, 'enemy'), 1)
```

### 11.19 查询与挑选

```text
# 数值查询：最高/最低当前值，并列全返回；第三个参数是逐目标条件
deal_damage(highest(all_enemies, 'attack'), 3)
destroy(lowest(all_allies, 'health'))
apply_buff(lowest(enemy_entities, 'defense'), 'frozen')
apply_buff(highest(all_enemies, 'defense', health >= 5), 'frozen')
```

```text
# 用卡牌筛选语法挑在场实体（范围可选：all_* / enemy_* / all / all_allies）
destroy(entities_matching("class == 'guardian' and cost <= 3"))
heal(entities_matching(all_allies, "tribe == 'pea'"), 2)
deal_damage(entities_matching(enemy_entities, "keyword == 'frost'"), 1)
```

```text
# choose_if：玩家先选，再按条件过滤（并列最高时由玩家自己挑一个）
choose(1, 'enemy_entities')
destroy(chosen_if(attack == highest_attack('enemy')))
```

```text
# 基准列最靠前的敌方实体；没有则返回 null，用 is_entity 判空
when enter:
	if is_entity(front_enemy()):
		deal_damage(front_enemy(), 2)
```

### 11.20 Buff / 词缀 / 临时增益

```text
apply_buff(self, 'frozen')
remove_buff(self, 'frozen')
apply_buff(target, 'spell_immune', 2)
apply_buff(self, 'life_force')
```

```text
# 弹回：施加瞬间先只判定自身死亡，存活则回手牌（手牌满则牌库顶）
apply_buff(chosen, 'bounce')
```

```text
# 临时增益：枚举攻击/生命/防御 + 可选临时词缀，回合结束整体移除
temp_buff(chosen, 2, 1, 1, 'amphibious')
temp_buff(chosen, -2, -2, 0)
```

```text
# 词缀：带数值的词缀用第三个参数（已有同词缀则累加）
give_keyword(self, 'first_strike', 2)
give_keyword(self, 'invisible', 2)
```

```text
# 内置 Buff 的施加/解除会触发事件，可以拿来计数
when buff_applied:
	gain_attack(1)
when buff_removed:
	add_marker('buff_removed', 1)
```

### 11.21 随机造牌 / 牌库顶 / 搜寻抽牌

```text
# 造牌进手牌 / 牌库（随机位置），可内联改费用、赋词缀、加数值
add_random_cards_to_hand(hero, 2, "kind == 'spell'", -1)
add_random_cards_to_deck(hero, 1, "kind == 'entity'", 0, 'frost', 1, 2, 1)
```

```text
# 放到牌库顶（从数据库创造 / 把手牌里的塞回去）
put_card_on_deck_top(hero, "kind == 'entity'")
put_hand_card_on_deck_top(hero, "kind == 'spell'")
```

```text
# 从牌库随机搜寻抽牌（指定阵营 / 带费用修正）
draw_matching_cards(hero, 2, "kind == 'spell' and cost <= 3")
draw_matching_cards(enemy_hero, 1, "class == 'guardian'", -1)
```

```text
# 批量改手牌费用：阵营、筛选（空字符串 = 全部）、增减值
reduce_hand_costs('ally', "kind == 'entity'", -1)
```

### 11.22 标志物

```text
# 自定义计数：每次友方实体死亡 +1，攒满 3 层换成抽 1 张
when ally_die:
	add_marker('死亡计数', 1)
	if marker_count('死亡计数') >= 3:
		remove_marker('死亡计数', 3)
		draw_cards(1)
```

```text
# 内置标志物：军阀点数（我方手牌实体 +攻/+血，打出时结算）
add_marker('军阀点数', 2)
```

```text
# 标志物支持指定英雄（第三/第二参数）
add_marker('军阀点数', 2, enemy_hero)
remove_marker('军阀点数', 1, enemy_hero)
if marker_count('fatigue', enemy_hero) >= 3:
	gain_energy(1)
```

```text
# 坚不可摧：给英雄垫一层，本回合内英雄免伤；每次回合开始双方自动清零。
add_marker('坚不可摧', 1)

# 按回合数做条件（turn_number() 从 1 开始）
if turn_number() >= 5:
	add_marker('坚不可摧', 1)
```

- 内置标志物三个：`fatigue`（疲劳，引擎在牌库空抽牌失败时自动 +1，回合开始按层数造伤）、`军阀点数`、`中止抽牌`（非特殊阶段结束时引擎清零）。细节见 §10。

### 11.23 伤害事件与来源事实

```text
# 受伤：damage_source 可能是实体、英雄句柄或 null，先判类型
when damaged:
	if is_entity(damage_source):
		apply_buff(damage_source, 'hatred')

# 带刺玫瑰式写法：友方受伤就消灭伤害来源实体
when damaged(side == 'ally'):
	if is_entity(damage_source):
		destroy(damage_source)

# 按伤害量分流（damage_amount 是扣完护盾后的有效伤害）
when damaged(damage_amount >= 3):
	draw_cards(1)
```

```text
# damage_dealt：本实体打出了有效伤害，目标是数组
when damage_dealt:
	for_each(damage_targets) as t:
		if class == 'hero':
			gain_energy(1)
		else:
			give_keyword(t, 'frost')
```

```text
# damage_dealt 也支持把数组直接传给可展开的原语
when damage_dealt:
	heal(damage_targets, 1)
```

- 区别：`damaged` 是「我（或友方）被打了」，默认只响应自己；`damage_dealt` 是「我打出了有效伤害」，从来源视角看目标数组。
- `side` 事实取 `self`（事件目标就是自己）/ `ally`（同阵营其它实体）/ `enemy`；所以 `when damaged(side == 'ally')` 能监听**友方**受伤但不含自己。
- `hero_damaged` 是英雄实际掉血（已扣护盾/免疫），事件目标是英雄句柄。

### 11.24 成品卡牌范例

终极地雷（双亡语 + 死亡时按列打伤害）：

```text
double_death_effects()
when die:
	deal_damage(random_enemy_in_column_or_hero, 5)
```

- 结算顺序：友方实体生命降到 1 以下 → 终极地雷（若仍存活）把该友方的 `die` 触发次数变成 2 → 连续触发两次 `die`（以及两次区域 `ally_die`）→ 移除实体。
- 终极地雷自己死亡时，若没有另一张存活的终极地雷，它自己的亡语只触发一次。

扁豆教授（入场顺序 + 召唤）：

```text
when enter(side != 'enemy'):
	buff_stats(self, 1, 0)
when enter:
	summon('novice')
	summon('novice')
```

- 多个 `when enter` 按**书写顺序**依次结算：先给自己加攻（光环式写法），再召唤两个新手；每次真实召唤都会再次经过入场事件。

招聘专员（随机造牌进手牌并减费）：

```text
when enter:
	add_random_cards_to_hand(hero, 2, "kind == 'spell'", -1)
```

带刺玫瑰（友方受伤就消灭来源）：

```text
when damaged(side == 'ally'):
	if is_entity(damage_source):
		destroy(damage_source)
```

芦荟队长（手牌被动）：见 §11.10。

### 11.25 结算顺序速查

- **多异能**：同一张卡的多个 `when` 块按书写顺序执行；同一个事件被多个监听者响应时，按 `entities` 里的实体顺序（入场顺序）。
- **光环与召唤**：先执行光环/数值声明，再执行同一事件块里的召唤；新召唤出的实体重新参与事件（上面扁豆教授的例子）。
- **底座与进化**：放置到 `base()` 实体上 → 先结算底座的 `mounted` → 再判断进化条件 → 触发 `evolved`；底座能力让新实体离场/死亡时不再触发进化。
- **墓碑**：`tombstone_enter` 不触发 `enter`；揭示时先 `tombstone_reveal` 再 `enter`；`spell_phase_start` 先于墓碑揭示。
- **死亡**：除战斗阶段「每列实体互击」外，其它时候满足死亡条件就在该效果事件结算完立刻死亡（见 `docs/BattleRules.md`「死亡判定时机」）。
- **区域被动**：手牌/牌库里的卡只响应区域派发的事件，打出后在场上不再响应（§2.2）。

---

## 12. 与 UI / 拖拽出牌的约定

### 12.1 出牌交互

- 手牌只能**拖拽**打出：拖出手牌安全区，落在合法位置/目标上松手。
- **单击手牌只弹出信息介绍**，不会打出；单击与拖拽互斥（拖拽中/刚结束的 click 会被忽略）。
- 拖起手牌时立刻高亮合法交互对象：实体/环境高亮可放置格位/列，锦囊高亮合法目标；拖回手牌区松手=取消并关闭高亮。
- 拖拽期间原手牌隐藏，鼠标跟随一张只用于显示的副本。

### 12.2 多目标锦囊

1. 拖到第一个目标上松手 → 该目标成为第一个 `chosen`，进入待选状态；
2. 还有**剩余**候选时提示继续选择或点「确认目标」（最多 `count` 个）；已经没有剩余候选时立即结算；
3. 最终 `play_card` 校验个数、候选池、锦囊免疫——**校验失败不扣费、牌留在手里**。

### 12.3 入场需要选目标的实体（延迟入场）

1. 拖到合法空位松手 → **立刻放下实体并扣费**，`enter` 事件暂时挂起；
2. 进入「选择入场目标」状态，点高亮目标（最多 `count` 个，选满自动结算）或点「确认目标」；
3. 候选池为空时**自动跳过**，状态栏提示「入场能力自动跳过」；
4. 流程被中断时按已选目标兜底结算，不会把 `enter` 永远挂起。

### 12.4 环境

- 环境牌拖到某一列打出；受保护环境（高地/水池）的列不能覆盖。
- 顶层语句在放置时执行一次；之后靠 `when` 事件（按列触发）与 `environment_grant_*` 持续生效。
- 环境被视为「不占放置位置的实体」，能写的原语 / 查询 / 筛选 / 事件与实体基本相同。

---

## 13. 书写规则与常见坑

1. **实体能力必须写在 `when` 块里**；实体牌顶层只允许 2.4/2.2/2.3 那些声明。写在顶层的普通语句会被判非法。
2. **锦囊禁止 `when`**（校验错误，能力在打出时直接执行）；**环境允许 `when`**（按列触发），同时放置时执行一次顶层语句。
3. `chosen` 只能来自 `choose(...)`；实体事件里用了 `chosen` 却没写 `choose` 会校验报错。
4. `choose(count, …)` 是**最多**选择，不要求选满；实体入场能力候选为空时自动跳过；锦囊目标无效时**不扣费、牌留在手里**。
5. 单目标原语不要传数组（多目标请用 `deal_damage` / `heal` / `buff_stats` / `give_keyword` / `apply_buff`）。
6. `column` 是**相对**基准列的偏移，`column_abs` 才是绝对 1~5；法术/环境里 `summon(card, column)` 用绝对列，实体异能里用相对偏移。
7. `defense` 与 `shield` 完全等价；`slot` 用 0/1 表示普通位/组队位。
8. 筛选默认排除不可编入牌组的牌（令牌）；要包含令牌显式写 `deck_includable == false`。
9. `remove_entity` 不触发死亡/亡语；`destroy` 才会走死亡流程。
10. 词缀数值要写在 CSV 的 `keywords` 列（如 `first_strike:2`）或 `give_keyword` 的第三个参数。
11. 光环的 `side` 决定作用阵营；`exclude_self` 传 `true` 可排除自身。
12. 环境授予的效果会随环境被覆盖/清除而撤销（`_persistent` 版本不会）；实体离开列也会撤销。
13. `repeat` 上限 100；连锁上限 `effect_resolution_limit = 100`，小心互相触发的死循环。
14. 效果里读到的都是**当前值**（已含 Buff、光环、环境修正），不是数据库原始值。
15. **费用可以为 0**（编译器只拒绝负数）；实体生命值必须 ≥ 1，攻击力/防御力可以 ≥ 0。
16. **阶段事件整场只派发一次**：`when hand_phase_start:` 这类事件没有事件目标（`event` 为 null），不要用 `side` 判断敌我，请用 `phase_side`；环境会每列各响应一次。
17. `when evolved` 里的 `choose(...)` 与 `when enter` 一样走「先放下、再选目标」的流程；进化放置会把 `enter` 和 `evolved` 一起延后结算。
18. `set_attack` 直接改当前攻击力（不是额外的 Buff 层）；要叠加请用 `buff_stats` / `give_keyword`。
19. **标志物不是 Buff**：它挂在英雄身上、没有自动 UI 显示、不会自动消耗；新增内置标志物要同时改引擎常量、清理时机、测试与 `BattleRules.md` 的登记表。
20. **墓碑**：`tombstone_enter` 触发时**不会**触发 `enter`；揭示时先 `tombstone_reveal` 再 `enter`；用 `apply_buff(target, 'buried')` 手动埋入不会触发 `tombstone_enter`。
21. **阶段与墓碑的顺序**：`spell_phase_start` 先于墓碑揭示，所以在该事件的处理里 `for_each(all_buried)` / `buried_in_column` 仍能看到墓碑（此时尚未揭示）。
22. **死亡的判定时机（2026-12-08）**：除战斗阶段「每列实体互击」仍是整列攻击完再统一结算死亡外，其它任何时候（其它阶段、战斗阶段开始/结束、强制攻击的 `after_attack` 之后、能力结算中）实体一旦满足死亡条件（受伤 / `destroy` / 生命值或生命上限减益 / 环境数值回退 / 临时 Buff 移除），都会在该效果的事件结算完**立刻死亡并离场**。所以同一个能力里后续的 `for_each` / 追加伤害 / `buff_stats` 不会再作用到已死的实体，`all_enemies` 之类查询也立刻看不到它。
23. **区域被动（`in_hand()` / `in_deck()`）只对「区域里的那张牌」生效**：这张牌打出后变成场上的实体，就不再响应这些 `when`（`_fire_event` 会跳过带区域作用域的实体）。想「打出后还有能力」请拆成两张牌，或把能力写在实体自己的 `when` 里。
24. **`zone` 事实指的是监听者所在区域**，不是事件目标所在区域；`in_hand()` 里写 `zone == 'deck'` 永远不成立（§2.2）。
25. **改完卡牌能力在游戏里没反应，先查编译包**：`CardDatabase.reload()` 优先读 `user://card_packs/compiled/official.cardpack`，只改 CSV 不重编译就等于没改。重编译见 `docs/CardCsvWorkflow.md`（开发者面板「编译官方卡牌」或 `CardSetCompiler.compile_pack`）。另外 `in_hand()` 这类**声明类语句**会随 `ability_program` 一起进编译包，往返不会丢（`tests/test_zone_passive.gd` 有专门用例）。

---

## 14. 实现与校验

### 14.1 编译流程

1. CSV 载入 → `CardEffectScript.parse(ability)`（语法错误进 `load_errors`）；
2. `validate_for_kind(kind)` 做语义检查（实体顶层语句、锦囊/环境的 `when` 禁令、`chosen` 规则等）；
3. 卡包编译（`CardSetCompiler`）时，有任何语法/语义错误 → 该卡被丢弃，`ok=false`，`CardDatabase.reload()` 回退到 CSV 直读。

### 14.2 运行阶段

| 情况 | 入口 |
|---|---|
| 打出锦囊/放置环境 | `play_card` → `_run_script(card, side, chosen, position)` → `run_on_play` |
| 实体事件 | `_fire_event` → `run_event(context, event_name, event_entity)` |
| 底座 `mounted` | `BaseEffectContext` → `run_event(..., "mounted", new_entity)` |
| 环境事件 | `_fire_event` → `_fire_environment_event` → `run_event`（`turn_start`/`turn_end` 走 `_fire_environment_turn_event` 每列一次） |
| 区域事件（`hand_played` / `ally_attack_gained`） | `_fire_zone_event(side, event, handle)` → 该阵营手牌/牌库里的 `in_hand()` / `in_deck()` 卡 |
| 区域被动收其它战场事件 | `_fire_event` → `_trigger_scoped_zone_effects(event, event_entity)` → 事件目标所属阵营的手牌/牌库 |
| `ally_die`（区域） | `_flush_deaths` / `_flush_column_deaths` / `_flush_single_death` → `_trigger_zone_ally_death(dead_entity)` |

### 14.3 回归测试

- `tests/test_effect_parser.gd`：语法/语义校验；
- `tests/test_effect_runner.gd`：原语执行语义；
- `tests/test_battle_engine.gd`：整场战斗规则（事件、光环、进化、环境、延迟入场等）；
- `tests/test_zone_passive.gd`：区域被动 `in_hand()` / `in_deck()`（含芦荟队长完整范例、编译包往返、`zone` 过滤、战斗内死亡触发）；
- `tests/test_death_timing.gd`：死亡判定时机；
- `tests/test_doc_examples.gd`：**文档示例自检**——把本文件所有 ```text 代码块喂给 `CardEffectScript.parse`，要求 0 解析错误。改文档里的示例后跑一次全套测试即可发现写坏的范例。
- 无头运行：`Godot_v4.7.2-stable_win64_console.exe --headless --path <项目> --script res://tests/run_tests.gd`。

> 代码块围栏约定：```text = 可直接解析的 DSL 片段（会进自检）；```filter = 卡牌/词缀筛选表达式；```csv = 数据文件片段。新增示例请按这个约定选围栏，否则会把筛选表达式误当 DSL 检查。

### 14.4 已知限制

- **环境没有目标选择界面**：`chosen` 恒为空，`choose(...)` 在环境里拿不到目标（其余事件/原语照常可用）。
- **区域被动收不到无目标的阶段事件**（`*_phase_start/end`）：区域派发需要事件目标来定位阵营，阶段事件没有目标。需要按阶段反应时写在实体或环境的 `when` 里。
- 环境牌没有目标选择，`chosen` 恒为空。
- 实体延迟入场期间（已放下、未选完目标）该实体的 `enter` 尚未结算；此时它已可被选中/被效果命中。