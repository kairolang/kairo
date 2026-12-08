/// --- The Kairo Project --------------------------- Lib/sys/module.k --- ///
///
///   sys: the portable layer over os. One API, one error model and one
///   handle model on every target: each function calls the fastest os
///   function of the target, or a Kairo stand-in where the target has none.
///   A module that cannot exist on a target fails the build there with the
///   reason; nothing here fails at run time for what a target lacks.
///
///   The module itself holds nothing. A program imports the module it uses
///   (`import sys::fs`), so it pays for no other.
///
///   The files here are the generator's input: a function is a signature
///   under `//@` lines that name its os call per target. Scripts/sys_gen.py
///   writes the tree the compiler builds.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

module kairo::sys
