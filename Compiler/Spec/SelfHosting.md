# Self-hosting

The Kairo compiler is written in Kairo and compiles itself. This document defines the stages of that bootstrap and the fixed-point check that proves it. How the tree is built is specified in [BuildSystem.md](BuildSystem.md).

## Stages

Stage 0 was the bootstrap compiler: a transpiler to C++ with no semantic analysis, which wrote one C++ file. It is retired, and its last tree is in the history of the repository.

Stage 1 is the compiler: a lexer, a preprocessor, a parser, semantic analysis, and code generation through the backend ([Pipeline.md](Pipeline.md#compilation-phases), [Codegen.md](Codegen.md#model)). It is complete as a self-hosting compiler when it compiles its own source and the resulting binary passes the test suite and reaches the [fixed point](#fixed-point).

## Bootstrap

### Seed compiler

A build of the compiler needs a compiler: the seed, a released `kairo` and `kcc`. Which compiler a build takes as its seed is specified in [BuildSystem.md](BuildSystem.md#buildpy). The `kcc` beside the seed builds LLVM for a cross target.

### Fixed point

Self-hosting is proven by three builds of one source tree with one set of flags:

| Build | Built by | Output |
|---|---|---|
| A | the seed | a compiler |
| B | A | a compiler |
| C | B | a compiler |

B and C must be identical bit for bit, in the binary and in every object. A and B may differ only in the support paths that are embedded in them (the sysroot, the resource directory, the builtin library), which name the tree that each compiler runs from. A difference between B and C means that the output of the compiler depends on which compiler built it: a miscompile.

Bit identity requires the output to be a function of the source tree, the compiler and the flags alone. `build.py --reproducible` adds what that needs:

| Flag | Removes |
|---|---|
| `--source-date-epoch`, from the argument, else `$SOURCE_DATE_EPOCH`, else the commit time of the source tree | the build date |
| `--remap-path-prefix` for the repository root, the source root, the tree of the compiler doing the build, a `--lib-dir` root and the output directory, and the same maps for C and C++ inputs | absolute paths |
| the compiler doing the build, left out of the build id that every tool embeds | a dependence on which compiler built the tree; a build without the flag keeps it |
| a linker flag that drops the build id | ids that the linker generates |

`--threads` does not change the bytes of the output. Before a fixed-point comparison is trusted, the same compiler builds the same tree twice, with all threads and with one, and the two results must match.

Reproducible debug information names placeholder roots in place of real paths, so a debugger cannot find the sources; a build keeps real paths unless `--reproducible` is given.
