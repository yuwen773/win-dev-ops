use std::path::{Path, PathBuf};
use std::process::Command;

#[derive(Debug, Clone, serde::Serialize)]
pub struct RuntimeHealth {
    pub pwsh_path: Option<String>,
    pub version: Option<String>,
    pub supported: bool,
    pub install_hint: Option<String>,
    pub scripts_root: String,
}

pub const INSTALL_HINT: &str =
    "Install PowerShell 7 with `winget install --id Microsoft.PowerShell -e`, then re-detect.";

fn candidate_paths() -> Vec<PathBuf> {
    // System install locations first: PATH entries are user-writable and must not
    // become the trust anchor for the PowerShell interpreter (audit R1).
    let mut candidates = Vec::new();
    for (variable, suffix) in [
        ("ProgramFiles", "PowerShell/7"),
        ("ProgramFiles(x86)", "PowerShell/7"),
        ("LOCALAPPDATA", "Microsoft/PowerShell/7"),
    ] {
        if let Ok(base) = std::env::var(variable) {
            candidates.push(PathBuf::from(base).join(suffix).join("pwsh.exe"));
        }
    }
    if let Ok(path) = std::env::var("PATH") {
        for entry in std::env::split_paths(&path) {
            if entry.is_absolute() {
                candidates.push(entry.join("pwsh.exe"));
            }
        }
    }
    candidates
}

fn probe_version(path: &Path) -> Option<String> {
    let mut command = Command::new(path);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x0800_0000);
    }
    let output = command
        .args(["-NoLogo", "-NoProfile", "-Command", "$PSVersionTable.PSVersion.ToString()"])
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let version = String::from_utf8_lossy(&output.stdout).trim().to_string();
    if version.is_empty() {
        None
    } else {
        Some(version)
    }
}

fn is_supported(version: &str) -> bool {
    version
        .split('.')
        .next()
        .and_then(|major| major.parse::<u32>().ok())
        .is_some_and(|major| major >= 7)
}

pub fn detect_pwsh() -> Option<(PathBuf, String)> {
    detect_candidates(candidate_paths())
}

fn detect_candidates(candidates: impl IntoIterator<Item = PathBuf>) -> Option<(PathBuf, String)> {
    for candidate in candidates {
        if !candidate.is_file() {
            continue;
        }
        if let Some(version) = probe_version(&candidate) {
            if is_supported(&version) {
                return Some((candidate, version));
            }
        }
    }
    None
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    #[test]
    fn the_probe_can_be_run_again_after_power_shell_becomes_available() {
        let missing = std::env::temp_dir().join(crate::ops_runner::unique_token()).join("pwsh.exe");
        assert!(detect_candidates([missing.clone()]).is_none());
        let Some((installed, expected_version)) = detect_pwsh() else {
            // No PowerShell 7 on this machine: skip instead of panicking so the
            // rest of the suite still runs (audit C3).
            return;
        };
        let (path, version) = detect_candidates([missing, installed.clone()]).unwrap();
        assert_eq!(path, installed);
        assert_eq!(version, expected_version);
    }
}

pub fn check_environment(scripts_root: &Path) -> RuntimeHealth {
    let detected = detect_pwsh();
    RuntimeHealth {
        pwsh_path: detected.as_ref().map(|(path, _)| path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| "pwsh.exe".into())),
        version: detected.as_ref().map(|(_, version)| version.clone()),
        supported: detected.is_some(),
        install_hint: detected.is_none().then(|| INSTALL_HINT.to_string()),
        scripts_root: scripts_root.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| "skills".into()),
    }
}
