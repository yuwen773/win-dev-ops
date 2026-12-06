#![cfg(windows)]

use std::{
    fs,
    path::Path,
    process::Command,
    sync::atomic::{AtomicBool, Ordering},
};

use engine_core::{ops_runner::unique_token, tree_scanner::scan_directory_sizes};

#[test]
fn directory_totals_match_the_engine_and_exclude_junctions() {
    let workspace = std::env::temp_dir().join(format!("wdo-tree-{}", unique_token()));
    let root = workspace.join("root");
    let outside = workspace.join("outside");
    fs::create_dir_all(root.join("child")).unwrap();
    fs::create_dir_all(outside.join("nested")).unwrap();
    fs::write(outside.join("nested/external.txt"), [0; 100]).unwrap();
    fs::write(root.join("child/example.txt"), [0; 12]).unwrap();
    fs::write(root.join("top.txt"), [0; 5]).unwrap();

    let engine = Command::new("pwsh.exe")
        .args(["-NoLogo", "-NoProfile", "-Command", concat!(
            "$ErrorActionPreference = 'Stop'; ",
            "New-Item -ItemType Junction -Path (Join-Path $env:WDO_TEST_ROOT 'junction') -Target $env:WDO_TEST_OUTSIDE | Out-Null; ",
            ". $env:WDO_TEST_SAFE_FS; Get-DirStatsFast -Path $env:WDO_TEST_ROOT -RequireMeasured | ConvertTo-Json -Compress"
        )])
        .env("WDO_TEST_ROOT", &root)
        .env("WDO_TEST_OUTSIDE", &outside)
        .env("WDO_TEST_SAFE_FS", Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../../skills/windows-storage-ops/scripts/safe-fs.ps1"))
        .output().unwrap();
    let cancel = AtomicBool::new(false);
    let mut nodes = Vec::new();
    let result = scan_directory_sizes(&root, 1, &cancel, |node| nodes.push(node));
    let rejected = scan_directory_sizes(&root.join("junction/nested"), 1, &cancel, |_| {});
    fs::remove_dir_all(workspace).unwrap();

    assert!(
        engine.status.success(),
        "{}",
        String::from_utf8_lossy(&engine.stderr)
    );
    let expected: serde_json::Value = serde_json::from_slice(&engine.stdout).unwrap();
    result.unwrap();
    assert!(rejected.is_err());
    assert_eq!(nodes.len(), 2);
    let total = nodes.iter().find(|node| node.depth == 0).unwrap();
    assert!(total.complete);
    assert_eq!(total.bytes, 17);
    assert_eq!(Some(total.bytes), expected["Bytes"].as_u64());
    assert_eq!(Some(total.files), expected["Files"].as_u64());
    assert!(nodes
        .iter()
        .any(|node| node.path == root.join("child") && node.bytes == 12));
}

#[test]
fn cancelling_the_stream_stops_rows_and_omits_the_root_total() {
    let workspace = std::env::temp_dir().join(format!("wdo-tree-cancel-{}", unique_token()));
    fs::create_dir_all(workspace.join("child/nested")).unwrap();
    let cancel = AtomicBool::new(false);
    let mut depths = Vec::new();
    let result = scan_directory_sizes(&workspace, 2, &cancel, |node| {
        depths.push(node.depth);
        cancel.store(true, Ordering::Relaxed);
    });
    fs::remove_dir_all(workspace).unwrap();
    assert_eq!(result.unwrap_err().kind(), std::io::ErrorKind::Interrupted);
    assert_eq!(depths, [1]);
}
