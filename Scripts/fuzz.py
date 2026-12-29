#!/usr/bin/env python3
from common import run_command

run_command("Runs the compiler on many inputs, or many times on one, and reports what differs or breaks.", {
    "destroy": ("fuzz.destroy", "programs that count each destructor run", "--emit build/destroy"),
    "cache-sweep": ("fuzz.cache_sweep", "what the object cache serves after edits against a build from nothing",
                    "--command <file> --tree <dir> --work <dir> --under Compiler"),
    "determinism": ("fuzz.determinism", "one input gives one output on every run",
                    "--kairo <kairo> -n 30 a.k -- --type-check-only"),
    "incremental": ("fuzz.incremental", "what an edit re-checks against what a clean check says changed",
                    "--kairo <kairo> --root <dir> --scenarios <file>.json"),
    "parser": ("fuzz.parser", "the parser on mutants of the tests", "--iterations 2000 --seed 7"),
    "recovery": ("fuzz.recovery", "a check past syntax errors says nothing new about the broken code", "Tests/parser"),
    "replay": ("fuzz.replay", "each step of an edit script against a clean check",
               "--kairo <kairo> --root <dir> --entry main.k --script <file>"),
    "roundtrip": ("fuzz.roundtrip", "the AST of every file survives being written and read back", "Tests/parser"),
    "roundtrip-lit": ("fuzz.roundtrip_lit", "the lit suite with every AST written and read back", "Tests/sema -s"),
    "sema": ("fuzz.sema", "type check and codegen on mutants of the tests, or on programs across a C++ header",
             "--iterations 200 --seed 7"),
})
