use std::fs;
use std::path::{Path, PathBuf};

use engine_core::ops_runner::{self, EnginePaths, Specialist};
use engine_core::runtime_guard;
use serde_json::json;

struct TempDir(PathBuf);

impl TempDir {
    fn new(name: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "wdo-{name}-{}",
            ops_runner::unique_token()
        ));
        fs::create_dir_all(&path).expect("create temp dir");
        Self(path)
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn repo_scripts_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../../skills")
}

fn engine_paths(temp: &TempDir) -> EnginePaths {
    let (pwsh, _) = runtime_guard::detect_pwsh().expect("PowerShell 7 is installed");
    EnginePaths {
        pwsh,
        scripts_root: repo_scripts_root(),
        work_dir: temp.path().join("work"),
        log_dir: Some(temp.path().join("logs")),
        allow_fixture_targets: false,
    }
}

#[test]
fn network_profile_save_closed_loop_and_missing_profile_guard() {
    let temp = TempDir::new("m3-net");
    let paths = engine_paths(&temp);
    let profiles_dir = temp.path().join("profiles");

    // 1. Missing profile switch must be blocked in Preview
    let missing = json!({
        "actions": [{
            "type": "switch_profile",
            "name": "does_not_exist",
            "profiles_dir": profiles_dir.display().to_string()
        }]
    });
    let blocked = ops_runner::preview_specialist_plan(&paths, Specialist::Network, &missing)
        .expect("preview missing profile");
    assert_ne!(blocked.exit_code, 0);
    assert_eq!(blocked.document.unwrap()["approvable"].as_bool(), Some(false));

    // 2. Save profile closed loop -> Preview (0 writes) -> Execute -> Query -> Undo
    let save_plan = json!({
        "actions": [{
            "type": "save_profile",
            "name": "sandbox_lab",
            "description": "M3 test profile",
            "profiles_dir": profiles_dir.display().to_string()
        }]
    });
    let preview = ops_runner::preview_specialist_plan(&paths, Specialist::Network, &save_plan)
        .expect("preview save profile");
    assert_eq!(preview.exit_code, 0, "preview failed: {:?}", preview.document);
    let target_file = profiles_dir.join("sandbox_lab.json");
    assert!(!target_file.exists(), "preview must not create profile file");

    let pdoc = preview.document.unwrap();
    let preview_id = pdoc["preview_id"].as_str().unwrap().to_string();
    let plan_sha256 = pdoc["plan_sha256"].as_str().unwrap().to_string();

    let run = ops_runner::execute_specialist_plan(
        &paths,
        Specialist::Network,
        &preview_id,
        &plan_sha256,
        false,
        &mut |_| {},
    )
    .expect("execute save profile");
    assert_eq!(run.exit_code, 0, "execute failed: {:?}", run.document);
    assert!(target_file.is_file(), "execute must save profile file");
    assert_eq!(run.document.unwrap()["status"].as_str(), Some("SUCCEEDED"));

    let queried = ops_runner::query_specialist_run(&paths, Specialist::Network, &preview_id)
        .expect("query net run");
    assert_eq!(queried.exit_code, 0);

    let undone = ops_runner::undo_specialist_run(&paths, Specialist::Network, &preview_id)
        .expect("undo save profile");
    assert_eq!(undone.exit_code, 0, "undo failed: {:?}", undone.document);
    assert_eq!(undone.document.unwrap()["undo_status"].as_str(), Some("SUCCEEDED"));
    assert!(!target_file.exists(), "undo must remove newly saved profile");
}

#[test]
fn app_boxer_sandbox_closed_loop_and_neighbor_guards() {
    let temp = TempDir::new("m3-app");
    let paths = engine_paths(&temp);

    // Build a realistic flat-installed sandbox with sibling neighbor apps
    let flat_root = temp.path().join("FlatApps");
    let resources_dir = flat_root.join("resources");
    let sibling_dir = flat_root.join("SiblingApp");
    fs::create_dir_all(&resources_dir).unwrap();
    fs::create_dir_all(&sibling_dir).unwrap();
    fs::write(flat_root.join("sample.exe"), b"fake-exe").unwrap();
    fs::write(flat_root.join("helper.dll"), b"fake-dll").unwrap();
    fs::write(resources_dir.join("config.json"), b"{\"ok\":true}").unwrap();
    fs::write(flat_root.join("OtherApp.exe"), b"neighbor-exe").unwrap();
    fs::write(sibling_dir.join("keep.txt"), b"do-not-touch").unwrap();

    // 1. Audit must exit 0 and return Tier 1
    let audit = ops_runner::audit_specialist(&paths, Specialist::Apps, Some(&flat_root))
        .expect("audit flat sandbox");
    assert_eq!(audit.exit_code, 0, "app-audit failed: {:?}", audit.message);
    assert!(audit.contract_error.is_none());
    let adoc = audit.document.unwrap();
    assert!(adoc["Tier"].as_str().unwrap().starts_with("Tier 1"));

    // 2. Protected OS folder must be blocked
    let os_plan = json!({
        "name": "bad_os",
        "sourceRoot": "C:\\Windows\\System32",
        "targetDir": temp.path().join("BadOut").display().to_string(),
        "moveFiles": ["notepad.exe"],
        "moveDirs": [],
        "protectedNeighbors": []
    });
    let os_prev = ops_runner::preview_specialist_plan(&paths, Specialist::Apps, &os_plan)
        .expect("preview protected OS");
    assert_ne!(os_prev.exit_code, 0);
    assert_eq!(os_prev.document.unwrap()["approvable"].as_bool(), Some(false));

    // 3. Neighbor collision must be blocked
    let collision_plan = json!({
        "name": "collision",
        "sourceRoot": flat_root.display().to_string(),
        "targetDir": temp.path().join("BoxedCollision").display().to_string(),
        "moveFiles": ["sample.exe", "OtherApp.exe"],
        "moveDirs": [],
        "protectedNeighbors": ["OtherApp.exe"]
    });
    let col_prev = ops_runner::preview_specialist_plan(&paths, Specialist::Apps, &collision_plan)
        .expect("preview neighbor collision");
    assert_ne!(col_prev.exit_code, 0);
    assert_eq!(col_prev.document.unwrap()["reason_code"].as_str(), Some("NEIGHBOR_COLLISION_BLOCKED"));

    // 4. Valid boxing closed loop -> Preview -> Execute (with verify-relocation) -> Undo
    let boxed_dir = flat_root.join("BoxedSample");
    let valid_plan = json!({
        "name": "BoxedSample",
        "sourceRoot": flat_root.display().to_string(),
        "targetDir": boxed_dir.display().to_string(),
        "moveFiles": ["sample.exe", "helper.dll"],
        "moveDirs": ["resources"],
        "protectedNeighbors": ["OtherApp.exe", "SiblingApp"]
    });

    let preview = ops_runner::preview_specialist_plan(&paths, Specialist::Apps, &valid_plan)
        .expect("preview valid boxing");
    assert_eq!(preview.exit_code, 0, "preview failed: {:?}", preview.document);
    assert!(!boxed_dir.exists(), "preview must not create targetDir");

    let pdoc = preview.document.unwrap();
    let preview_id = pdoc["preview_id"].as_str().unwrap().to_string();
    let plan_sha256 = pdoc["plan_sha256"].as_str().unwrap().to_string();

    let run = ops_runner::execute_specialist_plan(
        &paths,
        Specialist::Apps,
        &preview_id,
        &plan_sha256,
        false,
        &mut |_| {},
    )
    .expect("execute boxing");
    assert_eq!(run.exit_code, 0, "execute boxing failed: {:?}", run.document);
    assert_eq!(run.document.unwrap()["status"].as_str(), Some("SUCCEEDED"));

    // Verify boxed items moved, and protected neighbors untouched
    assert!(boxed_dir.join("sample.exe").is_file());
    assert!(boxed_dir.join("helper.dll").is_file());
    assert!(boxed_dir.join("resources").join("config.json").is_file());
    assert!(!flat_root.join("sample.exe").exists());
    assert!(flat_root.join("OtherApp.exe").is_file());
    assert!(sibling_dir.join("keep.txt").is_file());

    // Undo and verify exact restoration
    let undone = ops_runner::undo_specialist_run(&paths, Specialist::Apps, &preview_id)
        .expect("undo boxing");
    assert_eq!(undone.exit_code, 0, "undo boxing failed: {:?}", undone.document);
    assert_eq!(undone.document.unwrap()["undo_status"].as_str(), Some("SUCCEEDED"));
    assert!(flat_root.join("sample.exe").is_file());
    assert!(flat_root.join("helper.dll").is_file());
    assert!(resources_dir.join("config.json").is_file());
    assert!(!boxed_dir.exists(), "undo must remove emptied targetDir");
    assert!(flat_root.join("OtherApp.exe").is_file());
}

#[test]
#[cfg(windows)]
fn storage_quarantine_cache_dir_closed_loop() {
    use std::os::windows::fs::OpenOptionsExt;

    let temp = TempDir::new("storage-cache-dir");
    let paths = engine_paths(&temp);
    let local_app = PathBuf::from(std::env::var("LOCALAPPDATA").expect("LOCALAPPDATA"));
    let token = ops_runner::unique_token();
    let updater_dir = local_app.join(format!("wdo-test-{token}-updater"));
    fs::create_dir_all(updater_dir.join("pending")).expect("create updater fixture");
    fs::write(updater_dir.join("pending").join("pkg.bin"), b"updater-cache-payload").expect("write payload");

    // 1. Non-allowlisted AppData directory must be blocked
    let blocked_draft = ops_runner::write_plan_draft(
        &paths.work_dir,
        &[ops_runner::DraftAction {
            path: local_app.join("Microsoft").display().to_string(),
            disposition: "quarantine".into(),
            action_type: Some("quarantine_cache_dir".into()),
        }],
    )
    .expect("write blocked draft");
    let blocked_prev = ops_runner::preview_plan(&paths, &blocked_draft).expect("preview blocked");
    assert_ne!(blocked_prev.exit_code, 0);
    assert_eq!(blocked_prev.document.unwrap()["actions"][0]["reason_code"].as_str(), Some("PROTECTED_TARGET"));

    // 2. Allowlisted *-updater directory: Preview -> Execute -> Undo restore
    let draft = ops_runner::write_plan_draft(
        &paths.work_dir,
        &[ops_runner::DraftAction {
            path: updater_dir.display().to_string(),
            disposition: "quarantine".into(),
            action_type: Some("quarantine_cache_dir".into()),
        }],
    )
    .expect("write draft");
    let prev = ops_runner::preview_plan(&paths, &draft).expect("preview updater dir");
    assert_eq!(prev.exit_code, 0, "preview failed: {:?}", prev.document);
    let pdoc = prev.document.unwrap();
    let preview_id = pdoc["preview_id"].as_str().unwrap().to_string();
    let plan_sha256 = pdoc["plan_sha256"].as_str().unwrap().to_string();

    let run = ops_runner::execute_plan(&paths, &preview_id, &plan_sha256, false, &mut |_| {})
        .expect("execute quarantine_cache_dir");
    assert_eq!(run.exit_code, 0, "execute failed: {:?}", run.document);
    assert!(!updater_dir.exists(), "updater_dir should be moved to quarantine");

    let undone = ops_runner::undo_run(&paths, &preview_id).expect("undo quarantine_cache_dir");
    assert_eq!(undone.exit_code, 0, "undo failed: {:?}", undone.document);
    assert!(updater_dir.join("pending").join("pkg.bin").is_file(), "undo should restore directory");

    let stale = ops_runner::preview_plan(&paths, &draft).expect("preview before cache changes");
    let stale = stale.document.unwrap();
    fs::create_dir(updater_dir.join("empty-cache-bucket")).expect("new empty directory");
    let rejected = ops_runner::execute_plan(
        &paths,
        stale["preview_id"].as_str().unwrap(),
        stale["plan_sha256"].as_str().unwrap(),
        false,
        &mut |_| {},
    ).expect("reject changed directory tree");
    assert_ne!(rejected.exit_code, 0);
    assert!(updater_dir.join("empty-cache-bucket").is_dir());

    // 3. Re-quarantine and Purge cleanly via Quarantine Vault
    let prev2 = ops_runner::preview_plan(&paths, &draft).expect("preview2");
    let pdoc2 = prev2.document.unwrap();
    let id2 = pdoc2["preview_id"].as_str().unwrap().to_string();
    let sha2 = pdoc2["plan_sha256"].as_str().unwrap().to_string();
    let lock = fs::OpenOptions::new().read(true).write(true).share_mode(0)
        .open(paths.log_dir.as_ref().unwrap().join("desktop-storage-mutation.lock"))
        .expect("hold the desktop storage write lock");
    let busy = ops_runner::execute_plan(&paths, &id2, &sha2, false, &mut |_| {}).expect("storage lock result");
    assert_ne!(busy.exit_code, 0);
    assert_eq!(busy.document.unwrap()["reason_code"].as_str(), Some("RUN_ACTIVE"));
    assert!(updater_dir.is_dir());
    drop(lock);
    let run2 = ops_runner::execute_plan(&paths, &id2, &sha2, false, &mut |_| {}).expect("exec2");
    let rdoc2 = run2.document.unwrap();
    let item_id = rdoc2["quarantine_items"][0]["id"].as_str().unwrap().to_string();

    let purged = ops_runner::quarantine_action(&paths, &id2, &item_id, "Purge", true)
        .expect("purge quarantined dir");
    assert_eq!(purged.exit_code, 0, "purge failed: {:?}", purged.document);
    assert!(!updater_dir.exists());
}
