# 联机同步设计（当前方向）

> **2026-12-08 更新：局域网对战（v1）已可玩**，实现走的是「双端同引擎锁步」而不是本文后面描述的服务器权威方案——
> 见文末「局域网对战 v1（已实现）」。本文下半部分的服务器权威设计仍是将来的目标形态。
>
> 当前状态：战斗引擎/DSL 已支持区域被动、多目标选择、特殊标志物与动画动作 cue；
> 手牌/牌库已使用 `BattleCardInstance`，UI 已支持入场多目标选择；
> ENet 传输基础层（BattleServer/BattleClient/BattleProtocol）已加入；
> 权威对局会话、UI 联机接入、服务器存档仍未实现。

## 决策

- 专用服务器 + 局域网玩家主机权威（host 也运行同一套 BattleServer）
- 双方牌库顺序只在服务器；客户端只知道数量
- 抽牌由服务器发私有事件，把自己的手牌内容发给本人；对手只收到手牌数量
- 阶段计时 `phase_time_limit_seconds=40`，服务器持有 deadline，超时自动结束阶段
- 暂不做服务器存档、断线重连、观战、回放
- 联机不允许模组：握手校验官方卡表/玩法哈希
- 客户端等待服务器确认后再更新状态；动画以服务器动作事件为准，客户端解析动画伪代码
- 特殊标志物公开同步（当前只做数据接口，不做 UI）
- 卡牌费用最低 0

## 参考分层

```text
BattleScreen（只读 BattleViewState + 发命令）
		│ BattleCommand
BattleClientSession ── ENet/UDP ── BattleServerSession
									  │
								  BattleEngine
```

已加入的基础代码：

- `scripts/net/battle_protocol.gd`：协议版本、消息类型、JSON 编解码
- `scripts/net/battle_server.gd`：ENet host、peer 连接/断开、消息收发
- `scripts/net/battle_client.gd`：ENet join/leave、HELLO/命令/服务器消息
- `BattleProtocol.DEFAULT_GAME_PORT = 45770`

当前服务器层只做传输边界；权威对局会话（按 peer 绑定阵营、命令校验、私有快照）是下一步。

- `BattleEngine` 仍是唯一权威状态；客户端不跑完整引擎（否则隐藏牌库无意义）
- 单机 vs AI 走内存版 ServerSession + 本地 ClientSession，复用同一套视图/命令接口
- 局域网 host = 本机 BattleServer + 回环 Client；host 玩家同样不能绕过服务器

## 命令

```json
{ "seq": 17, "turn": 3, "phase": "hand",
  "type": "play_card", "hand_index": 0,
  "target": { "column": 0, "slot": 1, "handles": [12, 15] } }
```

- 服务器校验后执行，返回 ack + 公共/私有事件；客户端在确认前锁定输入
- `handles` 用于多目标选择（最多 count 个）；锦囊多目标也使用同一字段
- 组队实体打向已有友方实体格时，服务器把原实体挪到同列另一空格，再把新实体放在目标格；这属于放置规则，不发位置变动事件
- `move_entity` 效果移动实体后发 `position_changed` 事件；移动牌的目标位置也用 `{column,slot}`，服务器需按被移动实体阵营和 `valid_move_slots` 校验
- 特殊回合命令：`{"type":"special_play","target":{...}}` / `{"type":"special_hand"}`
- 超能力牌池与当前 offer 只发给所属玩家；其他玩家只看到特殊回合状态
- 引擎统一入口：`BattleEngine.execute_command(side, command)`
- 超时自动 `end_phase`

## 私有/公开数据

| 数据 | 本人 | 对手 |
|---|---|---|
| 手牌内容（含有效攻击/费用） | 私有 | 不可见 |
| 手牌数量 | 可见 | 可见 |
| 牌库顺序/内容 | 不可见（只有数量） | 不可见 |
| 抽到的牌 | 私有 `card_drawn` | 只收到手牌数量变化 |
| 场上实体 | 公开 | 公开 |
| 特殊标志物 | 公开 | 公开 |
| 牌库/手牌被动的累计修正 | 私有（手牌可见时） | 不可见 |

## 四类特殊能力的同步

### 1. 入场选择最多两个其他友方实体 +2 攻击

伪代码：

```text
when enter:
	choose(2, "other_allies")
	buff_stats(chosen, 2, 0)
```

- 客户端选牌、可选 0~2 个其他友方实体，连同放置位置一起发 `play_card.handles`
- 服务器校验仍是合法 `other_allies`、数量 ≤2；原子地放置并执行入场
- 广播两个目标的攻击变化；动画事件 `ability` 的 `target_ids` 为被选目标
- 不足两个允许打出，效果作用于已选目标

### 2. 牌库内，每个友方死亡自身攻击 +1

伪代码：

```text
when ally_die(zone == 'deck'):
	gain_attack(1)
```

- 服务器维护牌库卡牌实例的 `attack_bonus`，不发给任何客户端
- 每次友方实体死亡，服务器遍历该玩家牌库实例，逐个累加
- 抽到该牌时发私有 `card_drawn`，带有效攻击力；本人此时才看到
- 加成跟随牌库→手牌保留，打出时转为实体攻击；对手只看到最终公开攻击力

### 3. 手牌内，每个友方死亡自身攻击 +1、费用 -1

伪代码：

```text
when ally_die(zone == 'hand'):
	gain_attack(1)
	reduce_cost(1)
```

- 服务器修改手牌实例修正，给本人发 `hand_card_updated`（instance_id、有效攻击/费用）
- 对手不可见
- 出牌时服务器按有效费用校验/扣费；客户端旧数据不一致时以服务器为准
- 费用最低 0；加成保留到打出并转为实体攻击

### 4. 特殊标志物条件

伪代码：

```text
when enter:
	if marker_count("special_marker_1") > 1:
		add_marker("special_marker_2", 3)
		add_marker("special_marker_3", -1)
```

- `BattlePlayerState.markers: Dictionary[String,int]`，名字任意英文字符串，数量允许负数
- 服务器执行条件与增减；标志物公开同步
- 事件示例：`markers_changed { side, changes }`；当前仅数据接口，不做 UI

## 角色/区域

- 牌库(deck)/手牌(hand) 的卡牌实例需要有独立身份（instance_id），否则同名多张无法分别累计
- 加成跟随实例移动；打出时：
  - 实体攻击 = 基础攻击 + 实例 attack_bonus
  - 费用 = max(基础费用 + 实例 cost_delta, 0)
- 隐藏区域被动的触发对对手不可见，不发动画事件；本人手牌更新可自行播手牌闪光

## 逐列战斗结算作为同步点（2026-11-28）

战斗阶段现在天然是"可分的"：引擎支持逐列推进（`combat_step_mode`），一列 = 攻击 → 死亡 → 双重打击 → 清列内战斗 Buff 的完整单元。

- 服务器侧：`advance_phase()` 进入 combat 后不再一次性算完；逐列调用
  `resolve_next_combat_column()`，每列发一条 `combat_column_resolved { turn, column, events }`，
  最后一列之后 `finish_combat_resolution()` 进入回合结束/下一回合。
- 客户端侧：收到某列事件 → 播该列动画 → 播完才允许展示下一列。这是**表现层节奏**，
  不是协议条件。
- **不要把"动画播完"当作网络同步条件**：动画时长取决于素材、帧率、是否缺失动画，
  两端不可能一致；一旦某个客户端卡顿或素材被改，另一方会被迫等待。
  协议只同步"第几列结算完了 + 事件批次"，动画各自播放。
- 需要"双方看起来同步"时的折中：客户端播完动画前不发下一条 `ack`（表现层 pacing），
  但服务器有超时（建议 1.5s/列，无头客户端 0s），超时直接推进并在下一条消息里补发。
- 断线重连的最小重放单元就是"列号 + 该列事件批次"；查询点建议按列，而不是按整轮。
- 已分胜负时不结算剩余列，服务器与客户端都必须按同一规则提前结束本阶段。

## 动画回调

服务端只发：

```json
{ "type": "animation", "trigger": "attack",
  "actor_id": 12, "target_ids": [7,9], "hit_index": 1, "hit_count": 2 }
```

- 客户端解析卡牌 `animation` 伪代码并播放；服务端不执行动画
- 同时攻击多个目标：一个事件、`target_ids` 数组，`target` 动画应用到全部
- 多段/依次攻击：每段独立事件，完整重播 `when attack`
- 法术：`trigger="cast"`，`target_ids` 为全部目标，无目标为空
- 全局特效：客户端解析 `play_fx(global, "名字")`，放到全局层
- 死亡目标视图已移除时用 ghost 视图播放

## 死亡结算顺序（服务器）

1. 标记死亡并广播死亡公开事件
2. 场上实体 `when die`/友方死亡效果
3. 该玩家牌库/手牌实例的 `ally_die(zone=...)` 被动
4. 对本人发私有手牌更新（牌库不通知）
5. 胜负/阶段推进

多个实体同时死亡按确定性顺序逐个处理；每个友方死亡给每个相关实例各加一次。

---

## 局域网对战 v1（已实现，2026-12-08）

**入口**：主界面「对战」→ 选择对战模式（人机 / 局域网）→ 局域网大厅。

**发现（UDP）**
- 每个实例在 45790..45797 里挑一个空闲端口收广播，并把 presence 包同时发往这一整段端口
  （255.255.255.255 + 127.0.0.1）——同一台机器开两个实例也能互相看见。
- presence：实例 id / 玩家名 / 英雄 / 阵营 / 对战端口 / 是否允许同阵营 / 牌组名与张数；
  4 秒没更新就判定离线。

**握手（TCP）**
- 每个实例在 45800..45811 里挑一个空闲端口监听；挑战方主动连过去，发 match_request
  （含自己的阵营、英雄、牌组 id 列表、allow_same）。
- 被挑战方校验：协议版本、同阵营时**双方都要开** llow_same；然后 andi() 产生随机种子，
  用 esolve_sides() 分边——阵营不同时各用自己阵营，同阵营时按种子随机分 p/z。
- match_accept 回传种子 + 双方资料；两边各自组装 match_info 进入 Battle。

**对局（TCP 帧协议，双端锁步）**
- 协议：4 字节大端长度 + UTF-8 JSON。消息：cmd / hash / ping / pong / ye。
- 两边用同一个 attle_seed 建 BattleEngine（BattleEngine.new(CardDatabase, seed)），
  UI 的每个操作（起手换牌/确认、出牌、延迟入场目标、结束阶段、超能力、投降）都先在本地执行，
  再发一条 cmd；对手收到后在同一个引擎上执行一次。随机数全部来自带种子的 engine.rng，
  按同样顺序消耗，因此结果一致。
- 每次动作后双方交换公开状态摘要（回合/阶段/英雄数值/场上实体），第 N 步摘要不一致就提示「同步警告」。
- 心跳 1 秒一次，同时测延迟；8 秒收不到任何消息判定掉线；TCP 断开也立即判负退出。
- 阶段时间上限沿用 phase_time_limit_seconds（默认 40 秒），到点由**当前行动方**自动结束阶段并广播。

**确定性要求（2026-12-08 修复）**
- `BattleEngine.setup()` 内部**固定按 p → z 的顺序**建玩家、洗牌、发初始手牌。否则房主（自己是 z）先洗自己的牌库、挑战者（自己是 p）先洗自己的牌库，同一颗种子的随机流会落到不同牌库上，两端手牌顺序不同 → 第一张牌就分叉。
- 新增回归测试 `tests/test_determinism.gd`：同牌组同种子，用 `player_side = p` 与 `player_side = z` 各建一个引擎，两端 p/z 的手牌与牌库顺序必须完全一致。
- 远端命令若在本地执行失败（如「费用不足」「找不到实体」），会立刻按不同步上报（`LanBattle.note_desync()`），并在日志里记录远端手牌该索引的卡牌 id。
**已知限制（v1 有意为之）**
- 锁步要求双方内存里都有完整牌堆（不含隐蔽信息隔离）；正式联机应按本文上半部分改成服务器权威。
- 大厅与对局都只用局域网：需要 UDP 广播可达；跨网段/防火墙严格的环境暂时连不上。
- 开发者测试按钮在联机对局里禁用（避免双端状态分叉）。
### 远程联机 / 内网穿透（2026-12-08）

内网穿透只需要映射 **一个 TCP 端口**（握手 + 整局对战都走这一条 TCP）；UDP 发现端口出不了 NAT，跨网络不用管。

| 用途 | 协议 | 端口 | 穿透 |
|---|---|---|---|
| 握手 + 对局 | TCP | `lan_settings.json` 的 `tcp_port`；为 0 时在 `45800..45811` 里挑第一个空闲的 | ✅ 被挑战方需要 |
| 大厅自动发现 | UDP | `45790..45797` | ❌ 不需要 |

**设置文件**：`user://lan_settings.json`（Windows 上是 `%APPDATA%\Godot\app_userdata\PVZH_MBP\lan_settings.json`），首次启动自动生成：

```json
{
  "tcp_port": 45800,
  "room_password": ""
}
```

- `tcp_port`：`0` = 自动选端口；填数字 = 固定监听该端口（隧道映射必须用固定端口）。被占用时大厅会直接报错并提示改配置。
- `room_password`：非空时，挑战方的 `match_request` 必须带对的口令，否则被拒绝「房间口令不正确」。设了口令的房间不会出现在局域网一键挑战里（列表按钮置灰，提示用「手动连接」）。

**大厅「手动连接」**：输入 `IP:端口` 或 `IP:端口#口令`（不写端口默认 `45800`），回车或点「手动连接」即可直接连对方，跳过 UDP 发现。第一次点会先自动进入大厅（需要本机牌组资料与监听端口）。

**frp 示例**（在**被挑战方**的机器上跑 frpc）：

```toml
serverAddr = "你的frps地址"
serverPort = 7000
auth.token = "token"

[[proxies]]
name = "pvzh"
type = "tcp"
localIP = "127.0.0.1"
localPort = 45800
remotePort = 7001
```

对面在大厅「手动连接」里填 `你的公网IP:7001`（有口令就再拼 `#口令`）。只有被挑战方需要穿透，挑战方只要出网即可；双方都在 NAT 后也成立。

> 安全提示：协议本身只有版本号 + 阵营/口令校验，没有账号体系。公网暴露端口时建议设置 `room_password`，并只在对局期间开隧道。