# https://github.com/half0wl/dotfiles
#
# analyze-structure.awk
#
# Measures word count, sentence count, sentences over 20 words, maximum
# sentence length, and prose paragraphs over six sentences. Prints summary
# counts on line 1, followed by up to six unique sample long sentences.
#
# Usage:
#   awk -f analyze-structure.awk FILE

function count_words(s,    n, tmp) {
  tmp = s
  n = 0
  while (match(tmp, /[A-Za-z0-9][A-Za-z0-9'\/-]*/)) {
    n++
    tmp = substr(tmp, RSTART + RLENGTH)
  }
  return n
}

function split_sentences(text, out,    count, rem, part) {
  count = 0
  gsub(/^[ \t\r]+|[ \t\r]+$/, "", text)
  if (text == "") return 0
  rem = text
  while (match(rem, /[.!?][ \t]+[A-Z0-9"'(\[-]/)) {
    part = substr(rem, 1, RSTART)
    gsub(/^[ \t\r]+|[ \t\r]+$/, "", part)
    if (part != "") {
      count++
      out[count] = part
    }
    rem = substr(rem, RSTART + RLENGTH - 1)
  }
  gsub(/^[ \t\r]+|[ \t\r]+$/, "", rem)
  if (rem != "") {
    count++
    out[count] = rem
  }
  return count
}

function record_long_sample(w, s,    clean) {
  if (sample_count >= 6) return
  clean = s
  gsub(/[ \t\r\n]+/, " ", clean)
  gsub(/^ | $/, "", clean)
  if (clean == "" || seen_long[clean]++) return
  sample_count++
  long_samples[sample_count] = "(" w "w) " clean
}

function process_unit(text, is_prose_para,    ns, sents, i, w) {
  ns = split_sentences(text, sents)
  total_sents += ns
  if (is_prose_para && ns > 6) {
    long_paras++
  }
  for (i = 1; i <= ns; i++) {
    w = count_words(sents[i])
    total_words += w
    if (w > 20) {
      long_sents++
      record_long_sample(w, sents[i])
    }
    if (w > max_words) max_words = w
  }
}

function flush_block(    nlines, lines, i, s, cur, cur_is_prose) {
  if (block == "") return
  nlines = split(block, lines, "\n")
  cur = ""
  cur_is_prose = 0
  for (i = 1; i <= nlines; i++) {
    s = lines[i]
    gsub(/^[ \t]*>[ \t]?/, "", s)
    gsub(/^[ \t\r]+|[ \t\r]+$/, "", s)
    if (s == "") {
      if (cur != "") {
        process_unit(cur, cur_is_prose)
        cur = ""
        cur_is_prose = 0
      }
      continue
    }
    # Skip horizontal rules and Markdown table rows.
    if (s ~ /^[-*_][ \t]*[-*_][ \t]*[-*_][-*_ \t]*$/ || s ~ /^\|/) {
      if (cur != "") {
        process_unit(cur, cur_is_prose)
        cur = ""
        cur_is_prose = 0
      }
      continue
    }
    # Headings are standalone units, not prose paragraphs.
    if (s ~ /^#+[ \t]+/) {
      if (cur != "") {
        process_unit(cur, cur_is_prose)
        cur = ""
        cur_is_prose = 0
      }
      sub(/^#+[ \t]+/, "", s)
      process_unit(s, 0)
      continue
    }
    # List items start a new non-paragraph unit; wrapped lines join it.
    if (s ~ /^([-*+]|[0-9]+[.)])[ \t]+/) {
      if (cur != "") {
        process_unit(cur, cur_is_prose)
      }
      sub(/^([-*+]|[0-9]+[.)])[ \t]+/, "", s)
      cur = s
      cur_is_prose = 0
      continue
    }
    # Continuation line: join with a space to unwrap 79-column prose.
    if (cur == "") {
      cur = s
      cur_is_prose = 1
    } else {
      cur = cur " " s
    }
  }
  if (cur != "") {
    process_unit(cur, cur_is_prose)
  }
  block = ""
}

BEGIN {
  total_words = 0
  total_sents = 0
  long_sents = 0
  max_words = 0
  long_paras = 0
  sample_count = 0
  block = ""
}

{
  if ($0 ~ /^[ \t\r]*$/) {
    flush_block()
  } else {
    block = (block == "" ? $0 : block "\n" $0)
  }
}

END {
  flush_block()
  if (total_words == 0) total_words = 1
  printf "%d %d %d %d %d\n", \
    total_words, total_sents, long_sents, max_words, long_paras
  for (i = 1; i <= sample_count; i++) {
    printf "%s\n", long_samples[i]
  }
}
