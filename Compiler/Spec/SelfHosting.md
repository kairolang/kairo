# Self-hosting

Document identifier: KS-BLD-0004  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: SELFHOST  
Status: implemented (kairo 0.3.5).

## 2 Scope

### 2.1 The compiler and its bootstrap

The Kairo compiler is written in Kairo and compiles itself. This page defines the stages of that bootstrap and the fixed-point check that proves it. KS-BLD-0002 specifies how the tree is built.

## 3 Requirements

### 3.1 Stages

Stage 0 is the retired bootstrap compiler. It has no semantic analysis. Its last tree is in the history of the repository.

Stage 1 is the compiler. It consists of a lexer, a preprocessor, a parser, semantic analysis, and code generation through the backend. KS-TLC-0009 1.0-w01 3.2 states the compilation phases, and KS-TLC-0001 1.0-w01 3.1 states the model of code generation.

SELFHOST-1 Stage 1 is complete as a self-hosting compiler when all of these hold:

a. Stage 1 compiles its own source.

b. The resulting binary passes the test suite.

c. The resulting binary reaches the fixed point (see 3.2.2).

### 3.2 Bootstrap

#### 3.2.1 Seed compiler

SELFHOST-2 A build of the compiler needs a compiler, the seed, which is a released `kairo` and `kcc`.

KS-BLD-0002 1.0-w01 3.1.1 specifies which compiler a build takes as its seed.

SELFHOST-3 The `kcc` beside the seed builds LLVM for a cross target.

#### 3.2.2 Fixed point

SELFHOST-4 The three builds that table 1 lists in 3.2.2 prove self-hosting. They use one source tree and one set of flags.

TABLE 1. The three builds of the fixed point

| Build | Built by | Output |
|---|---|---|
| A | the seed | a compiler |
| B | A | a compiler |
| C | B | a compiler |

SELFHOST-5 B and C shall be identical bit for bit, in the binary and in every object.

SELFHOST-6 A and B may differ only in the support paths that are embedded in them.

The support paths are the sysroot, the resource directory and the builtin library. They name the tree that each compiler runs from.

SELFHOST-7 A difference between B and C is a miscompile: the output of the compiler depends on which compiler built it.

SELFHOST-8 Bit identity requires the output to be a function of the source tree, the compiler and the flags alone.

SELFHOST-9 `build.py --reproducible` adds to the build what bit identity requires, as table 2 lists in 3.2.2.

TABLE 2. What `--reproducible` adds and removes

| Added | Removed |
|---|---|
| `--source-date-epoch`, with the value of SELFHOST-10 | the build date |
| `--remap-path-prefix`, for the paths of SELFHOST-11 | absolute paths |
| a build id that leaves out the compiler doing the build | a dependence on which compiler built the tree |
| a linker flag that drops the build id | ids that the linker generates |

SELFHOST-10 The value of `--source-date-epoch` is the first of these that is present:

a. The argument.

b. The variable `$SOURCE_DATE_EPOCH`.

c. The commit time of the source tree.


SELFHOST-11 With `--reproducible`, the build passes `--remap-path-prefix` for each of these paths, and the same maps for C and C++ inputs:

a. The repository root.

b. The source root.

c. The tree of the compiler doing the build.

d. A `--lib-dir` root.

e. The output directory.


SELFHOST-12 Every tool embeds a build id. A build without `--reproducible` keeps the compiler doing the build in that id.

SELFHOST-13 The flag `--threads` does not change the bytes of the output.

SELFHOST-14 Before a fixed-point comparison is trusted, the same compiler builds the same tree twice, with all threads and with one.

SELFHOST-15 The results of the two builds of SELFHOST-14 shall match.

SELFHOST-16 Reproducible debug information names placeholder roots in place of real paths, so a debugger cannot find the sources.

SELFHOST-17 A build keeps real paths unless `--reproducible` is given.
