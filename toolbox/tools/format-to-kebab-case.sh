#!/usr/bin/env bash
#
# format-to-kebab-case.sh
# https://github.com/half0wl/dotfiles
#
# Renames files and directories in a Git repository to kebab-case.
#
# Names become lowercase words joined by hyphens: `MyFile.TXT` becomes
# `my-file.txt`, and `Some_Dir` becomes `some-dir`. camelCase and PascalCase
# words are split apart, and any run of other characters (spaces,
# underscores, punctuation) collapses into a single hyphen. Extensions are
# lowercased too. A leading dot is kept, so dotfiles stay hidden.
#
# snake_case is used instead wherever the name becomes an identifier in
# code: `.rs` and `.proto` files, and directories under a Rust crate's `src/`
# (a `src/` that sits next to a `Cargo.toml`). Names that a tool or
# convention requires, such as `Cargo.toml`, `LICENSE` and `README.md`, are
# left alone; `exempt_names` below has the full list. Directories listed in
# `exempt_dirs` (e.g. vendored code) are skipped along with everything in
# them.
#
# ONLY works on Git repositories. It checks every tracked file, plus
# untracked ones Git doesn't ignore, and every directory above them. Files
# deleted from disk but still tracked are skipped.
#
# This script always runs from the root of the Git repository it lives in
# regardless of where it's invoked in the repo's directory tree.
#
# It honors `.gitignore` (including nested ones), `.git/info/exclude`, &
# global excludes.
#
# Tracked paths are renamed with `git mv`, so Git sees a rename rather than
# a delete and an add. Untracked paths get a plain `mv`. Case-only renames
# (`Notes.md` -> `notes.md`) go through a temporary name, so they work on
# case-insensitive filesystems like macOS's. A path is never renamed onto
# one that already exists, and names that can't be converted (e.g. only
# punctuation, or a newline) are left for renaming by hand.
#
# References to renamed paths in other files (imports, links, `source`
# lines) are NOT updated. After renaming, the script lists the files that
# still mention each old name, so they can be fixed by hand.
#
# Works with the Bash 3.2 that macOS ships. Needs a `readlink` that supports
# `-f` (macOS 12.3+, or any GNU coreutils).
#
# Usage:
#
#   ./format-to-kebab-case.sh           Rename every path that breaks the
#                                       rules, in place, and print each one
#                                       as `old -> new`. Exits non-zero if
#                                       any rename was skipped.
#
#   ./format-to-kebab-case.sh --check   List paths that break the rules,
#                                       each with the name it should have.
#                                       Exits non-zero if any do, so it can
#                                       function as a CI gate or pre-commit
#                                       hook.
#
#   ./format-to-kebab-case.sh --count   Print a count of paths that break
#                                       the rules.
#
#   ./format-to-kebab-case.sh --help    Show a summary of the above.
#
# To use this script in other repositories:
#
#   1. Place `format-to-kebab-case.sh` anywhere in the repository.
#
#   2. Edit `exempt_names` below to match the names your tools require, and
#      `exempt_dirs` to list any directories to leave alone entirely.
#
set -euo pipefail

# Match bytes, not locale rules. In a UTF-8 locale, `[a-z]` can match
# letters like `é`, so a non-ASCII name would pass as kebab-case.
export LC_ALL=C

# Errors follow the usual Unix shape: "name: message" on stderr. Exit codes
# follow grep and diff: 1 means "found something" (paths that break the
# rules, or renames that were skipped) and 2 means trouble, so CI can tell
# the two apart.
prog="./$(basename -- "$0")"

die() {
  echo "$prog: $*" >&2
  exit 2
}

usage_error() {
  echo "$prog: $*" >&2
  echo "Try '$prog --help' for more information." >&2
  exit 2
}

show_help() {
  cat <<EOF
Usage: $prog [OPTION]...

Renames files and directories in a Git repository to kebab-case.

Names become lowercase words joined by hyphens: \`MyFile.TXT\` becomes
\`my-file.txt\`, and \`Some_Dir\` becomes \`some-dir\`. camelCase and PascalCase
words are split apart, and any run of other characters (spaces,
underscores, punctuation) collapses into a single hyphen. Extensions are
lowercased too. A leading dot is kept, so dotfiles stay hidden.

snake_case is used instead wherever the name becomes an identifier in
code: \`.rs\` and \`.proto\` files, and directories under a Rust crate's \`src/\`
(a \`src/\` that sits next to a \`Cargo.toml\`). Names that a tool or
convention requires, such as \`Cargo.toml\`, \`LICENSE\` and \`README.md\`, are
left alone, as are directories listed in the script's \`exempt_dirs\` and
everything in them.

ONLY works on Git repositories. It checks every tracked file, plus
untracked ones Git doesn't ignore, and every directory above them. It
always runs from the root of the Git repository it lives in, and honors
\`.gitignore\` (including nested ones), \`.git/info/exclude\`, & global
excludes.

Tracked paths are renamed with \`git mv\`, untracked ones with \`mv\`. A path
is never renamed onto one that already exists. References to renamed paths
in other files are NOT updated; the script lists the files that still
mention each old name instead.

Options:
      --check   List paths that break the rules, each with the name it
                should have, and rename nothing. Exits 1 if any do, so it
                can work as a CI gate or pre-commit hook.
      --count   Print how many paths break the rules, and rename nothing.
  -h, --help    Show this help.

<https://github.com/half0wl/dotfiles>
EOF
  exit 0
}

mode="write"
for arg in "$@"; do
  case "$arg" in
  --check | --count)
    if [ "$mode" != write ]; then
      usage_error "--check and --count can't be used together"
    fi
    mode="${arg#--}"
    ;;
  -h | --help) show_help ;;
  *) usage_error "unrecognized option '$arg'" ;;
  esac
done

# Find this file's real location. readlink -f follows symlinks (e.g. a copy
# linked onto PATH), and BASH_SOURCE names this file rather than whatever
# command started it.
script_path="$(readlink -f -- "${BASH_SOURCE[0]}")" ||
  die "readlink -f failed; it needs macOS 12.3+ or GNU coreutils"
script_dir="$(dirname -- "$script_path")"

# The repository root is the top of the git repository this file is in, not
# the one you happen to run it from.
if ! repo_root="$(git -C "$script_dir" rev-parse --show-toplevel \
  2>/dev/null)"; then
  die "$script_dir isn't in a git repository; run git init"
fi
cd "$repo_root"

# Exact names a tool or convention requires. These are skipped entirely,
# wherever they appear in the tree.
exempt_names=(
  Cargo.toml Cargo.lock LICENSE
  README.md AGENTS.md CLAUDE.md GLOSSARY.md SKILL.md _README.md
)

# Directories to leave alone entirely, e.g. vendored or generated code whose
# names you don't control. Each is a path from the repository root, such as
# `third_party` or `docs/Legacy_Site`. The directory's own name and
# everything under it are skipped; the directories above it are still
# checked.
exempt_dirs=(
)

# What a valid name looks like. The stem is lowercase words joined by `-`
# (kebab) or `_` (snake). Each extension after it is always kebab, so
# `my_module.rs` and `app.config.json` both pass, but `notes.MD` doesn't.
kebab_part='[a-z0-9]+(-[a-z0-9]+)*'
snake_part='[a-z0-9]+(_[a-z0-9]+)*'
ext_parts='(\.[a-z0-9]+(-[a-z0-9]+)*)*'

is_exempt_name() {
  local name=$1 e
  for e in "${exempt_names[@]}"; do
    if [[ "$name" == "$e" ]]; then
      return 0
    fi
  done
  return 1
}

# Tidy each exempt_dirs entry into the form git ls-files paths take: no
# leading `./` and no trailing `/`. An entry that isn't a directory gets a
# warning, since a typo there would quietly exempt nothing.
clean_exempt_dirs=()
for d in ${exempt_dirs[@]+"${exempt_dirs[@]}"}; do
  d=${d#./}
  while [[ "$d" == */ ]]; do
    d=${d%/}
  done
  if [[ -z "$d" ]]; then
    die "exempt_dirs has an empty entry; remove it"
  fi
  if [[ ! -d "$d" ]]; then
    echo "$prog: warning: exempt_dirs entry '$d' isn't a directory" >&2
  fi
  clean_exempt_dirs+=("$d")
done

# True when the path is an exempt directory or anything inside one.
is_in_exempt_dir() {
  local path=$1 d
  for d in ${clean_exempt_dirs[@]+"${clean_exempt_dirs[@]}"}; do
    if [[ "$path" == "$d" || "$path" == "$d"/* ]]; then
      return 0
    fi
  done
  return 1
}

# Convert one dot-free segment to the given separator style. In order: split
# camelCase (`myFile` -> `my-File`) and acronyms (`HTTPServer` ->
# `HTTP-Server`), lowercase it, turn every run of other characters into one
# hyphen, trim hyphens off both ends, then swap hyphens for underscores if
# the style is snake.
convert_segment() {
  local seg=$1 sep=$2
  printf '%s' "$seg" |
    sed -E 's/([a-z0-9])([A-Z])/\1-\2/g; s/([A-Z]+)([A-Z][a-z])/\1-\2/g' |
    tr '[:upper:]' '[:lower:]' |
    sed -E "s/[^a-z0-9]+/-/g; s/^-+//; s/-+\$//" |
    { if [[ "$sep" == _ ]]; then tr '-' '_'; else cat; fi; }
}

# Print the converted name; style is kebab or snake. The name is split on
# dots: the first segment (the stem) gets the style, and the rest
# (extensions) are always kebab. A leading dot is set aside and put back, so
# `.Env_Local` becomes `.env-local` rather than losing its dot. Splitting
# with read rather than an unquoted $name keeps a `*` in a name from being
# expanded as a glob.
convert_name() {
  local name=$1 style=$2 lead="" out="" sep=- i
  local -a segs=()
  if [[ "$style" == snake ]]; then
    sep=_
  fi
  if [[ "$name" == .* ]]; then
    lead=.
    name=${name#.}
  fi
  IFS=. read -r -a segs <<<"$name"
  if ((${#segs[@]} > 0)); then
    out=$(convert_segment "${segs[0]}" "$sep")
    for ((i = 1; i < ${#segs[@]}; i++)); do
      out+=.$(convert_segment "${segs[i]}" -)
    done
  fi
  printf '%s%s' "$lead" "$out"
}

# True when the name already follows the given style. A leading dot is
# allowed, as for dotfiles.
name_ok() {
  local name=$1 style=$2 part=$kebab_part
  if [[ "$style" == snake ]]; then
    part=$snake_part
  fi
  name=${name#.}
  [[ "$name" =~ ^${part}${ext_parts}$ ]]
}

# True when the directory sits under a Rust crate's src/ (a src/ directory
# next to a Cargo.toml). Rust turns those directory names into module
# paths, so they have to be valid identifiers.
under_rust_src() {
  local p=$1
  while [[ "$p" == */* ]]; do
    p=${p%/*}
    if [[ "${p##*/}" == src && -f "${p%/*}/Cargo.toml" ]]; then
      return 0
    fi
  done
  return 1
}

# Print which style a path must follow: snake for Rust module directories
# and `.rs` / `.proto` files, kebab for everything else. A symlink to a
# directory counts as a file here, since it's a single entry and not a
# module directory. Passing "$path/x" to under_rust_src checks the directory
# itself, so `src/` and everything below it match.
style_for() {
  local path=$1 name=${1##*/}
  if [[ -d "$path" && ! -L "$path" ]]; then
    if under_rust_src "$path/x"; then
      echo snake
      return
    fi
  else
    case "$name" in
    *.rs | *.proto)
      echo snake
      return
      ;;
    esac
  fi
  echo kebab
}

# Print the name a path should have, or fail if converting it doesn't give
# a valid name (e.g. it has empty segments like `a..b`). Some names are
# refused outright and left for renaming by hand:
#   - any character outside printable ASCII (e.g. `café.md`, or a newline),
#     since converting it would just drop letters;
#   - a stem that converts to nothing (e.g. `!!!.md`), which would otherwise
#     become `.md` and turn a normal file into a hidden one.
new_name_for() {
  local path=$1 name=${1##*/} style new
  if [[ "$name" == *[^\ -~]* ]]; then
    return 1
  fi
  style=$(style_for "$path")
  new=$(convert_name "$name" "$style")
  if [[ "$new" == .* && "$name" != .* ]]; then
    return 1
  fi
  if ! name_ok "$new" "$style"; then
    return 1
  fi
  printf '%s' "$new"
}

# Ask git which files count: tracked ones, plus untracked ones it doesn't
# ignore. -z gives raw paths, where the default would quote names with
# unusual characters (e.g. "caf\303\251.md") and they'd never match on disk.
# The listing goes to a temp file first, so a git failure stops the script
# instead of looking like an empty repository.
listing="$(mktemp)"
trap 'rm -f -- "$listing"' EXIT
git ls-files -z --cached --others --exclude-standard >"$listing" ||
  die "git couldn't list the repository's files (see its error above)"

# Files deleted from disk but still tracked are dropped. Symlinks are kept
# even when they point nowhere, since the link itself has a name.
files=()
while IFS= read -r -d '' f; do
  if [[ -e "$f" || -L "$f" ]]; then
    files+=("$f")
  fi
done <"$listing"

# Every path (file or directory) to check, each once. Git only lists files,
# so walk up from each one to emit the directories above it too, then let
# sort drop the repeats. The ${files[@]+...} form keeps Bash 3.2's `set -u`
# from treating an empty array as unset.
paths=()
while IFS= read -r -d '' p; do
  paths+=("$p")
done < <(
  for f in ${files[@]+"${files[@]}"}; do
    p=$f
    while :; do
      printf '%s\0' "$p"
      if [[ "$p" != */* ]]; then
        break
      fi
      p=${p%/*}
    done
  done | LC_ALL=C sort -zu
)

# Collect every path whose own name (not its parents') breaks the rules.
violations=()
for p in ${paths[@]+"${paths[@]}"}; do
  name=${p##*/}
  if is_exempt_name "$name" || is_in_exempt_dir "$p"; then
    continue
  fi
  if name_ok "$name" "$(style_for "$p")"; then
    continue
  fi
  violations+=("$p")
done

if [ "$mode" = count ]; then
  echo "${#violations[@]}"
  exit 0
fi

if [ "${#violations[@]}" -eq 0 ]; then
  exit 0
fi

# Print each path with the name it should have, and rename nothing. Exit 1
# so CI and pre-commit hooks fail.
if [ "$mode" = check ]; then
  for p in "${violations[@]}"; do
    if new_name=$(new_name_for "$p"); then
      printf '%s (expected %s)\n' "$p" "$new_name"
    else
      printf '%s (no valid name; rename by hand)\n' "$p"
    fi
  done
  exit 1
fi

# True when Git tracks the path, or for a directory, anything in it.
# :(literal) stops Git reading `*` or `[` in a name as a pattern that could
# match other files.
is_tracked() {
  [[ -n "$(git ls-files -- ":(literal)$1")" ]]
}

# Rename with git mv when Git tracks the path, so the rename is staged.
# Otherwise a plain mv.
move() {
  if is_tracked "$1"; then
    git mv -- "$1" "$2"
  else
    mv -- "$1" "$2"
  fi
}

lowercase() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

# True when two paths are the same entry spelled with different case. On a
# case-insensitive filesystem, `Notes.md` "exists" as `notes.md` too, and
# that's the file being renamed rather than one to protect.
same_entry() {
  [[ "$(lowercase "$1")" == "$(lowercase "$2")" && "$1" -ef "$2" ]]
}

# Rename deepest paths first, so parent paths stay valid while children move.
# Depth is the number of slashes in the path.
max_depth=0
for p in "${violations[@]}"; do
  slashes=${p//[^\/]/}
  if [ "${#slashes}" -gt "$max_depth" ]; then
    max_depth=${#slashes}
  fi
done
ordered=()
for ((depth = max_depth; depth >= 0; depth--)); do
  for p in "${violations[@]}"; do
    slashes=${p//[^\/]/}
    if [ "${#slashes}" -eq "$depth" ]; then
      ordered+=("$p")
    fi
  done
done

# Rename each path, skipping any that can't be done safely. A skip sets
# status to 1 but doesn't stop the rest from being renamed.
status=0
renamed_from=()
renamed_to=()
for p in "${ordered[@]}"; do
  if ! new_name=$(new_name_for "$p"); then
    echo "$prog: can't derive a valid name for $p; rename it by hand" >&2
    status=1
    continue
  fi

  dir=""
  if [[ "$p" == */* ]]; then
    dir="${p%/*}/"
  fi
  dest="$dir$new_name"

  if [[ -e "$dest" || -L "$dest" ]]; then
    # Never overwrite another entry. A case-only rename onto itself goes
    # through a temporary name, since a direct one is a no-op (or an error)
    # on a case-insensitive filesystem.
    if ! same_entry "$p" "$dest"; then
      echo "$prog: not renaming $p: $dest already exists" >&2
      status=1
      continue
    fi
    tmp="$dir.rename-$$-$new_name"
    if ! { move "$p" "$tmp" && move "$tmp" "$dest"; }; then
      echo "$prog: couldn't rename $p (see error above);" \
        "check for a leftover $tmp" >&2
      status=1
      continue
    fi
  elif ! move "$p" "$dest"; then
    echo "$prog: couldn't rename $p (see error above)" >&2
    status=1
    continue
  fi

  printf '%s -> %s\n' "$p" "$dest"
  renamed_from+=("${p##*/}")
  renamed_to+=("$dest")
done

# List the files that still mention each old name, so stale references
# (imports, links, `source` lines) can be fixed by hand. This is a plain
# text search, so it can also catch unrelated uses of the same word.
refs_header_printed=false
for ((i = 0; i < ${#renamed_from[@]}; i++)); do
  old=${renamed_from[i]}
  hits="$(git grep --untracked -l -F -e "$old" || true)"
  if [ -z "$hits" ]; then
    continue
  fi
  if [ "$refs_header_printed" = false ]; then
    {
      echo
      echo "$prog: these files still mention old names:"
    } >&2
    refs_header_printed=true
  fi
  {
    echo "  $old (now ${renamed_to[i]}):"
    printf '%s\n' "$hits" | head -n 10 | sed 's/^/    - /'
    hit_count="$(printf '%s\n' "$hits" | wc -l | tr -d ' ')"
    if [ "$hit_count" -gt 10 ]; then
      echo "    - ... and $((hit_count - 10)) more"
    fi
  } >&2
done

exit "$status"
