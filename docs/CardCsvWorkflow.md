# 用新 CSV 替换官方卡牌数据（完整流程）

> 适用：把自己整理的一套 `cards.csv` / `config.csv` 编译成游戏可用的卡牌数据，并让游戏真正使用它。
> 相关文档：字段细节见 [`data/cards/README.md`](../data/cards/README.md)，能力伪代码见 [`EffectDsl.md`](EffectDsl.md)，动画见 [`AnimationDsl.md`](AnimationDsl.md)。

## 0. 先记住三条

1. **游戏启动优先读编译包**：`user://card_packs/compiled/official.cardpack`。只改 CSV、不重新编译，游戏仍然读旧包。
2. **官方命名空间必须是 `pvzh`**，编译产物固定落到 `user://card_packs/compiled/official.cardpack`（命名空间决定产物文件名）。
3. **编译失败不会写包**（旧包原样保留），失败原因写在 `user://card_packs/compile_report.txt`。

---

## 1. 路径速查

| 内容 | 路径 | Windows 实际位置（本项目） |
|---|---|---|
| 官方 CSV | `res://data/cards/official/cards.csv`、`config.csv`、`heroes.csv` | `E:\godotwork\PVZH_MadeByPea\pvzh-mbp\data\cards\official\` |
| 导入用 CSV 目录（可新建） | `user://card_packs/import/` | `C:\Users\<你>\AppData\Roaming\Godot\app_userdata\PVZH_MBP\card_packs\import\` |
| 编译包（游戏优先读取） | `user://card_packs/compiled/official.cardpack` | `...\app_userdata\PVZH_MBP\card_packs\compiled\official.cardpack` |
| 编译报告 | `user://card_packs/compile_report.txt` | `...\app_userdata\PVZH_MBP\card_packs\compile_report.txt` |

> `user://` 目录只与**项目名**有关，编辑器运行和导出后运行是同一个目录。

---

## 2. 准备 CSV

### 2.1 `cards.csv` 的列

**必需列（13 个，缺任何一列直接编译失败）**：

```
english_name, chinese_name, kind, cost, attack, health, shield,
class, rarity, keywords, tribes, ability, description
```

**可选列**：`deck_includable`、`art_path`、`animation`。
列顺序随意，按列名读取；建议直接用官方 `cards.csv` 的表头。

| 列 | 规则 |
|---|---|
| `english_name` | 非空；内部 ID = `pvzh:<规范化英文名>`（小写、空格转下划线）。**重复 ID 会报错** |
| `chinese_name` | 中文显示名（空只影响显示） |
| `kind` | 只能是 `entity` / `spell` / `environment` |
| `cost` | ≥ 0（0 费合法） |
| `attack` / `health` / `shield` | 攻/防 ≥ 0；**实体**生命 ≥ 1；锦囊/环境的攻血防应为 0（非 0 只是警告） |
| `class` | 必须在 `config.csv` 注册（`class` 行） |
| `rarity` | 必须在 `config.csv` 注册（`rarity` 行；不知道就填 `unknown`） |
| `keywords` | 逗号分隔，写词缀 **id**（`team_up`）或 `id:数值`（`first_strike:2`）。词缀必须已注册、且允许该卡牌种类；数值必须是整数 |
| `tribes` | 逗号分隔，每项必须在 `config.csv` 注册（`tribe` 行） |
| `ability` | DSL 伪代码（见 `docs/EffectDsl.md`）；实体必须写在 `when` 块里（顶层只允许 `evolve/base/aura/double_death_effects/in_hand/in_deck`），锦囊禁止 `when`，环境允许 `when` |
| `description` | 中文简介，可空 |
| `deck_includable` | `1` 可编入牌组（缺省），`0` 不可（令牌等） |
| `art_path` | 非空时必须是存在的 `res://` 文件，否则编译报错；**留空**时卡面显示居中中文名 |
| `animation` | 动画伪代码，可空（空则用默认动画 `data/battle/default_animation.txt`） |

**示例行**（字段含逗号时整格用双引号包裹）：

```csv
english_name,chinese_name,kind,cost,attack,health,shield,class,rarity,keywords,tribes,ability,description,deck_includable,art_path,animation
peashooter,豌豆射手,entity,1,1,2,0,grow,unknown,,pea,,,1,,
sunflower,向日葵,entity,1,0,1,0,solar,unknown,,flower,"when turn_start: gain_energy(1)",,1,,
cherry_bomb,樱桃炸弹,spell,5,0,0,0,bloom,unknown,,"berry,fruit","choose_column(); deal_damage(entities_in_column(-1, 1, 'enemy'), 4)",,1,,
```

### 2.2 `config.csv`：职业 / 稀有度 / 流派

格式 `type,name,label_zh[,members]`：

```csv
type,name,label_zh,members
rarity,normal,普通,
class,grow,成长,
tribe,pea,豌豆,
class_category,growth,成长系,"grow,bloom"
```

| `type` | 说明 |
|---|---|
| `rarity` | 稀有度 id（normal / rare / super rare / legend / unknown） |
| `class` | 职业 id |
| `neutral_class` | 中立职业（不受英雄职业限制；必须是已有 class） |
| `tribe` | 流派 id |
| `class_category` | 职业类别，`members` 列出属于该类的职业 |

- **新增职业/稀有度/流派必须同时补 `config.csv`**，否则编译报「不在全局配置中」。
- 编辑官方数据时直接改 `res://data/cards/official/config.csv`。
- 走「导入目录」路线时：可以不写 `config.csv`（沿用官方配置）；如果需要新增条目，就在导入目录放一份 `config.csv`，编译时会与官方配置合并（同 id 以已有定义为准，不会报重复）。

### 2.3 编码与文本格式

- **UTF-8 无 BOM、LF 换行**（不要用 Excel 另存为 ANSI/GBK；本项目测试会检查 BOM）。
- 字段内有逗号 / 双引号 / 换行时：整格用 `"..."` 包裹，内部 `"` 写成 `""`。
- `ability` 允许多行（引号内换行是合法的），缩进用空格/Tab 均可（Tab 按 4 空格计）。
- **英文名为空的行会被整行跳过**（`cards.csv` 与 `heroes.csv` 都一样）：这一行不会被编译、也不会因为其它列写错而报错。导出工具留下的占位行/半截行可以放心留在表里。注意：如果整张表只有表头/全是空名行，会编译出一个 **0 张卡**的包（`card_count = 0`），别误导入。

### 2.4 换表后要一起检查的引用

| 文件/系统 | 引用什么 | 影响 |
|---|---|---|
| `heroes.csv` 的 `special_cards` | 卡牌 `english_name` | 找不到只记加载错误，不致命 |
| `recommended_decks.csv` 的 `card_name` | 卡牌 `english_name` | 找不到会少推荐卡组（可能影响人机对战开局） |
| 玩家存档/牌组 | 卡牌内部 ID `pvzh:<slug>` | 改 `english_name` 等于改 ID，旧牌组会指向不存在的卡 |
| 环境背景映射 | 环境的 `english_name`（小写、空格转下划线） | `battle_screen.gd` 的 `ENVIRONMENT_BACKGROUND_PATHS` 按这个 id 匹配 |

> 换一整套卡表时，建议同时更新 `heroes.csv` / `recommended_decks.csv`（或至少清空相关引用），避免出现“卡片能编译但英雄专属/推荐卡组失效”。

---

## 3. 编译

### 方案 A：游戏内开发者面板（推荐）

前提：当前存档是**开发者存档**（编辑器内新建的存档会自动带开发者标记）。

1. 启动游戏（编辑器 F5，或导出版）。
2. 进战斗前的任意界面 → 顶部「设置」→ 底部「开发者调试」打开开发者面板。
3. 选择数据来源：
   - **官方目录**：先把新的 `cards.csv` / `config.csv` 覆盖到 `data/cards/official/`，然后点「**编译官方卡牌（→ 官方编译包）**」。
   - **导入目录（不动 res://）**：把 CSV 放到 `...\app_userdata\PVZH_MBP\card_packs\import\`，点「**编译 user://card_packs/import**」。
     ⚠️ 这一步默认命名空间就是 `pvzh`、默认产物就是**官方编译包**，所以它同样会替换官方数据；如果只想当模组测试，需要改接口传别的命名空间。
4. 看面板底部输出；成功会显示「编译成功：N 张卡牌，M 个警告」，失败会列错误。也可以点「查看编译报告」看 `user://card_packs/compile_report.txt`（带行号）。
5. 修到 `ok=true` 后，点「**重新加载卡牌数据库**」（或重启游戏），新数据生效。
6. 回主界面**重新开一局**——已经进行中的对局持有旧卡牌引用，不会中途换上。

> 编译失败时**不会覆盖旧包**；「清除官方编译包」只在你想回退到 CSV 直读时用。

### 方案 B：无头命令行（适合脚本/CI）

在项目里新建 `tools/compile_cards.gd`（临时或长期保留都行）：

```gdscript
extends SceneTree
## 用法：Godot_v4.7.2-stable_win64_console.exe --headless --path <项目目录> --script res://tools/compile_cards.gd

func _initialize() -> void:
	var source_dir: String = "res://data/cards/official"   # 或 "user://card_packs/import"
	var namespace: String = "pvzh"
	var output: String = "user://card_packs/compiled/official.cardpack"

	# 官方包（pvzh）：目录里的 config.csv 就是全局配置，编译时整份替换，不需要基础配置。
	# 只有编译**模组**目录（别的命名空间）时，才把官方配置作为 base 传进去补齐官方条目：
	#   var base_config: CardSetConfig = CardSetConfig.new()
	#   base_config.load_file("res://data/cards/official/config.csv")
	#   CardSetCompiler.compile_pack(dir, "author.mod", out, base_config)
	var result: Dictionary = CardSetCompiler.compile_pack(source_dir, namespace, output)
	print(result.get("summary", ""))
	for message: Variant in result.get("errors", []):
		print("ERROR: ", message)
	for message: Variant in result.get("warnings", []):
		print("WARN: ", message)
	quit(0 if bool(result.get("ok", false)) else 1)
```

运行：

```powershell
cd E:\godotwork\PVZH_MadeByPea\pvzh-mbp
& 'E:\GodotWork\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe' `
  --headless --path 'E:\godotwork\PVZH_MadeByPea\pvzh-mbp' `
  --script res://tools/compile_cards.gd
echo $LASTEXITCODE   # 0 = 成功
```

- 产物同样是 `user://card_packs/compiled/official.cardpack`，游戏启动即可读到。
- 编译是**纯静态校验**：语法、语义、字段范围、素材是否存在；不会执行任何卡牌能力。
- 输出路径传空字符串时，默认路径也是 `user://card_packs/compiled/official.cardpack`（官方命名空间）。

### config.csv 是「替换」还是「合并」？（2026-12-08 修正）

| 编译目标 | config.csv 语义 |
|---|---|
| **官方包**（命名空间 `pvzh`，含“编译官方卡牌”和导入目录默认命名空间） | **整份替换**：包里的全局配置 = 目录里 `config.csv` 的原样内容。删掉/改名/改标签的条目都会真的生效。 |
| **模组包**（其它命名空间，如 `author.mod`） | **在 `base_config` 副本上合并**：官方已有的条目保留，模组 `config.csv` 里声明的条目覆盖同名条目（标签/职业类别成员以模组为准）。 |

- 以前官方包也走合并：`CardDatabase.config`（可能是旧编译包里的旧配置）被当作基础，于是你从 `config.csv` 里删掉的职业/稀有度/流派会被旧条目补回来、改过的标签不生效——表现为「改了 config.csv 却像没生效」。现在官方包不再合并。
- **同名条目以后写的为准**（标签、职业类别成员都会更新），不再保留第一次出现的旧值。
- 自动兜底类别 `uncategorized`（没声明归属的职业）可以被真实类别认领，不算「职业同时属于多个类别」。
- CSV 尾部导出出来的空行（`,,,` / `,,,,`）会自动跳过，不再报「配置第 N 行缺少名称」或「英文名为空」。

---

## 4. 编译后如何让游戏使用新数据

`CardDatabase.reload()` 的规则：**文件存在就优先读编译包**，不存在才回退 CSV。

| 目标 | 操作 |
|---|---|
| 游戏内立即生效 | 开发者面板「重新加载卡牌数据库」→ 回主界面重新开一局 |
| 重启后生效 | 直接重启游戏（编辑器 F5 也会重新读） |
| 回退到 CSV 直读 | 开发者面板「清除官方编译包」→「重新加载卡牌数据库」或重启 |
| 只覆盖了 CSV、忘了编译 | 必须清除编译包（否则一直读旧包），或重新编译 |

> 编译包是“当前官方卡牌数据”的唯一来源（存在时）。`res://` 里的 CSV 只是编译输入与回退来源。

---

## 5. 常见编译错误对照

| 报告文字（节选） | 原因 / 处理 |
|---|---|
| `cards.csv 缺少列：...` | 表头少了必需列，按 2.1 补 |
| `英文名不能为空` / `卡牌 ID 重复` | **现在不会再报「英文名为空」**：`english_name` 为空的行整行跳过（见 2.3）。剩下的 `卡牌 ID 重复` 指规范化后撞名（大小写/空格/符号不同但 slug 相同） |
| `卡牌种类必须是 entity / spell / environment` | `kind` 拼写不对 |
| `职业不在全局配置中` / `稀有度不在...` / `未知流派` | 缺 `config.csv` 条目，或 id 写错 |
| `费用不能为负数` | cost < 0（0 是合法的） |
| `实体牌的生命值不能小于 1` | 实体生命 ≥ 1 |
| `攻击力/防御力不能为负数` | 对应列 < 0 |
| `未知词缀` / `词缀不允许用于该卡牌种类` / `词缀数值无效` | 词缀 id 拼错、该词缀只允许实体、或写了非整数数值 |
| `deck_includable 必须是 0 或 1` | 只能填 0/1（留空按 1） |
| `美术素材不存在` | `art_path` 非空但文件不在；留空即可 |
| `能力语法错误` | DSL 语法错，按 `docs/EffectDsl.md` 修 |
| `能力语义错误` | 实体顶层普通语句、锦囊写了 `when`、用了 `chosen` 却没有 `choose(...)` 等 |
| `无法写入编译包` | 目标目录不可写（权限/磁盘） |
| `config.csv：配置第 N 行缺少名称` | 该行 `name` 为空（整行空单元格的尾部 `,,,` 已自动跳过，这里通常是行里还有别的列有值但 name 漏填） |

报告返回结构（`compile_pack` / `DeveloperTools` 同）：`ok`、`summary`、`errors`、`warnings`、`card_count`、`pack_path`、`report_path`。

---

## 6. 换表后的自检清单

- [ ] 编译报告 `ok=true`、`errors` 为空；`card_count` 与表行数一致（警告里的“攻血防应为 0”可接受）。
- [ ] 游戏内「开发者调试」信息：卡牌数正确、加载错误 0 条。
- [ ] 新卡的 `english_name` 与 `heroes.csv` 的 `special_cards`、`recommended_decks.csv` 的 `card_name` 对齐（或同步更新）。
- [ ] 旧表已备份（例如 `cards_legacy_backup.csv.bak`），需要回退时能换回来。
- [ ] 重新开一局做冒烟测试：能起手、能拖拽出牌、卡面/名称/数值显示正常、能力不报运行错误。
- [ ] 如果改了 `english_name`：确认旧存档的牌组不会大面积失效（必要时清空/重建牌组）。

---

## 7. 回退与恢复

1. **回退到旧 CSV**：把备份的 `cards.csv` / `config.csv` 覆盖回 `data/cards/official/`，然后：
   - 点「编译官方卡牌」重新生成包；或
   - 点「清除官方编译包」让游戏改读 CSV。
2. **回退到旧编译包**：直接还原 `user://card_packs/compiled/official.cardpack` 文件（备份它比备份 CSV 更直接）。
3. **不要同时保留两套“官方数据”**：`data/cards/official/` 与 `user://card_packs/import/` 只是编译输入；真正生效的只有编译包（或清除包后的官方 CSV）。

---

## 8. 常见问题

**Q：只把新 `cards.csv` 放进 `data/cards/official/`，重启游戏，为什么没变化？**
A：`user://card_packs/compiled/official.cardpack` 还在，启动优先读它。要么重新编译，要么「清除官方编译包」。

**Q：编译成功了，但英雄专属卡/推荐卡组报错？**
A：它们引用 `english_name`，与卡表是分开的文件；换表后需要同步更新 `heroes.csv` / `recommended_decks.csv`。

**Q：卡牌 ID 能随便改吗？**
A：ID 由 `english_name` 派生（`pvzh:<slug>`）。改英文名 = 改 ID，存档里的牌组会找不到旧卡；改名要接受旧存档失效。

**Q：`ability` 里能写多行吗？**
A：可以，放在引号内换行即可（Godot 的 CSV 读取支持引号内换行）；缩进用空格或 Tab。

**Q：编译会执行卡牌能力吗？**
A：不会，只做语法/语义/字段校验。能力是否按预期工作要进游戏实测。
