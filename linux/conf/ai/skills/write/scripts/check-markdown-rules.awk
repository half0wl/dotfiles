# https://github.com/half0wl/dotfiles
#
# check-markdown-rules.awk
#
# Enforces Markdown structural rules from the write skill:
#   1. No Mermaid or other diagram-language fences (use fenced ASCII).
#   2. Put ASCII and box-drawing diagrams inside fenced code blocks.
#   3. Match project-name formatting in prose to the top-level `#` heading.
#
# Usage:
#   awk -v label=FILE -v quiet=0 -f check-markdown-rules.awk FILE

BEGIN {
  if (quiet == "") quiet = 0
  bad = 0

  split("mermaid mmd plantuml puml uml graphviz dot d2 nomnoml pikchr " \
        "kroki vega vega-lite", diag_arr, " ")
  for (k in diag_arr) {
    banned_diag[diag_arr[k]] = 1
  }

  split("plan notes changelog todo summary overview architecture " \
        "contributing security license readme guide", gen_arr, " ")
  for (k in gen_arr) {
    generic_h1[gen_arr[k]] = 1
  }

  box_n = split("┌ ┐ └ ┘ ─ │ ├ ┤ ┬ ┴ ┼ ╭ ╮ ╰ ╯ ╔ ╗ ╚ ╝ ═ ║", box_arr, " ")
}

{
  line = $0
  sub(/\r$/, "", line)
  lines[NR] = line
}

function report(ln, msg) {
  bad = 1
  if (!quiet) {
    printf "%s:%d: %s\n", label, ln, msg > "/dev/stderr"
  }
}

function find_closing_ticks(s, ticks, tlen,    off, pos, abs_pos, nxt) {
  off = 0
  while ((pos = index(substr(s, off + 1), ticks)) > 0) {
    abs_pos = off + pos
    nxt = substr(s, abs_pos + tlen, 1)
    if (nxt != "`") {
      if (abs_pos == 1 || substr(s, abs_pos - 1, 1) != "`") {
        return abs_pos
      }
    }
    off = abs_pos
  }
  return 0
}

function strip_inline_code(s,    out, rem, ticks, tlen, after, cpos) {
  out = ""
  rem = s
  while (match(rem, /`+/)) {
    out = out substr(rem, 1, RSTART - 1)
    tlen = RLENGTH
    ticks = substr(rem, RSTART, tlen)
    after = substr(rem, RSTART + tlen)
    cpos = find_closing_ticks(after, ticks, tlen)
    if (cpos == 0) {
      out = out ticks
      rem = after
    } else {
      out = out " "
      rem = substr(after, cpos + tlen)
    }
  }
  return out rem
}

function has_box_glyph(s,    b) {
  for (b = 1; b <= box_n; b++) {
    if (index(s, box_arr[b]) > 0) return 1
  }
  return 0
}

function is_bound_char(c) {
  if (c == "") return 0
  return (c ~ /[A-Za-z0-9_\/.~$-]/)
}

function has_bare_proj(s, name,    nlen, off, pos, abs_pos, pre, post) {
  nlen = length(name)
  off = 0
  while ((pos = index(substr(s, off + 1), name)) > 0) {
    abs_pos = off + pos
    pre = (abs_pos > 1 ? substr(s, abs_pos - 1, 1) : "")
    post = substr(s, abs_pos + nlen, 1)
    if (!is_bound_char(pre) && !is_bound_char(post)) {
      return 1
    }
    off = abs_pos
  }
  return 0
}

function has_code_proj(s, name,    rem, ticks, tlen, after, cpos, span) {
  rem = s
  while (match(rem, /`+/)) {
    tlen = RLENGTH
    ticks = substr(rem, RSTART, tlen)
    after = substr(rem, RSTART + tlen)
    cpos = find_closing_ticks(after, ticks, tlen)
    if (cpos == 0) break
    span = substr(after, 1, cpos - 1)
    if (tlen > 1 && length(span) >= 2 &&
        substr(span, 1, 1) == " " &&
        substr(span, length(span), 1) == " ") {
      span = substr(span, 2, length(span) - 2)
    }
    if (span == name) return 1
    rem = substr(after, cpos + tlen)
  }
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
  in_comment = 0
  prev_diag = 0
  h1_ln = 0
  proj_mode = ""
  proj_name = ""

  for (k = start_line; k <= NR; k++) {
    line = lines[k]

    if (!in_fence && !in_comment) {
      trimmed = line
      sub(/^[ \t]*(>[ \t]*)*/, "", trimmed)
      if (match(trimmed, /^(```+|~~~+)/)) {
        f_len = RLENGTH
        f_char = substr(trimmed, 1, 1)
        if (f_char == "`" && index(substr(trimmed, f_len + 1), "`") > 0) {
          # Inline code span starting at column 0, not a fence.
        } else {
          in_fence = 1
          fence_char = f_char
          fence_len = f_len
          prev_diag = 0
          info = substr(trimmed, f_len + 1)
          sub(/^[ \t]+/, "", info)
          sub(/[ \t].*$/, "", info)
          info = tolower(info)
          if (info in banned_diag) {
            fmt = "diagram language '%s' is not allowed; use fenced ASCII"
            report(k, sprintf(fmt, info))
          }
          continue
        }
      }
    } else if (in_fence) {
      trimmed = line
      sub(/^[ \t]*(>[ \t]*)*/, "", trimmed)
      if ((fence_char == "`" && match(trimmed, /^`+[ \t]*$/)) ||
          (fence_char == "~" && match(trimmed, /^~+[ \t]*$/))) {
        match(trimmed, /^[`~]+/)
        if (RLENGTH >= fence_len) {
          in_fence = 0
          fence_char = ""
          fence_len = 0
        }
      }
      continue
    }

    no_code = strip_inline_code(line)
    if (in_comment) {
      pos = index(no_code, "-->")
      if (pos == 0) continue
      in_comment = 0
      no_code = substr(no_code, pos + 3)
    }
    while ((pos = index(no_code, "<!--")) > 0) {
      end_pos = index(substr(no_code, pos + 4), "-->")
      if (end_pos > 0) {
        no_code = substr(no_code, 1, pos - 1) " " \
                  substr(no_code, pos + 3 + end_pos + 3)
      } else {
        no_code = substr(no_code, 1, pos - 1)
        in_comment = 1
        break
      }
    }

    if (h1_ln == 0 && line ~ /^#[ \t]+/) {
      h1_ln = k
      h1_text = line
      sub(/^#[ \t]+/, "", h1_text)
      sub(/[ \t]+$/, "", h1_text)
      if (h1_text ~ /^`[A-Za-z0-9][A-Za-z0-9_.-]*`$/) {
        proj_mode = "code"
        proj_name = substr(h1_text, 2, length(h1_text) - 2)
      } else if (h1_text ~ /^[A-Za-z][A-Za-z0-9_.-]*$/ &&
                 !(tolower(h1_text) in generic_h1)) {
        proj_mode = "plain"
        proj_name = h1_text
      }
      prev_diag = 0
      continue
    }

    trimmed = no_code
    sub(/^[ \t]*(>[ \t]*)*/, "", trimmed)
    if (trimmed !~ /^\|/ && (no_code ~ /\+--+\+/ || has_box_glyph(no_code))) {
      if (!prev_diag) {
        report(k, "put ASCII diagrams inside a fenced code block")
      }
      prev_diag = 1
    } else {
      prev_diag = 0
    }

    if (proj_mode == "code" && k != h1_ln) {
      if (line ~ /^[ \t]*\[[^]]+\]:/) continue
      prose = no_code
      gsub(/\]\([^)]*\)/, "] ", prose)
      gsub(/https?:\/\/[^ \t)>]+/, " ", prose)
      if (has_bare_proj(prose, proj_name)) {
        fmt = "format project name '%s' as `%s` to match '# `%s`'"
        report(k, sprintf(fmt, proj_name, proj_name, proj_name))
      }
    } else if (proj_mode == "plain" && k != h1_ln) {
      if (!in_comment && has_code_proj(line, proj_name)) {
        fmt = "write project name '%s' without code ticks to match '# %s'"
        report(k, sprintf(fmt, proj_name, proj_name))
      }
    }
  }

  exit bad
}
