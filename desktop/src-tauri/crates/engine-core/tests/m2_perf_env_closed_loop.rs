use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use engine_core::ops_runner::{
    self, EnginePaths, Specialist,
};
use engine_core::runtime_guard;
use serde_json::json;

#[cfg(windows)]
#[test]
fn perf_run_observation_and_undo_resume() {
    use std::os::windows::fs::OpenOptionsExt;

    let temp = TempDir::new("perf-recovery");
    let paths = engine_paths(&temp);
    let sources: Vec<_> = (0..3).map(|i| temp.path().join(format!("case-{i}.wslconfig"))).collect();
    let new = "[wsl2]\nmemory=4GB\n";
    let old = "[wsl2]\nmemory=2GB\n";
    let actions: Vec<_> = sources.iter().map(|path| {
        fs::write(path, old).unwrap();
        json!({ "type": "set_wslconfig", "wslconfig_path": path, "content": new })
    }).collect();
    let plan = json!({ "actions": actions });
    let preview = || ops_runner::preview_specialist_plan(&paths, Specialist::Perf, &plan).unwrap().document.unwrap();
    let previewed = preview();
    let id = previewed["preview_id"].as_str().unwrap();
    let hash = previewed["plan_sha256"].as_str().unwrap();
    let execute = |id, hash| ops_runner::execute_specialist_plan(&paths, Specialist::Perf, id, hash, false, &mut |_| {}).unwrap();
    let query = |id| ops_runner::query_specialist_run(&paths, Specialist::Perf, id).unwrap().document.unwrap();
    let undo = |id| ops_runner::undo_specialist_run(&paths, Specialist::Perf, id).unwrap();
    let logs = paths.log_dir.as_ref().unwrap();
    let first = execute(id, hash);
    assert_eq!(first.exit_code, 0, "{:?}", first.document);
    let mut record = first.document.unwrap();
    let run_dir = logs.join("desktop-runs").join(id);
    let manifest = run_dir.join("run-manifest.json");
    let run_lock = logs.join("desktop-previews").join(id).join("run.lock");
    assert_eq!(execute(id, hash).document.unwrap()["reason_code"], "ALREADY_SUBMITTED");

    // APPLIED is durable only while every target still has the approved post-state.
    fs::write(&sources[0], "changed externally").unwrap();
    let drift = query(id);
    assert_eq!(drift["observation"], "NEEDS_VERIFICATION");
    assert_eq!(drift["rollback"]["availability"], "unknown");
    fs::write(&sources[0], new).unwrap();
    assert_eq!(query(id)["rollback"]["availability"], "full");

    let approval_path = run_dir.join("approval.json");
    let approval = fs::read(&approval_path).unwrap();
    fs::write(&approval_path, b"{not-json").unwrap();
    let unreadable = query(id);
    assert_eq!(unreadable["observation"], "NEEDS_VERIFICATION");
    assert_eq!(unreadable["rollback"]["availability"], "unknown");
    let refused = undo(id);
    assert_ne!(refused.exit_code, 0);
    let refused = refused.document.unwrap();
    assert_eq!(refused["observation"], "NEEDS_VERIFICATION");
    assert_eq!(refused["rollback"]["availability"], "unknown");
    fs::write(&approval_path, approval).unwrap();

    let next = preview();
    let next_id = next["preview_id"].as_str().unwrap();
    let next_hash = next["plan_sha256"].as_str().unwrap();
    let writer = fs::OpenOptions::new().read(true).write(true).share_mode(0)
        .open(logs.join("desktop-perf-mutation.lock")).unwrap();
    assert_eq!(execute(next_id, next_hash).document.unwrap()["reason_code"], "RUN_ACTIVE");
    assert!(!logs.join("desktop-runs").join(next_id).join("approval.json").exists());
    drop(writer);

    record["status"] = json!("RUNNING");
    record["phases"][0]["status"] = json!("RUNNING");
    record["steps"][2]["status"] = json!("PREPARED");
    let checkpoint = serde_json::to_vec(&record).unwrap();
    fs::write(&manifest, &checkpoint).unwrap();
    let writer = fs::OpenOptions::new().read(true).write(true).share_mode(0).open(&run_lock).unwrap();
    assert_eq!(query(id)["observation"], "ACTIVE");
    drop(writer);
    let saved_lock = run_lock.with_extension("saved");
    fs::rename(&run_lock, &saved_lock).unwrap();
    assert_eq!(query(id)["observation"], "NEEDS_VERIFICATION");
    fs::rename(&saved_lock, &run_lock).unwrap();
    let reference = record["steps"][2]["undo_ref"].as_str().unwrap();
    let marker = run_dir.join(reference).with_file_name("step-0003.json");
    let applied_marker = fs::read(&marker).unwrap();
    let mut unconfirmed: serde_json::Value = serde_json::from_slice(&applied_marker).unwrap();
    unconfirmed["status"] = json!("PREPARED");
    fs::write(&marker, serde_json::to_vec(&unconfirmed).unwrap()).unwrap();
    // Matching the desired value alone does not prove the step completed.
    assert_eq!(query(id)["rollback"]["availability"], "unknown");
    assert_ne!(undo(id).exit_code, 0);
    assert!(sources.iter().all(|path| fs::read_to_string(path).unwrap() == new));
    assert_eq!(fs::read(&manifest).unwrap(), checkpoint);
    fs::write(&marker, applied_marker).unwrap();
    let stopped = query(id);
    assert_eq!(stopped["status"], "INTERRUPTED");
    assert_eq!(stopped["steps"][2]["status"], "APPLIED");
    assert_eq!(stopped["rollback"]["availability"], "full");
    assert_eq!(fs::read(&manifest).unwrap(), checkpoint);

    record["undo_status"] = json!("RUNNING");
    record["steps"][2]["status"] = json!("UNDO_PREPARED");
    fs::write(&manifest, serde_json::to_vec(&record).unwrap()).unwrap();
    fs::write(&sources[2], old).unwrap();
    fs::write(&sources[1], "changed externally").unwrap();
    let drift = query(id);
    assert_eq!(drift["observation"], "NEEDS_VERIFICATION");
    assert_eq!(drift["rollback"]["availability"], "unknown");
    let conflict = undo(id);
    assert_ne!(conflict.exit_code, 0);
    let conflict = conflict.document.unwrap();
    assert_eq!(conflict["steps"][2]["status"], "UNDONE");
    assert_eq!(conflict["steps"][1]["status"], "UNDO_CONFLICT");
    assert_eq!(fs::read_to_string(&sources[0]).unwrap(), new);
    assert_eq!(fs::read_to_string(&sources[1]).unwrap(), "changed externally");
    fs::write(&sources[1], new).unwrap();
    let resolved = query(id);
    assert!(resolved.get("observation").is_none());
    assert_eq!(resolved["rollback"]["availability"], "full");
    let resumed = undo(id);
    assert_eq!(resumed.exit_code, 0, "{:?}", resumed.document);
    assert!(sources.iter().all(|path| fs::read_to_string(path).unwrap() == old));

    // An approval can survive a stop before the first manifest write.
    let ready = preview();
    let id = ready["preview_id"].as_str().unwrap();
    let hash = ready["plan_sha256"].as_str().unwrap();
    let approval_dir = logs.join("desktop-runs").join(id);
    fs::create_dir_all(&approval_dir).unwrap();
    fs::write(logs.join("desktop-previews").join(id).join("run.lock"), []).unwrap();
    fs::write(approval_dir.join("approval.json"), serde_json::to_vec(&json!({
        "schema_version": 1, "run_id": id, "domain": "perf", "plan_sha256": hash,
        "approved_at": "2026-12-07T00:00:00Z", "permanent_confirmed": false,
    })).unwrap()).unwrap();
    assert_eq!(query(id)["reason_code"], "APPROVAL_CONSUMED_BEFORE_RUN");
    assert_eq!(query(id)["status"], "INTERRUPTED");
    let history = temp.path().join("history");
    let perf_runs = history.join("windows-perf-ops-logs/desktop-runs").join(id);
    fs::create_dir_all(&perf_runs).unwrap();
    fs::copy(approval_dir.join("approval.json"), perf_runs.join("approval.json")).unwrap();
    let indexed = engine_core::run_index::list_runs(&history, &history.join("storage"), Some(&history)).unwrap();
    assert!(indexed.iter().any(|row| row.id == id && row.approval_only));
    assert_eq!(execute(id, hash).document.unwrap()["reason_code"], "ALREADY_SUBMITTED");
    assert!(!approval_dir.join("run-manifest.json").exists());
    assert!(sources.iter().all(|path| fs::read_to_string(path).unwrap() == old));

    let ready = preview();
    let id = ready["preview_id"].as_str().unwrap();
    let hash = ready["plan_sha256"].as_str().unwrap();
    let mut legacy = execute(id, hash).document.unwrap();
    legacy.as_object_mut().unwrap().remove("desktop_run_version");
    for step in legacy["steps"].as_array_mut().unwrap() {
        let current = step["undo_ref"].as_str().unwrap();
        step["undo_ref"] = json!(format!("{}/undo.ps1", current.rsplit_once('/').unwrap().0));
    }
    let run_dir = logs.join("desktop-runs").join(id);
    let preview_dir = logs.join("desktop-previews").join(id);
    fs::remove_file(run_dir.join("approval.json")).unwrap();
    fs::rename(preview_dir.join("run.lock"), preview_dir.join("approval.lock")).unwrap();
    fs::write(run_dir.join("run-manifest.json"), serde_json::to_vec(&legacy).unwrap()).unwrap();
    let preview_file = preview_dir.join("preview.json");
    let with_hashes = fs::read(&preview_file).unwrap();
    let mut without_hashes: serde_json::Value = serde_json::from_slice(&with_hashes).unwrap();
    for action in without_hashes["actions"].as_array_mut().unwrap() {
        action["before"].as_object_mut().unwrap().remove("sha256");
    }
    fs::write(&preview_file, serde_json::to_vec(&without_hashes).unwrap()).unwrap();
    assert_eq!(query(id)["rollback"]["availability"], "unknown");
    assert_ne!(undo(id).exit_code, 0);
    assert!(sources.iter().all(|path| fs::read_to_string(path).unwrap() == new));
    fs::write(&preview_file, with_hashes).unwrap();
    assert_eq!(query(id)["rollback"]["availability"], "full");
    let restored = undo(id);
    assert_eq!(restored.exit_code, 0, "{:?}", restored.document);
    assert!(sources.iter().all(|path| fs::read_to_string(path).unwrap() == old));
    let manifest = run_dir.join("run-manifest.json");
    let intact = fs::read(&manifest).unwrap();
    let mut mismatched: serde_json::Value = serde_json::from_slice(&intact).unwrap();
    mismatched["domain"] = json!("storage");
    fs::write(&manifest, serde_json::to_vec(&mismatched).unwrap()).unwrap();
    let mismatched = query(id);
    assert_eq!(mismatched["observation"], "NEEDS_VERIFICATION");
    assert_eq!(mismatched["rollback"]["availability"], "unknown");

    fs::write(&manifest, b"{not-json").unwrap();
    let corrupt = query(id);
    assert_eq!(corrupt["observation"], "NEEDS_VERIFICATION");
    assert_eq!(corrupt["rollback"]["availability"], "unknown");

    let registry_root = format!("HKCU:\\Software\\WinDevOpsPerfTest-{}", ops_runner::unique_token());
    let startup_plan = json!({ "actions": [{
        "type": "disable_startup_hkcu", "registry_root": registry_root, "entry_name": "FixtureStartup",
    }] });
    let startup_preview = ops_runner::preview_specialist_plan(&paths, Specialist::Perf, &startup_plan).unwrap();
    assert_eq!(startup_preview.exit_code, 0, "{:?}", startup_preview.document);
    let startup_preview = startup_preview.document.unwrap();
    let id = startup_preview["preview_id"].as_str().unwrap();
    let hash = startup_preview["plan_sha256"].as_str().unwrap();
    let applied = execute(id, hash);
    let read_fixture = format!(r#"
        $item = Get-ItemProperty -LiteralPath '{registry_root}' -Name FixtureStartup -ErrorAction SilentlyContinue
        if ($null -ne $item.FixtureStartup) {{ [Convert]::ToBase64String([byte[]]$item.FixtureStartup) }}
    "#);
    let read_value = || Command::new(&paths.pwsh).args(["-NoLogo", "-NoProfile", "-Command", &read_fixture]).output().unwrap();
    let value_applied = read_value();
    let restored = undo(id);
    let value_restored = read_value();
    let cleanup = format!("Remove-Item -LiteralPath '{registry_root}' -ErrorAction SilentlyContinue");
    Command::new(&paths.pwsh).args(["-NoLogo", "-NoProfile", "-Command", &cleanup]).status().unwrap();
    assert_eq!(applied.exit_code, 0, "{:?}", applied.document);
    assert_eq!(String::from_utf8_lossy(&value_applied.stdout).trim(), "AwAAAAAAAAAAAAAA");
    assert_eq!(restored.exit_code, 0, "{:?}", restored.document);
    assert!(value_restored.stdout.is_empty());
}

#[cfg(windows)]
#[test]
fn perf_file_undo_resumes_across_deterministic_claim_windows() {
    let temp = TempDir::new("perf-file-undo-recovery");
    let paths = engine_paths(&temp);
    let source = temp.path().join("recover.wslconfig");
    let old = "[wsl2]\nmemory=2GB\n";
    let new = "[wsl2]\nmemory=4GB\n";
    let plan = json!({ "actions": [{
        "type": "set_wslconfig", "wslconfig_path": &source, "content": new,
    }] });
    let preview = |plan: &serde_json::Value| {
        ops_runner::preview_specialist_plan(&paths, Specialist::Perf, plan)
            .unwrap()
            .document
            .unwrap()
    };
    let execute = |id: &str, hash: &str| {
        ops_runner::execute_specialist_plan(&paths, Specialist::Perf, id, hash, false, &mut |_| {})
            .unwrap()
    };
    let query = |id: &str| {
        ops_runner::query_specialist_run(&paths, Specialist::Perf, id)
            .unwrap()
            .document
            .unwrap()
    };
    let undo = |id: &str| {
        ops_runner::undo_specialist_run(&paths, Specialist::Perf, id).unwrap()
    };
    let logs = paths.log_dir.as_ref().unwrap();
    let artifact = |id: &str, extension: &str| {
        PathBuf::from(format!(
            "{}.wdo-undo-{id}-0001.{extension}",
            source.display()
        ))
    };
    let prepare_interrupted_undo = |id: &str| {
        let manifest = logs
            .join("desktop-runs")
            .join(id)
            .join("run-manifest.json");
        let mut record: serde_json::Value =
            serde_json::from_slice(&fs::read(&manifest).unwrap()).unwrap();
        record["undo_status"] = json!("RUNNING");
        record["steps"][0]["status"] = json!("UNDO_PREPARED");
        fs::write(&manifest, serde_json::to_vec(&record).unwrap()).unwrap();
        logs.join("desktop-runs").join(id)
    };

    // Crash after the applied file was atomically moved aside.
    let previewed = preview(&plan);
    let id = previewed["preview_id"].as_str().unwrap().to_owned();
    let hash = previewed["plan_sha256"].as_str().unwrap().to_owned();
    assert_eq!(execute(&id, &hash).exit_code, 0);
    prepare_interrupted_undo(&id);
    let claim = artifact(&id, "claim");
    fs::rename(&source, &claim).unwrap();
    let resumed = query(&id);
    assert!(resumed.get("observation").is_none());
    assert_eq!(resumed["steps"][0]["status"], "APPLIED");
    assert_eq!(resumed["rollback"]["availability"], "full");
    let undone = undo(&id);
    assert_eq!(undone.exit_code, 0, "{:?}", undone.document);
    assert!(!source.exists());
    assert!(!claim.exists());

    // Crash after the prior file was restored but before the claim was removed.
    fs::write(&source, old).unwrap();
    let previewed = preview(&plan);
    let id = previewed["preview_id"].as_str().unwrap().to_owned();
    let hash = previewed["plan_sha256"].as_str().unwrap().to_owned();
    let applied = execute(&id, &hash);
    assert_eq!(applied.exit_code, 0, "{:?}", applied.document);
    let run_dir = prepare_interrupted_undo(&id);
    let manifest = run_dir.join("run-manifest.json");
    let record: serde_json::Value = serde_json::from_slice(&fs::read(&manifest).unwrap()).unwrap();
    let undo_ref = record["steps"][0]["undo_ref"].as_str().unwrap();
    let backup = run_dir
        .join(Path::new(undo_ref).parent().unwrap())
        .join("backup/wslconfig-1.bak");
    let claim = artifact(&id, "claim");
    let temporary = artifact(&id, "tmp");
    fs::copy(backup, &temporary).unwrap();
    fs::rename(&source, &claim).unwrap();
    fs::rename(&temporary, &source).unwrap();
    let resumed = query(&id);
    assert!(resumed.get("observation").is_none());
    assert_eq!(resumed["steps"][0]["status"], "APPLIED");
    assert_eq!(resumed["rollback"]["availability"], "full");
    let undone = undo(&id);
    assert_eq!(undone.exit_code, 0, "{:?}", undone.document);
    assert_eq!(fs::read_to_string(&source).unwrap(), old);
    assert!(!claim.exists());
    assert!(!temporary.exists());
}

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

fn engine_paths_with_fixture_targets(temp: &TempDir, allow_fixture_targets: bool) -> EnginePaths {
    let (pwsh, _) = runtime_guard::detect_pwsh().expect("PowerShell 7 is installed");
    EnginePaths {
        pwsh,
        scripts_root: repo_scripts_root(),
        work_dir: temp.path().join("work"),
        log_dir: Some(temp.path().join("logs")),
        allow_fixture_targets,
    }
}

fn engine_paths(temp: &TempDir) -> EnginePaths {
    engine_paths_with_fixture_targets(temp, true)
}

#[test]
fn perf_closed_loop_and_anti_snake_oil_guard() {
    let temp = TempDir::new("m2-perf");
    let paths = engine_paths(&temp);
    let wsl_path = temp.path().join("test.wslconfig");
    let fixture_plan = json!({
        "plan_name": "fixture_target",
        "actions": [{
            "type": "set_wslconfig",
            "wslconfig_path": wsl_path.display().to_string(),
            "content": "[wsl2]\nmemory=4GB\n"
        }]
    });
    let production_paths = engine_paths_with_fixture_targets(&temp, false);
    let rejected_fixture = ops_runner::preview_specialist_plan(
        &production_paths,
        Specialist::Perf,
        &fixture_plan,
    )
    .expect("preview fixture override");
    assert_ne!(rejected_fixture.exit_code, 0);
    assert_eq!(
        rejected_fixture.document.unwrap()["reason_code"].as_str(),
        Some("FIXTURE_TARGET_FORBIDDEN")
    );

    // 1. Anti-snake-oil block
    let blocked_plan = json!({
        "plan_name": "snake_oil",
        "actions": [{ "type": "DisablePagingExecutive" }]
    });
    let blocked = ops_runner::preview_specialist_plan(&paths, Specialist::Perf, &blocked_plan)
        .expect("preview blocked perf plan");
    assert_ne!(blocked.exit_code, 0);
    assert!(blocked.contract_error.is_none());
    let blocked_doc = blocked.document.expect("blocked preview document");
    assert_eq!(blocked_doc["approvable"].as_bool(), Some(false));
    assert_eq!(blocked_doc["actions"][0]["status"].as_str(), Some("BLOCKED"));

    // 2. Real closed loop on isolated temp .wslconfig
    let valid_plan = json!({
        "plan_name": "wsl_cap",
        "actions": [{
            "type": "set_wslconfig",
            "wslconfig_path": wsl_path.display().to_string(),
            "content": "[wsl2]\nmemory=4GB\n"
        }]
    });
    let preview = ops_runner::preview_specialist_plan(&paths, Specialist::Perf, &valid_plan)
        .expect("preview valid perf plan");
    assert_eq!(preview.exit_code, 0, "preview failed: {:?}", preview.message);
    assert!(preview.contract_error.is_none());
    assert!(!wsl_path.exists(), "preview must not create .wslconfig");

    let pdoc = preview.document.expect("preview doc");
    let preview_id = pdoc["preview_id"].as_str().unwrap().to_string();
    let plan_sha256 = pdoc["plan_sha256"].as_str().unwrap().to_string();
    assert_eq!(pdoc["approvable"].as_bool(), Some(true));

    let mut noticed = Vec::new();
    let run = ops_runner::execute_specialist_plan(
        &paths,
        Specialist::Perf,
        &preview_id,
        &plan_sha256,
        false,
        &mut |step| noticed.push(step),
    )
    .expect("execute perf plan");
    assert_eq!(run.exit_code, 0, "execute failed: {:?}", run.document);
    assert!(run.contract_error.is_none());
    assert!(wsl_path.is_file(), "execute must write .wslconfig");
    assert!(!noticed.is_empty(), "step notices should be emitted");

    let rdoc = run.document.expect("run doc");
    assert_eq!(rdoc["status"].as_str(), Some("SUCCEEDED"));
    assert_eq!(rdoc["rollback"]["availability"].as_str(), Some("full"));

    let queried = ops_runner::query_specialist_run(&paths, Specialist::Perf, &preview_id)
        .expect("query perf run");
    assert_eq!(queried.exit_code, 0);
    assert_eq!(queried.document.unwrap()["run_id"].as_str(), Some(preview_id.as_str()));

    let undone = ops_runner::undo_specialist_run(&paths, Specialist::Perf, &preview_id)
        .expect("undo perf run");
    assert_eq!(undone.exit_code, 0, "undo failed: {:?}", undone.document);
    assert!(undone.contract_error.is_none());
    let udoc = undone.document.unwrap();
    assert_eq!(udoc["undo_status"].as_str(), Some("SUCCEEDED"));
    assert!(!wsl_path.exists(), "undo must remove newly created .wslconfig");

    // 3. plan-from-audit.ps1 integration
    let audit = json!({
        "schema_version": 1,
        "captured_at": "2026-12-06T12:00:00Z",
        "structured_findings": [
            {
                "code": "INFO_NON_ADMIN_DEEP_SLEEPSTUDY_REQUIRES_UAC",
                "severity": "INFO",
                "remediation_class": "automatic",
                "suggested_actions": [{ "type": "admin_deep_audit" }]
            },
            {
                "code": "P0_HIGH_RAM_PRESSURE",
                "severity": "P0",
                "remediation_class": "manual",
                "suggested_actions": []
            }
        ]
    });
    let drafted = ops_runner::perf_plan_from_audit(&paths, &audit).expect("plan from audit");
    assert_eq!(drafted.exit_code, 0);
    let draft_doc = drafted.document.unwrap();
    assert_eq!(draft_doc["actions"].as_array().unwrap().len(), 1);
    assert_eq!(draft_doc["actions"][0]["type"].as_str(), Some("admin_deep_audit"));
}

#[test]
fn env_closed_loop_preserves_reg_expand_sz_and_blocks_red_lines() {
    let temp = TempDir::new("m2-env");
    let paths = engine_paths(&temp);

    // 1. Hard-refused Beta UTF-8 and protected System32 PATH removal
    let blocked_beta = json!({
        "plan_name": "bad_utf8",
        "actions": [{ "type": "force_system_beta_utf8" }]
    });
    let r1 = ops_runner::preview_specialist_plan(&paths, Specialist::Env, &blocked_beta)
        .expect("preview blocked beta utf8");
    assert_ne!(r1.exit_code, 0);
    assert_eq!(r1.document.unwrap()["approvable"].as_bool(), Some(false));

    let blocked_sys32 = json!({
        "plan_name": "bad_path",
        "actions": [{ "type": "path_remove_entry", "scope": "User", "entry": "C:\\Windows\\System32" }]
    });
    let r2 = ops_runner::preview_specialist_plan(&paths, Specialist::Env, &blocked_sys32)
        .expect("preview blocked sys32");
    assert_ne!(r2.exit_code, 0);
    assert_eq!(r2.document.unwrap()["approvable"].as_bool(), Some(false));

    // 2. Real closed loop on an isolated HKCU test subkey + temp gitconfig
    let reg_subkey = format!("Software\\WinDevOpsTest_{}", ops_runner::unique_token());
    let reg_root = format!("HKCU:\\{reg_subkey}");
    let gitconfig = temp.path().join("test.gitconfig");
    fs::write(&gitconfig, "[user]\n\tname = tester\n").expect("write gitconfig");

    // Seed REG_EXPAND_SZ Path value in the isolated HKCU test key
    let seed_script = format!(
        "$k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('{reg_subkey}'); $k.SetValue('Path', '%USERPROFILE%\\bin', [Microsoft.Win32.RegistryValueKind]::ExpandString); $k.Close()"
    );
    let seed_status = Command::new(&paths.pwsh)
        .args(["-NoLogo", "-NoProfile", "-Command", &seed_script])
        .status()
        .expect("seed test registry key");
    assert!(seed_status.success());

    struct RegCleanup {
        pwsh: PathBuf,
        subkey: String,
    }
    impl Drop for RegCleanup {
        fn drop(&mut self) {
            let cmd = format!(
                "[Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('{}', $false)",
                self.subkey
            );
            let _ = Command::new(&self.pwsh)
                .args(["-NoLogo", "-NoProfile", "-Command", &cmd])
                .status();
        }
    }
    let _cleanup = RegCleanup {
        pwsh: paths.pwsh.clone(),
        subkey: reg_subkey.clone(),
    };

    let plan = json!({
        "plan_name": "env_reg_expand_test",
        "actions": [
            {
                "type": "path_add_entry",
                "scope": "User",
                "entry": "D:\\Tools\\M2Verify",
                "position": "append",
                "registry_root": reg_root
            },
            {
                "type": "set_env_var",
                "scope": "User",
                "name": "PYTHONUTF8",
                "value": "1",
                "registry_root": reg_root
            },
            {
                "type": "set_git_config",
                "key": "core.quotepath",
                "value": "false",
                "git_config_file": gitconfig.display().to_string()
            }
        ]
    });

    let preview = ops_runner::preview_specialist_plan(&paths, Specialist::Env, &plan)
        .expect("preview env plan");
    assert_eq!(preview.exit_code, 0, "preview failed: {:?}", preview.document);
    let pdoc = preview.document.unwrap();
    assert_eq!(pdoc["approvable"].as_bool(), Some(true));
    let preview_id = pdoc["preview_id"].as_str().unwrap().to_string();
    let plan_sha256 = pdoc["plan_sha256"].as_str().unwrap().to_string();

    let run = ops_runner::execute_specialist_plan(
        &paths,
        Specialist::Env,
        &preview_id,
        &plan_sha256,
        false,
        &mut |_| {},
    )
    .expect("execute env plan");
    assert_eq!(run.exit_code, 0, "execute env failed: {:?}", run.document);
    assert_eq!(run.document.unwrap()["status"].as_str(), Some("SUCCEEDED"));

    // Verify REG_EXPAND_SZ fidelity and unexpanded %USERPROFILE% preservation!
    let verify_cmd = format!(
        "$k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('{reg_subkey}'); $kind = $k.GetValueKind('Path').ToString(); $raw = $k.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames); $py = $k.GetValue('PYTHONUTF8', ''); $k.Close(); Write-Output \"$kind|$raw|$py\""
    );
    let out = Command::new(&paths.pwsh)
        .args(["-NoLogo", "-NoProfile", "-Command", &verify_cmd])
        .output()
        .expect("inspect registry key");
    let observed = String::from_utf8_lossy(&out.stdout).trim().to_string();
    assert_eq!(observed, "ExpandString|%USERPROFILE%\\bin;D:\\Tools\\M2Verify|1");

    // Undo and verify exact restoration of both value and REG_EXPAND_SZ kind!
    let undone = ops_runner::undo_specialist_run(&paths, Specialist::Env, &preview_id)
        .expect("undo env plan");
    assert_eq!(undone.exit_code, 0, "undo env failed: {:?}", undone.document);
    assert_eq!(undone.document.unwrap()["undo_status"].as_str(), Some("SUCCEEDED"));

    let out_after = Command::new(&paths.pwsh)
        .args(["-NoLogo", "-NoProfile", "-Command", &verify_cmd])
        .output()
        .expect("inspect registry key after undo");
    let restored = String::from_utf8_lossy(&out_after.stdout).trim().to_string();
    assert_eq!(restored, "ExpandString|%USERPROFILE%\\bin|");
}
