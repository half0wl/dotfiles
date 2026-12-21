#!/usr/bin/env bash
# https://github.com/half0wl/dotfiles
#
# lint-asd-ste100.sh
#
# Lints prose drafts, Markdown files, and directories against the
# deterministic subset of ASD-STE100 Simplified Technical English rules.
#
# Usage:
#   lint-asd-ste100.sh FILE...        Print one summary line per file.
#   lint-asd-ste100.sh DIR...         Lint `*.md` files under DIR.
#   lint-asd-ste100.sh < draft.md     Lint standard input and print JSON.
#   lint-asd-ste100.sh --json FILE    Print full JSON metrics and samples.
#   lint-asd-ste100.sh --check PATH   List targets with violations and exit 1.
#   lint-asd-ste100.sh --count PATH   Print how many targets have violations.
#   lint-asd-ste100.sh --help         Show this help.

set -euo pipefail

prog="$(basename -- "$0")"
script_dir="$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")"
strip_awk="$script_dir/strip-code.awk"
structure_awk="$script_dir/analyze-structure.awk"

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

Lints prose drafts, Markdown files, and directories against the deterministic
subset of ASD-STE100 Simplified Technical English rules.

Targets:
  FILE          Lint the specified file.
  DIR           Recursively lint \`*.md\` files under DIR, skipping symlinks
                and hidden directories.
  -             Read text from standard input. Piped standard input with no
                PATH arguments also reads from standard input.

Options:
      --json    Print full JSON metrics and violation samples (for standard
                input or a single file). Default for piped standard input.
      --check   Print targets with violations (\`<stdin>\` for stdin), one per
                line. Exits 1 if any have violations.
      --count   Print how many targets have violations.
  -h, --help    Show this help.
EOF
  exit 0
}

[[ -f $strip_awk ]] || die "missing awk script: $strip_awk"
[[ -f $structure_awk ]] || die "missing awk script: $structure_awk"

join_alternation() {
  local IFS='|'
  printf '%s' "$*"
}

readonly -a MARKETING_TERMS=(
  battle-tested
  best-in-class
  blazing
  cutting-edge
  delightful
  effortless
  effortlessly
  elegant
  empower
  empowers
  enterprise-grade
  first-class
  game-changing
  lightning-fast
  next-generation
  powerful
  revolutionary
  robust
  seamless
  seamlessly
  state-of-the-art
  supercharge
  turnkey
  unleash
  unlock
  world-class
)

readonly -a BANNED_TERMS=(
  "a variety of"
  acquire
  acquired
  acquires
  acquiring
  additionally
  aforementioned
  amongst
  began
  begin
  begins
  begun
  commence
  commenced
  commences
  commencing
  comprehensive
  comprehensively
  concerning
  demonstrate
  demonstrated
  demonstrates
  demonstrating
  "due to the fact that"
  ensure
  ensured
  ensures
  ensuring
  facilitate
  facilitated
  facilitates
  facilitating
  furthermore
  henceforth
  "in order to"
  "in the event that"
  initiate
  initiated
  initiates
  initiating
  "it is important to note"
  "(?<!gross )leverage"
  leveraged
  leverages
  leveraging
  moreover
  myriad
  numerous
  obtain
  obtained
  obtaining
  obtains
  originate
  plethora
  "prior to"
  regarding
  "subsequent to"
  therein
  utilization
  utilize
  utilized
  utilizes
  utilizing
  whilst
)

readonly -a BRITISH_TERMS=(
  analyse
  analysed
  analysing
  artefact
  artefacts
  authorise
  authorised
  authorises
  authorising
  behaviour
  behaviours
  catalogue
  catalogues
  categorise
  categorised
  categorises
  categorising
  centre
  centred
  centres
  colour
  coloured
  colours
  customise
  customised
  customises
  customising
  defence
  defences
  emphasise
  emphasised
  emphasises
  emphasising
  favour
  favoured
  favourite
  favourites
  favours
  fibre
  fibres
  flavour
  flavoured
  flavours
  fulfil
  fulfils
  grey
  honour
  honoured
  honours
  initialise
  initialised
  initialises
  initialising
  labour
  labours
  minimise
  minimised
  minimises
  minimising
  modelled
  modelling
  neighbour
  neighbours
  normalise
  normalised
  normalises
  normalising
  optimise
  optimised
  optimises
  optimising
  organisation
  organisations
  organise
  organised
  organises
  organising
  prioritise
  prioritised
  prioritises
  prioritising
  realise
  realised
  realises
  realising
  recognise
  recognised
  recognises
  recognising
  serialise
  serialised
  serialises
  serialising
  signalling
  specialise
  specialised
  specialises
  specialising
  standardise
  standardised
  standardises
  standardising
  summarise
  summarised
  summarises
  summarising
  travelled
  travelling
  unauthorised
)

readonly -a PHRASAL_TERMS=(
  "circle back"
  "dive into"
  "dives into"
  "diving into"
  "drill down"
  "kick off"
  "kicks off"
  "ramp up"
  "reach out"
  "reaching out"
  "roll out"
  "rolls out"
  "spin down"
  "spin up"
  "spun up"
  "tear down"
)

readonly -a MODAL_HEDGE_TERMS=(
  "as mentioned"
  "as noted above"
  "can help to"
  "it is important to note"
  "it should be noted"
  "it is worth noting"
  "let me quickly"
  "let us quickly"
  "may help to"
  "might help to"
  "please note that"
)

readonly -a NOMINALIZATION_TERMS=(
  "carry out"
  "carries out"
  "conduct(?:s|ed)?"
  "make use of"
  "makes use of"
  "perform(?:s|ed)?"
  "provide(?:s|d)?"
)

readonly -a BE_FORMS=(
  am
  are
  be
  been
  being
  is
  was
  were
)

readonly -a PP_IRREG_FORMS=(
  built
  "done"
  drawn
  found
  given
  got
  gotten
  held
  kept
  known
  made
  put
  read
  run
  seen
  sent
  set
  shown
  taken
  thrown
  written
)

MARKETING_RE="$(join_alternation "${MARKETING_TERMS[@]}")"
BANNED_RE="$(join_alternation "${BANNED_TERMS[@]}")"
BRITISH_RE="$(join_alternation "${BRITISH_TERMS[@]}")"
PHRASAL_RE="$(join_alternation "${PHRASAL_TERMS[@]}")"
MODAL_HEDGE_RE="$(join_alternation "${MODAL_HEDGE_TERMS[@]}")"
NOM_VERBS_RE="(?:$(join_alternation "${NOMINALIZATION_TERMS[@]}"))"
BE_RE="(?:$(join_alternation "${BE_FORMS[@]}"))"
PP_IRREG_RE="(?:$(join_alternation "${PP_IRREG_FORMS[@]}"))"
readonly MARKETING_RE BANNED_RE BRITISH_RE PHRASAL_RE MODAL_HEDGE_RE
readonly NOM_VERBS_RE BE_RE PP_IRREG_RE

readonly CONTRACTION_PAT="\b\w+['’](?:t|re|ve|ll|d|s|m)\b"
readonly RFC_ED_SKIP='(?-i:(?!(?:REQUIRED|RECOMMENDED)\b))'
readonly PASSIVE_PAT="\b${BE_RE}\s+(?:${RFC_ED_SKIP}\w+ed|${PP_IRREG_RE})\b"
readonly ING_PAT="\b${BE_RE}\s+\w+ing\b"
readonly NOM1_PAT="\b${NOM_VERBS_RE}\b"
readonly NOM2_PAT='\b\w{4,}(?:tion|ment|ance|ence)\s+of\b'
readonly PHRASAL_PAT="(?<![a-z])(?:${PHRASAL_RE})(?![a-z])"
readonly BANNED_PAT="(?<![a-z])(?:${BANNED_RE})(?![a-z])"
readonly BRITISH_PAT="(?<![a-z])(?:${BRITISH_RE})(?![a-z])"
readonly MARKETING_PAT="(?<![a-z])(?:${MARKETING_RE})(?![a-z])"
readonly MODAL_PAT="(?<![a-z])(?:${MODAL_HEDGE_RE})(?![a-z])"

mode="auto"
path_args=()

while (($# > 0)); do
  case "$1" in
  --check | --count | --json)
    if [[ $mode != auto ]]; then
      usage_error "--check, --count, and --json cannot be used together"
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

strip_code() {
  awk -f "$strip_awk" "$1"
}

analyze_structure() {
  awk -f "$structure_awk" "$1"
}

count_pcre() {
  local flags=$1
  local pattern=$2
  local file=$3
  local count
  count=$({
    grep -zoP ${flags:+"$flags"} "$pattern" "$file" 2>/dev/null || true
  } | tr -cd '\0' | wc -c)
  printf '%d' "$count"
}

sample_pcre() {
  local flags=$1
  local pattern=$2
  local file=$3
  local match norm count=0
  local -A seen=()
  while IFS= read -r -d '' match; do
    norm="${match//$'\n'/ }"
    norm="${norm//$'\r'/ }"
    norm="${norm//$'\t'/ }"
    while [[ $norm == *"  "* ]]; do
      norm="${norm//  / }"
    done
    norm="${norm,,}"
    [[ -n $norm && -z ${seen[$norm]:-} ]] || continue
    seen[$norm]=1
    printf '%s\n' "$norm"
    count=$((count + 1))
    ((count == 6)) && break
  done < <(
    grep -zoP ${flags:+"$flags"} "$pattern" "$file" 2>/dev/null || true
  )
}

format_json_array() {
  local items=("$@")
  if ((${#items[@]} == 0)); then
    printf '[]'
    return
  fi
  printf '[\n'
  local i escaped
  for ((i = 0; i < ${#items[@]}; i++)); do
    escaped=${items[$i]//\\/\\\\}
    escaped=${escaped//\"/\\\"}
    escaped=${escaped//$'\t'/\\t}
    escaped=${escaped//$'\r'/}
    escaped=${escaped//$'\n'/ }
    if ((i + 1 < ${#items[@]})); then
      printf '      "%s",\n' "$escaped"
    else
      printf '      "%s"\n' "$escaped"
    fi
  done
  printf '    ]'
}

# Sets LINT_TOTAL and LINT_EM_DASH for callers that check violation counts.
LINT_TOTAL=0
LINT_EM_DASH=0

lint_file() {
  local raw_file=$1
  local output_mode=$2
  local label=${3:-}

  local clean_file
  clean_file=$(mktemp)
  trap 'rm -f -- "$clean_file"' RETURN

  strip_code "$raw_file" >"$clean_file"

  local struct_lines=()
  mapfile -t struct_lines < <(analyze_structure "$clean_file")

  local words sentences long_sent longest_sent long_para
  read -r words sentences long_sent longest_sent long_para \
    <<<"${struct_lines[0]}"
  local sample_long_sent=("${struct_lines[@]:1}")

  local semicolon contraction passive ing_verb nom1 nom2 nominalization
  local phrasal banned british marketing modal_hedge em_dash

  semicolon=$(count_pcre "" ';' "$clean_file")
  contraction=$(count_pcre "" "$CONTRACTION_PAT" "$clean_file")
  passive=$(count_pcre "-i" "$PASSIVE_PAT" "$clean_file")
  ing_verb=$(count_pcre "-i" "$ING_PAT" "$clean_file")
  nom1=$(count_pcre "-i" "$NOM1_PAT" "$clean_file")
  nom2=$(count_pcre "-i" "$NOM2_PAT" "$clean_file")
  nominalization=$((nom1 + nom2))
  phrasal=$(count_pcre "-i" "$PHRASAL_PAT" "$clean_file")
  banned=$(count_pcre "-i" "$BANNED_PAT" "$clean_file")
  british=$(count_pcre "-i" "$BRITISH_PAT" "$clean_file")
  marketing=$(count_pcre "-i" "$MARKETING_PAT" "$clean_file")
  modal_hedge=$(count_pcre "-i" "$MODAL_PAT" "$clean_file")
  em_dash=$(count_pcre "" '[—–]' "$clean_file")

  local total
  total=$((long_sent + semicolon + em_dash + contraction + passive + \
    ing_verb + nominalization + phrasal + banned + british + marketing + \
    modal_hedge + long_para))

  LINT_TOTAL=$total
  LINT_EM_DASH=$em_dash

  if [[ $output_mode == quiet ]]; then
    return
  fi

  local scaled per100w
  scaled=$(((total * 10000 + words / 2) / words))
  printf -v per100w '%d.%02d' "$((scaled / 100))" "$((scaled % 100))"

  if [[ $output_mode == summary ]]; then
    printf '%-48s words=%4d total=%3d per100w=%6.2f em_dash=%2d\n' \
      "$label" "$words" "$total" "$per100w" "$em_dash"
    return
  fi

  local sample_contraction=() sample_passive=() sample_ing=()
  local sample_nom=() sample_phrasal=() sample_banned=()
  local sample_marketing=() sample_modal=() sample_british=()

  if ((contraction > 0)); then
    mapfile -t sample_contraction \
      < <(sample_pcre "" "$CONTRACTION_PAT" "$clean_file")
  fi
  if ((passive > 0)); then
    mapfile -t sample_passive \
      < <(sample_pcre "-i" "$PASSIVE_PAT" "$clean_file")
  fi
  if ((ing_verb > 0)); then
    mapfile -t sample_ing < <(sample_pcre "-i" "$ING_PAT" "$clean_file")
  fi
  if ((nominalization > 0)); then
    mapfile -t sample_nom < <(
      sample_pcre "-i" "(?:${NOM1_PAT}|${NOM2_PAT})" "$clean_file"
    )
  fi
  if ((phrasal > 0)); then
    mapfile -t sample_phrasal \
      < <(sample_pcre "-i" "$PHRASAL_PAT" "$clean_file")
  fi
  if ((banned > 0)); then
    mapfile -t sample_banned \
      < <(sample_pcre "-i" "$BANNED_PAT" "$clean_file")
  fi
  if ((british > 0)); then
    mapfile -t sample_british \
      < <(sample_pcre "-i" "$BRITISH_PAT" "$clean_file")
  fi
  if ((marketing > 0)); then
    mapfile -t sample_marketing \
      < <(sample_pcre "-i" "$MARKETING_PAT" "$clean_file")
  fi
  if ((modal_hedge > 0)); then
    mapfile -t sample_modal < <(sample_pcre "-i" "$MODAL_PAT" "$clean_file")
  fi

  cat <<EOF
{
  "words": ${words},
  "sentences": ${sentences},
  "violations": {
    "long_sentence(>20w)": ${long_sent},
    "semicolon": ${semicolon},
    "dash(em/en)": ${em_dash},
    "contraction": ${contraction},
    "passive_voice": ${passive},
    "ing_main_verb": ${ing_verb},
    "nominalization": ${nominalization},
    "phrasal_verb": ${phrasal},
    "banned_word": ${banned},
    "british_spelling": ${british},
    "marketing_adjective": ${marketing},
    "modal_hedge": ${modal_hedge},
    "long_paragraph(>6s)": ${long_para}
  },
  "total": ${total},
  "total_per100w": ${per100w},
  "em_dash(slop-marker)": ${em_dash},
  "longest_sentence_words": ${longest_sent},
  "samples": {
    "long_sentence": $(format_json_array "${sample_long_sent[@]}"),
    "contraction": $(format_json_array "${sample_contraction[@]}"),
    "passive_voice": $(format_json_array "${sample_passive[@]}"),
    "ing_main_verb": $(format_json_array "${sample_ing[@]}"),
    "nominalization": $(format_json_array "${sample_nom[@]}"),
    "phrasal_verb": $(format_json_array "${sample_phrasal[@]}"),
    "banned_word": $(format_json_array "${sample_banned[@]}"),
    "british_spelling": $(format_json_array "${sample_british[@]}"),
    "marketing_adjective": $(format_json_array "${sample_marketing[@]}"),
    "modal_hedge": $(format_json_array "${sample_modal[@]}")
  }
}
EOF
}

targets=()
labels=()
stdin_file=""
trap 'if [[ -n $stdin_file ]]; then rm -f -- "$stdin_file"; fi' EXIT

add_stdin_target() {
  if [[ -z $stdin_file ]]; then
    stdin_file=$(mktemp)
    cat >"$stdin_file"
  fi
  targets+=("$stdin_file")
  labels+=("<stdin>")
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

stdin_default=false
if ((${#path_args[@]} == 0)); then
  if [[ ! -t 0 || $mode == json ]]; then
    add_stdin_target
    stdin_default=true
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

if [[ $mode == auto ]]; then
  if [[ $stdin_default == true ]]; then
    mode="json"
  else
    mode="summary"
  fi
fi

if ((${#targets[@]} == 0)); then
  if [[ $mode == count ]]; then
    echo 0
  fi
  exit 0
fi

if [[ $mode == json ]]; then
  if ((${#targets[@]} != 1)); then
    usage_error "--json accepts standard input or a single file"
  fi
  lint_file "${targets[0]}" json "${labels[0]}"
  exit 0
fi

if [[ $mode == summary ]]; then
  for ((i = 0; i < ${#targets[@]}; i++)); do
    lint_file "${targets[$i]}" summary "${labels[$i]}"
  done
  exit 0
fi

flagged=()
for ((i = 0; i < ${#targets[@]}; i++)); do
  lint_file "${targets[$i]}" quiet
  if ((LINT_TOTAL > 0 || LINT_EM_DASH > 0)); then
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
