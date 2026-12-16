# Operators

Kairo's operators follow C-style precedence and semantics with a few additions: exponentiation (`^^`), null-aware equality (`===`), null-safe access (`?.`, `?->`), and ranges (`..`, `..=`). Most operators can be overloaded for user-defined types; the [overload table](../abstraction/operator-overloading.md#all-overload-able-operators-for-user-defined-types) lists which.

## In this section

- [Operator Overloading](../abstraction/operator-overloading.md)

---

## Arithmetic

| Operator | Description | Example |
|---|---|---|
| `+` | Addition / unary plus | `a + b`, `+a` |
| `-` | Subtraction / unary negation | `a - b`, `-a` |
| `*` | Multiplication | `a * b` |
| `/` | Division | `a / b` |
| `%` | Modulo (remainder) | `a % b` |
| `^^` | Exponentiation | `2 ^^ 8` -> 256 |

Integer division truncates toward zero, matching C++.

`%` takes integers only; `%` with a float operand is an error.

A newline ends a statement, so an operator that continues an expression goes at the end of the line above, not at the start of the next one. A line that starts with `+` is a new statement (a unary plus), and the compiler warns that its result is unused (SC268W):

```kairo
var total = a +
    b          // one statement
var t2 = a
    + b        // `var t2 = a`, then the statement `+ b` (SC268W)
```

The base of `^^` takes the expected type, the exponent may be any integer type, and the result has the base's type (`u64 ^^ u8` is `u64`, `f64 ^^ i32` is `f64`). A float exponent is an error.

- `x ^^ 0` is `1`.
- A negative exponent is `(1 / x) ^^ n` using the base type's own division. For an integer base that is `0`, `1` or `-1`; for a float base it is the reciprocal.
- Overflow behaves exactly as repeated `*` does; see below.

```kairo
var a = 2 ^^ 10       // 1024
var b = 2.0 ^^ -2     // 0.25
var c = 2 ^^ -1       // 0: 1 / 2 is 0 for an integer
var d = 2 ^^ 0.5      // error: the exponent must be an integer
```

### Integer overflow

Integer arithmetic wraps around, signed and unsigned, in every build: `+`, `-`, `*`, unary `-`, `~`, `++`, `--`, the shifts and their compound assignments compute modulo 2<sup>N</sup> of the operand's type. Overflow is never undefined behavior and never a crash. An integer division or remainder whose divisor is 0 at compile time does not compile ([SC470E](../errors/diagnostics.md#sc470e-integer-division-or-remainder-by-zero)): a literal, a `const` or `eval` value, or `sizeof` of a zero-sized type, judged per instance in a generic. A divisor that is 0 only at run time crashes the program.

See [Primitives](primitives/README.md#overflow-behavior) for full details on numeric type behavior.

### Floating-point overflow

Overflow produces `inf`, underflow produces `0.0`. Operations that produce `NaN` (e.g., `0.0 / 0.0`, `sqrt(-1.0)`) propagate `NaN` per IEEE 754 no crash, no trap. Test for `NaN` with `x != x`; `x == f64::NAN` is always `false`. See [Primitives](primitives/README.md#limits).

---

## Comparison

| Operator | Description | Example |
|---|---|---|
| `==` | Equality | `a == b` |
| `!=` | Inequality | `a != b` |
| `<` | Less than | `a < b` |
| `>` | Greater than | `a > b` |
| `<=` | Less than or equal | `a <= b` |
| `>=` | Greater than or equal | `a >= b` |
| `<=>` | Three-way comparison (spaceship) | `a <=> b` |
| `===` | Null-aware equality | `a === b` |

`<=>` returns an `Ordering`, matching the C++20 spaceship operator. It works on floats too: a NaN operand answers `Equal`.

### `==` vs `===`

`===` is valid when at least one operand is [nullable](nullables.md) (`T?`). `a === b` is true when both are non-null and equal: it reads as `(a? && b?) && a == b`, with `==` applied to the unwrapped values. A non-nullable operand needs no test, so `a === 5` is `a? && a == 5`. On nullable pointers (`*T?`) it compares the values they point to, where `==` compares **addresses**. This goes one level only: on `(**T)?` it compares the `*T` values, which are addresses. Using `===` where neither operand is nullable is an error, including two `*T`. To compare the pointees of two non-null pointers, dereference them and use `==`. When a nullable pointer is involved, both sides must be pointers (`p === 42` is an error), and a nullable raw pointer (`unsafe *T?`) needs an `unsafe` block, since `===` dereferences it. `x === null` is never true, so it is an error, with a fix-it that writes the null test `!x?`.

```kairo
var a = 42
var b = 42
var p: *i32? = &a
var q: *i32? = &b

p == q    // false: different addresses
p === q   // true: both point to 42
```

```kairo
var *x = &a
var *y = &b

x === y   // error: '===' needs a nullable operand; '*i32' and '*i32' are not nullable
*x == *y  // true
```

`===` is not overloadable.

---

## Logical

| Operator | Description | Example |
|---|---|---|
| `&&` | Logical AND | `a && b` |
| `\|\|` | Logical OR | `a \|\| b` |
| `!` | Logical NOT | `!a` |

Short-circuit evaluation applies: `&&` does not evaluate the right operand if the left is `false`, and `||` does not evaluate the right operand if the left is `true`. This is identical to C++.

---

## Bitwise

| Operator | Description | Example |
|---|---|---|
| `&` | Bitwise AND | `a & b` |
| `\|` | Bitwise OR | `a \| b` |
| `^` | Bitwise XOR | `a ^ b` |
| `~` | Bitwise NOT (complement) | `~a` |
| `<<` | Left shift | `a << 2` |
| `>>` | Right shift | `a >> 2` |

A shift's result has its left operand's type `T`, of width `W`. The count `n` may be any integer type; it is taken modulo the **register width** `R`, which is 32 for types up to 32 bits, 64 for 64-bit types and 128 for 128-bit types. A negative count counts as a large unsigned one, so `x << -1` is `x << (R - 1)`.

| Operator | Result |
|---|---|
| `x << n` | `x` shifted left by `n mod R`, computed in `R` bits, truncated to `T` |
| `x >> n`, unsigned `T` | logical (zero-filling) shift right by `n mod R` |
| `x >> n`, signed `T` | arithmetic (sign-filling) shift right by `n mod R` |
| `x <<= n`, `x >>= n` | the same, with `x` evaluated once |

A type narrower than 32 bits shifts in 32 bits and then truncates, so a count from `W` up to 31 moves every bit out:

```kairo
var b: u8 = 1
var n: i32 = 9
var x = b << n          // 0: the bit left the byte
var s: i8 = -127
var y = s >> n          // -1: sign fill
var m: i32 = 33
var z = 1i32 << m       // 2: 33 mod 32 is 1
var w = b << m          // 2
```

`byte` takes `<<`, `>>`, `<<=` and `>>=` with an integer count; the result is a `byte`, shifted as an unsigned 8-bit value (with a runtime `n` of 9, `a << n` is `0`). A constant count must be below 8 (SC262E), and a count that is not an integer is SC067E.

Every type, value and count has exactly one result, on every target, at every optimization level and in `eval`. A shift count that is a constant must be below the width: `x << 8` on a `u8`, `y >> 32` on an `i32` and `y << -1` are compile errors.

**Cost.** x86, AArch64 and RISC-V take a shift count modulo the register width in hardware, so the rule costs nothing there. 32-bit ARM shifts by the count's low byte instead and pays one instruction per shift whose count is not known to be in range (two on ARMv6-M / ARMv8-M Baseline, which must load the 31 first); in a loop the mask is hoisted and paid once per loop entry. A shift costs nothing on any target when its count is a constant, is masked by the program itself (`n & 31`, or `n % 32` on an unsigned `n`), or is the variable of a range loop that stays below the width (`for i in 0..32 { m |= x << i }`). `-Wshift-count-unproven` names every shift that pays for its mask on an ARM32 target.

---

## Assignment

| Operator | Description |
|---|---|
| `=` | Assignment |
| `+=`, `-=`, `*=`, `/=`, `%=` | Arithmetic compound assignment |
| `&=`, `\|=`, `^=` | Bitwise compound assignment |
| `<<=`, `>>=` | Shift compound assignment |

On primitives, `x op= y` behaves like `x = x op y` with `x` evaluated once. For user-defined types, a compound assignment and its binary operator form one pair (`+=` with `+`, `<<=` with `<<`, and so on): a type declares `op +` **or** `op +=`, never both, and the other is derived from it. See [Compound assignment](../abstraction/operator-overloading.md#compound-assignment).

---

## Increment and Decrement

| Syntax | Name | Behavior |
|---|---|---|
| `++x` | Prefix increment | Increments `x`, returns the new value |
| `x++` | Postfix increment | Returns the current value, then increments `x` |
| `--x` | Prefix decrement | Decrements `x`, returns the new value |
| `x--` | Postfix decrement | Returns the current value, then decrements `x` |

Every operand is evaluated left to right (see [Evaluation Order](#evaluation-order)), so an expression that changes a variable more than once, such as `i = i++ + ++i`, has one defined result. It is still hard to read; prefer one change per statement.

---

## Ranges

| Operator | Description | Example |
|---|---|---|
| `..` | Exclusive range (end excluded) | `0..10` -> 0 through 9 |
| `..=` | Inclusive range (end included) | `0..=10` -> 0 through 10 |

Range operators produce a `Range` object that implements iteration. Any type that satisfies the `Step` interface can be used with range operators:

```kairo
interface <T> Step {
    fn op l++ (self) -> Self        // step forward (prefix increment)
    fn op == (const self, const other: T) -> bool
}
```

Every integer type and `char` satisfy `Step`. An integer steps by one. A `char` steps to the next Unicode scalar value: it skips the surrogates (U+D7FF steps to U+E000) and wraps from U+10FFFF to U+0. A range expression takes integer bounds only (any other bound type is SC085E), so the `char` step is reached through the interface, in a generic bound such as `T impl Step`.

> [!NOTE]
> Types do not need to explicitly `impl Step`. If a type satisfies the required method signatures, it is automatically compatible with range operators. See [Interfaces](../abstraction/interfaces/README.md) for details on structural conformance.

A range whose bounds are integer literals takes its element type from where it is used: `v.drain(0..2)` is a `Range<usize>` because `drain` takes one, as `take(3)` passes a `usize`. `a..` and `..b` are accepted where a `RangeFrom` or `RangeTo` is expected. A bound with a type of its own decides the range's type.

`x in (a..b)` and `x in (a..=b)` test whether a range holds an integer: `a <= x` and `x < b` (`x <= b` for `..=`). The test only compares and never steps, so `a..a` and a range with `b < a` hold nothing, and `a..=a` holds `a`. The range is written in parentheses because `in` binds tighter than `..`.

```kairo
var x = 5
var a = x in (0..10)      // true
var b = x in (5..5)       // false
var c = x in (5..=5)      // true
```

Ranges also work with slicing on strings and collections:

```kairo
"hello"[1..4]         // "ell"
[1, 2, 3, 4][0..2]   // [1, 2]
```

---

## Null-Safe Access

Kairo provides null-safe operators for working with [nullable types](nullables.md) (`T?`).

| Operator | Description | Example |
|---|---|---|
| `?.` | Null-safe member access | `obj?.field` |
| `?->` | Null-safe pointer deref + member access | `ptr?->field` |

If the left-hand side is null, nothing on the right is evaluated and the entire expression is null. `x?.m` reads as `if x? => x.m else null`, and `x?.f(args)` the same: the call and its arguments run only when `x` is non-null. Nothing is constructed on the null path. The result type is the member's (or the call result's) type made nullable, `M?`, and stays `M?` when `M` is already nullable rather than becoming `(M?)?`. `?->` is the same over a nullable pointer, and a chain `a?.b?.c` applies each step to the previous step's result.

```kairo
var user: User? = find_user("alice")
var name? = user?.get_name()  // string?: null if user is null; get_name() not called
var city? = user?.address?.city  // string?: null if user or address is null
```

`??` supplies the fallback for the null case. The result is `T`, or `T?` when the right side is itself nullable; it chains to the right:

```kairo
var shown = user?.get_name() ?? "guest"   // string
```

The non-null equivalents follow the same pattern without the safety check:

| Operator | Description |
|---|---|
| `.` | Member access |
| `->` | Pointer dereference + member access |

---

## Type Inspection

| Keyword | Return type | Description |
|---|---|---|
| `sizeof T`, `sizeof e` | `usize` | Size in bytes of type `T`, or of the type of the expression `e`, which is not evaluated (`sizeof s.b`, `sizeof *p`, `sizeof f()`). For a runtime-sized array, the length times the element size, read at run time |
| `alignof T`, `alignof e` | `usize` | Alignment requirement in bytes of type `T` or of the type of the expression `e`, which is not evaluated |
| `offsetof S.f` | `usize` | Byte offset of field `f` in struct `S`; a constant, usable in `eval` |
| `offsetof e.f`, `offsetof p->f` | `unsafe *F` | Pointer to field `f` of that object; nothing is read |
| `typeof expr` | Context-dependent | Type identity see below |

`typeof` has dual behavior depending on context:

```kairo
var x = 42
var y: typeof x = 100     // type position compiler substitutes i32

var info = typeof x        // expression position returns a TypeInfo struct
info.get_pretty_name()     // "i32"
info.get_size()            // 4
```

See [Type System](../types/type-system/README.md) for full `TypeInfo` details.

---

## Type Casting `as`

`as` performs explicit type conversion. No implicit narrowing conversions exist in Kairo all narrowing casts must use `as`. [Implicit widening](../conversions/implicit.md#widening) (e.g., `i32` to `i64`) is permitted without `as`.

```kairo
var x: i64 = 1000
var y: i8 = x as i8     // explicit narrowing may truncate

var f: f64 = 3.14
var i: i32 = f as i32   // 3 truncates toward zero
```

`as` is overloadable for user-defined types:

```kairo
class Vector2D {
    var x: f32
    var y: f32

    fn op as (self) -> string {
        return f"Vector2D({self.x}, {self.y})"
    }
}

var v = Vector2D { x: 1.0, y: 2.0 }
var s = v as string   // "Vector2D(1.0, 2.0)"
```

See [Casting](../conversions/README.md) for the full conversion rules.

---

## Operator Overloading

Operator overloading is covered in [Operator Overloading](../abstraction/operator-overloading.md).

---

## Statement Expressions

A statement expression runs a block of statements and yields the value of its last expression:

```kairo
fn main() -> i32 {
    var x = 1
    var y = ({
        var t = x * 10
        t + 2
    })
    return x + y   // 13
}
```

The form is `({ statements... expression })`. Its value and type are those of the last expression.

- The last statement must be an expression. A block that ends in `var`, an `if` statement or `return`, or an empty block, is an error.
- Locals declared inside are scoped to the block and destroyed at its closing brace.
- `return`, `break` and `continue` inside the block jump out of it as they would anywhere else; `return` returns from the enclosing function.
- The expected type reaches the last expression: in `var b: u8 = ({ 5 })` the literal is a `u8`.
- The value is that of the last expression as an expression: a postfix `x++` yields the old value, and a compound assignment `x += 2` yields the new one. A statement expression written as a whole statement has no value.
- The value is a copy. A statement expression cannot yield a fixed-size array, since arrays are not copied implicitly.
- Inside the block, a newline ends a statement as it does in any block.

`({` always opens a statement expression. A set or map literal, or an anonymous initializer, is written without surrounding parentheses.

This is the only place a block yields a value. The arms of an `if`, `match`, or `try` expression are single `=> expr` values, and no other block returns its last expression implicitly. A statement expression is how an arm holds several statements: `if ready => ({ var t = load(); (t.value); }) else => 0`.

---

## Precedence

Operators are listed from highest precedence (tightest binding) to lowest. Operators on the same row have equal precedence and associate in the direction shown.

| Precedence | Operators | Associativity | Description |
|---|---|---|---|
| 1 | Literals, names, `( )` grouping, `({ ... })`, `match` | | Primary expressions |
| 2 | `::` | Left | Scope resolution |
| 3 | `()` `[]` `.` `->` `?.` `?->` `?` (null test) | Left | Postfix / member access |
| 4 | `++` `--` (postfix) | Left | Postfix increment/decrement |
| 5 | `++` `--` (prefix) `!` `~` `+` `-` (unary) `*` `&` `sizeof` `alignof` `offsetof` `typeof` | Right | Prefix / unary |
| 6 | `as` | Left | Type cast |
| 7 | `^^` | Right | Exponentiation |
| 8 | `*` `/` `%` | Left | Multiplicative |
| 9 | `+` `-` | Left | Additive |
| 10 | `<<` `>>` | Left | Bitwise shift |
| 11 | `<` `<=` `>` `>=` `<=>` `in` | Left | Relational / three-way / containment |
| 12 | `==` `!=` `===` | Left | Equality |
| 13 | `&` | Left | Bitwise AND |
| 14 | `^` | Left | Bitwise XOR |
| 15 | `\|` | Left | Bitwise OR |
| 16 | `&&` | Left | Logical AND |
| 17 | `\|\|` | Left | Logical OR |
| 18 | `..` `..=` | None | Range |
| 19 | `??` | Right | Null coalescing |
| 20 | `=` `+=` `-=` `*=` `/=` `%=` `&=` `\|=` `^=` `<<=` `>>=` | Right | Assignment |
| 21 | `if` / `try` expressions | | Value-form `if` and `try` |

`if` and `try` expressions bind looser than every operator. Their last arm extends as far right as it can, so `x + if c => 1 else => 2 + 5` is `x + (if c => 1 else => (2 + 5))`. An `if` or `try` used as an operand produces a warning ([S078W](../errors/diagnostics.md#s078w-if-or-try-expression-as-an-operators-operand)); parenthesize it: `x + (if c => 1 else => 2) + 5`.

A [`match` expression](../expressions/pattern-matching.md#match-as-an-expression) closes with `}` and binds as a primary expression: `match k { ... } + 1` needs no parentheses.

`=>` is punctuation, not an operator: it has no precedence and cannot be overloaded. It introduces the value of an arm in the value forms of `if`, `match`, and `try`. See [Control Flow](../expressions/control-flow.md#if-as-an-expression-ternary-equivalent).

`as` binds looser than every prefix operator and tighter than every binary one: `-1 as u8` casts `-1`, `&x as *const T` casts the address, and `x as i64 + 1` is `(x as i64) + 1`.

> [!NOTE]
> `==` binds tighter than `&&` and `||` compound conditions like `a == b && c == d` do not require explicit parentheses. This matches C/C++ precedence.

When in doubt, use parentheses. Apart from an `if` or `try` expression used as an operand, the compiler does not warn about precedence ambiguity, but explicit grouping improves readability.

---

## Evaluation Order

Call arguments are evaluated **left to right**, and the receiver of a method call comes first. Given `f(a(), b())`, `a()` runs before `b()`; given `x.m(a())`, `x` is evaluated before `a()`.

```kairo
fn g(@inout n: i32) -> i32 { n += 1; return n * 10 }

var n = 0
f(g(&n), g(&n))     // always f(10, 20)
```

Named arguments follow the same rule: they run in the order written, not parameter order. Defaults for omitted arguments run after all explicit arguments, in parameter order. See [Functions](../expressions/functions/parameters.md#evaluation-order).

`&&` and `||` are also left to right, with short-circuiting. See [Control Flow](../expressions/control-flow.md#short-circuit-evaluation).

The same holds for every operator and every place: a binary operator's left operand runs before its right (`a() + b()` calls `a` first), a subscript's base before its index, and an initializer's fields in the order written. An assignment evaluates its target first, then the value, then stores: in `arr[i()] = v()`, `i()` runs before `v()`. A compound assignment evaluates its target once.

A temporary created in a hole lives until the f-string's value is built, so `f"{*make().text_ptr()}"` reads a live object. The holes of an f-string run in order too, and each is read at its turn: a later hole that changes a value an earlier hole printed does not change that output. With `s` equal to `"a"`, `f"{s}{set_s()}{s}"` is `"a0bb"` when `set_s` sets `s` to `"bb"` and returns `0`. A `string` hole is read where it is, without a copy.

This order is guaranteed, not an implementation detail. Code inside an imported C or C++ header (an inline function or a macro) keeps C++'s own rules. Keeping one side effect per statement is still easier to read.

---

## Operators Not in Kairo

For C++ developers the following C++ operators have no equivalent in Kairo:

| C++ Operator | Kairo Alternative |
|---|---|
| `? :` (ternary) | `if`/`else` expressions |
| `,` (comma operator) | Not supported use separate statements |
| `new` / `delete` | `@create T()` / `@destroy p` (through the allocator in effect), or `fn op finally` for a custom destructor; `@cxx::new` / `@cxx::delete` for memory shared with C++. C++'s `operator new` / `operator delete` cannot be overloaded: Kairo defines them for every class ([Allocators & Ownership](../interop/memory.md#class-specific-operator-new-and-operator-delete)) |
| `typeid` | `typeof expr` returns `TypeInfo` |
| `const_cast` / `reinterpret_cast` / `static_cast` / `dynamic_cast` | `as` for safe casts; see [Casting](../conversions/README.md) |

---

## See also

- [Operator Overloading](../abstraction/operator-overloading.md)
- [Control Flow](../expressions/control-flow.md)
- [Casting](../conversions/README.md)
- [Nullables](nullables.md)
- [Type System](../types/type-system/README.md)
- [Primitives](primitives/README.md)
- [Lane Vectors](primitives/lane-vectors.md) (the lane-wise operators)
- [Pattern Matching](../expressions/pattern-matching.md)
- [Interfaces](../abstraction/interfaces/README.md)
