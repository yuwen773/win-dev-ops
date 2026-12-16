mod library;
mod tray;

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{
    atomic::{AtomicBool, AtomicU64, Ordering},
    Arc, Mutex,
};
use std::time::Duration;

use engine_core::inbox::Inbox;
use engine_core::ops_runner::{
    self, AuditScope, DraftAction, EngineOutcome, EnginePaths, StepNotice,
};
use engine_core::runtime_guard::{self, RuntimeHealth};
use engine_core::telemetry::{self, LiveMetrics};
use engine_core::tree_scanner::{self, DirNode};
use engine_core::triage_history::{TriageHistory, TriageRecord};
use serde::{Deserialize, Serialize};
use tauri::{ipc::Channel, AppHandle, Emitter, Manager, State, WebviewWindow};

struct DirectoryScan {
    id: String,
    cancelled: Arc<AtomicBool>,
}

pub struct AppState {
    scripts_root: PathBuf,
    work_dir: PathBuf,
    history: TriageHistory,
    metrics_subscription: AtomicU64,
    directory_scan: Mutex<Option<DirectoryScan>>,
    inbox: Inbox,
    prefs: Mutex<tray::DesktopPrefs>,
}

impl AppState {
    fn storage_logs(&self) -> PathBuf {
        if std::env::var_os("WIN_DEV_OPS_DESKTOP_HOME").is_some() {
            return self.work_dir.join("storage-logs");
        }
        local_data().join("windows-storage-ops").join("logs")
    }

    fn engine_paths(&self) -> Result<EnginePaths, String> {
        let (pwsh, _) =
            runtime_guard::detect_pwsh().ok_or_else(|| runtime_guard::INSTALL_HINT.to_string())?;
        Ok(EnginePaths {
            pwsh,
            scripts_root: self.scripts_root.clone(),
            work_dir: self.work_dir.clone(),
            log_dir: Some(self.storage_logs()),
            allow_fixture_targets: false,
        })
    }

    pub(crate) fn specialist_paths(&self, specialist: ops_runner::Specialist) -> Result<EnginePaths, String> {
        let (pwsh, _) =
            runtime_guard::detect_pwsh().ok_or_else(|| runtime_guard::INSTALL_HINT.to_string())?;
        let folder = match specialist {
            ops_runner::Specialist::Perf => "windows-perf-ops",
            ops_runner::Specialist::Env => "windows-env-ops",
            ops_runner::Specialist::Network => "windows-network-ops",
            ops_runner::Specialist::Apps => "windows-app-migrate",
        };
        let log_dir = if std::env::var_os("WIN_DEV_OPS_DESKTOP_HOME").is_some() {
            self.work_dir.join(format!("{folder}-logs"))
        } else {
            local_data().join(folder).join("logs")
        };
        Ok(EnginePaths {
            pwsh,
            scripts_root: self.scripts_root.clone(),
            work_dir: self.work_dir.clone(),
            log_dir: Some(log_dir),
            allow_fixture_targets: false,
        })
    }
}

fn resolve_scripts_root() -> PathBuf {
    #[cfg(debug_assertions)]
    if let Ok(value) = std::env::var("WIN_DEV_OPS_SKILLS_ROOT") {
        return PathBuf::from(value);
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            for candidate in [dir.join("skills"), dir.join("resources").join("skills")] {
                if candidate.join("win-dev-triage").is_dir() {
                    return candidate;
                }
            }
        }
    }
    #[cfg(debug_assertions)]
    {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../skills")
    }
    #[cfg(not(debug_assertions))]
    {
        // Release builds must not embed the build machine's source path.
        std::env::current_exe()
            .ok()
            .and_then(|exe| exe.parent().map(|dir| dir.join("skills")))
            .unwrap_or_else(|| PathBuf::from("skills"))
    }
}

fn resolve_work_dir() -> PathBuf {
    #[cfg(debug_assertions)]
    if let Ok(value) = std::env::var("WIN_DEV_OPS_DESKTOP_HOME") {
        return PathBuf::from(value);
    }
    local_data().join("win-dev-ops").join("desktop")
}

fn local_data() -> PathBuf {
    std::env::var_os("LOCALAPPDATA").map(PathBuf::from).unwrap_or_else(std::env::temp_dir)
}

#[derive(Debug, Deserialize, Serialize)]
struct InboxBinding {
    schema_version: u32,
    request_id: String,
    preview_id: String,
}

fn valid_binding_id(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= 80
        && value.bytes().all(|byte| {
            byte.is_ascii_lowercase() || byte.is_ascii_digit() || matches!(byte, b'-' | b'_')
        })
}

fn inbox_binding_path(state: &AppState, preview_id: &str) -> PathBuf {
    state
        .storage_logs()
        .join("desktop-previews")
        .join(preview_id)
        .join("inbox-binding.json")
}

fn read_inbox_binding(state: &AppState, preview_id: &str) -> Result<Option<InboxBinding>, String> {
    if preview_id.len() != 32 || !preview_id.bytes().all(|byte| byte.is_ascii_hexdigit()) {
        return Ok(None);
    }
    let path = inbox_binding_path(state, preview_id);
    if !path.exists() {
        return Ok(None);
    }
    let metadata = fs::metadata(&path).map_err(|error| error.to_string())?;
    if !metadata.is_file() || metadata.len() > 4096 {
        return Err("invalid inbox binding record".into());
    }
    let binding: InboxBinding = serde_json::from_slice(&fs::read(path).map_err(|error| error.to_string())?)
        .map_err(|error| error.to_string())?;
    if binding.schema_version != 1
        || binding.preview_id != preview_id
        || !valid_binding_id(&binding.request_id)
    {
        return Err("invalid inbox binding record".into());
    }
    Ok(Some(binding))
}

fn write_inbox_binding(
    state: &AppState,
    preview_id: &str,
    request_id: &str,
) -> Result<(), String> {
    let binding = InboxBinding {
        schema_version: 1,
        request_id: request_id.to_owned(),
        preview_id: preview_id.to_owned(),
    };
    let path = inbox_binding_path(state, preview_id);
    if path.exists() {
        let existing = read_inbox_binding(state, preview_id)?
            .ok_or_else(|| "inbox binding disappeared".to_string())?;
        return if existing.request_id == request_id {
            Ok(())
        } else {
            Err("preview is already bound to another inbox request".into())
        };
    }
    let directory = path.parent().ok_or_else(|| "invalid inbox binding path".to_string())?;
    fs::create_dir_all(directory).map_err(|error| error.to_string())?;
    let temporary = directory.join(format!("inbox-binding-{}.tmp", ops_runner::unique_token()));
    let result = (|| -> Result<(), String> {
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&temporary)
            .map_err(|error| error.to_string())?;
        file.write_all(&serde_json::to_vec(&binding).map_err(|error| error.to_string())?)
            .map_err(|error| error.to_string())?;
        file.sync_all().map_err(|error| error.to_string())?;
        drop(file);
        fs::rename(&temporary, &path).map_err(|error| error.to_string())
    })();
    let _ = fs::remove_file(temporary);
    result
}

fn run_started(paths: &EnginePaths, run_id: &str) -> bool {
    paths.log_dir.as_ref().is_some_and(|root| {
        let directory = root.join("desktop-runs").join(run_id);
        directory.join("approval.json").is_file() || directory.join("run-manifest.json").is_file()
    })
}

fn terminal_inbox_outcome(outcome: &EngineOutcome, preview_id: &str) -> bool {
    outcome.contract_error.is_none()
        && outcome.document.as_ref().is_some_and(|document| {
            if document["run_id"].as_str() != Some(preview_id) {
                return false;
            }
            matches!(
                document["status"].as_str(),
                Some("SUCCEEDED" | "FAILED" | "PARTIAL" | "CANCELLED" | "REJECTED")
            ) || (document["status"] == "INTERRUPTED" && document["undo_status"] == "SUCCEEDED")
        })
}

fn reconcile_inbox_claim(state: &AppState, binding: &InboxBinding, outcome: &EngineOutcome) {
    if terminal_inbox_outcome(outcome, &binding.preview_id) {
        if let Err(error) = state.inbox.complete(&binding.request_id) {
            eprintln!("could not retain the inbox execution receipt: {error}");
        }
    }
}

fn resolve_data_dir(work_dir: &Path) -> &Path {
    if std::env::var_os("WIN_DEV_OPS_DESKTOP_HOME").is_some() {
        return work_dir;
    }
    work_dir.parent().unwrap_or(work_dir)
}

#[tauri::command(async)]
fn check_environment(state: State<'_, AppState>) -> RuntimeHealth {
    runtime_guard::check_environment(&state.scripts_root)
}

#[derive(Serialize)]
struct TriageOutcome {
    #[serde(flatten)]
    engine: EngineOutcome,
    history_error: Option<String>,
}

#[tauri::command(async)]
fn run_triage(state: State<'_, AppState>) -> Result<TriageOutcome, String> {
    let paths = state.engine_paths()?;
    let engine = ops_runner::run_triage(&paths).map_err(|error| error.to_string())?;
    let history_error = engine
        .document
        .as_ref()
        .filter(|_| engine.exit_code == 0 && engine.contract_error.is_none())
        .and_then(|report| {
            state
                .history
                .record(report)
                .err()
                .map(|error| error.to_string())
        });
    Ok(TriageOutcome {
        engine,
        history_error,
    })
}

#[tauri::command(async)]
fn list_triage_history(state: State<'_, AppState>) -> Result<Vec<TriageRecord>, String> {
    state.history.list().map_err(|error| error.to_string())
}

#[tauri::command(async)]
fn subscribe_live_metrics(window: WebviewWindow, channel: Channel<LiveMetrics>) {
    let id = window
        .state::<AppState>()
        .metrics_subscription
        .fetch_add(1, Ordering::Relaxed)
        + 1;
    let app = window.app_handle().clone();
    let label = window.label().to_owned();
    tauri::async_runtime::spawn(async move {
        while app
            .state::<AppState>()
            .metrics_subscription
            .load(Ordering::Relaxed)
            == id
        {
            let Some(window) = app.get_webview_window(&label) else {
                break;
            };
            if window.is_visible().unwrap_or(false) && !window.is_minimized().unwrap_or(true) {
                if channel.send(telemetry::sample()).is_err() {
                    break;
                }
            }
            tokio::time::sleep(Duration::from_secs(1)).await;
        }
    });
}

#[derive(Serialize)]
#[serde(tag = "event", content = "data", rename_all = "snake_case")]
enum ScanEvent {
    Started,
    Node(DirNode),
}

#[tauri::command(async)]
async fn scan_directory_sizes(
    state: State<'_, AppState>,
    id: String,
    root: PathBuf,
    channel: Channel<ScanEvent>,
) -> Result<bool, String> {
    let cancelled = Arc::new(AtomicBool::new(false));
    {
        let mut active = state
            .directory_scan
            .lock()
            .map_err(|error| error.to_string())?;
        if let Some(previous) = active.replace(DirectoryScan {
            id,
            cancelled: cancelled.clone(),
        }) {
            previous.cancelled.store(true, Ordering::Relaxed);
        }
    }
    let worker_flag = cancelled.clone();
    let outcome = tauri::async_runtime::spawn_blocking(move || {
        if channel.send(ScanEvent::Started).is_err() {
            return Ok(false);
        }
        match tree_scanner::scan_directory_sizes(&root, 1, &worker_flag, |node| {
            if channel.send(ScanEvent::Node(node)).is_err() {
                worker_flag.store(true, Ordering::Relaxed);
            }
        }) {
            Ok(()) => Ok(true),
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => Ok(false),
            Err(error) => Err(error.to_string()),
        }
    })
    .await;
    let mut active = state
        .directory_scan
        .lock()
        .map_err(|error| error.to_string())?;
    if active
        .as_ref()
        .is_some_and(|scan| Arc::ptr_eq(&scan.cancelled, &cancelled))
    {
        *active = None;
    }
    outcome.map_err(|error| error.to_string())?
}

#[tauri::command]
fn cancel_directory_scan(state: State<'_, AppState>, id: String) -> Result<(), String> {
    let active = state
        .directory_scan
        .lock()
        .map_err(|error| error.to_string())?;
    if let Some(scan) = active.as_ref().filter(|scan| scan.id == id) {
        scan.cancelled.store(true, Ordering::Relaxed);
    }
    Ok(())
}

#[tauri::command(async)]
fn run_storage_audit(state: State<'_, AppState>) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    ops_runner::run_storage_audit(&paths, &AuditScope::default()).map_err(|error| error.to_string())
}

#[tauri::command(async)]
fn create_plan_draft(
    state: State<'_, AppState>,
    actions: Vec<DraftAction>,
) -> Result<String, String> {
    ops_runner::write_plan_draft(&state.work_dir, &actions)
        .map(|path| path.display().to_string())
        .map_err(|error| error.to_string())
}

#[tauri::command(async)]
fn preview_plan(state: State<'_, AppState>, draft_path: String) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    // Only drafts produced under the app work dir may be previewed (audit D-F2):
    // canonicalize both sides and require the work-dir prefix.
    let draft = Path::new(&draft_path);
    let canonical_draft = draft.canonicalize().map_err(|_| "draft path is not accessible".to_string())?;
    let canonical_work = paths.work_dir.canonicalize().unwrap_or_else(|_| paths.work_dir.clone());
    if !canonical_draft.starts_with(&canonical_work) || !canonical_draft.is_file() {
        return Err("draft path is outside the application work directory".into());
    }
    ops_runner::preview_plan(&paths, &canonical_draft).map_err(|error| error.to_string())
}

#[tauri::command(async)]
fn execute_plan(
    app: AppHandle,
    state: State<'_, AppState>,
    preview_id: String,
    plan_sha256: String,
    confirm_permanent: bool,
) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    let binding = read_inbox_binding(&state, &preview_id)?;
    if let Some(binding) = &binding {
        state.inbox.claim(&binding.request_id, &preview_id).map_err(|error| error.to_string())?;
    }
    let mut on_step = |notice: StepNotice| {
        let _ = app.emit("storage-step", notice);
    };
    let outcome = match ops_runner::execute_plan(
        &paths,
        &preview_id,
        &plan_sha256,
        confirm_permanent,
        &mut on_step,
    ) {
        Ok(outcome) => outcome,
        Err(error) => {
            if let Some(binding) = &binding {
                if !run_started(&paths, &preview_id) {
                    if let Err(release_error) =
                        state.inbox.release_claim(&binding.request_id, &preview_id)
                    {
                        eprintln!("could not release the pre-dispatch inbox claim: {release_error}");
                    }
                }
            }
            return Err(error.to_string());
        }
    };
    if let Some(binding) = &binding {
        reconcile_inbox_claim(&state, binding, &outcome);
    }
    Ok(outcome)
}

#[tauri::command(async)]
fn query_run(state: State<'_, AppState>, run_id: String) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    let outcome = ops_runner::query_run(&paths, &run_id).map_err(|error| error.to_string())?;
    if let Some(binding) = read_inbox_binding(&state, &run_id)? {
        if run_started(&paths, &run_id) {
            reconcile_inbox_claim(&state, &binding, &outcome);
        } else {
            state.inbox.release_claim(&binding.request_id, &run_id).map_err(|error| error.to_string())?;
        }
    }
    Ok(outcome)
}

#[tauri::command(async)]
fn undo_run(state: State<'_, AppState>, run_id: String) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    let outcome = ops_runner::undo_run(&paths, &run_id).map_err(|error| error.to_string())?;
    if let Some(binding) = read_inbox_binding(&state, &run_id)? {
        reconcile_inbox_claim(&state, &binding, &outcome);
    }
    Ok(outcome)
}

pub fn run() {
    let work_dir = resolve_work_dir();
    let data_dir = resolve_data_dir(&work_dir).to_owned();
    tauri::Builder::default()
        .plugin(tauri_plugin_updater::Builder::new().build())
        .manage(AppState {
            scripts_root: resolve_scripts_root(),
            history: TriageHistory::new(data_dir.join("triage-history")),
            prefs: tray::DesktopPrefs::load(&work_dir),
            work_dir,
            metrics_subscription: AtomicU64::new(0),
            directory_scan: Mutex::new(None),
            inbox: Inbox::new(data_dir.join("inbox")),
        })
        .setup(tray::setup)
        .on_window_event(tray::window_event)
        .invoke_handler(tauri::generate_handler![
            check_environment,
            run_triage,
            list_triage_history,
            library::list_runs,
            library::read_legacy_log,
            library::quarantine_action,
            library::preview_admin_storage,
            library::audit_specialist,
            library::preview_specialist_plan,
            library::execute_specialist_plan,
            library::query_specialist_run,
            library::undo_specialist_run,
            library::perf_plan_from_audit,
            library::env_export_baseline,
            library::env_compare_snapshots,
            library::list_inbox_plans,
            library::reject_inbox_plan,
            library::preview_inbox_plan,
            tray::close_to_tray,
            tray::take_tray_quick_action,
            tray::update_window_settings,
            subscribe_live_metrics,
            scan_directory_sizes,
            cancel_directory_scan,
            run_storage_audit,
            create_plan_draft,
            preview_plan,
            execute_plan,
            query_run,
            undo_run
        ])
        .build(tauri::generate_context!())
        .expect("failed to build the Win Dev Ops desktop application")
        .run(tray::run_event);
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn outcome(document: serde_json::Value) -> EngineOutcome {
        EngineOutcome {
            exit_code: 0,
            document: Some(document),
            message: None,
            contract_error: None,
        }
    }

    #[test]
    fn interrupted_run_completes_inbox_after_successful_undo() {
        let preview_id = "0123456789abcdef0123456789abcdef";
        let interrupted = outcome(json!({
            "run_id": preview_id,
            "status": "INTERRUPTED",
            "undo_status": "NEEDS_ATTENTION"
        }));
        assert!(!terminal_inbox_outcome(&interrupted, preview_id));

        let undone = outcome(json!({
            "run_id": preview_id,
            "status": "INTERRUPTED",
            "undo_status": "SUCCEEDED"
        }));
        assert!(terminal_inbox_outcome(&undone, preview_id));
    }
}
