/// --- The Kairo Project ---------------------- Lib/std/crypto/module.k --- ///
///
///   std::crypto: cryptographic primitives, one module per area. hash holds
///   the digests, cipher the symmetric encryption, rand the cryptographically
///   secure source of bytes. The module itself holds nothing; a program
///   imports the area it uses.
///
///   crypto::rand is the secure source and says so in its name; a general
///   purpose generator is not a crypto concern and does not belong here. The
///   entropy underneath is sys::rand's (CONTRACT.txt 4).
///
///   Unpinned (CONTRACT.txt 2): the directory is a module of kairo::std and
///   not a library of its own, so an area is reached as `import
///   std::crypto::hash`. Re-exports belong here once the areas have a public
///   surface, and nothing but re-exports ever does.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
