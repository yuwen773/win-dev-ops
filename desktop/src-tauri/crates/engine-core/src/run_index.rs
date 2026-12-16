use std::{fs, io, path::{Path, PathBuf}};

use chrono::{DateTime, SecondsFormat, Utc};
use serde::Serialize;
use serde_json::Value;

const LEGACY_LOGS: [&str; 2] = ["run.log", "admin_apply.log"];
const MAX_RECORD_BYTES: u64 = 2 * 1024 * 1024;

#[derive(Debug, Serialize)]
pub struct IndexedRun {
    pub domain: &'static str,
    pub id: String,
    pub recorded_at: String,
    pub manifest: Option<Value>,
    pub approval_only: bool,
    pub logs: Vec<&'static str>,
}

pub fn list_runs(local_data: &Path, storage_logs: &Path, isolated_work_dir: Option<&Path>) -> io::Result<Vec<IndexedRun>> {
    let mut runs = Vec::new();
    let specialist_root = |folder: &str| match isolated_work_dir {
        Some(directory) => directory.join(format!("{folder}-logs")),
        None => local_data.join(folder).join("logs"),
    };
    let structured_roots: [(&'static str, PathBuf); 5] = [
        ("storage", storage_logs.to_path_buf()),
        ("perf", specialist_root("windows-perf-ops")),
        ("env", specialist_root("windows-env-ops")),
        ("network", specialist_root("windows-network-ops")),
        ("apps", specialist_root("windows-app-migrate")),
    ];
    for (domain, log_root) in structured_roots {
        let Ok(domain_runs) = directories(&log_root.join("desktop-runs")) else { continue };
        for (id, directory, changed) in domain_runs {
            if id.len() != 32 || !id.bytes().all(|byte| byte.is_ascii_hexdigit()) { continue; }
            let bytes = match read_record(&directory.join("run-manifest.json")) {
                Ok(Some(bytes)) => bytes,
                Ok(None) if matches!(domain, "storage" | "perf") => {
                    let Ok(Some(bytes)) = read_record(&directory.join("approval.json")) else { continue; };
                    let Ok(approval) = serde_json::from_slice::<Value>(&bytes) else { continue; };
                    if approval["schema_version"].as_u64() == Some(1)
                        && approval["domain"].as_str() == Some(domain)
                        && approval["run_id"].as_str() == Some(&id)
                    {
                        let recorded_at = approval["approved_at"].as_str().unwrap_or(&changed).to_owned();
                        runs.push(IndexedRun { domain, id, recorded_at, manifest: None, approval_only: true, logs: Vec::new() });
                    }
                    continue;
                }
                _ => continue,
            };
            let Ok(manifest) = serde_json::from_slice::<Value>(&bytes) else { continue; };
            if manifest["run_id"].as_str() != Some(&id) || manifest["domain"].as_str() != Some(domain)
                || !manifest["schema_version"].is_number() {
                continue;
            }
            let recorded_at = manifest["created_at"].as_str().unwrap_or(&changed).to_owned();
            runs.push(IndexedRun { domain, id, recorded_at, manifest: Some(manifest), approval_only: false, logs: Vec::new() });
        }
    }

    for domain in ["env", "perf"] {
        if isolated_work_dir.is_some() { break; }
        let root = legacy_root(local_data, domain).expect("known legacy domain");
        let Ok(legacy_runs) = directories(&root) else { continue };
        for (id, directory, recorded_at) in legacy_runs {
            let logs = LEGACY_LOGS.into_iter().filter(|name| {
                plain_metadata(&directory.join(name)).is_ok_and(|meta| meta.is_file())
            }).collect();
            runs.push(IndexedRun { domain, id, recorded_at, manifest: None, approval_only: false, logs });
        }
    }

    runs.sort_unstable_by(|a, b| b.recorded_at.cmp(&a.recorded_at).then_with(|| b.id.cmp(&a.id)));
    Ok(runs)
}

pub fn read_legacy_log(local_data: &Path, domain: &str, id: &str, name: &str) -> io::Result<String> {
    if !run_name(id) || !LEGACY_LOGS.contains(&name) {
        return Err(io::Error::new(io::ErrorKind::InvalidInput, "invalid run or log name"));
    }
    let root = legacy_root(local_data, domain)
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "invalid legacy domain"))?;
    let directory = root.join(id);
    for path in [&root, &directory] {
        if !plain_metadata(path)?.is_dir() {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "run path is not a directory"));
        }
    }
    let bytes = read_record(&directory.join(name))?
        .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "record unavailable or larger than 2 MiB"))?;
    Ok(String::from_utf8_lossy(&bytes).into_owned())
}

fn legacy_root(local_data: &Path, domain: &str) -> Option<PathBuf> {
    let domain_folder = match domain { "env" => "windows-env-ops", "perf" => "windows-perf-ops", _ => return None };
    Some(local_data.join(domain_folder).join("runs"))
}

fn directories(root: &Path) -> io::Result<Vec<(String, PathBuf, String)>> {
    match plain_metadata(root) {
        Ok(meta) if meta.is_dir() => (),
        Ok(_) => return Ok(Vec::new()),
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(error) => return Err(error),
    }
    let mut result = Vec::new();
    for entry in fs::read_dir(root)? {
        let Ok(entry) = entry else { continue };
        let Ok(id) = entry.file_name().into_string() else { continue; };
        let path = entry.path();
        if !run_name(&id) { continue; }
        let Ok(meta) = plain_metadata(&path) else { continue; };
        if !meta.is_dir() { continue; }
        let changed = meta.created().or_else(|_| meta.modified()).map(|date| {
            DateTime::<Utc>::from(date).to_rfc3339_opts(SecondsFormat::Millis, true)
        }).unwrap_or_default();
        result.push((id, path, changed));
    }
    Ok(result)
}

fn read_record(path: &Path) -> io::Result<Option<Vec<u8>>> {
    match plain_metadata(path) {
        Ok(meta) if meta.is_file() && meta.len() <= MAX_RECORD_BYTES => fs::read(path).map(Some),
        Ok(_) => Ok(None),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error),
    }
}

fn run_name(name: &str) -> bool {
    !name.is_empty() && name.len() <= 128 && name.bytes().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_'))
}

pub(crate) fn plain_metadata(path: &Path) -> io::Result<fs::Metadata> {
    let metadata = fs::symlink_metadata(path)?;
    #[cfg(windows)]
    let excluded = {
        use std::os::windows::fs::MetadataExt;
        const REPARSE_POINT_OR_OFFLINE: u32 = 0x400 | 0x1000;
        metadata.file_attributes() & REPARSE_POINT_OR_OFFLINE != 0
    };
    #[cfg(not(windows))]
    let excluded = metadata.file_type().is_symlink();
    if excluded { Err(io::Error::new(io::ErrorKind::InvalidInput, "log path is a reparse point or offline")) } else { Ok(metadata) }
}
