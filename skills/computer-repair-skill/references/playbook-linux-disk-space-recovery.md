---
name: linux-disk-space-recovery
description: Reclaim Linux disk space and inodes by measuring filesystems, cleaning native caches, and verifying services
platform: linux
last_reviewed: 2026-12-24
author: computer-repair-skill-maintainers
source: local
---

# Linux Disk Space Recovery

## When to activate
User reports a full filesystem, inode exhaustion, package/update failures, runaway logs, container storage growth, or asks to reclaim Linux disk space safely.

## Quick check
Identify the filesystem, actual mount point, device and environment (host, container, VM or WSL). With GNU tools, run `df -B1 -T -- '<MOUNT>'` and `df -i -- '<MOUNT>'` separately through `linux_disk_usage`. Substitute the verified literal path. Record available bytes and inodes with timestamps. If a tool lacks these options, record its native units and rounding. Mark unavailable counters as unknown.

## Standard diagnostic path

### 1. Distinguish bytes from inodes
- Bytes full: measure directory and file sizes.
- Inodes full: count file-heavy directories and identify the creating workload.
- Filesystem appears full but `du` is smaller: check deleted-open files, snapshots, reserved blocks, mount boundaries, and hidden data beneath mounts.

### 2. Measure within one filesystem
Review nested mounts first. A same-device bind mount can cross the approved boundary despite `-x`. Exclude such paths or inspect only verified children. With GNU tools, measure allocated bytes in the approved tree:
```bash
du -x -d 1 -B1 -- '<MOUNT>'
```

Capture the exit status and access errors before sorting the results. Omit the root total when ranking children. The depth limit controls the displayed rows, not how far the scan reads. Set a time budget and mark inaccessible, timed-out or missing subtrees as incomplete. Never use a partial scan to approve deletion.

### 3. Check deleted-open files
When `df` and `du` disagree, run `lsof +L1` if available. A process can hold disk blocks after a file is unlinked.

Restarting or signaling that process is a service-impacting action. Identify the process and owner, preserve logs if needed, and obtain approval.

### 4. Inspect common managed stores
Measure before cleanup:
- systemd journal: `journalctl --disk-usage`
- package manager caches and obsolete packages
- container images, layers, volumes, and build cache
- application logs and crash dumps
- old kernels through the package manager
- language/package caches owned by the user
- VM images, database files, backups, and snapshots

Use the owning tool's read-only listing or documented dry run. For Docker, verify the engine context first and inspect `docker system df -v`. Preserve stopped containers and their writable layers until ownership and recoverability are established. A prune command can delete data. Do not use it for inventory or remove files directly from managed stores.

### 5. Propose a tiered cleanup
Show exact targets, owner, last use, regeneration path, expected bytes/inodes, and rollback:
1. Rotated or expired logs through the logging system.
2. Package caches through the active package manager.
3. Confirmed unused container/build artifacts through the container engine.
4. Application caches after stopping or closing the owner.
5. User-selected data copied to verified storage.

Protect home content, credentials, databases, active container volumes, backups, cloud mounts, and unknown state directories.

### 6. Execute with checkpoints
Obtain approval for concrete targets. Follow `safety-policy.md` before deletion: literal paths, prior inspection, no hidden indirection, and post-action verification.

For remote systems, preserve enough free space for logs and package operations before attempting larger repairs. Avoid restarting the service carrying the current session without a recovery path.

## Verification
Repeat the same measurements on the same mount and retry the original workflow. Report before/after available bytes and inodes separately from bytes processed. Same-filesystem Trash and quarantine retain the files and their blocks. Verify every service whose logs, cache, packages, or process state changed.

## Caveats
- Sparse files, snapshots, reflinks, reserved blocks, and copy-on-write storage complicate apparent sizes.
- Container storage and databases require owner-aware cleanup.
- Deleting a file held open by a process does not release space until the handle closes.
- Log growth may immediately return unless the source failure or retention policy is corrected.

## Key signals
- Inodes 100%, bytes available -> too many files.
- `df` much larger than `du` -> deleted-open files, snapshots, reserved space, or mount effects.
- `/var/log` regrows -> diagnose the emitting service.
- Container store dominates -> inventory images, containers, build cache, and volumes separately.

## Tools referenced
- `linux_disk_usage`
- `linux_process_list`
- `linux_read_log`
- `shell_run`

## Escalation
Escalate filesystem errors, read-only remounts, database growth, storage-device faults, snapshot ambiguity, or recurrent exhaustion with mount details, measurements, service ownership, and current backup status.
