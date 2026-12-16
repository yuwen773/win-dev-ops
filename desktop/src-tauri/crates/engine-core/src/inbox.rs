use std::{fs, io::{self, Write}, path::{Path, PathBuf}, sync::Mutex};

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::{contracts, ops_runner::unique_token, run_index::plain_metadata};

#[derive(Debug, Serialize, Deserialize)]
pub struct InboxRequest {
    schema_version: u32,
    pub request_id: String,
    pub submitted_by: String,
    pub submitted_at: String,
    pub domain: String,
    pub title: String,
    pub reason: String,
    #[serde(skip_serializing)]
    plan: Value,
    #[serde(skip_deserializing)]
    pub approval_started: bool,
    #[serde(skip_deserializing)]
    pub approved_preview_id: Option<String>,
}

pub struct Inbox {
    directory: PathBuf,
    gate: Mutex<()>,
}

/// Comparable epoch-second key for RFC3339 stamps. Offsets are applied, so
/// `+08:00` and `Z` spellings sort by instant, not lexicographically (audit C10).
fn instant_key(value: &str) -> i64 {
    fn days_from_civil(y: i64, m: u32, d: u32) -> i64 {
        let y_adj = if m <= 2 { y - 1 } else { y };
        let era = if y_adj >= 0 { y_adj } else { y_adj - 399 } / 400;
        let yoe = y_adj - era * 400;
        let mp = ((m + 9) % 12) as i64;
        let doy = (153 * mp + 2) / 5 + d as i64 - 1;
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
        era * 146097 + doe - 719468
    }
    let parse = |s: &str, a: usize, b: usize| s.get(a..b).and_then(|p| p.parse::<i64>().ok());
    let (Some(y), Some(mo), Some(d), Some(h), Some(mi), Some(se)) = (
        parse(value, 0, 4), parse(value, 5, 7), parse(value, 8, 10),
        parse(value, 11, 13), parse(value, 14, 16), parse(value, 17, 19),
    ) else {
        return i64::MIN;
    };
    let rest = &value[19.min(value.len())..];
    let offset: i64 = if rest.starts_with('Z') || rest.starts_with('z') {
        0
    } else if let Some(sign) = rest.find(['+', '-']).filter(|&i| i == 0 || rest[..i].starts_with('.')) {
        let sign_mul: i64 = if rest.as_bytes()[sign] == b'-' { -1 } else { 1 };
        let body = &rest[sign + 1..];
        let oh: i64 = body.get(0..2).and_then(|p| p.parse().ok()).unwrap_or(0);
        let om: i64 = body.get(3..5).and_then(|p| p.parse().ok()).unwrap_or(0);
        sign_mul * (oh * 3600 + om * 60)
    } else {
        0
    };
    days_from_civil(y, mo as u32, d as u32) * 86400 + h * 3600 + mi * 60 + se - offset
}

impl Inbox {
    pub fn new(directory: PathBuf) -> Self {
        Self { directory, gate: Mutex::new(()) }
    }

    pub fn list(&self) -> io::Result<Vec<InboxRequest>> {
        let _guard = self.gate.lock().map_err(invalid)?;
        for state in ["pending", "completed", "rejected"] {
            let directory = self.directory.join(state);
            if !directory.exists() {
                fs::create_dir_all(&directory)?;
            }
            if !plain_metadata(&directory)?.is_dir() { return Err(invalid("invalid inbox directory")); }
        }
        let pending = self.directory.join("pending");
        let mut records = Vec::new();
        let mut entries = fs::read_dir(&pending)?.collect::<io::Result<Vec<_>>>()?;
        entries.sort_unstable_by_key(|entry| entry.file_name());
        for entry in entries {
            let path = entry.path();
            if path.extension().and_then(|extension| extension.to_str()) != Some("json") { continue; }
            if !plain_metadata(&path).is_ok_and(|metadata| metadata.is_file()) { continue; }
            let mut request = match read_request(&path) {
                Ok(request) => request,
                Err(error) if error.kind() == io::ErrorKind::NotFound => continue,
                Err(error) if error.kind() == io::ErrorKind::InvalidData => {
                    self.reject_file(&path, &error.to_string())?;
                    continue;
                }
                Err(error) => return Err(error),
            };
            let file = request_file(&request.request_id)?;
            let canonical = pending.join(&file);
            if self.directory.join("completed").join(&file).exists()
                || self.directory.join("rejected").join(&file).exists()
                || (path != canonical && canonical.exists())
            {
                self.reject_file(&path, "duplicate request_id")?;
                continue;
            }
            if path != canonical {
                fs::rename(&path, canonical)?;
            }
            let claim = self.claim_path(&request.request_id)?;
            request.approval_started = fs::symlink_metadata(&claim).is_ok();
            if plain_metadata(&claim).is_ok_and(|meta| meta.is_file() && meta.len() == 32) {
                request.approved_preview_id = fs::read_to_string(&claim).ok().filter(|id| valid_preview_id(id));
            }
            records.push(request);
        }
        records.sort_unstable_by(|left, right| instant_key(&right.submitted_at).cmp(&instant_key(&left.submitted_at)));
        Ok(records)
    }

    pub fn write_draft(&self, id: &str, work_dir: &Path) -> io::Result<PathBuf> {
        let _guard = self.gate.lock().map_err(invalid)?;
        if self.claim_path(id)?.exists() { return Err(invalid("this request has an execution claim")); }
        let request = read_request(&self.directory.join("pending").join(request_file(id)?))?;
        if request.request_id != id { return Err(invalid("request id does not match its record")); }
        let directory = work_dir.join("drafts");
        fs::create_dir_all(&directory)?;
        let path = directory.join(format!("{}.plan.json", unique_token()));
        fs::write(&path, serde_json::to_vec(&request.plan).map_err(invalid)?)?;
        Ok(path)
    }

    pub fn claim(&self, id: &str, preview_id: &str) -> io::Result<()> {
        let _guard = self.gate.lock().map_err(invalid)?;
        if !valid_preview_id(preview_id) { return Err(invalid("invalid preview id")); }
        if !self.directory.join("pending").join(request_file(id)?).is_file() {
            return Err(io::Error::new(io::ErrorKind::NotFound, "pending request no longer exists"));
        }
        let claim = self.claim_path(id)?;
        if let Some(existing) = read_claim(&claim)? {
            if existing == preview_id { return Ok(()); }
            if valid_preview_id(&existing) {
                return Err(invalid("request is claimed by a different preview"));
            }
            // Older releases published an empty claim before writing its preview ID.
            fs::remove_file(&claim)?;
        }

        let temporary = claim.with_extension(format!("{}.tmp", unique_token()));
        let publish = (|| -> io::Result<()> {
            let mut file = fs::OpenOptions::new().write(true).create_new(true).open(&temporary)?;
            file.write_all(preview_id.as_bytes())?;
            file.sync_all()?;
            drop(file);
            fs::hard_link(&temporary, &claim)
        })();
        let _ = fs::remove_file(&temporary);
        match publish {
            Ok(()) => Ok(()),
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => {
                match read_claim(&claim)? {
                    Some(existing) if existing == preview_id => Ok(()),
                    Some(_) => Err(invalid("request is claimed by a different preview")),
                    None => Err(error),
                }
            }
            Err(error) => Err(error),
        }
    }

    pub fn release_claim(&self, id: &str, preview_id: &str) -> io::Result<bool> {
        let _guard = self.gate.lock().map_err(invalid)?;
        if !valid_preview_id(preview_id) { return Err(invalid("invalid preview id")); }
        let claim = self.claim_path(id)?;
        let Some(existing) = read_claim(&claim)? else { return Ok(false); };
        if existing != preview_id && valid_preview_id(&existing) { return Ok(false); }
        fs::remove_file(claim)?;
        Ok(true)
    }

    pub fn complete(&self, id: &str) -> io::Result<()> {
        let _guard = self.gate.lock().map_err(invalid)?;
        if !self.claim_path(id)?.is_file() { return Err(invalid("no claim exists for this request")); }
        self.move_request(id, "completed")
    }

    pub fn reject(&self, id: &str) -> io::Result<()> {
        let _guard = self.gate.lock().map_err(invalid)?;
        if self.claim_path(id)?.exists() { return Err(invalid("execution must be reconciled before dismissal")); }
        self.move_request(id, "rejected")
    }

    fn claim_path(&self, id: &str) -> io::Result<PathBuf> {
        Ok(self.directory.join("pending").join(request_file(id)?).with_extension("claim"))
    }

    fn move_request(&self, id: &str, state: &str) -> io::Result<()> {
        let file = request_file(id)?;
        let destination = self.directory.join(state).join(&file);
        if destination.exists() { return Err(invalid("request id already resolved")); }
        fs::rename(self.directory.join("pending").join(file), destination)?;
        let claim = self.claim_path(id)?;
        if claim.exists() { fs::remove_file(claim)?; }
        Ok(())
    }

    fn reject_file(&self, source: &Path, reason: &str) -> io::Result<()> {
        let target = self.directory.join("rejected").join(format!("invalid-{}.json", unique_token()));
        fs::write(target.with_extension("reason.txt"), reason)?;
        fs::rename(source, target)
    }
}

fn valid_preview_id(id: &str) -> bool {
    id.len() == 32 && id.bytes().all(|byte| byte.is_ascii_digit() || matches!(byte, b'a'..=b'f'))
}

fn read_claim(path: &Path) -> io::Result<Option<String>> {
    match fs::read_to_string(path) {
        Ok(value) => Ok(Some(value)),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error),
    }
}

fn read_request(path: &Path) -> io::Result<InboxRequest> {
    let metadata = plain_metadata(path)?;
    if !metadata.is_file() || metadata.len() > 1024 * 1024 { return Err(invalid("invalid request file size")); }
    let mut request: InboxRequest = serde_json::from_slice(&fs::read(path)?).map_err(invalid)?;
    request.request_id.make_ascii_lowercase();
    request_file(&request.request_id)?;
    if request.schema_version != 1 || request.domain != "storage" {
        return Err(invalid("unsupported request schema or domain"));
    }
    if request.submitted_by.trim().is_empty() || request.submitted_by.len() > 200
        || request.title.trim().is_empty() || request.title.len() > 200
        || request.reason.trim().is_empty() || request.reason.len() > 4000
        || chrono::DateTime::parse_from_rfc3339(&request.submitted_at).is_err()
    {
        return Err(invalid("invalid request metadata"));
    }
    contracts::validate_plan_draft(&request.plan).map_err(invalid)?;
    Ok(request)
}

fn request_file(id: &str) -> io::Result<String> {
    if id.is_empty() || id.len() > 80 || !id.bytes().all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit() || matches!(byte, b'-' | b'_')) {
        return Err(invalid("invalid request_id"));
    }
    Ok(format!("request-{id}.json"))
}

fn invalid(error: impl std::fmt::Display) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, error.to_string())
}
