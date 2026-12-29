#!/usr/bin/env python3
from common import run_command

run_command("Writes the files of the tree that are generated, and checks that they are current.", {
    "clang-diag": ("gen.clang_diag", "Clang's warning groups as diagnostics, from its group list on stdin or --input",
                   "--manifest Compiler/Diagnostic/TableGen/ClangDiagCodes.toml"),
    "diag": ("gen.diag", "the diagnostic registry, from the *.diag.toml files",
             "Compiler/Diagnostic/TableGen --output=Compiler/Diagnostic/Registry.k"),
    "eval-hash": ("gen.eval_hash", "print the 32-bit hash the compiler gives a spelling", "R049E"),
    "float-ext": ("gen.float_ext", "Lib/builtin/num's methods on every float width", "--check"),
    "float-text": ("gen.float_text", "the powers of five the float reader and printer use", ""),
    "grammar": ("gen.grammar", "Compiler/Spec/Grammar.ebnf, from the tree-sitter grammar",
                "--check --grammar <tree-sitter-kairo>/src/grammar.json"),
    "lib-docs": ("gen.lib_docs", "the library reference pages, from the doc comments of Lib", "--docs ../kairo-docs"),
    "os": ("gen.os_gen", "Lib/os, from the C headers of every target", "check --share build/sysroot-share"),
    "os-syscalls": ("gen.os_syscalls", "the Linux system call tables Lib/os reads, from a kernel tree",
                    "derive --linux-src <linux> --out <dir>"),
    "probe-exe": ("gen.probe_exe", "a minimal Windows program that exits with 42", "build/probe.exe"),
    "softfloat": ("gen.softfloat", "f256 and f512 in Lib/builtin/num", "--check --kfmt <kfmt>"),
    "softfloat-tests": ("gen.softfloat_tests", "the f256 and f512 operation tests, from an exact model", "--width 256"),
    "spec-html": ("gen.spec_html", "Compiler/Spec as one HTML file", "--out build/spec/kairo-spec.html"),
    "sys": ("gen.sys_gen", "the sys library, from Lib/sys", "check"),
    "unicode": ("gen.unicode", "Compiler/Lexer/UnicodeTables.k, from the Unicode Character Database",
                "--ucd <dir> --check"),
})
