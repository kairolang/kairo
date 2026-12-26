/// --- The Kairo Project ------------------------- inputs/titled/std/io.k --- ///
///
///   A library whose doc comments have titled parts.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// Counts the bytes
/// written.
pub class Counter {
    /// Adds `n` bytes.
    ///
    /// ### Parameters
    /// - `n`: the bytes
    ///   written
    ///
    /// ### Returns
    /// the new count
    ///
    /// ### Overflow
    /// The count wraps.
    ///
    /// |n| is never read.
    ///
    /// \example
    /// c.add(1)
    pub fn add(self, n: usize) -> usize {
        return n
    }
}
