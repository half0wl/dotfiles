#!/usr/bin/env bash
# https://github.com/half0wl/dotfiles
#
# lint-markdown.sh
#
# Checks and formats Markdown files at 79 columns with Prettier, strict width,
# diagram, heading-name, and shell code block checks.
#
# Usage:
#   lint-markdown.sh [PATH]...          Check formatting and 79-col width.
#   lint-markdown.sh --check [PATH]...  Same as default; exits 1 on issues.
#   lint-markdown.sh --fix [PATH]...    Format with Prettier, then check 79.
#   lint-markdown.sh --count [PATH]...  Print how many targets have issues.
#   lint-markdown.sh < draft.md         Check standard input (`--fix` writes
#                                       formatted Markdown to stdout).
#   lint-markdown.sh --help             Show this help.

set -euo pipefail

prog="$(basename -- "$0")"
script_dir="$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")"
mise_config_name="lint-markdown.mise.toml"
mise_config="$script_dir/$mise_config_name"
width_awk="$script_dir/check-line-width.awk"
rules_awk="$script_dir/check-markdown-rules.awk"
shell_awk="$script_dir/check-shell-blocks.awk"
max_cols=79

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
Usage: $prog [OPTION]... [PATH]...

Checks and formats Markdown files at 79 columns with a pinned Prettier setup,
plus width, diagram, heading-name, and shell code block checks.

Targets:
  FILE          Check or format the specified Markdown file.
  DIR           Recursively process \`*.md\` files under DIR, skipping symlinks
                and hidden directories.
  -             Read Markdown from standard input. Piped standard input with
                no PATH arguments also reads from standard input.

Options:
      --check   List targets with formatting or >79-column issues (\`<stdin>\`
                for stdin), one per line, and exit 1 if any fail (default).
      --fix     Format prose in place with Prettier (or to stdout for stdin),
                then check for remaining >79-column lines and exit 1 if any
                remain.
      --count   Print how many targets have formatting or >79-column issues.
  -h, --help    Show this help.
EOF
  exit 0
}

[[ -f $mise_config ]] || die "missing mise config: $mise_config"
[[ -f $width_awk ]] || die "missing awk script: $width_awk"
[[ -f $rules_awk ]] || die "missing awk script: $rules_awk"
[[ -f $shell_awk ]] || die "missing awk script: $shell_awk"

mode="auto"
path_args=()

while (($# > 0)); do
  case "$1" in
  --check | --fix | --count)
    if [[ $mode != auto ]]; then
      usage_error "--check, --fix, and --count cannot be used together"
    fi
    mode="${1#--}"
    shift
    ;;
  -h | --help)
    show_help
    ;;
  --)
    shift
    while (($# > 0)); do
      path_args+=("$1")
      shift
    done
    ;;
  -)
    path_args+=("-")
    shift
    ;;
  -*)
    usage_error "unrecognized option '$1'"
    ;;
  *)
    path_args+=("$1")
    shift
    ;;
  esac
done

if [[ $mode == auto ]]; then
  mode="check"
fi

stdin_file=""
formatted_file=""
node_shim_dir=""
trap '
  if [[ -n $stdin_file ]]; then rm -f -- "$stdin_file"; fi
  if [[ -n $formatted_file ]]; then rm -f -- "$formatted_file"; fi
  if [[ -n $node_shim_dir ]]; then rm -rf -- "$node_shim_dir"; fi
' EXIT

find_mise() {
  if [[ -n ${MISE_BIN:-} && -x $MISE_BIN ]]; then
    printf '%s\n' "$MISE_BIN"
    return 0
  fi
  if [[ -x $HOME/.local/bin/mise ]]; then
    printf '%s\n' "$HOME/.local/bin/mise"
    return 0
  fi
  if command -v mise >/dev/null 2>&1; then
    command -v mise
    return 0
  fi
  die "mise not found (expected ~/.local/bin/mise or on PATH)"
}

mise_bin=""
runtime_bin=""
prettier_bin=""

run_mise() {
  (
    cd / &&
      MISE_GLOBAL_CONFIG_FILE="$mise_config" \
      MISE_OVERRIDE_CONFIG_FILENAMES="$mise_config_name" \
      MISE_TRUSTED_CONFIG_PATHS="$script_dir" \
      "$mise_bin" "$@"
  )
}

setup_prettier() {
  mise_bin="$(find_mise)"
  runtime_bin="$(run_mise which bun 2>/dev/null || true)"
  prettier_bin="$(run_mise which prettier 2>/dev/null || true)"

  if [[ -z $runtime_bin || -z $prettier_bin ]]; then
    run_mise install --quiet bun npm:prettier ||
      die "mise could not install bun and npm:prettier from $mise_config"
    runtime_bin="$(run_mise which bun)" ||
      die "mise could not resolve pinned bun"
    prettier_bin="$(run_mise which prettier)" ||
      die "mise could not resolve pinned prettier"
  fi

  node_shim_dir="$(mktemp -d)"
  ln -s -- "$runtime_bin" "$node_shim_dir/node"
}

run_prettier() {
  PATH="$node_shim_dir:$PATH" "$prettier_bin" \
    --no-config --no-editorconfig \
    --parser markdown \
    --prose-wrap always --print-width "$max_cols" \
    "$@"
}

targets=()
labels=()
has_stdin=false

add_stdin_target() {
  if [[ -z $stdin_file ]]; then
    stdin_file="$(mktemp)"
    cat >"$stdin_file"
  fi
  targets+=("$stdin_file")
  labels+=("<stdin>")
  has_stdin=true
}

collect_dir_targets() {
  local dir="${1%/}"
  [[ -z $dir ]] && dir="/"
  local path

  while IFS= read -r -d '' path; do
    if [[ -L $path ]]; then
      echo "[skipping symlink] $path -> $(readlink -- "$path")" >&2
    elif [[ -f $path ]]; then
      targets+=("$path")
      labels+=("$path")
    fi
  done < <(find "$dir" -name '.*' ! -path "$dir" -prune \
    -o -type l -name '*.md' -print0 \
    -o -type f -name '*.md' -print0 | sort -z)
}

if ((${#path_args[@]} == 0)); then
  if [[ ! -t 0 ]]; then
    add_stdin_target
  else
    usage_error \
      "missing input: pass FILE..., DIR..., '-', or pipe text on stdin"
  fi
else
  for arg in "${path_args[@]}"; do
    if [[ $arg == "-" ]]; then
      add_stdin_target
    elif [[ -d $arg ]]; then
      collect_dir_targets "$arg"
    elif [[ $arg == *[*?\[]* ]]; then
      mapfile -t matches < <(compgen -G "$arg" | sort)
      for m in "${matches[@]}"; do
        if [[ -f $m ]]; then
          targets+=("$m")
          labels+=("$m")
        fi
      done
    elif [[ -f $arg ]]; then
      targets+=("$arg")
      labels+=("$arg")
    else
      die "path not found: $arg"
    fi
  done
fi

if [[ $mode == fix && $has_stdin == true && ${#targets[@]} -gt 1 ]]; then
  usage_error "--fix cannot combine '-' (stdin) with file paths"
fi

if ((${#targets[@]} == 0)); then
  if [[ $mode == count ]]; then
    echo 0
  fi
  exit 0
fi

setup_prettier

check_awk_rules() { # file label quiet
  local file=$1 label=$2 quiet_flag=$3 rc=0
  if ! awk -v max="$max_cols" -v label="$label" -v quiet="$quiet_flag" \
    -f "$width_awk" "$file"; then
    rc=1
  fi
  if ! awk -v label="$label" -v quiet="$quiet_flag" \
    -f "$rules_awk" "$file"; then
    rc=1
  fi
  if ! awk -v label="$label" -v quiet="$quiet_flag" \
    -f "$shell_awk" "$file"; then
    rc=1
  fi
  return "$rc"
}

if [[ $mode == fix && $has_stdin == true ]]; then
  formatted_file="$(mktemp)"
  run_prettier <"$stdin_file" >"$formatted_file"
  cat "$formatted_file"
  if ! check_awk_rules "$formatted_file" "<stdin>" 0; then
    exit 1
  fi
  exit 0
fi

list_status=0
list_output="$(run_prettier --list-different -- "${targets[@]}")" ||
  list_status=$?
if ((list_status > 1)); then
  exit "$list_status"
fi

declare -A prettier_flagged=()
needs_write=()
if [[ -n $list_output ]]; then
  while IFS= read -r p; do
    if [[ -n $p ]]; then
      canon="$(readlink -f -- "$p")"
      prettier_flagged[$canon]=1
      needs_write+=("$p")
    fi
  done <<<"$list_output"
fi

if [[ $mode == fix ]]; then
  if ((${#needs_write[@]} > 0)); then
    run_prettier --write --log-level silent -- "${needs_write[@]}"
  fi
  fix_failed=0
  for ((i = 0; i < ${#targets[@]}; i++)); do
    if ! check_awk_rules "${targets[$i]}" "${labels[$i]}" 0; then
      fix_failed=1
    fi
  done
  exit "$fix_failed"
fi

quiet_awk=0
if [[ $mode == count ]]; then
  quiet_awk=1
fi

flagged=()
for ((i = 0; i < ${#targets[@]}; i++)); do
  canon="$(readlink -f -- "${targets[$i]}")"
  bad=0
  if [[ -n ${prettier_flagged[$canon]:-} ]]; then
    bad=1
    if [[ $mode == check ]]; then
      echo "${labels[$i]}: needs Prettier formatting (run with --fix)" >&2
    fi
  fi
  if ! check_awk_rules "${targets[$i]}" "${labels[$i]}" "$quiet_awk"; then
    bad=1
  fi
  if ((bad)); then
    flagged+=("${labels[$i]}")
  fi
done

if [[ $mode == count ]]; then
  echo "${#flagged[@]}"
  exit 0
fi

if ((${#flagged[@]} == 0)); then
  exit 0
fi
printf '%s\n' "${flagged[@]}"
exit 1
