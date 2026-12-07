<sub>🌐 <b>中文</b> · <a href="README.en.md">English</a></sub>

<div align="center">

<img src="assets/logo.svg" alt="win-dev-ops logo" width="84" height="84" />

# Win Dev Ops Suite | Windows 开发者工作站五维运维工作台

> *「一个套件覆盖桌面工作台与 Agent Plugin：把磁盘空间、Wi-Fi/TUN 网络、散装软件装箱、幽灵内存/睡眠功耗、PATH/编码环境漂移五大维度，连同零管理员五维分诊、Dry-Run、单次 UAC、执行记录和回滚串成同一套安全闭环。」*

[![Plugin Suite](https://img.shields.io/badge/Plugin%20Suite-win--dev--ops-0ea5e9)](plugin.json)
[![skills.sh](https://skills.sh/b/yuwen773/win-dev-ops)](https://skills.sh/yuwen773/win-dev-ops)
[![Plugin CI](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml)
[![Desktop CI](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-ci.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-ci.yml)
[![Desktop Release](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-release.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/desktop-release.yml)
[![Runtimes](https://img.shields.io/badge/Runtime-Antigravity%20%7C%20Codex%20%7C%20Claude%20Code%20%7C%20Cursor-10b981)](plugin.json)
[![Zero API](https://img.shields.io/badge/API%20Key-Zero%20Required-brightgreen)](plugin.json)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

[桌面工作台](#win-dev-ops-desktop-无签名预览候选) · [内置 6 大能力](#内置-6-大能力1-分诊台--5-专科) · [四大 Runtime 一键安装](#四大-runtime-一键安装) · [架构设计](#单源零漂移架构) · [验证与发布](#验证与发布)

</div>

---

<img src="assets/demo.gif" alt="win-dev-ops 只读五维体检与 Java 恢复演示" width="100%" />
<sub>
<b>演示动画</b> · 五维分诊台使用合成数据。Java 恢复过程来自工具链案例。<br/>
🎬 <a href="https://github.com/yuwen773/win-dev-ops/releases/download/v1.0.0/win-dev-ops-promo.mp4">完整五幕 MP4（28 秒，720p / 30 fps）</a> · 由 <a href="demo/promo/index.html">HTML 舞台</a>和<a href="demo/promo/record_promo.py">导出脚本</a>生成。
</sub>

---

## 为什么做成统一 Plugin Package？

单独安装 5 个 Windows 运维 Skill 时，有三个天然摩擦：要装 5 次、缺一个“先全面体检再分派”的入口、而且跨领域的通用安全红线（如 `REG_EXPAND_SZ`、`powrprof.dll`、4 平面代理检查、禁盲开 Beta UTF-8）只能散落在个人全局配置里。

**`win-dev-ops`** 用一个轻量旗舰插件包一次性解决全部问题：
- **1 个免管理员五维分诊台**（`win-dev-triage`）：报告实测、缺测与跳过状态，可写临时报告。需要处理整体健康状况时先分诊，有明确症状时直达对应专科。
- **5 个经 Windows 11 Build 26200 实机验证的专科 Skill**：Dry-Run 预览与双开关授权，可恢复的移动和配置支持 LIFO `undo.ps1`，永久删除不可逆且须单独确认。
- **1 份克制的共享规则（`rules/AGENTS.md`）**：自带 5 维路由表与 6 条跨领域硬红线，绝不膨胀上下文 Token。
- **1 套四端原生清单**：同时携带 `plugin.json`（Antigravity）、`.codex-plugin/plugin.json`（OpenAI Codex）、`.claude-plugin/plugin.json` + `marketplace.json`（Claude Code）与标准 `skills/`（`skills.sh`）。

---

## 内置 6 大能力（1 分诊台 + 5 专科）

| 组件 | 定位 | 独立真源仓库（Tag 锁定） | 核心杀手锏 |
|---|---|---|---|
| **`win-dev-triage`** | **全科分诊台（只读）** | 本仓库原生 (`v1.0.0`) | ~10s 零管理员 5 维健康评分卡，绝不改系统，自动按优先级分派专科 |
| **`windows-storage-ops`** | **磁盘与空间** | [windows-storage-ops](https://github.com/yuwen773/windows-storage-ops) `@v1.1.2` | 深度磁盘审计、`rstrtmgr.dll` 占用锁排查、安全清缓存、WSL/Docker/目录无损迁移 |
| **`windows-network-ops`** | **网络与代理** | [windows-network-ops](https://github.com/yuwen773/windows-network-ops) `@v1.0.0` | 4 平面代理（TUN/WinINET/WinHTTP/Env）、Wi-Fi/Mesh 信道、离线 TUN-OFF 基线与多场景切换 |
| **`windows-app-migrate`** | **散装软件装箱** | [windows-app-migrate](https://github.com/yuwen773/windows-app-migrate) `@v1.0.0` | 4 信号归属审计、根目录散装 `.exe`/`.dll` 安全装箱、Win11 Sparse Appx 与指针全量重映射 |
| **`windows-perf-ops`** | **性能与功耗** | [windows-perf-ops](https://github.com/yuwen773/windows-perf-ops) `@v1.0.0` | 零管理员零 WDK `NtQuerySystemInformation(22)` 非分页池归因、`powrprof.dll` 电源覆层、S0ix 睡眠护航 |
| **`windows-env-ops`** | **环境与工具链** | [windows-env-ops](https://github.com/yuwen773/windows-env-ops) `@v1.0.0` | 零管理员 `APPEXECLINK` 解码区分商店空壳与真实 MSIX、PATH 阴影、GBK/长路径开关、Fail-Closed 脱敏基线 |

---

## Win Dev Ops Desktop 无签名预览候选

桌面工作台把分诊、专科诊断和受控执行统一到一个 Tauri v2 应用。诊断规则、阈值、Dry-Run、执行与回滚由 PowerShell 7 引擎提供，Rust 负责调用编排和原生遥测，React UI 只解析结构化结果。

- **统一五维驾驶舱**：`TriageDeck`、`StorageStudio`、`PerfPowerLab`、`EnvDoctor`、`NetworkMatrix` 与 `AppBoxer` 共用同一套运行历史、审批收件箱和托盘。
- **统一执行抽屉**：集中展示计划差异、风险与可逆性、永久删除二次确认、实时步骤、分权状态和一键 Undo。
- **可核验运行闭环**：预览绑定计划摘要，执行前重新校验目标，普通用户阶段与按需单次 UAC 分开记录，失败或中断保留剩余回滚能力。
- **桌面体验**：`zh-CN` / `en-US`、深色 / 浅色主题、目录体积下钻、时光机与 7 天隔离舱。
- **运行时引导**：首版使用 PowerShell 7；缺失时显示安装命令，并在安装后允许原窗口重新探测。
- **双分发产物**：Windows x64 同时产出 NSIS 单用户安装包与 Portable ZIP，附带 `SHA256SUMS.txt`。

### 本地运行与打包

```powershell
cd desktop
npm ci
npm run tauri dev

# 使用已缓存依赖生成 NSIS、Portable ZIP 和 SHA-256 清单
pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\scripts\package-release.ps1 -Offline
```

当前 GitHub Actions 产物是**未签名预览候选**。干净 Windows 普通用户的 NSIS 安装、启动、卸载，Portable 解压启动，以及安装 PowerShell 7 后的真实重新探测仍待实机验证。Portable 需要系统已安装 WebView2；NSIS 在缺少 WebView2 时会使用在线引导安装。正式签名 V1.0 还需要 Authenticode 证书、时间戳、Tauri updater 密钥、受信公钥、更新频道和篡改拒绝验收。

---

## 四大 Runtime 一键安装

### 1. 通用 CLI（`skills.sh` — 支持 Codex / Claude Code / Antigravity / Cursor）

```bash
# 一行全装 6 个 Skill（通用）
npx skills add yuwen773/win-dev-ops

# 定向装入 OpenAI Codex
npx skills add yuwen773/win-dev-ops -g -a codex -y

# 定向装入 Claude Code
npx skills add yuwen773/win-dev-ops -g -a claude-code -y
```

### 2. Antigravity 原生 Plugin（一键启停 6 Skill + 共享 `rules/AGENTS.md`）

```powershell
git clone https://github.com/yuwen773/win-dev-ops "$env:USERPROFILE\.gemini\config\plugins\win-dev-ops"
```
装完后在 Antigravity **Customizations → Plugins** 中即可看到带 Logo 与开场提示词的 **Win Dev Ops Suite**，支持一键启用/停用。

### 3. OpenAI Codex 原生 Plugin（`.codex-plugin/plugin.json`）

从下载后的仓库根目录注册本地 marketplace 并安装原生插件。只需安装技能文件时，可使用上面的 skills.sh 命令。

```powershell
codex plugin marketplace add .
codex plugin add win-dev-ops@win-dev-ops
```

### 4. Claude Code Plugin Marketplace

```text
/plugin marketplace add yuwen773/win-dev-ops
/plugin install win-dev-ops@win-dev-ops
```

### 装完后的第一句话

```text
先帮我做一次 Windows 开发机五维只读体检。请保留实测、缺测和跳过的状态，再让我选一个专科。可以生成临时报告，请勿修改系统配置或目标文件。
```

---

## 单源零漂移架构

为避免“聚合插件仓”和“5 个独立仓库”出现双源维护分裂：
- **5 个独立仓库永远是唯一源码真源**（各自保持独立 CI、独立 Release 与独立 `skills.sh` 徽章）；
- 本仓库通过 [sync-manifest.json](sync-manifest.json) 精确锁定 5 个仓库的 Release Tag 与 Commit SHA；
- [scripts/sync-skills.ps1](scripts/sync-skills.ps1) 同时核对 tag 和完整 commit，从 Git 对象生成专科载荷。全部文件暂存并通过 SHA256 校验后才替换技能目录。

```text
win-dev-ops/
├── plugin.json                         # Antigravity Plugin 清单
├── .codex-plugin/plugin.json           # OpenAI Codex Plugin 清单
├── .claude-plugin/
│   ├── plugin.json                     # Claude Code Plugin 清单
│   └── marketplace.json                # Claude Code Marketplace 清单
├── desktop/                            # Tauri v2 桌面工作台
│   ├── src/                            # React 五维驾驶舱、执行抽屉与桌面壳
│   └── src-tauri/                      # Rust 遥测、调用编排与 PowerShell 7 引擎
├── rules/AGENTS.md                     # 精简共享路由表 + 6 条通用硬红线
├── assets/{logo.svg, demo.gif}         # 插件徽标与 10 秒演示动图
├── skills/
│   ├── win-dev-triage/                 # 只读五维分诊台（本仓原生）
│   ├── windows-storage-ops/            # Tag 锁定同步 (@v1.1.2)
│   ├── windows-network-ops/            # Tag 锁定同步 (@v1.0.0)
│   ├── windows-app-migrate/            # Tag 锁定同步 (@v1.0.0)
│   ├── windows-perf-ops/               # Tag 锁定同步 (@v1.0.0)
│   └── windows-env-ops/                # Tag 锁定同步 (@v1.0.0)
├── scripts/
│   ├── desktop-run.ps1                 # 桌面运行清单与执行状态协调
│   ├── sync-skills.ps1                 # Tag 锁定同步器 & SHA256 漂移门禁
│   └── verify-plugin.ps1               # 四端清单 + 6 Skill Frontmatter + AST + 实机分诊验证门
└── sync-manifest.json                  # 5 专科版本锁文件
```

---

## 验证与发布

```powershell
# 桌面前端 typecheck、Glisse 隔离、单元测试、生产构建与体积门禁
npm --prefix .\desktop run verify

# 运行全套多端插件验证门（含 4 份清单、6 份 SKILL.md、rules 行数预算、AST 与实机五维分诊）
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-plugin.ps1

# 校验 5 个专科与锁定来源及本仓库兼容性补丁一致
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\sync-skills.ps1 -SourceMode Remote -Check
```

`Desktop CI` 分开运行前端 typecheck / 测试 / 构建与 Rust check / tests。`Plugin CI` 覆盖 Codex、Claude Code、skills.sh、五个专科的 `verify-skill`、AST、路由 fixture、隐私扫描和远程 Tag / Commit 漂移检查。`Desktop Release` 在 Windows runner 上验证套件并生成 NSIS、Portable ZIP 与 SHA-256 清单。

正式发布前仍需完成签名、时间戳、升级、篡改拒绝、更新包清理，以及 Win10、英文 Win11、非中文区域、无 TUN / 代理和低内存矩阵。干净机验收还需覆盖真实单次 UAC、取消与 Undo。

---

## License

[MIT](LICENSE)
