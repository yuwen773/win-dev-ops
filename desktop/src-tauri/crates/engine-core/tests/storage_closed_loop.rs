use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use engine_core::contracts::{self, ContractError};
use engine_core::ops_runner::{self, AuditScope, DraftAction, EnginePaths, StepNotice};
use engine_core::runtime_guard;
use serde_json::{json, Value};

const PAYLOAD: &str = "fixture payload";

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
