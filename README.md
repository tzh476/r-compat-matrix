# r-compat-matrix (prototype)

A reusable, honest multi-R x multi-OS CI verification harness for high-dependency
R packages. Prototype for the R Consortium ISC cycle-2 proposal.

## Files
- `compat-manifest.yaml` - the declared support matrix (R versions x OS x optional deps).
- `run_matrix.sh` - reads + enforces the manifest and emits an honest per-cell trace.
- `.github/workflows/compat-matrix.yml` - PR + nightly matrix via r-lib/actions/setup-r.
- `selftest.sh` - proves manifest enforcement + the honesty invariant (no R => no PASS).

## Status semantics (honest by design)
- `PASS` - a real R check ran under the required R version and returned 0.
- `FAIL` - a real R check ran and failed.
- `SKIP` - cell is for a different OS than the host (local enumerate mode).
- `UNAVAILABLE` - the required R/OS is not present here, so no success is claimed.

The runner never prints `PASS` unless `Rscript` actually ran and returned 0. In CI each
matrix job installs its R version (setup-r) and runs the real check for its own cell;
locally the runner honestly reports `UNAVAILABLE` for cells it cannot run.

## Worked example: real package smoke test (prototype scale)
Every CI cell (R 4.2/4.5 x ubuntu/macos/windows) runs a real package smoke test
under that cell's installed R, against the `tools` package - a base-priority
package that ships with every R installation, chosen so the matrix is exercised
end to end without CRAN install flakiness. The check actually does work:

- `library(tools)` and assert `"tools" %in% loadedNamespaces()`
- assert `tools::file_ext("pkg_1.0.tar.gz")` is exactly `"gz"`
- assert `tools::file_path_sans_ext("pkg_1.0.tar.gz")` is exactly `"pkg_1.0.tar"`

A cell is `PASS` only if this ran under that cell's R and returned 0; the trace
names what ran, e.g. `PASS (smoke=tools; dplyr=not-installed)`.

Scope honesty: the prototype does **not** install or test the manifest's
high-dependency target (`dplyr`). Each cell only probes whether dplyr happens to
be present and reports it (`dplyr=not-installed` in CI). Installing the real
high-dependency package and running its checks across the matrix is the funded
ISC work, not something this prototype already claims.

## Add it to a repo (under an hour)
1. Copy `compat-manifest.yaml`, `run_matrix.sh`, `selftest.sh`, and the workflow.
2. Edit the manifest: set `package`, `repo`, and the `r_versions` / `os` / `optional_deps` you support.
3. Commit. The workflow runs the matrix on every PR and nightly; the self-test runs on Linux.

## Verify locally
- `./run_matrix.sh compat-manifest.yaml` - honest enumerate against the host.
- `./selftest.sh` - enforcement + honesty tests (no R required).
- `RCM_FORCE_NO_R=1 ./run_matrix.sh` - dry-run enumerate of the declared matrix.
