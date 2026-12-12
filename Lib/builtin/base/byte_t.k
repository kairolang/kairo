/// --- The Kairo Project -------------------- Lib/builtin/base/byte_t.k --- ///
///
///   The Byte lang item: the type of `byte`. The file is not
///   `byte.k` because `byte` is a keyword, and a keyword cannot be a
///   module path segment.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// The type the `byte` keyword names.
///
/// `@open`: a byte holds any of its 256 values and none of them is a variant. The compiler keeps
/// its own `byte` rules; this enum gives the keyword its representation.
///
/// **Note:** `&`, `|`, `^` and `~` on `byte` are built in. The shifts `<<` and `>>` are not
/// defined on it.
@open pub enum Byte derives u8 { }
