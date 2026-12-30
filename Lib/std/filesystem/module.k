/// --- The Kairo Project ------------------ Lib/std/filesystem/module.k --- ///
///
///   std::filesystem: the filesystem, one module per area. file holds the open
///   files and their reads and writes, dir the directory entries and the walks
///   over them, meta what a path says about itself without being opened. The
///   module itself holds nothing; a program imports the area it uses.
///
///   Spelled filesystem, not fs: unpinned, the directory names the module
///   (CONTRACT.txt 2). The layer underneath keeps the short name, sys::fs, and
///   every path here reaches the host through it (CONTRACT.txt 4).
///
///   Unpinned (CONTRACT.txt 2): the directory is a module of kairo::std and
///   not a library of its own, so an area is reached as `import
///   std::filesystem::file`. Re-exports belong here once the areas have a
///   public surface, and nothing but re-exports ever does.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
