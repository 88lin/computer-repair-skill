# Windows 工具映射

默认使用 PowerShell。先确认当前宿主运行的是 Windows PowerShell 5.1 还是 PowerShell 7；优先调用带 `-LiteralPath`、`-ErrorAction Stop` 和结构化对象输出的 cmdlet。

占位符 `<HOST>`、`<DOMAIN>`、`<URL>`、`<PID>`、`<SERVICE>`、`<PRINTER>`、`<APP>` 和 `<PATH>` 必须替换成已验证的字面值。不要把尖括号原样交给 Shell。

## 网络

| Playbook 工具 | 推荐实现 | 风险 |
|---|---|---|
| `win_network_info` | `Get-NetIPConfiguration`、`Get-NetRoute`、`Get-DnsClientServerAddress` | 只读 |
| `win_ping` | `ping.exe -n <COUNT> <HOST>` | 只读 |
| `win_dns_check` | `Resolve-DnsName -Name '<DOMAIN>' -ErrorAction Stop` | 只读 |
| `win_http_check` | `Invoke-WebRequest -Uri '<URL>' -Method Head -MaximumRedirection 5 -TimeoutSec 15 -UseBasicParsing` | 只读联网 |
| `win_flush_dns` | `ipconfig.exe /flushdns` | 可逆变更，先确认 |

网络快照：

```powershell
Get-NetIPConfiguration |
  Select-Object InterfaceAlias, InterfaceDescription, NetProfile, IPv4Address, IPv4DefaultGateway, DNSServer

Get-NetRoute -DestinationPrefix '0.0.0.0/0' |
  Sort-Object RouteMetric |
  Select-Object -First 5 InterfaceAlias, NextHop, RouteMetric, State

Get-DnsClientServerAddress -AddressFamily IPv4 |
  Select-Object InterfaceAlias, ServerAddresses
```

HTTP 检查需要记录状态码、最终 URL 和耗时。目标不支持 `HEAD` 时改用 `GET`，限制响应体读取范围。

## 打印机

| Playbook 工具 | 推荐实现 | 风险 |
|---|---|---|
| `win_printer_list` | `Get-Printer` | 只读 |
| `win_print_queue` | `Get-PrintJob -PrinterName '<PRINTER>'` | 只读 |
| `win_cancel_print_jobs` | `Get-PrintJob -PrinterName '<PRINTER>' \| Remove-PrintJob` | 高影响，先列出作业并确认 |
| `win_restart_spooler` | `Restart-Service -Name Spooler` | 会中断打印，先确认 |

```powershell
Get-Printer |
  Select-Object Name, DriverName, PortName, PrinterStatus, Shared

Get-PrintJob -PrinterName '<PRINTER>' |
  Select-Object ID, DocumentName, UserName, JobStatus, Size, SubmittedTime
```

## 性能与存储

| Playbook 工具 | 推荐实现 | 风险 |
|---|---|---|
| `win_system_info` | 查询 `Win32_OperatingSystem`、`Win32_ComputerSystem`、`Win32_Processor` | 只读 |
| `win_process_list` | `Get-Process`，分别按 CPU 和工作集排序 | 只读 |
| `win_disk_usage` | 优先查询 `Win32_LogicalDisk`；`Storage` 模块可用时补充 `Get-Volume` | 只读 |
| `win_directory_size` | 对已确认的字面目录做有深度/时间预算的递归大小扫描，跳过 Junction 和其他 reparse point；返回完整度、跳过范围及 logical/allocated 指标，测不到则标未知 | 只读但可能较慢 |
| `win_kill_process` | `Stop-Process -Id <PID>` | 高影响，确认 PID 和用途 |
| `win_clear_caches` | 先测量并枚举具体缓存目录，再删除明确条目 | 高影响，读取安全策略 |

```powershell
$os = Get-CimInstance Win32_OperatingSystem
$computer = Get-CimInstance Win32_ComputerSystem
$cpu = Get-CimInstance Win32_Processor
[pscustomobject]@{
  Caption = $os.Caption
  Version = $os.Version
  Build = $os.BuildNumber
  LastBoot = $os.LastBootUpTime
  MemoryGB = [math]::Round($computer.TotalPhysicalMemory / 1GB, 2)
  CPU = ($cpu.Name -join '; ')
}

Get-Process |
  Sort-Object WorkingSet64 -Descending |
  Select-Object -First 15 Id, ProcessName, CPU,
    @{n='WorkingSetMB';e={[math]::Round($_.WorkingSet64 / 1MB, 1)}}

Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' |
  Select-Object DeviceID, VolumeName, FileSystem, Size, FreeSpace,
    @{n='SizeGB';e={[math]::Round($_.Size / 1GB, 1)}},
    @{n='FreeGB';e={[math]::Round($_.FreeSpace / 1GB, 1)}}
```

需要卷健康、BitLocker 或分区细节时再尝试 `Get-Volume`。若 `Storage` 模块加载失败，继续使用 CIM 结果并明确缺少的字段。

大目录分析按 [windows-storage-scan.md](windows-storage-scan.md) 区分扫描/展示限制、复用本地索引和核算实际释放量。`Size` / `FreeSpace` 的原始字节用于比较，GB 仅供展示。普通枚举不是 NTFS MFT/ReFS 原始扫描；已安装且经过审查的扫描器可作为可选能力，先核对后端、版本、权限与读取范围，失败时明确披露降级，不能假设宿主自带该工具。

CPU 字段通常是进程累计 CPU 时间，不等同于瞬时百分比。需要瞬时负载时使用性能计数器并标注采样窗口。

## 应用与日志

| Playbook 工具 | 推荐实现 | 风险 |
|---|---|---|
| `win_app_list` | 读取 HKLM/HKCU 的 Uninstall 注册表项 | 只读 |
| `win_app_logs` | `Get-WinEvent` 查询 Application 日志 | 只读 |
| `win_app_data_ls` | 对 `%APPDATA%`、`%LOCALAPPDATA%` 的具体应用目录使用 `Get-ChildItem` | 只读 |
| `win_clear_app_cache` | 检查并关闭应用后清理具体缓存子目录 | 高影响，读取安全策略 |
| `win_move_file` | `Move-Item -LiteralPath '<SOURCE>' -Destination '<DESTINATION>'` | 状态变更，先确认并检查目标冲突；跨卷时不是原子操作 |
| `win_path_metadata` | `Get-Item -LiteralPath '<PATH>'`，输出类型、大小、属性、reparse/link target 和时间 | 只读 |
| `win_path_lock_check` | 对已确认目录的文件做非破坏性占用检查，并与进程快照交叉验证；无法确认时返回 unknown | 只读但可能较慢 |
| `win_copy_verify` | `robocopy.exe '<SOURCE>' '<TARGET>' /E /COPY:DAT /DCOPY:DAT /XJ /R:1 /W:1`，再比较文件数、字节和抽样/全量哈希 | 状态变更，先确认 |
| `win_junction_create` | `New-Item -ItemType Junction -Path '<LINK>' -Target '<TARGET>'`，随后读取并核对目标 | 状态变更，先确认 |
| `win_junction_inspect` | 读取 `Attributes`/`LinkType`/`Target`，必要时对字面路径执行 `fsutil reparsepoint query` | 只读 |
| `win_junction_remove` | 复核字面路径确为已批准的目录联接，且仍指向该批次记录的目标后，用 `[System.IO.Directory]::Delete($linkPath, $false)` 仅移除联接本身 | 状态变更，先确认 |

执行 `win_copy_verify` 前检查源和目标的所有路径组件、重解析点和云端占位符。`/XJ` 不能代替完整的链接检查，`/COPY:DAT` 也不复制 ACL、所有者或审核信息。预先确认目标权限符合数据要求，需要保留而无法验证时停止。立即记录 `robocopy` 的 `$LASTEXITCODE`，8 及以上表示有复制失败。0 到 7 仍需核对跳过、额外项和不匹配项，逐项对照相对路径、空目录、零字节文件、大小和必要哈希。无法解释的差异禁止切换。

仅在同卷内用 `Move-Item` 切换到已确认空缺的路径。跨卷移动可能失败或变成复制后删除，中断时可能只留下部分副本。跨卷搬迁先复制、校验，再按对应流程确认切换和原件保留期限。不要在校验后自动回收原件。

```powershell
$uninstallRoots = @(
  'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
Get-ItemProperty $uninstallRoots -ErrorAction SilentlyContinue |
  Where-Object DisplayName |
  Select-Object DisplayName, DisplayVersion, Publisher, InstallDate |
  Sort-Object DisplayName

Get-WinEvent -FilterHashtable @{
  LogName = 'Application'
  StartTime = (Get-Date).AddHours(-2)
} -ErrorAction Stop |
  Select-Object -First 100 TimeCreated, LevelDisplayName, ProviderName, Id, Message
```

日志量大时先按时间、Provider、事件级别和事件 ID 缩小范围。

## 应用生命周期

| Playbook 工具 | 推荐实现 | 风险 |
|---|---|---|
| `win_package_inventory` | `winget list --source winget`、`Get-AppxPackage`、卸载注册表项，分别保留来源和包 ID | 只读 |
| `win_package_metadata` | `winget show --id '<ID>' --exact` 或官方源页面；对安装器补充签名和 SHA-256 | 只读联网 |
| `win_file_signature` | `Get-AuthenticodeSignature -LiteralPath '<PATH>'` | 只读 |
| `win_persistence_snapshot` | 组合 `Win32_Service`、`Win32_StartupCommand`、`Get-ScheduledTask` 和已确认的注册表项 | 只读 |
| `win_package_install` | 对已确认的精确 ID 使用 `winget install --id '<ID>' --exact` 或用户选定的 Chocolatey 包；保留来源与版本 | 高影响，先确认 |
| `win_package_uninstall` | 对已确认的精确 ID 使用 `winget uninstall --id '<ID>' --exact`、原生卸载器或 `Remove-AppxPackage -Package '<FULL_NAME>'` | 高影响，先确认 |

不要把 `winget`、Chocolatey、Appx 和注册表卸载项的显示名称直接拼接进
Shell。先列出精确 ID、发布者、版本、来源和卸载字符串，再通过结构化参数
执行。若 `winget` 不存在，报告缺失并让用户选择官方安装路径；不要自动下载
未知 App Installer、远程脚本或未签名二进制。

## 存储、策略与恢复

| Playbook 工具 | 推荐实现 | 风险 |
|---|---|---|
| `win_path_inventory` | 对已确认的字面路径使用 `Get-ChildItem -LiteralPath`，限制深度并跳过 reparse point | 只读但可能较慢 |
| `win_file_hash` | 对明确文件使用 `Get-FileHash -Algorithm SHA256` | 只读 |
| `win_recycle_path` | 使用宿主的回收站能力或 `Microsoft.VisualBasic.FileIO.FileSystem`，只传入已确认的字面路径 | 高影响，先确认 |
| `win_registry_snapshot` | `reg.exe export '<KEY>' '<BACKUP_FILE>' /y`，备份文件放在已确认的隔离目录 | 可逆变更，先确认目标 |
| `win_registry_query` | 读取已确认的 HKLM/HKCU 注册表键和值，限制到卸载、发布者、应用和文件关联子树 | 只读 |
| `win_json_atomic_write` | 写入同目录临时 JSON、刷盘、保留旧副本后原子替换；不写入秘密 | 可逆变更，先确认目标 |
| `win_operation_log` | 向已确认的隔离 JSON 日志追加操作、路径、结果、字节和恢复位置，原子轮转 | 可逆变更，先确认目标 |
| `win_scheduled_task_list` | `Get-ScheduledTask`，按 TaskPath、TaskName、State 和 Actions 输出 | 只读 |
| `win_policy_list` | 读取明确的 `HKLM/HKCU:\Software\Policies` 子项和浏览器策略页 | 只读 |
| `win_recovery_image_scan` | 对写保护的磁盘镜像调用宿主的取证/恢复工具，报告输出到独立目标卷 | 只读；源盘禁止写入 |
| `win_volume_inventory` | `Get-Disk`、`Get-Partition`、`Get-Volume`，必要时补充 `Win32_LogicalDisk` | 只读 |
| `win_bitlocker_status` | `Get-BitLockerVolume`；家庭版或命令不可用时记录缺失并使用设置界面核对 | 只读 |

目录清单只报告路径、类型、大小、时间、扩展名比例和计数。不要为了解释未知目录而读取文件正文；如需外部模型分析，只发送去标识化元数据和最多 20 条相对路径样本。

Git 仓库、构建目录、模型和服务持久数据按 [windows-storage-data-guards.md](windows-storage-data-guards.md) 追加只读检查。已安装 Python 3.10+ 和 Git 时可调用随 Skill 分发的 [git_storage_audit.py](../scripts/git_storage_audit.py)，获取有界 JSON、逐项退出状态和本地数据风险；缺少依赖时按参考中的原生命令回退，不自动安装。`complete` 只表示本地检查完成，不证明远端备份或允许删除。

## 系统诊断与服务

| Playbook 工具 | 推荐实现 | 风险 |
|---|---|---|
| `win_system_summary` | 组合系统、磁盘、网络和启动时间查询 | 只读 |
| `win_read_file` | `Get-Content -LiteralPath '<PATH>'`，先检查大小 | 只读 |
| `win_read_log` | `Get-WinEvent` 或对明确文本日志使用 `Get-Content -Tail` | 只读 |
| `shell_run` | 使用宿主终端执行 PowerShell 或 `cmd.exe` 命令 | 按具体输入分类 |
| `win_startup_programs` | 查询 `Win32_StartupCommand` 和常见 Run 注册表项 | 只读 |
| `win_service_list` | `Get-Service`，需要时补充 `Win32_Service` | 只读 |
| `win_restart_service` | `Restart-Service -Name '<SERVICE>'` | 会中断依赖，先确认 |
| `win_pnp_device_list` | `Get-PnpDevice` 与 `Get-PnpDeviceProperty -KeyName 'DEVPKEY_Device_HardwareIds'` | 只读 |
| `win_driver_inventory` | `Get-CimInstance Win32_PnPSignedDriver`，按设备实例筛选 | 只读 |

```powershell
Get-CimInstance Win32_StartupCommand |
  Select-Object Name, Command, Location, User

Get-CimInstance Win32_Service |
  Select-Object Name, DisplayName, State, StartMode, StartName, PathName
```

读取文件前使用 `Get-Item -LiteralPath '<PATH>'` 获取类型和大小。二进制、超大文件或凭据文件只读取诊断所需的元数据。

计划任务的启用/禁用/导入优先使用任务计划程序的原生接口（`ScheduledTasks` 模块或任务计划 COM），保留原始 XML；服务的查询与启动类型变更使用 `Get-Service`/`Set-Service`/`sc.exe`。不要通过 WMI 创建或修改服务，也不要用注册表直写替代服务 API——它会绕过依赖校验和 SCM 状态，且难以回滚。

## 管理员权限

- 先用普通权限完成诊断。
- 需要管理员权限时展示单条准确命令、原因、影响和回滚。
- 使用宿主的提升机制或由用户在管理员终端执行，不打开长期高权限会话。
- 重启 Windows Update、BITS、打印和网络服务前记录原始状态。
- 不用 `Remove-Item`、`rmdir` 或扩展名通配符替代 `win_recycle_path`；不对 `C:\`、用户根目录、浏览器 profile 或应用数据根目录做递归删除。
- 清空回收站使用 `Clear-RecycleBin` 或系统界面，并先确认没有仍需回滚的清理批次依赖它；不要直接删除 `C:\$Recycle.Bin` 内容，那会绕过每用户回收元数据并摧毁恢复入口。
