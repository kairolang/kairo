/// --- The Kairo Project ------------------------- inputs/numbered/Lib/std/io.k --- ///
///
///   A class with a member whose doc comment has every kind of part.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// Counts the bytes
/// written to the OS. `API` is no abbreviation in a code span.
pub class Counter {
    /// Adds `n` bytes. See [the class](/docs/library/std/io/#counter).
    ///
    /// ### Parameters
    /// - `n`: the bytes
    ///   written
    ///
    /// ### Returns
    /// the new count
    ///
    /// ### Overflow
    /// |n| is never read.
    ///
    /// \example
    /// c.add(1)
    pub fn add(self, n: usize) -> usize {
        return n
    }
}
