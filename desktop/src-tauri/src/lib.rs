use std::path::{Path, PathBuf};
use std::sync::{
    atomic::{AtomicBool, AtomicU64, Ordering},
    Arc, Mutex,
};
use std::time::Duration;

use engine_core::ops_runner::{
    self, AuditScope, DraftAction, EngineOutcome, EnginePaths, StepNotice,
};
use engine_core::runtime_guard::{self, RuntimeHealth};
use engine_core::telemetry::{self, LiveMetrics};
use engine_core::tree_scanner::{self, DirNode};
use engine_core::triage_history::{TriageHistory, TriageRecord};
use serde::Serialize;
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
}

impl AppState {
    fn engine_paths(&self) -> Result<EnginePaths, String> {
        let (pwsh, _) =
            runtime_guard::detect_pwsh().ok_or_else(|| runtime_guard::INSTALL_HINT.to_string())?;
        Ok(EnginePaths {
            pwsh,
            scripts_root: self.scripts_root.clone(),
            work_dir: self.work_dir.clone(),
            log_dir: std::env::var_os("WIN_DEV_OPS_DESKTOP_HOME")
                .map(|_| self.work_dir.join("storage-logs")),
        })
    }
}

fn resolve_scripts_root() -> PathBuf {
    if let Ok(value) = std::env::var("WIN_DEV_OPS_SKILLS_ROOT") {
        return PathBuf::from(value);
    }
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../skills")
}

fn resolve_work_dir() -> PathBuf {
    if let Ok(value) = std::env::var("WIN_DEV_OPS_DESKTOP_HOME") {
        return PathBuf::from(value);
    }
    let base = std::env::var("LOCALAPPDATA")
        .unwrap_or_else(|_| std::env::temp_dir().display().to_string());
    PathBuf::from(base).join("win-dev-ops").join("desktop")
}

fn resolve_history_dir(work_dir: &Path) -> PathBuf {
    if std::env::var_os("WIN_DEV_OPS_DESKTOP_HOME").is_some() {
        return work_dir.join("triage-history");
    }
    work_dir.with_file_name("triage-history")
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
    ops_runner::preview_plan(&paths, Path::new(&draft_path)).map_err(|error| error.to_string())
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
    let mut on_step = |notice: StepNotice| {
        let _ = app.emit("storage-step", notice);
    };
    ops_runner::execute_plan(
        &paths,
        &preview_id,
        &plan_sha256,
        confirm_permanent,
        &mut on_step,
    )
    .map_err(|error| error.to_string())
}

#[tauri::command(async)]
fn query_run(state: State<'_, AppState>, run_id: String) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    ops_runner::query_run(&paths, &run_id).map_err(|error| error.to_string())
}

#[tauri::command(async)]
fn undo_run(state: State<'_, AppState>, run_id: String) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    ops_runner::undo_run(&paths, &run_id).map_err(|error| error.to_string())
}

pub fn run() {
    let work_dir = resolve_work_dir();
    tauri::Builder::default()
        .manage(AppState {
            scripts_root: resolve_scripts_root(),
            history: TriageHistory::new(resolve_history_dir(&work_dir)),
            work_dir,
            metrics_subscription: AtomicU64::new(0),
            directory_scan: Mutex::new(None),
        })
        .invoke_handler(tauri::generate_handler![
            check_environment,
            run_triage,
            list_triage_history,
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
        .run(tauri::generate_context!())
        .expect("failed to run the Win Dev Ops desktop application");
}
