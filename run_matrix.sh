#!/usr/bin/env bash
# r-compat-matrix - honest per-cell CI verification harness for high-dependency R packages.
# R Consortium ISC cycle-2 prototype. Portable (bash 3.2+, macOS/Linux/Git-Bash-on-Windows).
#
# Status semantics (honest by design):
#   PASS         a real R check ran under the required R version and returned 0
#   FAIL         a real R check ran and failed
#   SKIP         cell is for a different OS than the host (local enumerate mode only)
#   UNAVAILABLE  the required R/OS is not present here, so NO success claim is made
# Invariant: the runner never prints PASS unless Rscript actually ran and returned 0.
# Set RCM_FORCE_NO_R=1 to pretend R is absent (dry-run enumerate locally; in CI
# single-cell mode it forces an honest FAIL, never a PASS).
set -uo pipefail

MANIFEST="${1:-compat-manifest.yaml}"
die() { echo "ERROR: $*" >&2; exit "${2:-2}"; }
[ -f "$MANIFEST" ] || die "manifest not found: $MANIFEST" 2

# ---- parse manifest (fixed, minimal YAML shape) ----
pkg=$(awk -F: '/^package:/{gsub(/[ "\r]/,"",$2); print $2; exit}' "$MANIFEST")
repo=$(awk '/^repo:/{sub(/^repo:[ ]*/,""); gsub(/[ "\r]/,""); print; exit}' "$MANIFEST")
rv=$(grep -oE 'r_versions:[[:space:]]*\[[^]]*\]' "$MANIFEST" | grep -oE '"[0-9]+(\.[0-9]+)*"' | tr -d '"')
osl=$(grep -oE '(^|[[:space:]])os:[[:space:]]*\[[^]]*\]' "$MANIFEST" | grep -oE '"[a-z0-9.-]+"' | tr -d '"')
optd=$(grep -oE 'optional_deps:[[:space:]]*\[[^]]*\]' "$MANIFEST" | grep -oE '"[a-z]+"' | tr -d '"')
[ -n "$optd" ] || optd="with"

# ---- manifest enforcement (deliverable #2: declared matrix cannot be malformed) ----
errs=0
[ -n "$rv" ]  || { echo "ERROR: manifest declares no r_versions" >&2; errs=$((errs+1)); }
[ -n "$osl" ] || { echo "ERROR: manifest declares no os" >&2; errs=$((errs+1)); }
for v in $rv; do
  echo "$v" | grep -qE '^[0-9]+\.[0-9]+$' || { echo "ERROR: bad r_version '$v' (want MAJOR.MINOR)" >&2; errs=$((errs+1)); }
done
for o in $osl; do
  case "$o" in ubuntu-latest|macos-latest|windows-latest) ;; *) echo "ERROR: unsupported os '$o'" >&2; errs=$((errs+1));; esac
done
for d in $optd; do
  case "$d" in with|without) ;; *) echo "ERROR: bad optional_deps '$d' (want with|without)" >&2; errs=$((errs+1));; esac
done
[ "$errs" -eq 0 ] || die "manifest invalid ($errs error(s))" 3

echo "manifest=$MANIFEST package=${pkg:-<none>} repo=${repo:-<none>}"
echo "declared r_versions=$(echo $rv | tr '\n' ' ')"
echo "declared os=$(echo $osl | tr '\n' ' ')"
echo "declared optional_deps=$(echo $optd | tr '\n' ' ')"

# ---- environment detection ----
norm_os() {
  case "$(uname -s)" in
    Linux) echo ubuntu-latest ;;
    Darwin) echo macos-latest ;;
    CYGWIN*|MINGW*|MSYS*) echo windows-latest ;;
    *) echo unknown ;;
  esac
}
if [ "${RCM_FORCE_NO_R:-0}" = 1 ]; then
  have_r=0; cur_r=""
elif command -v Rscript >/dev/null 2>&1; then
  have_r=1
  cur_r=$(Rscript --version 2>&1 | grep -oE '[0-9]+\.[0-9]+' | head -1)
else
  have_r=0; cur_r=""
fi
cur_os="$(norm_os)"
echo "local: os=$cur_os R=$([ "$have_r" = 1 ] && echo "$cur_r" || echo none)"

# A real check, run only when the required R is actually present.
# Worked example (prototype scale): besides the base-R sanity assertion, each cell
# runs a real package smoke test against `tools` (a base-priority package that
# ships with every R installation, so the matrix is not subject to CRAN install
# flakiness): load it with library(), call real functions, assert exact results.
real_check() {  # returns 0 pass / 1 fail; echoes an annotation naming what ran
  local ann
  Rscript -e 'stopifnot(identical(1L+1L, 2L)); invisible(sessionInfo())' >/dev/null 2>&1 || return 1
  if Rscript -e "library('tools'); stopifnot('tools' %in% loadedNamespaces()); stopifnot(identical(file_ext('pkg_1.0.tar.gz'), 'gz')); stopifnot(identical(file_path_sans_ext('pkg_1.0.tar.gz'), 'pkg_1.0.tar'))" >/dev/null 2>&1; then
    ann="smoke=tools"
  else
    echo "smoke=tools failed"
    return 1
  fi
  if [ -n "$pkg" ]; then
    # Informational only: this prototype does NOT install $pkg or its deps from
    # CRAN (that is the funded harness work); we only probe whether it happens
    # to be present. This probe never contributes to a PASS on its own.
    if Rscript -e "quit(status = if (requireNamespace('$pkg', quietly=TRUE)) 0L else 9L)" >/dev/null 2>&1; then
      ann="$ann; $pkg=loads"
    else
      ann="$ann; $pkg=not-installed"
    fi
  fi
  echo "$ann"
  return 0
}

status_cell() {  # $1 r  $2 os -> prints STATUS[ (annotation)]
  local r="$1" os="$2" ann rc
  if [ "$os" != "$cur_os" ]; then echo "SKIP(other-os)"; return; fi
  if [ "$have_r" != 1 ]; then echo "UNAVAILABLE(no-R-here)"; return; fi
  if [ "$r" != "$cur_r" ]; then echo "UNAVAILABLE(have-R=$cur_r)"; return; fi
  ann=$(real_check); rc=$?
  if [ "$rc" = 0 ]; then echo "PASS${ann:+ ($ann)}"; else echo "FAIL${ann:+ ($ann)}"; fi
}

pass=0; fail=0; skip=0; unav=0

if [ -n "${RCM_CELL_R:-}" ] && [ -n "${RCM_CELL_OS:-}" ]; then
  # ---- CI single-cell mode: the workflow (setup-r) installed RCM_CELL_R on RCM_CELL_OS ----
  # Trust setup-r for the version (it just installed RCM_CELL_R); gate only on the
  # host OS matching and R being runnable, then run the real check for this cell.
  echo "$rv"  | grep -qx "$RCM_CELL_R"  || die "CI cell R=$RCM_CELL_R not in declared matrix" 4
  echo "$osl" | grep -qx "$RCM_CELL_OS" || die "CI cell os=$RCM_CELL_OS not in declared matrix" 4
  if [ "$RCM_CELL_OS" != "$cur_os" ]; then
    st="FAIL(host-os=$cur_os != $RCM_CELL_OS)"
  elif [ "$have_r" != 1 ]; then
    st="FAIL(no-R: Rscript unavailable in this cell)"
  else
    ann=$(real_check); rc=$?
    if [ "$rc" = 0 ]; then st="PASS${ann:+ ($ann)}"; else st="FAIL(R-check${ann:+: $ann})"; fi
  fi
  printf 'cell R=%s os=%s (host R=%s) => %s\n' "$RCM_CELL_R" "$RCM_CELL_OS" "${cur_r:-unknown}" "$st"
  case "$st" in PASS*) pass=1;; *) fail=1;; esac
  echo "SUMMARY pass=$pass fail=$fail"
  [ "$fail" = 0 ]
else
  # ---- local enumerate mode: honest map of the full declared (R x OS) matrix ----
  for r in $rv; do for os in $osl; do
    st=$(status_cell "$r" "$os")
    printf 'cell R=%-4s os=%-14s => %s\n' "$r" "$os" "$st"
    case "$st" in PASS*) pass=$((pass+1));; FAIL*) fail=$((fail+1));; SKIP*) skip=$((skip+1));; UNAVAILABLE*) unav=$((unav+1));; esac
  done; done
  echo "SUMMARY pass=$pass fail=$fail skip=$skip unavailable=$unav"
  # Locally, a missing R is not a harness failure; only a real FAIL is.
  [ "$fail" = 0 ]
fi
