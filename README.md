<sub>🌐 <b>中文</b> · <a href="README.en.md">English</a></sub>

<div align="center">

<img src="assets/logo.svg" alt="win-dev-ops logo" width="84" height="84" />

# Win Dev Ops Suite | Windows 开发者工作站五维运维插件全家桶

> *「一次安装，打通磁盘空间、Wi-Fi/TUN 网络、散装软件装箱、幽灵内存/睡眠功耗、PATH/编码环境漂移五大维度——外加 10 秒零管理员五维分诊台与共享安全铁律，原生兼容 Antigravity、OpenAI Codex、Claude Code 与 skills.sh。」*

[![Plugin Suite](https://img.shields.io/badge/Plugin%20Suite-win--dev--ops-0ea5e9)](plugin.json)
[![skills.sh](https://skills.sh/b/yuwen773/win-dev-ops)](https://skills.sh/yuwen773/win-dev-ops)
[![Plugin CI](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml/badge.svg)](https://github.com/yuwen773/win-dev-ops/actions/workflows/ci.yml)
[![Runtimes](https://img.shields.io/badge/Runtime-Antigravity%20%7C%20Codex%20%7C%20Claude%20Code%20%7C%20Cursor-10b981)](plugin.json)
[![Zero API](https://img.shields.io/badge/API%20Key-Zero%20Required-brightgreen)](plugin.json)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

[内置 6 大能力](#内置-6-大能力1-分诊台--5-专科) · [四大 Runtime 一键安装](#四大-runtime-一键安装) · [架构设计](#单源零漂移架构) · [验证与同步](#验证与同步)

</div>

---

<img src="assets/demo.gif" alt="win-dev-ops live verified demo" width="100%" />
<sub>实机录制回放（9.8s 零管理员五维只读分诊仪表盘 → 5 大独立源仓 Tag 锁版 SHA256 零漂移校验 → Antigravity / OpenAI Codex / Claude Code / skills.sh 四通道打包），可由 <a href="demo/capture-triage-demo.ps1">demo/capture-triage-demo.ps1</a> 与 <a href="demo/render_demo_gif.py">demo/render_demo_gif.py</a> 一键复现。</sub>

---

## 为什么做成统一 Plugin Package？

单独安装 5 个 Windows 运维 Skill 时，有三个天然摩擦：要装 5 次、缺一个“先全面体检再分派”的入口、而且跨领域的通用安全红线（如 `REG_EXPAND_SZ`、`powrprof.dll`、4 平面代理检查、禁盲开 Beta UTF-8）只能散落在个人全局配置里。

**`win-dev-ops`** 用一个轻量旗舰插件包一次性解决全部问题：
- **1 个 10 秒零管理员五维分诊台**（`win-dev-triage`）：100% 只读快筛，亮出红/黄/绿评分卡并经 `AskUserQuestion` 派单给对应专科；具体痛点依然直达专科、零绕路。
- **5 个经 Windows 11 Build 26200 实机淬炼的可逆专科 Skill**：全程 Dry-Run 预览 + 双开关授权 + 单次 UAC `.cmd` + LIFO `undo.ps1` 一键回滚。
- **1 份克制的共享规则（`rules/AGENTS.md`，仅 24 行）**：自带 5 维路由表与 6 条跨领域硬红线，绝不膨胀上下文 Token。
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

仓库内置符合 OpenAI Codex 生产规范的 `.codex-plugin/plugin.json`（含 `skills: "./skills/"` 与完整 `interface` 元数据），支持通过 `npx skills add yuwen773/win-dev-ops -g -a codex -y` 或 Codex 插件目录直接加载；同时 `rules/AGENTS.md` 可直接并入 `~/.codex/AGENTS.md`。

### 4. Claude Code Plugin Marketplace

```text
/plugin marketplace add yuwen773/win-dev-ops
/plugin install win-dev-ops@win-dev-ops
```

### 装完后的第一句话

```text
先帮我跑一次 15 秒只读的 Windows 开发机五维全面体检（绝对不要修改任何文件、注册表或配置），给出存储、网络、软件卫生、性能功耗、开发环境五个维度的红黄绿评分卡，再让我挑最该先处理的专科。
```

---

## 单源零漂移架构

为避免“聚合插件仓”和“5 个独立仓库”出现双源维护分裂：
- **5 个独立仓库永远是唯一源码真源**（各自保持独立 CI、独立 Release 与独立 `skills.sh` 徽章）；
- 本仓库通过 [sync-manifest.json](sync-manifest.json) 精确锁定 5 个仓库的 Release Tag 与 Commit SHA；
- 每次发版通过 [scripts/sync-skills.ps1](scripts/sync-skills.ps1) 自动同步并校验全部 52 个载荷文件的 SHA256（`-Check` 模式零漂移才允许发版）。

```text
win-dev-ops/
├── plugin.json                         # Antigravity Plugin 清单
├── .codex-plugin/plugin.json           # OpenAI Codex Plugin 清单
├── .claude-plugin/
│   ├── plugin.json                     # Claude Code Plugin 清单
│   └── marketplace.json                # Claude Code Marketplace 清单
├── rules/AGENTS.md                     # 24 行克制版共享路由表 + 6 条通用硬红线
├── assets/{logo.svg, demo.gif}         # 插件徽标与可复现 3 场景演示动图
├── skills/
│   ├── win-dev-triage/                 # 15 秒只读五维分诊台（本仓原生）
│   ├── windows-storage-ops/            # Tag 锁定同步 (@v1.1.2)
│   ├── windows-network-ops/            # Tag 锁定同步 (@v1.0.0)
│   ├── windows-app-migrate/            # Tag 锁定同步 (@v1.0.0)
│   ├── windows-perf-ops/               # Tag 锁定同步 (@v1.0.0)
│   └── windows-env-ops/                # Tag 锁定同步 (@v1.0.0)
├── scripts/
│   ├── sync-skills.ps1                 # Tag 锁定同步器 & SHA256 漂移门禁
│   └── verify-plugin.ps1               # 四端清单 + 6 Skill Frontmatter + AST + 实机分诊验证门
└── sync-manifest.json                  # 5 专科版本锁文件
```

---

## 验证与同步

```powershell
# 运行全套多端插件验证门（含 4 份清单、6 份 SKILL.md、rules 行数预算、AST 与实机五维分诊）
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-plugin.ps1

# 校验 5 个同步专科与各自独立源仓零漂移
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\sync-skills.ps1 -SourceMode Remote -Check
```

---

## License

[MIT](LICENSE)
