#!/bin/bash
# Stop hook — flags a reply that uses a reference id without saying what it
# is: an F-number from a held-back list (F6), an answer code (1b, 2a), a GSD
# decision id (D-18) or a requirement id (ASGN-06, CHAT-01), and wakes Claude to
# follow up saying what each one is.
#
# Registered with asyncRewake: it runs after the turn ends, and exit 2 wakes
# Claude with the guidance on stderr. The user sees only the entry's
# rewakeSummary line. A block reason or additionalContext would be printed to
# the user in full; Claude Code does that for every Stop hook.
#
# It also catches a project's own letter-number ids (C3.7, E3, D7, K9), section
# references (§8.2a), both ends of a range (D1–D9), and labels coined in the
# session — a label noun and a number, "item 12", "Stage 0". A label passes if
# it numbers a list in the same reply or the user typed it themselves.
#
# Background. Between 28 Sep and 26 Oct 2026 the user had to ask what a bare
# reference meant, or ask for a question "again, fully", in eight sessions
# across four projects. Three memories covered it — keep-the-question-short and
# decision-ids-are-not-explanations in hugoboss-runner-api, and
# full-context-before-decisions in maestro-remote-mac — and none reached the
# other projects. Whether an id is explained in the reply is a mechanical
# question, so a hook can answer it every time.
#
# What counts as explained. The id is followed by its description — "F17.",
# "F17:", "F17 —", "F17 (…", "D-18 is the …", or a list line that starts with it —
# or it sits in parentheses after one: "the generated-files hook (F17)", or it
# fills a table cell next to a cell of words: "| F17 | the hook |". Once
# explained anywhere in the reply, it may be used bare elsewhere in it. An id
# explained in the reply just before this one passes too, so the reply after a
# follow-up that explained it need not explain it again; one explained only in
# an earlier reply is still flagged. So is an id in quotes or named as an example
# ("an F-number or D-18"), every id in a group that one explanation follows
# ("B3, B7 (the boundary tests)", "B3 and B7 are the …"), and an id the user typed
# in the session. Code blocks and inline code are ignored.
#
# The follow-up is asked for as a single Bash call, so it shows as tool output
# the user can fold away, not as reply text. The reply after it reads that
# call's command as the previous reply.
#
# Jira keys (HBS-53, HBD20-1801) are not checked: the user works in them all
# day. Requirement ids are told apart by the leading zero GSD gives them.
#
# Honours stop_hook_active, so a false match costs one extra pass, not a loop.
# Needs perl; without it, or without jq, it lets the turn end.

JQ=$(command -v jq || echo /usr/bin/jq)
[ -x "$JQ" ] || exit 0
command -v perl >/dev/null 2>&1 || exit 0

input=$(cat)
[ "$(printf '%s' "$input" | "$JQ" -r '.stop_hook_active // false')" = true ] && exit 0

msg=$(printf '%s' "$input" | "$JQ" -r '.last_assistant_message // empty')
if [ -z "$msg" ]; then
  t=$(printf '%s' "$input" | "$JQ" -r '.transcript_path // empty')
  [ -f "$t" ] || exit 0
  msg=$(tail -n 400 "$t" | "$JQ" -rs '
    (map(.type == "user" and (.message.content | type) == "string") | rindex(true)) as $u
    | .[(($u // -1) + 1):]
    | map(select(.type == "assistant") | .message.content[]? | select(.type == "text") | .text)
    | join("\n")' 2>/dev/null)
fi
[ -n "$msg" ] || exit 0

# What the user typed in this session, so an id or label they used themselves
# ("F17", "item 12") is not sent back to be explained to them. This hook's own
# wake-up message is stored as a user message naming the ids; it is left out.
said=$(mktemp); trap 'rm -f "$said"' EXIT
t=$(printf '%s' "$input" | "$JQ" -r '.transcript_path // empty')
[ -f "$t" ] && "$JQ" -r 'select(.type == "user" and (.isMeta | not))
  | .message.content | if type == "string" then . else (map(select(.type? == "text") | .text) | join("\n")) end
  | select(startswith("<task-notification>") | not)' \
  "$t" >"$said" 2>/dev/null

# The reply before this one: the assistant text and Bash commands between the
# last two user messages. A Stop hook's follow-up is the reply before the user's
# next message, and it is a Bash call.
prev=$(mktemp); trap 'rm -f "$said" "$prev"' EXIT
[ -f "$t" ] && tail -n 2000 "$t" | "$JQ" -rs '
  [to_entries[] | select(.value.type == "user" and (.value.isMeta | not)
     and (.value.message.content | type) == "string") | .key] as $u
  | if ($u | length) < 2 then empty else
      .[($u[-2] + 1):$u[-1]]
      | map(select(.type == "assistant") | .message.content[]?
          | if .type == "text" then .text elif .type == "tool_use" and .name == "Bash" then .input.command // empty else empty end)
      | join("\n") end' >"$prev" 2>/dev/null

bare=$(printf '%s' "$msg" | SAID="$said" PREV="$prev" perl -0777 -ne '
  s/```.*?```//gs; s/`[^`\n]*`//g;
  my $said = do { local $/; open my $f, "<", $ENV{SAID} or ""; $f ? <$f> : "" } // "";
  my $prev = do { local $/; open my $f, "<", $ENV{PREV} or ""; $f ? <$f> : "" } // "";
  $prev =~ s/```.*?```//gs; $prev =~ s/`[^`\n]*`//g;
  # Ids: F-numbers, D-18, ASGN-06, a project`s own letter-number ids (C3.7, E3,
  # D7, K9) and section references (§8.2a).
  my $core = qr/(?:[A-Z]{2,8}-0\d|D-\d{1,3}|F\d{1,4}|[A-Z]\d{1,3}(?:\.\d+)*|\xc2\xa7\d+(?:\.\d+)*[a-z]?)/;
  my $id = qr/(?<![\w.\/-])$core(?![\w-]|\.\d)/;
  my $ans = qr/(?<![\w.\/-])[1-9][a-e](?![\w-])/;
  # Session labels: a label noun and a number ("item 12", "Stage 0").
  my $lab = qr/\b(item|stage|step|part|option|question|point|finding|check|task|round|wave|section|gap|decision)s?\s+(\d{1,3}(?:\.\d+)*[a-z]?)\b/i;
  # Letter-number words that are not ids: paper sizes, headings, chips, cloud
  # services, quarters, cache levels, priorities, language standards.
  my %common = map { $_ => 1 } qw(A0 A1 A2 A3 A4 A5 A6 B4 B5 H1 H2 H3 H4 H5 H6 S3 M1 M2 M3 M4 M5
    Q1 Q2 Q3 Q4 L1 L2 L3 P0 P1 P2 P3 C11 C17 C99 X11 V8);
  my (%seen, %ok, %pat, %range);
  while (/($id)/g) { next if $common{$1}; $seen{$1} = 1; $pat{$1} = quotemeta $1 }
  # A range ("D1–D9", "F25-F28"): both ends are ids, and explaining it once
  # explains both.
  while (/(?<![\w.\/-])($core)\s*(?:\xe2\x80\x93|-|\s+to\s+)\s*($core)(?![\w-]|\.\d)/g) {
    next if $common{$1} || $common{$2};
    $seen{$_} = 1, $pat{$_} = quotemeta $_ for $1, $2;
    $range{$1} = $2; $range{$2} = $1;
  }
  while (/$lab/g) {
    my ($w, $n) = (lc $1, $2);
    my $k = "$w $n";
    $seen{$k} = 1;
    $pat{$k} = "(?i:\Q$w\E)s?\\s+\Q$n\E(?![\\w.])";
    # Numbering a list in this reply ("1. Add the skip") explains it.
    $ok{$k} = 1 if /^[^\w\n]*(?:\*\*)?(?i:\Q$w\E\s+)?\Q$n\E(?:\*\*)?[.):]/m;
    # The user typed it, so it is theirs.
    $ok{$k} = 1 if $said =~ /\b(?i:\Q$w\E)s?\s+\Q$n\E\b/;
  }
  # An answer code ("1b") only counts as one when the sentence is about answers
  # or holds two of them; otherwise "3d" or "4b" is just a word.
  for my $s (split /(?<=[.!?])\s+|\n/) {
    my @a = $s =~ /($ans)/g;
    next unless @a;
    next unless @a > 1 || $s =~ /\b(?:option|answer|answers|choice|chose|chosen|picked|pick|recorded|noted|go with|went with|question)\b/i;
    $seen{$_} = 1, $pat{$_} = quotemeta $_ for @a;
  }
  sub explained { my ($q) = @_; return
         /^[^\w\n]*(?:\*\*)?$q(?:\*\*)?[.:)]/m                    # list line: "F17." "**1b.**" "⎸ F17."
      || /$q(?:\*\*)?\s*(?:[:(]|(?:\xe2\x80\x94|\xe2\x80\x93)\s|\s-\s|\s(?:is|was) (?:the|a|an)\s|\smeans\s)/  # "F17: …" "F17 — …" "D-18 is the …"
      || /$q(?:\*\*)?,\s+(?:the|a|an)\s/                          # "D-18, the rule that …"
      || /\w+\W+\w+\W+\w+[^.\n]*\($q\)/                           # "the generated-files hook (F17)"
      || /\b(?:like|such as|e\.g\.,?|for example)\s+$q/i          # an example of a shape: "ids like ASGN-06"
      || /\b(?:an?|any)\s+\S+\s+or\s+$q/i                         # "an F-number or D-18"
      || /(?:"|\xe2\x80\x9c)(?:\*\*)?$q(?:\*\*)?(?:"|\xe2\x80\x9d)/   # quoted: "D-18"
      || /^[ \t]*\|(?:[^|\n]*\|)*?[ \t]*(?:\*\*)?$q(?:\*\*)?[ \t]*\|[^|\n]*[a-z]{3}/m   # table: "| F17 | the hook |"
      || /^[ \t]*\|(?:[^|\n]*\|)*?[^|\n]*[a-z]{3}[^|\n]*\|[ \t]*(?:\*\*)?$q(?:\*\*)?[ \t]*\|/m; # table: "| the hook | F17 |"
  }
  # A group of ids with one explanation after it: "B3, B7 (the boundary
  # tests)", "B3 and B7: …", "B3 and B7 are the …". Every id in it is explained.
  my $grp = qr/(?<![\w.\/-])$core(?:(?:\s*,\s*(?:and\s+|or\s+)?|\s+(?:and|or)\s+)$core)+(?![\w-]|\.\d)/;
  my $after = qr/^(?:\*\*)?(?:\s*[:(]|\s*(?:\xe2\x80\x94|\xe2\x80\x93)\s|\s-\s|\s(?:are|were) (?:the|a|an|both|two|three)\s)/;
  sub grouped { my %g; while (/($grp)/g) { my $m = $1;
      if (substr($_, pos($_)) =~ $after) { $g{$_} = 1 for $m =~ /($core)/g } } return %g }
  my %grouped = (grouped(), do { local $_ = $prev; grouped() });
  for my $r (keys %seen) {
    $ok{$r} = 1 if explained($pat{$r}) || $grouped{$r};
    # Explained in the reply before this one.
    $ok{$r} = 1 if do { local $_ = $prev; explained($pat{$r}) };
    # The user typed it.
    $ok{$r} = 1 if $said =~ /(?<![\w.\/-])$pat{$r}(?![\w-]|\.\d)/;
  }
  for my $r (keys %range) { $ok{$r} = 1 if $ok{$range{$r}} }
  print join(" ", sort grep { !$ok{$_} } keys %seen);
')
[ -n "$bare" ] || exit 0

cat >&2 <<GUIDANCE
Your reply used references without saying what they are: $bare

The user cannot hold every id from earlier in the session in their head, and
an answer like "1b" or "F6 is done" makes them scroll back or ask. Follow up
now with one Bash call and no reply text, so the user sees it as tool output
they can fold away. Its description is "Say what the ids in the last reply
are", and it prints one line per id saying what it is in plain words:

cat <<'EOF'
F12: adding the nine memory files to their indexes.
D-18: the rule that a deleted location sends the user back to user select.
EOF
GUIDANCE
exit 2
