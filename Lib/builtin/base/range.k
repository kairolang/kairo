/// builtin/base/range.k

import base::c_char::*
import base::cmp::*

/// A foreign string-like value: a pointer to its first char and a byte count.
/// Structural, so nothing declares it: `cxx::std::string`,
/// `cxx::std::string_view`, `cxx::llvm::StringRef` all meet it as they are.
/// It is how `string` takes a C++ string without the library naming one.
pub interface ByteRange {
    /// The first char.
    fn data(const self) -> unsafe *const __builtin_c_char
    /// The number of bytes.
    fn size(const self) -> usize
}

/// A foreign contiguous run of `T`: a pointer to the first element and a
/// count. Structural: `cxx::std::vector<T>`, `cxx::std::span<T>`,
/// `cxx::std::array<T, N>`, `cxx::llvm::ArrayRef<T>` and
/// `cxx::llvm::SmallVector<T>` meet it as they are (`std::vector<bool>` has
/// no `data()` and does not).
pub interface <T> ElemRange {
    /// The first element.
    fn data(const self) -> unsafe *const T
    /// The number of elements.
    fn size(const self) -> usize
}

/// A bounded range: `a..b` (exclusive end) and `a..=b` (inclusive end).
///
/// Field order is evaluation order: `a..b` builds the range by naming its fields, which are
/// evaluated in declaration order, so `f()..g()` runs `f` first. Keep `begin` before
/// `end`. A `for` loop over a range is lowered to a counting loop directly and never builds one.
///
/// \example
/// ```kairo
/// fn main() -> i32 {
///     var sum = 0
///     for i in 0..4 { sum += i }
///     return sum - 6
/// }
/// ```
pub struct <T> Range {
    /// The first value of the range.
    var begin: T
    /// The end value; excluded unless `inclusive` is set.
    var end: T
    /// True for `a..=b`, false for `a..b`.
    var inclusive: bool = false
}

extend <T impl Ord> Range<T> {
    /// `x in (a..b)` and `x in (a..=b)`: `a <= x`, and `x < b` (`x <= b` when
    /// inclusive). The parentheses are needed, since `in` binds tighter than
    /// `..`. Only compares, never steps, so `a..a` and a range with `b < a` hold
    /// nothing, `a..=a` holds `a`, and `T` needs no `++`.
    ///
    /// \example
    /// ```kairo
    /// import std::io::println
    ///
    /// fn main() {
    ///     var x = 4
    ///     println(f"{x in (0..4)} {x in (0..=4)}")   // false true
    /// }
    /// ```
    pub fn op in (const self, const x: T) -> bool {
        if !(self.begin <= x) {
            return false
        }

        return if self.inclusive => x <= self.end else => x < self.end
    }
}

/// What a range steps through: `a..b` and `a..=b` over any type that
/// meets it. Structural, so a type needs no `impl Step`; every integer type
/// and `char` meet it through the extends below.
pub interface <T> Step {
    /// Steps to the next value (prefix increment).
    fn op l++ (self) -> Self
    /// Whether the value is `other`, the bound a range stops at.
    fn op == (const self, const other: T) -> bool
}

// The integer ++ wraps, as the built-in one does.
priv macro int_step!(T) {
    extend T impl Step<T> {
        pub inline fn op l++ (self) -> T {
            self += 1
            return self
        }
    }
}

int_step!(u8)
int_step!(u16)
int_step!(u32)
int_step!(u64)
int_step!(u128)
int_step!(u256)
int_step!(u512)
int_step!(i8)
int_step!(i16)
int_step!(i32)
int_step!(i64)
int_step!(i128)
int_step!(i256)
int_step!(i512)
int_step!(usize)
int_step!(isize)

// The next Unicode scalar value: U+D7FF steps over the surrogates to U+E000,
// and U+10FFFF wraps to U+0000 as an integer wraps at its maximum, so the
// result is always a valid char.
extend char impl Step<char> {
    pub inline fn op l++ (self) -> char {
        var c = self as u32
        c    = if c == 0xD7FF => 0xE000 else if c == 0x10FFFF => 0 else => c + 1
        self = c
        return self
    }
}

/// A range with no end: `a..`, or `..` as `begin: 0` (a `RangeFrom<usize>`).
///
/// Only valid as a subscript index, such as `v[2..]`.
pub struct <T> RangeFrom {
    /// The first index of the range.
    var begin: T
}

/// A range with no start: `..b` or `..=b`.
///
/// Only valid as a subscript index, such as `v[..3]`.
pub struct <T> RangeTo {
    /// The end index; excluded unless `inclusive` is set.
    var end: T
    /// True for `..=b`, false for `..b`.
    var inclusive: bool = false
}
