use std::path::{Path, PathBuf};

use engine_core::ops_runner::{self, AuditScope, DraftAction, EngineOutcome, EnginePaths, StepNotice};
use engine_core::runtime_guard::{self, RuntimeHealth};
use tauri::{AppHandle, Emitter, State};

pub struct AppState {
    scripts_root: PathBuf,
    work_dir: PathBuf,
}

impl AppState {
    fn engine_paths(&self) -> Result<EnginePaths, String> {
        let (pwsh, _) = runtime_guard::detect_pwsh().ok_or_else(|| runtime_guard::INSTALL_HINT.to_string())?;
        Ok(EnginePaths {
            pwsh,
            scripts_root: self.scripts_root.clone(),
            work_dir: self.work_dir.clone(),
            log_dir: None,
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
    let base = std::env::var("LOCALAPPDATA").unwrap_or_else(|_| std::env::temp_dir().display().to_string());
    PathBuf::from(base).join("win-dev-ops").join("desktop")
}

#[tauri::command]
fn check_environment(state: State<'_, AppState>) -> RuntimeHealth {
    runtime_guard::check_environment(&state.scripts_root)
}

#[tauri::command(async)]
fn run_triage(state: State<'_, AppState>) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    ops_runner::run_triage(&paths).map_err(|error| error.to_string())
}

#[tauri::command(async)]
fn run_storage_audit(state: State<'_, AppState>) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    ops_runner::run_storage_audit(&paths, &AuditScope::default()).map_err(|error| error.to_string())
}

#[tauri::command]
fn create_plan_draft(state: State<'_, AppState>, actions: Vec<DraftAction>) -> Result<String, String> {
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
    ops_runner::execute_plan(&paths, &preview_id, &plan_sha256, confirm_permanent, &mut on_step)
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
    tauri::Builder::default()
        .manage(AppState {
            scripts_root: resolve_scripts_root(),
            work_dir: resolve_work_dir(),
        })
        .invoke_handler(tauri::generate_handler![
            check_environment,
            run_triage,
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
