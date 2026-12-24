---
name: windows-application-cleanup
description: Audit and clean regenerable Windows app caches or duplicates while preserving profiles, chat data, and credentials
platform: windows
last_reviewed: 2026-12-24
author: computer-repair-skill-maintainers
source: local
---

# Windows Application Cleanup

## When to activate
Use for a named application's cache growth, WeChat received-file duplication, browser cache growth, package caches, or a request to reclaim application storage safely.

### 相邻流程：存储与迁移集群

「C 盘满了」会同时命中下面六个流程。先确认用户的真实诉求，命中错了就改路由，不要在本流程里硬做别的流程的事：

- 只想知道空间被谁占了（只读盘点） → [windows-storage-inventory](playbook-windows-storage-inventory.md)
- 确认是缓存或重复文件 → [windows-application-cleanup](playbook-windows-application-cleanup.md) ← **本流程**
- 要把应用或数据挪到别的盘 → [windows-application-migration](playbook-windows-application-migration.md)
- 迁移后出现幽灵链接或要回滚 → [windows-migration-history-recovery](playbook-windows-migration-history-recovery.md)
- 只想安全释放系统盘，不动应用 → [windows-disk-space-recovery](playbook-windows-disk-space-recovery.md)
- 空间确实不够，要动分区（风险最高） → [windows-partition-resize-audit](playbook-windows-partition-resize-audit.md)

完整分流表见 [playbook-index.md](playbook-index.md)。

## Quick check
Identify the application, version, profile/account, exact data root, current processes, synchronization state, and backup status. Use `win_app_data_ls` and `win_process_list`; do not assume a path from a README or another machine.

Before proposing any deletion, read [cleanup-protocol.md](cleanup-protocol.md) and, for a Winapp2-style or community rule file, [rule-source-contract.md](rule-source-contract.md). Treat the rule as data to review, not as execution authorization.

## Standard diagnostic path

### 1. Establish the data boundary
Separate `cache`, `logs`, `thumbnails`, `shader/download cache` and other regenerable scopes from profile databases, chat history, favorites, cookies, credentials, account keys and user-created media. For WeChat, keep chat databases, favorites, Moments data, `CustomEmotion` and any unverified account directory out of automatic cleanup.

If the application is not running, still check for helper processes and background sync. Never force-kill a process as an implicit cleanup step.

For Git projects, dependencies/build outputs, model stores, service databases or virtual disks, first read [windows-storage-data-guards.md](windows-storage-data-guards.md). Ignored files may contain unique data; a clean working tree or stopped service does not prove that a target is disposable.

### 2. Detect duplicate files conservatively
When the request is duplicate cleanup, group candidates by size, then compare a bounded prefix hash, then a full SHA-256 hash with `win_file_hash`. Only equal size and full hash make a duplicate candidate. Show every path, timestamp, owner and hash; never choose “shortest path” or “oldest file” as an irreversible rule without user approval.

Apparent size is an upper bound on reclaimable space. NTFS hard links, volume Data Deduplication and sparse files let several paths share the same blocks, so deleting one path may free far less than its reported size. Check the link count before promising a recovery figure, and state the uncertainty when it cannot be determined.

### 3. Use explicit scopes
Prefer the owning application's documented cleanup or a reviewed, version-specific scope. Do not recursively match `*.tmp`, `*.cache`, `node_modules`, or an entire application root. A scope must state its positive targets and redlines, and must be safe when a directory is absent or a junction is present.

Treat game and embedded browser folders named `*_cache` as mixed data until proven otherwise. Preserve account state, site storage, offline content and saved games. Prefer the app's cache-only control. If the control also clears site data, stop and explain the difference.

For each reviewed rule, run a read-only preview first. Show the concrete files, registry values, exclusions, warnings, total bytes and locked/skipped items. If a rule cannot distinguish cache from profile state, keep it report-only.

### 4. Stage a reversible action
After the user approves the exact list, close the application through its normal UI or let the user do so. Move files to the Windows Recycle Bin or an isolated quarantine directory with `win_recycle_path`; do not use permanent deletion. Write an undo manifest containing original path, size, SHA-256, timestamp and destination. Use a backup first when the boundary touches account or chat data.

Re-check each path and hash immediately before moving it. Stop the item if it changed, escaped the approved root or the backup could not be read. Never turn this playbook into a silent scheduled delete; unattended runs may produce inventory or preview reports only.

## Verification
Re-scan the same scopes, compare byte counts and duplicate groups, and launch the application or its relevant workflow. Verify that the undo manifest and Recycle Bin/quarantine entries exist. Report skipped locked files instead of retrying with force.

Use [windows-storage-scan.md](windows-storage-scan.md) to report processed bytes separately from the measured volume free-space delta. Same-volume Recycle Bin/quarantine entries still consume space; do not empty them as an implicit verification step.

## Caveats
- Browser `Login Data`, `Cookies`, `Web Data`, profile preferences and extension stores are not caches.
- Package-manager caches should be cleaned through the package manager when available.
- Recycle Bin recovery is not a backup; retain a verified backup for chat, mail and synchronized data.
- Unknown application directories remain in `windows-storage-inventory` until the owner and redlines are known.

## Escalation
Escalate when the app has no documented data boundary, the target is synchronized or encrypted, hashes change during scanning, or a cleanup would require administrator access to a protected system directory.

## Tools referenced
- `win_app_data_ls`
- `win_process_list`
- `win_file_hash`
- `win_recycle_path`
- `win_clear_app_cache`
- `ui_spa`
