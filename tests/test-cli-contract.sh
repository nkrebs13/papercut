#!/usr/bin/env bash
# Contract tests for the papercut CLI: flags, exit codes, the JSONL schema, agent
# detection, the triage ledger. Black-box only; runs in a temp HOME and never
# touches the real log.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PC="${PAPERCUT_BIN:-$HERE/bin/papercut}"
T="$(mktemp -d)"; trap 'command rm -rf "$T"' EXIT
export HOME="$T/home"
mkdir -p "$HOME"
LOG="$T/log.jsonl"; LEDGER="$T/triage.jsonl"
unset XDG_STATE_HOME
export PAPERCUT_LOG="$LOG" PAPERCUT_TRIAGE="$LEDGER"

pass=0; fail=0
check() { # name expected actual
  if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); echo "ok   $1"
  else fail=$((fail + 1)); printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"; fi
}
reset() { command rm -f "$LOG" "$LEDGER"; }
lines() { [[ -f "$1" ]] && grep -c . "$1" || echo 0; }
last() { tail -n 1 "$LOG" | jq -r "$1"; }

# Run papercut with every agent marker cleared; extra NAME=value pairs come first.
pc() {
  local vars=()
  while [[ $# -gt 0 && "$1" == *=* && "$1" != -* ]]; do vars+=("$1"); shift; done
  env -u CODEX_THREAD_ID -u CODEX_SESSION_ID -u CLAUDECODE -u CLAUDE_CODE_SESSION_ID \
      -u ANTIGRAVITY_AGENT -u ANTIGRAVITY_CONVERSATION_ID \
      -u PAPERCUT_AGENT ${vars[@]+"${vars[@]}"} "$PC" "$@"
}
e() { # ts tool text fixable [session_id]
  jq -nc --arg ts "$1" --arg tool "$2" --arg text "$3" --arg f "$4" --arg s "${5:-unknown}" \
    '{ts:$ts,session_id:$s,agent:"claude",project:"-p",cwd:"/p",git_branch:"",category:"tooling",tool:$tool,text:$text,fixable:$f}' >> "$LOG"
}
d() { # raw decision JSON
  echo "$1" >> "$LEDGER"
}

echo '# write mode'
reset
out=$(pc --tool rg --category shell 'what -> broke -> fix' 2>&1); rc=$?
check "write exits 0" 0 "$rc"
check "write is silent" "" "$out"
check "write appends one line" 1 "$(lines "$LOG")"
check "schema field order" '["ts","session_id","agent","project","cwd","git_branch","category","tool","text","fixable"]' \
  "$(last 'keys_unsorted | tojson')"
check "category stored" shell "$(last .category)"
check "tool stored" rg "$(last .tool)"
check "fixable default" no "$(last .fixable)"
check "ts is ISO-8601 with offset" 1 \
  "$(last .ts | grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([+-][0-9]{2}:[0-9]{2}|Z)$')"

reset; pc 'plain text'
check "category default" tooling "$(last .category)"
check "tool default empty" "" "$(last .tool)"

reset; pc --fixed 'x'
check "--fixed" fixed "$(last .fixable)"
reset; pc --fixable yes 'x'
check "--fixable yes" yes "$(last .fixable)"

reset; pc --tool t one two three
check "positional words join with spaces" "one two three" "$(last .text)"
reset; pc first --tool t second
check "text may surround flags" "first second" "$(last .text)"
reset; pc -- --looks-like-a-flag text
check "-- ends flag parsing" "--looks-like-a-flag text" "$(last .text)"
reset; pc "$(printf 'line one\nline two\r\nthree')"
check "newlines collapse to one space" "line one line two three" "$(last .text)"
check "still one JSONL line" 1 "$(lines "$LOG")"

reset
pc --tool t - <<'EOF'
it's `rg` and $HOME, verbatim
EOF
# shellcheck disable=SC2016 # the literal $HOME and backticks are the point
check "stdin text verbatim" 'it'"'"'s `rg` and $HOME, verbatim' "$(last .text)"
reset; printf 'tail' | pc --tool t head -
check "stdin joins positional text" "head tail" "$(last .text)"

for c in tooling env docs shell test codebase other; do
  reset; pc --category "$c" x
  check "category $c accepted" "$c" "$(last .category)"
done

echo '# write-mode errors (exit 2, log untouched)'
reset
err() { # name args...
  local name="$1"; shift
  pc "$@" >/dev/null 2>&1 </dev/null; local rc=$?
  check "$name exits 2" 2 "$rc"
  check "$name writes nothing" 0 "$(lines "$LOG")"
}
err "no text"           --tool rg
err "blank text"        '   '
err "bad category"      --category nope x
err "bad fixable"       --fixable maybe x
err "unknown flag"      --bogus x
err "--tool w/o value"  --tool
err "--category w/o value" --category
err "--agent w/o value" --agent
out=$(pc --tool rg 2>&1 </dev/null)
check "no-text error names the problem" 1 "$(echo "$out" | grep -ci 'no .*text')"

echo '# agent + session detection'
reset; pc CODEX_THREAD_ID=th1 CLAUDECODE=1 CLAUDE_CODE_SESSION_ID=cc1 x
check "codex wins over inherited claude" "codex th1" "$(last '"\(.agent) \(.session_id)"')"
reset; pc CODEX_SESSION_ID=cs1 x
check "codex via CODEX_SESSION_ID" "codex cs1" "$(last '"\(.agent) \(.session_id)"')"
reset; pc CODEX_THREAD_ID=th1 CODEX_SESSION_ID=cs1 x
check "CODEX_THREAD_ID preferred" "codex th1" "$(last '"\(.agent) \(.session_id)"')"
reset; pc CLAUDECODE=1 x
check "claude without session id" "claude unknown" "$(last '"\(.agent) \(.session_id)"')"
reset; pc CLAUDE_CODE_SESSION_ID=cc1 x
check "claude session id" "claude cc1" "$(last '"\(.agent) \(.session_id)"')"
reset; pc ANTIGRAVITY_AGENT=1 x
check "agy without conversation id" "agy unknown" "$(last '"\(.agent) \(.session_id)"')"
reset; pc ANTIGRAVITY_CONVERSATION_ID=ag1 x
check "agy via conversation id" "agy ag1" "$(last '"\(.agent) \(.session_id)"')"
reset; pc ANTIGRAVITY_AGENT=1 ANTIGRAVITY_CONVERSATION_ID=ag1 x
check "agy agent and conversation id" "agy ag1" "$(last '"\(.agent) \(.session_id)"')"
reset; pc CODEX_THREAD_ID=th1 ANTIGRAVITY_AGENT=1 ANTIGRAVITY_CONVERSATION_ID=ag1 x
check "codex wins over inherited agy" "codex th1" "$(last '"\(.agent) \(.session_id)"')"
reset; pc CLAUDECODE=1 CLAUDE_CODE_SESSION_ID=cc1 ANTIGRAVITY_AGENT=1 ANTIGRAVITY_CONVERSATION_ID=ag1 x
check "claude wins over inherited agy" "claude cc1" "$(last '"\(.agent) \(.session_id)"')"
reset; pc PAPERCUT_AGENT=bot ANTIGRAVITY_CONVERSATION_ID=ag1 x
check "PAPERCUT_AGENT overrides agy agent only" "bot ag1" "$(last '"\(.agent) \(.session_id)"')"
reset; pc x
check "no markers" "unknown unknown" "$(last '"\(.agent) \(.session_id)"')"
reset; pc PAPERCUT_AGENT=bot CLAUDE_CODE_SESSION_ID=cc1 x
check "PAPERCUT_AGENT overrides agent only" "bot cc1" "$(last '"\(.agent) \(.session_id)"')"
reset; pc PAPERCUT_AGENT=bot --agent grok x
check "--agent beats PAPERCUT_AGENT" grok "$(last .agent)"

echo '# context capture'
dir="$T/odd dir.v2"; mkdir -p "$dir"
reset; (cd "$dir" && pc x)
check "cwd is \$PWD" "$dir" "$(last .cwd)"
check "project slug: non-alnum -> -" "$(printf %s "$dir" | tr -c 'a-zA-Z0-9' '-')" "$(last .project)"
check "no git -> empty branch" "" "$(last .git_branch)"
repo="$T/repo"; git init -q "$repo"; git -C "$repo" checkout -q -b feat/x
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
reset; (cd "$repo" && pc x)
check "git branch captured" feat/x "$(last .git_branch)"

echo '# --count'
reset
out=$(pc --count)
check "--count with no log" $'total: 0\nthis session: 0' "$out"
e 2026-01-01T00:00:00-07:00 a x no s1
e 2026-01-01T00:00:01-07:00 a y no s1
e 2026-01-01T00:00:02-07:00 a z no s2
check "--count by session" $'total: 3\nthis session: 2' "$(pc CLAUDE_CODE_SESSION_ID=s1 --count)"
check "--count by agy session" $'total: 3\nthis session: 2' "$(pc ANTIGRAVITY_CONVERSATION_ID=s1 --count)"
check "--count unknown session" $'total: 3\nthis session: 0' "$(pc --count)"

echo '# --tail'
reset
check "--tail with no log" "no papercuts logged yet" "$(pc --tail)"
jq -nc '{ts:"2026-01-01T00:00:00-07:00",session_id:"s",agent:"codex",project:"p",cwd:"/",git_branch:"",category:"shell",tool:"rg",text:"one",fixable:"yes"}' >> "$LOG"
jq -nc '{ts:"2026-01-02T00:00:00-07:00",session_id:"s",agent:"claude",project:"p",cwd:"/",git_branch:"",category:"docs",tool:"",text:"two",fixable:"no"}' >> "$LOG"
check "--tail format" $'2026-01-01T00:00:00-07:00  codex  [shell/rg]  fixable=yes\n  one\n\n2026-01-02T00:00:00-07:00  claude  [docs]  fixable=no\n  two' "$(pc --tail)"
check "--tail N" $'2026-01-02T00:00:00-07:00  claude  [docs]  fixable=no\n  two' "$(pc --tail 1)"

# ESC and BEL are dropped, so the OSC sequence prints as inert text.
check "--tail strips control characters" '  ]0;title' \
  "$(jq -nc '{ts:"t",agent:"a",category:"c",tool:"",text:"\u001b]0;title\u0007",fixable:"no"}' > "$LOG"; pc --tail 1 | sed -n 2p)"
check "the log keeps the text verbatim" 1 "$(grep -c 'u001b' "$LOG")"

echo '# --help'
command rm -rf "$T/fresh"
pc HOME="$T/fresh" --help >/dev/null
check "--help creates no state dirs" no "$([[ -e "$T/fresh" ]] && echo yes || echo no)"
out=$(pc --help); rc=$?
check "--help exits 0" 0 "$rc"
check "--help documents --resolve" 1 "$([[ "$out" == *--resolve* ]] && echo 1 || echo 0)"
check "-h same as --help" "$out" "$(pc -h)"
check "--version" 'papercut 0.3.0' "$(pc --version)"

echo '# --resolve validation (exit 2, ledger untouched)'
reset
e 2026-01-01T00:00:00-07:00 rg 'Glob broke' no
e 2026-01-01T00:00:01-07:00 rgx 'other' no
rerr() { # name args...
  local name="$1"; shift
  pc --resolve "$@" >/dev/null 2>&1; local rc=$?
  check "$name exits 2" 2 "$rc"
  check "$name writes nothing" 0 "$(lines "$LEDGER")"
}
rerr "missing --status"   --tool rg --reason r
rerr "invalid --status"   --status 'done' --tool rg --reason r
rerr "no selector"        --status fixed --reason r
rerr "fixed w/o reason"   --status fixed --tool rg
rerr "wontfix w/o reason" --status wontfix --tool rg
rerr "blank reason"       --status fixed --tool rg --reason '  '
rerr "bad regex"          --status fixed --match '(' --reason r
rerr "unknown flag"       --status fixed --tool rg --reason r --nope
rerr "stray positional"   --status fixed --tool rg 'oops'
rerr "zero matches"       --status fixed --tool nope --reason r
rerr "--status w/o value" --status

echo '# --resolve matching + writing'
cnt() { pc --resolve --dry-run --status fixed --reason r "$@" 2>&1 | sed -n 's/.*matches \([0-9]*\) log entries.*/\1/p'; }
check "tool is exact, not substring" 1 "$(cnt --tool rg)"
check "match is case-insensitive regex" 1 "$(cnt --match 'glob b.oke')"
check "tool AND match" 0 "$(cnt --tool rgx --match glob)"
out=$(pc --resolve --dry-run --status fixed --tool rg --reason r 2>&1); rc=$?
check "dry-run exits 0" 0 "$rc"
check "dry-run writes nothing" 0 "$(lines "$LEDGER")"
pc --resolve --status ticketed --tool rg >/dev/null 2>&1
check "ticketed needs no reason" 1 "$(lines "$LEDGER")"
reset
e 2026-01-01T00:00:00-07:00 rg 'Glob broke' no
pc --resolve --status fixed --tool rg --reason "$(printf 'a\nb')" --ref PR#12 >/dev/null 2>&1
check "decision field order (no fixable)" '["ts","tool","match","status","reason","ref"]' \
  "$(jq -c 'keys_unsorted' "$LEDGER")"
check "decision values" '{"tool":"rg","match":null,"status":"fixed","reason":"a b","ref":"PR#12"}' \
  "$(jq -c 'del(.ts)' "$LEDGER")"
reset
e 2026-01-01T00:00:00-07:00 rg 'x' fixed
pc --resolve --status fixed --fixable fixed --reason r >/dev/null 2>&1
check "decision with fixable appends the field last" '["ts","tool","match","status","reason","ref","fixable"]' \
  "$(jq -c 'keys_unsorted' "$LEDGER")"

echo '# --resolve zero-match hint'
reset
jq -nc '{ts:"2026-01-01T00:00:00-07:00",tool:"evil\u001b]0;x\u0007tool",text:"t",fixable:"no"}' > "$LOG"
hint=$(pc --resolve --status fixed --tool evil --reason r 2>&1)
check "zero-match hint lists the similar tool" 1 "$(grep -cF '1 evil]0;xtool' <<<"$hint")"
check "zero-match hint has no ESC byte" 0 "$(grep -c $'\x1b' <<<"$hint")"

echo '# --triage'
reset
out=$(pc --triage); rc=$?
check "--triage with no ledger exits 0" 0 "$rc"
check "--triage with no ledger says so" 1 "$(echo "$out" | grep -c '^no triage decisions yet')"
e 2026-01-01T00:00:00-07:00 rg 'before' no
e 2026-03-01T00:00:00-07:00 rg 'after' no
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"rg","match":null,"status":"fixed","reason":"why","ref":"PR#1"}'
out=$(pc --triage)
check "--triage counts" 1 "$(echo "$out" | grep -c 'matches: 2  (after decision: 1)')"
check "--triage flags regressions" 1 "$(echo "$out" | grep -c 'FIXED BUT STILL BITING')"
check "--triage shows reason" 1 "$(echo "$out" | grep -c 'reason: why')"
check "--triage shows ref" 1 "$(echo "$out" | grep -c 'ref: PR#1')"
reset
for i in 1 2 3 4 5; do e "2026-03-0${i}T00:00:00-07:00" docker "hit $i" no; done
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"docker","match":null,"status":"wontfix","reason":"upstream","ref":null}'
check "--triage flags re-surfacing wontfix at 5" 1 "$(pc --triage | grep -c 'wontfix re-surfacing')"

echo '# --annotate'
reset
check "--annotate with no log is empty" "" "$(pc --annotate)"
st() { pc --annotate | jq -r --arg x "$1" 'select(.text == $x) | .triage.state // "untriaged"'; }
e 2026-01-01T00:00:00-07:00 rg 'old rg' no
e 2026-03-01T00:00:00-07:00 rg 'new rg' no
e 2026-03-01T00:00:00-07:00 gh 'new gh' no
e 2026-03-01T00:00:00-07:00 fd 'new fd' no
e 2026-03-01T00:00:00-07:00 zz 'untouched' no
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"rg","match":null,"status":"fixed","reason":"r","ref":null}'
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"gh","match":null,"status":"ticketed","reason":null,"ref":"T-1"}'
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"fd","match":null,"status":"wontfix","reason":"r","ref":null}'
check "annotate keeps every entry" 5 "$(pc --annotate | grep -c .)"
check "resolved" resolved "$(st 'old rg')"
check "regressed" regressed "$(st 'new rg')"
check "after_ticketed" after_ticketed "$(st 'new gh')"
check "after_wontfix" after_wontfix "$(st 'new fd')"
check "untriaged is null" untriaged "$(st 'untouched')"
check "triage object fields" '["state","status","decision_ts","tool","match","fixable","reason","ref"]' \
  "$(pc --annotate | jq -c 'select(.text == "new gh") | .triage | keys_unsorted')"
check "entry fields preserved, triage appended" \
  '["ts","session_id","agent","project","cwd","git_branch","category","tool","text","fixable","triage"]' \
  "$(pc --annotate | jq -c 'select(.text == "untouched") | keys_unsorted')"
d '{"ts":"2026-04-01T00:00:00-07:00","tool":"rg","match":null,"status":"wontfix","reason":"later","ref":null}'
check "a later covering decision beats regressed" resolved "$(st 'new rg')"
check "latest covering decision is reported" wontfix \
  "$(pc --annotate | jq -r 'select(.text == "new rg") | .triage.status')"
reset
# 17:30Z is BEFORE 10:00-08:00 (= 18:00Z); a plain string compare gets this wrong.
e 2026-03-01T17:30:00+00:00 rg 'offset entry' no
d '{"ts":"2026-03-01T10:00:00-08:00","tool":"rg","match":null,"status":"fixed","reason":"r","ref":null}'
check "timestamps compare by instant, not string" resolved "$(st 'offset entry')"
reset
e 2026-01-01T00:00:00-07:00 rg 'a sprint gap' no
e 2026-01-01T00:00:00-07:00 rg 'auth failure' no
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"rg","match":"SPRINT","status":"fixed","reason":"r","ref":null}'
check "match selector scopes the decision" "resolved untriaged" "$(st 'a sprint gap') $(st 'auth failure')"

echo '# --resolve --fixable'
reset
e 2026-01-01T00:00:00-07:00 rg 'glob broke' fixed
e 2026-01-01T00:00:01-07:00 rg 'glob again' no
e 2026-01-01T00:00:02-07:00 gh 'gh thing' fixed
e 2026-01-01T00:00:03-07:00 gh 'gh other' yes
check "--fixable alone selects" 2 "$(cnt --fixable fixed)"
check "--fixable AND --tool" 1 "$(cnt --fixable fixed --tool rg)"
check "--fixable AND --match" 1 "$(cnt --fixable fixed --match 'gh')"
rerr "invalid --fixable" --status fixed --reason r --fixable bogus
rerr "empty --fixable" --status fixed --reason r --tool rg --fixable ''
rerr "--fixable no + --tool gh matches none" --status fixed --reason r --fixable no --tool gh
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"rg","match":null,"status":"fixed","reason":"r","ref":null}'
check "a decision without a fixable field still covers by tool" "resolved resolved untriaged" \
  "$(st 'glob broke') $(st 'glob again') $(st 'gh thing')"
pc --resolve --status fixed --fixable fixed --reason 'self-reported' >/dev/null 2>&1
check "--fixable-only decision recorded" 1 "$(jq -c 'select(.fixable == "fixed")' "$LEDGER" | grep -c .)"
check "...covers the fixed entry" resolved "$(st 'gh thing')"
check "...not the yes entry" untriaged "$(st 'gh other')"
e 2099-01-01T00:00:00-07:00 gh 'later fixed' fixed
check "a fixed entry after a --fixable-only decision stays untriaged" untriaged "$(st 'later fixed')"
check "...and is not a regression in --triage" 0 "$(pc --triage | grep -c 'FIXED BUT STILL BITING')"
check "--triage shows fixable=" 1 "$(pc --triage | grep -c 'fixable=fixed')"
pc --resolve --status fixed --fixable fixed --tool gh --reason 'scoped' >/dev/null 2>&1
e 2099-02-01T00:00:00-07:00 gh 'later fixed again' fixed
check "a --fixable decision scoped by --tool still flags regressions" regressed "$(st 'later fixed again')"

echo '# latest decision wins'
reset
e 2026-03-01T00:00:00-07:00 rg 'came back' no
d '{"ts":"2026-01-01T00:00:00-07:00","tool":"rg","match":null,"status":"fixed","reason":"r","ref":null}'
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"rg","match":null,"status":"wontfix","reason":"later call","ref":null}'
check "a newer wontfix supersedes an older fixed" "after_wontfix later call" \
  "$(pc --annotate | jq -r '"\(.triage.state) \(.triage.reason)"')"

echo '# damaged lines'
reset
e 2026-01-01T00:00:00-07:00 rg 'first' no
printf '{"ts":"2026-01-01T00:00:01-07:00","tool":"rg","te\n' >> "$LOG"
printf '123\n["not","an","object"]\n"str"\n' >> "$LOG"
e 2026-01-01T00:00:02-07:00 rg 'after the damage' no
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"rg","match":null,"status":"fixed","reason":"r","ref":null}'
printf 'not json\n42\n' >> "$LEDGER"
check "--annotate skips bad and non-object lines, keeps the rest" 2 "$(pc --annotate | grep -c .)"
check "--tail skips them too" 1 "$(pc --tail | grep -c 'after the damage')"
check "--group skips them too" 2 "$(pc --group | jq .entries)"
check "--count reports them" "total: 2
this session: 0
skipped: 4 lines that aren't valid JSON" "$(pc --count)"
check "--resolve still counts the good entries" 2 "$(cnt --tool rg)"
check "--triage skips bad and non-object ledger lines" 1 "$(pc --triage 2>&1 | grep -c 'matches: 2')"

echo '# write failures'
reset
mkdir -p "$T/ro"; chmod 555 "$T/ro"
e 2026-01-01T00:00:00-07:00 rg 'x' no
PAPERCUT_TRIAGE="$T/ro/sub/triage.jsonl" pc --resolve --status ticketed --tool rg >/dev/null 2>&1
check "an unwritable ledger exits 1" 1 "$?"
PAPERCUT_LOG="$T/ro/sub/log.jsonl" pc x >/dev/null 2>&1
check "an unwritable log exits 1" 1 "$?"
chmod 755 "$T/ro"

echo '# arguments and paths'
for m in --count --triage --annotate --where --version; do
  pc "$m" extra >/dev/null 2>&1; check "$m rejects extra arguments" 2 "$?"
done
pc --tail 3 extra >/dev/null 2>&1; check "--tail rejects a second argument" 2 "$?"
check "--where shows both paths" "log: $LOG
ledger: $LEDGER" "$(pc --where)"
check "no text: a two-line error, no help dump" 2 "$(pc --tool x 2>&1 </dev/null | grep -c .)"
xh="$T/xdg"; mkdir -p "$xh"
where() { env -u PAPERCUT_LOG -u PAPERCUT_TRIAGE -u XDG_STATE_HOME HOME="$xh" "$@" "$PC" --where | head -1; }
check "default state dir: ~/.local/state/papercut" "log: $xh/.local/state/papercut/papercuts.jsonl" "$(where)"
check "...or XDG_STATE_HOME/papercut" "log: $xh/st/papercut/papercuts.jsonl" "$(where XDG_STATE_HOME="$xh/st")"
env -u PAPERCUT_LOG -u PAPERCUT_TRIAGE -u XDG_STATE_HOME HOME="$T/never" "$PC" --help >/dev/null
check "read modes create no directories" no "$([[ -e "$T/never" ]] && echo yes || echo no)"

echo '# read filters'
reset
nowts=$(date -Iseconds 2>/dev/null || date +%Y-%m-%dT%H:%M:%S%z | sed 's/\([0-9][0-9]\)$/:\1/')
r() { # ts agent category tool fixable project text
  jq -nc --arg ts "$1" --arg agent "$2" --arg c "$3" --arg tool "$4" --arg f "$5" --arg p "$6" --arg text "$7" \
    '{ts:$ts,session_id:"s",agent:$agent,project:$p,cwd:("/x/" + $p),git_branch:"",category:$c,tool:$tool,text:$text,fixable:$f}' >> "$LOG"
}
r 2000-01-01T00:00:00Z claude docs gh no -Users-a-web 'old gh'
r "$nowts" codex shell rg yes -Users-a-api 'new rg'
r "$nowts" claude shell rg fixed -Users-a-web 'new rg fixed'
ann() { pc --annotate "$@" | jq -r .text | sort | tr '\n' '|'; }
check "--since 7d" "new rg|new rg fixed|" "$(ann --since 7d)"
check "--since 12h" "new rg|new rg fixed|" "$(ann --since 12h)"
check "--since a date" "new rg|new rg fixed|" "$(ann --since 2001-01-01)"
check "--agent" "new rg|" "$(ann --agent codex)"
check "--category" "old gh|" "$(ann --category docs)"
check "--tool is exact" "new rg|new rg fixed|" "$(ann --tool rg)"
check "--fixable" "new rg fixed|" "$(ann --fixable fixed)"
check "--project matches project or cwd" "new rg|" "$(ann --project a-api)"
check "filters combine" "new rg fixed|" "$(ann --tool rg --agent claude)"
check "--tail with a filter" 1 "$(pc --tail 5 --agent codex | grep -c 'new rg')"
check "--tail N with a filter keeps the newest N" 1 "$(pc --tail 1 --tool rg | grep -c 'fixable=fixed')"
for bad in 'x' '7' '7w' '2026-13-45x' '2026-02-30'; do
  pc --annotate --since "$bad" >/dev/null 2>&1; check "--since '$bad' exits 2" 2 "$?"
done
pc --group --category nope >/dev/null 2>&1; check "bad --category in a read mode exits 2" 2 "$?"
pc --group --fixable maybe >/dev/null 2>&1; check "bad --fixable in a read mode exits 2" 2 "$?"
pc --group --bogus >/dev/null 2>&1; check "unknown flag in a read mode exits 2" 2 "$?"
pc --group --limit x >/dev/null 2>&1; check "--limit needs a number" 2 "$?"
pc --stats stray >/dev/null 2>&1; check "stray argument in a read mode exits 2" 2 "$?"

echo '# --group'
reset
for i in 1 2 3; do e "2026-01-0${i}T00:00:00-07:00" rg "rg open $i" no; done
e 2026-01-04T00:00:00-07:00 gh 'gh open' yes
e 2026-01-05T00:00:00-07:00 gh 'gh self-fixed' fixed
e 2026-01-01T00:00:00-07:00 fd 'fd before fix' no
e 2026-03-01T00:00:00-07:00 fd 'fd came back' no
for i in 1 2 3 4 5; do e "2026-03-0${i}T00:00:00-07:00" docker "docker again $i" no; done
e 2026-03-01T00:00:00-07:00 zz 'after ticket' no
printf 'not json\n' >> "$LOG"
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"fd","match":null,"status":"fixed","reason":"fd fix","ref":"PR#9"}'
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"docker","match":null,"status":"wontfix","reason":"upstream","ref":null}'
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"zz","match":null,"status":"ticketed","reason":null,"ref":"T-7"}'
g=$(pc --group)
check "--group is one line of JSON" 1 "$(printf '%s\n' "$g" | grep -c .)"
check "entries skip damaged lines" 13 "$(jq .entries <<<"$g")"
check "states" '{"after_ticketed":1,"after_wontfix":5,"regressed":1,"resolved":1,"untriaged":5}' "$(jq -c '.states' <<<"$g")"
check "groups hold open entries, biggest first" "rg:3 gh:2 zz:1" "$(jq -r '[.groups[] | "\(.tool):\(.count)"] | join(" ")' <<<"$g")"
check "group_count counts all groups" 3 "$(jq .group_count <<<"$g")"
check "a group's first and last" "2026-01-01T00:00:00-07:00 2026-01-03T00:00:00-07:00" \
  "$(jq -r '.groups[0] | "\(.first) \(.last)"' <<<"$g")"
check "a group's texts, newest first" "rg open 3|rg open 2|rg open 1" "$(jq -r '[.groups[0].entries[].text] | join("|")' <<<"$g")"
check "a group's fixable counts" '{"fixed":1,"yes":1}' "$(jq -c '.groups[] | select(.tool == "gh") | .fixable' <<<"$g")"
check "a ticketed group's entries carry the ref" 'T-7' "$(jq -r '.groups[] | select(.tool == "zz") | .entries[0].ticket' <<<"$g")"
check "regressions" "fd 1 fd fix PR#9 fd came back" \
  "$(jq -r '.regressions[0] | "\(.tool) \(.count) \(.reason) \(.ref) \(.entries[0].text)"' <<<"$g")"
check "wontfix resurfacing at 5" "docker 5 upstream" "$(jq -r '.wontfix_resurfacing[0] | "\(.tool) \(.count) \(.reason)"' <<<"$g")"
check "already fixed" '{"count":1,"tools":{"gh":1}}' "$(jq -c '.already_fixed' <<<"$g")"
check "resolved" '{"entries":1,"decisions":1}' "$(jq -c '.resolved' <<<"$g")"
check "--limit trims texts and counts the rest" "1 2" "$(pc --group --limit 1 | jq -r '.groups[0] | "\(.entries | length) \(.omitted)"')"
check "--top keeps the biggest groups" "rg" "$(pc --group --top 1 | jq -r '[.groups[].tool] | join(" ")')"
check "--group with a filter" "gh:2" "$(pc --group --tool gh | jq -r '[.groups[] | "\(.tool):\(.count)"] | join(" ")')"
e 2026-03-09T00:00:00-07:00 x "$(printf 'esc \033]0;t\007 here')" no
check "--group strips control characters" 0 "$(pc --group | grep -c $'\x1b')"
reset
check "--group with no log" '{"entries":0,"group_count":0}' "$(pc --group | jq -c '{entries, group_count}')"

echo '# read filter edge cases'
reset
r 2000-01-01T00:00:00Z claude docs '' no -Users-a-web 'no tool'
r "$nowts" claude docs gh no -Users-a-web 'gh tool'
check "--tool '' selects entries without a tool" "no tool|" "$(ann --tool '')"
pc --annotate --since 08d >/dev/null 2>&1; check "--since 08d is decimal, not octal" 0 "$?"
check "--since 010d is ten days" 1 "$(pc --stats --since 010d | grep -c 'last 10 days')"
pc --annotate --since 2099-01-01 >/dev/null 2>&1; check "a future --since exits 2" 2 "$?"
jq -nc '{ts:"2026-01-01T00:00:00Z",tool:5,text:"odd tool",fixable:"no"}' >> "$LOG"
d '{"ts":"2026-02-01T00:00:00Z","tool":"gh","match":null,"status":"fixed","reason":"r","ref":null}'
check "a non-string tool doesn't break --annotate" 1 "$(pc --annotate | grep -c 'odd tool')"
check "...or --triage" 1 "$(pc --triage | grep -c 'matches: 1')"

echo '# --group tickets'
reset
e 2026-01-01T00:00:00-07:00 gh 'gh auth failed' no
e 2026-03-01T00:00:00-07:00 gh 'gh auth failed again' no
e 2026-03-02T00:00:00-07:00 gh 'gh timed out' no
d '{"ts":"2026-02-01T00:00:00-07:00","tool":"gh","match":"auth","status":"ticketed","reason":null,"ref":"T-1"}'
g=$(pc --group)
check "only the covered entry carries the ticket" "gh timed out=-|gh auth failed again=T-1" \
  "$(jq -r '[.groups[0].entries[] | "\(.text)=\(.ticket // "-")"] | join("|")' <<<"$g")"
check "groups have no tool-wide tickets field" false "$(jq '.groups[0] | has("tickets")' <<<"$g")"

echo '# --stats edge cases'
reset
utcnow=$(date -u +%Y-%m-%dT%H:%M:%SZ)
r "$utcnow" claude docs gh no -Users-a-web 'utc stamped'
r "$nowts" codex docs gh no -Users-a-web 'codex one'
check "a UTC-stamped entry lands on its local day" 1 \
  "$(pc --stats | grep -cE "^  $(date +%Y-%m-%d)  2$")"
check "rates respect the filters" 1 "$(pc --stats --agent codex | grep -cE '^  claude +0 ')"
check "no session files: n/a, not a rate" 1 "$(pc --stats | grep -c 'claude   1 papercuts, n/a (no session files found)')"

echo '# --stats'
reset
mkdir -p "$T/real-claude-projects/p" "$HOME/.claude" "$HOME/.codex/sessions/2026/10" "$HOME/.grok/sessions/c/s1" \
         "$HOME/.gemini/antigravity-cli/conversations" "$HOME/.gemini/antigravity/conversations"
# Symlink ~/.claude/projects to verify find -H follows top-level symlinks.
ln -s "$T/real-claude-projects" "$HOME/.claude/projects"
: > "$T/real-claude-projects/p/a.jsonl"; : > "$T/real-claude-projects/p/b.jsonl"
: > "$HOME/.codex/sessions/2026/10/rollout-1.jsonl"
: > "$HOME/.gemini/antigravity-cli/conversations/s1.db"
: > "$HOME/.gemini/antigravity-cli/conversations/s1.db-wal"
: > "$HOME/.gemini/antigravity-cli/conversations/s1.db-shm"
: > "$HOME/.gemini/antigravity/conversations/s2.pb"
r "$nowts" claude shell rg no -Users-a-web 'c1'
r "$nowts" claude docs gh no -Users-a-web 'c2'
r "$nowts" claude docs gh no -Users-a-api 'c3'
r "$nowts" codex docs gh no -Users-a-api 'x1'
r "$nowts" agy docs gh no -Users-a-api 'a1'
r "$nowts" unknown docs gh no -Users-a-api 'u1'
r 2000-01-01T00:00:00Z claude docs gh no -Users-a-old 'too old for the rate'
st=$(pc --stats)
check "--stats total" 1 "$(grep -c '^entries: 7$' <<<"$st")"
check "--stats by category, biggest first" "docs 6|shell 1" "$(sed -n '/^by category:/,/^by agent:/p' <<<"$st" | sed -n 's/^  \([a-z]*\) *\([0-9]*\)$/\1 \2/p' | tr '\n' '|' | sed 's/|$//')"
check "--stats rate for claude (via symlinked projects): 3 / 2 sessions" 1 "$(grep -cE '^  claude +3 / 2 sessions = 1\.50$' <<<"$st")"
check "--stats rate for codex: 1 / 1" 1 "$(grep -cE '^  codex +1 / 1 sessions = 1\.00$' <<<"$st")"
check "--stats rate for grok: 0 / 1" 1 "$(grep -cE '^  grok +0 / 1 sessions = 0\.00$' <<<"$st")"
check "--stats rate for agy: 1 / 2" 1 "$(grep -cE '^  agy +1 / 2 sessions = 0\.50$' <<<"$st")"
check "--stats counts entries with no agent" 1 "$(grep -c '(1 more with no agent)' <<<"$st")"
check "--stats has 14 days of trend" 14 "$(sed -n '/^last 14 days:/,/^papercuts per session/p' <<<"$st" | grep -cE '^  [0-9]{4}-[0-9]{2}-[0-9]{2}  [0-9]+$')"
check "--stats --since sets the rate window" 1 "$(pc --stats --since 3d | grep -c 'last 3 days')"
check "--stats with a filter" 1 "$(pc --stats --agent codex | grep -c '^entries: 1$')"

echo '# concurrency'
reset
long=$(printf 'x%.0s' $(seq 1 1900))
for i in $(seq 1 60); do pc --tool c "parallel write $i $long" & done; wait
check "60 parallel ~2KB writes -> 60 lines" 60 "$(lines "$LOG")"
check "every line is valid JSON" 60 "$(jq -c -R 'fromjson? // empty' "$LOG" | grep -c .)"
reset; pc "$(printf 'y%.0s' $(seq 1 2500))"
check "text is capped at 2000 characters" 2000 "$(last '.text | length')"

echo '# tool normalization'
reset
e 2026-01-01T00:00:00-07:00 scripts/device-lease.py 'dl a' no
e 2026-01-02T00:00:00-07:00 scripts/device-lease.py 'dl b' no
e 2026-01-03T00:00:00-07:00 device-lease.py 'dl c' no
e 2026-01-04T00:00:00-07:00 '/h/.claude/scripts/Device-Lease.py' 'dl d' no
e 2026-01-05T00:00:00-07:00 '  device-lease.py ' 'dl e' no
e 2026-01-01T00:00:00-07:00 'pnpm test' 'p a' no
e 2026-01-02T00:00:00-07:00 'pnpm test:db' 'p b' no
e 2026-01-03T00:00:00-07:00 'make schema-snapshot' 's a' no
e 2026-01-03T00:00:00-07:00 'schema-snapshot' 's b' no
e 2026-01-04T00:00:00-07:00 'a b/c' 'sp a' no
e 2026-01-04T00:00:00-07:00 'c' 'sp b' no
e 2026-01-04T00:00:00-07:00 '' 'no tool' no
g=$(pc --group)
check "path variants group as one" "scripts/device-lease.py:5" \
  "$(jq -r '.groups[0] | "\(.tool):\(.count)"' <<<"$g")"
check "group shows the most common spelling" "scripts/device-lease.py" "$(jq -r '.groups[0].tool' <<<"$g")"
check "pnpm test and pnpm test:db stay apart; so do make/bare commands" 8 "$(jq .group_count <<<"$g")"
check "a spaced tool is not reduced to a basename" 1 "$(jq '[.groups[] | select(.tool == "a b/c")] | length' <<<"$g")"
check "a slash-only tool does not select untooled entries" 0 "$(pc --annotate --tool / | grep -c .)"
out=$(pc --resolve --dry-run --status fixed --reason r --tool PNPM\ test --match zzz 2>&1)
check "zero-match hint with an existing tool has no jq error" 0 "$(grep -c 'jq: error' <<<"$out")"
check "zero-match hint names the existing tool" 1 "$(grep -c "tool .PNPM test. has 1 entries" <<<"$out")"
check "--tool filter matches across variants" 5 "$(pc --annotate --tool scripts/device-lease.py | grep -c .)"
check "--tool filter is case/space/path-insensitive" 5 "$(pc --annotate --tool ' /x/DEVICE-lease.py' | grep -c .)"
check "--tool filter does not over-merge" 1 "$(pc --annotate --tool 'pnpm test' | grep -c .)"
check "the stored tool is untouched" "scripts/device-lease.py" "$(head -n 1 "$LOG" | jq -r .tool)"
pc --resolve --status fixed --tool scripts/device-lease.py --reason 'fixed' >/dev/null 2>&1
check "resolve by a variant covers every spelling" "5 0" \
  "$(pc --annotate | jq -sr '[map(select(.tool | test("(?i)device-lease")) | select(.triage.state == "resolved")) | length, (map(select(.tool | test("(?i)device-lease")) | select(.triage == null)) | length)] | map(tostring) | join(" ")')"
check "the ledger keeps the selector as typed" "scripts/device-lease.py" "$(tail -n 1 "$LEDGER" | jq -r .tool)"
e 2099-01-01T00:00:00-07:00 device-lease.py "dl regress" no
check "a later entry under another spelling is a regression" regressed \
  "$(pc --annotate | jq -r 'select(.text == "dl regress") | .triage.state')"
check "--triage counts all variants" "matches: 6  (after decision: 1)  <-- FIXED BUT STILL BITING" \
  "$(pc --triage | grep -m1 'matches:' | sed 's/^ *//')"

echo '# missing jq'
nojq="$T/nojq"; mkdir -p "$nojq"
for b in bash env mkdir dirname date sed git cat tr awk grep tail head; do
  p=$(command -v "$b") && ln -sf "$p" "$nojq/$b"
done
PATH="$nojq" "$nojq/bash" "$PC" x >/dev/null 2>&1
check "missing jq exits 3" 3 "$?"

echo
echo "$pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
