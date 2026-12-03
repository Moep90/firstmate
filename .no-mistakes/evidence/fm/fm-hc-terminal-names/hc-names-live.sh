#!/usr/bin/env bash
# Live driver: real hc core in an fm-hclab-* lab session; drives fm_backend_hc_create_task
# through bin/fm-backend.sh and reads names back with real `hc ls --json`.
set -u
ROOT=${ROOT:?}
. "$ROOT/tests/lib.sh"
export FM_HC_BIN=$(command -v hc)
. "$ROOT/tests/hc-test-safety.sh"
TMP_ROOT=$(fm_test_tmproot fm-hc-names-live)
HC_TEST_SES=$("$ROOT/bin/fm-hc-lab.sh" name names)
cleanup_lab() { local rc=$?; trap - EXIT; hc_test_safe_teardown "$ROOT" "$HC_TEST_SES" || rc=1; fm_test_cleanup; echo "teardown rc=$rc"; exit "$rc"; }
trap cleanup_lab EXIT
"$ROOT/bin/fm-hc-lab.sh" provision "$HC_TEST_SES" || fail "provision"
HC_TEST_SOCK=$("$ROOT/bin/fm-hc-lab.sh" socket "$HC_TEST_SES")
hc_test_refuse_if_unsafe "$HC_TEST_SES" || fail "unsafe"
HC_LAB_DIR=$(hc_test_lab_dir)/$HC_TEST_SES
export HC_SESSION=$HC_TEST_SES FM_HC_SOCKET=$HC_TEST_SOCK
export XDG_STATE_HOME="$HC_LAB_DIR/env/xdg-state" XDG_CONFIG_HOME="$HC_LAB_DIR/env/xdg-config" XDG_DATA_HOME="$HC_LAB_DIR/env/xdg-data"
unset HC_TERMINAL_ID HC_TERMINAL_SOCKET HC_SCOPE HC_SOCKET
mkdir -p "$TMP_ROOT/home" "$TMP_ROOT/work"; WORK=$(cd "$TMP_ROOT/work" && pwd -P)
export FM_HOME=$TMP_ROOT/home FM_ROOT_OVERRIDE=$TMP_ROOT/home
. "$ROOT/bin/fm-backend.sh"; fm_backend_source hc || fail "source"
SES=$(fm_backend_hc_container_ensure) || fail "ensure"
echo "lab session: $SES  hc: $("$FM_HC_BIN" --version)"
ls_line() { local n t; n=$(fm_backend_hc_cli "$SES" ls --json | jq -r --arg a "$1" '.terminals[] | select(.address==$a) | .name // "<none>"'); t=$(fm_backend_hc_cli "$SES" get --json "$1" | jq -r '.labels["firstmate.task"] // "-"'); echo "address=$1 name=$n task=$t"; }
show_ls() { echo "--- hc ls (table) ---"; fm_backend_hc_cli "$SES" ls; echo "---"; }

echo "== S1 named spawn"
A1=$(fm_backend_hc_create_task "$SES" fm-alpha7 "$WORK") || fail "create fm-alpha7"
L=$(ls_line "$A1"); echo "$L"
case "$L" in *"name=fm-alpha7 task=fm-alpha7") pass "S1: terminal named fm-alpha7" ;; *) fail "S1 got: $L" ;; esac

echo "== S2 sanitized + truncated name"
LONG="fm-Feature.X_with spaces-and-a-very-long-id-123"
A2=$(fm_backend_hc_create_task "$SES" "$LONG" "$WORK") || fail "create long"
L=$(ls_line "$A2"); echo "$L"
N=$(fm_backend_hc_cli "$SES" ls --json | jq -r --arg a "$A2" '.terminals[]|select(.address==$a)|.name')
case "$N" in ''|null) fail "S2 no name" ;; esac
[ ${#N} -le 32 ] || fail "S2 name >32"
printf '%s' "$N" | grep -Eq '^[a-z0-9_-]+$' || fail "S2 bad chars: $N"
pass "S2: name '$N' (len ${#N}) obeys hc charset/length"

echo "== S3 name held by foreign terminal -> unnamed fallback"
fm_backend_hc_cli "$SES" run --bg --json --no-parent --outlive-parent --no-notify --cwd "$WORK" --name fm-beta3 --label firstmate.task=fm-beta3 --label firstmate.home=otherhome >/dev/null || fail "foreign"
A3=$(fm_backend_hc_create_task "$SES" fm-beta3 "$WORK"); rc=$?
[ $rc -eq 0 ] || fail "S3 create failed rc=$rc"
L=$(ls_line "$A3"); echo "$L"
CNT=$(fm_backend_hc_cli "$SES" ls --json --label firstmate.task=fm-beta3 | jq '.terminals|length')
[ "$CNT" = 2 ] || fail "S3 expected 2 fm-beta3 terminals (foreign+ours), got $CNT"
case "$L" in *"task=fm-beta3") pass "S3: spawn succeeded unnamed ($A3) while foreign home holds name" ;; *) fail "S3 $L" ;; esac

echo "== S4 duplicate task in same home still refused"
out=$(fm_backend_hc_create_task "$SES" fm-alpha7 "$WORK" 2>&1); rc=$?
echo "rc=$rc out=$out"
[ $rc -ne 0 ] && printf '%s' "$out" | grep -q "already exists" || fail "S4"
CNT=$(fm_backend_hc_cli "$SES" ls --json --label firstmate.task=fm-alpha7 | jq '.terminals|length')
[ "$CNT" = 1 ] || fail "S4 extra terminal created"
pass "S4: duplicate refused, no extra terminal"

show_ls
for a in $A1 $A2 $A3; do fm_backend_kill hc "$SES:$a" || fail "kill $a"; done
pass "cleanup kills ok"
echo FM_TEST_COMPLETE
