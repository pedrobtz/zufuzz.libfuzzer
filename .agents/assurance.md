# Assurance

How this package meets the shared `assurance.md` rules. CI checks this
file (r-actions `assurance.yml`), so keep the headings and table
columns as they are.

- **Statuses:** a cell is a fact, `gap #<issue>` or `n/a: <reason>`.
- **Kinds:** delete the ones that do not apply.
- **Tables:** delete a table only when no kind requires it. Delete the
  example rows.

Written at Stage E0 (2026-12-09), when the package is the vendored
libFuzzer and the bridge's probes. Later stages add kinds as they add what
earns them: `emits` with the crash artifacts and sidecars (E1, E2),
`lifecycle` with the registered counter region (E1); Stage E4 completes
the file.

## Kinds

`compiled`

## Required checks

`Where` names the workflow file under `.github/workflows/` that runs the
check. Add `(own)` when that workflow is the package's own rather than a
call to r-actions.

| Check         | Status  | Where             |
| ------------- | ------- | ----------------- |
| sanitizers    | done    | native-checks.yml |
| valgrind      | done    | native-checks.yml |
| rchk          | done    | native-checks.yml |
| gctorture     | done    | gctorture.yml     |
| analyzers     | gap #12 | native-checks.yml |
| alloc-failure | gap #13 |                   |
| mutation      | gap #14 |                   |
