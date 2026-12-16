use serde_json::{Map, Value};

pub const TRIAGE_VERSION: i64 = 2;
pub const AUDIT_VERSION: i64 = 1;
pub const PREVIEW_VERSION: i64 = 1;
pub const RUN_VERSION: i64 = 1;
pub const PLAN_DRAFT_VERSION: i64 = 1;

#[derive(Debug, Clone, PartialEq)]
pub enum ContractError {
    UnsupportedVersion { expected: i64, found: i64 },
    Invalid(String),
}

impl std::fmt::Display for ContractError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ContractError::UnsupportedVersion { expected, found } => {
                write!(formatter, "schema_version {found} is not supported, expected {expected}")
            }
            ContractError::Invalid(message) => write!(formatter, "{message}"),
        }
    }
}

impl std::error::Error for ContractError {}

fn invalid(message: impl Into<String>) -> ContractError {
    ContractError::Invalid(message.into())
}

fn as_object<'a>(value: &'a Value, label: &str) -> Result<&'a Map<String, Value>, ContractError> {
    value
        .as_object()
        .ok_or_else(|| invalid(format!("{label} is not an object")))
}

fn versioned<'a>(
    document: &'a Value,
    expected: i64,
    label: &str,
) -> Result<&'a Map<String, Value>, ContractError> {
    let map = as_object(document, label)?;
    let found = map
        .get("schema_version")
        .and_then(Value::as_i64)
        .ok_or_else(|| invalid(format!("{label}.schema_version is missing")))?;
    if found != expected {
        return Err(ContractError::UnsupportedVersion { expected, found });
    }
    Ok(map)
}

fn require(
    map: &Map<String, Value>,
    key: &str,
    label: &str,
    predicate: impl Fn(&Value) -> bool,
    expectation: &str,
) -> Result<(), ContractError> {
    match map.get(key) {
        None => Err(invalid(format!("{label}.{key} is missing"))),
        Some(value) if predicate(value) => Ok(()),
        Some(_) => Err(invalid(format!("{label}.{key} is not {expectation}"))),
    }
}

fn require_string(map: &Map<String, Value>, key: &str, label: &str) -> Result<(), ContractError> {
    require(map, key, label, Value::is_string, "a string")
}

fn require_nullable_string(
    map: &Map<String, Value>,
    key: &str,
    label: &str,
) -> Result<(), ContractError> {
    require(
        map,
        key,
        label,
        |value| value.is_string() || value.is_null(),
        "a string or null",
    )
}

fn require_number(map: &Map<String, Value>, key: &str, label: &str) -> Result<(), ContractError> {
    require(map, key, label, Value::is_number, "a number")
}

fn require_nullable_number(
    map: &Map<String, Value>,
    key: &str,
    label: &str,
) -> Result<(), ContractError> {
    require(
        map,
        key,
        label,
        |value| value.is_number() || value.is_null(),
        "a number or null",
    )
}

fn require_bool(map: &Map<String, Value>, key: &str, label: &str) -> Result<(), ContractError> {
    require(map, key, label, Value::is_boolean, "a boolean")
}

fn require_array<'a>(
    map: &'a Map<String, Value>,
    key: &str,
    label: &str,
) -> Result<&'a Vec<Value>, ContractError> {
    map.get(key)
        .and_then(Value::as_array)
        .ok_or_else(|| invalid(format!("{label}.{key} is not an array")))
}

fn require_object<'a>(
    map: &'a Map<String, Value>,
    key: &str,
    label: &str,
) -> Result<&'a Map<String, Value>, ContractError> {
    map.get(key)
        .and_then(Value::as_object)
        .ok_or_else(|| invalid(format!("{label}.{key} is not an object")))
}

pub fn validate_triage(document: &Value) -> Result<(), ContractError> {
    let map = versioned(document, TRIAGE_VERSION, "triage")?;
    for key in ["tool", "version", "timestamp"] {
        require_string(map, key, "triage")?;
    }
    require_number(map, "elapsed_seconds", "triage")?;
    require_number(map, "budget_seconds", "triage")?;
    require_bool(map, "read_only", "triage")?;
    let summary = require_object(map, "coverage_summary", "triage")?;
    for key in ["measured", "partial", "unavailable", "skipped", "total"] {
        require_number(summary, key, "triage.coverage_summary")?;
    }
    for (index, pillar) in require_array(map, "pillars", "triage")?.iter().enumerate() {
        let label = format!("triage.pillars[{index}]");
        let item = as_object(pillar, &label)?;
        for key in ["pillar", "specialist", "status", "coverage", "summary"] {
            require_string(item, key, &label)?;
        }
        require_nullable_string(item, "reason", &label)?;
    }
    require_array(map, "recommended_specialists", "triage")?;
    require_object(map, "details", "triage")?;
    Ok(())
}

pub fn validate_audit(document: &Value) -> Result<(), ContractError> {
    let map = versioned(document, AUDIT_VERSION, "storage audit")?;
    require_string(map, "collected_at", "storage audit")?;
    for (index, volume) in require_array(map, "volumes", "storage audit")?
        .iter()
        .enumerate()
    {
        let label = format!("storage audit.volumes[{index}]");
        let item = as_object(volume, &label)?;
        require_string(item, "drive_letter", &label)?;
        require_string(item, "collection_status", &label)?;
        require_nullable_number(item, "total_bytes", &label)?;
        require_nullable_number(item, "available_bytes", &label)?;
    }
    for (index, finding) in require_array(map, "findings", "storage audit")?
        .iter()
        .enumerate()
    {
        let label = format!("storage audit.findings[{index}]");
        let item = as_object(finding, &label)?;
        require_string(item, "type", &label)?;
        require_string(item, "severity", &label)?;
        require_object(item, "parameters", &label)?;
    }
    let coverage = require_object(map, "coverage", "storage audit")?;
    for key in ["volumes", "cache_backflow", "native_config", "git_worktrees"] {
        require_string(coverage, key, "storage audit.coverage")?;
    }
    for (index, config) in require_array(map, "native_configs", "storage audit")?
        .iter()
        .enumerate()
    {
        let label = format!("storage audit.native_configs[{index}]");
        let item = as_object(config, &label)?;
        for key in ["tool", "env_var", "status"] {
            require_string(item, key, &label)?;
        }
        require_nullable_string(item, "config_path", &label)?;
    }
    for (index, worktree) in require_array(map, "worktrees", "storage audit")?
        .iter()
        .enumerate()
    {
        let label = format!("storage audit.worktrees[{index}]");
        let item = as_object(worktree, &label)?;
        for key in ["repository", "path", "branch", "status"] {
            require_string(item, key, &label)?;
        }
        require_bool(item, "is_locked", &label)?;
        require_nullable_number(item, "dirty_files", &label)?;
    }
    Ok(())
}

pub fn validate_preview(document: &Value) -> Result<(), ContractError> {
    let map = versioned(document, PREVIEW_VERSION, "preview")?;
    for key in ["domain", "preview_id", "plan_sha256", "reason_code"] {
        require_string(map, key, "preview")?;
    }
    require_bool(map, "approvable", "preview")?;
    for (index, action) in require_array(map, "actions", "preview")?.iter().enumerate() {
        let label = format!("preview.actions[{index}]");
        let item = as_object(action, &label)?;
        for key in ["step_id", "type", "target", "risk", "status", "reason_code"] {
            require_string(item, key, &label)?;
        }
        require_string(item, "scope", &label)?;
        let scope = item.get("scope").and_then(Value::as_str).unwrap_or_default();
        if !matches!(scope, "user" | "admin") {
            return Err(invalid(&format!("{label}.scope is not a recognised value")));
        }
        require_bool(item, "reversible", &label)?;
        require_bool(item, "requires_permanent_confirmation", &label)?;
        require_string(require_object(item, "before", &label)?, "state", &format!("{label}.before"))?;
        require_string(require_object(item, "after", &label)?, "state", &format!("{label}.after"))?;
        for (position, precondition) in require_array(item, "preconditions", &label)?
            .iter()
            .enumerate()
        {
            let precondition_label = format!("{label}.preconditions[{position}]");
            let entry = as_object(precondition, &precondition_label)?;
            require_string(entry, "code", &precondition_label)?;
            require_bool(entry, "passed", &precondition_label)?;
        }
    }
    Ok(())
}

pub fn validate_run(document: &Value) -> Result<(), ContractError> {
    let map = versioned(document, RUN_VERSION, "run manifest")?;
    for key in ["domain", "run_id", "preview_id", "plan_sha256", "created_at", "status", "reason_code"] {
        require_string(map, key, "run manifest")?;
    }
    const RUN_STATUSES: [&str; 7] = ["RUNNING", "SUCCEEDED", "FAILED", "PARTIAL", "CANCELLED", "REJECTED", "INTERRUPTED"];
    const PHASE_STATUSES: [&str; 6] = ["NOT_RUN", "RUNNING", "SUCCEEDED", "FAILED", "CANCELLED", "INTERRUPTED"];
    const STEP_STATUSES: [&str; 9] = ["NOT_RUN", "PREPARED", "APPLIED", "FAILED", "IRREVERSIBLE_STARTED", "IRREVERSIBLE", "UNDO_PREPARED", "UNDONE", "UNDO_CONFLICT"];
    fn require_enum(item: &serde_json::Map<String, Value>, key: &str, allowed: &[&str], label: &str) -> Result<(), ContractError> {
        require_string(item, key, label)?;
        let value = item.get(key).and_then(Value::as_str).unwrap_or_default();
        if allowed.contains(&value) { Ok(()) } else { Err(invalid(&format!("{label}.{key} is not a recognised value"))) }
    }
    require_enum(map, "status", &RUN_STATUSES, "run manifest")?;
    if let Some(observation) = map.get("observation") {
        if !observation.as_str().is_some_and(|v| matches!(v, "ACTIVE" | "NEEDS_VERIFICATION")) {
            return Err(invalid("run manifest.observation is not a recognised value"));
        }
    }
    if let Some(undo_status) = map.get("undo_status") {
        if !undo_status.as_str().is_some_and(|v| matches!(v, "RUNNING" | "SUCCEEDED" | "NEEDS_ATTENTION")) {
            return Err(invalid("run manifest.undo_status is not a recognised value"));
        }
    }
    for (index, phase) in require_array(map, "phases", "run manifest")?.iter().enumerate() {
        let label = format!("run manifest.phases[{index}]");
        let item = as_object(phase, &label)?;
        require_enum(item, "scope", &["user", "admin"], &label)?;
        require_enum(item, "status", &PHASE_STATUSES, &label)?;
    }
    for (index, step) in require_array(map, "steps", "run manifest")?.iter().enumerate() {
        let label = format!("run manifest.steps[{index}]");
        let item = as_object(step, &label)?;
        require_string(item, "step_id", &label)?;
        require_string(item, "type", &label)?;
        require_enum(item, "scope", &["user", "admin"], &label)?;
        require_enum(item, "status", &STEP_STATUSES, &label)?;
        require_bool(item, "reversible", &label)?;
    }
    require_enum(
        require_object(map, "rollback", "run manifest")?,
        "availability",
        &["full", "partial", "none", "unknown"],
        "run manifest.rollback",
    )?;
    for (index, item_value) in require_array(map, "quarantine_items", "run manifest")?
        .iter()
        .enumerate()
    {
        let label = format!("run manifest.quarantine_items[{index}]");
        let item = as_object(item_value, &label)?;
        for key in [
            "id",
            "step_id",
            "eligible_for_purge_at",
            "state",
            "original_path",
            "quarantine_path",
            "sha256",
        ] {
            require_string(item, key, &label)?;
        }
        require_number(item, "size_bytes", &label)?;
    }
    let summary = require_object(map, "summary", "run manifest")?;
    require_number(summary, "quarantined_bytes", "run manifest.summary")?;
    require_number(summary, "purged_item_bytes", "run manifest.summary")?;
    Ok(())
}

pub fn validate_plan_draft(document: &Value) -> Result<(), ContractError> {
    let map = versioned(document, PLAN_DRAFT_VERSION, "plan draft")?;
    let actions = require_array(map, "actions", "plan draft")?;
    if actions.is_empty() || actions.len() > 100 {
        return Err(invalid("plan draft.actions must hold 1 to 100 actions"));
    }
    for (index, action) in actions.iter().enumerate() {
        let label = format!("plan draft.actions[{index}]");
        let item = as_object(action, &label)?;
        require_string(item, "type", &label)?;
        require_string(item, "path", &label)?;
    }
    Ok(())
}
