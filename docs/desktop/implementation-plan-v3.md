# Win Dev Ops Desktop — 架构设计与分阶段实施计划 v3（M-1 至 M3）

> 2026-12-06。以 Carbon 的 v1 和 Muse 的 v2 为底稿，细化 M-1 基线与 M0 引擎交付。实现和验收状态以对应里程碑的证据为准。

Desktop 以安装包 `6–8 MB` 和关窗驻留内存 `<8 MB` 为目标，托盘与发布验收口径见 §5。诊断规则、判定阈值、变更执行和回滚统一留在 PowerShell 引擎。Desktop 与 CLI 共用套件集成的脚本。Rust 负责调用编排和原始数据采样，UI 根据引擎 JSON 展示诊断与风险判定。

## 0. v2 → v3 修订

| 修订点 | v3 决定 |
|---|---|
| 运行时 | 首版统一使用 PowerShell 7。缺失时提示安装，安装完成后重新探测。5.1 兼容作为单独的产品决策。 |
| 同步与补丁 | M-1 复现现有提交，统一共享日志母版与副本的工作树换行。每份补丁在源仓完成行为等价迁移后再退出。 |
| M0 范围 | Storage 普通用户执行器完成真实的审计、预览、审批、执行和 Undo 闭环。M0 定义分权与部分回滚语义，真实管理员入口在对应里程碑接入并单独验收。 |
| 隔离舱 | 同卷隔离保留回滚数据。M1b 到期进入可清除状态，由用户显式授权清除。 |
| 后续交付 | 保留 Glisse 隔离层、双语双主题、M1a/M1b 拆分与 M3 签名发布。后续专科在对应里程碑接入执行契约。 |

---

## 1. 核心架构决策

| 编号 | 决策域 | 已敲定方案 |
|---|---|---|
| **Q1** | **产品定位与演进** | V1 为**独立确定性运维工作台 + 轻量 AI Plan 审批收件箱**（日常零 LLM 依赖）；预留 **Command Bus + 侧边栏 Agent 扩展槽**，后期平滑演进 V2 AI-Native 驾驶舱。所有命令（含 V2 Agent 发起的）必须经 `ops_runner` 路由到引擎执行器，不得绕过硬拦截 |
| **Q2** | **桌面壳与前端栈** | **Tauri v2 + React 19 + TypeScript + Vite + Tailwind v4 + `0kzh/glisse`**。Glisse 仅经自有抽象层 `ui/primitives` 引用；数据面组件为 Fluent 风格扁平实现，不依赖玻璃材质 |
| **Q3** | **执行引擎接口** | 业务规则、判定、Dry-Run、执行和 Undo 由 PowerShell 7 引擎提供。Rust 负责原始遥测、目录体积下钻和调用编排。 |
| **Q4** | **仓库拓扑与同步** | 同仓 Monorepo（`win-dev-ops/desktop/`），保留插件打包白名单。共享日志母版在套件 `scripts/`。同步从固定 Tag 与 commit 生成各专科 payload，套件补丁按行为等价门禁逐份迁移。 |
| **Q5** | **提权与 UAC 模型** | **UI 永远以普通用户启动**（保障 Explorer 拖拽与真实 `HKCU` 环境）；含提权动作时走**按需单次 UAC (`RunAs`) 批处理**，零常驻 `LocalSystem` 系统服务 |
| **Q6** | **后台托盘与防重** | 点 `[X]` 默认销毁 WebView2，保留托盘及待审批角标，设置可切为彻底退出。检测 `WindowsStorageOps-DriftSentinel` 计划任务避免重复弹窗。电源快捷开关随 Perf 执行入口在 M2 接入。 |
| **Q7** | **状态、时光机与通信** | 沿用五个现有技能日志根。共享日志生成 `run-manifest.json`，按里程碑扩展覆盖面。分诊历史、隔离舱和文件式 AI 收件箱见 §4。 |
| **Q8** | **视觉分层与国际化** | **`Glisse` 液态玻璃**接管骨架/顶栏/开关/弹窗/五维主卡片（Win11 WebView2 Chromium 实时折射 `#050811` 极光底板）+ **Tailwind 轻量平铺**渲染高密度表格/Diff/终端；首版内置 **`zh-CN` / `en-US` 双语**与**深/浅双主题**；每种 finding 配备人类文案模型，无障碍为门禁项 |
| **Q9** | **分发与零残留更新** | **NSIS 单用户安装包 + 绿色便携版 `.zip`** 双产物；更新走 **Tauri updater**（签名校验，更新包下载至 `%TEMP%`、校验通过安装后立即自删）；安装包与可执行文件做 **Authenticode 签名**。WebView2 采用在线 bootstrapper（Win10 无 WebView2 时联网安装，安装包体积门禁不含此项，须在下载页明示） |
| **Q10** | **交付节奏** | `M-1 基线复现` → `M0 Storage 执行契约` → `M1a 玻璃壳+总检+Storage 闭环` → `M1b 时光机/隔离舱/AI 收件箱` → `M2 Perf/Env` → `M3 Net/App+签名发布流水线` |

---

## 2. 系统总体架构与权限分离流

### 2.1 三层双头单核拓扑

```mermaid
flowchart TD
    subgraph Agents["外部 AI 宿主 (Claude / Codex / Antigravity)"]
        A1["技能调用 (SKILL.md)"]
        A2["投递待批计划 (inbox/pending/*.json)"]
    end

    subgraph UI["Layer 3: WebView2 前端 (按需创建 / 关闭即销毁)"]
        U1["Glisse 交互骨架 (Sidebar / Toolbar / SegmentedControl / Dialog)"]
        U2["五维总控台 + 5 大专业工作台 (Tailwind 高密度 Table / Diff / Log)"]
        U3["时光机回滚轴 + 隔离舱清理 + AI 审批收件箱 + V2 Agent 扩展槽"]
    end

    subgraph Rust["Layer 2: Tauri v2 Rust 宿主 (src-tauri, 常驻 <8MB)"]
        R1["Live Telemetry 原始数值 (windows-sys 1Hz: RAM / Commit / NonPaged / Disk / TUN / Power)"]
        R2["Fast Tree Sizer (多线程目录体积下钻扫描器)"]
        R3["Script & UAC Orchestrator (PowerShell 7 调度、预览审批、步骤记录)"]
        R4["State & Inbox Watcher (notify 监听 5 大日志根 + inbox + 隔离舱索引)"]
        R5["Tray Sentinel (右键快捷切换 + 计划任务防重 + Windows Toast)"]
    end

    subgraph Kernel["Layer 1: 共享安全执行内核 (skills/*/scripts/*.ps1)"]
        K1["只读审计 (*-audit.ps1 -OutJson)"]
        K2["预检、Dry-Run 与执行（Storage 首先接入）"]
        K3["步骤记录、运行清单与分权回滚"]
    end

    A1 --> Kernel
    A2 --> R4
    UI <-->|"Tauri Typed Commands & Channel"| Rust
    R3 --> Kernel
    R4 --> Kernel
```

**判定单源规则**：UI 上的绿/黄/红、P0/P1、风险徽章全部来自引擎 JSON；Rust 遥测只提供顶栏原始数值胶囊（如「内存 78%」），不做阈值判定。目录体积：Rust 扫描结果用于下钻展示，Storage 工作台的「可释放」结论仍以引擎审计为准；两者口径由对齐测试锁定（见 §6）。

### 2.2 普通用户 UI 与按需单次 UAC 交互时序

M0 通过 PowerShell 测试调用者验证普通用户路径。M1a 接入 Desktop。管理员路径从 M1b 的 Storage 高级面板开始逐域接入。

```mermaid
sequenceDiagram
    actor User as 用户
    participant Host as Desktop（普通用户）
    participant Engine as PowerShell 7 引擎
    participant Admin as 管理员执行器
    participant Journal as 步骤记录与运行清单

    User->>Host: 打开本地草案或 AI 投递计划
    Host->>Engine: 请求结构化预览
    Engine-->>Host: 计划快照标识、逐动作预检、审批要求
    Host-->>User: 展示实际目标、前后值、风险及权限
    User->>Host: 确认该快照，必要时单独确认永久删除
    Host->>Engine: 提交快照和审批信息
    Engine->>Engine: 重新校验计划与当前状态
    alt 快照、审批及状态校验通过
        Engine->>Journal: 保存运行记录，逐步持久化回滚信息
        Engine->>Engine: 以发起用户身份执行普通用户阶段
        opt 普通用户阶段成功，且还有管理员阶段
            Host->>Admin: 以固定入口发起一次 UAC
            Admin->>Admin: 校验同一运行及管理员阶段前置条件
            Admin->>Journal: 写入管理员阶段结果
        end
        Engine->>Journal: 汇总实际完成的步骤及回滚能力
        Host-->>User: 展示结果与可用的 Undo
    else 前置条件不满足
        Engine-->>Host: 返回拒绝原因，必要时重新预览
    end
```

---

## 3. 深模块划分（Deep Modules Design）

遵循“窄接口、深实现”原则，`desktop/` 内部拆分为 5 个边界清晰的深模块，避免前端组件直接拼命令行参数：

### 3.1 Rust 后端模块 (`desktop/src-tauri/src/`)
1. **`runtime_guard`（环境自检与路径解析器）**
   - 窄接口：`check_environment() -> RuntimeHealth`
   - 隐藏细节：定位并校验 `pwsh.exe` 7+，缺失时显示安装说明，启动时可重新探测。开发环境与安装包资源目录使用同一套脚本入口。
2. **`telemetry`（零进程开销 1Hz 原生探针）**
   - 窄接口：`subscribe_live_metrics(channel)`
   - 隐藏细节：调用 `GetPerformanceInfo`、`PowerGetEffectiveOverlayScheme`、`GetDiskFreeSpaceExW` 及网卡快照。仅在主窗口可见或托盘菜单展开时采样。电源 Overlay 变更经 Perf 执行器的预览、确认与回滚流程。
3. **`tree_scanner`（并行目录体积加速引擎）**
   - 窄接口：`scan_directory_sizes(root, max_depth, cancel_token) -> Stream<DirNode>`
   - 隐藏细节：使用 `jwalk` / Win32 `FindFirstFileExW` 并行统计体积，**硬性跳过 `FILE_ATTRIBUTE_REPARSE_POINT`**（与 `safe-fs.ps1` 的 `/XJ` 口径严格一致，绝不重复计算 Junction 或触发 OneDrive 云端文件下载），支持随时取消。与引擎审计的体积口径用对齐 fixture 测试锁定（§6）。
4. **`ops_runner`（统一脚本与单次 UAC 编排器）**
   - 窄接口：`run_audit(domain, opts)`、`preview_plan(domain, plan)`、`execute_plan(domain, plan, auth_flags)`、`run_undo(run_id)`
   - 隐藏细节：管理 PowerShell 7 子进程、计划快照、单次 UAC、步骤通知和结构化终态。桌面草案与收件箱使用同一调用入口。
5. **`vault_and_inbox`（时光机、隔离舱与 AI 收件箱索引器 + 托盘守护）**
   - 窄接口：`list_runs()`、`list_quarantine_items()`、`purge_or_restore_quarantine(id, action)`、`list_inbox_plans()`、`resolve_inbox_plan(id, decision)`、`list_triage_history()`
   - 隐藏细节：聚合现有日志目录下的运行清单及老日志，索引分诊历史，监听收件箱并验证文件，维护 WebView2 窗口销毁和重建及计划任务防重。隔离舱的清除和恢复调用 PowerShell 引擎。

### 3.2 前端模块 (`desktop/src/`)
1. **`ui/primitives/`（Glisse 隔离层，R4 新增）**
   - 全应用对 `glisse` 的引用只允许出现在本目录；对外暴露自有组件签名（`GlassSurface`、`Segmented`、`Switch`、`Dialog` 等）。替换 Glisse 或切换 Fluent UI React 时只改本层。
   - 退出准则：Glisse 出现未修复的 WebView2 渲染缺陷、API 破坏性变更且无迁移路径、或连续 3 个月无维护提交时，触发评估切换。
2. **`shell/`（液态玻璃应用壳）**
   - 底层固定极光画布（`#050811` 极光渐变，标记 `data-glisse-backdrop`；素材以文件形式随仓提交，不引用仓外路径）；
   - `SidebarProvider` + `Sidebar`（五维导航 + 时光机/隔离舱 + AI 收件箱角标 + 预留右侧 V2 Copilot 抽屉槽 `AgentSlot`）；
   - 顶部悬浮 `Toolbar`（1Hz 原始数值胶囊 + 一键总检按钮 + 语言/主题切换）。胶囊颜色只反映引擎最近一次判定，无判定数据时用中性色。
3. **`execution-drawer/`（全支柱通用的 Plan 预览 / 执行 / 回滚抽屉）**
   - 无论是从任意工作台点“生成清理方案”，还是点开 AI 收件箱里的 `plan.json`，统一进入同一个 `Sheet` / `Modal`：展示 Dry-Run 前后对比、提权提示、永久删除二次确认 `Checkbox`、实时步骤进度条与执行后的一键 Undo 入口。收件箱来源计划额外展示「来源（未验证）」与投递时间。
4. **`studios/`（6 大业务视图）**
   - `TriageDeck`（五维雷达总控台 + 历史趋势）、`StorageStudio`、`PerfPowerLab`、`EnvDoctor`、`NetworkMatrix`、`AppBoxer`，外加 `TimeMachineVault`（回滚时间轴 + 7 天隔离舱释放面板）。
5. **`copy/`（人类文案模型，S6 新增）**
   - 每种 finding 类型一份文案条目：`title`（人话标题）、`explanation`（这是什么/为什么值得处理）、`risk`（处理与不处理的风险）、`reversibility`（可逆/隔离 7 天/永久）。条目随 i18n 资源双语维护；引擎 JSON 只给结构化字段，文案不进引擎。

> [!WARNING]
> **Glisse GPU 渲染护栏**：`Glass` 折射滤镜仅用于 `Sidebar`、`Toolbar`、弹窗及顶层汇总卡片（单屏不超过 8–12 个玻璃实例）；PATH 条目表、文件归属列表、JSON Diff 和实时日志流必须使用置于单层 `Glass(variant="regular")` 内部的扁平虚拟列表/表格，并提供“降低透明度”一键开关。降低透明度开启后全部玻璃面降级为实色，功能不受影响（无障碍门禁，S6）。

---

## 4. 跨端数据与执行契约

### 4.1 脚本入口与结构化结果

| 操作 | M0 入口与调用约定 |
|---|---|
| 总检 | `workstation-triage.ps1 -OutJson <path> -Quiet`。消费现有 `schema_version: 2`、五维状态、覆盖率和耗时。 |
| Storage 审计 | `fast-audit.ps1` 增加可选 `-OutJson <path>`，输出 `schema_version: 1`、`collected_at`、`volumes[]` 和 `findings[]`。卷记录包含盘符、总容量与可用字节及采集状态。Finding 至少包含稳定类型、严重程度和文案参数。部分采集与未知值在输出中显式标记。 |
| 计划预览 | `invoke-storage-plan.ps1 -PlanPath <path>` 保持默认 Dry-Run。增加结构化输出选项，复用执行器的校验逻辑。 |
| 执行 | 沿用 `-Execute -ConfirmedByUser`，永久删除仍要求 `-ConfirmPermanentDeletion`。Desktop 的结构化调用额外验证预览快照和审批记录。 |
| Undo | 按引擎写出的运行 ID 与步骤记录，通过固定回滚入口调用该运行的有效回滚记录。现有 CLI 生成的 Undo 方式继续可用。 |

现有 CLI 参数、默认 Dry-Run 和人类可读输出继续受回归测试覆盖。结构化调用从指定 UTF-8 无 BOM JSON 结果读取状态。可审批预览或成功执行退出 0，拒绝、取消、部分完成及失败返回非零并提供结构化结果。若进程中断或结果缺失，调用者从已持久化的步骤记录核验状态，并保留未核实状态。现有 CLI 的退出码语义继续兼容。未知的预览版本禁止执行，未知的清单版本仅允许查看。

### 4.2 Dry-Run、审批与重新校验

1. **预览输入**包含域和原始计划。引擎校验 schema、动作类型、参数及受保护目标，对路径解析后再判定。Dry-Run 可以写预览结果和诊断日志，业务目标的文件、注册表、服务等保持原状。
2. **预览结果**至少包含 `schema_version`、`preview_id`、`plan_sha256`、`approvable` 和 `actions[]`。每项有稳定的 `step_id`、动作类型、解析后的目标、可显示的前值及预期后值、权限阶段、风险与可逆性、前置条件及通过或阻止的原因。无法测量的值标记未知。整批任一动作被硬拦截时，禁止整批提交执行。
3. **审批绑定**由调用者保存引擎校验过的计划快照。摘要基于保存的实际字节计算。执行请求引用同一次预览与同一份快照。审批记录绑定预览 ID、快照摘要和永久删除是否单独确认。每次预览获批后最多启动一次写入运行。并发提交返回原运行标识或明确拒绝。收件箱中的字段只提供草案数据。
4. **执行前复核**由引擎重新读取同一快照，并复核目标、保护规则及影响获批结果的前置条件。快照改变、目标漂移或审批不完整时拒绝执行并返回原因。影响获批范围的变化必须重新预览和确认。管理员阶段在提权后复核本阶段目标及授权范围。

以下为普通用户同卷隔离的预览示例。摘要为示例值。实际摘要从保存的计划字节计算，目标存在等前置条件随预览持久化，执行时重新检查。

```json
{
  "schema_version": 1,
  "preview_id": "storage-preview-file-001",
  "plan_sha256": "c621c73d4fc41e2f9a8e31a79c474f79f9393288e07ee3b5e96d4c90b736c4c6",
  "approvable": true,
  "actions": [
    {
      "step_id": "1",
      "type": "remove_file",
      "target": "C:\\Temp\\win-dev-ops-fixture\\sample.txt",
      "before": { "state": "present", "size_bytes": 12 },
      "after": { "state": "quarantined" },
      "scope": "user",
      "risk": "reversible",
      "reversible": true,
      "requires_permanent_confirmation": false,
      "preconditions": [{ "code": "TARGET_EXISTS", "passed": true }],
      "status": "READY"
    }
  ]
}
```

### 4.3 分权、运行清单与回滚

- **分权顺序。** 普通用户阶段以发起用户的身份运行，保留原来的 HKCU 语义。管理员阶段由固定入口接收同一快照，单次 UAC 执行已批准的系统级动作。各阶段保留原计划内的顺序。无法按这个顺序安全执行的混合计划在预览时拒绝。普通用户阶段失败时结束该批次，保留已应用步骤和回滚记录。
- **运行持久化。** 每次运行使用独立 `run_id` 与日志路径。首次业务变更前建立运行清单，逐步写出状态。可逆步骤先保存 Undo 信息再变更，完成后记录结果。清单和步骤 JSON 使用原子写入。下次读取遇到停留在 `PREPARED` 的步骤，应核验现场或标记需要人工确认。重开窗口和重启应用均不得自行重放写操作。
- **运行结果。** `RUNNING`、`SUCCEEDED`、`REJECTED`、`CANCELLED`、`PARTIAL`、`FAILED`、`INTERRUPTED` 表达运行生命周期。UAC 取消且尚未应用动作时记为 `CANCELLED`。普通用户动作已应用时记为 `PARTIAL`，并注明管理员阶段取消。部分失败及中断须保留此前记录。阶段和步骤状态用结构化字段呈现，调用者按同一 `run_id` 汇总。
- **Undo 能力。** 每一步记录权限与当前可逆性，整次运行汇总为 `full`、`partial`、`none` 或 `unknown`。按实际成功应用的步骤逆序撤销，分权执行并记录撤销结果。恢复时重新校验现场。恢复目标已被占用时记录冲突，保留隔离数据和剩余回滚机会。永久删除以及已清除的隔离项必须准确反映在剩余回滚能力上。清单引用本次运行生成的受信任回滚记录，调用者只按运行 ID 请求 Undo。老日志可只读索引；启用其 Undo 前需有经验证的兼容实现。

下面是一个完成了用户阶段、随后取消 UAC 的契约样例。M0 以模拟管理员入口验证此语义，真实 UAC 从 M1b 开始验收。

```json
{
  "schema_version": 1,
  "run_id": "storage-20261206-001",
  "domain": "storage",
  "preview_id": "storage-preview-001",
  "plan_sha256": "c4ddefd2a5ff16aaea37b7491bf4874e3cfbb48ce3c96b2a147a3fb335bc4fd4",
  "created_at": "2026-12-06T14:15:10+08:00",
  "status": "PARTIAL",
  "reason_code": "UAC_CANCELLED",
  "phases": [
    { "scope": "user", "status": "SUCCEEDED" },
    { "scope": "admin", "status": "CANCELLED" }
  ],
  "steps": [
    { "step_id": "1", "scope": "user", "status": "APPLIED", "undo_ref": "undo-user.ps1" },
    { "step_id": "2", "scope": "admin", "status": "NOT_RUN" }
  ],
  "rollback": { "availability": "full" },
  "quarantine_items": [
    {
      "id": "q-001",
      "step_id": "1",
      "size_bytes": 412000000,
      "eligible_for_purge_at": "2026-12-13T14:15:10+08:00",
      "state": "held"
    }
  ],
  "summary": { "quarantined_bytes": 412000000, "purged_item_bytes": 0 }
}
```

清单中的相对引用以该次运行目录为根。`full` 表示已应用步骤当前均可撤销。版本演进允许添加可选字段。修改既有字段的语义、类型或必填性时升级 schema，并更新兼容门禁。

### 4.4 文件投递式 AI 审批收件箱（M1b）

目录为 `%LOCALAPPDATA%\win-dev-ops\inbox\{pending,completed,rejected}`。投递对象包含 `schema_version`、`request_id`、`submitted_by`、`submitted_at`、`domain`、标题、理由及计划草案。投递方先写临时文件，完整写入后原子改名为 `pending` 下的 JSON。按 `request_id` 去重，校验失败记录原因并移入 `rejected`。

`submitted_by` 作为未验证来源显示。收件箱只进入 §4.2 的手动审批流。引擎对受保护目标的校验适用于所有计划来源。托盘角标和 Toast 只展示待批数量。M1b 首次接入 Storage，其他域随其执行器验收开放。

### 4.5 隔离舱与分诊历史

Storage 沿用同卷隔离。M0 清单记录隔离项及其与步骤的关联，持久化实现还需保存原位置与隔离位置，以支持恢复和核验。M1b 从隔离日起第 7 天标记可清除。提前或到期清除均由用户显式确认，通过引擎执行，并更新隔离状态与回滚能力。UI 分别显示已隔离字节、已清除文件字节和可实际测得的盘面空间变化。跨卷移动继续沿用现有执行器的复制与保留原件语义。

Desktop 将总检 JSON 连同 `recorded_at` 和 `engine_version` 存入 `%LOCALAPPDATA%\win-dev-ops\triage-history\`。趋势图读取这份历史，保留最近 90 份。

---

## 5. 分阶段实施路线图（M-1 → M3）

### Milestone -1：固定并复现现有套件基线

2026-12-06 完成验收。候选提交 `cbc1f5ce82314ed158ae690755cad1b204fd5f09`，验证分支 `codex/desktop-m0-baseline`。[GitHub Actions 通过](https://github.com/yuwen773/win-dev-ops/actions/runs/47634530848)

**起点。** 本地提交 `78c3d9c` 已包含 `scripts/build-plugin-package.ps1`、`demo/promo/index.html` 和 `skills/windows-storage-ops/scripts/install-drift-sentinel.ps1`。现有同步脚本已经核对 Tag 与 commit。评审中，本机 PowerShell 7 的 `verify-plugin.ps1` 通过，总检覆盖 5/5，耗时 8.8 秒。图片 OCR 覆盖 0/2。源仓本地同步检查对四个专科报 `plan-journal.ps1` 字节差异，五份 Git blob 相同，工作树母版为 CRLF、副本为 LF。这些是修复前的基线观察，最终候选验收见下文。

**实施范围。**

1. 在目标分支上确认候选 SHA、三个已提交资产和 `sync-manifest.json` 的五组 Tag/commit。使用候选 SHA 的干净检出取证，保留专科仓的 pinned 来源与现有补丁。
2. 给 `scripts/plan-journal.ps1` 和四份已同步副本建立一致的 LF 工作树规则。验证标准 Windows 检出与启用 `core.autocrlf=true` 的检出。沿用已有 Tag/commit 校验。M-1 的脚本改动限于解决基线复现所必需的内容。
3. 以当前 CI 的远端同步、套件门禁和白名单打包作为复现路径。保留生成包的内容扫描。若 OCR 依赖缺失，记录为未验证。M-1 不安装计划任务、不引入 Desktop 工程，也不操作生产发布。

**验收门禁。**

| 项目 | 证据与通过条件 |
|---|---|
| 干净检出 | 记录准确候选 SHA、Windows/PowerShell 版本、换行设置及命令退出码。五个专科均来自候选提交固定的 Tag/commit。 |
| 同步复现 | 在两种检出设置运行 `./scripts/sync-skills.ps1 -SourceMode Remote -Check`，退出 0，五个专科均为 `MATCH`。共享日志母版与现有副本的工作树 SHA-256 一致。结束时检出干净。 |
| 套件与打包 | PowerShell 7 执行 `./scripts/verify-plugin.ps1`，退出 0。以新建的临时目标执行 `./scripts/build-plugin-package.ps1 -OutputDirectory <path>`，退出 0，记录包中文件清单与 OCR 覆盖。发布规格打包证据要求启用 OCR 并记录全覆盖。 |
| 托管复现 | 在候选 SHA 上记录现有 GitHub Actions 的运行链接与结论。本地和托管结果各自列出。M0 开始时引用通过门禁的候选 SHA。 |

#### M-1 验收记录

- 在 Windows 11 构建 `26200`、PowerShell `7.6.9` 普通用户会话中，分别以 `core.autocrlf=true` 与 `false` 干净检出。远端同步均退出 `0`，五个专科均为 `MATCH`，日志母版和四份副本的工作树 SHA-256 一致，验收后检出仍干净。[本机日志 true](D:/Cache/win-dev-ops-desktop-m1a-80c0462/accept-m1-true.log) · [本机日志 false](D:/Cache/win-dev-ops-desktop-m1a-80c0462/accept-m1-false.log)
- 修复了 Windows 8.3 临时目录别名造成的同步误报及 Git worktree 恢复夹具识别失败。在真实短路径下完成修复前后的对照。[同步负对照](D:/Cache/win-dev-ops-desktop-m1a-80c0462/pre-fix-short-path.log) · [恢复测试复验](D:/Cache/win-dev-ops-desktop-m1a-80c0462/recovery-after-8dot3.log)
- `verify-plugin.ps1` 与发布规格 `build-plugin-package.ps1` 均退出 `0`。白名单包扫描 74 个文件，OCR 覆盖 `2/2`。[本机包文件清单](D:/Cache/win-dev-ops-desktop-m1a-80c0462/accept-m1-true-package-list.txt)

### Milestone 0：交付 Storage 执行契约

2026-12-06 完成验收。候选提交 `18f0860c6222f7c948fabbd4cefbd5427abc6533`，验证分支 `codex/desktop-m0`，包含已验收的 M-1 候选。实施停在 M1a 开工前。[GitHub Actions 通过](https://github.com/yuwen773/win-dev-ops/actions/runs/47634534531)

**实施范围。**

1. **只读入口。** 固定现有总检 v2 与 Storage 的最小审计 v1。为 `fast-audit.ps1` 的可选 `-OutJson` 补齐契约。季度审计的更多字段随对应视图接入，Network 与 App 的结构化输出在 M3 接入。保留现有 Env、Perf JSON 入口。
2. **普通用户闭环。** 在共享日志模块上扩展运行记录，在套件集成的 Storage 脚本完成结构化预览、审批绑定、执行、逐步记录和 Undo。首个验收计划用临时目录的同卷隔离动作，保留既有 CLI 调用行为。未通过结构化预检的动作保持为不可审批。实际永久删除只使用独立的临时测试素材验证。
3. **分权契约。** 在 schema、样例和测试中写实阶段顺序、取消、部分完成、回滚权限及重复提交语义。M0 用受控替身验证 UAC 取消等状态。M1b 验证真实 Storage 管理员入口，M2 接入 Perf/Env，M3 接入 Network/App。M0 交付 PowerShell 7 脚本契约与测试，Desktop、Rust 类型解析和 UI 从 M1a 起接入。
4. **同步交付。** 套件生成副本从固定源版本与受控同步步骤产生。专科改动优先落源仓。逐份迁移补丁时，记录原补丁覆盖的行为和回归用例。在目标源仓发含等价行为的新 Tag，更新 manifest，并在干净检出验证同步与回归后移除对应补丁。迁移期间保留仍被使用的补丁。应用迁移技能随 M3 接入共享清单时再纳入该副本检查。

**验收门禁。** 每项关联实际脚本命令、fixture、机器可读结果和进程退出码。成功闭环使用真实脚本，故障与部分执行也要验明目标最终状态。

| 项目 | 通过条件 |
|---|---|
| 实际输出与 CLI 兼容 | 在 Windows 上以普通用户权限运行 PowerShell 7，生成总检 v2、Storage 审计 v1、预览 v1 和运行清单 v1。逐份检查 UTF-8 无 BOM、schema 必填字段与类型，并与预期结构对照。固定样例覆盖成功、拒绝、部分完成和未知版本。原有命令和生成的 Undo 继续通过回归。 |
| 普通用户真实闭环 | 临时目录中的目标先完成预览，校验文件内容与目录结构原样。获批后执行同卷隔离，原目标消失、隔离项存在、日志与清单指向同一运行。按运行记录执行 Undo，验证文件内容与路径恢复、隔离项状态更新。 |
| 授权与漂移 | 分别验证缺少审批、永久删除缺少独立确认、快照替换、目标状态变化、受保护目标及重复提交。对拒绝用例断言业务目标没有变化，并核对结构化原因。重复提交只关联原运行或明确拒绝。 |
| 故障与回滚 | 注入首步成功后次步失败，验证部分完成记录和已应用步骤可回滚。验证中断后保留 `PREPARED` 与回滚资料，重读时进行核验或等待人工处理。验证还原路径已被占用时保留隔离副本。 |
| 分权状态映射 | 使用受控替身覆盖普通用户阶段失败、管理员阶段取消、混合计划的部分完成与回滚顺序。核对步骤、权限和未执行动作。记录该门禁的模拟范围，M1b 再验真实单次 UAC。 |
| 集成无回归 | 在候选 SHA 上重跑 M-1 的同步、套件与打包门禁。集成记录列出本次补丁迁移与继续使用的补丁。 |

#### M0 验收记录

- 在与 M-1 相同的本机环境用普通权限运行契约门禁，退出 `0`。总检覆盖 `5/5`，生成总检 v2、Storage 审计 v1、预览 v1 和运行清单 v1，校验 UTF-8 无 BOM 及 schema。原有 CLI 与 Undo 回归通过。[执行契约](storage-engine-contract-v1.md) · [schema 与受控样例](../../tests/contracts) · [本机契约门禁日志](D:/Cache/win-dev-ops-desktop-m1a-80c0462/accept-m0-true.log)
- 首个结构化写动作是 `remove_file`，验收使用当前用户配置文件目录下的临时素材。验证了只读预览、获批后同卷隔离、按运行记录 Undo，以及文件内容和路径恢复。[预览结果](D:/Cache/win-dev-ops-desktop-m1a-80c0462/accept-m0-results/preview.preview.json) · [执行结果](D:/Cache/win-dev-ops-desktop-m1a-80c0462/accept-m0-results/apply.run.json) · [Undo 结果](D:/Cache/win-dev-ops-desktop-m1a-80c0462/accept-m0-results/restore.run.json)
- 验证了缺少审批或永久删除独立确认、快照替换、目标漂移、受保护路径、未知 schema、并发和重复提交。第二步失败、进程中断和还原目标冲突均验证了记录及最终目标状态。永久删除使用独立临时素材，管理员取消和逆序回滚使用受控替身，真实单次 UAC 归入 M1b。[部分完成记录](D:/Cache/win-dev-ops-desktop-m1a-80c0462/accept-m0-results/partial-apply.run.json) · [中断记录](D:/Cache/win-dev-ops-desktop-m1a-80c0462/accept-m0-results/interrupted-read.run.json) · [还原冲突记录](D:/Cache/win-dev-ops-desktop-m1a-80c0462/accept-m0-results/restore-conflict.run.json)
- 两种换行设置的干净检出均通过远端同步。套件门禁和发布规格打包均退出 `0`，白名单包扫描 77 个文件，OCR 覆盖 `2/2`。Storage 由固定源版本 `v1.1.2` 生成套件补丁，保留原有四份专科补丁，专科源仓未发新 Tag。[本机包文件清单](D:/Cache/win-dev-ops-desktop-m1a-80c0462/accept-m0-true-package-list.txt) · [本机验收总表](D:/Cache/win-dev-ops-desktop-m1a-80c0462/acceptance.md)
- 托管验证通过 Codex、Claude Code 和 skills.sh 安装检查。Runner 缺少 Antigravity，且工作流没有模型路由凭据，对应可选检查跳过。[托管日志](https://github.com/yuwen773/win-dev-ops/actions/runs/47634534531)

**交给 M1a。** 一个通过验收的套件候选 SHA、一份稳定的脚本调用说明、schema 及受控样例、真实 Storage 预览与回滚证据、后续各权限阶段的接入范围。

### Milestone 1a（V0.1 闭环版）：玻璃壳 + 总检 + 执行抽屉 + Storage 基础
- **新建目录**：`desktop/`（`package.json`、`src/`、`src-tauri/`），忽略 `node_modules`、`dist`、`target`。缓存沿用本机工具链配置，仓库使用可移植路径。
- **核心交付**：
  1. `ui/primitives` 隔离层+ Glisse/Tailwind 双主题（深/浅）+ `zh-CN`/`en-US` 双语壳 + `copy/` 人类文案模型首批条目（storage 域）；
  2. `runtime_guard` 自检 PowerShell 7，`ops_runner` 接入 M0 的审计、预览、执行与 Undo 四个入口。
  3. 1Hz 顶栏原始数值胶囊+ **五维总控台 (`TriageDeck`)** + 分诊历史落盘与趋势；
  4. **通用执行抽屉 (`ExecutionDrawer`)**：Dry-Run Diff、风险徽章、永久删除二次确认、流式步骤进度、一键 Undo；
  5. **Storage 基础工作台**。使用引擎 JSON 展示审计，交付目录体积下钻、C 盘回流与原生配置兜底、Git Worktree 状态表。写操作仅开放已接入契约并验收的计划动作。PageFile/VHDX 在 M1b 接入。
  6. **Desktop CI**：PR 上自动构建（前端 typecheck + Rust check/test），自本阶段起常开。
- **验收门禁**。干净 Win11 环境先确认缺少 PowerShell 7 时可看到安装引导，再安装并重新探测。用真实脚本在临时目录跑通「总检 → 预览 → 同卷隔离 → Undo」，记录目标状态、运行清单和回滚结果。Desktop CI 校验对 M0 schema 的类型化解析，UI fixture 覆盖错误状态。降透明度、键盘导航及可读对比度通过手工验收。

### Milestone 1b（V0.1 完整版）：时光机 + 隔离舱 + AI 收件箱 + 托盘
- **核心交付**：
  1. **全局时光机**。Storage 新记录可按运行清单请求 Undo，Env/Perf 旧日志可只读查看。两域的结构化执行与回滚随 M2 接入。
  2. **7 天隔离舱**。沿用同卷隔离，提前或到期清除需要显式授权，清除成功后更新统计与回滚能力。原位置发生冲突时保留隔离副本。
  3. **AI 审批收件箱 (`AgentInbox`)**：schema 校验、来源未验证展示、托盘角标与 Toast；
  4. **托盘守护**。关窗销毁 WebView2，保留审批角标、计划任务防重和窗口状态恢复。
  5. **Storage 高级面板**。接入单次 UAC 的 PageFile 限幅与 VHDX 压缩。PageFile 记录重启生效状态和回滚信息。按各自的可逆性展示结果。
- **验收门禁**。收件箱计划在临时目录完成「预览 → 审批 → 执行 → Undo」，保护目标被拒绝，受控 Windows 环境验证真实单次 UAC、取消和分权结果。托盘测量使用同版本的发布构建，关窗 30 秒后记录应用和归属它的 WebView2 进程私有工作集之和，确认 WebView2 已退出。三轮均须低于 `10 MB`，优化目标为低于 `8 MB`。

### Milestone 2（V0.2）：Perf & Power Lab + Env & PATH Doctor
- **核心交付**：
  1. **Perf & Power Lab**：非分页池驱动 Tag 排行榜、幽灵内存拆解、AC 电源 Overlay 一键切换、S0ix 唤醒设备开关面板、对接 `plan-from-audit.ps1` 自动生成调优草案；
  2. **Env & PATH Doctor**：`Machine` 覆盖 `User` 的 PATH 阴影可视化冲突图、`WindowsApps` Store 空壳重定向解码器、`PYTHONUTF8` / 长路径 / 开发者模式开关、脱敏基线导出与漂移对比视图。
- **验收门禁**。所有开关变更走 `invoke-perf-plan.ps1` / `invoke-env-plan.ps1`。两域接入结构化预览与运行清单，验收分权 Undo 和 `REG_EXPAND_SZ` 保真后启用托盘电源快捷切换及对应时光机入口。

### Milestone 3（V1.0）：Network 矩阵 + App 拖拽装箱 + 签名发布流水线
- **前置待办**：代码签名证书采购——评估标准 OV/EV 证书与 Azure Trusted Signing 两条路线，证书就绪是本阶段发布门禁的前置条件；Tauri updater 签名密钥对生成并离线保管私钥。
- **核心交付**：
  1. **Network & Proxy Matrix**：TUN / WinINET / WinHTTP / Env 四平面冲突矩阵、Wi-Fi 信道/漫游协议面板、多场景 Profile（校园网/实验室/家庭/离线基线）一键切换（同时挂入托盘快捷菜单）；
  2. **App Boxer & Relocator**：支持从 Explorer 直接拖拽散装目录进窗口 → 渲染四信号归属图（自有文件 vs 邻居保护文件、`rstrtmgr.dll` 锁句柄进程、注册表/Sparse Appx 引用）→ Tier 1/2/3 安全装箱与指针重映射；
  3. Network 与 App 接入各自结构化审计、预览、运行清单与回滚，源仓同步规则见 §5 的 M0 条目。
  4. **发布与防膨胀更新**：Tauri `bundle.resources` 内嵌 `skills/`，GitHub Actions 新增 `desktop-release.yml` 产出 **NSIS `.exe` 安装包 + Portable `.zip`**，产物 Authenticode 签名、updater 签名校验、安装包自清理；验证 V2 `AgentSlot` 扩展接口完备；
  5. **多机验证矩阵**：Win10、Win11 英文系统、非中文区域设置各一台跑通总检与五专科闭环（对应套件 Issue #9）。
- **验收门禁**。干净沙盒中完成散装软件装箱与 Undo。NSIS 安装包小于 `10 MB`，目标为 `6–8 MB`，记录实际分发文件大小，另列在线下载的 WebView2 运行时大小。验证签名、套件门禁和多机矩阵。

---

## 6. 测试与质量策略

| 层 | 内容 | 运行时机 |
|---|---|---|
| 契约金标 | 以 PowerShell 7 实际输出校验 `tests/contracts/` 中的 schema 和固定样例，记录功能分支。M1a 增加 Rust 解析与目录口径对齐，M1b 增加收件箱校验。 | M0 起 |
| Rust 单元 | `tree_scanner` reparse 跳过与取消、`runtime_guard` PowerShell 7 探测。日志索引及老日志适配随时光机验收。 | M1a 起 |
| 引擎门禁 | 候选 SHA 的同步、现有套件与打包门禁、逐阶段真实脚本闭环、拒绝与回滚用例。 | M-1 起 |
| UI 验收 | fixture 覆盖展示和错误状态，临时目录使用真实脚本验收「总检 → Dry-Run → 执行 → Undo」。M1b 增加真实 UAC 验收。 | M1a 起 |
| 实机矩阵 | Win10 / Win11 英文 / 非中文区域三机闭环 | M3 发布门禁 |

---

## 7. 风险与待定事项

1. **签名证书成本与周期**：OV 证书需企业/个人身份验证且 SmartScreen 信誉需积累下载量；Azure Trusted Signing 面向企业主体。个人开发者路线与预算需在 M2 期间定下，避免卡 M3。
2. **Glisse 退出成本**：隔离层把替换成本压在一层内，但液态玻璃的视觉签名与 Fluent 风格差异较大；M1a 完成时用真实截图复盘一次去留（按 De 的参考图定调习惯，先看效果再定）。
3. **WebView2 离线环境**：在线 bootstrapper 在无网 Win10 上无法完成安装；便携版 `.zip` 同样依赖系统 WebView2。下载页须明示要求，离线完整包（+约 130 MB）作为可选产物评估，不进默认门禁。
4. **旧运行时覆盖**。5.1 如需进入支持矩阵，另立兼容计划，覆盖脚本语法、子进程、UAC 启动器、回滚、区域编码及既有 CLI 调用。
5. **隔离与跨卷移动**。默认隔离与原路径同卷。跨卷移动涉及复制和保留原件，计划预览应展示耗时、保留数据和回滚预期。
6. **V2 Command Bus 边界**：扩展槽接口在 M3 只验「可挂载」，命令白名单与权限模型留待 V2 立项时单独评审，不得在 V1 预埋绕过 `ops_runner` 的通道。
