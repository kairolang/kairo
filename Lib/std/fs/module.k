/// --- The Kairo Project -------------------------- Lib/std/fs/module.k --- ///
///
///   std::fs: the filesystem, one module per area. file holds the open files
///   and their reads and writes, dir the directory entries and the walks over
///   them, meta what a path says about itself without being opened. The
///   module itself holds nothing; a program imports the area it uses.
///
///   Spelled fs, not filesystem: one way to say a thing (IDIOMS.md 2), and
///   the layer underneath is sys::fs. Every path here reaches the host
///   through sys (CONTRACT.txt 4).
///
///   Unpinned (CONTRACT.txt 2): the directory is a module of kairo::std and
///   not a library of its own, so an area is reached as `import
///   std::fs::file`. Re-exports belong here once the areas have a public
///   surface, and nothing but re-exports ever does.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
