/// builtin/base/ops.k

/// Types whose `+` takes two operands of the type and gives a third.
///
/// \example
/// ```kairo
/// import std::io::println
///
/// fn <T impl Add> twice(const x: T) -> T { return x + x }
///
/// fn main() { println(f"{twice(4)} {twice(1.5)}") }   // 8 3
/// ```
pub interface Add {
    /// The value of `self + o`.
    fn op + (const self, const o: Self) -> Self
}
