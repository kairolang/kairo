# Self-hosting

The Kairo compiler is written in Kairo and compiles itself. This document defines the stages of that bootstrap and the fixed-point check that proves it. How the tree is built is specified in [BuildSystem.md](BuildSystem.md).

## Stages

Stage 0 was the bootstrap compiler: a transpiler to C++ with no semantic analysis, which wrote one C++ file. It is retired, and its last tree is in the history of the repository.

