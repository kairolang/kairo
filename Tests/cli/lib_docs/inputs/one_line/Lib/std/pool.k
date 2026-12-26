/// ------------------------------------------------------------------------ ///
///
///   The library of the documentation generator's tests: declarations
///   without a doc comment.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

pub fn open(domain: i32, kind: i32 = 1) -> i32 { return 0 }

/// A pool.
pub class Pool {
    /// The number of slots.
    pub fn size(const self) -> usize { return 0 }

    pub fn counts(self) -> {i32: usize} {
        var m: {i32: usize}
        return m
    }

    pub fn drain(self) { }
}
