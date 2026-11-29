#!/usr/bin/env bash
#
# check-rust.sh
# https://github.com/half0wl/dotfiles
#
# Checks a Rust workspace: no publishable crates, formatting, line width,
# and clippy, plus tests, docs and cargo-deny with `--full`. `--fix` rewrites
# what it can before checking.
#
# The fast check (the default) runs, in order:
#
#   1. publish: no workspace crate can be published to a registry. A crate
#      without `publish = false` (directly, or via `publish.workspace = true`
#      and `[workspace.package]`) fails, so nothing goes to crates.io by
#      accident.
#   2. fmt: `cargo fmt --check`, so nothing is rewritten.
#   3. width: no line in a `.rs` file is longer than rustfmt's `max_width`
#      (as rustfmt itself reports it: from the repository's `rustfmt.toml`
#      or `.rustfmt.toml`, otherwise rustfmt's default of 100). rustfmt
#      wraps code but leaves comments and string literals alone, so fmt can
#      pass with lines that are too long. Like publish, this covers every
#      crate.
#   4. clippy: all targets and features, with warnings treated as errors.
#
# `--full` adds tests (all features), docs (with rustdoc warnings treated as
# errors), and `cargo deny check`. It always covers the whole workspace, and
# is what CI should run.
#
# `--fix` first rewrites the code with `cargo fmt`, which then also wraps
# comments and splits string literals at `max_width`, and runs the checks
# on the result. The wrapping uses rustfmt options that are still unstable:
# stable rustfmt accepts them on the command line, though not in
# `rustfmt.toml`. It can't break a line that has nowhere to break (a long
# URL, a table row, a raw string), so the width check reports what is left
# to wrap by hand.
#
# ONLY works on Git repositories, with the Cargo workspace (its root
# `Cargo.toml`) at the repository root. Requires mise (https://mise.jdx.dev)
# and a config that pins Rust (with the clippy and rustfmt components), jq,
# and for `--full`, cargo-deny. mise installs them on first run and reuses
# them after that. Other installs are never used. The config is the first of
# these that exists:
#
#   1. `check-rust.mise.toml` next to this script, for a copy that brings
#      its own pins.
#   2. `mise.toml` at the repository root, for a repository that already
#      pins them there (the usual case, since the Rust version belongs to
#      the project).
#
# mise's Rust pin wins over a `rust-toolchain.toml`, so keep the two in
# step if the repository has both.
#
# This script always runs from the root of the Git repository it lives in
# regardless of where it's invoked in the repo's directory tree.
#
# Usage:
#
#   ./check-rust.sh                   Fast check on the whole workspace.
#
#   ./check-rust.sh -p CRATE [...]    Fast check on the given crates only.
#                                     Repeat `-p` for more crates. The
#                                     publish and width checks still cover
#                                     every crate.
#
#   ./check-rust.sh --full            Every check, on the whole workspace.
#                                     Can't be combined with `-p`.
#
#   ./check-rust.sh --fix [...]       Format, wrap comments and split string
#                                     literals, then check. Works with `-p`
#                                     and with `--full`.
#
#   ./check-rust.sh --help            Show a summary of the above.
#
# Exits 0 if every check passes, 1 if any fails (after running them all),
# and 2 on a usage error or setup problem.
#
# To use this script in other repositories:
#
#   1. Place `check-rust.sh` anywhere in the repository.
#
#   2. Pin the tools in the repository's `mise.toml` (or in a
#      `check-rust.mise.toml` next to the script):
#
#      ```toml
#      [tools]
#      rust = { version = "1.100.0", components = "clippy,rustfmt" }
#      jq = "1.8.2"
#      cargo-deny = "0.20.2"
#      ```
#
#   3. You may need to `mise trust` the config once per clone:
#
#      ```sh
#      mise trust path/to/mise.toml
#      ```
#
#      In CI, where every run starts fresh, set `MISE_TRUSTED_CONFIG_PATHS`
#      to the config's directory instead.
#
# The check functions are only called through run_check, which shellcheck
# can't follow.
# shellcheck disable=SC2329
set -euo pipefail

# Errors follow the usual Unix shape: "name: message" on stderr.
prog="./$(basename -- "$0")"
original_args=("$@")

# A setup problem: the environment, not the code. Say so, so an agent
# doesn't start changing code to work around it.
die() {
  {
    echo "$prog: $*"
    echo
    echo "This is a setup problem, not a problem with the code: don't change"
    echo "the code to fix it. Fix the environment as described above, or"
    echo "report it to a human if you can't."
  } >&2
  exit 2
}

usage_error() {
  echo "$prog: $*" >&2
  echo "Try '$prog --help' for more information." >&2
  exit 2
}

show_help() {
  cat <<EOF
Usage: $prog [--fix] [-p CRATE]... | [--fix] --full

Checks a Rust workspace: no publishable crates, formatting, line width, and
clippy, plus tests, docs and cargo-deny with \`--full\`.

Every check runs even after one fails. Each failure explains what went
wrong, where, and how to fix it, and a summary at the end lists every check
and the command to re-run.

ONLY works on Git repositories, with the Cargo workspace at the repository
root. Requires mise (https://mise.jdx.dev) and a config that pins Rust
(with the clippy and rustfmt components), jq, and for \`--full\`, cargo-deny:
a \`check-rust.mise.toml\` next to this script if there is one, otherwise the
\`mise.toml\` at the repository root. Other installs are never used.

mise must trust the config once per clone:

  mise trust path/to/mise.toml

In CI, where every run starts fresh, set \`MISE_TRUSTED_CONFIG_PATHS\` to the
config's directory instead.

Options:
  -p, --package CRATE   Run the fast check on CRATE only. Repeat for more
                        crates. The publish and width checks still cover
                        every crate.
      --full            Also run tests, docs and cargo-deny, always on the
                        whole workspace. Can't be combined with -p.
      --fix             First rewrite the code: format it, wrap comments and
                        split string literals at rustfmt's max_width. Then
                        run the checks on the result.
  -h, --help            Show this help.

Exits 0 if every check passes, 1 if any fails, and 2 on a usage error or
setup problem.

<https://github.com/half0wl/dotfiles>
EOF
  exit 0
}

full=false
fix=false
names=()
while (($#)); do
  case "$1" in
  --full) full=true ;;
  --fix) fix=true ;;
  -p | --package)
    if (($# < 2)) || [[ "$2" == -* ]]; then
      usage_error "$1 needs a crate name"
    fi
    names+=("$2")
    shift
    ;;
  -h | --help) show_help ;;
  *) usage_error "unrecognized option '$1'" ;;
  esac
  shift
done

if $full && ((${#names[@]})); then
  usage_error "--full always covers the whole workspace; don't combine it" \
    "with -p"
fi

# Find this file's real location. readlink -f follows symlinks (e.g. a copy
# linked onto PATH), and BASH_SOURCE names this file rather than whatever
# command started it.
script_path="$(readlink -f -- "${BASH_SOURCE[0]}")"
script_dir="$(dirname -- "$script_path")"

# The repository root is the top of the git repository this file is in, not
# the one you happen to run it from.
if ! repo_root="$(git -C "$script_dir" rev-parse --show-toplevel \
  2>/dev/null)"; then
  die "$script_dir isn't in a git repository; run git init"
fi
if [ ! -f "$repo_root/Cargo.toml" ]; then
  die "no Cargo.toml at $repo_root; the Cargo workspace must be at the" \
    "repository root"
fi

# The errors below print what the config should contain, so a copied script
# can always be set up again.
config_example='[tools]
rust = { version = "1.100.0", components = "clippy,rustfmt" }
jq = "1.8.2"
cargo-deny = "0.20.2"'

die_with_config_example() {
  local message="$*" line
  local example=""
  while IFS= read -r line; do
    example+=$'\n'"  $line"
  done <<<"$config_example"
  die "$message"$'\n'"$example"
}

if ! command -v mise >/dev/null; then
  die "mise not found; install it from https://mise.jdx.dev"
fi

# Pick the config: this script's own check-rust.mise.toml if there is one,
# otherwise the repository's mise.toml.
own_config_name="check-rust.mise.toml"
if [ -f "$script_dir/$own_config_name" ]; then
  config_dir="$script_dir"
  config_name="$own_config_name"
elif [ -f "$repo_root/mise.toml" ]; then
  config_dir="$repo_root"
  config_name="mise.toml"
else
  die_with_config_example "no $script_dir/$own_config_name or" \
    "$repo_root/mise.toml; create either with:"
fi
config_file="$config_dir/$config_name"

# Run mise from the config's directory, and tell it to look only for that
# config's name. With this script's own config, that keeps the repository's
# mise.toml (its pins, [env], hooks and trust state) out of it entirely.
# With the repository's mise.toml, it keeps out mise.local.toml and other
# config files that could override its pins.
run_mise() {
  (cd "$config_dir" &&
    MISE_OVERRIDE_CONFIG_FILENAMES="$config_name" mise "$@")
}

# mise refuses configs it hasn't been told to trust. Check first, so the
# error says exactly what to run rather than surfacing mise's own.
trust_status="$(run_mise trust --show)" ||
  die "mise couldn't check whether $config_file is trusted"
if grep -q ': untrusted$' <<<"$trust_status"; then
  die "mise doesn't trust $config_file yet. Run:"$'\n\n'"  mise trust" \
    "$config_file"$'\n\n'"In CI, set MISE_TRUSTED_CONFIG_PATHS=$config_dir" \
    "instead."
fi

# cargo-deny is only needed for --full.
tools=(rust jq)
if $full; then
  tools+=(cargo-deny)
fi

# Each tool must be pinned in that exact file. Otherwise mise would quietly
# fall back to whatever your global config, or another $config_name further
# up, has. mise ls reports where each pin came from.
for tool in "${tools[@]}"; do
  source_path="$(run_mise ls --local --json "$tool" |
    sed -n 's/^ *"path": *"\(.*\)",\{0,1\}$/\1/p' | head -n 1)" ||
    die "mise couldn't read $config_file (see its error above)"
  if [ "$source_path" != "$config_file" ]; then
    die_with_config_example "$tool isn't pinned in $config_file;" \
      "its [tools] should contain:"
  fi
done

# Install the pinned tools if needed. Naming them stops mise installing
# everything in your global config too.
run_mise install --quiet "${tools[@]}" ||
  die "mise couldn't install ${tools[*]} (see its error above)"

# Use the exact pinned tools, never whatever is first on PATH.
#
# mise's cargo is rustup's proxy, which picks a toolchain at run time. mise
# pins it by setting RUSTUP_TOOLCHAIN, so do the same here with the pinned
# version; it also picks the matching clippy and rustfmt. Without it, the
# proxy would use rust-toolchain.toml or your default toolchain.
rust_version="$(run_mise ls --local --json rust |
  sed -n 's/^ *"version": *"\(.*\)",\{0,1\}$/\1/p' | head -n 1)"
if [ -z "$rust_version" ]; then
  die "mise couldn't report the pinned Rust version"
fi
export RUSTUP_TOOLCHAIN="$rust_version"

cargo_bin="$(run_mise which cargo)" ||
  die "mise couldn't find the pinned cargo (see its error above)"
jq_bin="$(run_mise which jq)" ||
  die "mise couldn't find the pinned jq (see its error above)"
# rustup puts its rustfmt proxy next to its cargo proxy.
rustfmt_bin="$(dirname -- "$cargo_bin")/rustfmt"

# `cargo deny` runs the cargo-deny binary it finds on PATH, so put the
# pinned one first.
if $full; then
  deny_bin="$(run_mise which cargo-deny)" ||
    die "mise couldn't find the pinned cargo-deny (see its error above)"
  PATH="$(dirname -- "$deny_bin"):$PATH"
  export PATH
fi

cd "$repo_root"

# Check the -p crates exist now that the pinned cargo is known. Try offline
# first, so a crate that's already resolved doesn't touch the network; the
# second try prints cargo's own error if the crate really isn't there.
packages=()
for name in ${names[@]+"${names[@]}"}; do
  if ! "$cargo_bin" pkgid --offline "$name" >/dev/null 2>&1 &&
    ! "$cargo_bin" pkgid "$name" >/dev/null; then
    usage_error "no crate '$name' in this workspace"
  fi
  packages+=(-p "$name")
done

if ((${#packages[@]})); then
  scope=("${packages[@]}")
  fmt_scope=("${packages[@]}")
  label="crates: ${names[*]}"
else
  scope=(--workspace)
  fmt_scope=(--all)
  label="whole workspace"
fi

# rustfmt's line limit, for --fix and the width check, as rustfmt itself
# resolves it: .rustfmt.toml or rustfmt.toml at the root, else its default.
max_width="$("$rustfmt_bin" --print-config current "$repo_root/Cargo.toml" |
  sed -n 's/^max_width = \([0-9][0-9]*\)$/\1/p')" ||
  die "rustfmt couldn't report its max_width (see its error above)"
if [ -z "$max_width" ]; then
  die "rustfmt didn't report a max_width"
fi

# How to re-run this script, from the repository root, with the same
# arguments. Agents copy these lines, so they must be exact.
rerun="./${script_path#"$repo_root"/}"
rerun_all="$rerun${original_args[*]+ ${original_args[*]}}"
cargo_env="RUSTUP_TOOLCHAIN=$rust_version $cargo_bin"

# Reporting. Every check prints a header; a failed one prints a block that
# starts with "FAILED: <check>" and says how to fix it. The summary at the
# end lists every check.
check_names=()
check_results=()
failed_count=0

step() {
  printf '\n==> %s\n' "$*"
}

# Print a failure block. The first argument is the check's name; the rest
# are lines of guidance, printed indented. Commands in the guidance stay on
# one line, however long, so they can be copied and run as-is.
report_failure() {
  local name=$1 line
  shift
  {
    echo
    echo "FAILED: $name"
    for line in "$@"; do
      if [ -n "$line" ]; then
        echo "  $line"
      else
        echo
      fi
    done
  } >&2
}

record() {
  check_names+=("$1")
  check_results+=("$2")
  if [ "$2" = FAIL ]; then
    failed_count=$((failed_count + 1))
  fi
}

# Run one check function and record whether it passed. Check functions run
# as `if` conditions, where `set -e` is off, so each one returns 1 itself on
# failure.
run_check() {
  local name=$1
  shift
  if "$@"; then
    record "$name" PASS
  else
    record "$name" FAIL
  fi
}

# Tell the reader where they are and which tools are in use, so the
# commands in the fix instructions can be run as-is.
{
  echo "$prog: checking $label$($full && echo ' (full)')$($fix && echo \
    ', fixing first')"
  echo "  repository:  $repo_root"
  echo "  config:      $config_file"
  echo "  rust:        $rust_version (via RUSTUP_TOOLCHAIN)"
  echo "  cargo:       $cargo_bin"
  echo "  max width:   $max_width (from rustfmt)"
  echo
  echo "Run commands from the repository root. To run cargo yourself with"
  echo "the same toolchain, use:"
  echo
  echo "  $cargo_env <command>"
  echo
  echo "Plain \`cargo\` may pick a different toolchain."
}

# --fix. Format, and also wrap comments and split string literals, which a
# plain cargo fmt leaves alone. Those options are unstable, but stable
# rustfmt accepts them on the command line (not in rustfmt.toml). max_width
# is passed too, so the result matches what the width check enforces.
fix_code() {
  local fix_config="max_width=$max_width,wrap_comments=true"
  fix_config+=",comment_width=$max_width,format_strings=true"
  if ! "$cargo_bin" fmt "${fmt_scope[@]}" -- --config "$fix_config"; then
    report_failure "fix" \
      "cargo fmt couldn't rewrite the code; the error above says why." \
      "This is usually a syntax error: fix it at the file and line shown," \
      "then re-run:" \
      "" \
      "  $rerun_all"
    return 1
  fi
}

# 1. publish. `publish = []` in cargo metadata means `publish = false`;
# anything else (null for the default, or a registry list) can be
# published. This always covers every crate, even with -p.
check_publish() {
  local metadata publishable
  if ! metadata="$("$cargo_bin" metadata --no-deps --format-version 1)"; then
    report_failure "publish" \
      "cargo metadata failed; the error above says why. This usually means" \
      "a Cargo.toml is invalid: fix the file it names, then re-run:" \
      "" \
      "  $rerun_all"
    return 1
  fi
  publishable="$("$jq_bin" -r '.packages[] | select(.publish != [])
    | "\(.name)  (\(.manifest_path))"' <<<"$metadata")" || return 1
  if [ -z "$publishable" ]; then
    return 0
  fi

  local lines=("These workspace crates can be published to a registry:" "")
  while IFS= read -r line; do
    lines+=("  $line")
  done <<<"$publishable"
  lines+=(
    ""
    "To fix, add one of these to the [package] section of each Cargo.toml"
    "listed:"
    ""
    "  publish.workspace = true   # if the root Cargo.toml's"
    "                             # [workspace.package] has publish = false"
    "  publish = false            # otherwise"
    ""
    "If a crate really should be published, that's a decision for a human:"
    "ask rather than changing this check."
  )
  report_failure "publish" "${lines[@]}"
  return 1
}

# 2. fmt. cargo fmt takes -p, but uses --all rather than --workspace. Its
# --check output is a diff of what it would change.
check_fmt() {
  if "$cargo_bin" fmt "${fmt_scope[@]}" --check; then
    return 0
  fi
  report_failure "fmt" \
    "The code isn't formatted the way rustfmt wants; the diff above shows" \
    "each change (- is the current line, + is the formatted one). Don't" \
    "make these edits by hand. Run either of these from the repository" \
    "root:" \
    "" \
    "  $rerun --fix          # also wraps comments and long strings" \
    "  $cargo_env fmt ${fmt_scope[*]}" \
    "" \
    "If rustfmt reports an error rather than a diff, it's usually a syntax" \
    "error at the file and line shown: fix that first."
  return 1
}

# 3. width. rustfmt only wraps code, so a comment or a string literal can
# still be too long after fmt passes. This covers every .rs file in the
# repository that git doesn't ignore, even with -p. The UTF-8 locale makes
# git count characters rather than bytes.
check_width() {
  local matches status=0
  matches="$(LC_ALL=C.UTF-8 git grep --untracked -nP \
    "^.{$((max_width + 1)),}" -- '*.rs')" || status=$?
  if ((status == 1)); then
    return 0
  fi
  if ((status != 0)); then
    die "git grep couldn't run the width check (see its error above)"
  fi

  # Print "file:line (N chars)" and the line itself, for each match.
  local lines=("These lines are longer than $max_width characters:" "")
  local location text
  while IFS= read -r match; do
    location="${match%%:*}"
    match="${match#*:}"
    location="$location:${match%%:*}"
    text="${match#*:}"
    lines+=("  $location ($(LC_ALL=C.UTF-8 printf '%s' "$text" | wc -m |
      tr -d ' ') chars)")
    lines+=("    $text")
  done <<<"$matches"

  lines+=("")
  if $fix; then
    lines+=("--fix already ran and couldn't wrap these, so wrap them by hand:")
  else
    lines+=(
      "Run this first; it wraps comments and splits string literals:"
      ""
      "  $rerun --fix"
      ""
      "Then wrap whatever is left by hand:"
    )
  fi
  lines+=(
    ""
    "  - Comment: move words onto a new line with the same prefix"
    "    (//, /// or //!)."
    "  - String literal: split it with a trailing \\ at a space, which"
    "    joins the lines and drops the leading whitespace of the next."
    "  - Code: rustfmt couldn't break it, so restructure it, e.g. pull an"
    "    expression into a local variable or shorten a long chain."
    "  - Something with nowhere to break (a long URL, a table row): don't"
    "    shorten the URL or drop content to pass. Ask a human."
  )
  report_failure "width" "${lines[@]}"
  return 1
}

# 4. clippy.
check_clippy() {
  local clippy_targets="--all-targets --all-features"
  if "$cargo_bin" clippy "${scope[@]}" --all-targets --all-features \
    -- -D warnings; then
    return 0
  fi
  report_failure "clippy" \
    "clippy found problems; each one above starts with \`error\` and points" \
    "at a file and line. Its \`help:\` lines say how to fix it." \
    "" \
    "If any are compile errors (error[E...]), fix those first: the later" \
    "checks can't pass until the code compiles." \
    "" \
    "Many lints can be fixed automatically. Run this from the repository" \
    "root, then re-run this script and fix the rest by hand:" \
    "" \
    "  $cargo_env clippy --fix --allow-dirty ${scope[*]} $clippy_targets" \
    "" \
    "Don't silence a lint with #[allow(...)] to make this pass. Only if a" \
    "lint is wrong for that code, use #[expect(lint_name, reason = \"...\")]" \
    "on the smallest item it applies to, with a reason a reviewer can check."
  return 1
}

# 5. test.
check_test() {
  if "$cargo_bin" test --workspace --all-features; then
    return 0
  fi
  report_failure "test" \
    "Tests failed. The failing ones are listed under \`failures:\` above," \
    "each with its panic message and the file and line that failed. If the" \
    "output shows compile errors instead, fix those first." \
    "" \
    "To re-run one test while fixing it:" \
    "" \
    "  $cargo_env test -p CRATE --all-features TEST_NAME -- --exact" \
    "" \
    "Fix the code under test, not the test. Only change a test when the" \
    "behavior it checks was deliberately changed, and say so. Never delete" \
    "a test, mark it #[ignore], or weaken its assertions to make this pass."
  return 1
}

# 6. doc. Broken intra-doc links and similar warnings fail the build.
check_doc() {
  local doc_args="doc --workspace --all-features --no-deps"
  if RUSTDOCFLAGS="-D warnings" "$cargo_bin" doc --workspace --all-features \
    --no-deps; then
    return 0
  fi
  report_failure "doc" \
    "rustdoc found problems in doc comments; each one above points at a" \
    "file and line. The usual causes:" \
    "" \
    "  - A broken intra-doc link like [\`Foo\`]: fix the path, or use the" \
    "    full path like [\`crate::module::Foo\`]." \
    "  - A bare URL: wrap it in angle brackets, like <https://...>." \
    "" \
    "To re-run only this check:" \
    "" \
    "  RUSTDOCFLAGS=\"-D warnings\" $cargo_env $doc_args"
  return 1
}

# 7. deny. Dependency advisories, licenses, bans and sources, per deny.toml.
check_deny() {
  if "$cargo_bin" deny check; then
    return 0
  fi
  report_failure "deny" \
    "cargo-deny failed; the last line above says which of advisories," \
    "bans, licenses and sources failed, and each error names the crate." \
    "" \
    "  - advisories: a dependency has a known vulnerability or is" \
    "    unmaintained. Update it if a fixed version exists:" \
    "      $cargo_env update -p CRATE" \
    "    otherwise replace the dependency, or ask a human." \
    "  - licenses: for a workspace crate, add a \`license\` field to its" \
    "    Cargo.toml [package]. For a dependency, ask a human." \
    "  - bans / sources: remove or replace the dependency named." \
    "" \
    "Don't edit deny.toml to make this pass (allowing a license, ignoring" \
    "an advisory) without a human's approval."
  return 1
}

if $fix; then
  step "fix ($label)"
  run_check "fix" fix_code
fi

step "publish (all workspace crates)"
run_check "publish" check_publish

step "fmt ($label)"
run_check "fmt" check_fmt

step "width (all .rs files, max $max_width)"
run_check "width" check_width

step "clippy ($label)"
run_check "clippy" check_clippy

if $full; then
  step "test (whole workspace)"
  run_check "test" check_test

  step "doc (whole workspace)"
  run_check "doc" check_doc

  step "deny (whole workspace)"
  run_check "deny" check_deny
fi

# Summary: every check and its result, then what to do next.
step "summary"
for i in "${!check_names[@]}"; do
  printf '  %-4s  %s\n' "${check_results[i]}" "${check_names[i]}"
done
if ! $full; then
  printf '  %-4s  %s\n' "SKIP" "test, doc, deny (run with --full)"
fi
echo

if ((failed_count == 0)); then
  if $full; then
    echo "All checks passed."
  else
    echo "Fast checks passed. Tests weren't run: run the tests for your"
    echo "change, or re-run with --full."
  fi
  exit 0
fi

{
  echo "$failed_count of ${#check_names[@]} checks failed."
  echo
  echo "Each FAILED block above says how to fix it. Fix them in the order"
  echo "listed, since an early failure (e.g. a compile error) can cause later"
  echo "ones. Then re-run from the repository root:"
  echo
  echo "  $rerun_all"
} >&2
exit 1
