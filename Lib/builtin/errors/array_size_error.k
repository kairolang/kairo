/// --- The Kairo Project -------- Lib/builtin/errors/array_size_error.k --- ///
///
///   The ArraySizeError lang item: what a conversion to an array, and a list
///   literal into an array of a run-time length, raise when the lengths
///   differ.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// Raised by `x as [T; n]`, and by `var a: [T; n] = [...]` with a run-time
/// `n`, when the array needs another number of elements than it is given. No
/// element has been built.
///
/// \example
/// ```kairo
/// import std::io::println
///
/// fn main() {
///     var nums: [i32] = [1, 2, 3]
///     try {
///         var four = nums as [i32; 4]
///         println(f"{four[0]}")
///     } catch e: ArraySizeError {
///         println(f"have {e.have}, need {e.need}")   // have 3, need 4
///     }
/// }
/// ```
pub struct ArraySizeError {
    var have: usize ///< elements the source has
    var need: usize ///< elements the array's length asks for
}
