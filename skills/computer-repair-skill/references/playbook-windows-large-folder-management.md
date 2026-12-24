---
name: windows-large-folder-management
description: Discover, lazily size, and safely offload selected Windows system or application folders
platform: windows
last_reviewed: 2026-12-24
author: computer-repair-skill-maintainers
source: local
---

# Windows Large Folder Management

## When to activate
Use when the user wants to find large Windows folders, inspect known application-data locations, or move a selected folder to another local volume.

## Quick check
Read [windows-storage-inventory](playbook-windows-storage-inventory.md) for the initial storage map. Record the volume, exact path, owner, synchronization/backup state, reparse-point state, and whether the user wants inventory only, a move, or deletion. Keep these goals separate.

## Standard diagnostic path

### 1. Start with a cheap inventory
Use `win_path_inventory` to list approved system folders (Desktop, Documents, Downloads, Pictures, Videos), known application-data templates, and user-added custom folders. Return metadata first: path, type, last-write time, item count estimate, and a size state of `pending` rather than recursively blocking the whole interface.

Never add the whole user profile, `AppData`, `ProgramData`, `Windows`, a drive root, a browser profile, a VM disk, or a chat database as a generic folder. Known application templates must point to a specific child directory and include an owner and redlines.

### 2. Lazy-size expensive paths
After the initial list is visible, run bounded asynchronous size scans with `win_directory_size` and report progress, errors, permission skips, and reparse points separately. Load application-data templates only when the user requests them; this avoids an unbounded HDD scan and prevents a stale scan from overwriting a refreshed result.

Use [windows-storage-scan.md](windows-storage-scan.md) for coverage fields and snapshot drill-down. Scan limits and display limits are different: an unmeasured child remains `pending/unknown`, and a truncated tree cannot be used to verify the entire folder.

For a migrated folder, show the Junction and the verified target volume separately. Measure the approved target directly once, never by following the link during traversal. Attribute those bytes only to the target volume. Label historical sizes with their timestamp if the volume is offline. Report retained source backups separately and measure the actual free-space change.

For each folder classify it as `system-managed`, `application-state`, `regenerable-cache`, `synchronized-user-data`, `backup/VM`, or `unknown`. A large result remains report-only until the owner and desired action are clear.

### 3. Plan a move or cleanup
For an offload that must preserve the original path, activate [windows-application-migration](playbook-windows-application-migration.md). Show exact source/target paths, bytes, filesystem, free-space reserve, process locks, backup status, link type, and rollback. Ordinary file offload without path preservation follows the copy/verify/confirm sequence in [windows-disk-space-recovery](playbook-windows-disk-space-recovery.md); do not impose a Junction. For a cache cleanup, activate [windows-application-cleanup](playbook-windows-application-cleanup.md) instead of deleting by extension or size.

For synchronized folders, databases, mail stores, game libraries, VM disks, credentials, and chat data, require an owner-specific backup and application shutdown plan. Do not treat a template match as proof that a directory is safe to remove.

For Git workspaces, build outputs, service data or models, apply [windows-storage-data-guards.md](windows-storage-data-guards.md) before proposing any move or cleanup. Preserve linked worktrees and shared Git metadata; ignored content is not automatically regenerable.

### 4. Maintain templates and reports
Store custom-folder and application-template definitions as versioned, atomically written data. A template must include the literal path rule, owner, category, exclusions, last review date, and whether it is eligible for migration, cleanup, or inventory only. Keep reports privacy-preserving: paths may be redacted and file contents are never needed for sizing.

## Verification
Re-run the same path inventory and size scan after an approved move. Verify byte totals, original workflow, synchronization state and manifest. For a Junction, verify the exact target. For a redirected Known Folder, check the Windows location and localized display name. Report inaccessible entries, locked files, stale templates and folders whose size changed during scanning.

## Caveats
- Lazy sizing improves responsiveness but can be stale; record scan start/end times and do not use an old size for a destructive plan.
- Windows Shell known folders can be redirected through supported settings; a Junction is not always compatible with OneDrive or enterprise policy.
- Application caches and profiles often share a parent. Keep cache-only and user-state paths as separate template entries.

## Escalation
Escalate unknown folders under system roots, reparse-point chains, active databases, cloud-provider placeholders, VM images, filesystem errors, or any scan that requires broad administrator access.

## Tools referenced
- `win_path_inventory`
- `win_directory_size`
- `win_path_metadata`
- `win_junction_inspect`
- `win_json_atomic_write`
- `ui_spa`
- `shell_run`
