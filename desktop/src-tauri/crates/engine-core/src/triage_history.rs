use std::{fs, io, path::PathBuf, sync::Mutex, time::SystemTime};

use chrono::{DateTime, SecondsFormat, Utc};
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::{contracts, ops_runner::unique_token};

const HISTORY_LIMIT: usize = 90;

#[derive(Debug, Deserialize, Serialize)]
pub struct TriageRecord {
    pub recorded_at: String,
    pub engine_version: String,
    pub report: Value,
}

pub struct TriageHistory {
    directory: PathBuf,
    gate: Mutex<()>,
}

impl TriageHistory {
    pub fn new(directory: PathBuf) -> Self {
        Self {
            directory,
            gate: Mutex::new(()),
        }
    }

    pub fn record(&self, report: &Value) -> io::Result<()> {
        contracts::validate_triage(report).map_err(invalid_record)?;
        let _guard = self.gate.lock().map_err(invalid_record)?;
        let record = TriageRecord {
            recorded_at: DateTime::<Utc>::from(SystemTime::now())
                .to_rfc3339_opts(SecondsFormat::Millis, true),
            engine_version: report["version"].as_str().unwrap_or_default().to_owned(),
            report: report.clone(),
        };

        fs::create_dir_all(&self.directory)?;
        let name = format!("triage-{}-{:08x}", unique_token(), std::process::id());
        let staging = self.directory.join(format!("{name}.tmp"));
        fs::write(
            &staging,
            serde_json::to_vec(&record).map_err(invalid_record)?,
        )?;
        if let Err(error) = fs::rename(&staging, self.directory.join(format!("{name}.json"))) {
            let _ = fs::remove_file(&staging);
            return Err(error);
        }

        for expired in self.files()?.into_iter().skip(HISTORY_LIMIT) {
            match fs::remove_file(expired) {
                Ok(()) => (),
                Err(error) if error.kind() == io::ErrorKind::NotFound => (),
                Err(error) => return Err(error),
            }
        }
        Ok(())
    }

    pub fn list(&self) -> io::Result<Vec<TriageRecord>> {
        let _guard = self.gate.lock().map_err(invalid_record)?;
        let mut records = Vec::new();
        for path in self.files()?.into_iter().take(HISTORY_LIMIT) {
            let bytes = match fs::read(path) {
                Ok(bytes) => bytes,
                Err(error) if error.kind() == io::ErrorKind::NotFound => continue,
                Err(error) => return Err(error),
            };
            if let Ok(record) = serde_json::from_slice::<TriageRecord>(&bytes) {
                if contracts::validate_triage(&record.report).is_ok() {
                    records.push(record);
                }
            }
        }
        Ok(records)
    }

    fn files(&self) -> io::Result<Vec<PathBuf>> {
        let entries = match fs::read_dir(&self.directory) {
            Ok(entries) => entries,
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
            Err(error) => return Err(error),
        };
        let mut files = Vec::new();
        for entry in entries {
            let Ok(entry) = entry else { continue };
            if entry.file_type().map(|t| t.is_file()).unwrap_or(false) && is_record_name(&entry.file_name().to_string_lossy())
            {
                files.push(entry.path());
            }
        }
        files.sort_unstable_by(|left, right| right.cmp(left));
        Ok(files)
    }
}

fn is_record_name(name: &str) -> bool {
    let Some((token, process)) = name
        .strip_prefix("triage-")
        .and_then(|name| name.strip_suffix(".json"))
        .and_then(|name| name.split_once('-'))
    else {
        return false;
    };
    token.len() == 32
        && process.len() == 8
        && token
            .bytes()
            .chain(process.bytes())
            .all(|byte| byte.is_ascii_hexdigit())
}

fn invalid_record(error: impl std::fmt::Display) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, error.to_string())
}
