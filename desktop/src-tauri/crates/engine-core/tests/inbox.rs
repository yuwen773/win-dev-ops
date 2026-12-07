use std::fs;

use engine_core::{inbox::Inbox, ops_runner::unique_token};
use serde_json::json;

#[test]
fn only_one_valid_request_survives_and_claims_prevent_reapproval() {
    let root = std::env::temp_dir().join(format!("wdo-inbox-{}", unique_token()));
    let pending = root.join("pending");
    fs::create_dir_all(&pending).unwrap();
    let request = json!({
        "schema_version": 1,
        "request_id": "Test-01",
        "submitted_by": "test agent",
        "submitted_at": "2026-12-06T11:00:00Z",
        "domain": "storage",
        "title": "Isolate a sample file",
        "reason": "Validate approval",
        "plan": { "schema_version": 1, "actions": [{ "type": "remove_file", "scope": "user", "path": "C:\\tmp\\test.txt", "disposition": "quarantine" }] }
    });
    let bytes = serde_json::to_vec(&request).unwrap();
    fs::write(pending.join("first.json"), &bytes).unwrap();
    fs::write(pending.join("second.json"), &bytes).unwrap();
    fs::write(pending.join("invalid.json"), b"invalid").unwrap();
    fs::write(pending.join("incoming.tmp"), b"incomplete").unwrap();

    let inbox = Inbox::new(root.clone());
    let plans = inbox.list().unwrap();
    assert_eq!(plans.len(), 1);
    assert_eq!(plans[0].request_id, "test-01");
    assert_eq!(fs::read_dir(root.join("rejected")).unwrap().count(), 4);
    let draft = inbox.write_draft("test-01", &root).unwrap();
    assert_eq!(serde_json::from_slice::<serde_json::Value>(&fs::read(draft).unwrap()).unwrap(), request["plan"]);

    let preview_id = "0123456789abcdef0123456789abcdef";
    let claim = pending.join("request-test-01.claim");
    fs::write(&claim, []).unwrap();
    assert!(inbox.release_claim("test-01", preview_id).unwrap());
    fs::write(&claim, []).unwrap();
    inbox.claim("test-01", preview_id).unwrap();
    assert_eq!(fs::read_to_string(&claim).unwrap(), preview_id);
    inbox.claim("test-01", preview_id).unwrap();
    assert!(inbox.claim("test-01", "edcba98765432100edcba98765432100").is_err());
    assert!(inbox.release_claim("test-01", "edcba98765432100edcba98765432100").unwrap() == false);
    assert!(inbox.release_claim("test-01", preview_id).unwrap());
    inbox.claim("test-01", preview_id).unwrap();
    assert!(inbox.write_draft("test-01", &root).is_err());
    let reopened = Inbox::new(root.clone()).list().unwrap();
    assert!(reopened[0].approval_started);
    assert_eq!(reopened[0].approved_preview_id.as_deref(), Some(preview_id));
    inbox.complete("test-01").unwrap();
    fs::write(pending.join("replayed.json"), &bytes).unwrap();
    assert!(inbox.list().unwrap().is_empty());
    assert!(root.join("completed/request-test-01.json").is_file());
    assert!(pending.join("incoming.tmp").is_file());
    fs::remove_dir_all(root).unwrap();
}
