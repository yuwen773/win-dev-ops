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
            EngineError::MissingScript(path) => write!(formatter, "engine script is missing: {}", path.display()),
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
    static COUNTER: AtomicU64 = AtomicU64::new(0);
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|elapsed| elapsed.as_nanos() as u64)
        .unwrap_or_default();
    let sequence = COUNTER.fetch_add(1, Ordering::Relaxed);
    format!("{nanos:016x}{sequence:016x}")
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
    let bytes = fs::read(path).map_err(|error| error.to_string())?;
    if bytes.starts_with(&[0xEF, 0xBB, 0xBF]) {
        return Err(format!("{} is not UTF-8 without BOM", path.display()));
    }
    serde_json::from_slice(&bytes)
        .map(Some)
        .map_err(|error| error.to_string())
}

fn run_engine(
    paths: &EnginePaths,
    script: &Path,
    arguments: &[String],
    out_json: &Path,
    validate: fn(&Value) -> Result<(), ContractError>,
    on_step: &mut dyn FnMut(StepNotice),
) -> Result<EngineOutcome, EngineError> {
    let mut command = Command::new(&paths.pwsh);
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
        let mut reader = BufReader::new(stderr);
        let _ = reader.read_to_string(&mut buffer);
        buffer
    });
    let stdout = child.stdout.take().expect("stdout is piped");
    for line in BufReader::new(stdout).lines() {
        let line = line?;
        if let Some(notice) = parse_step_notice(&line) {
            on_step(notice);
        }
    }
    let status = child.wait()?;
    let stderr_text = stderr_reader.join().unwrap_or_default();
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
            trimmed.to_string()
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
        rows.push(json!({
            "type": "remove_file",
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

pub fn execute_plan(
    paths: &EnginePaths,
    preview_id: &str,
    plan_sha256: &str,
    confirm_permanent: bool,
    on_step: &mut dyn FnMut(StepNotice),
) -> Result<EngineOutcome, EngineError> {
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
    run_undo_entry(paths, run_id, false)
}

fn run_undo_entry(paths: &EnginePaths, run_id: &str, read_only: bool) -> Result<EngineOutcome, EngineError> {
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
