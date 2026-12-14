#!/usr/bin/env bash
#
# research-project-name.sh
# https://github.com/half0wl/dotfiles
#
# Check whether a project name is free as a domain, a social handle, and a
# GitHub org.
#
# For each name it checks:
#
#   - Domains: every TLD in `tlds`, for the name itself and for each prefix
#     in `domain_prefixes` (getfoo, usefoo, tryfoo).
#   - Handles: GitHub, Bluesky and X, for the name itself and for each
#     suffix in `handle_suffixes` (foo-labs, foo-hq).
#
# How each answer is found, and how far to trust it:
#
#   - Domains ask the TLD's registry over RDAP. "Free" means unregistered;
#     the registry can still reserve the name or price it as premium.
#   - GitHub asks github.com for the profile page. Orgs and users share one
#     namespace, so a user called `foo` blocks an org called `foo`.
#   - Bluesky asks bsky.social to resolve `<name>.bsky.social`.
#   - X asks the public oEmbed API whether a profile exists. Suspended and
#     reserved handles have no profile either, so a free result is only
#     "probably free" and is shown as `~`. X handles can't contain hyphens,
#     so `foo-labs` is checked as `foolabs`.
#
# A check that fails (timeout, rate limit) is shown as `?`. It is never
# reported as free.
#
# Needs `curl`. The names you check are sent to the services above.
#
# Usage:
#
#   ./research-project-name.sh foo
#   ./research-project-name.sh foo,bar,baz
#
# Set `NO_COLOR=1` to turn colors off.
#
# Example Output:
#
#   ./research-project-name.sh vercel
#
#     ━━ vercel ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#
#       DOMAINS        .com    .so    .io   .app    .sh   .dev
#       vercel           ✗      ✓      ✗      ✗      ✗      ✗
#       getvercel        ✓      ✓      ✓      ✓      ✓      ✓
#       usevercel        ✓      ✓      ✓      ✓      ✓      ✓
#       tryvercel        ✗      ✓      ✓      ✓      ✓      ✓
#
#       HANDLES         GitHub   Bluesky      X
#       vercel            ✗         ✗         ✗
#       vercel-labs       ✗         ✓         ~
#       vercel-hq         ✓         ✓         ~
#
#       18/24 domains · 5/9 handles look free
#
#     ✓ free  ✗ taken  ~ probably free  ? check failed  – not valid there
#
# Checking several names adds a summary table that ranks them side by side.
#
set -euo pipefail

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

# TLDs to check. Each one needs a registry in `rdap_base` below.
tlds=(com so io app sh dev)

# Put in front of the name for domains. "" is the name itself.
domain_prefixes=("" get use try)

# Put after the name for handles. "" is the name itself.
handle_suffixes=("" -labs -hq)

# The RDAP server for a TLD. IANA lists most of them at
# <https://data.iana.org/rdap/dns.json>; ccTLDs like .io, .sh and .so are
# missing from that list, so theirs are written out here.
rdap_base() {
  case "$1" in
  com) echo "https://rdap.verisign.com/com/v1" ;;
  app | dev) echo "https://pubapi.registry.google/rdap" ;;
  io | sh) echo "https://rdap.identitydigital.services/rdap" ;;
  so) echo "https://rdap.nic.so" ;;
  esac
}

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

prog="./$(basename -- "$0")"

usage_error() {
  echo "$prog: $*" >&2
  echo "Try '$prog --help' for more information." >&2
  exit 2
}

show_help() {
  cat <<EOF
Usage: $prog NAME[,NAME...]

Check whether a project name is free as a domain, a social handle, and a
GitHub org.

Domains:  .${tlds[*]}
          for the name, and with a prefix (get, use, try)
Handles:  GitHub, Bluesky and X
          for the name, and with a suffix (-labs, -hq)

Examples:
  $prog foo
  $prog foo,bar,baz

Set NO_COLOR=1 to turn colors off.

<https://github.com/half0wl/dotfiles>
EOF
  exit 0
}

for arg in "$@"; do
  case "$arg" in
  -h | --help) show_help ;;
  -*) usage_error "unknown option '$arg'" ;;
  esac
done

if [ $# -eq 0 ]; then
  usage_error "missing a name to check"
fi

if ! command -v curl >/dev/null 2>&1; then
  echo "$prog: curl is required but not installed" >&2
  exit 2
fi

# Accept `foo,bar`, `foo, bar` and `foo bar` alike.
names=()
IFS=', ' read -r -a raw_names <<<"$*"
for raw in "${raw_names[@]}"; do
  if [ -z "$raw" ]; then
    continue
  fi
  name=$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]')
  if ! [[ "$name" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]]; then
    usage_error "'$raw' is not a valid name (use letters, digits and hyphens)"
  fi
  names+=("$name")
done

if [ ${#names[@]} -eq 0 ]; then
  usage_error "missing a name to check"
fi

# ---------------------------------------------------------------------------
# Checks
#
# Each check prints one state:
#
#   free     nobody has it
#   maybe    probably free, but the source can't be sure
#   taken    somebody has it
#   na       the name isn't valid on that platform (e.g. too long)
#   unknown  the check failed
# ---------------------------------------------------------------------------

# Registries throttle bursts with a 429 that clears within a few seconds
# (Google's allows about 10 lookups at once), so retry a few times before
# giving up.
curl_flags=(--silent --max-time 10 --retry 5 --retry-delay 2 --retry-max-time 30)

http_status() {
  curl "${curl_flags[@]}" --output /dev/null --write-out '%{http_code}' "$@" ||
    true
}

# $1 is the full domain, $2 its TLD.
check_domain() {
  local base
  base=$(rdap_base "$2")
  if [ -z "$base" ]; then
    echo unknown
    return
  fi
  case "$(http_status "$base/domain/$1")" in
  200) echo taken ;;
  404) echo free ;;
  *) echo unknown ;;
  esac
}

check_github() {
  if [ ${#1} -gt 39 ]; then
    echo na
    return
  fi
  # Reserved names like `settings` redirect instead of returning a profile.
  case "$(http_status --head "https://github.com/$1")" in
  404) echo free ;;
  200 | 301 | 302) echo taken ;;
  *) echo unknown ;;
  esac
}

check_bluesky() {
  if [ ${#1} -lt 3 ] || [ ${#1} -gt 18 ]; then
    echo na
    return
  fi
  local url body
  url="https://bsky.social/xrpc/com.atproto.identity.resolveHandle"
  body=$(curl "${curl_flags[@]}" "$url?handle=$1.bsky.social" || true)
  case "$body" in
  *'"did"'*) echo taken ;;
  *'Unable to resolve handle'*) echo free ;;
  *) echo unknown ;;
  esac
}

check_x() {
  if [ ${#1} -gt 15 ]; then
    echo na
    return
  fi
  case "$(http_status "https://publish.x.com/oembed?url=https://x.com/$1")" in
  200) echo taken ;;
  404)
    # X only hands out new handles of 5 characters or more.
    if [ ${#1} -lt 5 ]; then echo na; else echo maybe; fi
    ;;
  *) echo unknown ;;
  esac
}

# Runs every check for one name at once. Each check writes its state to a
# file in $2, so the results can be read back in any order.
run_checks() {
  local name=$1 dir=$2
  local prefix tld suffix handle
  for prefix in "${domain_prefixes[@]}"; do
    for tld in "${tlds[@]}"; do
      check_domain "$prefix$name.$tld" "$tld" >"$dir/domain.$prefix$name.$tld" &
    done
  done
  for suffix in "${handle_suffixes[@]}"; do
    handle="$name$suffix"
    check_github "$handle" >"$dir/github.$handle" &
    check_bluesky "$handle" >"$dir/bluesky.$handle" &
    check_x "${handle//-/}" >"$dir/x.$handle" &
  done
  wait
}

# A check that never finished leaves an empty file, which reads as unknown.
result() {
  local state
  state=$(cat "$1" 2>/dev/null || true)
  echo "${state:-unknown}"
}

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  bold=$'\033[1m' dim=$'\033[2m' reset=$'\033[0m'
  red=$'\033[31m' green=$'\033[32m' yellow=$'\033[33m' cyan=$'\033[36m'
else
  bold="" dim="" reset="" red="" green="" yellow="" cyan=""
fi

domain_column=7
handle_column=10
rule_width=60
bar_width=12

repeat() {
  local i
  for ((i = 0; i < $2; i++)); do
    printf '%s' "$1"
  done
}

# Prints text centered in a column. Takes the visible length, because color
# codes and multi-byte glyphs make ${#text} wrong.
center() {
  local text=$1 visible=$2 width=$3
  local left=$(((width - visible) / 2))
  local right=$((width - visible - left))
  printf '%*s%s%*s' "$left" '' "$text" "$right" ''
}

glyph() {
  case "$1" in
  free) printf '%s' "$bold$green✓$reset" ;;
  maybe) printf '%s' "$yellow~$reset" ;;
  taken) printf '%s' "$dim$red✗$reset" ;;
  na) printf '%s' "$dim–$reset" ;;
  *) printf '%s' "$yellow?$reset" ;;
  esac
}

# A heading with a rule running out to the right: `━━ foo ━━━━━━━━`.
heading() {
  printf '\n  %s━━%s %s%s%s %s' "$dim" "$reset" "$bold$cyan" "$1" "$reset" "$dim"
  repeat '━' $((rule_width - ${#1} - 4))
  printf '%s\n' "$reset"
}

bar() {
  local open=$1 total=$2
  local filled=$((open * bar_width / total))
  printf '%s' "$green"
  repeat '█' "$filled"
  printf '%s' "$reset$dim"
  repeat '░' $((bar_width - filled))
  printf '%s' "$reset"
}

# A spinner on stderr while the checks for one name run. Only when stderr is
# a terminal, so piped output stays clean.
spin_until_done() {
  local pid=$1 name=$2 dir=$3 total=$4
  if ! [ -t 2 ]; then
    return
  fi
  local frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  local tick=0 finished
  while kill -0 "$pid" 2>/dev/null; do
    finished=$(find "$dir" -type f -size +0 | wc -l | tr -d ' ')
    printf '\r  %s%s%s %s%s%s  %s%s/%s checks%s' \
      "$cyan" "${frames[tick % ${#frames[@]}]}" "$reset" \
      "$bold" "$name" "$reset" "$dim" "$finished" "$total" "$reset" >&2
    tick=$((tick + 1))
    sleep 0.1
  done
  printf '\r\033[K' >&2
}

# One line per name for the summary: `name|.com state|exact open|exact
# total|open|total`. "Exact" means the name with no prefix or suffix.
summary_rows=()

render_name() {
  local name=$1 dir=$2
  local prefix suffix tld platform state label
  local domains_open=0 domains_total=0 handles_open=0 handles_total=0
  local exact_open=0 exact_total=0 failed=0 com_state="unknown"

  local label_width=7
  for label in "${domain_prefixes[@]/%/$name}" "${handle_suffixes[@]/#/$name}"; do
    if [ ${#label} -gt "$label_width" ]; then
      label_width=${#label}
    fi
  done
  label_width=$((label_width + 3))

  heading "$name"

  printf '\n    %s%-*s' "$dim" "$label_width" "DOMAINS"
  for tld in "${tlds[@]}"; do
    center ".$tld" $((${#tld} + 1)) "$domain_column"
  done
  printf '%s\n' "$reset"

  for prefix in "${domain_prefixes[@]}"; do
    printf '    %-*s' "$label_width" "$prefix$name"
    for tld in "${tlds[@]}"; do
      state=$(result "$dir/domain.$prefix$name.$tld")
      center "$(glyph "$state")" 1 "$domain_column"

      domains_total=$((domains_total + 1))
      if [ -z "$prefix" ]; then
        exact_total=$((exact_total + 1))
        if [ "$tld" = com ]; then
          com_state=$state
        fi
      fi
      case "$state" in
      free | maybe)
        domains_open=$((domains_open + 1))
        if [ -z "$prefix" ]; then
          exact_open=$((exact_open + 1))
        fi
        ;;
      unknown) failed=$((failed + 1)) ;;
      esac
    done
    printf '\n'
  done

  printf '\n    %s%-*s' "$dim" "$label_width" "HANDLES"
  center "GitHub" 6 "$handle_column"
  center "Bluesky" 7 "$handle_column"
  center "X" 1 "$handle_column"
  printf '%s\n' "$reset"

  for suffix in "${handle_suffixes[@]}"; do
    printf '    %-*s' "$label_width" "$name$suffix"
    for platform in github bluesky x; do
      state=$(result "$dir/$platform.$name$suffix")
      center "$(glyph "$state")" 1 "$handle_column"

      handles_total=$((handles_total + 1))
      if [ -z "$suffix" ]; then
        exact_total=$((exact_total + 1))
      fi
      case "$state" in
      free | maybe)
        handles_open=$((handles_open + 1))
        if [ -z "$suffix" ]; then
          exact_open=$((exact_open + 1))
        fi
        ;;
      unknown) failed=$((failed + 1)) ;;
      esac
    done
    printf '\n'
  done

  printf '\n    %s%s/%s%s domains %s·%s %s%s/%s%s handles look free' \
    "$bold" "$domains_open" "$domains_total" "$reset" "$dim" "$reset" \
    "$bold" "$handles_open" "$handles_total" "$reset"
  if [ "$failed" -gt 0 ]; then
    printf ' %s·%s %s%s checks failed%s' "$dim" "$reset" "$yellow" "$failed" "$reset"
  fi
  printf '\n'

  summary_rows+=("$name|$com_state|$exact_open|$exact_total|$((domains_open + handles_open))|$((domains_total + handles_total))")
}

render_summary() {
  local row name com_state exact_open exact_total open total
  local name_width=4

  for name in "${names[@]}"; do
    if [ ${#name} -gt "$name_width" ]; then
      name_width=${#name}
    fi
  done
  name_width=$((name_width + 3))

  heading "Summary"

  printf '\n    %s%-*s' "$dim" "$name_width" "NAME"
  center ".com" 4 8
  center "EXACT" 5 9
  printf '  ALL%s\n' "$reset"

  for row in "${summary_rows[@]}"; do
    IFS='|' read -r name com_state exact_open exact_total open total <<<"$row"
    printf '    %s%-*s%s' "$bold" "$name_width" "$name" "$reset"
    center "$(glyph "$com_state")" 1 8
    center "$exact_open/$exact_total" $((${#exact_open} + ${#exact_total} + 1)) 9
    printf '  %s  %s/%s\n' "$(bar "$open" "$total")" "$open" "$total"
  done

  printf '\n    %sEXACT is the name with no prefix or suffix: %s TLDs and 3 handles.%s\n' \
    "$dim" "${#tlds[@]}" "$reset"
}

render_legend() {
  printf '\n  %s  %s  %s  %s  %s\n' \
    "$(glyph free) free" \
    "$(glyph taken) taken" \
    "$(glyph maybe) probably free" \
    "$(glyph unknown) check failed" \
    "$(glyph na) not valid there"
  printf '\n%s' "$dim"
  cat <<'EOF'
  Domains  Free means unregistered. It can still be reserved or premium.
  GitHub   Orgs and users share one namespace.
  Bluesky  Checks <name>.bsky.social.
  X        No public profile found. Suspended and reserved handles look
           the same. Hyphens are dropped: foo-labs is checked as foolabs.
EOF
  printf '%s\n' "$reset"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
trap 'printf "\r\033[K" >&2; exit 130' INT

checks_per_name=$((${#domain_prefixes[@]} * ${#tlds[@]} + ${#handle_suffixes[@]} * 3))

for name in "${names[@]}"; do
  dir="$workdir/$name"
  mkdir -p "$dir"

  run_checks "$name" "$dir" &
  spin_until_done $! "$name" "$dir" "$checks_per_name"
  wait

  render_name "$name" "$dir"
done

if [ ${#names[@]} -gt 1 ]; then
  render_summary
fi

render_legend
