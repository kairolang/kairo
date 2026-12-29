#!/usr/bin/env python3
"""What the GitHub workflows run, and the archives they download."""
from common import run_command

COMMANDS = {
    "test-scope": ("ci.test_scope", "the lit tests a change needs", "--base HEAD~1 --list"),
    "scope": ("ci.scope", "the tests a push or a pull request runs", "push --sha HEAD"),
    "gate": ("ci.gate", "judge a run from the lit results of every target", "results/"),
    "known-failures": ("ci.known_failures", "the tests a target is known to fail, for lit",
                       ".github/ci/known-failures.txt x86_64-linux-gnu"),
    "submodules": ("ci.submodules", "check out submodules, and retry when GitHub refuses", "Lib/llvm-runtimes"),
    "fetch-seed": ("ci.fetch_seed", "download the seed compiler", "--tag v0.3.0 --archive NAME --sums FILE --out DIR"),
    "llvm": ("ci.llvm", "pack, unpack or list the prebuilt LLVM archives", "unpack <archive>"),
    "pack-sysroots": ("ci.pack_sysroots", "archive the sysroots the jobs download", "--from DIR --out DIR"),
    "lit-sysroots": ("ci.lit_sysroots", "download the sysroots lit needs", "--repo OWNER/REPO --tag TAG --out DIR"),
    "pr-checks": ("ci.pr_checks", "the checks a pull request shows", "start --help"),
    "pr-comment": ("ci.pr_comment", "the comment with a pull request's result", "--body FILE --failed false"),
    "label-pr": ("ci.label_pr", "a pull request's area labels", "--pr 1 --dry-run"),
    "label-issue": ("ci.label_issue", "an issue's labels", "--event FILE --dry-run"),
    "sync-labels": ("ci.sync_labels", "make the repository's labels those of labels.toml", ""),
}

if __name__ == "__main__":
    run_command(__doc__, COMMANDS)
