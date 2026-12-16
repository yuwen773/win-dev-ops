# Storage M0 执行契约

调用方以普通用户运行 PowerShell 7，读取约定位置的 UTF-8 无 BOM JSON。结构化 Storage 调用为每次请求使用新的 `-OutJson` 文件，避免覆盖草案、业务目标或上次返回值。测试或隔离调用可给预览、执行、查询与 Undo 传入同一个 `-LogDir`。省略时使用 Storage 技能的日志根目录。

| 操作 | 脚本与参数 |
| --- | --- |
| 五维总检 | `skills/win-dev-triage/scripts/workstation-triage.ps1 -OutJson <path> -Quiet` |
| Storage 审计 | `skills/windows-storage-ops/scripts/fast-audit.ps1 -OutJson <path>` |
| Storage 预览 | `skills/windows-storage-ops/scripts/invoke-storage-plan.ps1 -PlanPath <path> -OutJson <path>` |
| Storage 执行 | 同一脚本，使用 `-PreviewId <id> -PlanSha256 <hash> -OutJson <path> -Execute -ConfirmedByUser` |
| 查询运行 | `skills/windows-storage-ops/scripts/undo-storage-run.ps1 -RunId <id> -OutJson <path> -ReadOnly` |
| 撤销运行 | 同一脚本，使用 `-RunId <id> -OutJson <path>` |

首个结构化动作是 `remove_file`，适用于当前用户配置文件目录中的普通文件。引擎保护系统位置、配置文件目录中的隐藏路径、套件日志与脚本，以及重解析点。草案使用 `schema_version: 1`，每次包含 1–100 个动作。`scope` 默认为 `user`，`disposition` 默认为 `quarantine`。其他结构化动作在预检中拦截。没有 `-OutJson` 时仍使用原有 CLI 行为和退出码。

预览返回实际解析的目标和文件指纹。调用方展示动作、权限、风险和前后值，收到明确批准后才提交该预览的 `preview_id` 和 `plan_sha256`。永久删除还需要用户单独确认，并在执行时传入 `-ConfirmPermanentDeletion`。任一动作被拦截时，全批禁止执行。同一预览至多启动一次写入运行，重复请求返回原 `run_id` 及拒绝原因。

运行清单位于 `desktop-runs/<run_id>/run-manifest.json`。隔离使用同卷原目录中的随机名称，变更前先写入 `undo/step-NNNN.json` 及 `PREPARED` 状态。标准输出的 `WIN_DEV_OPS_STEP` 行提供落盘后的步骤通知。退出码 `0` 表示预览可审批、执行成功或查询成功，`2` 表示拒绝或执行前失败，`1` 表示执行或回滚未完整完成。收到 `INTERRUPTED` 或进程意外退出时，按预览 ID 查询已保存的运行，保留 `PREPARED` 供人工核验。未知预览版本禁止执行，未知清单版本仅允许导出查看。

Undo 依据该次运行生成的固定记录，按实际应用顺序逆序还原。还原路径被占用时保留两份文件，占用解除后可再次申请 Undo。隔离大小表示已移入隔离的文件字节，永久删除大小表示实际删除的文件字节。盘面空间变化需单独测量。

正式校验器（engine-core `contracts.rs`，经 `contract_validate` 示例二进制调用）与受控样例 与受控样例见 [tests/contracts/fixtures](../../tests/contracts/fixtures)。从普通权限 Windows PowerShell 7 会话运行 `./tests/verify-storage-desktop-contract.ps1` 可验证真实脚本闭环、拒绝、部分完成、恢复冲突和中断。测试将业务文件放在唯一命名的独立临时目录。分权样例覆盖管理员阶段取消和回滚顺序，真实管理员执行入口由 M1b 接入。
