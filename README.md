# 脉宽（pulsewide）

模块级可综合 Verilog · PWM 周期/占空/死区观测栈。

- 观测页 http://127.0.0.1:8300
- 控制面 http://127.0.0.1:13300
- `docker compose up -d --build`
- 页面只展示可读摘要与表格，不出现原始结构包。

## 使能关断口径

中途关断使能后的引脚行为由 `data/fixtures/enable_policy.conf` 唯一决定：
`force_low`（出厂默认，关断即双侧安静同低、高拍账停止累加）或 `hold`
（冻结关断前最后一拍组合）；也可用 `PWM_ENABLE_POLICY=hold|force_low`
临时覆盖。五落点巡检、双口径对调、冷启动核验与验收命令见
[`ENABLE_OFF.md`](ENABLE_OFF.md)。

```sh
bash scripts/run_enable.sh        # 五落点巡检（按持久化口径）
bash scripts/run_enable_swap.sh   # 双口径对调矩阵 + SWAP_PASS 留档
bash scripts/run_enable_cold.sh   # 冷启动口径保持核验
bash scripts/run_conj.sh          # 波形 + 综合无锁存合取
bash scripts/run_hooks.sh         # 中途改册 + 双路旁听 + 使能关断钩子
```

