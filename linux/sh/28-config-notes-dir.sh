#!/usr/bin/env bash
# https://github.com/half0wl/dotfiles
#
# 28-config-notes-dir.sh
#
# Link shared proposals to the Obsidian notes vault.
#
# Usage:
#   ./28-config-notes-dir.sh [--dry-run] [--yes]
#
#   ~/Documents/notes/proposals -> ~/.agents/proposals

set -euo pipefail
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/_lib.sh"

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

NOTES_DIR="$HOME/Documents/notes"
PROPOSALS_DIR="$HOME/.agents/proposals"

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
  ensure_dir "$NOTES_DIR"
  ensure_dir "$PROPOSALS_DIR"
}

link_proposals() {
  step "Proposals"
  ensure_link "$PROPOSALS_DIR" "$NOTES_DIR/proposals"

  if ((LINK_CHANGED && !DRY_RUN)); then
    info "reload Obsidian if open so it picks up the new symlink"
  fi
}

main() {
  lib_init "Obsidian notes vault symlink" "$@"
  no_extra_args
  require_user

  prepare_dirs
  link_proposals
}

main "$@"
