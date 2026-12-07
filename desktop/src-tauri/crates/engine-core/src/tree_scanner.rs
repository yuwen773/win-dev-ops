use std::{
    fs, io,
    path::{Component, Path, PathBuf},
    sync::{
        atomic::{AtomicBool, AtomicUsize, Ordering},
        mpsc,
    },
    thread,
};

use serde::Serialize;

#[derive(Serialize, Debug)]
pub struct DirNode {
    pub path: PathBuf,
    pub depth: usize,
    pub bytes: u64,
    pub files: u64,
    pub complete: bool,
}

impl DirNode {
    fn add(&mut self, bytes: u64, files: u64, complete: bool) {
        self.bytes = self.bytes.saturating_add(bytes);
        self.files = self.files.saturating_add(files);
        self.complete &= complete;
    }
}

pub fn scan_directory_sizes(
    root: &Path,
    max_depth: usize,
    cancelled: &AtomicBool,
    mut emit: impl FnMut(DirNode),
) -> io::Result<()> {
    check_cancelled(cancelled)?;
    validate_root(root)?;
    let (mut total, branches) = read_directory(root.to_owned(), 0, cancelled)?;
    let workers = thread::available_parallelism()
        .map_or(1, |count| count.get())
        .min(8)
        .min(branches.len());
    let next_branch = AtomicUsize::new(0);
    thread::scope(|scope| -> io::Result<()> {
        let (sender, receiver) = mpsc::sync_channel(workers);
        for _ in 0..workers {
            let sender = sender.clone();
            let branches = &branches;
            let next_branch = &next_branch;
            scope.spawn(move || {
                while !cancelled.load(Ordering::Relaxed) {
                    let Some(branch) = branches.get(next_branch.fetch_add(1, Ordering::Relaxed))
                    else {
                        break;
                    };
                    if sender
                        .send(scan_branch(branch, max_depth, cancelled))
                        .is_err()
                    {
                        break;
                    }
                }
            });
        }
        drop(sender);
        for branch in receiver {
            let nodes = branch?;
            let first = &nodes[0];
            total.add(first.bytes, first.files, first.complete);
            if max_depth >= 1 {
                for node in nodes {
                    check_cancelled(cancelled)?;
                    emit(node);
                }
            }
        }
        Ok(())
    })?;
    check_cancelled(cancelled)?;
    emit(total);
    Ok(())
}

fn scan_branch(root: &Path, max_depth: usize, cancelled: &AtomicBool) -> io::Result<Vec<DirNode>> {
    let mut rows: Vec<(Option<usize>, DirNode)> = Vec::new();
    let mut pending = vec![(root.to_owned(), None, 1)];
    while let Some((path, parent, depth)) = pending.pop() {
        check_cancelled(cancelled)?;
        let (node, children) = read_directory(path, depth, cancelled)?;
        let index = if depth <= max_depth.max(1) {
            rows.push((parent, node));
            rows.len() - 1
        } else {
            let index = parent.expect("directory below returned depth has a parent row");
            rows[index].1.add(node.bytes, node.files, node.complete);
            index
        };
        pending.extend(
            children
                .into_iter()
                .map(|child| (child, Some(index), depth + 1)),
        );
    }
    for index in (1..rows.len()).rev() {
        let (parent, child) = &rows[index];
        let (bytes, files, complete) = (child.bytes, child.files, child.complete);
        let parent = parent.expect("only the branch root has no parent row");
        rows[parent].1.add(bytes, files, complete);
    }
    Ok(rows.into_iter().map(|(_, node)| node).collect())
}

fn read_directory(
    path: PathBuf,
    depth: usize,
    cancelled: &AtomicBool,
) -> io::Result<(DirNode, Vec<PathBuf>)> {
    let mut node = DirNode {
        path,
        depth,
        bytes: 0,
        files: 0,
        complete: true,
    };
    let mut children = Vec::new();
    let directory = fs::symlink_metadata(&node.path).and_then(|metadata| {
        if skip_entry(&metadata) || !metadata.is_dir() {
            Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "directory is a reparse point, offline, or unavailable",
            ))
        } else {
            fs::read_dir(&node.path)
        }
    });
    let directory = match directory {
        Ok(directory) => directory,
        Err(error) if depth == 0 => return Err(error),
        Err(_) => {
            node.complete = false;
            return Ok((node, children));
        }
    };
    for entry in directory {
        check_cancelled(cancelled)?;
        match entry.and_then(|entry| Ok((entry.path(), entry.metadata()?))) {
            Ok((_, metadata)) if skip_entry(&metadata) => (),
            Ok((path, metadata)) if metadata.is_dir() => children.push(path),
            Ok((_, metadata)) if metadata.is_file() => node.add(metadata.len(), 1, true),
            Ok(_) => (),
            Err(_) => node.complete = false,
        }
    }
    Ok((node, children))
}

fn validate_root(root: &Path) -> io::Result<()> {
    if !root.is_absolute() || root.components().any(|part| part == Component::ParentDir) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "an absolute directory path is required",
        ));
    }
    #[cfg(windows)]
    if !matches!(root.components().next(), Some(Component::Prefix(prefix)) if matches!(prefix.kind(), std::path::Prefix::Disk(_) | std::path::Prefix::VerbatimDisk(_)))
    {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "a drive-letter path is required",
        ));
    }
    let mut path = PathBuf::new();
    for part in root.components() {
        path.push(part.as_os_str());
        if matches!(part, Component::Normal(_)) && skip_entry(&fs::symlink_metadata(&path)?) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "directory path crosses a reparse point or offline entry",
            ));
        }
    }
    Ok(())
}

fn check_cancelled(cancelled: &AtomicBool) -> io::Result<()> {
    if cancelled.load(Ordering::Relaxed) {
        return Err(io::Error::new(
            io::ErrorKind::Interrupted,
            "directory scan cancelled",
        ));
    }
    Ok(())
}

fn skip_entry(metadata: &fs::Metadata) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        const REPARSE_POINT: u32 = 0x400;
        const OFFLINE: u32 = 0x1000;
        metadata.file_attributes() & (REPARSE_POINT | OFFLINE) != 0
    }
    #[cfg(not(windows))]
    metadata.file_type().is_symlink()
}
