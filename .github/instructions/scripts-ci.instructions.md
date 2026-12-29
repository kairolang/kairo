---
applyTo: "Scripts/**,build.py,.github/**,**/*.py"
---

# Build, packaging and CI tooling

## Python

- Tooling is Python 3, run as `python3 <script>`, on Linux, macOS and Windows hosts. A new shell script for something a Python script can do is a finding.
- Standard library first. A new third-party dependency needs a reason in the pull request.
- Paths go through `pathlib` or `os.path`. Text that is compared or written to a log uses `/` (`Path.as_posix()`), since Windows prints `\`. An executable name carries the host suffix (`build.py`'s `EXE`).
- `subprocess` gets an argument list. `shell=True` with interpolated text is a finding.
- A script that reads a file it did not write treats it as untrusted: archives are unpacked into an empty directory and their member paths are checked against traversal.
- A command-line flag added to `build.py` or a script has `--help` text and a default that keeps existing invocations working.
- Scripts that CI, the pre-commit hook and developers all run (`Scripts/check.py test-areas`, `Scripts/ci.py test-scope`) keep one behaviour for all of them; a CI-only branch inside them needs a reason.

## build.py

`build.py` is the build. A change keeps these true:

- an out-of-place build (`--out`) writes nothing outside its output directory;
- `--single` builds with the given seed compiler only;
- a build never replaces a compiler binary that is running;
- the staged tree is relocatable: no absolute path of the build machine ends up in a binary or a config file.

## Workflows

- Each workflow and job declares the least `permissions:` it needs; `contents: write` or `pull-requests: write` needs a reason.
- `pull_request_target` runs with the base repository's secrets: such a workflow never checks out or runs code from the pull request. A job that does both is a finding.
- Text from an event (a title, a branch name, a comment body, a file name) reaches a `run:` script through `env:`, never through `${{ ... }}` inside the script, where it is shell injection.
- Third-party actions are pinned to a version; a new action from an unknown publisher needs a reason.
- Secrets are never echoed, written to a file that is uploaded, or passed on a command line that is logged.
- `main` is moved only by the fast-forward job, with its deploy key. A workflow that pushes anywhere else needs a reason.
- A job a pull request depends on fails loudly: a missing result, a skipped shard or an empty test list is a failure, not a pass.
- Paths in `on: paths:` filters and in sparse checkouts list every file the job reads; a script that imports another script needs both in the checkout.

## Test areas and labels

`Tests/areas.toml` names the test areas, `Tests/areas.tsv` maps every test to them, and `.github/labels.toml` with `Scripts/ci.py sync-labels` turns areas into labels. A change to one keeps the others consistent; `Scripts/check.py test-areas` checks the tables and sorts `areas.tsv`.
