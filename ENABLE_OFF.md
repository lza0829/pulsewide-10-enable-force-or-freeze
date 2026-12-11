# 使能关断口径（enable-off policy）

运行中途把使能（`enable`）拉低后，高侧/低侧引脚曾经出现两种互相打架的表现：
要么立刻双双安静同低，要么冻结在关断前最后一拍的电平组合。根因是输出改写点
没有唯一的口径钩子——波形页看到的脚电平与占空对照的高拍累加各算各的，于是
"对不上账"。

本仓用**一个参数化输出钩 + 一个按真实引脚采样的高拍账**把这件事钉死。

## 两种口径（同一批样本，输出互斥）

| 口径 token | 含义 | 关断后高/低脚 | 关断后高拍账 |
| --- | --- | --- | --- |
| `force_low`（出厂默认，硬件安全） | 强迫同低 | 立即 `pwm_p=0, pwm_n=0`（LL 安静同低） | 不再累加 |
| `hold` | 冻结末态 | 维持关断前最后一拍的组合（PH / NL / LL 原样冻结） | 冻结期间若高脚为高则继续按真实脚计拍 |

两种口径对**同一份中途关断样本**的输出必须互斥不同；切换口径后，高段关断组
与低段关断组的关断后状态必须对调。

## 单一事实来源与三处同读

口径只在一个地方落字：`data/fixtures/enable_policy.conf` 里唯一的有效 token
（`force_low` 或 `hold`，`#` 开头为注释）。优先级：

1. 环境变量 `PWM_ENABLE_POLICY=force_low|hold`（临时覆盖，不改文件）；
2. `data/fixtures/enable_policy.conf` 的首个非注释 token；
3. 缺省 `force_low`。

`scripts/run_enable.sh` 把同一选择同时送到：

- 编译宏 `-DPWM_ENABLE_HOLD` → TB 内 `POLICY_HOLD` 期望与
  `pwm_top #(.ENABLE_OFF_HOLD(...))` 参数（RTL 侧 `enable_off` 的
  `POLICY_HOLD` 参数）；
- Python 侧 `harness/enable_report.py` 的日志口径判定与页面/终局并读灯。

所以 RTL 实际行为、自检 TB 期望值、页面灯三者永远是同一口径，不存在
"RTL 按 A 跑、报告按 B 判"。

## 硬件结构

- `rtl/enable_off.v`：插在波形整形器 `pwm_shaper` 与对外引脚之间的唯一
  输出改写点。全部输出为时钟寄存器（`always @(posedge clk or negedge rst_n)`），
  没有任何组合反馈/锁存推断：
  - `enable=1`：透传 `live_p/live_n`；
  - `enable=0, POLICY_HOLD=1`：寄存器保持上一拍；
  - `enable=0, POLICY_HOLD=0`：双脚同步置 0。
- `rtl/beat_account.v`：在**最终引脚** `pwm_p` 上按拍累加 `high_beat_count`
  （异步复位、时钟使能采样）。因为计数点在口径钩之后，`force_low` 关断后
  引脚变低自然停止累加；`hold` 冻结高脚为高时账继续走——占空对照与边沿页
  天然对账，无需第二份策略逻辑。
- `rtl/pwm_top.v`：新增参数 `ENABLE_OFF_HOLD` 与输出端口
  `high_beat_count`；原有端口与其它例化保持不变。
- `tb/tb_pwm_enable.v`：五落点巡检 + 独立 TB 拍数镜像
  `tb_edge_beats`，结束时与 RTL `high_beat_count` 交叉核对
  `BEAT_ACCOUNT_MATCH`；并例化一路**始终使能**的邻通道 DUT
  （`dut_neighbor`），核对其升降沿计数在关断窗口前后持续增长。

## 五个关断落点（全部用可观测条件自适应定位，不写死拍号）

夹具配置 `period=16 duty=8 dead=2`（高段 `count<8`，死区为高/低段之间的
同低空隙）。每个落点都做 settled 采样（`@(posedge clk); #2;`）并逐拍检查：
双脚永不同高、电平符合当前口径期望、输出协议行 `ENABLE_SAMPLE/ENABLE_LANDING`。

| 落点 | 定位条件 | 关断前组合 | force_low 关断后 | hold 关断后 |
| --- | --- | --- | --- | --- |
| `high_mid` 高电平段中部 | `count` 落在 2..6 且 `p=1,n=0`（PH） | PH | **LL** | **PH**（冻结，关断窗内高拍仍计） |
| `low_mid` 低电平段中部 | `count` 落在 10..13 且 `p=0,n=1`（NL） | NL | **LL** | **NL**（冻结低侧） |
| `dead_gap` 死区同低空隙内 | 先后见到 PH、NL 后等到 `p=0,n=0`（LL） | LL | LL | LL（末态本就同低，两口径一致） |
| `reopen` 关断后马上重开 | 高段条件出现后关断 2 拍即 `enable=1`，随后 18 拍检查恢复翻转 | PH | LL→恢复轮换 | PH 冻结 2 拍→恢复轮换；`resume_toggles>0` |
| `wrap_span` 关断区间跨期末回绕 | 等到 `count_out===14` 再关断，关断 8 拍内核对计数冻结、不发生回绕；重开后 30 拍内必须见到回绕 | NL | LL | NL 且计数停在 14；重开后回绕复现 |

每落点输出 `ENABLE_CASE_RESULT landing=<name> result=PASS|FAIL`；末尾
`ENABLE_SUMMARY policy=<tag> landings=5 passed=5 failed=0` 与
`TB_PASS enable-off five landings consistent policy=<tag>`（失败则 `TB_FAIL`，
脚本 `grep -q TB_PASS` 守门）。

实测对账（force_low 出厂轮）：`BEAT_ACCOUNT_MATCH rtl_total=33 tb_total=33`；
邻路 `NEIGHBOR_LIVE rise_before=10 rise_after=16 delta=6 case_window_rise_sum=4`
（邻路全程使能，不受关断影响）。

## 验收命令

```sh
# 1) 按持久化口径（conf 当前为 force_low）跑五落点巡检
bash scripts/run_enable.sh

# 2) 临时换到对面口径跑同一套 TB（不改 conf）
PWM_ENABLE_POLICY=hold bash scripts/run_enable.sh

# 3) 双口径对调矩阵：force 与 hold 各跑一轮，校验互斥与高/低组对调，
#    留档 data/runs/enable_swap.json，并把 enable.log 恢复到持久化口径
bash scripts/run_enable_swap.sh        # 成功末行 SWAP_PASS

# 4) 冷启动核验：全新进程按 conf 再跑一轮，确认口径不随进程丢失
bash scripts/run_enable_cold.sh         # 成功末行 COLD_PASS，留档 enable_cold.json

# 5) 合取两路验收：基线波形 + 综合晒单（无锁存痕迹）
bash scripts/run_conj.sh                 # 末行 CONJ_PASS / SYNTH_PASS no_latch_markers

# 6) 全部钩子：中途改册 + 双路旁听 + 使能关断五落点
bash scripts/run_hooks.sh                # 末行 HOOKS_PASS
```

一键总验（终局并读后端视图实际执行的就是这两条）：

```sh
bash scripts/run_conj.sh && bash scripts/run_hooks.sh
```

## 证据与页面

- `data/runs/enable.log`：最近一轮五落点完整日志（页面与终局灯读它）。
- `data/runs/enable_force_low.log` / `enable_hold.log`：对调矩阵保存的两侧日志。
- `data/runs/enable_swap.json`：5×2 矩阵与 9 项对调/互斥检查（`ok:true`）。
- `data/runs/enable_cold.json`：冷启动持久化核验（`ok:true`，active=log 口径）。
- 网页导航「使能关断」（`/enable`，按钮「跑关断五落点」→ `POST /api/enable`）
  给出五落点表与对账结论；「高低边沿」(`/edges`) 同表只读呈现；
  「终局并读」(`/suite`，`POST /api/suite`) 的总灯要求
  `run_conj`、`run_hooks`、`enable_report.status()` 三者同时为真，
  并展示 swap 留档状态与当前口径。
- 「双路旁听」(`/neighbor`) 经 `harness/dual_slot.py` 的
  `ThreadPoolExecutor(2)` 双线程并行读取
  `data/fixtures/slot_a_line/marks.txt`（`A_HIGH/A_LOW`）与
  `slot_b_line/marks.txt`（`B_HIGH/B_LOW`）；这两份标记文件与旁路读取逻辑
  均未因关断钩改动。

## 综合不冒锁存器

`enable_off` 与 `beat_account` 全部使用时钟寄存器 + 同步/异步复位，
关断分支只做寄存器赋值或同步置零，没有 `always @(*)` 里的保持型赋值。
`scripts/run_synth.sh` 跑 yosys 并由 `harness/synth_parse.py` 扫描
`$_DLATCH`/`$dlatch` 等锁存器痕迹，命中即 `SYNTH_FAIL`；当前晒单为
`SYNTH_PASS no_latch_markers`，且日志中 `enable_off`、`beat_account`
模块均被综合纳入。

## 工具链说明

脚本优先使用 PATH 上的 `iverilog`/`yosys`；找不到时自动回退到
`/home/node/eda-env/bin`（本机用户态 micromamba/conda-forge 安装的
Icarus Verilog 13 与 Yosys 0.71），因此在本工作区直接 `bash scripts/...`
无需额外 `export PATH`。容器 `Dockerfile.api` 则在镜像内 `apt-get install`
`iverilog yosys`，不依赖该回退路径。

## 变异自检（证明检查有牙）

开发期曾临时把 `enable_off.v` 的 `force_low` 分支改成保持、把 `hold` 分支
改成强制同低：两次变异都使 TB 以非零退出，并精确报出预期的四个落点失败
（`dead_gap` 因末态本就是 LL 而两口径都过，符合设计）。变异随后已还原，
还原后双口径各轮均绿。
