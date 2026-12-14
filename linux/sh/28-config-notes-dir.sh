#!/usr/bin/env bash
# https://github.com/half0wl/dotfiles
#
# 28-config-notes-dir.sh
#
# Symlink agent artifact/plan directories into the Obsidian notes vault so
# they can be read and searched alongside regular notes without creating a
# separate vault or placing .obsidian/ inside agent state directories.
#
# Usage:
#   ./28-config-notes-dir.sh [--dry-run] [--yes]
#
# Config (symlinked from conf/):
#   ~/Documents/notes/blueprints/Index.base   obsidian/blueprints.base
#
# Links:
#   ~/Documents/notes/blueprints/agy     -> ~/.gemini/antigravity-cli/brain
#   ~/Documents/notes/blueprints/claude  -> ~/.claude/plans
#
# Notes:
#   * Reload Obsidian (Ctrl+P -> Reload app without saving) after first run
#     so its file watcher picks up the new symlinks.
#   * In Obsidian (Settings -> Files and links -> Excluded files), you can
#     hide agy scratch/metadata noise with:
#       /blueprints\/agy\/.*\/scratch\//
#       /blueprints\/agy\/.*\.metadata\.json$/
#   * If ~/Documents/notes is a git repo, add blueprints/agy and
#     blueprints/claude to its .gitignore.

set -euo pipefail
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/_lib.sh"

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

NOTES_DIR="$HOME/Documents/notes"
BLUEPRINTS_DIR="$NOTES_DIR/blueprints"

# Symlinks created under $BLUEPRINTS_DIR: "name|target"
LINKS=(
  "agy|$HOME/.gemini/antigravity-cli/brain"
  "claude|$HOME/.claude/plans"
)

# ---------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------

ensure_dir() { # dir
  local dir=$1
  if [[ -d $dir ]]; then
    skip "$(pretty "$dir") exists"
  elif [[ -e $dir || -L $dir ]]; then
    die "$(pretty "$dir") exists but is not a directory"
  else
    apply "create $(pretty "$dir")" mkdir -p -- "$dir"
  fi
}

prepare_dirs() {
  step "Directories"
  local entry target
  ensure_dir "$NOTES_DIR"
  ensure_dir "$BLUEPRINTS_DIR"
  for entry in "${LINKS[@]}"; do
    target=${entry#*|}
    ensure_dir "$target"
  done
}

link_blueprints() {
  step "Blueprints"
  local entry name target
  LINK_CHANGED=0
  for entry in "${LINKS[@]}"; do
    name=${entry%%|*}
    target=${entry#*|}
    ensure_link "$target" "$BLUEPRINTS_DIR/$name"
  done
  link_conf obsidian/blueprints.base "$BLUEPRINTS_DIR/Index.base"

  if ((LINK_CHANGED && !DRY_RUN)); then
    info "reload Obsidian if open so it picks up the new symlinks"
  fi
}

main() {
  lib_init "Obsidian notes vault symlinks" "$@"
  no_extra_args
  require_user

  prepare_dirs
  link_blueprints
}

main "$@"
