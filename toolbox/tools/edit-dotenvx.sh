#!/usr/bin/env bash
#
# edit-dotenvx.sh
# https://github.com/half0wl/dotfiles
#
# Edits a dotenvx-encrypted `.env` in your editor, like `sops edit`.
#
# This script decrypts `.env` into a private file in memory, opens it in
# $VISUAL or $EDITOR (falling back to vi), then encrypts it back into `.env`
# when the editor exits. Values you don't touch keep their exact
# ciphertext, so the git diff shows only the keys you changed. When done, it
# prints which keys were added, changed or removed (names only, never
# values).
#
# Before writing, it checks that every value is encrypted and that the new
# `.env` decrypts to exactly what you wrote. If a check fails, it offers to
# reopen the editor. If `.env` changed on disk while you were editing,
# nothing is written.
#
# ONLY works on Git repositories, and ONLY on Linux. Requires mise
# (https://mise.jdx.dev) and a config that pins dotenvx and jq; mise
# installs them on first run and reuses them after that. Other installs of
# either are never used. The config is the first of these that exists:
#
#   1. `edit-dotenvx.mise.toml` next to this script, for a copy that brings
#      its own pins.
#   2. `mise.toml` at the repository root, for a repository that already
#      pins both there.
#
# This script always runs from the root of the Git repository it lives in
# regardless of where it's invoked in the repo's directory tree, and edits
# the `.env` there. It needs `.env.keys` (the private key) next to it, and
# refuses to run if Git tracks `.env.keys` or doesn't ignore it, since a
# committed key decrypts every secret in `.env`.
#
# The plaintext never touches disk: it lives in a tmpfs directory
# ($XDG_RUNTIME_DIR, or /dev/shm if that's unset) readable only by you, and
# is deleted on exit. vim and nvim are started without swap, undo, backup
# and viminfo/shada files so they don't copy it elsewhere. Other editors
# may write their own backups or swap files outside that directory, so
# check yours. GUI editors must be told to wait for the file to close, e.g.
# `EDITOR="code --wait"`; otherwise the script sees no changes and exits.
#
# Usage:
#
#   ./edit-dotenvx.sh           Edit `.env`, then encrypt and write it back.
#
#   ./edit-dotenvx.sh --help    Show a summary of the above.
#
# To use this script in other repositories:
#
#   1. Place `edit-dotenvx.sh` anywhere in the repository. If the
#      repository's `mise.toml` doesn't pin dotenvx and jq, place
#      `edit-dotenvx.mise.toml` next to it too. Nothing in either needs
#      editing.
#
#   2. You may need to `mise trust` the config once per clone:
#
#      ```sh
#      mise trust path/to/edit-dotenvx.mise.toml   # or path/to/mise.toml
#      ```
#
#   3. Make sure `.env.keys` is listed in `.gitignore`.
#
set -euo pipefail

# Errors follow the usual Unix shape: "name: message" on stderr. Exit codes:
# 0 means `.env` was updated or there was nothing to change, 1 means nothing
# was written (an error, or you gave up), and 2 means a usage error.
prog="./$(basename -- "$0")"

die() {
  echo "$prog: $*" >&2
  exit 1
}

usage_error() {
  echo "$prog: $*" >&2
  echo "Try '$prog --help' for more information." >&2
  exit 2
}

show_help() {
  cat <<EOF
Usage: $prog [OPTION]...

Edits a dotenvx-encrypted \`.env\` in your editor, like \`sops edit\`.

This script decrypts \`.env\` into a private file in memory, opens it in
\$VISUAL or \$EDITOR (falling back to vi), then encrypts it back into \`.env\`
when the editor exits. Values you don't touch keep their exact
ciphertext, so the git diff shows only the keys you changed.

ONLY works on Git repositories, and ONLY on Linux. Requires mise
(https://mise.jdx.dev) and a config that pins dotenvx and jq: an
\`edit-dotenvx.mise.toml\` next to this script if there is one, otherwise the
\`mise.toml\` at the repository root. mise installs them on first run and
reuses them after that. Other installs of either are never used.

mise must trust the config once per clone:

  mise trust path/to/edit-dotenvx.mise.toml   # or path/to/mise.toml

This script always runs from the root of the Git repository it lives in,
and edits the \`.env\` there. It needs \`.env.keys\` next to it, and refuses
to run if Git tracks \`.env.keys\` or doesn't ignore it.

The plaintext lives only in a tmpfs directory (\$XDG_RUNTIME_DIR, or
/dev/shm) and is deleted on exit. vim and nvim are started without swap,
undo or backup files; other editors may write their own, so check yours.
GUI editors must wait for the file to close, e.g. EDITOR="code --wait".

Options:
  -h, --help    Show this help.

<https://github.com/half0wl/dotfiles>
EOF
  exit 0
}

for arg in "$@"; do
  case "$arg" in
  -h | --help) show_help ;;
  *) usage_error "unrecognized option '$arg'" ;;
  esac
done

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

# The errors below print what the config should contain, so a copied script
# can always be set up again.
config_example='[tools]
dotenvx = "2.38.2"
jq = "1.8.2"'

die_with_config_example() {
  {
    echo "$prog: $*"
    echo
    while IFS= read -r line; do
      echo "  $line"
    done <<<"$config_example"
  } >&2
  exit 1
}

if ! command -v mise >/dev/null; then
  die "mise not found; install it from https://mise.jdx.dev"
fi

# Pick the config: this script's own edit-dotenvx.mise.toml if there is one,
# otherwise the repository's mise.toml.
own_config_name="edit-dotenvx.mise.toml"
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
  {
    echo "$prog: mise doesn't trust $config_file yet. Run:"
    echo
    echo "  mise trust $config_file"
  } >&2
  exit 1
fi

# dotenvx and jq must be pinned in that exact file. Otherwise mise would
# quietly fall back to whatever your global config, or another
# $config_name further up, has. mise ls reports where each pin came from.
for tool in dotenvx jq; do
  source_path="$(run_mise ls --local --json "$tool" |
    sed -n 's/^ *"path": *"\(.*\)",\{0,1\}$/\1/p' | head -n 1)" ||
    die "mise couldn't read $config_file (see its error above)"
  if [ "$source_path" != "$config_file" ]; then
    die_with_config_example "$tool isn't pinned in $config_file;" \
      "its [tools] should contain:"
  fi
done

# Install the pinned dotenvx and jq if needed. Naming the tools stops mise
# installing everything in your global config too.
run_mise install --quiet dotenvx jq ||
  die "mise couldn't install dotenvx and jq (see its error above)"

# Use the exact pinned binaries, never a lookup on PATH. This script handles
# secrets, so a different dotenvx earlier on PATH (a global npm install, or
# one added by direnv) must not be the one that sees them.
dotenvx_bin="$(run_mise which dotenvx)" ||
  die "mise couldn't find the pinned dotenvx (see its error above)"
jq_bin="$(run_mise which jq)" ||
  die "mise couldn't find the pinned jq (see its error above)"

cd "$repo_root"

for file in .env .env.keys; do
  if [[ ! -f "$file" ]]; then
    die "$file not found in $PWD"
  fi
done
keys="$PWD/.env.keys"

# .env.keys holds the private key, so it must never be committed. Refuse to
# run if it already is, or if a `git add -A` would pick it up.
if [ -n "$(git ls-files -- .env.keys)" ]; then
  die ".env.keys is tracked by git; run 'git rm --cached .env.keys'," \
    "add it to .gitignore, and rotate the key, since its history is public" \
    "to anyone with the repository"
fi
if ! git check-ignore -q -- .env.keys; then
  die ".env.keys isn't ignored by git; add it to .gitignore first"
fi

# The public key line has to survive the edit unchanged: dotenvx encrypts
# new values with it.
pubkey_line=$(grep -m1 '^DOTENV_PUBLIC_KEY=' .env) ||
  die ".env has no DOTENV_PUBLIC_KEY line"
pubkey=$(sed -E 's/^DOTENV_PUBLIC_KEY="?([0-9a-f]+).*/\1/' <<<"$pubkey_line")

# The plaintext must stay in memory, so only tmpfs will do. umask 077 keeps
# everything created from here on readable only by you.
base=${XDG_RUNTIME_DIR:-/dev/shm}
if [[ ! -d "$base" ]] || [[ "$(stat -f -c %T "$base")" != tmpfs ]]; then
  die "$base isn't a tmpfs directory; set XDG_RUNTIME_DIR to one"
fi
umask 077
tmp=$(mktemp -d "$base/edit-dotenvx.XXXXXX")
# Bash also runs this on HUP, INT and TERM.
trap 'rm -rf -- "$tmp"' EXIT

# Every file is named .env in its own directory, because dotenvx derives the
# key variable names (DOTENV_PUBLIC_KEY, DOTENV_PRIVATE_KEY) from the filename.
#   old/.env     snapshot of the encrypted .env
#   orig/.env    its plaintext, as first shown in the editor
#   edit/.env    the plaintext being edited
#   merged/.env  the edit, with unchanged lines put back to their ciphertext
#   new/.env     the merged file fully encrypted, to replace .env
mkdir "$tmp/old" "$tmp/orig" "$tmp/edit" "$tmp/merged" "$tmp/new"
cp .env "$tmp/old/.env"
# decrypt --stdout adds a newline after the file's own; drop it.
"$dotenvx_bin" decrypt -f "$tmp/old/.env" -fk "$keys" --stdout |
  sed '${/^$/d}' >"$tmp/orig/.env"
cp "$tmp/orig/.env" "$tmp/edit/.env"
"$dotenvx_bin" get -f "$tmp/orig/.env" --overload --strict >"$tmp/old.json"

# Split the editor setting into words, so values like "code --wait" work.
read -r -a editor <<<"${VISUAL:-${EDITOR:-vi}}"
case "${editor[0]##*/}" in
vim | nvim)
  # No swap, undo or backup files, and no viminfo/shada (which saves
  # registers), so no copy of the plaintext lands outside $tmp.
  editor+=(-n -i NONE -c 'set noundofile nobackup nowritebackup')
  ;;
esac

# Encrypts edit/.env into new/.env and checks the result. Runs as an `if`
# condition, where `set -e` is off, so every step returns on failure.
encrypt() {
  if ! grep -qxF "$pubkey_line" "$tmp/edit/.env"; then
    echo "$prog: keep the DOTENV_PUBLIC_KEY line exactly as it was" >&2
    return 1
  fi

  # Lines of old/.env and orig/.env pair up one to one unless a value spans
  # several lines; if one does, skip this and re-encrypt every value.
  if (($(wc -l <"$tmp/old/.env") == $(wc -l <"$tmp/orig/.env"))); then
    awk 'FNR == NR { enc[FNR] = $0; next }
         FILENAME == ARGV[2] { if (!($0 in keep)) keep[$0] = enc[FNR]; next }
         { print(($0 in keep) ? keep[$0] : $0) }' \
      "$tmp/old/.env" "$tmp/orig/.env" "$tmp/edit/.env" \
      >"$tmp/merged/.env" || return 1
  else
    cp "$tmp/edit/.env" "$tmp/merged/.env" || return 1
  fi
  # Encrypts only the values that are still plaintext.
  "$dotenvx_bin" encrypt -f "$tmp/merged/.env" --with "$pubkey" --stdout |
    sed '${/^$/d}' >"$tmp/new/.env" || return 1

  # Names only: printing these lines would print the plaintext.
  local plain
  plain=$(
    grep -E '^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=' \
      "$tmp/new/.env" |
      grep -v '^DOTENV_PUBLIC_KEY=' |
      grep -vE "=[[:space:]]*[\"']?encrypted:" |
      sed -E 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*).*/\2/'
  ) || true
  if [[ -n "$plain" ]]; then
    echo "$prog: still plaintext after encrypting:" $plain >&2
    return 1
  fi

  # Decrypt the result and compare it with what you wrote, value by value.
  "$dotenvx_bin" get -f "$tmp/edit/.env" --overload --strict \
    >"$tmp/want.json" || return 1
  "$dotenvx_bin" get -f "$tmp/new/.env" -fk "$keys" --overload --strict \
    >"$tmp/got.json" || return 1
  if ! cmp -s "$tmp/want.json" "$tmp/got.json"; then
    echo "$prog: the encrypted file doesn't decrypt to what you wrote" >&2
    return 1
  fi
}

# Open the editor until the result encrypts cleanly, nothing changed, or
# you give up. Without a terminal to ask on, read fails and that's a no.
while true; do
  if ! "${editor[@]}" "$tmp/edit/.env"; then
    die "editor exited with an error; .env left unchanged"
  fi
  if cmp -s "$tmp/orig/.env" "$tmp/edit/.env"; then
    echo "no changes; .env left unchanged"
    exit 0
  fi
  if encrypt; then
    break
  fi
  read -r -p "edit again? [Y/n] " answer || answer=n
  if [[ "$answer" == [nN]* ]]; then
    die ".env left unchanged"
  fi
done

# Don't overwrite changes made while the editor was open, e.g. a git pull.
if ! cmp -s .env "$tmp/old/.env"; then
  die ".env changed while you were editing; nothing written, run again"
fi
cat "$tmp/new/.env" >.env

# Summarize by key name only, comparing the plaintext before and after.
echo "encrypted .env updated:"
"$jq_bin" -rn --slurpfile old "$tmp/old.json" --slurpfile new "$tmp/want.json" '
  $old[0] as $o
  | $new[0] as $n
  | [(($n | keys_unsorted[]) as $k
       | if ($o | has($k) | not) then "  added    \($k)"
         elif $o[$k] != $n[$k] then "  changed  \($k)"
         else empty end),
     (($o | keys_unsorted[]) as $k
       | select($n | has($k) | not)
       | "  removed  \($k)")]
  | if . == [] then "  no values changed, only comments or layout"
    else .[] end'
echo "commit .env, then restart anything that loads it"
