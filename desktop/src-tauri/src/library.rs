use std::path::PathBuf;

use engine_core::{
    inbox::InboxRequest,
    ops_runner::{self, AdminStorageAction, EngineOutcome, Specialist, StepNotice},
    run_index::{self, IndexedRun},
};
use serde_json::Value;
use tauri::{AppHandle, Emitter, State};

use crate::{local_data, write_inbox_binding, AppState};

#[tauri::command(async)]
pub fn audit_specialist(state: State<'_, AppState>, specialist: Specialist, target: Option<PathBuf>) -> Result<EngineOutcome, String> {
    let paths = state.specialist_paths(specialist)?;
    ops_runner::audit_specialist(&paths, specialist, target.as_deref()).map_err(|error| error.to_string())
}

fn contains_fixture_field(value: &Value) -> bool {
    const FIXTURE_FIELDS: [&str; 5] = ["registry_root", "git_config_file", "windowsapps_dir", "wslconfig_path", "profiles_dir"];
    match value {
        Value::Object(fields) => fields.iter().any(|(name, nested)| {
            FIXTURE_FIELDS.iter().any(|fixture| name.eq_ignore_ascii_case(fixture)) || contains_fixture_field(nested)
        }),
        Value::Array(items) => items.iter().any(contains_fixture_field),
        _ => false,
    }
}

#[tauri::command(async)]
pub fn preview_specialist_plan(state: State<'_, AppState>, specialist: Specialist, plan: Value) -> Result<EngineOutcome, String> {
    if plan.get("actions").and_then(Value::as_array).is_none() {
        return Err("Specialist plan actions must be an array.".into());
    }
    if contains_fixture_field(&plan) {
        return Err("Specialist plans cannot override operating-system paths.".into());
    }
    if serde_json::to_vec(&plan).map(|v| v.len()).unwrap_or(usize::MAX) > 1024 * 1024 {
        return Err("Specialist plan is too large.".into());
    }
    let paths = state.specialist_paths(specialist)?;
    ops_runner::preview_specialist_plan(&paths, specialist, &plan).map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn execute_specialist_plan(
    app: AppHandle,
    state: State<'_, AppState>,
    specialist: Specialist,
    preview_id: String,
    plan_sha256: String,
    confirm_permanent: bool,
) -> Result<EngineOutcome, String> {
    let paths = state.specialist_paths(specialist)?;
    let mut on_step = |notice: StepNotice| {
        let _ = app.emit("storage-step", notice);
    };
    ops_runner::execute_specialist_plan(
        &paths,
        specialist,
        &preview_id,
        &plan_sha256,
        confirm_permanent,
        &mut on_step,
    )
    .map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn query_specialist_run(state: State<'_, AppState>, specialist: Specialist, run_id: String) -> Result<EngineOutcome, String> {
    let paths = state.specialist_paths(specialist)?;
    ops_runner::query_specialist_run(&paths, specialist, &run_id).map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn undo_specialist_run(state: State<'_, AppState>, specialist: Specialist, run_id: String) -> Result<EngineOutcome, String> {
    let paths = state.specialist_paths(specialist)?;
    ops_runner::undo_specialist_run(&paths, specialist, &run_id).map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn perf_plan_from_audit(state: State<'_, AppState>, audit: Value) -> Result<EngineOutcome, String> {
    let paths = state.specialist_paths(Specialist::Perf)?;
    ops_runner::perf_plan_from_audit(&paths, &audit).map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn env_export_baseline(state: State<'_, AppState>, out_dir: Option<PathBuf>, skip_winget: bool) -> Result<Value, String> {
    let paths = state.specialist_paths(Specialist::Env)?;
    // out_dir, when supplied, must stay under the app-managed baselines root (audit D-F2).
    if let Some(candidate) = &out_dir {
        let root = local_data().join("windows-env-ops").join("baselines");
        let canonical_root = root.canonicalize().unwrap_or(root);
        let canonical_candidate = candidate.canonicalize().unwrap_or_else(|_| candidate.clone());
        if !canonical_candidate.starts_with(&canonical_root) {
            return Err("baseline output directory is outside the managed baselines root".into());
        }
    }
    let target = out_dir.unwrap_or_else(|| {
        local_data()
            .join("windows-env-ops")
            .join("baselines")
            .join(format!("baseline-{}", ops_runner::unique_token()))
    });
    ops_runner::env_export_baseline(&paths, &target, skip_winget).map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn env_compare_snapshots(state: State<'_, AppState>, before_json: PathBuf, after_json: PathBuf) -> Result<Value, String> {
    let paths = state.specialist_paths(Specialist::Env)?;
    for candidate in [&before_json, &after_json] {
        let ok = candidate.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("json"))
            && candidate.is_file()
            && !candidate.symlink_metadata().map(|m| m.file_type().is_symlink()).unwrap_or(true)
            && std::fs::metadata(candidate).map(|m| m.len() <= 4 * 1024 * 1024).unwrap_or(false);
        if !ok {
            return Err("snapshot path must be an existing regular .json file within size limits".into());
        }
    }
    ops_runner::env_compare_snapshots(&paths, &before_json, &after_json).map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn list_runs(state: State<'_, AppState>) -> Result<Vec<IndexedRun>, String> {
    let isolated = std::env::var_os("WIN_DEV_OPS_DESKTOP_HOME").map(|_| state.work_dir.as_path());
    run_index::list_runs(&local_data(), &state.storage_logs(), isolated)
        .map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn read_legacy_log(domain: String, id: String, name: String) -> Result<String, String> {
    run_index::read_legacy_log(&local_data(), &domain, &id, &name)
        .map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn quarantine_action(state: State<'_, AppState>, run_id: String, item_id: String, action: String, confirmed: bool) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    ops_runner::quarantine_action(&paths, &run_id, &item_id, &action, confirmed).map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn preview_admin_storage(state: State<'_, AppState>, action: AdminStorageAction) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    ops_runner::preview_admin_plan(&paths, action).map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn list_inbox_plans(state: State<'_, AppState>) -> Result<Vec<InboxRequest>, String> {
    state.inbox.list().map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn reject_inbox_plan(state: State<'_, AppState>, id: String) -> Result<(), String> {
    state.inbox.reject(&id).map_err(|error| error.to_string())
}

#[tauri::command(async)]
pub fn preview_inbox_plan(state: State<'_, AppState>, id: String) -> Result<EngineOutcome, String> {
    let paths = state.engine_paths()?;
    let draft = state.inbox.write_draft(&id, &paths.work_dir).map_err(|error| error.to_string())?;
    let outcome = ops_runner::preview_plan(&paths, &draft).map_err(|error| error.to_string())?;
    if outcome.exit_code == 0 && outcome.contract_error.is_none() {
        let preview_id = outcome.document.as_ref()
            .filter(|doc| doc["approvable"].as_bool() == Some(true))
            .and_then(|doc| doc["preview_id"].as_str());
        if let Some(preview_id) = preview_id {
            write_inbox_binding(&state, preview_id, &id)?;
        }
    }
    Ok(outcome)
}
