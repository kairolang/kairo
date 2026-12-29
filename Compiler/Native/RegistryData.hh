/// --- The Kairo Project ----------------------- Native/RegistryData.hh --- ///
///
///   The tables of the diagnostic registry. Scripts/gen.py diag writes them as a
///   C file, build.py compiles that into every tool, and Diagnostic/Registry.k
///   reads them through the accessors below.
///
///   They are C data and not Kairo source for the compile time: a `match` arm a
///   code is 60,000 lines to type and to compile in every build.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#pragma once

extern "C" {
extern const unsigned kairo_registry_count;
/// A code's DiagID; its number, category (bit 16) and severity (bit 24); then the
/// indexes of its brief, its group and its explanation. Sorted by DiagID
extern const unsigned kairo_registry_rows[][5];
/// Text i is the bytes from starts[i] up to starts[i + 1]
extern const unsigned kairo_registry_starts[];
extern const char kairo_registry_text[];
}

namespace kairo::registry {
inline unsigned count() { return kairo_registry_count; }
inline unsigned word(unsigned row, unsigned i) { return kairo_registry_rows[row][i]; }
inline unsigned start(unsigned text) { return kairo_registry_starts[text]; }
inline const unsigned char *text() { return reinterpret_cast<const unsigned char *>(kairo_registry_text); }
}  // namespace kairo::registry
