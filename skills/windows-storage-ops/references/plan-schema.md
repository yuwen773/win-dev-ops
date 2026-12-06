# Storage Plan JSON Schema (`invoke-storage-plan.ps1`)

Every cleanup or migration batch executed by [invoke-storage-plan.ps1](../scripts/invoke-storage-plan.ps1) reads a UTF-8 JSON file passed via `-PlanPath`:

```powershell
# 1. Default Dry-Run preview (modifies nothing)
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\invoke-storage-plan.ps1" -PlanPath .\plan.json

# 2. Authorized execution (ONLY after explicit user approval)
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\invoke-storage-plan.ps1" -PlanPath .\plan.json -Execute -ConfirmedByUser
```

---

## Top-Level Object

| Field | Type | Required | Description |
|---|---|---|---|
| `name` | `string` | Yes | Short plan identifier embedded in logs and generated `undo_<ts>.ps1` headers. |
| `actions` | `object[]` | Yes | Ordered array of action objects executed sequentially (and rolled back in reverse LIFO order). |

---

## Supported Action Types (`actions[].type`)

| `type` | Required Fields | Optional Fields | Reversible (`undo_*.ps1`) | Notes |
|---|---|---|---|---|
| `move_dir_atomic` | `source`, `destination` | `description` | Yes | All-or-nothing same-volume move via `[System.IO.Directory]::Move`. Diagnoses locks via `rstrtmgr.dll` on failure. |
| `move_dir_cross_volume` | `source`, `destination` | `description` | Yes | Copies to a separate staging directory and preserves the original in quarantine for rollback. |
| `remove_longpath_dir` | `path` | `disposition`, `description` | Yes by default | Moves the whole directory to quarantine on the same volume. |
| `clean_cache_best_effort` | `path` | `disposition`, `description` | Yes by default | Default mode quarantines idle caches and creates an empty replacement. With `"disposition": "permanent"` + `-ConfirmPermanentDeletion`, sweeps unlocked files via `Remove-FilesBestEffort`, skips active locks without aborting, and keeps the cache root (recommended for live `AppData\Local\Temp` or active browser caches). |
| `remove_file` | `path` | `disposition`, `description` | Yes by default | Quarantines a file. An already absent file is skipped. |
| `set_env_var` | `name`, `value` | `scope` (`"User"` \| `"Machine"`), `description` | Yes | Idempotent; `"Machine"` requires Admin. Undo restores previous value (or deletes via `$null` if newly created). |
| `update_path_replace` | `oldPattern` *(regex)* | `newValue`, `scope` (`"User"` \| `"Machine"`), `description` | Yes | Deduplicates entries and backs up raw `Path` verbatim (no BOM / no trailing newline). Omit `newValue` to drop matches. |
| `update_text_replace` | `path`, `find`, `replace` | `description` | Yes | Exact literal substring replacement (`String.Replace`). Preserves original UTF-8 BOM / no-BOM bytes and creates `.bak_<ts>`. |
| `repair_git_worktrees` | `repo`, `worktrees` (`string[]`) | `oldPrefixPattern`, `description` | N/A | Preview only until Git pointer changes can be journaled. |

Quarantine keeps data on the original volume until explicitly removed. For permanent cleanup, the plan
must set `"disposition": "permanent"` on the selected action and the user must separately authorize
`-ConfirmPermanentDeletion`. Those deletions have no undo step. Execution reports `SUCCESS`,
`PARTIAL_FAILURE`, or `FAILED` and returns nonzero if any action failed.

---

## Complete Example (`plan.json`)

```json
{
  "name": "relocate-maven-and-clean-stale-cache",
  "actions": [
    {
      "type": "move_dir_atomic",
      "source": "D:\\LegacyCode\\old-demo",
      "destination": "D:\\Dev\\archive\\old-demo",
      "description": "Archive cold demo project atomically"
    },
    {
      "type": "remove_longpath_dir",
      "path": "D:\\Dev\\archive\\old-demo\\node_modules",
      "description": "Strip archived node_modules safely (junction-safe)"
    },
    {
      "type": "clean_cache_best_effort",
      "path": "C:\\Users\\DevUser\\AppData\\Local\\Temp",
      "disposition": "permanent",
      "description": "Sweep unlocked Windows Temp files while skipping active locks"
    },
    {
      "type": "set_env_var",
      "scope": "User",
      "name": "NPM_CONFIG_CACHE",
      "value": "D:\\Cache\\npm",
      "description": "Redirect npm cache to D:\\Cache"
    },
    {
      "type": "update_text_replace",
      "path": "D:\\Env\\maven\\conf\\settings.xml",
      "find": "C:\\Users\\DevUser\\.m2\\repository",
      "replace": "D:\\Cache\\maven",
      "description": "Point Maven localRepository to D:\\Cache\\maven"
    }
  ]
}
```
