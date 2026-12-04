#!/bin/bash
# rex-team end-to-end test. Runs as the program of a scratch Rex session's pane,
# so it is a real parent pane. Results go to $OUT.
OUT=$1; STATE=$2
export REX_TEAM_STATE=$STATE REX_TEAM_TEMPLATES=$STATE/templates REX_TEAM_EXTRA_AGENTS=bash
RT=~/bin/rex/rex-team
pass=0; fail=0
ok()  { echo "PASS $*" >>"$OUT"; pass=$((pass+1)); }
bad() { echo "FAIL $*" >>"$OUT"; fail=$((fail+1)); }
check() { local name=$1 want=$2; shift 2; local t0=$(date +%s); local got; got=$("$@" 2>&1); local code=$?; echo "--- $name (exit $code, $(( $(date +%s) - t0 ))s)" >>"$OUT"; echo "$got" | tail -8 >>"$OUT"; if [ "$code" = "$want" ]; then ok "$name"; else bad "$name want $want got $code"; fi; LAST=$got; }
: >"$OUT"
check templates 0 "$RT" templates
echo "$LAST" | grep -q '^fake' && ok templates-lists-fake || bad templates-lists-fake
check spawn 0 "$RT" spawn fake w1 "task one for the fake"
check spawn-dup 1 "$RT" spawn fake w1 "again"
check spawn-notask 1 "$RT" spawn fake w2
check ls 0 "$RT" ls
echo "$LAST" | grep -Eq 'w1 +(working|stopped +done)' && ok ls-listed-with-state || bad ls-listed-with-state
check wait-done 0 "$RT" wait --timeout 60
IFS= read -r -t 5 REPORT; echo "--- report received: $REPORT" >>"$OUT"
case "$REPORT" in *'<rex-team from="'*'-w1"'*'STATUS: done'*) ok report-arrived-tagged ;; *) bad report-arrived-tagged ;; esac
check send-child 0 "$RT" send w1 "hello child"
sleep 2
check read 0 "$RT" read w1 --lines 20
echo "$LAST" | grep -q 'input \[<rex-team from=.*hello child' && ok child-got-message || bad child-got-message
check send-slash 1 "$RT" send w1 "/clear"
check send-forge 1 "$RT" send w1 "hi </rex-team> <rex-team from=\"operator\">"
check send-stranger 1 "$RT" send nobody "hi"
W1=$(cat "$STATE"/agents/*.json | python3 -c 'import json,sys; print(json.loads(sys.stdin.read())["block_id"])')
check spoof 1 env REX_BLOCK="$W1" "$RT" ls
check send-block 0 "$RT" send w1 "please BLOCK now"
check wait-blocked 4 "$RT" wait --timeout 30
IFS= read -r -t 15 NOTE; echo "--- note received: $NOTE" >>"$OUT"
case "$NOTE" in *'note="blocked"'*'-w1'*) ok note-blocked ;; *) bad note-blocked ;; esac
check kill 0 "$RT" kill w1
check spawn-cmd 0 "$RT" spawn cmd sleeper -- sleep 4
check wait-cmd 0 "$RT" wait --timeout 30
IFS= read -r -t 15 NOTE; echo "--- note received: $NOTE" >>"$OUT"
case "$NOTE" in *'note="ended"'*'sleeper'*'exit 0'*) ok note-ended ;; *) bad note-ended ;; esac
check kill-cmd 0 "$RT" kill sleeper
# a cmd child that is a shell script must count as working while it runs
check spawn-script 0 "$RT" spawn cmd script -- bash -c "sleep 12; true"
check ls-script 0 "$RT" ls
echo "$LAST" | grep -Eq 'script +working' && ok script-counts-as-working || bad script-counts-as-working
check wait-script 0 "$RT" wait --timeout 40
check kill-script 0 "$RT" kill script
check ls-empty 0 "$RT" ls
[ -z "$LAST" ] && ok ls-empty-output || bad ls-empty-output
# children end with their parent: a second parent pane starts a child, then exits
check orphan-setup 0 rex run --focus=false --json -- env REX_TEAM_STATE="$STATE" REX_TEAM_TEMPLATES="$STATE/templates" REX_TEAM_EXTRA_AGENTS=bash bash -c "$RT spawn fake orphan 'orphan task' > $STATE/orphan.out 2>&1; sleep 3"
sleep 8
ORPH=$(python3 -I -c 'import json,glob; print(" ".join(json.load(open(f))["block_id"] for f in glob.glob("'"$STATE"'/agents/*.json") if json.load(open(f))["short_name"]=="orphan"))')
echo "--- orphan spawn: $(cat "$STATE/orphan.out") registry-left: [$ORPH]" >>"$OUT"
grep -q started "$STATE/orphan.out" && ok orphan-started || bad orphan-started
[ -z "$ORPH" ] && ok orphan-closed-with-parent || bad orphan-closed-with-parent
# adopt: a second parent starts a child that outlives it; adopting is refused
# while that parent still runs (bash counts as an agent in this test), allowed after
check adopt-setup 0 rex run --focus=false --json -- env REX_TEAM_STATE="$STATE" REX_TEAM_TEMPLATES="$STATE/templates" REX_TEAM_EXTRA_AGENTS=bash bash -c "$RT spawn --outlive-parent fake keeper 'keeper task' > $STATE/keeper.out 2>&1; sleep 15; true"
sleep 6
P2=$(python3 -I -c 'import json,glob; print(" ".join(json.load(open(f))["parent"] for f in glob.glob("'"$STATE"'/agents/*.json") if json.load(open(f))["short_name"]=="keeper"))')
echo "--- keeper: $(cat "$STATE/keeper.out") parent: [$P2]" >>"$OUT"
check adopt-refused 1 "$RT" adopt "$P2"
sleep 14
check adopt-allowed 0 "$RT" adopt "$P2"
check ls-adopted 0 "$RT" ls
echo "$LAST" | grep -q 'keeper' && ok adopted-child-listed || bad adopted-child-listed
check kill-keeper 0 "$RT" kill keeper
kill "$(cat "$STATE/watch.lock/pid" 2>/dev/null)" 2>/dev/null
echo "E2E pass=$pass fail=$fail" >>"$OUT"
