//! Standalone contract validator used by `tests/verify-storage-desktop-contract.ps1`.
//! Usage: contract-validate <kind> <path>
//! kinds: triage-v2 | storage-audit-v1 | storage-preview-v1 | storage-run-v1 | storage-plan-v1
//! Exit 0 = valid, 2 = contract invalid, 3 = usage/IO error.

use std::path::Path;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 {
        eprintln!("usage: contract-validate <kind> <path>");
        std::process::exit(3);
    }
    let bytes = match std::fs::read(Path::new(&args[2])) {
        Ok(bytes) => bytes,
        Err(error) => {
            eprintln!("cannot read {}: {error}", args[2]);
            std::process::exit(3);
        }
    };
    let document: serde_json::Value = match serde_json::from_slice(&bytes) {
        Ok(value) => value,
        Err(error) => {
            eprintln!("invalid JSON: {error}");
            std::process::exit(2);
        }
    };
    let result = match args[1].as_str() {
        "triage-v2" => engine_core::contracts::validate_triage(&document),
        "storage-audit-v1" => engine_core::contracts::validate_audit(&document),
        "storage-preview-v1" => engine_core::contracts::validate_preview(&document),
        "storage-run-v1" => engine_core::contracts::validate_run(&document),
        "storage-plan-v1" => engine_core::contracts::validate_plan_draft(&document),
        other => {
            eprintln!("unknown contract kind: {other}");
            std::process::exit(3);
        }
    };
    match result {
        Ok(()) => std::process::exit(0),
        Err(error) => {
            eprintln!("contract invalid: {error}");
            std::process::exit(2);
        }
    }
}
