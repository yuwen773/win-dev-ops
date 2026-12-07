# Win Dev Ops Desktop

Tauri v2 + React 19 + TypeScript + Tailwind v4 + Glisse。诊断规则、阈值、执行与回滚都留在 PowerShell 7 引擎里，Rust 只做调用编排，UI 只展示引擎 JSON。

## 前置

- Node 22 与 npm
- PowerShell 7（引擎脚本入口）
- Rust stable；Windows 上正式构建需要 MSVC Build Tools

## 常用命令（在 `desktop/` 下）

- `npm run dev` — Vite 开发服务器，访问 http://localhost:1420
- `npm run tauri dev` — 启动桌面外壳（需要 Rust 与 MSVC）
- `npm run verify` — typecheck、Glisse 隔离检查、单元测试、生产构建和前端体积门禁
- `pwsh.exe -NoLogo -NoProfile -File ./scripts/package-release.ps1 -Offline` — 使用已缓存依赖打包 NSIS、Portable ZIP 和 SHA-256 清单

## 无签名预发布验收

- 本机已验证双包完整性、SHA-256、随包技能内容、启动冒烟，以及模拟缺少 PowerShell 7 时的引导。
- 干净 Windows 普通用户验收：**未验证**。包括 NSIS 安装、启动、卸载，Portable 解压启动，以及实际安装 PowerShell 7 后在原窗口重新探测。
- Portable 需要已安装 WebView2。NSIS 在系统缺少 WebView2 时使用在线引导安装。

## 为什么不能直接双击 `index.html`

`index.html` 里的 `<script type="module" src="/src/main.tsx">` 是给 Vite 用的源码入口。以 `file://` 打开时，浏览器把 ES 模块视为跨源请求（`origin 'null'`），会被 CORS 拦截并报 `net::ERR_FAILED`。请用 `npm run dev`，或 `npm run build` 后 `npm run preview` 通过 http 访问。

只在浏览器里预览时没有 Tauri IPC，引擎动作会失败；壳、主题、玻璃与抽屉的展示逻辑仍可查看。

## 目录

- `src/ui/primitives` — 唯一允许引用 `glisse` 的隔离层
- `src/shell` — 应用壳与偏好（主题、语言、降低透明度）
- `src/execution-drawer` — Plan 预览、执行与回滚抽屉
- `src/studios` — 五维总检与 Storage 工作台
- `src/contracts` — 引擎 JSON 的类型与解析
- `src-tauri/crates/engine-core` — PowerShell 7 编排与契约校验，含真实闭环测试

## 环境变量

- `WIN_DEV_OPS_SKILLS_ROOT` — 覆盖引擎脚本根目录（默认指向仓库的 `skills/`）
- `WIN_DEV_OPS_DESKTOP_HOME` — 覆盖草案与结果目录（默认 `%LOCALAPPDATA%\win-dev-ops\desktop`）
