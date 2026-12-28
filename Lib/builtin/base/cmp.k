/// builtin/base/cmp.k

/// The result of `a <=> b`: `Less` when `a` goes before `b`, `Greater` when it
/// goes after, else `Equal`. On floats a NaN operand gives `Equal`.
///
/// \example
/// ```kairo
/// import std::io::println
///
/// fn main() {
///     match 3 <=> 5 {
///         case Ordering::Less    { println("less") }      // this arm runs
///         case Ordering::Equal   { println("equal") }
///         case Ordering::Greater { println("greater") }
///     }
/// }
/// ```
pub enum Ordering derives i8 { Less = -1, Equal = 0, Greater = 1 }

/// Types with `==`; `!=` follows from it. The builtin types meet it through
/// their own operators. A struct that lists `impl Eq` and writes no `op ==`
/// gets one that compares its fields.
pub interface Eq {
    /// Whether `self` and `o` are equal.
    fn op == (const self, const o: Self) -> bool
}

/// Types with an order: `<`, `<=`, `>` and `>=` follow from `<=>`. `sort` asks
/// for it. The builtin number types, `char` and `string` meet it. A struct that
/// lists `impl Ord` and writes no `op <=>` gets one that compares its fields in
/// order.
///
/// \example
/// ```kairo
/// import std::io::println
///
/// struct Version { var major: i32; var minor: i32 }
///
/// extend Version impl Ord {
///     fn op <=> (const self, const o: Self) -> Ordering {
///         var first = self.major <=> o.major
///         return if first != Ordering::Equal => first else => self.minor <=> o.minor
///     }
/// }
///
/// fn main() {
///     var a = Version { major: 1, minor: 4 }
///     var b = Version { major: 1, minor: 9 }
///     println(f"{a < b} {a >= b}")   // true false
/// }
/// ```
pub interface Ord derives Eq {
    /// Where `self` goes relative to `o`.
    fn op <=> (const self, const o: Self) -> Ordering
}

// make_default is a static and not a constructor requirement: builtins cannot
// satisfy those, but an `extend` can give them a static.

/// Types with a default value. The builtin numbers, `char` and `string` have
/// one; `bool` has none.
///
/// \example
/// ```kairo
/// import std::io::println
///
/// struct Retry { var times: i32 }
///
/// extend Retry impl Default {
///     static fn make_default() -> Self { return Retry { times: 3 } }
/// }
///
/// fn main() {
///     var all = [Retry]::with_size(2)
///     println(f"{all[1].times}")   // 3
/// }
/// ```
pub interface Default {
    /// The default value.
    static fn make_default() -> Self
}
