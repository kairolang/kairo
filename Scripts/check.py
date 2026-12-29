#!/usr/bin/env python3
from common import run_command

run_command("Checks the tree against its own rules. A check exits with 1 when it finds something.", {
    "arena-owning": ("check.arena_owning", "every owning field of an arena node is registered for cleanup", ""),
    "ast-serializer": ("check.ast_serializer", "the AST serializer names every field of every node", ""),
    "fixits": ("check.fixits", "apply the compiler's fix-its to the source",
               "--dry-run -- Compiler/Driver/Kairo.k --type-check-only"),
    "glibc-exception": ("check.glibc_exception", "the shipped C runtime sources carry the glibc linking exception",
                        "--share build/sysroot-share"),
    "imports": ("check.imports", "unused, wildcard and badly laid out imports; --fix and --format-only write",
                "--format-only Compiler/Sema"),
    "kcc-flags": ("check.kcc_flags", "kcc takes the flags clang takes", "--only '^-std' --differ"),
    "manifest-urls": ("check.manifest_urls", "every URL of a sysroot manifest resolves", "manifest.json"),
    "os-depth": ("check.os_depth", "Lib/os stays os::<family>::<area>::<name>", ""),
    "source": ("check.source", "submodules, absolute paths, formatting and `: type` parameters", "duck"),
    "test-areas": ("check.test_areas", "Tests/areas.toml and Tests/areas.tsv cover the tree", "--staged"),
    "token-hashes": ("check.token_hashes", "TokenKind values are the hashes of their spellings", ""),
})
