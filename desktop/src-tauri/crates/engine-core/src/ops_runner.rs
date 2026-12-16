use std::fs;
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};

use crate::contracts::{self, ContractError};

#[derive(Debug)]
pub enum EngineError {
    Spawn(std::io::Error),
    Io(std::io::Error),
    Serialize(serde_json::Error),
    MissingScript(PathBuf),
    Contract(ContractError),
}

impl std::fmt::Display for EngineError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            EngineError::Spawn(error) => write!(formatter, "could not start PowerShell: {error}"),
            EngineError::Io(error) => write!(formatter, "{error}"),
            EngineError::Serialize(error) => write!(formatter, "{error}"),
            EngineError::MissingScript(path) => write!(formatter, "engine script is missing: {}", path.file_name().map(|n| n.to_string_lossy()).unwrap_or_default()),
            EngineError::Contract(error) => write!(formatter, "{error}"),
        }
    }
}

impl std::error::Error for EngineError {}

impl From<std::io::Error> for EngineError {
    fn from(error: std::io::Error) -> Self {
        EngineError::Io(error)
    }
}

impl From<serde_json::Error> for EngineError {
    fn from(error: serde_json::Error) -> Self {
        EngineError::Serialize(error)
    }
}

#[derive(Debug, Clone)]
pub struct EnginePaths {
    pub pwsh: PathBuf,
    pub scripts_root: PathBuf,
    pub work_dir: PathBuf,
    pub log_dir: Option<PathBuf>,
    pub allow_fixture_targets: bool,
}

#[derive(Debug, Clone, Default)]
pub struct AuditScope {
    pub drives: Vec<String>,
    pub code_roots: Vec<String>,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct DraftAction {
    pub path: String,
    pub disposition: String,
    #[serde(default)]
    pub action_type: Option<String>,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum AdminStorageAction {
    SetPagefile { initial_mb: u32, maximum_mb: u32 },
    CompactVhdx { path: String },
}

#[derive(Debug, Clone, Copy, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Specialist {
    Perf,
    Env,
    Network,
    Apps,
}

pub fn audit_specialist(paths: &EnginePaths, specialist: Specialist, target: Option<&Path>) -> Result<EngineOutcome, EngineError> {
    let (relative, output_flag, mut args) = match specialist {
        Specialist::Perf => ("windows-perf-ops/scripts/perf-audit.ps1", "-OutJson", Vec::new()),
        Specialist::Env => ("windows-env-ops/scripts/env-audit.ps1", "-OutJson", vec!["-Quiet".into()]),
        Specialist::Network => ("windows-network-ops/scripts/net-audit.ps1", "-OutJson", vec!["-SnapshotOnly".into()]),
        Specialist::Apps => {
            let path = target.filter(|path| path.is_absolute() && !path.to_string_lossy().starts_with("\\\\")).ok_or_else(|| EngineError::Contract(ContractError::Invalid("an absolute local application path is required".into())))?;
            let flag = if path.is_dir() { "-SourceDir" } else { "-TargetExe" };
            ("windows-app-migrate/scripts/app-audit.ps1", "-JsonOut", vec![flag.into(), path.display().to_string()])
        }
    };
    let script = resolve_script(paths, relative)?;
    let output = result_path(paths, "specialist-audit")?;
    args.extend([output_flag.into(), output.display().to_string()]);
    let validate: fn(&Value) -> Result<(), ContractError> = match specialist {
        Specialist::Apps => |document| require_audit_value(document, "Tier", |value| value.is_string()),
        Specialist::Env => |document| require_audit_value(document, "path_topology", |value| value.is_object()),
        Specialist::Perf => |document| require_audit_value(document, "metrics", |value| value.is_object()),
        Specialist::Network => |document| require_audit_value(document, "wininet", |value| value.is_object()),
    };
    run_engine(paths, &script, &args, &output, validate, &mut |_| {})
}

fn specialist_desktop_script(specialist: Specialist) -> &'static str {
    match specialist {
        Specialist::Perf => "windows-perf-ops/scripts/invoke-perf-desktop.ps1",
        Specialist::Env => "windows-env-ops/scripts/invoke-env-desktop.ps1",
        Specialist::Network => "windows-network-ops/scripts/invoke-net-desktop.ps1",
        Specialist::Apps => "windows-app-migrate/scripts/invoke-app-desktop.ps1",
    }
}

fn append_fixture_target_args(paths: &EnginePaths, specialist: Specialist, args: &mut Vec<String>) {
    if matches!(specialist, Specialist::Perf | Specialist::Env) && paths.allow_fixture_targets {
        args.push("-AllowFixtureTargets".into());
    }
}

pub fn preview_specialist_plan(
    paths: &EnginePaths,
    specialist: Specialist,
    plan: &Value,
) -> Result<EngineOutcome, EngineError> {
    if !plan.is_object() {
        return Err(EngineError::Contract(ContractError::Invalid(
            "specialist plan must be a JSON object".into(),
        )));
    }
    let serialized = serde_json::to_vec(plan)?;
    if serialized.len() > 1024 * 1024 {
        return Err(invalid("specialist plan is too large"));
    }
    let draft = result_path(paths, "specialist-plan")?;
    fs::write(&draft, &serialized)?;
    let script = resolve_script(paths, specialist_desktop_script(specialist))?;
    let output = result_path(paths, "specialist-preview")?;
    let mut args = vec![
        "-Mode".into(),
        "Preview".into(),
        "-PlanPath".into(),
        draft.display().to_string(),
        "-OutJson".into(),
        output.display().to_string(),
    ];
    args.extend(log_dir_arguments(paths));
    append_fixture_target_args(paths, specialist, &mut args);
    run_engine(paths, &script, &args, &output, contracts::validate_preview, &mut |_| {})
}

pub fn execute_specialist_plan(
    paths: &EnginePaths,
    specialist: Specialist,
    preview_id: &str,
    plan_sha256: &str,
    confirm_permanent: bool,
    on_step: &mut dyn FnMut(StepNotice),
) -> Result<EngineOutcome, EngineError> {
    if !valid_hex_id(preview_id, 32) || !valid_hex_id(plan_sha256, 64) {
        return Err(invalid("invalid preview id or plan hash"));
    }
    let script = resolve_script(paths, specialist_desktop_script(specialist))?;
    let output = result_path(paths, "specialist-run")?;
    let mut args = vec![
        "-Mode".into(),
        "Execute".into(),
        "-RunId".into(),
        preview_id.into(),
        "-PlanSha256".into(),
        plan_sha256.into(),
        "-OutJson".into(),
        output.display().to_string(),
        "-ConfirmedByUser".into(),
    ];
    if confirm_permanent {
        args.push("-ConfirmPermanentDeletion".into());
    }
    args.extend(log_dir_arguments(paths));
    append_fixture_target_args(paths, specialist, &mut args);
    run_engine(paths, &script, &args, &output, contracts::validate_run, on_step)
}

pub fn query_specialist_run(
    paths: &EnginePaths,
    specialist: Specialist,
    run_id: &str,
) -> Result<EngineOutcome, EngineError> {
    if !valid_hex_id(run_id, 32) { return Err(invalid("invalid run id")); }
    let script = resolve_script(paths, specialist_desktop_script(specialist))?;
    let output = result_path(paths, "specialist-query")?;
    let mut args = vec![
        "-Mode".into(),
        "Query".into(),
        "-RunId".into(),
        run_id.into(),
        "-OutJson".into(),
        output.display().to_string(),
    ];
    args.extend(log_dir_arguments(paths));
    append_fixture_target_args(paths, specialist, &mut args);
    run_engine(paths, &script, &args, &output, contracts::validate_run, &mut |_| {})
}

pub fn undo_specialist_run(
    paths: &EnginePaths,
    specialist: Specialist,
    run_id: &str,
) -> Result<EngineOutcome, EngineError> {
    if !valid_hex_id(run_id, 32) { return Err(invalid("invalid run id")); }
    let script = resolve_script(paths, specialist_desktop_script(specialist))?;
    let output = result_path(paths, "specialist-undo")?;
    let mut args = vec![
        "-Mode".into(),
        "Undo".into(),
        "-RunId".into(),
        run_id.into(),
        "-OutJson".into(),
        output.display().to_string(),
    ];
    args.extend(log_dir_arguments(paths));
    append_fixture_target_args(paths, specialist, &mut args);
    run_engine(paths, &script, &args, &output, contracts::validate_run, &mut |_| {})
}

pub fn perf_plan_from_audit(paths: &EnginePaths, audit: &Value) -> Result<EngineOutcome, EngineError> {
    let serialized = serde_json::to_vec(audit)?;
    if serialized.len() > 1024 * 1024 {
        return Err(invalid("audit document is too large"));
    }
    let audit_path = result_path(paths, "perf-audit-input")?;
    fs::write(&audit_path, &serialized)?;
    let out_plan = result_path(paths, "perf-from-audit")?;
    let script = resolve_script(paths, "windows-perf-ops/scripts/plan-from-audit.ps1")?;
    let args = vec![
        "-AuditPath".into(),
        audit_path.display().to_string(),
        "-OutPlan".into(),
        out_plan.display().to_string(),
        "-Quiet".into(),
    ];
    run_engine(
        paths,
        &script,
        &args,
        &out_plan,
        |doc| {
            if doc.get("actions").and_then(Value::as_array).is_some() {
                Ok(())
            } else {
                Err(ContractError::Invalid("generated perf plan missing actions[]".into()))
            }
        },
        &mut |_| {},
    )
}

pub fn env_export_baseline(
    paths: &EnginePaths,
    out_dir: &Path,
    skip_winget: bool,
) -> Result<Value, EngineError> {
    let script = resolve_script(paths, "windows-env-ops/scripts/export-baseline.ps1")?;
    fs::create_dir_all(out_dir)?;
    let mut command = Command::new(&paths.pwsh);
    hide_console(&mut command);
    command
        .arg("-NoLogo")
        .arg("-NoProfile")
        .arg("-File")
        .arg(&script)
        .arg("-OutDir")
        .arg(out_dir);
    if skip_winget {
        command.arg("-SkipWinget");
    }
    let output = command.output().map_err(EngineError::Spawn)?;
    let exit_code = output.status.code().unwrap_or(-1);
    let stdout = String::from_utf8_lossy(&output.stdout).into_owned();
    let stderr = String::from_utf8_lossy(&output.stderr).into_owned();
    let mut files = Vec::new();
    if let Ok(entries) = fs::read_dir(out_dir) {
        for entry in entries.flatten() {
            if entry.path().is_file() {
                if let Some(name) = entry.file_name().to_str() {
                    files.push(name.to_owned());
                }
            }
        }
    }
    files.sort();
    Ok(json!({
        "exit_code": exit_code,
        "out_dir": out_dir.display().to_string(),
        "files": files,
        "stdout": stdout,
        "stderr": sanitize_engine_text(paths, &stderr),
    }))
}

pub fn env_compare_snapshots(
    paths: &EnginePaths,
    before_json: &Path,
    after_json: &Path,
) -> Result<Value, EngineError> {
    let script = resolve_script(paths, "windows-env-ops/scripts/compare-env.ps1")?;
    let out_md = result_path(paths, "env-compare-md")?;
    let mut command = Command::new(&paths.pwsh);
    hide_console(&mut command);
    let output = command
        .arg("-NoLogo")
        .arg("-NoProfile")
        .arg("-File")
        .arg(&script)
        .arg("-BeforeJson")
        .arg(before_json)
        .arg("-AfterJson")
        .arg(after_json)
        .arg("-OutMarkdown")
        .arg(&out_md)
        .output()
        .map_err(EngineError::Spawn)?;
    let exit_code = output.status.code().unwrap_or(-1);
    let markdown = fs::read_to_string(&out_md)
        .unwrap_or_else(|_| String::from_utf8_lossy(&output.stdout).into_owned());
    let stderr = String::from_utf8_lossy(&output.stderr).into_owned();
    Ok(json!({
        "exit_code": exit_code,
        "markdown": markdown,
        "stderr": stderr,
    }))
}

fn require_audit_value(document: &Value, field: &str, check: impl FnOnce(&Value) -> bool) -> Result<(), ContractError> {
    if let Some(version) = document.get("schema_version") {
        if version.as_u64() != Some(1) { return Err(ContractError::Invalid("unsupported specialist audit schema".into())); }
    }
    if !check(&document[field]) { return Err(ContractError::Invalid(format!("invalid specialist audit field {field}"))); }
    Ok(())
}

#[derive(Debug, Clone, serde::Serialize)]
pub struct StepNotice {
    pub run_id: String,
    pub step_id: String,
    pub status: String,
}

#[derive(Debug, Clone, serde::Serialize)]
pub struct EngineOutcome {
    pub exit_code: i32,
    pub document: Option<Value>,
    pub message: Option<String>,
    pub contract_error: Option<String>,
}

pub fn unique_token() -> String {
    // Non-sequential token: splitmix64 over time + pid + counter, so result
    // filenames are not trivially predictable by a same-user process (audit S-R6).
    static COUNTER: AtomicU64 = AtomicU64::new(0);
    fn splitmix(mut x: u64) -> u64 {
        x = x.wrapping_add(0x9E37_79B9_7F4A_7C15);
        x = (x ^ (x >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        x = (x ^ (x >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        x ^ (x >> 31)
    }
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|elapsed| elapsed.as_nanos() as u64)
        .unwrap_or_default();
    let sequence = COUNTER.fetch_add(1, Ordering::Relaxed);
    let seed = nanos ^ ((std::process::id() as u64) << 32) ^ sequence.wrapping_mul(0x9E37_79B9_7F4A_7C15);
    format!("{nanos:016x}{:016x}", splitmix(seed))
}

pub fn valid_hex_id(value: &str, hex_len: usize) -> bool {
    value.len() == hex_len && value.bytes().all(|b| b.is_ascii_hexdigit())
}

fn invalid(message: &str) -> EngineError {
    EngineError::Contract(ContractError::Invalid(message.into()))
}

/// Strip absolute install/home roots from engine text before it reaches the UI,
/// and cap length, so screenshots/logs do not leak the local layout (audit D-F4).
pub fn sanitize_engine_text(paths: &EnginePaths, text: &str) -> String {
    let mut out = text.to_string();
    for root in [&paths.scripts_root, &paths.work_dir] {
        out = out.replace(&root.display().to_string(), "<root>");
    }
    if let Ok(home) = std::env::var("USERPROFILE") {
        if !home.is_empty() {
            out = out.replace(&home, "<home>");
        }
    }
    out.truncate(4096);
    out
}

const ENGINE_TIMEOUT_SECS: u64 = 600;
const MAX_DOCUMENT_BYTES: u64 = 4 * 1024 * 1024;
const MAX_STDERR_BYTES: u64 = 64 * 1024;

fn wait_with_timeout(child: &mut std::process::Child) -> Result<std::process::ExitStatus, EngineError> {
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(ENGINE_TIMEOUT_SECS);
    loop {
        if let Some(status) = child.try_wait().map_err(EngineError::Io)? {
            return Ok(status);
        }
        if std::time::Instant::now() >= deadline {
            let _ = child.kill();
            return Err(invalid("engine timed out"));
        }
        std::thread::sleep(std::time::Duration::from_millis(100));
    }
}

fn resolve_script(paths: &EnginePaths, relative: &str) -> Result<PathBuf, EngineError> {
    let path = paths.scripts_root.join(relative);
    if path.is_file() {
        Ok(path)
    } else {
        Err(EngineError::MissingScript(path))
    }
}

fn result_path(paths: &EnginePaths, kind: &str) -> Result<PathBuf, EngineError> {
    let directory = paths.work_dir.join("results");
    fs::create_dir_all(&directory)?;
    Ok(directory.join(format!("{}.{kind}.json", unique_token())))
}

fn parse_step_notice(line: &str) -> Option<StepNotice> {
    let payload = line.trim().strip_prefix("WIN_DEV_OPS_STEP ")?;
    let value: Value = serde_json::from_str(payload).ok()?;
    Some(StepNotice {
        run_id: value.get("run_id")?.as_str()?.to_string(),
        step_id: value.get("step_id")?.as_str()?.to_string(),
        status: value.get("status")?.as_str()?.to_string(),
    })
}

fn read_document(path: &Path) -> Result<Option<Value>, String> {
    if !path.is_file() {
        return Ok(None);
    }
    if std::fs::metadata(path).map(|m| m.len()).unwrap_or(0) > MAX_DOCUMENT_BYTES {
        return Err("engine output document is too large".into());
    }
    let bytes = fs::read(path).map_err(|error| error.to_string())?;
    if bytes.starts_with(&[0xEF, 0xBB, 0xBF]) {
        return Err("engine output is not UTF-8 without BOM".into());
    }
    serde_json::from_slice(&bytes)
        .map(Some)
        .map_err(|error| error.to_string())
}

#[cfg(windows)]
fn hide_console(command: &mut Command) {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    command.creation_flags(CREATE_NO_WINDOW);
}

#[cfg(not(windows))]
fn hide_console(_command: &mut Command) {}

fn run_engine(
    paths: &EnginePaths,
    script: &Path,
    arguments: &[String],
    out_json: &Path,
    validate: fn(&Value) -> Result<(), ContractError>,
    on_step: &mut dyn FnMut(StepNotice),
) -> Result<EngineOutcome, EngineError> {
    let mut command = Command::new(&paths.pwsh);
    hide_console(&mut command);
    command
        .arg("-NoLogo")
        .arg("-NoProfile")
        .arg("-File")
        .arg(script);
    for argument in arguments {
        command.arg(argument);
    }
    command.stdout(Stdio::piped()).stderr(Stdio::piped());
    let mut child = command.spawn().map_err(EngineError::Spawn)?;
    let stderr = child.stderr.take().expect("stderr is piped");
    let stderr_reader = std::thread::spawn(move || {
        let mut buffer = String::new();
        let mut reader = BufReader::new(stderr.take(MAX_STDERR_BYTES));
        let _ = reader.read_to_string(&mut buffer);
        buffer
    });
    let stdout = child.stdout.take().expect("stdout is piped");
    let stdout_reader = std::thread::spawn(move || -> std::io::Result<Vec<StepNotice>> {
        let mut notices = Vec::new();
        let mut stdout = BufReader::new(stdout);
        let mut line = Vec::new();
        while stdout.read_until(b'\n', &mut line)? != 0 {
            if line.len() > 1024 * 1024 {
                line.clear();
                continue;
            }
            if let Ok(line_str) = std::str::from_utf8(&line) {
                if let Some(notice) = parse_step_notice(line_str.trim_end_matches(['\r', '\n'])) {
                    notices.push(notice);
                }
            }
            line.clear();
        }
        Ok(notices)
    });
    let status = wait_with_timeout(&mut child);
    let stderr_text = stderr_reader.join().unwrap_or_default();
    let notices = stdout_reader.join().unwrap_or(Ok(Vec::new()))?;
    let status = status?;
    for notice in notices {
        on_step(notice);
    }
    let exit_code = status.code().unwrap_or(-1);
    let document = match read_document(out_json) {
        Ok(document) => document,
        Err(message) => {
            return Ok(EngineOutcome {
                exit_code,
                document: None,
                message: Some(message),
                contract_error: None,
            })
        }
    };
    let contract_error = document
        .as_ref()
        .and_then(|value| validate(value).err())
        .map(|error| error.to_string());
    let message = if document.is_none() {
        let trimmed = stderr_text.trim();
        Some(if trimmed.is_empty() {
            format!("engine exited with {exit_code}")
        } else {
            sanitize_engine_text(paths, trimmed)
        })
    } else {
        None
    };
    Ok(EngineOutcome {
        exit_code,
        document,
        message,
        contract_error,
    })
}

fn log_dir_arguments(paths: &EnginePaths) -> Vec<String> {
    match &paths.log_dir {
        Some(directory) => vec!["-LogDir".to_string(), directory.display().to_string()],
        None => Vec::new(),
    }
}

pub fn run_triage(paths: &EnginePaths) -> Result<EngineOutcome, EngineError> {
    let script = resolve_script(paths, "win-dev-triage/scripts/workstation-triage.ps1")?;
    let out_json = result_path(paths, "triage")?;
    let arguments = vec![
        "-OutJson".to_string(),
        out_json.display().to_string(),
        "-Quiet".to_string(),
    ];
    run_engine(
        paths,
        &script,
        &arguments,
        &out_json,
        contracts::validate_triage,
        &mut |_| {},
    )
}

pub fn run_storage_audit(paths: &EnginePaths, scope: &AuditScope) -> Result<EngineOutcome, EngineError> {
    let script = resolve_script(paths, "windows-storage-ops/scripts/fast-audit.ps1")?;
    let out_json = result_path(paths, "audit")?;
    let mut arguments = Vec::new();
    if !scope.drives.is_empty() {
        arguments.push("-Drives".to_string());
        arguments.extend(scope.drives.iter().cloned());
    }
    if !scope.code_roots.is_empty() {
        arguments.push("-CodeRoots".to_string());
        arguments.extend(scope.code_roots.iter().cloned());
    }
    arguments.push("-OutJson".to_string());
    arguments.push(out_json.display().to_string());
    run_engine(
        paths,
        &script,
        &arguments,
        &out_json,
        contracts::validate_audit,
        &mut |_| {},
    )
}

pub fn write_plan_draft(work_dir: &Path, actions: &[DraftAction]) -> Result<PathBuf, EngineError> {
    if actions.is_empty() {
        return Err(EngineError::Contract(ContractError::Invalid(
            "a plan draft needs at least one action".to_string(),
        )));
    }
    let mut rows = Vec::new();
    for action in actions {
        if action.disposition != "quarantine" && action.disposition != "permanent" {
            return Err(EngineError::Contract(ContractError::Invalid(format!(
                "unsupported disposition {}",
                action.disposition
            ))));
        }
        let kind = action.action_type.as_deref().unwrap_or("remove_file");
        if kind != "remove_file" && kind != "quarantine_cache_dir" {
            return Err(EngineError::Contract(ContractError::Invalid(format!(
                "unsupported draft action type {kind}"
            ))));
        }
        rows.push(json!({
            "type": kind,
            "path": action.path,
            "disposition": action.disposition,
            "scope": "user",
        }));
    }
    let draft = json!({ "schema_version": 1, "actions": rows });
    contracts::validate_plan_draft(&draft).map_err(EngineError::Contract)?;
    let directory = work_dir.join("drafts");
    fs::create_dir_all(&directory)?;
    let path = directory.join(format!("{}.plan.json", unique_token()));
    fs::write(&path, serde_json::to_vec(&draft)?)?;
    Ok(path)
}

pub fn preview_plan(paths: &EnginePaths, draft: &Path) -> Result<EngineOutcome, EngineError> {
    let script = resolve_script(paths, "windows-storage-ops/scripts/invoke-storage-plan.ps1")?;
    let out_json = result_path(paths, "preview")?;
    let mut arguments = vec![
        "-PlanPath".to_string(),
        draft.display().to_string(),
        "-OutJson".to_string(),
        out_json.display().to_string(),
    ];
    arguments.extend(log_dir_arguments(paths));
    run_engine(
        paths,
        &script,
        &arguments,
        &out_json,
        contracts::validate_preview,
        &mut |_| {},
    )
}

pub fn preview_admin_plan(paths: &EnginePaths, action: AdminStorageAction) -> Result<EngineOutcome, EngineError> {
    let mut plan = serde_json::to_value(action)?;
    plan["schema_version"] = json!(1);
    let draft = result_path(paths, "admin-plan")?;
    fs::write(&draft, serde_json::to_vec(&plan)?)?;
    let script = resolve_script(paths, "windows-storage-ops/scripts/invoke-storage-admin-plan.ps1")?;
    let output = result_path(paths, "admin-preview")?;
    let mut args = vec!["-Mode".into(), "Preview".into(), "-PlanPath".into(), draft.display().to_string(), "-OutJson".into(), output.display().to_string()];
    args.extend(log_dir_arguments(paths));
    run_engine(paths, &script, &args, &output, contracts::validate_preview, &mut |_| {})
}

fn is_admin_preview(paths: &EnginePaths, id: &str) -> bool {
    if id.len() != 32 || !id.bytes().all(|byte| byte.is_ascii_hexdigit()) { return false; }
    let root = paths.log_dir.clone().or_else(|| std::env::var_os("LOCALAPPDATA").map(|local| PathBuf::from(local).join("windows-storage-ops/logs")));
    root.is_some_and(|root| root.join("desktop-previews").join(id).join("admin-plan.json").is_file())
}

fn admin_storage_entry(paths: &EnginePaths, mode: &str, id: &str, hash: Option<&str>, on_step: &mut dyn FnMut(StepNotice)) -> Result<EngineOutcome, EngineError> {
    let script = resolve_script(paths, "windows-storage-ops/scripts/invoke-storage-admin-plan.ps1")?;
    let output = result_path(paths, "admin-run")?;
    let mut args = vec!["-Mode".into(), mode.into(), "-RunId".into(), id.into(), "-OutJson".into(), output.display().to_string()];
    if let Some(hash) = hash {
        args.extend(["-PlanSha256".into(), hash.into(), "-ConfirmedByUser".into()]);
    }
    args.extend(log_dir_arguments(paths));
    run_engine(paths, &script, &args, &output, contracts::validate_run, on_step)
}

pub fn execute_plan(
    paths: &EnginePaths,
    preview_id: &str,
    plan_sha256: &str,
    confirm_permanent: bool,
    on_step: &mut dyn FnMut(StepNotice),
) -> Result<EngineOutcome, EngineError> {
    if !valid_hex_id(preview_id, 32) || !valid_hex_id(plan_sha256, 64) {
        return Err(invalid("invalid preview id or plan hash"));
    }
    if is_admin_preview(paths, preview_id) {
        return admin_storage_entry(paths, "Execute", preview_id, Some(plan_sha256), on_step);
    }
    let script = resolve_script(paths, "windows-storage-ops/scripts/invoke-storage-plan.ps1")?;
    let out_json = result_path(paths, "run")?;
    let mut arguments = vec![
        "-PreviewId".to_string(),
        preview_id.to_string(),
        "-PlanSha256".to_string(),
        plan_sha256.to_string(),
        "-OutJson".to_string(),
        out_json.display().to_string(),
        "-Execute".to_string(),
        "-ConfirmedByUser".to_string(),
    ];
    if confirm_permanent {
        arguments.push("-ConfirmPermanentDeletion".to_string());
    }
    arguments.extend(log_dir_arguments(paths));
    run_engine(
        paths,
        &script,
        &arguments,
        &out_json,
        contracts::validate_run,
        on_step,
    )
}

pub fn query_run(paths: &EnginePaths, run_id: &str) -> Result<EngineOutcome, EngineError> {
    run_undo_entry(paths, run_id, true)
}

pub fn undo_run(paths: &EnginePaths, run_id: &str) -> Result<EngineOutcome, EngineError> {
    if is_admin_preview(paths, run_id) {
        return admin_storage_entry(paths, "Undo", run_id, None, &mut |_| {});
    }
    run_undo_entry(paths, run_id, false)
}

pub fn quarantine_action(
    paths: &EnginePaths,
    run_id: &str,
    item_id: &str,
    action: &str,
    confirmed: bool,
) -> Result<EngineOutcome, EngineError> {
    if !valid_hex_id(run_id, 32) || item_id.is_empty() || item_id.len() > 128
        || !item_id.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
        || !matches!(action, "Restore" | "Purge") {
        return Err(invalid("invalid quarantine arguments"));
    }
    let script = resolve_script(paths, "windows-storage-ops/scripts/invoke-storage-quarantine.ps1")?;
    let out_json = result_path(paths, "quarantine")?;
    let mut args = vec![
        "-RunId".into(), run_id.into(), "-ItemId".into(), item_id.into(), "-Action".into(), action.into(),
        "-OutJson".into(), out_json.display().to_string(),
    ];
    args.extend(log_dir_arguments(paths));
    if confirmed { args.push("-ConfirmedByUser".into()); }
    run_engine(paths, &script, &args, &out_json, contracts::validate_run, &mut |_| {})
}

fn run_undo_entry(paths: &EnginePaths, run_id: &str, read_only: bool) -> Result<EngineOutcome, EngineError> {
    if !valid_hex_id(run_id, 32) { return Err(invalid("invalid run id")); }
    let script = resolve_script(paths, "windows-storage-ops/scripts/undo-storage-run.ps1")?;
    let out_json = result_path(paths, if read_only { "query" } else { "undo" })?;
    let mut arguments = vec![
        "-RunId".to_string(),
        run_id.to_string(),
        "-OutJson".to_string(),
        out_json.display().to_string(),
    ];
    arguments.extend(log_dir_arguments(paths));
    if read_only {
        arguments.push("-ReadOnly".to_string());
    }
    run_engine(
        paths,
        &script,
        &arguments,
        &out_json,
        contracts::validate_run,
        &mut |_| {},
    )
}
