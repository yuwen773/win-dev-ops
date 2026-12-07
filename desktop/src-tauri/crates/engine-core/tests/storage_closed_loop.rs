use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use engine_core::contracts::{self, ContractError};
use engine_core::ops_runner::{self, AdminStorageAction, AuditScope, DraftAction, EnginePaths, StepNotice};
use engine_core::runtime_guard;
use serde_json::{json, Value};

const PAYLOAD: &str = "fixture payload";

#[cfg(windows)]
#[test]
fn storage_run_observation_and_undo_resume() {
    use std::os::windows::fs::OpenOptionsExt;

    let workspace = Workspace::create();
    let paths = engine_paths(&workspace);
    assert_not_elevated(&paths.pwsh);
    let sources: Vec<_> = (0..3).map(|i| workspace.root.join(format!("item-{i}.txt"))).collect();
    let actions: Vec<_> = sources.iter().map(|path| {
        fs::write(path, PAYLOAD).unwrap();
        DraftAction { path: path.display().to_string(), disposition: "quarantine".into(), action_type: None }
    }).collect();
    let draft = ops_runner::write_plan_draft(&paths.work_dir, &actions).unwrap();
    let preview = ops_runner::preview_plan(&paths, &draft).unwrap().document.unwrap();
    let id = preview["preview_id"].as_str().unwrap();
    let hash = preview["plan_sha256"].as_str().unwrap();
    let run = ops_runner::execute_plan(&paths, id, hash, false, &mut |_| {}).unwrap();
    assert_eq!(run.exit_code, 0, "{:?}", run.document);
    let mut record = run.document.unwrap();
    let held: Vec<_> = record["quarantine_items"].as_array().unwrap().iter()
        .map(|item| PathBuf::from(item["quarantine_path"].as_str().unwrap())).collect();
    let run_dir = workspace.logs().join("desktop-runs").join(id);
    let manifest = run_dir.join("run-manifest.json");
    let run_lock = workspace.logs().join("desktop-previews").join(id).join("run.lock");
    assert_eq!(read_json(&run_dir.join("approval.json"))["plan_sha256"], hash);
    let duplicate = ops_runner::execute_plan(&paths, id, hash, false, &mut |_| {}).unwrap();
    assert_eq!(duplicate.document.unwrap()["reason_code"], "ALREADY_SUBMITTED");

    // APPLIED is durable only while the exact held object remains available for undo.
    let held_missing = held[0].with_extension("missing");
    fs::rename(&held[0], &held_missing).unwrap();
    let missing = ops_runner::query_run(&paths, id).unwrap().document.unwrap();
    assert_eq!(missing["observation"], "NEEDS_VERIFICATION");
    assert_eq!(missing["rollback"]["availability"], "unknown");
    fs::rename(&held_missing, &held[0]).unwrap();

    fs::write(&held[0], "tampered quarantine").unwrap();
    let changed = ops_runner::query_run(&paths, id).unwrap().document.unwrap();
    assert_eq!(changed["observation"], "NEEDS_VERIFICATION");
    assert_eq!(changed["rollback"]["availability"], "unknown");
    fs::write(&held[0], PAYLOAD).unwrap();
    assert_eq!(
        ops_runner::query_run(&paths, id).unwrap().document.unwrap()["rollback"]["availability"],
        "full"
    );

    let approval_path = run_dir.join("approval.json");
    let approval = fs::read(&approval_path).unwrap();
    fs::write(&approval_path, b"{not-json").unwrap();
    let unreadable = ops_runner::query_run(&paths, id).unwrap().document.unwrap();
    assert_eq!(unreadable["observation"], "NEEDS_VERIFICATION");
    assert_eq!(unreadable["rollback"]["availability"], "unknown");
    let refused = ops_runner::undo_run(&paths, id).unwrap();
    assert_ne!(refused.exit_code, 0);
    let refused = refused.document.unwrap();
    assert_eq!(refused["observation"], "NEEDS_VERIFICATION");
    assert_eq!(refused["rollback"]["availability"], "unknown");
    fs::write(&approval_path, approval).unwrap();

    // Recreate the durable checkpoint immediately after the final same-volume move.
    record["status"] = json!("RUNNING");
    record["phases"][0]["status"] = json!("RUNNING");
    record["steps"][2]["status"] = json!("PREPARED");
    record["quarantine_items"][2]["state"] = json!("prepared");
    let checkpoint = serde_json::to_vec(&record).unwrap();
    fs::write(&manifest, &checkpoint).unwrap();

    let writer = fs::OpenOptions::new().read(true).write(true).share_mode(0).open(&run_lock).unwrap();
    let active = ops_runner::query_run(&paths, id).unwrap().document.unwrap();
    assert_eq!(active["status"], "RUNNING");
    assert_eq!(active["observation"], "ACTIVE");
    drop(writer);
    let saved_lock = run_lock.with_extension("saved");
    fs::rename(&run_lock, &saved_lock).unwrap();
    let unknown = ops_runner::query_run(&paths, id).unwrap().document.unwrap();
    assert_eq!(unknown["observation"], "NEEDS_VERIFICATION");
    assert_eq!(unknown["rollback"]["availability"], "unknown");
    fs::rename(&saved_lock, &run_lock).unwrap();

    let view = ops_runner::query_run(&paths, id).unwrap().document.unwrap();
    assert_eq!(view["status"], "INTERRUPTED");
    assert_eq!(view["steps"][2]["status"], "APPLIED");
    assert_eq!(view["rollback"]["availability"], "full");
    assert_eq!(fs::read(&manifest).unwrap(), checkpoint);
    fs::write(&sources[2], "external conflict").unwrap();
    let drift = ops_runner::query_run(&paths, id).unwrap().document.unwrap();
    assert_eq!(drift["observation"], "NEEDS_VERIFICATION");
    assert_eq!(drift["rollback"]["availability"], "unknown");
    assert_eq!(fs::read(&manifest).unwrap(), checkpoint);
    let unresolved = ops_runner::undo_run(&paths, id).unwrap();
    assert_ne!(unresolved.exit_code, 0);
    assert!(held.iter().all(|path| path.exists()));
    assert_eq!(fs::read(&manifest).unwrap(), checkpoint);
    fs::remove_file(&sources[2]).unwrap();

    // Resume a restore that moved the last file before its UNDONE record was written.
    record["steps"][2]["status"] = json!("UNDO_PREPARED");
    record["quarantine_items"][2]["state"] = json!("held");
    record["undo_status"] = json!("RUNNING");
    fs::rename(&held[2], &sources[2]).unwrap();
    fs::write(&manifest, serde_json::to_vec(&record).unwrap()).unwrap();
    fs::write(&sources[1], "external conflict").unwrap();
    let conflict = ops_runner::undo_run(&paths, id).unwrap();
    assert_ne!(conflict.exit_code, 0);
    let conflict = conflict.document.unwrap();
    assert_eq!(conflict["steps"][2]["status"], "UNDONE");
    assert_eq!(conflict["steps"][1]["status"], "UNDO_CONFLICT");
    assert_eq!(conflict["steps"][0]["status"], "APPLIED");
    assert!(!sources[0].exists());
    assert_eq!(fs::read_to_string(&sources[1]).unwrap(), "external conflict");
    fs::remove_file(&sources[1]).unwrap();
    let resumed = ops_runner::undo_run(&paths, id).unwrap();
    assert_eq!(resumed.exit_code, 0, "{:?}", resumed.document);
    assert!(sources.iter().all(|path| fs::read_to_string(path).unwrap() == PAYLOAD));
    assert!(held.iter().all(|path| !path.exists()));

    let preview = ops_runner::preview_plan(&paths, &draft).unwrap().document.unwrap();
    let id = preview["preview_id"].as_str().unwrap();
    let hash = preview["plan_sha256"].as_str().unwrap();
    let mut legacy = ops_runner::execute_plan(&paths, id, hash, false, &mut |_| {}).unwrap().document.unwrap();
    legacy.as_object_mut().unwrap().remove("desktop_run_version");
    let run_dir = workspace.logs().join("desktop-runs").join(id);
    let manifest = run_dir.join("run-manifest.json");
    let preview_dir = workspace.logs().join("desktop-previews").join(id);
    fs::remove_file(run_dir.join("approval.json")).unwrap();
    fs::rename(preview_dir.join("run.lock"), preview_dir.join("approval.lock")).unwrap();
    fs::write(run_dir.join("run-manifest.json"), serde_json::to_vec(&legacy).unwrap()).unwrap();
    assert_eq!(ops_runner::query_run(&paths, id).unwrap().document.unwrap()["rollback"]["availability"], "full");
    let restored = ops_runner::undo_run(&paths, id).unwrap();
    assert_eq!(restored.exit_code, 0, "{:?}", restored.document);
    assert!(sources.iter().all(|path| fs::read_to_string(path).unwrap() == PAYLOAD));

    let intact = fs::read(&manifest).unwrap();
    let mut mismatched: Value = serde_json::from_slice(&intact).unwrap();
    mismatched["domain"] = json!("perf");
    fs::write(&manifest, serde_json::to_vec(&mismatched).unwrap()).unwrap();
    let mismatched = ops_runner::query_run(&paths, id).unwrap().document.unwrap();
    assert_eq!(mismatched["observation"], "NEEDS_VERIFICATION");
    assert_eq!(mismatched["rollback"]["availability"], "unknown");

    let mut future_state: Value = serde_json::from_slice(&intact).unwrap();
    future_state["steps"][0]["status"] = json!("FUTURE_STATE");
    let future_checkpoint = serde_json::to_vec(&future_state).unwrap();
    fs::write(&manifest, &future_checkpoint).unwrap();
    let future = ops_runner::query_run(&paths, id).unwrap().document.unwrap();
    assert_eq!(future["observation"], "NEEDS_VERIFICATION");
    assert_eq!(future["rollback"]["availability"], "unknown");
    assert_eq!(fs::read(&manifest).unwrap(), future_checkpoint);

    fs::write(&manifest, b"{not-json").unwrap();
    let corrupt = ops_runner::query_run(&paths, id).unwrap();
    assert_eq!(corrupt.exit_code, 0, "{:?}", corrupt.message);
    let corrupt = corrupt.document.unwrap();
    assert_eq!(corrupt["observation"], "NEEDS_VERIFICATION");
    assert_eq!(corrupt["rollback"]["availability"], "unknown");
}

#[test]
fn admin_preview_is_read_only_and_invalid_approval_never_reaches_uac() {
    let workspace = Workspace::create();
    let paths = engine_paths(&workspace);
    let input = AdminStorageAction::SetPagefile { initial_mb: 4096, maximum_mb: 8192 };
    let result = ops_runner::preview_admin_plan(&paths, input).unwrap();
    assert_eq!(result.exit_code, 0, "{:?}", result.message);
    let preview = result.document.unwrap();
    assert_eq!(preview["actions"][0]["scope"], "admin");
    assert_eq!(preview["actions"][0]["after"]["pending_reboot"], true);
    assert!(!workspace.logs().join("desktop-runs").exists());
    let id = preview["preview_id"].as_str().unwrap();
    let rejected = ops_runner::execute_plan(&paths, id, &"0".repeat(64), false, &mut |_| {}).unwrap();
    assert_ne!(rejected.exit_code, 0);
    assert_eq!(rejected.document.unwrap()["status"], "REJECTED");
    assert!(!workspace.logs().join("desktop-runs").exists());
}

#[cfg(windows)]
#[test]
fn admin_execute_waits_for_the_domain_mutation_lock() {
    use std::os::windows::fs::OpenOptionsExt;

    let workspace = Workspace::create();
    let paths = engine_paths(&workspace);
    let preview = ops_runner::preview_admin_plan(
        &paths,
        AdminStorageAction::SetPagefile {
            initial_mb: 4096,
            maximum_mb: 8192,
        },
    ).unwrap().document.unwrap();
    let id = preview["preview_id"].as_str().unwrap();
    let hash = preview["plan_sha256"].as_str().unwrap();
    fs::create_dir_all(workspace.logs()).unwrap();
    let writer = fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .share_mode(0)
        .open(workspace.logs().join("desktop-storage-mutation.lock"))
        .unwrap();

    let outcome = ops_runner::execute_plan(&paths, id, hash, false, &mut |_| {}).unwrap();
    assert_ne!(outcome.exit_code, 0);
    assert_eq!(outcome.document.unwrap()["reason_code"], "RUN_ACTIVE");
    assert!(!workspace.logs().join("desktop-previews").join(id).join("approval.lock").exists());
    assert!(!workspace.logs().join("desktop-runs").join(id).exists());
    drop(writer);
}

#[test]
fn quarantine_requires_confirmation_and_retains_items_on_restore_conflict() {
    let workspace = Workspace::create();
    let paths = engine_paths(&workspace);
    assert_not_elevated(&paths.pwsh);
    fs::write(workspace.target(), PAYLOAD).unwrap();
    let draft = ops_runner::write_plan_draft(&paths.work_dir, &[DraftAction {
        path: workspace.target().display().to_string(),
        disposition: "quarantine".to_string(),
        action_type: None,
    }]).unwrap();
    let preview = ops_runner::preview_plan(&paths, &draft).unwrap().document.unwrap();
    let id = preview["preview_id"].as_str().unwrap();
    let hash = preview["plan_sha256"].as_str().unwrap();
    let run = ops_runner::execute_plan(&paths, id, hash, false, &mut |_| {}).unwrap().document.unwrap();
    let item = run["quarantine_items"][0]["id"].as_str().unwrap();
    let held = PathBuf::from(run["quarantine_items"][0]["quarantine_path"].as_str().unwrap());

    let unconfirmed = ops_runner::quarantine_action(&paths, id, item, "Purge", false).unwrap();
    assert_ne!(unconfirmed.exit_code, 0);
    assert!(held.exists());

    fs::write(workspace.target(), "new target").unwrap();
    let conflict = ops_runner::quarantine_action(&paths, id, item, "Restore", true).unwrap();
    assert_ne!(conflict.exit_code, 0);
    assert_eq!(conflict.document.unwrap()["last_quarantine_action"]["reason_code"], "RESTORE_TARGET_OCCUPIED");
    assert_eq!(fs::read_to_string(&held).unwrap(), PAYLOAD);
    assert_eq!(fs::read_to_string(workspace.target()).unwrap(), "new target");

    let purge = ops_runner::quarantine_action(&paths, id, item, "Purge", true).unwrap();
    assert_eq!(purge.exit_code, 0, "{:?}", purge.document);
    let purged = purge.document.unwrap();
    assert_eq!(purged["quarantine_items"][0]["state"], "purged");
    assert_eq!(purged["rollback"]["availability"], "none");
    assert_eq!(purged["summary"]["quarantined_bytes"], 0);
    assert_eq!(purged["summary"]["purged_item_bytes"], PAYLOAD.len());
    assert!(!held.exists());
    assert_eq!(fs::read_to_string(workspace.target()).unwrap(), "new target");
}

#[cfg(windows)]
#[test]
fn item_restore_obeys_lifo_and_keeps_later_quarantine_items() {
    let workspace = Workspace::create();
    let paths = engine_paths(&workspace);
    assert_not_elevated(&paths.pwsh);
    let sources: Vec<_> = (0..3).map(|index| workspace.root.join(format!("lifo-{index}.txt"))).collect();
    let actions: Vec<_> = sources.iter().map(|path| {
        fs::write(path, PAYLOAD).unwrap();
        DraftAction {
            path: path.display().to_string(),
            disposition: "quarantine".into(),
            action_type: None,
        }
    }).collect();
    let draft = ops_runner::write_plan_draft(&paths.work_dir, &actions).unwrap();
    let preview = ops_runner::preview_plan(&paths, &draft).unwrap().document.unwrap();
    let id = preview["preview_id"].as_str().unwrap();
    let hash = preview["plan_sha256"].as_str().unwrap();
    let run = ops_runner::execute_plan(&paths, id, hash, false, &mut |_| {}).unwrap().document.unwrap();
    let first_item = run["quarantine_items"][0]["id"].as_str().unwrap();
    let held: Vec<_> = run["quarantine_items"].as_array().unwrap().iter()
        .map(|item| PathBuf::from(item["quarantine_path"].as_str().unwrap()))
        .collect();

    let rejected = ops_runner::quarantine_action(&paths, id, first_item, "Restore", true).unwrap();
    assert_ne!(rejected.exit_code, 0);
    assert_eq!(
        rejected.document.unwrap()["last_quarantine_action"]["reason_code"],
        "UNDO_ORDER_VIOLATION"
    );
    assert!(sources.iter().all(|path| !path.exists()));
    assert!(held.iter().all(|path| path.exists()));
}

#[cfg(windows)]
#[test]
fn interrupted_cache_directory_purge_can_resume_without_losing_item_state() {
    use std::os::windows::fs::OpenOptionsExt;

    let workspace = Workspace::create();
    let paths = engine_paths(&workspace);
    assert_not_elevated(&paths.pwsh);
    let cache = PathBuf::from(std::env::var("LOCALAPPDATA").unwrap())
        .join("Temp")
        .join(format!("wdo-purge-{}", ops_runner::unique_token()));
    fs::create_dir_all(&cache).unwrap();
    fs::write(cache.join("locked.txt"), vec![b'x'; 64]).unwrap();
    fs::write(cache.join("other.txt"), vec![b'y'; 128]).unwrap();
    let draft = ops_runner::write_plan_draft(
        &paths.work_dir,
        &[DraftAction {
            path: cache.display().to_string(),
            disposition: "quarantine".into(),
            action_type: Some("quarantine_cache_dir".into()),
        }],
    ).unwrap();
    let preview = ops_runner::preview_plan(&paths, &draft).unwrap().document.unwrap();
    let id = preview["preview_id"].as_str().unwrap();
    let hash = preview["plan_sha256"].as_str().unwrap();
    let run = ops_runner::execute_plan(&paths, id, hash, false, &mut |_| {}).unwrap().document.unwrap();
    let item = run["quarantine_items"][0]["id"].as_str().unwrap();
    let held = PathBuf::from(run["quarantine_items"][0]["quarantine_path"].as_str().unwrap());
    let locked = fs::OpenOptions::new()
        .read(true)
        .share_mode(1)
        .open(held.join("locked.txt"))
        .unwrap();

    let interrupted = ops_runner::quarantine_action(&paths, id, item, "Purge", true).unwrap();
    assert_ne!(interrupted.exit_code, 0);
    let interrupted = interrupted.document.unwrap();
    assert_eq!(interrupted["quarantine_items"][0]["state"], "purge_interrupted");
    assert_eq!(interrupted["steps"][0]["status"], "IRREVERSIBLE_STARTED");
    assert!(held.exists());
    let observed = ops_runner::query_run(&paths, id).unwrap().document.unwrap();
    let residual = observed["quarantine_items"][0]["residual_size_bytes"].as_u64().unwrap();
    let purged = observed["quarantine_items"][0]["purged_bytes"].as_u64().unwrap();
    assert_eq!(residual + purged, 192);
    assert_eq!(observed["summary"]["quarantined_bytes"], residual);
    assert_eq!(observed["summary"]["purged_item_bytes"], purged);

    fs::write(held.join("unexpected.txt"), b"must survive").unwrap();
    let blocked = ops_runner::quarantine_action(&paths, id, item, "Purge", true).unwrap();
    assert_ne!(blocked.exit_code, 0);
    assert_eq!(
        blocked.document.unwrap()["last_quarantine_action"]["reason_code"],
        "QUARANTINE_CHANGED"
    );
    assert_eq!(fs::read(held.join("unexpected.txt")).unwrap(), b"must survive");
    fs::remove_file(held.join("unexpected.txt")).unwrap();

    drop(locked);
    let resumed = ops_runner::quarantine_action(&paths, id, item, "Purge", true).unwrap();
    assert_eq!(resumed.exit_code, 0, "{:?}", resumed.document);
    let resumed = resumed.document.unwrap();
    assert_eq!(resumed["quarantine_items"][0]["state"], "purged");
    assert_eq!(resumed["steps"][0]["status"], "IRREVERSIBLE");
    assert_eq!(resumed["summary"]["quarantined_bytes"], 0);
    assert_eq!(resumed["summary"]["purged_item_bytes"], 192);
    assert!(!held.exists());
}

#[test]
fn completed_directory_purge_crash_reconciles_full_item_bytes() {
    let workspace = Workspace::create();
    let paths = engine_paths(&workspace);
    assert_not_elevated(&paths.pwsh);
    let cache = PathBuf::from(std::env::var("LOCALAPPDATA").unwrap())
        .join("Temp")
        .join(format!("wdo-purge-finalize-{}", ops_runner::unique_token()));
    fs::create_dir_all(&cache).unwrap();
    fs::write(cache.join("payload.bin"), vec![b'x'; 192]).unwrap();
    let draft = ops_runner::write_plan_draft(
        &paths.work_dir,
        &[DraftAction {
            path: cache.display().to_string(),
            disposition: "quarantine".into(),
            action_type: Some("quarantine_cache_dir".into()),
        }],
    ).unwrap();
    let preview = ops_runner::preview_plan(&paths, &draft).unwrap().document.unwrap();
    let id = preview["preview_id"].as_str().unwrap();
    let hash = preview["plan_sha256"].as_str().unwrap();
    let run = ops_runner::execute_plan(&paths, id, hash, false, &mut |_| {}).unwrap().document.unwrap();
    let item = run["quarantine_items"][0]["id"].as_str().unwrap();
    let held = PathBuf::from(run["quarantine_items"][0]["quarantine_path"].as_str().unwrap());
    let manifest = workspace.logs().join("desktop-runs").join(id).join("run-manifest.json");
    let mut checkpoint: Value = serde_json::from_slice(&fs::read(&manifest).unwrap()).unwrap();
    checkpoint["steps"][0]["status"] = json!("IRREVERSIBLE_STARTED");
    checkpoint["quarantine_items"][0]["state"] = json!("purge_interrupted");
    checkpoint["quarantine_items"][0]["purged_bytes"] = json!(0);
    checkpoint["quarantine_items"][0]["residual_size_bytes"] = json!(192);
    let identity = checkpoint["quarantine_items"][0]["identity"].clone();
    let sha256 = checkpoint["quarantine_items"][0]["sha256"].clone();
    checkpoint["quarantine_items"][0]["purge_identity"] = identity.clone();
    checkpoint["quarantine_items"][0]["purge_inventory"] = json!([
        {
            "relative_path": "payload.bin",
            "kind": "file",
            "size_bytes": 192,
            "sha256": sha256,
            "identity": identity,
        }
    ]);
    fs::write(&manifest, serde_json::to_vec(&checkpoint).unwrap()).unwrap();
    fs::remove_dir_all(&held).unwrap();

    let resumed = ops_runner::quarantine_action(&paths, id, item, "Purge", true).unwrap();
    assert_eq!(resumed.exit_code, 0, "{:?}", resumed.document);
    let resumed = resumed.document.unwrap();
    assert_eq!(resumed["quarantine_items"][0]["state"], "purged");
    assert_eq!(resumed["summary"]["quarantined_bytes"], 0);
    assert_eq!(resumed["summary"]["purged_item_bytes"], 192);
    assert!(!held.exists());
}

struct Workspace {
    root: PathBuf,
}

impl Workspace {
    fn create() -> Self {
        let profile = std::env::var("USERPROFILE").expect("USERPROFILE");
        let root = PathBuf::from(profile).join(format!("WinDevOps-engine-test-{}", ops_runner::unique_token()));
        fs::create_dir_all(root.join("journal")).expect("create journal directory");
        fs::create_dir_all(root.join("results")).expect("create results directory");
        Self { root }
    }

    fn target(&self) -> PathBuf {
        self.root.join("sample.txt")
    }

    fn logs(&self) -> PathBuf {
        self.root.join("journal")
    }

    fn work_dir(&self) -> PathBuf {
        self.root.join("results")
    }
}

impl Drop for Workspace {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.root);
    }
}

fn scripts_root() -> PathBuf {
    if let Ok(value) = std::env::var("WIN_DEV_OPS_SKILLS_ROOT") {
        return PathBuf::from(value);
    }
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../../skills")
}

fn engine_paths(workspace: &Workspace) -> EnginePaths {
    let (pwsh, _) = runtime_guard::detect_pwsh().expect("PowerShell 7 must be available");
    EnginePaths {
        pwsh,
        scripts_root: scripts_root(),
        work_dir: workspace.work_dir(),
        log_dir: Some(workspace.logs()),
        allow_fixture_targets: false,
    }
}

fn assert_not_elevated(pwsh: &Path) {
    let output = Command::new(pwsh)
        .args([
            "-NoLogo",
            "-NoProfile",
            "-Command",
            "([Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)",
        ])
        .output()
        .expect("probe elevation");
    let elevated = String::from_utf8_lossy(&output.stdout)
        .trim()
        .eq_ignore_ascii_case("true");
    assert!(!elevated, "run this gate from a non-elevated session");
}

fn read_json(path: &Path) -> Value {
    serde_json::from_slice(&fs::read(path).unwrap_or_else(|error| panic!("read {}: {error}", path.display())))
        .expect("fixture is valid JSON")
}

#[test]
fn controlled_fixtures_match_the_contract_validators() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../../tests/contracts/fixtures");
    let preview_success = read_json(&root.join("preview-success.json"));
    assert!(contracts::validate_preview(&preview_success).is_ok());
    let preview_rejected = read_json(&root.join("preview-rejected.json"));
    assert!(contracts::validate_preview(&preview_rejected).is_ok());
    let run = read_json(&root.join("run-uac-cancelled-after-user.json"));
    assert!(contracts::validate_run(&run).is_ok());
    let unknown = read_json(&root.join("run-unknown-version.json"));
    assert_eq!(
        contracts::validate_run(&unknown),
        Err(ContractError::UnsupportedVersion {
            expected: 1,
            found: 99
        })
    );
    let triage = read_json(&root.join("preview-success.json"));
    assert!(matches!(
        contracts::validate_triage(&triage),
        Err(ContractError::UnsupportedVersion { expected: 2, found: 1 })
    ));
}

#[test]
fn plan_drafts_reject_empty_actions_and_unknown_dispositions() {
    let workspace = Workspace::create();
    let empty = ops_runner::write_plan_draft(&workspace.work_dir(), &[]);
    assert!(matches!(empty, Err(ops_runner::EngineError::Contract(_))));
    let unknown = ops_runner::write_plan_draft(
        &workspace.work_dir(),
        &[DraftAction {
            path: workspace.target().display().to_string(),
            disposition: "recycle".to_string(),
            action_type: None,
        }],
    );
    assert!(matches!(unknown, Err(ops_runner::EngineError::Contract(_))));
}

#[test]
fn protected_targets_stay_blocked() {
    let workspace = Workspace::create();
    let paths = engine_paths(&workspace);
    assert_not_elevated(&paths.pwsh);
    let windows = std::env::var("WINDIR").unwrap_or_else(|_| "C:\\Windows".to_string());
    let protected = PathBuf::from(windows).join("System32").join("notepad.exe");
    let draft = ops_runner::write_plan_draft(
        &paths.work_dir,
        &[DraftAction {
            path: protected.display().to_string(),
            disposition: "quarantine".to_string(),
            action_type: None,
        }],
    )
    .expect("write draft");

    let preview = ops_runner::preview_plan(&paths, &draft).expect("preview");
    assert_eq!(preview.exit_code, 2, "{:?}", preview.message);
    let document = preview.document.expect("preview document");
    contracts::validate_preview(&document).expect("preview contract");
    assert_eq!(document["approvable"], json!(false));
    assert_eq!(document["actions"][0]["status"], "BLOCKED");
    assert!(protected.is_file(), "the protected target must survive");
}

#[test]
fn storage_closed_loop_uses_the_real_engine() {
    let workspace = Workspace::create();
    let paths = engine_paths(&workspace);
    assert_not_elevated(&paths.pwsh);
    fs::write(workspace.target(), PAYLOAD).expect("write target");

    let triage = ops_runner::run_triage(&paths).expect("run triage");
    assert_eq!(triage.exit_code, 0, "{:?}", triage.message);
    let triage_document = triage.document.expect("triage document");
    contracts::validate_triage(&triage_document).expect("triage contract");
    assert_eq!(triage_document["pillars"].as_array().map(Vec::len), Some(5));

    let system_drive = std::env::var("SystemDrive").unwrap_or_else(|_| "C:".to_string());
    let audit = ops_runner::run_storage_audit(
        &paths,
        &AuditScope {
            drives: vec![system_drive.trim_end_matches(':').to_string()],
            code_roots: vec![workspace.root.display().to_string()],
        },
    )
    .expect("run audit");
    assert_eq!(audit.exit_code, 0, "{:?}", audit.message);
    let audit_document = audit.document.expect("audit document");
    contracts::validate_audit(&audit_document).expect("audit contract");
    assert!(
        audit_document["volumes"]
            .as_array()
            .is_some_and(|volumes| !volumes.is_empty()),
        "expected at least one volume"
    );

    let draft = ops_runner::write_plan_draft(
        &paths.work_dir,
        &[DraftAction {
            path: workspace.target().display().to_string(),
            disposition: "quarantine".to_string(),
            action_type: None,
        }],
    )
    .expect("write draft");
    contracts::validate_plan_draft(&read_json(&draft)).expect("draft contract");

    let preview = ops_runner::preview_plan(&paths, &draft).expect("preview");
    assert_eq!(preview.exit_code, 0, "{:?}", preview.message);
    let preview_document = preview.document.expect("preview document");
    contracts::validate_preview(&preview_document).expect("preview contract");
    assert_eq!(preview_document["approvable"], json!(true));
    assert_eq!(fs::read_to_string(workspace.target()).expect("target intact"), PAYLOAD);

    let preview_id = preview_document["preview_id"].as_str().expect("preview id").to_string();
    let plan_sha256 = preview_document["plan_sha256"].as_str().expect("plan hash").to_string();

    let mut notices: Vec<StepNotice> = Vec::new();
    let applied = ops_runner::execute_plan(&paths, &preview_id, &plan_sha256, false, &mut |notice| {
        notices.push(notice);
    })
    .expect("execute");
    assert_eq!(applied.exit_code, 0, "{:?}", applied.message);
    let run_document = applied.document.expect("run document");
    contracts::validate_run(&run_document).expect("run contract");
    assert_eq!(run_document["status"], "SUCCEEDED");
    assert_eq!(run_document["rollback"]["availability"], "full");
    assert!(!workspace.target().exists(), "the target must be quarantined");
    let quarantine_path = run_document["quarantine_items"][0]["quarantine_path"]
        .as_str()
        .expect("quarantine path");
    assert_eq!(fs::read_to_string(quarantine_path).expect("quarantined content"), PAYLOAD);
    assert!(
        notices.iter().any(|notice| notice.status == "APPLIED"),
        "expected a step notice"
    );

    let run_id = run_document["run_id"].as_str().expect("run id").to_string();
    let manifest = workspace
        .logs()
        .join("desktop-runs")
        .join(&run_id)
        .join("run-manifest.json");
    contracts::validate_run(&read_json(&manifest)).expect("manifest contract");

    let queried = ops_runner::query_run(&paths, &run_id).expect("query");
    assert_eq!(queried.exit_code, 0, "{:?}", queried.message);
    assert_eq!(queried.document.expect("query document")["status"], "SUCCEEDED");

    let undone = ops_runner::undo_run(&paths, &run_id).expect("undo");
    assert_eq!(undone.exit_code, 0, "{:?}", undone.message);
    let undone_document = undone.document.expect("undo document");
    contracts::validate_run(&undone_document).expect("undo contract");
    assert_eq!(undone_document["undo_status"], "SUCCEEDED");
    assert_eq!(undone_document["rollback"]["availability"], "none");
    assert_eq!(fs::read_to_string(workspace.target()).expect("restored target"), PAYLOAD);
}
