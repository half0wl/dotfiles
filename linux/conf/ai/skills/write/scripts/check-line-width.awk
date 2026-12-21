# https://github.com/half0wl/dotfiles
#
# check-line-width.awk
#
# Checks that Markdown lines do not exceed max columns (default 79). Skips
# leading YAML frontmatter and unbreakable single-URL lines outside code
# blocks, headings, and tables.
#
# Usage:
#   awk -v max=79 -v label=FILE -v quiet=0 -f check-line-width.awk FILE

BEGIN {
  if (max == "") max = 79
  if (quiet == "") quiet = 0
  utf8_bytes = (length("\303\251") == 2)
}

{
  line = $0
  sub(/\r$/, "", line)
  lines[NR] = line
}

function char_len(s,    tmp) {
  if (!utf8_bytes) return length(s)
  tmp = s
  gsub(/[\200-\277]/, "", tmp)
  return length(tmp)
}

function is_exempt_url_line(s,    rest) {
  if (s ~ /^[ \t]*\[[^]]+\]:[ \t]+[^ \t]+[ \t]*$/) return 1
  rest = s
  sub(/^[ \t]*(>[ \t]*)*/, "", rest)
  sub(/^([-*+]|[0-9]+[.)])[ \t]+/, "", rest)
  if (rest ~ /^<?https?:\/\/[^ \t>]+>?[.,)]?[ \t]*$/) return 1
  if (rest ~ /^\[[^]]+\]\(https?:\/\/[^ \t)]+\)[.,)]?[ \t]*$/) return 1
  return 0
}

END {
  if (NR == 0) exit 0

  start_line = 1
  if (lines[1] == "---") {
    for (k = 2; k <= NR; k++) {
      if (lines[k] == "---") {
        start_line = k + 1
        break
      }
    }
  }

  in_fence = 0
  fence_char = ""
  fence_len = 0
  bad = 0

  for (k = start_line; k <= NR; k++) {
    line = lines[k]

    if (!in_fence) {
      if (match(line, /^[ \t]*(>[ \t]*)*```+[^`]*$/)) {
        tmp = line
        sub(/^[ \t]*(>[ \t]*)*/, "", tmp)
        match(tmp, /^`+/)
        in_fence = 1
        fence_char = "`"
        fence_len = RLENGTH
      } else if (match(line, /^[ \t]*(>[ \t]*)*~~~+/)) {
        tmp = line
        sub(/^[ \t]*(>[ \t]*)*/, "", tmp)
        match(tmp, /^~+/)
        in_fence = 1
        fence_char = "~"
        fence_len = RLENGTH
      }
    } else {
      tmp = line
      sub(/^[ \t]*(>[ \t]*)*/, "", tmp)
      if ((fence_char == "`" && match(tmp, /^`+[ \t]*$/)) ||
          (fence_char == "~" && match(tmp, /^~+[ \t]*$/))) {
        match(tmp, /^[`~]+/)
        if (RLENGTH >= fence_len) {
          in_fence = 0
          fence_char = ""
          fence_len = 0
        }
      }
    }

    len = char_len(line)
    if (len <= max) continue

    if (!in_fence && line !~ /^[ \t]*#+[ \t]+/ && line !~ /^[ \t]*\|/) {
      if (is_exempt_url_line(line)) continue
    }

    bad = 1
    if (!quiet) {
      printf "%s:%d: line is %d cols (max %d)\n", \
        label, k, len, max > "/dev/stderr"
    }
  }

  exit bad
}
