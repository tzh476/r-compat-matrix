#!/usr/bin/env bash
# Self-test for run_matrix.sh. Runs anywhere; does NOT require R.
# Proves (a) manifest enforcement and (b) the honesty invariant:
# no cell is ever reported PASS unless a real R check actually ran.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
run="$here/run_matrix.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fails=0
check() { if eval "$2"; then echo "ok   - $1"; else echo "FAIL - $1"; fails=$((fails+1)); fi; }

cat > "$tmp/ok.yaml" <<'Y'
package: dplyr
repo: tidyverse/dplyr
matrix:
  r_versions: ["4.2","4.5"]
  os: ["ubuntu-latest","macos-latest","windows-latest"]
  optional_deps: ["with","without"]
Y

out_ok="$(bash "$run" "$tmp/ok.yaml" 2>&1)"; rc_ok=$?
check "valid manifest exits 0"             '[ "$rc_ok" = 0 ]'
check "valid manifest prints SUMMARY"      'printf "%s" "$out_ok" | grep -q "^SUMMARY "'

# Honesty invariant: forced no-R must never print PASS, and must mark UNAVAILABLE.
noR="$(RCM_FORCE_NO_R=1 bash "$run" "$tmp/ok.yaml" 2>&1)"
check "no-R run reports zero PASS cells"   '! printf "%s" "$noR" | grep -qE "=> PASS"'
check "no-R run marks cells UNAVAILABLE"   'printf "%s" "$noR" | grep -q "UNAVAILABLE"'

# Enforcement counterexamples (the manifest cannot be silently malformed).
cat > "$tmp/no_rv.yaml" <<'Y'
package: x
repo: a/b
matrix:
  os: ["ubuntu-latest"]
Y
bash "$run" "$tmp/no_rv.yaml" >/dev/null 2>&1; rc1=$?
check "manifest w/o r_versions rejected(3)" '[ "$rc1" = 3 ]'

cat > "$tmp/bad_os.yaml" <<'Y'
package: x
repo: a/b
matrix:
  r_versions: ["4.2"]
  os: ["solaris-latest"]
Y
bash "$run" "$tmp/bad_os.yaml" >/dev/null 2>&1; rc2=$?
check "manifest w/ bad os rejected(3)"      '[ "$rc2" = 3 ]'

cat > "$tmp/bad_rv.yaml" <<'Y'
package: x
repo: a/b
matrix:
  r_versions: ["4"]
  os: ["ubuntu-latest"]
Y
bash "$run" "$tmp/bad_rv.yaml" >/dev/null 2>&1; rc3=$?
check "manifest w/ bad r_version rejected(3)" '[ "$rc3" = 3 ]'

echo "----"
if [ "$fails" = 0 ]; then echo "SELFTEST PASS"; else echo "SELFTEST FAIL ($fails)"; exit 1; fi
