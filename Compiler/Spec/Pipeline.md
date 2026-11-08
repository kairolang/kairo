# Pipeline

## Overview

Semantic analysis (Sema) turns each parsed translation unit (TU) into a resolved, typed, checked and lowered tree that the backend takes ([Codegen.md](Codegen.md#model)). It runs once per Kairo TU of the build. A foreign TU (a C or C++ header) has no Sema run: its declarations come from clang already resolved.

A TU's progress through Sema is a state that only moves forward. The stages run in the order of the table, and each one ends by advancing the state.

| State | Reached after |
|---|---|
| parsed | parsing: every scope's symbol table is made and frozen, and out-of-line definitions are collected |
| imports resolved | import resolution: the TU's import overlay is made |
| expanded | expansion: the surface rewrites |
| verified | verification: the structural checks |
| names resolved | name resolution: name binding |
| types resolved | type resolution: types, redeclarations, late folds, the binding of member chains |
| typed | the typed checks, through conformance checking |
| checked | the late checks, after the panic-set barrier |
| lowered | lowering |
| instances enumerated | instance enumeration |
| complete | instance facts |

## Invariants

The hard invariants of the pipeline.

