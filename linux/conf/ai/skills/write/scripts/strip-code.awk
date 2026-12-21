# https://github.com/half0wl/dotfiles
#
# strip-code.awk
#
# Strips non-prose blocks from a Markdown file before STE lexical checks run.
# Removes leading YAML frontmatter, line-anchored fenced code blocks, inline
# code spans, and HTML ste-lint ignore blocks in that order.
#
# Usage:
#   awk -f strip-code.awk FILE

{ buf = (NR == 1 ? $0 : buf "\n" $0) }

END {
  if (NR == 0) exit

  # 1. Strip leading YAML frontmatter (--- ... ---).
  if (substr(buf, 1, 4) == "---\n") {
    rest = substr(buf, 5)
    if (match(rest, /\n---(\n|$)/)) {
      buf = substr(rest, RSTART + RLENGTH)
    }
  }

  # 2. Strip line-anchored fenced code blocks (``` or ~~~).
  nlines = split(buf, lines, "\n")
  buf = ""
  in_fence = 0
  fence_char = ""
  fence_len = 0
  for (k = 1; k <= nlines; k++) {
    line = lines[k]
    if (!in_fence) {
      if (match(line, /^[ \t]*(>[ \t]*)*```+[^`]*$/)) {
        tmp = line
        sub(/^[ \t]*(>[ \t]*)*/, "", tmp)
        match(tmp, /^`+/)
        in_fence = 1
        fence_char = "`"
        fence_len = RLENGTH
        line = ""
      } else if (match(line, /^[ \t]*(>[ \t]*)*~~~+/)) {
        tmp = line
        sub(/^[ \t]*(>[ \t]*)*/, "", tmp)
        match(tmp, /^~+/)
        in_fence = 1
        fence_char = "~"
        fence_len = RLENGTH
        line = ""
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
      line = ""
    }
    buf = (k == 1 ? line : buf "\n" line)
  }

  # 3. Strip inline code spans without crossing blank lines.
  out = ""
  rem = buf
  while (match(rem, /``+/)) {
    out = out substr(rem, 1, RSTART - 1)
    ticks = substr(rem, RSTART, RLENGTH)
    after = substr(rem, RSTART + RLENGTH)
    close_pos = index(after, ticks)
    blank_pos = match(after, /\n[ \t]*\n/)
    if (close_pos > 0 && (blank_pos == 0 || close_pos < blank_pos)) {
      out = out " "
      rem = substr(after, close_pos + length(ticks))
    } else {
      out = out ticks
      rem = after
    }
  }
  buf = out rem
  gsub(/`[^`\n]*(\n[^`\n]+)*`/, " ", buf)

  # 4. Strip HTML ignore blocks (ste-lint:disable ... ste-lint:enable).
  disable_tag = "<!-- ste-lint:disable -->"
  enable_tag = "<!-- ste-lint:enable -->"
  while ((i = index(buf, disable_tag)) > 0) {
    rest = substr(buf, i + length(disable_tag))
    j = index(rest, enable_tag)
    if (j == 0) {
      buf = substr(buf, 1, i - 1)
      break
    }
    buf = substr(buf, 1, i - 1) "\n\n" substr(rest, j + length(enable_tag))
  }

  printf "%s", buf
}
