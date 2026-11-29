#!/usr/bin/env bash
#
# check-rust.sh
# https://github.com/half0wl/dotfiles
#
# Checks a Rust workspace: no publishable crates, formatting, and clippy,
# plus tests, docs and cargo-deny with `--full`.
#
# The fast check (the default) runs, in order:
#
#   1. publish: no workspace crate can be published to a registry. A crate
#      without `publish = false` (directly, or via `publish.workspace = true`
#      and `[workspace.package]`) fails, so nothing goes to crates.io by
#      accident.
#   2. fmt: `cargo fmt --check`, so nothing is rewritten.
#   3. clippy: all targets and features, with warnings treated as errors.
#
# `--full` adds tests (all features), docs (with rustdoc warnings treated as
# errors), and `cargo deny check`. It always covers the whole workspace, and
# is what CI should run.
#
# ONLY works on Git repositories, with the Cargo workspace (its root
# `Cargo.toml`) at the repository root. Requires mise (https://mise.jdx.dev)
# and a `mise.toml` at the repository root that pins Rust (with the clippy
# and rustfmt components), jq, and for `--full`, cargo-deny. mise installs
# them on first run and reuses them after that.
#
# Rust MUST be installed and managed through mise for this script. Other
# installs (a rustup default toolchain, a distro package, Homebrew) are
# never used, even when they're first on PATH.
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
#                                     publish check still covers every
#                                     crate.
#
#   ./check-rust.sh --full            Every check, on the whole workspace.
#                                     Can't be combined with `-p`.
#
#   ./check-rust.sh --help            Show a summary of the above.
#
# Exits 0 if every check passes, 1 if one fails (it stops at the first), and
# 2 on a usage error or setup problem.
#
# To use this script in other repositories:
#
#   1. Place `check-rust.sh` anywhere in the repository.
#
#   2. Pin the tools in the repository's `mise.toml`:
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
set -euo pipefail

# Errors follow the usual Unix shape: "name: message" on stderr.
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

# A check failed. Its tool has already printed why.
fail() {
  echo >&2
  echo "$prog: $* failed" >&2
  exit 1
}

show_help() {
  cat <<EOF
Usage: $prog [-p CRATE]... | --full

Checks a Rust workspace: no publishable crates, formatting, and clippy,
plus tests, docs and cargo-deny with \`--full\`.

ONLY works on Git repositories, with the Cargo workspace at the repository
root. Requires mise (https://mise.jdx.dev) and a \`mise.toml\` at the
repository root that pins Rust (with the clippy and rustfmt components),
jq, and for \`--full\`, cargo-deny.

Rust MUST be installed and managed through mise for this script. Other
installs are never used, even when they're first on PATH.

mise must trust the config once per clone:

  mise trust path/to/mise.toml

In CI, where every run starts fresh, set \`MISE_TRUSTED_CONFIG_PATHS\` to the
config's directory instead.

Options:
  -p, --package CRATE   Run the fast check on CRATE only. Repeat for more
                        crates. The publish check still covers every crate.
      --full            Also run tests, docs and cargo-deny, always on the
                        whole workspace. Can't be combined with -p.
  -h, --help            Show this help.

Exits 0 if every check passes, 1 if one fails, and 2 on a usage error or
setup problem.

<https://github.com/half0wl/dotfiles>
EOF
  exit 0
}

full=false
names=()
while (($#)); do
  case "$1" in
  --full) full=true ;;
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
  {
    echo "$prog: $*"
    echo
    while IFS= read -r line; do
      echo "  $line"
    done <<<"$config_example"
  } >&2
  exit 2
}

if ! command -v mise >/dev/null; then
  die "mise not found; install it from https://mise.jdx.dev"
fi

# The config is always the repository's mise.toml, since the Rust version
# belongs to the project.
config_dir="$repo_root"
config_name="mise.toml"
config_file="$config_dir/$config_name"
if [ ! -f "$config_file" ]; then
  die_with_config_example "no $config_file; Rust must be installed and" \
    "managed through mise for this script. Create it with:"
fi

# Run mise from the repository root, and tell it to look only for
# mise.toml. That keeps out mise.local.toml and other config files that
# could override its pins.
run_mise() {
  (cd "$config_dir" &&
    MISE_OVERRIDE_CONFIG_FILENAMES="$config_name" mise "$@")
}

# mise refuses configs it hasn't been told to trust. Check first, so the
# error says exactly what to run rather than surfacing mise's own.
trust_status="$(run_mise trust --show)" ||
  die "mise couldn't check whether $config_file is trusted"
if grep -q ': untrusted$' <<<"$trust_status"; then
  {
    echo "$prog: mise doesn't trust $config_file yet. Run:"
    echo
    echo "  mise trust $config_file"
    echo
    echo "In CI, set MISE_TRUSTED_CONFIG_PATHS=$config_dir instead."
  } >&2
  exit 2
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
    die "no crate '$name' in this workspace"
  fi
  packages+=(-p "$name")
done

if ((${#packages[@]})); then
  scope=("${packages[@]}")
  label="crates: ${names[*]}"
else
  scope=(--workspace)
  label="whole workspace"
fi

step() {
  printf '\n==> %s\n' "$*"
}

# 1. publish. `publish = []` in cargo metadata means `publish = false`;
# anything else (null for the default, or a registry list) can be
# published. This always covers every crate, even with -p.
step "publish (workspace crates)"
metadata="$("$cargo_bin" metadata --no-deps --format-version 1)" ||
  fail "publish (cargo metadata)"
publishable="$("$jq_bin" -r '.packages[] | select(.publish != []) | .name' \
  <<<"$metadata")"
if [ -n "$publishable" ]; then
  {
    echo "These workspace crates can be published to a registry:"
    printf '%s\n' "$publishable" | sed 's/^/  /'
    echo "Add 'publish = false' to their [package] section, or"
    echo "'publish.workspace = true' with 'publish = false' in"
    echo "[workspace.package]."
  } >&2
  fail "publish"
fi

# 2. fmt. cargo fmt takes -p, but uses --all rather than --workspace.
step "fmt ($label)"
if ((${#packages[@]})); then
  "$cargo_bin" fmt "${packages[@]}" --check || fail "fmt"
else
  "$cargo_bin" fmt --all --check || fail "fmt"
fi

# 3. clippy.
step "clippy ($label)"
"$cargo_bin" clippy "${scope[@]}" --all-targets --all-features \
  -- -D warnings || fail "clippy"

if ! $full; then
  printf '\nFast checks passed. Tests not run: run the tests for your'
  printf ' change, or use --full.\n'
  exit 0
fi

# 4. test, 5. doc, 6. deny: --full only.
step "test"
"$cargo_bin" test --workspace --all-features || fail "test"

step "doc"
RUSTDOCFLAGS="-D warnings" "$cargo_bin" doc --workspace --all-features \
  --no-deps || fail "doc"

step "deny"
"$cargo_bin" deny check || fail "deny"

printf '\nAll checks passed.\n'
