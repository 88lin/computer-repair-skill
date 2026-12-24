#!/usr/bin/env bash
set -euo pipefail

skill_name="computer-repair-skill"
target="codex"
destination=""
force=0

# 输出命令帮助，说明目标目录是 Skills 根目录而不是最终 Skill 目录。
usage() {
  cat <<'EOF'
用法: ./scripts/install.sh [选项]

选项:
  --target <codex|claude|agents|custom>  Agent 预设，默认 codex
  --destination <path>                  覆盖预设的 Skills 根目录
  --force                               备份现有版本后更新
  -h, --help                            显示帮助
EOF
}

# 统一输出错误并返回非零状态。
fail() {
  printf '错误：%s\n' "$1" >&2
  exit 1
}

while (($# > 0)); do
  case "$1" in
    --target)
      (($# >= 2)) || fail "--target 缺少参数。"
      target="$2"
      shift 2
      ;;
    --destination)
      (($# >= 2)) || fail "--destination 缺少参数。"
      destination="$2"
      shift 2
      ;;
    --force)
      force=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      fail "未知参数：$1"
      ;;
  esac
done

case "$target" in
  codex|claude|agents|custom) ;;
  *) fail "不支持的 target：$target" ;;
esac

# 展开常见的用户目录写法，避免在引号中把波浪号当成普通字符。
expand_user_path() {
  case "$1" in
    "~") printf '%s\n' "$HOME" ;;
    "~/"*) printf '%s/%s\n' "$HOME" "${1:2}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# 选择各 Agent 的默认 Skills 根目录，也允许显式目录覆盖预设。
resolve_skills_root() {
  if [[ -n "$destination" ]]; then
    expand_user_path "$destination"
    return
  fi

  case "$target" in
    codex) printf '%s/skills\n' "${CODEX_HOME:-$HOME/.codex}" ;;
    claude) printf '%s/skills\n' "${CLAUDE_HOME:-$HOME/.claude}" ;;
    agents) printf '%s/.agents/skills\n' "$HOME" ;;
    custom) fail "target 为 custom 时必须提供 --destination。" ;;
  esac
}

assert_skill_bundle() {
  local root="$1" links required line routes=0
  local route_pattern='\]\((playbook-[a-z0-9-]+\.md)\)'
  links="$(find "$root" -type l -print)" || fail "无法检查 Skill 目录：$root"
  [[ -z "$links" ]] || fail "Skill 包含链接：$links"
  for required in SKILL.md LICENSE NOTICE agents/openai.yaml scripts/git_storage_audit.py \
    references/{playbook-index,playbook-authoring,safety-policy,cleanup-protocol,rule-source-contract,tool-contract}.md \
    references/{tools-windows,tools-linux,tools-macos,windows-storage-scan,windows-storage-data-guards}.md; do
    [[ -f "$root/$required" && -s "$root/$required" ]] || fail "Skill 必需文件缺失或为空：$required"
  done
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ $route_pattern ]]; then
      required="references/${BASH_REMATCH[1]}"
      [[ -f "$root/$required" && -s "$root/$required" ]] || fail "Playbook 缺失或为空：$required"
      routes=$((routes + 1))
    fi
  done < "$root/references/playbook-index.md"
  ((routes > 0)) || fail "未找到有效的 Playbook 路由。"
}

repo_dir="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)"
source_dir="$repo_dir/skills/$skill_name"
[[ ! -L "$repo_dir/skills" && ! -L "$source_dir" ]] || fail "Skill 源目录不能为链接。"
assert_skill_bundle "$source_dir"

requested_root="$(resolve_skills_root)"
requested_root="$(expand_user_path "$requested_root")"
# Reject symlinks (including dangling links) before normalizing away their identity.
assert_no_links() {
  local cursor="$1"
  while [[ -n "$cursor" && "$cursor" != / ]]; do
    [[ ! -L "$cursor" ]] || fail "安装路径包含符号链接：$cursor。请使用实际目录或原管理工具。"
    [[ ! "$cursor" -ef "$source_dir" ]] || fail "安装目录与 Skill 源目录重叠。"
    cursor="${cursor%/*}"
  done
}
[[ "$requested_root" = /* ]] || requested_root="$PWD/$requested_root"
assert_no_links "$requested_root"
mkdir -p -- "$requested_root"
skills_root="$(CDPATH= cd -- "$requested_root" && pwd -P)"
target_path="$skills_root/$skill_name"
case "$skills_root/" in "$source_dir/"*) fail "安装目录与 Skill 源目录重叠。" ;; esac
case "$source_dir/" in "$target_path/"*) fail "安装目录与 Skill 源目录重叠。" ;; esac
lock_path="$skills_root/.computer-repair-skill.install.lock"
mkdir -- "$lock_path" || fail "已有安装正在进行或上次中断遗留了锁：$lock_path"
stage_path=""
backup_path=""
backup_moved=0

# 异常退出时只清理本次创建的临时目录，并在需要时恢复原版本。
on_exit() {
  status=$?
  trap - EXIT

  if [[ -n "$stage_path" && -d "$stage_path" ]]; then
    rm -rf -- "$stage_path"
  fi

  if ((status != 0 && backup_moved == 1)) && [[ ! -e "$target_path" && ! -L "$target_path" ]]; then
    mv -- "$backup_path" "$target_path" || {
      printf '自动恢复失败；原版本保留在：%s\n' "$backup_path" >&2
      rmdir -- "$lock_path"
      exit 1
    }
    printf '安装失败，已恢复原版本：%s\n' "$target_path" >&2
  fi

  rmdir -- "$lock_path"
  exit "$status"
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

assert_no_links "$target_path"
target_existed=0
if [[ -e "$target_path" ]]; then
  [[ -d "$target_path" ]] || fail "目标不是目录：$target_path"
  ((force == 1)) || fail "目标已存在：$target_path。未做任何覆盖；确认更新时请显式添加 --force。"
  target_existed=1
fi
stage_path="$(mktemp -d "$skills_root/.$skill_name.install.XXXXXX")"

printf '正在验证并暂存 Skill：%s\n' "$source_dir"
cp -R -- "$source_dir"/. "$stage_path"/
assert_skill_bundle "$stage_path"

if ((target_existed)); then
  assert_no_links "$target_path"
  [[ -d "$target_path" ]] || fail "安装期间目标发生变化，停止覆盖。"
  backup_root="$(dirname -- "$skills_root")/external/$skill_name/backups"
  assert_no_links "$backup_root"
  [[ ! "$(dirname -- "$backup_root")" -ef "$target_path" ]] || fail "备份目录与安装目录重叠，请选择其他 Skills 根目录。"
  mkdir -p -- "$backup_root"
  backup_slot="$(mktemp -d "$backup_root/$(date '+%Y%m%d-%H%M%S').XXXXXX")"
  backup_path="$backup_slot/$skill_name"
  mv -- "$target_path" "$backup_path"
  backup_moved=1
  printf '旧版本已备份到：%s\n' "$backup_path"
fi

[[ ! -e "$target_path" && ! -L "$target_path" ]] || fail "目标在安装期间出现，停止覆盖：$target_path"
mv -- "$stage_path" "$target_path"
stage_path=""

printf '安装完成：%s\n' "$target_path"
printf '请重启或刷新 Agent 的 Skills 列表后使用 %s。\n' "$skill_name"
