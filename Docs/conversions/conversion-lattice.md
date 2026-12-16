# Kairo Primitive Conversion Lattice

Normative specification for implicit and explicit conversions between primitive types. This document is the single source of truth for `-f[no-]implicit-conv`, overload resolution ranking, and binary operator result typing. C++'s own implicit conversions where a value crosses into C++ are `-f[no-]cxx-implicit-conv` ([Calling C and C++](../interop/calling.md#argument-conversions)); this document does not govern them.

---

## 1. Conversion classes

Every ordered pair `(S, T)` of primitive types falls into exactly one class:

| Class | Meaning | `as` cast | Implicit |
|---|---|---|---|
| **I** (identity) | `S` and `T` are the same type | no-op | yes |
| **W** (implicit) | value-preserving for every value of `S`; zero or near-zero cost; target-independent | permitted | yes |
| **E** (explicit) | representable but may lose value, sign, or precision, or costs a runtime helper | required | no |
| **U** (unsafe) | requires an `unsafe` context in addition to `as` | required | no |
| **X** (forbidden) | no cast exists; diagnostic suggests a library function | rejected | no |

There is no "warn" class. A conversion is either sound-by-construction or it is not; a third state would force the checker to carry a severity through overload resolution, and severities do not compose. Lossy-cast detection on known-constant operands is a lint (section 8), not part of the type relation.

**`-fno-implicit-conv` demotes every W to E.** It changes nothing else. Section 7 proves this cannot alter which overload is selected.

---

## 2. The rule set

W membership is decided by five rules. Everything not matched by a rule is E if a representation-changing cast is meaningful, X otherwise.

**R1 - integer widening.** `uN -> uM` and `iN -> iM` are W when `M > N`.

**R2 - sign-crossing.** `uN -> iM` is W when `M > N` (value-preserving: the entire unsigned range fits). `iN -> uM` is **never** W, for any `N`, `M`. Signed-to-unsigned loses negatives at every width; there is no widening that repairs it.

**R3 - integer to float.** `S -> fM` is W iff every value of `S` is exactly representable in `fM`, i.e. `bits(S) <= mantissa(fM)` counting the implicit leading bit. This is an *exactness* criterion, not a size criterion: `i32 -> f32` is same-size and lossy, while `i32 -> f64` is smaller-to-larger and exact.

| Target | Mantissa bits | Exact integer sources |
|---|---|---|
| `f16` | 11 | `u8`, `i8` |
| `f32` | 24 | `u8`, `i8`, `u16`, `i16` |
| `f64` | 53 | `u8`, `i8`, `u16`, `i16`, `u32`, `i32` |
| `bf16` | 8 | `u8`, `i8` |

No integer type converts implicitly to `f8e4m3` (4 bits) or `f8e5m2` (3 bits).

**R4 - float widening.** A float converts implicitly to another when every value of the source is a value of the target and the target is `f16`, `bf16`, `f32` or `f64`: `f8e4m3` and `f8e5m2` to all four; `f16` and `bf16` to `f32` and `f64`; `f32` to `f64`. `f16` and `bf16` do not convert to each other (one has the wider exponent, the other the wider mantissa). All other float-to-float pairs are E.

**R5 - extended width is opaque.** No type wider than 64 bits (`u128`-`u512`, `i128`-`i512`, `f128`-`f512`) is ever the *target* of a W conversion, and no extended-width type is ever the *source* of one. Rationale: on targets without wide register support these conversions emit multi-word or software-SIMD sequences. Making implicitness depend on the target would mean the same source compiles differently per triple. Uniform E on all targets keeps the cost visible in the source text and keeps the lattice target-independent. The one exception is `char`, in section 4.

Everything else (`bool`, `byte`, `usize`, `isize`, `string`, `void`, pointers, aggregates) participates in **no** W conversion in either direction. Reasons in section 4. There are two exceptions: `char`, which converts implicitly to and from the integers section 4 lists, and an argument to an [imported C/C++ function](../interop/calling.md#argument-conversions), where `usize`/`isize` widen by the boundary rule in section 4.1.

Between the fixed-width numeric types up to 64 bits, following the arrows gives exactly the W conversions: a pair with a path is W, a pair without one is not.

```mermaid
flowchart TB
    u8 --> u16 --> u32 --> u64
    i8 --> i16 --> i32 --> i64
    u8 --> i16
    u16 --> i32
    u32 --> i64
    u8 --> f16
    u8 --> bf16
    i8 --> f16
    i8 --> bf16
    u16 --> f32
    i16 --> f32
    u32 --> f64
    i32 --> f64
    f8e4m3 --> f16
    f8e4m3 --> bf16
    f8e5m2 --> f16
    f8e5m2 --> bf16
    f16 --> f32
    bf16 --> f32
    f32 --> f64
```

---

## 3. Core integer table

Rows are source, columns are target. `<=64`-bit fixed-width integers only; wider widths are E by R5.

| S \ T | `u8` | `u16` | `u32` | `u64` | `i8` | `i16` | `i32` | `i64` |
|---|---|---|---|---|---|---|---|---|
| **`u8`**  | I | W | W | W | E | W | W | W |
| **`u16`** | E | I | W | W | E | E | W | W |
| **`u32`** | E | E | I | W | E | E | E | W |
| **`u64`** | E | E | E | I | E | E | E | E |
| **`i8`**  | E | E | E | E | I | W | W | W |
| **`i16`** | E | E | E | E | E | I | W | W |
| **`i32`** | E | E | E | E | E | E | I | W |
| **`i64`** | E | E | E | E | E | E | E | I |

Read the shape: the unsigned block is upper-triangular, the signed block is upper-triangular, the unsigned-to-signed quadrant is *strictly* upper-triangular (one width step is required, so `u32 -> i32` is E), and the signed-to-unsigned quadrant is empty.

## 3.1 Float and cross-domain

| S \ T | `f8e4m3` | `f8e5m2` | `f16` | `bf16` | `f32` | `f64` | `f128`+ | any int | `bool` | `char` | `byte` |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `u8`/`i8`   | E | E | W | W | W | W | E | see section 3 | E | `u8`: W, `i8`: E | E |
| `u16`/`i16` | E | E | E | E | W | W | E | see section 3 | E | `u16`: W, `i16`: E | E |
| `u32`/`i32` | E | E | E | E | E | W | E | see section 3 | E | `u32`: W, `i32`: E | E |
| `u64`/`i64` | E | E | E | E | E | E | E | see section 3 | E | E | E |
| `f8e4m3` | I | E | W | W | W | W | E | E | X | X | X |
| `f8e5m2` | E | I | W | W | W | W | E | E | X | X | X |
| `f16` | E | E | I | E | W | W | E | E | X | X | X |
| `bf16` | E | E | E | I | W | W | E | E | X | X | X |
| `f32` | E | E | E | E | I | W | E | E | X | X | X |
| `f64` | E | E | E | E | E | I | E | E | X | X | X |
| `f128`+ | E | E | E | E | E | E | E/I | E | X | X | X |
| `bool` | X | X | X | X | X | X | X | E | I | X | X |
| `char` | X | X | X | X | X | X | X | see below | X | I | X |
| `byte` | X | X | X | X | X | X | X | E | X | X | I |
| `string` | X | X | X | X | X | X | X | X | X | X | X |
| `void` | X | X | X | X | X | X | X | X | X | X | X |

The `f128`+ column and row stand for `f128`, `f256` and `f512`. A cast between `f8e4m3` or `f8e5m2` and `f256` or `f512`, in either direction, is class E but not supported yet: it is SC116E, and the cast goes through `f32` or `f64` (`x as f32 as f256`). A cast between an f8 type and `f128` compiles.

Float-to-int is E in all cases. The cast truncates toward zero and saturates on out-of-range values; it is never undefined behavior. See [Casting](README.md#float-to-integer).

---

## 4. Non-numeric primitives: rationale

**`usize` / `isize`.** No W conversion to or from any fixed-width type, in either direction, including `usize -> u64` on 64-bit targets. This is the one place where a tempting rule breaks portability outright: if `usize -> u64` were W on 64-bit, code would compile on `x86_64` and fail on `wasm32`. `usize` and `isize` also do not W-convert to each other. Literals still work: `var i: usize = 0` is literal inference (section 5), not conversion.

**`byte`.** No W conversion to or from `u8`. `byte` is restricted to bitwise operations ([Byte](../basics/primitives/README.md#byte)); if `byte -> u8` were implicit then `b + mask` would succeed by converting both operands and the restriction would be decorative. E in both directions.

**`char`.** A `char` is a 32-bit Unicode scalar value. It converts implicitly to and from an integer only when the **target is equal or wider**; everything else needs `as`. Signed 32-bit and narrower types never convert implicitly, in either direction.

| Direction | W (implicit) | E (`as` required) |
|---|---|---|
| `char -> int` | `u32`, `u64`, `u128`, `u256`, `u512`, `i64`, `i128`, `i256`, `i512` | `u8`, `u16`, `i8`, `i16`, `i32`, `usize`, `isize` |
| `int -> char` | `u8`, `u16`, `u32` | every signed type, `u64`, `u128`, `u256`, `u512`, `usize`, `isize` |

This is the one place R5 does not apply: `char` to `u128` and wider, and to `i128` and wider, is W because the source is a fixed 32-bit value and the widening is exact. Signed targets must be *strictly* wider (`char -> i32` is E, as `u32 -> i32` is). `usize`/`isize` stay E as everywhere else.

`u8`/`u16`/`u32 -> char` is W even though a `u32` can hold a surrogate or a value above `0x10FFFF`, which are not scalar values and so never exist as a `char`. The conversion is **unchecked**: it does not trap and does not yield a `char?`. An out-of-range value produces a `char` that is not a scalar value, which can only show up as wrong text, never as a memory-safety violation, so it is a logic error in the program, not undefined behavior. Because `char -> u32` is also W, mixing a `char` and a `u32` in one binary operation (`c + n`, `c == n`) is ambiguous and is an error: write `as` on one side. An **untyped integer literal** takes `char` exactly when its value is a scalar value (`0` to `0xD7FF` or `0xE000` to `0x10FFFF`); `0xD800`, `0x110000` and `-1` are error SC075E.

**`bool`.** E in both directions. [Bool](../basics/primitives/README.md#bool) already forbids implicit conversion from integers; the reverse is forbidden too. `int -> bool` is E with `!= 0` semantics.

**Pointers.** `*T -> unsafe *T` is **U**, not W. It is a safety downgrade and [Tether](../memory/tether/bounds.md#provenance-and-epochs) loses provenance at that point, so it should be visible. `unsafe *T -> *T` is U and must be a checked or asserted construction, never a silent reinterpretation. `*T -> unsafe *void` is U. Pointer-to-integer and integer-to-pointer are both U. No pointer conversion is ever W.

**Aggregates.** Conversions never recurse into structure. `[i32] -> [i64]`, `(i32, i32) -> (i64, i64)`, `{string: i32} -> {string: i64}` are all X. [Function pointers](../expressions/functions/README.md#function-pointers) are invariant in both parameter and return position: no variance, no exceptions. If you want element-wise conversion it is a library `map`, not a coercion.

### 4.1 The C/C++ boundary

An argument to an **imported** C/C++ function may widen to or from `usize`/`isize` without `as`. Nothing else uses this rule: Kairo functions, assignments, `if`/`match` arms and operator operands keep section 4 alone.

The rule reads the target only below 32 bits. `usize` and `isize` are taken as [32, 64] bits wide, or [P, 64] on a target whose pointer width P is below 32; a fixed-width integer of N bits is [N, N]. `S -> D` is implicit iff:

- same signedness: `max(S) <= min(D)`
- unsigned to signed: `max(S) < min(D)`
- signed to unsigned: never

| Accepted | Refused |
|---|---|
| `u8`/`u16`/`u32` -> `usize` | `u64` -> `usize` (narrows on 32-bit) |
| `i8`/`i16`/`i32` -> `isize` | `i64` -> `isize` (narrows on 32-bit) |
| `u8`/`u16` -> `isize` | `u32` -> `isize` (same width on 32-bit) |
| `usize` -> `u64`, `isize` -> `i64` | `usize` -> `u32`, `isize` -> `i32` (narrow on 64-bit) |
| | `usize` -> `i64` (same width on 64-bit) |
| | `i32` -> `usize`, `isize` -> `u64` (signed to unsigned) |

Because the rule judges against the narrowest and widest target at once, every 32- and 64-bit target accepts the same set of programs; a 16-bit target accepts a subset. This keeps the property section 4 protects. A conversion accepted by this rule is considered only when section 3 would require `as`, and ranks like any other implicit conversion in overload resolution. Extended-width types (R5), floats and non-numeric types never take it, and `-fno-implicit-conv` turns it off like any other W.

The importer reads `size_t`/`uintptr_t` as `usize`, and `ptrdiff_t`/`intptr_t`/`ssize_t` as `isize`. A plain `unsigned long` stays a fixed-width type (`u64` on LP64 targets) and is judged by section 3. In the other direction, a C++ template instantiated with `usize` or `isize` is the specialization over `size_t` or `ptrdiff_t` on every target.

---

Literal inference is covered in [Primitives](../basics/primitives/README.md#5-literal-inference-a-separate-mechanism).

---

## 6. Binary operators

No separate "usual arithmetic conversions." Operator operand unification is defined *in terms of* the W relation, so there is exactly one conversion concept in the language:

Given operands of type `A` and `B`, `A != B`:

- If `W(A -> B)` and not `W(B -> A)`: result operand type is `B`.
- If `W(B -> A)` and not `W(A -> B)`: result operand type is `A`.
- Otherwise: **error**, requiring an explicit cast on one side.

Consequences:

| Expression | Result | Why |
|---|---|---|
| `i32 + i64` | `i64` | W one way only |
| `u32 + i32` | error | neither direction is W (R2 blocks `i32 -> u32`; `u32 -> i32` fails the width test) |
| `u32 + i64` | `i64` | R2 |
| `i32 + f64` | `f64` | R3 |
| `i64 + f64` | error | R3 exactness fails; force the cast |
| `usize + i32` | error | section 4 |
| `i64 + i128` | error | R5: extended width never silent |
| `byte & u8` | error | section 4 |

The `u32 + i32` error is deliberate. C's answer is `u32`, which silently converts every negative `i32` into a huge positive number; Kairo refuses rather than guess.

Comparison operators use the same unification. Shift operators are the exception: the right operand is unified independently and any integer type is accepted, since the shift amount is not in the value domain of the result.

[Compound assignment](../basics/operators.md#assignment) `a op= b` requires `W(typeof(b) -> typeof(a))` or an exact match. It never converts the left operand.

---

## 7. Overload resolution, and why `-fno-implicit-conv` is a strict subset

Conversion sequences have exactly two ranks:

1. **Exact** (I).
2. **Converted** (W).

There is deliberately no ordering *within* rank 2. If two candidates are both reachable by W, the call is **ambiguous** and errors, even if one conversion is "narrower" in some intuitive sense. No `i32 -> i64` beats `i32 -> f64` tiebreaking. No promotion-vs-conversion distinction. The tie-breaks in [Function Overloading](../expressions/functions/overloading.md) (reference binding, non-generic over generic, most specialized generic) never order conversions, so "no ordering within rank 2" still holds, and so does the guarantee below. This is the property that makes the flag safe:

> Let `C_on` be the candidate selected with W enabled. `-fno-implicit-conv` demotes every W to E, which removes candidates from the viable set but never adds one and never reorders the two ranks. An exact-match winner stays the winner. A rank-2 winner becomes non-viable, so the call errors. Therefore for all programs: the flag either preserves the selection or produces a diagnostic. It can never select a different candidate.

### List literal arguments

A [list literal](../basics/collections.md#list-literals) argument uses the same two ranks:

- A `[T; N]` parameter, where `N` equals the literal's element count, is **Exact** when every element is exact for `T`.
- A `[T;]` or a `[T]` parameter is **Converted**. The two are unordered against each other, like any other pair of rank-2 candidates.

```kairo
fn f(const xs: [i32; 3]) { }
fn f(xs: [i32;]) { }
fn f(xs: [i32]) { }

f([1, 2, 3])            // picks [i32; 3]: Exact beats Converted
```

With only the slice and vector overloads, both are Converted and the call is ambiguous. Annotate the argument to choose:

```kairo
fn g(xs: [i32;]) { }
fn g(xs: [i32]) { }

g([1, 2, 3])            // compile error: call to 'g' is ambiguous
g([1, 2, 3] as [i32])   // ok: vector overload
var s: [i32;] = [1, 2, 3]
g(s)                    // ok: slice overload
```

Literals other than list literals are unaffected.

---

## 8. Lints (not part of the type relation)

- **`lint::lossy-cast`**: an `as` cast where the operand is a known constant that does not survive the round trip. Error by default; this is always a bug.
- **`lint::redundant-cast`**: an `as` cast where the pair is I or W.
- **`lint::sign-cast`**: any E cast crossing the signedness boundary. Off by default, on under a strict profile.

None of these participate in overload resolution or operand unification.

---

## See also

- [Casting](README.md)
- [Implicit Conversions](implicit.md)
- [Primitives](../basics/primitives/README.md)
- [Collections](../basics/collections.md)
- [Functions](../expressions/functions/README.md)
- [Operators](../basics/operators.md)
- [Function Overloading](../expressions/functions/overloading.md)
- [Calling C/C++](../interop/calling.md#argument-conversions)

`[T;]` and `[T]` convert implicitly to `[const T;]`, ranked like `*T` to `*const T`; the reverse does not convert, and the conversion does not apply under `?`.
