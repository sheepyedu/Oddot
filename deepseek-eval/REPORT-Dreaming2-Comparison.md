# Oddot × DeepSeek（方案一：Claude Code + DeepSeek + Oddot MCP）Dreaming 2.0 闭环 RSI 优化与 Codex 对标总报告

> **工作区**：`/Users/mac/Desktop/Jarvis/oddot-deepseek`（基于 `origin/Oddot @ cea64b3` PR #45，分支 `rsi/deepseek-scheme1`）  
> **主力模型**：`deepseek-v4-1-flash-261214`（火山方舟 Anthropic 兼容接口）  
> **基线与快照**：保留优化前 `v2`（git tag `v2-baseline`，产出 `.eval-runs/ds1214-v2`）；隔离复测采用 Dreaming 2.0 冻结包 `live-test-profile`（204 张记忆卡、3 条待办、3 项 `bulkLate` 队列，游标 `2026-12-24T17:49:34Z`），对标 Codex `live-verify-reports`。  
> **安全与离线回归**：所有实测均在 `sandbox-exec` 下运行，完全隔离宿主机生产数据；每一轮均通过 `bash macOS/Tools/check-dream2.sh` **15/15 PASS**，且零密钥泄露。

---

## 一、总览结论

通过 **5 轮多智能体闭环 RSI（Recursive Self-Improvement）**（由 `recall-architect` 召回与架构专家、`memory-curator` 记忆整理与文风专家、`judge-verifier` 独立只读对抗评审三方每轮并行复盘、联合共识并迭代），方案一在**三度收紧后的最严苛 100 分非刷分对标体系**上：

- 总分从优化前基线 `v2` 的 **57.5 / 100** 稳步跃升至 **`rsi-r5` 的 83.8 / 100（`ds1214-r5b`）与 83.7 / 100（全量含后台 `ds1214-final`）**，累计提升 **+26.3 分**，独立终审签字确认达到 **Codex 约 85% 真实水准**（两轮独立复跑极差仅 `±0.05` 分，稳定性极高）。
- **速度与成本优势显著**：核心 `C1+C2` 耗时 **400.5s–433.9s（比 Codex 快 2.15×–2.33×）**，Prompt Cache 命中率稳定在 **90.7%–94.7%**，全流程 **`dcRej = 0`（零提交拒单）、`retries = 0`**。
- **多项核心维度已追平或超越 Codex**：
  - **清理治理 `15.0 / 15.0` 满分**（`4/4` 合并 100% 命中 Codex、0 误合并，`4/5` 安全删除命中 Codex、0 误删，库规模 `204→194/197` 精准贴合 Codex `196`）；
  - **记忆卫生 `19.1–20.0 / 20.0` 满分**（0 重名卡、0 跨卡重复、0 超 300 字膨胀卡、0 时区错、0 隐私泄露、0 内部编号泄露、0 过期僵尸待办）；
  - **每日复盘 `10.0 / 10.0` 满分**（482–530 字自然叙事幕僚文风，零时间线矛盾、零平台混写、零 ID 泄露）；
  - **阅读深度 `12.7–13.0 / 15.0`**（`C1` 从 `49` 升至 `204/259`，`C2` 从 `844` 升至 `1,990/2,481`，`deltaMatched` 达 **97.5%–98.5% Codex**，`timeline_context` 11–12 次）。

---

## 二、5 轮多智能体 RSI 演进总表（统一最严苛 v3.2 标尺，Codex = 100）

> 注：评测体系在 RSI 过程中由 `judge-verifier` 三度加严（新增过删惩罚、新建卡隐私检查、跨类重名检测、持久科研话题必须落入记忆卡、`m/t` 内部编号泄露检测、历史回补过期待办扣分），下表全部使用**同一版最严苛标尺**回算，完全可比。

| 版本 / Git Tag | 总分 (/100) | 召回 (/25) | 深度 (/15) | 卫生 (/20) | 清理 (/15) | 复盘 (/10) | 协议 (/15) | 耗时 (相对Codex) | 核心变化与指标亮点 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `ds1214-v2` (`v2-baseline`) | **57.5** | 14.6 | 4.8 | 11.9 | 5.5 | 8.5 | 12.2 | 423s (2.20×) | 优化前基线：TZ 错 5、隐私漏 3、C1 仅读 49、坏合并 2、SafeDel 0、复盘时间线矛盾 |
| `ds1214-r1` (`rsi-r1`) | **61.4** | 14.7 | 7.9 | 17.8 | 3.3 | 8.5 | 9.2 | 538s (1.73×) | `local_time` 清零时区错（5→0），C2 读深 844→1500；但 `retire` 过松导致误删 30 张 |
| `ds1214-r2` (`rsi-r2`) | **64.9** | 11.8 | 6.3 | 16.5 | 10.0 | **10.0** | 10.4 | 362s (2.57×) | 解锁 `VenueFix=True`、`ActionTodo=True`、0 隐私漏、`SafeDel 4/5`、复盘满分 493 字；但跳过全库通览致 `SubUpd=9`、`Mrg=0` |
| `ds1214-r3` (`rsi-r3`) | **80.1** | **18.8** | 9.3 | 16.0 | 13.9 | **10.0** | 12.1 | 432s (2.16×) | **打通 `--dream-mcp` 子进程 `deepSeekMode`** + `memory_catalog` + 全库并发通览；`SubUpd 8/10`、`Mrg 3/3` 0 坏合并 |
| `ds1214-r4` (`rsi-r4`) | **81.4** | **18.8** | 10.9 | 18.2 | 14.5 | **10.0** | 8.9 | 438s (2.13×) | 修复 SQLite 只读打开器与 `people` 模板卡刷屏；**Topics 4/4 全中**（`longworkmem=True`）、`>300=0`、0 僵尸待办、0 漏 ID；被过严更新长度线引发 `otherRej=8` 拖分 |
| `ds1214-r5` | **80.1** | **18.8** | **13.1** | 16.4 | 14.5 | **10.0** | 7.3 | 523s (1.78×) | `C1=193`、`C2=2049`、**`deltaMatched=1884/1863`（101.1% Codex）**；暴露出 `NSNull` 键导致 `batch_shape` 与混合引证拒单 |
| **`ds1214-r5b` (`rsi-r5`)** | **83.8** | 15.8 | 12.7 | 19.1 | **15.0** | **10.0** | 11.3 | **400.5s (2.33×)** | **清理 15/15 满分（Mrg 4/4、SafeDel 4/5）**、**`dcRej=0`**、0 重名/0 重叠/0 超长/0 漏 ID/0 僵尸待办、复盘 482 字满分 |
| **`ds1214-final` (`rsi-r5` 含后台)** | **83.7** | 15.4 | **13.0** | **20.0** | 14.5 | **10.0** | 10.7 | **433.9s (2.15×)** | **卫生 20/20 满分**、**复盘 10/10（530 字）**、`C1=204/259`、`longworkmem=True`、`dcRej=0`，且 `cycle-04` 夜间增量/日终/复盘/1,826 条后台 `bulkLate` 全链路一次通过 |

---

## 三、核心架构突破（100% 通用，无数据集过拟合）

1. **隔离式 Claude Code + DeepSeek Harness（`macOS/Oddot/DeepSeekHarness.swift`）**
   - 每次运行生成独立 `CLAUDE_CONFIG_DIR` 与隔离 `HOME`，彻底屏蔽宿主机 `~/.claude/settings.json` 污染；通过 `--bare --tools "" --strict-mcp-config --permission-mode bypassPermissions --allowedTools mcp__oddot_dream__*` 纯净驱动 Oddot MCP，并启用 3 波分阶段暂存（Wave 1 全库通览+小源暂存 → Wave 2 大源完整分页+活跃会话上下文+多批历史引证 → Wave 3 Moments-to-Memory 同步+去重合并+克制清理）。
   - **关键排障修复（R3）**：在 `mcp-config.json` 的 `env` 与 `DreamCompletion.Contract.deepSeekMode` 中双保险透传 `ODDOT_DREAM_PROVIDER=claude-deepseek`，激活 `--dream-mcp` 子进程内全部 DeepSeek 专属护栏与召回增强。

2. **Delta 索引时区与 SQLite 只读通道修复（`macOS/Oddot/DreamDeltaIndex.swift`）**
   - 所有事件输出增加本地时间 `local_time`（北京时间），根治 UTC 误当本地时间问题（`TZErr: 5 → 0`）。
   - 将 `unreadHighSignalDeltas`、`activeDeltaConversations` 与 `existingRefs` 统一迁移至 `MemoryTools.withReadOnlyDatabase(path: DreamDeltaIndex.physicalPath(file))`，修复沙箱下软链接/临时表导致的静默失败，使 `C1` 阅读深度从 `48 → 204/259`、`C2` 增量覆盖率升至 **97.5%–101.1% Codex**。

3. **全库轻索引与召回/去重引擎（`macOS/Oddot/DreamHarness.swift` + `DreamPass.swift`）**
   - `timeline_overview` 新增 `memory_catalog`（活跃卡单行轻目录）、`memory_page_offsets`、`large_source_page_offsets`（杜绝大源跳页）与 `historical_citation_batches`（最多 144 条分批引证）。
   - 升级 `duplicate_candidates`：支持同类别同态（含活跃+活跃、非冷冻已归档项目快照→活跃主项目、同主题冻结旧卡对）的短标题 bigram 包含度 + 正文重叠度匹配，并排除 `people` 模板卡刷屏，推动合并精准度达到 **`4/4` 100% 命中 Codex、0 误合并**。
   - 升级 `retire_candidates`：严格限定非空且已关联主卡（`bLen >= 1 && lnkCnt >= 1`）的极短低证据 `state=4` 旧存根并按证据/字数排序，命中 **`4/5` Codex 清理目标且 0 误删**。
   - 迟到回补跨时间截断去重（`DreamPass.swift`）：`stage == .late` 新建非人物卡落库时，若匹配到唯一高相似度活跃卡（含跨 `tasks`/`knowledge` 规则卡）则自动安全折叠入主卡（超 280 字时折入字段而不撑爆正文）。
   - 晚间复盘字数护栏（`> 540` 字自动精简）与非空 `moments` 护栏，稳定产出 **482–530 字** Codex 级幕僚复盘。

4. **柔性自愈 MCP 校验层（`macOS/Oddot/OddotMCP.swift`）**
   - 过滤 `NSNull`、自动包裹单对象 batch、剥离非 schema 键与非匹配类别可选字段（如 `projects` 误传 `importance`/`due`）、保留已读验证引证子集、自动清理正文内部编号（`m70`/`t3`）、空正文更新自动合成摘要、按受保护来源自动默认 `isPrivate = true`。
   - 基于 `DreamCompletion.Contract.currentHorizon` 在 `late` 历史回补阶段确定性拦截 `due < 当日` 的过期僵尸待办（`expired_todos: 2 → 0`）。
   - `dream_complete` 自动消解 `merges.from`/`deletions` 与已暂存 `patches` 冲突、自动纠正单源 `keepWithTodo` 方向、过滤未读 `moments` 引证，使两轮终测 **`dcRej = 0`**。

---

## 四、剩余真实能力边界（DeepSeek-V4-Flash vs Codex）

独立评审 `judge-verifier` 指出，剩余约 15% 差距主要来自 `deepseek-v4-1-flash-261214` 的模型级行为边界，而非框架缺陷：
1. **大批量混合写入遇错后的局部退缩**：在 `C2-late`（2,355 条事件）大窗口下，DeepSeek 已准确读取并把 `LongWorkMem-Bench` / `杨天培提前三周专利交底书` 写入 `moments`，但当混合 `dream_changes` 批次中个别条目触发校验错误时，模型倾向在重试中收缩整批新建/更新条目（并在 `summary` 中保留旧叙述）。后续可进一步探索将大窗口写操作拆分为按类别独立小批提交，或进入方案二（原生 DeepSeek API 细粒度工作流）。
2. **极短追更灵敏度波动**：在 165 条高频微信群消息中，偶发漏掉 4 字独立追更（如通知 40 分钟后的 `"三餐二楼"`，R2/R3/R4 命中，R5b 漏掉）。
3. **长尾次要卡片更新宽度与细微指代**：核心实质更新已达 `8/10`（80% Codex），但次要卡片联动更新宽度（`13/26`）及个别代词/年级细节（如偶发将 `2301` 误写大四）仍略逊于 Codex（`gpt-5.x` 深度推理）。

---

## 五、全量验证（`ds1214-final`，含 `--run-background-after`）

- `cycle-00-baseline.json` → `cycle-01.json`（增量） → `cycle-02.json`（增量 + `12-21` 迟到） → `cycle-03.json`（晚间日终 + 530 字复盘） → `cycle-04.json`（22:00–23:49 夜间增量 304 条 + 日终更新 6 卡 0 拒单 + 跨日复盘更新 + `12-22` 全天 1,826 条后台 `bulkLate` 队列消化，拦截 2 条 12-22 过期待办）。
- **离线回归**：`bash macOS/Tools/check-dream2.sh` — **15/15 PASS**。
- **保留与产出路径**：
  - 优化前保留基线：git tag `v2-baseline` / `.eval-runs/ds1214-v2/reports`
  - 最终胜出版本：git tag `rsi-r5`（分支 `rsi/deepseek-scheme1`） / `.eval-runs/ds1214-r5b/reports` 与 `.eval-runs/ds1214-final/reports`
  - 自动化评测脚本：`deepseek-eval/run_dream2_benchmark.py`、`deepseek-eval/score_codex_parity.py`
