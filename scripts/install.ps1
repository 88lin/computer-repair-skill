[CmdletBinding()]
param(
    [ValidateSet("codex", "claude", "agents", "custom")]
    [string]$Target = "codex",

    [string]$Destination,

    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$SkillName = "computer-repair-skill"

function Expand-InstallPath {
    <# 将环境变量、用户目录和相对路径转换为可审计的绝对路径。 #>
    param([Parameter(Mandatory = $true)][string]$Path)

    $userProfile = [Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)

    if ($expanded -eq "~") {
        $expanded = $userProfile
    }
    elseif ($expanded.StartsWith("~/") -or $expanded.StartsWith("~\")) {
        $expanded = Join-Path $userProfile $expanded.Substring(2)
    }

    if (-not [IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path (Get-Location).Path $expanded
    }

    return [IO.Path]::GetFullPath($expanded)
}

function Get-SkillsRoot {
    <# 按 Agent 预设选择 Skills 根目录；自定义模式必须显式给出目录。 #>
    param(
        [Parameter(Mandatory = $true)][string]$AgentTarget,
        [string]$CustomDestination
    )

    if (-not [string]::IsNullOrWhiteSpace($CustomDestination)) {
        return Expand-InstallPath $CustomDestination
    }

    $userProfile = [Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)
    switch ($AgentTarget) {
        "codex" {
            $agentHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $userProfile ".codex" }
        }
        "claude" {
            $agentHome = if ($env:CLAUDE_HOME) { $env:CLAUDE_HOME } else { Join-Path $userProfile ".claude" }
        }
        "agents" {
            $agentHome = Join-Path $userProfile ".agents"
        }
        "custom" {
            throw "Target 为 custom 时必须提供 -Destination。"
        }
        default {
            throw "不支持的 Target：$AgentTarget"
        }
    }

    return Expand-InstallPath (Join-Path $agentHome "skills")
}

function Copy-SkillToStage {
    <# 先完整复制到临时目录，避免半完成的 Skill 被 Agent 发现。 #>
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Stage
    )

    New-Item -ItemType Directory -Path $Stage -Force | Out-Null
    Get-ChildItem -LiteralPath $Source -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $Stage -Recurse -Force
    }

    Assert-SkillBundle $Stage
}

function Assert-SkillBundle {
    param([string]$Root)

    # 逐层检查，避免旧版 PowerShell 递归复制时跟随 Junction。
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($Root)
    while ($pending.Count) {
        foreach ($item in Get-ChildItem -LiteralPath $pending.Pop() -Force) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Skill 包含链接或 Junction：$($item.FullName)"
            }
            if ($item.PSIsContainer) { $pending.Push($item.FullName) }
        }
    }
    $required = @(
        "SKILL.md", "LICENSE", "NOTICE", "agents/openai.yaml", "scripts/git_storage_audit.py",
        "references/playbook-index.md", "references/playbook-authoring.md", "references/safety-policy.md",
        "references/cleanup-protocol.md", "references/rule-source-contract.md", "references/tool-contract.md",
        "references/tools-windows.md", "references/tools-linux.md", "references/tools-macos.md",
        "references/windows-storage-scan.md", "references/windows-storage-data-guards.md"
    )
    $index = Get-Content -LiteralPath (Join-Path $Root "references/playbook-index.md") -Raw -Encoding UTF8
    $routes = [regex]::Matches($index, '\]\((playbook-[a-z0-9-]+\.md)\)')
    if (-not $routes.Count) { throw "未找到有效的 Playbook 路由。" }
    $required += foreach ($route in $routes) { "references/" + $route.Groups[1].Value }
    foreach ($name in $required) {
        $file = Get-Item -LiteralPath (Join-Path $Root $name) -Force -ErrorAction SilentlyContinue
        if (-not $file -or $file.PSIsContainer -or -not $file.Length) {
            throw "Skill 必需文件缺失或为空：$name"
        }
    }
}

function Assert-NoLinkedAncestor {
    param([Parameter(Mandatory = $true)][string]$Path)
    # Get-Item also finds dangling junctions; Test-Path alone does not.
    $cursor = $Path
    while ($cursor) {
        $item = Get-Item -LiteralPath $cursor -Force -ErrorAction SilentlyContinue
        if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "安装路径包含链接或 Junction：$cursor。请使用实际目录，链接安装应由原管理工具更新。"
        }
        $parent = Split-Path $cursor -Parent
        if ($parent -eq $cursor) { break }
        $cursor = $parent
    }
}

function Test-PathWithin {
    param([string]$Path, [string]$Root)
    $base = $Root.TrimEnd([char[]]"\/")
    return $Path.Equals($base, [StringComparison]::OrdinalIgnoreCase) -or
        $Path.StartsWith($base + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)
}

$sourcePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\skills\$SkillName"))
if (-not (Test-Path -LiteralPath (Join-Path $sourcePath "SKILL.md") -PathType Leaf)) {
    throw "找不到 Skill 源目录：$sourcePath"
}

$skillsRoot = Get-SkillsRoot -AgentTarget $Target -CustomDestination $Destination
$targetPath = Join-Path $skillsRoot $SkillName
Assert-NoLinkedAncestor $targetPath
Assert-NoLinkedAncestor $sourcePath
if ((Test-PathWithin $skillsRoot $sourcePath) -or (Test-PathWithin $sourcePath $targetPath)) {
    throw "安装目录与 Skill 源目录重叠，已停止：$targetPath"
}
Assert-SkillBundle $sourcePath

New-Item -ItemType Directory -Path $skillsRoot -Force | Out-Null
$lockPath = Join-Path $skillsRoot ".computer-repair-skill.install.lock"
# CreateNew is atomic; Directory.CreateDirectory (used by New-Item) is idempotent.
# Bash's mkdir lock also refuses this existing file, so both installers coordinate.
$installLock = [IO.File]::Open($lockPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
$stagePath = Join-Path $skillsRoot (".{0}.install-{1}" -f $SkillName, [Guid]::NewGuid().ToString("N"))
$backupPath = $null
$backupMoved = $false
$installed = $false

try {
    Assert-NoLinkedAncestor $targetPath
    $targetExists = Test-Path -LiteralPath $targetPath
    if ($targetExists -and -not (Test-Path -LiteralPath $targetPath -PathType Container)) {
        throw "目标不是目录，已停止：$targetPath"
    }
    if ($targetExists -and -not $Force) {
        throw "目标已存在：$targetPath。未做任何覆盖；确认更新时请显式添加 -Force。"
    }
    Write-Host "正在验证并暂存 Skill：$sourcePath"
    Copy-SkillToStage -Source $sourcePath -Stage $stagePath

    if ($targetExists) {
        Assert-NoLinkedAncestor $targetPath
        if (-not (Test-Path -LiteralPath $targetPath -PathType Container)) {
            throw "安装期间目标发生变化，停止覆盖：$targetPath"
        }
        $backupRoot = Join-Path (Split-Path $skillsRoot.TrimEnd([char[]]"\/") -Parent) "external\$SkillName\backups"
        if ((Test-PathWithin $backupRoot $targetPath) -or (Test-PathWithin $backupRoot $sourcePath)) {
            throw "备份目录与安装目录或源码重叠，请选择其他 Skills 根目录：$backupRoot"
        }
        Assert-NoLinkedAncestor $backupRoot
        New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
        $backupPath = Join-Path $backupRoot ("{0}-{1}" -f (Get-Date -Format "yyyyMMdd-HHmmssfff"), [Guid]::NewGuid().ToString("N"))
        Move-Item -LiteralPath $targetPath -Destination $backupPath
        $backupMoved = $true
        Write-Host "旧版本已备份到：$backupPath"
    }

    Assert-NoLinkedAncestor $targetPath
    if (Test-Path -LiteralPath $targetPath) { throw "目标在安装期间出现，停止覆盖：$targetPath" }
    Move-Item -LiteralPath $stagePath -Destination $targetPath
    $installed = $true
}
catch {
    if ($backupMoved -and -not (Test-Path -LiteralPath $targetPath) -and (Test-Path -LiteralPath $backupPath)) {
        Move-Item -LiteralPath $backupPath -Destination $targetPath
        Write-Warning "安装失败，已恢复原版本：$targetPath"
    }
    throw
}
finally {
    try {
        if (-not $installed -and (Test-Path -LiteralPath $stagePath)) {
            Assert-NoLinkedAncestor $stagePath
            if (-not (Test-PathWithin $stagePath $skillsRoot)) { throw "暂存目录越界，拒绝清理。" }
            Remove-Item -LiteralPath $stagePath -Recurse -Force
        }
    }
    finally {
        $installLock.Dispose()
        Remove-Item -LiteralPath $lockPath -Force
    }
}

Write-Host "安装完成：$targetPath"
Write-Host "请重启或刷新 Agent 的 Skills 列表后使用 $SkillName。"
