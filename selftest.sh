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

# Same invariant in CI single-cell mode: even when the cell matches the host OS,
# no R means an honest FAIL (never PASS) and a nonzero exit.
case "$(uname -s)" in
  Linux) host_os=ubuntu-latest ;;
  Darwin) host_os=macos-latest ;;
  CYGWIN*|MINGW*|MSYS*) host_os=windows-latest ;;
  *) host_os=ubuntu-latest ;;
esac
scNoR="$(RCM_FORCE_NO_R=1 RCM_CELL_R=4.2 RCM_CELL_OS=$host_os bash "$run" "$tmp/ok.yaml" 2>&1)"; rc_sc=$?
check "single-cell no-R never PASS"        '! printf "%s" "$scNoR" | grep -qE "=> PASS"'
check "single-cell no-R exits nonzero"     '[ "$rc_sc" != 0 ]'
# The smoke test (tools) is only ever claimed when R actually ran it.
check "no-R output never claims smoke ran" '! printf "%s" "$noR$scNoR" | grep -q "smoke="'

# ---- POSITIVE CONTROLS ----------------------------------------------------
# The checks above are all negative (no R => never PASS). On a host without R
# they still pass if real_check were gutted to return 0 without ever invoking
# Rscript -- i.e. they cannot distinguish "honest" from "claims nothing". These
# two controls close that gap by putting a fake Rscript on PATH: the PASS branch
# must actually be reachable, and it must be driven by the R probe's exit status.
mkdir -p "$tmp/binpass" "$tmp/binfail"
cat > "$tmp/binpass/Rscript" <<'EOF'
#!/usr/bin/env bash
case "${*}" in
  *--version*) echo "R scripting front-end version 4.2.0 (2022-04-22)"; exit 0 ;;
  *requireNamespace*) exit 9 ;;
  *) exit 0 ;;
esac
EOF
cat > "$tmp/binfail/Rscript" <<'EOF'
#!/usr/bin/env bash
case "${*}" in
  *--version*) echo "R scripting front-end version 4.2.0 (2022-04-22)"; exit 0 ;;
  *requireNamespace*) exit 9 ;;
  *loadedNamespaces*) exit 1 ;;
  *) exit 0 ;;
esac
EOF
chmod +x "$tmp/binpass/Rscript" "$tmp/binfail/Rscript"

okR="$(PATH="$tmp/binpass:$PATH" RCM_CELL_R=4.2 RCM_CELL_OS=$host_os bash "$run" "$tmp/ok.yaml" 2>&1)"; rc_okR=$?
check "healthy R reaches PASS (control)"   'printf "%s" "$okR" | grep -qE "=> PASS"'
check "healthy R exits zero (control)"     '[ "$rc_okR" = 0 ]'
check "PASS is annotated smoke=tools"      'printf "%s" "$okR" | grep -q "smoke=tools"'

badR="$(PATH="$tmp/binfail:$PATH" RCM_CELL_R=4.2 RCM_CELL_OS=$host_os bash "$run" "$tmp/ok.yaml" 2>&1)"; rc_badR=$?
check "failing R check yields FAIL"        'printf "%s" "$badR" | grep -qE "=> FAIL"'
check "failing R check exits nonzero"      '[ "$rc_badR" != 0 ]'
check "failing R check never says PASS"    '! printf "%s" "$badR" | grep -qE "=> PASS"'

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
