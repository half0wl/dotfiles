# https://github.com/half0wl/dotfiles
#
# check-shell-blocks.awk
#
# Enforces shell command formatting inside fenced shell code blocks (sh, bash,
# zsh, shell, console): put commands and subcommands first before flags and
# arguments, separate multiple parameters across two-space continuation lines,
# and keep one parameter on each line.
#
# Usage:
#   awk -v label=FILE -v quiet=0 -f check-shell-blocks.awk FILE

BEGIN {
  if (quiet == "") quiet = 0
  bad = 0

  split("if then elif else fi for while until do done case esac { } ;; " \
        "! [ [[", kw_arr, " ")
  for (k in kw_arr) {
    control_kw[kw_arr[k]] = 1
  }

  split("sudo env command builtin exec nohup time", pfx_arr, " ")
  for (k in pfx_arr) {
    prefix_kw[pfx_arr[k]] = 1
  }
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

function reset_cmd() {
  cmd_lines = 0
  cmd_last_ln = 0
}

function measure_indent(s,    i, n) {
  n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (c == "\t") return -1
    if (c != " ") return i - 1
  }
  return n
}

function is_op(t) {
  return (t == "|" || t == "||" || t == "&&" || t == ";" || t == ";;")
}

function is_redir_op(t) {
  return (t == "<" || t == ">" || t == ">>" || t == "2>" || t == "&>")
}

function is_self_redir(t) {
  if (t == "2>&1" || t == "1>&2") return 1
  if (t ~ /^<[^<>]+>$/) return 0
  return (t ~ /^(<|>|>>|2>|&>)[^<>]+$/)
}

function is_subcommand_word(t, q) {
  if (q) return 0
  return (t ~ /^[a-z][A-Za-z0-9_-]*$/)
}

function is_flag_tok(t, q) {
  if (q) return 0
  if (t == "-") return 0
  return (t ~ /^--?[A-Za-z0-9]/)
}

function is_value_flag(t, q) {
  if (q) return 0
  if (t == "-" || t == "--") return 0
  if (index(t, "=") > 0) return 0
  return (t ~ /^--?[A-Za-z0-9]/)
}

function is_flag_value(t, q) {
  if (q) return 1
  if (is_op(t) || is_redir_op(t) || is_self_redir(t)) return 0
  return (t !~ /^-/)
}

function tokenize(s, toks, quoted,    n, i, len, c, tok, q, ch) {
  n = 0
  i = 1
  len = length(s)
  while (i <= len) {
    c = substr(s, i, 1)
    if (c == " " || c == "\t") {
      i++
      continue
    }
    if (c == "#") break
    if (c == "|") {
      n++
      quoted[n] = 0
      if (substr(s, i + 1, 1) == "|") {
        toks[n] = "||"
        i += 2
      } else {
        toks[n] = "|"
        i++
      }
      continue
    }
    if (c == "&" && substr(s, i + 1, 1) == "&") {
      n++
      toks[n] = "&&"
      quoted[n] = 0
      i += 2
      continue
    }
    if (c == ";") {
      n++
      quoted[n] = 0
      if (substr(s, i + 1, 1) == ";") {
        toks[n] = ";;"
        i += 2
      } else {
        toks[n] = ";"
        i++
      }
      continue
    }
    tok = ""
    q = 0
    while (i <= len) {
      c = substr(s, i, 1)
      if (c == " " || c == "\t" || c == "|" || c == ";") break
      if (c == "&" && substr(s, i + 1, 1) == "&") break
      if (c == "'") {
        q = 1
        i++
        while (i <= len && substr(s, i, 1) != "'") {
          tok = tok substr(s, i, 1)
          i++
        }
        if (i <= len) i++
      } else if (c == "\"") {
        q = 1
        i++
        while (i <= len) {
          ch = substr(s, i, 1)
          if (ch == "\"") {
            i++
            break
          }
          if (ch == "\\" && i < len) {
            i++
            ch = substr(s, i, 1)
          }
          tok = tok ch
          i++
        }
      } else if (c == "\\" && i < len) {
        i++
        tok = tok substr(s, i, 1)
        i++
      } else {
        tok = tok c
        i++
      }
    }
    n++
    toks[n] = tok
    quoted[n] = q
  }
  return n
}

function find_exe_idx(toks, quoted, s_start, s_end,    idx) {
  idx = s_start
  while (idx <= s_end && !quoted[idx]) {
    if (toks[idx] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) {
      idx++
      continue
    }
    if ((toks[idx] in prefix_kw) && idx < s_end &&
        !is_flag_tok(toks[idx + 1], quoted[idx + 1])) {
      idx++
      continue
    }
    break
  }
  return idx
}

function find_head_end(toks, quoted, s_start, s_end,    idx) {
  idx = find_exe_idx(toks, quoted, s_start, s_end)
  if (idx > s_end) return s_end
  while (idx + 1 <= s_end &&
         is_subcommand_word(toks[idx + 1], quoted[idx + 1])) {
    idx++
  }
  return idx
}

function has_subcmd_after_flag(toks, quoted, exe_idx, head_end, s_end,
                               i, seen_flag, prev_val_flag) {
  seen_flag = 0
  prev_val_flag = 0
  for (i = head_end + 1; i <= s_end; i++) {
    if (!quoted[i] && toks[i] == "--") break
    if (is_flag_tok(toks[i], quoted[i])) {
      seen_flag = 1
      prev_val_flag = is_value_flag(toks[i], quoted[i])
    } else {
      if (seen_flag && is_subcommand_word(toks[i], quoted[i])) {
        if (head_end == exe_idx || !prev_val_flag || i < s_end) {
          return 1
        }
      }
      prev_val_flag = 0
    }
  }
  return 0
}

function check_single_segment(ln, toks, quoted, s_start, s_end,
                              exe_idx, head_end, rem_start, n_rem) {
  if (s_start > s_end) return
  if (!quoted[s_start] && (toks[s_start] in control_kw)) return
  if (!quoted[s_start] && (toks[s_start + 1] == "()" ||
      toks[s_start] ~ /^[A-Za-z_][A-Za-z0-9_]*\(\)$/)) {
    return
  }

  exe_idx = find_exe_idx(toks, quoted, s_start, s_end)
  head_end = find_head_end(toks, quoted, s_start, s_end)
  rem_start = head_end + 1
  n_rem = s_end - head_end
  if (n_rem <= 1) return
  if (n_rem == 2 && !quoted[rem_start] && is_redir_op(toks[rem_start]) &&
      !is_op(toks[rem_start + 1])) {
    return
  }
  if (has_subcmd_after_flag(toks, quoted, exe_idx, head_end, s_end)) {
    report(ln,
      "put subcommands before flags, and wrap parameters onto 2-space lines")
    return
  }
  report(ln,
    "separate parameters across 2-space continuation lines (one per line)")
}

function check_single_line(ln, body,    toks, quoted, nt, i, seg_start) {
  nt = tokenize(body, toks, quoted)
  if (nt == 0) return
  seg_start = 1
  for (i = 1; i <= nt; i++) {
    if (!quoted[i] && is_op(toks[i])) {
      check_single_segment(ln, toks, quoted, seg_start, i - 1)
      seg_start = i + 1
    }
  }
  check_single_segment(ln, toks, quoted, seg_start, nt)
}

function is_valid_cont_param(toks, quoted, nt) {
  if (nt == 1) {
    return (quoted[1] || !is_op(toks[1]))
  }
  if (nt == 2) {
    if (is_value_flag(toks[1], quoted[1]) &&
        is_flag_value(toks[2], quoted[2])) {
      return 1
    }
    if (!quoted[1] && is_redir_op(toks[1]) &&
        (quoted[2] || (!is_op(toks[2]) && !is_redir_op(toks[2])))) {
      return 1
    }
  }
  return 0
}

function check_multiline_cmd(    j, m, toks, quoted, nt, exe_idx,
                                 head_end, want_indent, cont_flag,
                                 cont_subcmd, has_later_flag, fmt) {
  if (cmd_indent[1] < 0) {
    report(cmd_ln[1], "use spaces instead of tabs for command indentation")
  }
  nt = tokenize(cmd_body[1], toks, quoted)
  if (nt > 0 && !(!quoted[1] && (toks[1] in control_kw))) {
    exe_idx = find_exe_idx(toks, quoted, 1, nt)
    head_end = find_head_end(toks, quoted, 1, nt)
    if (head_end < nt) {
      if (has_subcmd_after_flag(toks, quoted, exe_idx, head_end, nt)) {
        report(cmd_ln[1],
          "put command and subcommands first on line 1 before flags")
      } else {
        report(cmd_ln[1],
          "move all parameters onto 2-space continuation lines")
      }
    }
  }

  want_indent = (cmd_indent[1] >= 0 ? cmd_indent[1] + 2 : 2)
  for (j = 2; j <= cmd_lines; j++) {
    cont_flag[j] = 0
    cont_subcmd[j] = 0
    if (cmd_indent[j] < 0) {
      report(cmd_ln[j],
        "use spaces instead of tabs for 2-space continuation indent")
    } else if (cmd_indent[j] != want_indent) {
      fmt = "continuation line must use 2-space indent (expected %d, got %d)"
      report(cmd_ln[j], sprintf(fmt, want_indent, cmd_indent[j]))
    }
    nt = tokenize(cmd_body[j], toks, quoted)
    if (nt > 0) {
      if (!is_valid_cont_param(toks, quoted, nt)) {
        report(cmd_ln[j],
          "put only one parameter on each continuation line")
      }
      if (is_flag_tok(toks[1], quoted[1])) {
        cont_flag[j] = 1
      } else if (nt == 1 && is_subcommand_word(toks[1], quoted[1])) {
        cont_subcmd[j] = 1
      }
    }
  }

  for (j = 2; j <= cmd_lines; j++) {
    if (!cont_subcmd[j]) continue
    has_later_flag = 0
    for (m = j + 1; m <= cmd_lines; m++) {
      if (cont_flag[m]) {
        has_later_flag = 1
        break
      }
    }
    if (has_later_flag) {
      report(cmd_ln[j],
        "put command and subcommands first on line 1 before flags")
    }
  }
}

END {
  in_fence = 0
  fence_char = ""
  fence_len = 0
  fence_quoted = 0
  is_shell = 0
  is_console = 0
  reset_cmd()

  for (k = 1; k <= NR; k++) {
    line = lines[k]

    if (!in_fence) {
      trimmed = line
      fence_quoted = (trimmed ~ /^[ \t]*>/)
      sub(/^[ \t]*(>[ \t]*)*/, "", trimmed)
      if (match(trimmed, /^(```+|~~~+)/)) {
        f_len = RLENGTH
        f_char = substr(trimmed, 1, 1)
        if (f_char == "`" && index(substr(trimmed, f_len + 1), "`") > 0) {
          continue
        }
        in_fence = 1
        fence_char = f_char
        fence_len = f_len
        info = substr(trimmed, f_len + 1)
        sub(/^[ \t]+/, "", info)
        sub(/[ \t].*$/, "", info)
        info = tolower(info)
        is_shell = (info == "sh" || info == "bash" || info == "zsh" ||
                    info == "shell" || info == "console")
        is_console = (info == "console")
        reset_cmd()
      }
      continue
    }

    trimmed = line
    sub(/^[ \t]*(>[ \t]*)*/, "", trimmed)
    if ((fence_char == "`" && match(trimmed, /^`+[ \t]*$/)) ||
        (fence_char == "~" && match(trimmed, /^~+[ \t]*$/))) {
      match(trimmed, /^[`~]+/)
      if (RLENGTH >= fence_len) {
        if (is_shell && cmd_lines > 0) {
          report(cmd_last_ln,
            "trailing '\\' has no continuation line before fence end")
        }
        in_fence = 0
        is_shell = 0
        is_console = 0
        reset_cmd()
        continue
      }
    }

    if (!is_shell) continue

    raw = line
    if (fence_quoted) {
      sub(/^[ \t]*(>[ \t]?)+/, "", raw)
    }

    if (is_console && cmd_lines == 0) {
      if (raw !~ /^[ \t]*\$[ \t]+/) continue
      ind = measure_indent(raw)
      sub(/^[ \t]*\$[ \t]+/, "", raw)
      raw_indent = ind
    } else {
      raw_indent = measure_indent(raw)
    }

    if (raw ~ /^[ \t]*$/) {
      if (cmd_lines > 0) {
        report(cmd_last_ln, "trailing '\\' followed by blank line")
        reset_cmd()
      }
      continue
    }

    if (raw ~ /^[ \t]*#/) {
      if (cmd_lines > 0) {
        report(k, "comment line cannot appear inside '\\' continuation")
        reset_cmd()
      }
      continue
    }

    if (raw ~ /\\[ \t]+$/) {
      report(k, "trailing spaces after '\\' break line continuation")
      sub(/[ \t]+$/, "", raw)
    }

    has_cont = (raw ~ /\\$/ && raw !~ /\\\\$/)
    body = raw
    sub(/^[ \t]+/, "", body)
    if (has_cont) {
      if (raw !~ /(^|[ \t])\\$/) {
        report(k, "put one space before trailing '\\'")
      }
      sub(/[ \t]*\\$/, "", body)
    }

    cmd_lines++
    cmd_ln[cmd_lines] = k
    cmd_indent[cmd_lines] = raw_indent
    cmd_body[cmd_lines] = body
    cmd_last_ln = k

    if (!has_cont) {
      if (cmd_lines == 1) {
        check_single_line(k, body)
      } else {
        check_multiline_cmd()
      }
      reset_cmd()
    }
  }

  exit bad
}
