use std::{fs, path::PathBuf};

use engine_core::{ops_runner::unique_token, triage_history::TriageHistory};
use serde_json::json;

struct Workspace(PathBuf);

impl Drop for Workspace {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn reopening_history_returns_only_the_latest_ninety_reports() {
    let workspace = Workspace(std::env::temp_dir().join(format!("wdo-history-{}", unique_token())));
    let history = TriageHistory::new(workspace.0.clone());
    assert!(history.list().unwrap().is_empty());

    for index in 0..91 {
        history.record(&json!({
            "schema_version": 2,
            "tool": "win-dev-triage",
            "version": "1.2.3",
            "timestamp": "2026-12-06T10:00:00Z",
            "elapsed_seconds": index,
            "budget_seconds": 25,
            "read_only": true,
            "coverage_summary": {"measured": 0, "partial": 0, "unavailable": 0, "skipped": 0, "total": 0},
            "pillars": [],
            "recommended_specialists": [],
            "details": {}
        })).unwrap();
    }

    let reopened = TriageHistory::new(workspace.0.clone()).list().unwrap();
    assert_eq!(reopened.len(), 90);
    assert_eq!(reopened.first().unwrap().report["elapsed_seconds"], 90);
    assert_eq!(reopened.last().unwrap().report["elapsed_seconds"], 1);
    assert_eq!(reopened[0].engine_version, "1.2.3");
    assert!(reopened[0].recorded_at.ends_with('Z'));
    assert_eq!(fs::read_dir(&workspace.0).unwrap().count(), 90);
}
