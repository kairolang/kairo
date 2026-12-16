# Lane Vectors

A lane vector is a value of 2 to 64 lanes of one integer or float type, 16, 32 or 64 bytes in all. An operator on two lane vectors works on every lane at once, and the compiler uses the target's vector instructions where it has them. A mask is the result of comparing two lane vectors: one true or false per lane.

```kairo
import std::io

type f32x4 = __builtin_f32x4
type m32x4 = __builtin_m32x4

fn main() -> i32 {
    var v: f32x4 = [1.0, -0.0, 2.5, 1e30]
    var w = __builtin_simd_splat<f32x4>(2.0)
    var s = v * w + v
    var m: m32x4 = s > w
    io::println(f"{s}")                                 // [3, -0, 7.5, 3.0000002e+30]
    io::println(f"{m}")                                 // [true, false, true, true]
    io::println(f"{__builtin_simd_bitmask(m)}")         // 13
    return 0
}
```

Every lane vector type works on every target and at every CPU level. A width the CPU has no register for is split by the compiler, and an operation the CPU has no instruction for gets a software path with the same result, so a program is written the same everywhere. There is no "unsupported on this CPU" error and no run-time check.

---

## The types

A lane vector type is spelled `__builtin_<lane>x<count>`. The lane is one of `i8 u8 i16 u16 i32 u32 i64 u64 f32 f64`, and the count times the lane width is 128, 256 or 512 bits.

| Lane | 128 bits | 256 bits | 512 bits |
|---|---|---|---|
| `i8`, `u8` | `__builtin_i8x16` | `__builtin_i8x32` | `__builtin_i8x64` |
| `i16`, `u16` | `__builtin_i16x8` | `__builtin_i16x16` | `__builtin_i16x32` |
| `i32`, `u32`, `f32` | `__builtin_i32x4` | `__builtin_i32x8` | `__builtin_i32x16` |
| `i64`, `u64`, `f64` | `__builtin_i64x2` | `__builtin_i64x4` | `__builtin_i64x8` |

Each row names one type per lane, so `__builtin_u8x16` and `__builtin_f64x4` exist as well. That is 30 types. There is no lane vector of `bool`, `char`, `usize`, `f16` or a 128-bit integer, and no count other than these.

A mask has one type per lane width and count, shared by every lane type of that width: `__builtin_m<width>x<count>`, with the width 8, 16, 32 or 64. That is 12 types, `__builtin_m8x16` to `__builtin_m64x8`. Comparing two `__builtin_f32x4` or two `__builtin_u32x4` gives a `__builtin_m32x4`.

All 42 spellings, and every name that starts `__builtin_simd_`, are reserved in every file. They need no import and cannot be declared, shadowed or qualified with a module path. A spelling of the right shape that does not exist is an error:

```text
error [R021E]: unknown type name '__builtin_f32x3'
  note: 'f32' lanes come as x4, x8 and x16
```

No short name such as `f32x4` is predefined. Write an alias where you want one; it is the same type as the builtin, and the naming lint (SC388W) does not fire on an alias whose name is the builtin spelling without `__builtin_`:

```kairo
type f32x4 = __builtin_f32x4
type u8x16 = __builtin_u8x16

extend __builtin_f32x4 {
    fn lane_sum(self) -> f32 { return __builtin_simd_reduce_add(self) }
}

fn main() -> i32 {
    var v: f32x4 = [1.0, 2.0, 3.0, 4.0]
    return v.lane_sum() as i32 - 10
}
```

A lane vector is a value type: it copies on assignment, passing and returning, has no destructor, and can be a field, an array or tuple element, a generic argument, a nullable, a global or a static. It has no constructor call form: `__builtin_f32x4(1.0)` is an error.

### Size, alignment and layout

A lane vector is 16, 32 or 64 bytes on every target. Lane 0 is at the lowest address, and the layout matches `[T; N]` of the lane type, though the alignment can be larger. The alignment is the one the target's C ABI gives the equivalent vector type, so ask `__builtin_align_of<V>()` and never assume it equals the size. `@align(N)` raises it.

A mask is stored as the signed integer vector of its width and count: a true lane is all ones, a false lane all zeros. No safe operation makes another pattern.

---

## Making a value

A lane vector declared with no initializer is all zeros (`+0.0` for float lanes). A mask has no default value, as `bool` has none, and the definite-assignment rules apply to it.

A list literal with exactly one element per lane is a lane vector where one is expected. Each element is checked against the lane type, may be a run-time value, and is evaluated left to right. A mask literal takes `bool` elements.

```kairo
type i32x4 = __builtin_i32x4

fn main() -> i32 {
    var a: i32x4 = [1, 2, 3, 4]
    var z: i32x4
    var b: i32x4 = [5, 6, 7, 8]
    var s = __builtin_simd_splat<i32x4>(7)      // every lane is 7
    return a[0] + z[0] + b[0] + s[0] - 13
}
```

`__builtin_simd_splat<V>(x)` copies `x`, which must be `V`'s lane type (`bool` for a mask), into every lane. Nothing else makes a lane vector: there is no implicit broadcast of a scalar, a literal included.

---

## Lanes

`v[i]` reads lane `i`, as `bool` for a mask. It writes too, on a variable: `v[i] = x`, `v[i] += x`, and `v[i]++` on integer lanes. On a `const` vector or on a temporary it is an error (SC071E).

A constant index outside `0..count` is a compile-time error (SC291E). A variable index is bounds-checked like every other index, `unsafe` included, and stops the program with `index 5 is out of bounds for length 4`. The one lane selection with no failure is [`__builtin_simd_lookup`](#shuffle-and-lookup).

A lane has no address: `&v[i]` is an error, and a lane cannot be passed as an `@inout` argument or captured by reference. Take `&v`, or copy the lane into a variable.

---

## Operators

Both operands have the same type. The result of every row but the comparisons has that type. Lane `i` of `a op b` is exactly `a[i] op b[i]`, the scalar operator of the language applied to that lane.

| Operator | Integer lanes | Float lanes | Mask |
|---|---|---|---|
| `+ - *`, unary `-` and `+` | wrap modulo 2^width | IEEE 754 | error |
| `/` | error | IEEE 754 | error |
| `%` | error | error | error |
| `& \| ^ ~` | bitwise | error | logical |
| `<< >>` | per lane or by one count | error | error |
| `== !=` | a mask | a mask | a mask |
| `< <= > >=` | a mask, signed or unsigned by the lane type | a mask; false where either lane is NaN | error |
| `+= -= *= /= &= \|= ^= <<= >>=` | as the operator | as the operator | `&= \|= ^=` |

A comparison never gives a `bool`. A mask used where a `bool` is read (`if`, `while`, `&&`, `||`, `!`, `assert`) is an error that names `__builtin_simd_any` and `__builtin_simd_all`. For whole-vector equality, write `__builtin_simd_all(a == b)`. The operators `++` and `--` on a whole vector, `^^`, `<=>`, `===` and `in` are errors.

A scalar beside a lane vector is an error (SC066E), with a fix-it that wraps a number or a bool in `__builtin_simd_splat`; a pointer, a nullable or an array has nothing to broadcast and gets a note instead. Two different lane vector types are an error too, with an `as` fix-it where the conversion exists; a right operand that is itself an operator expression is wrapped in parentheses by the fix-it. A shift count that is a float or another lane type is also SC066E, and says what a count is.

```text
error [SC066E]: '+' mixes '__builtin_f32x4' and 'f64': a scalar is not broadcast
error [SC084E]: a lane comparison gives '__builtin_m32x4', not 'bool'
error [SC067E]: operator '%' is not defined for '__builtin_f32x4'
```

### Shifts

A shift is the one operator that takes a scalar beside a vector. `v << n` and `v >> n` with a scalar integer `n` of any type shift every lane by `n`. With an integer lane vector of the same lane width and count, lane `i` shifts by `c[i]`. A count vector of another width or count, a float vector or a mask is an error.

Each lane follows the scalar rule of its lane type: the count is taken modulo the register width (32 bits for lanes up to 32 bits wide, 64 for 64-bit lanes), and `>>` is arithmetic for signed lanes and logical for unsigned. A constant scalar count that is negative or not below the lane width is SC262E, as for scalars. A count vector is never checked at compile time.

---

## Conversions

Lane vectors take part in no implicit conversion, at a Kairo call or an imported one. `as` converts each lane by value and never reinterprets bits.

| `x as T` | Result |
|---|---|
| a lane vector to a lane vector of the same count and another lane type | each lane by the scalar `as`: integers truncate or extend by the source's sign, integer to float rounds to nearest even, float to integer truncates toward zero and saturates (NaN gives 0), float to float rounds once |
| a mask to an integer lane vector of the same count | true gives all ones, false gives 0 |
| an integer lane vector to a mask of the same count | a lane is true when it is not 0 |
| a mask to a mask of the same count | truth preserved |

A mask to or from a float lane vector is an error: compare, or `__builtin_simd_select`. A different count, a scalar, an array, a slice or a tuple is an error too, with a note naming the form that fits (`__builtin_bitcast`, `__builtin_simd_splat`, `v[i]` or a memory copy).

```kairo
import std::io

type f32x4 = __builtin_f32x4
type i32x4 = __builtin_i32x4

fn main() -> i32 {
    var x: f32x4 = [1.5, -2.5, 3.9, 1e20]
    var c = x as i32x4                                    // [1, -2, 3, 2147483647]
    io::println(f"{c}")
    var bits = __builtin_bitcast<__builtin_u32x4, f32x4>([1.0, 2.0, 0.0, -0.0])
    io::println(f"{bits:#x}")                             // [0x3f800000, 0x40000000, 0x0, 0x80000000]
    return 0
}
```

`__builtin_bitcast<To, From>(v)` reinterprets the bits between two lane vectors, or a lane vector and another trivially copyable type, of the same size. It does not take a mask: convert a mask with `as`. Lane order is memory order, so a bit cast across lane widths depends on the target's byte order.

A lane vector converts to and from `[T; N]` only by copying `__builtin_size_of<V>()` bytes. `&v` is a `*V` and converts to `*const V` like any pointer.

---

## The `__builtin_simd_` forms

The forms are generic over the type in `<>`. They are recognized by name and declared in no library. The type argument may be left out where an argument fixes it: `__builtin_simd_all(a == b)`, `__builtin_simd_min(a, b)`. It is always written for `splat` and `shuffle`, and for the queries. Arguments are evaluated once each, left to right. No argument takes part in an implicit conversion, so every operand of a form is exactly the vector type the form names. Any other `__builtin_simd_` name is R020E, and the note lists the ones that exist.

| Form | Result | Meaning |
|---|---|---|
| `__builtin_simd_splat<V>(x)` | `V` | every lane is `x` |
| `__builtin_simd_select<V>(m, a, b)` | `V` | lane `i` is `a[i]` where `m[i]` is true, else `b[i]`; `m` is the mask of `V`, `V` may be a mask |
| `__builtin_simd_any(m)`, `__builtin_simd_all(m)` | `bool` | some lane, every lane |
| `__builtin_simd_bitmask(m)` | `u64` | bit `i` is lane `i`; bits from the lane count up are 0 |
| `__builtin_simd_min(a, b)`, `__builtin_simd_max(a, b)` | `V` | integer or float lanes |
| `__builtin_simd_abs(v)` | `V` | signed integer or float lanes |
| `__builtin_simd_sqrt(v)` | `V` | float lanes |
| `__builtin_simd_fma(a, b, c)` | `V` | float lanes: `a * b + c` computed exactly, rounded once |
| `__builtin_simd_reduce_add(v)`, `_mul`, `_min`, `_max` | the lane type | integer or float lanes |
| `__builtin_simd_reduce_and(v)`, `_or`, `_xor` | the lane type | integer lanes |
| `__builtin_simd_shuffle<R>(a, b, [i0, i1, ...])` | `R` | see below |
| `__builtin_simd_lookup<V>(t, idx)` | `V` | see below |

A form on a lane kind it does not take is an error (SC422E) that says which kinds it takes: a mask in `min`, unsigned lanes in `abs`, integer lanes in `sqrt` or `fma`, float lanes in `reduce_and`.

Float `min` and `max` follow IEEE 754-2019 `minimum` and `maximum`: a NaN lane gives a NaN, and `-0.0` orders below `+0.0`. Integer `min` and `max` order by the lane type, so `0xFF` is above `0x01` in `u8` lanes and `-1` is below `1` in `i8` lanes. `abs` of the most negative integer is that integer, as for scalars; `abs` of a float clears the sign bit. `sqrt` is correctly rounded on every target. `fma` is one rounding everywhere, whatever the flags, so `fma(0.1, 10.0, -1.0)` in `f64` is `2^-54` where the separate multiply and add give 0.

### Reductions

A reduction combines the lanes in one fixed order, the same for every form, lane type, target, CPU level and optimization level, at run time and at compile time. Each step combines the lower half with the upper half, lane for lane, with the lower-half lane as the left operand, until one lane is left. For 8 lanes that is `((l0 op l4) op (l2 op l6)) op ((l1 op l5) op (l3 op l7))`. Integer sums and products wrap and are not widened: `reduce_add` of sixteen `u8` lanes of 255 is 240. Widen with `as` first for a wide sum. There is no start value.

### Shuffle and lookup

`__builtin_simd_shuffle<R>(a, b, [i0, i1, ...])` builds the lane vector `R` from two sources of one type. Lane `j` of the result is `a[ij]` when `ij` is below the source's lane count, else `b[ij - N]`. The index list is a list literal with one element per lane of `R`, and each element is an integer constant the compiler computes itself: a literal, an `eval` constant, a generic value parameter, or arithmetic over those. A run-time index, an index that calls an `eval fn`, an index outside `0..2N` and a wrong number of indices are each an error. `R` has the sources' lane type and may have another count, so a shuffle narrows (`f32x8` to `f32x4`) and widens (two `f32x4` to one `f32x8`). Both sources are evaluated even when no index selects one; write `shuffle<R>(v, v, [...])` for one source.

`__builtin_simd_lookup<V>(t, idx)` picks lanes by run-time indices. `idx` is an integer lane vector of `V`'s lane width and count, signed or unsigned; each index is read as an unsigned number. Lane `i` of the result is `t[idx[i]]`, or zero (all bits clear, `+0.0`) where the index is not below the lane count. It never fails and never reads outside `t`.

```kairo
import std::io

type i32x4 = __builtin_i32x4
type f32x4 = __builtin_f32x4
type f32x8 = __builtin_f32x8

fn main() -> i32 {
    var a: i32x4 = [1, 2, 30, 9]
    var b: i32x4 = [10, 20, 30, 40]
    var r = __builtin_simd_shuffle<i32x4>(a, b, [3, 2, 5, 4])
    io::println(f"{r}")                                          // [9, 30, 20, 10]
    var idx: i32x4 = [3, 3, 0, 9]
    io::println(f"{__builtin_simd_lookup<i32x4>(a, idx)}")       // [9, 9, 1, 0]

    var lo: f32x4 = [1.0, 2.0, 3.0, 4.0]
    var hi: f32x4 = [5.0, 6.0, 7.0, 8.0]
    var wide = __builtin_simd_shuffle<f32x8>(lo, hi, [0, 1, 2, 3, 4, 5, 6, 7])
    io::println(f"{wide}")                                       // [1, 2, 3, 4, 5, 6, 7, 8]
    return 0
}
```

Select, the mask reductions, `abs`, `sqrt`, `fma` and the reductions:

```kairo
import std::io

type i32x4 = __builtin_i32x4
type f32x4 = __builtin_f32x4

fn main() -> i32 {
    var a: i32x4 = [1, 2, 30, 9]
    var z: i32x4
    var lt = a < __builtin_simd_splat<i32x4>(5)
    var picked = __builtin_simd_select<i32x4>(lt, a, z)
    io::println(f"{picked} any={__builtin_simd_any(lt)} all={__builtin_simd_all(lt)}")   // [1, 2, 0, 0] any=true all=false

    var f: f32x4 = [4.0, 9.0, -16.0, 2.0]
    io::println(f"{__builtin_simd_sqrt(__builtin_simd_abs(f))}")     // [2, 3, 4, 1.4142135]
    io::println(f"{__builtin_simd_fma(f, f, f)}")                    // [20, 90, 240, 6]
    io::println(f"{__builtin_simd_reduce_add(a)} {__builtin_simd_reduce_max(f)}")   // 42 9
    return 0
}
```

---

## Generic code

Any of the 42 types is a valid type argument, and an instance over one behaves as over any copyable value. `__builtin_is_trivially_copyable` is true for them, and the integer and float traits (`__builtin_is_integral`, `__builtin_is_floating_point`, `__builtin_is_signed`, `__builtin_is_unsigned`) are false. A lane vector implements no interface until an `extend` gives it one. There is no `simd<T, N>` form: a library names each (lane, count) pair with an alias.

Five queries let generic code ask about its type argument. They are compile-time, and usable wherever `__builtin_size_of<T>()` is: `requires`, `eval if`, an `eval` initializer, an array extent.

| Query | Position | Result |
|---|---|---|
| `__builtin_simd_is_vector<T>()` | expression | `bool`: `T` is one of the 30 lane vector types |
| `__builtin_simd_is_mask<T>()` | expression | `bool`: `T` is one of the 12 mask types |
| `__builtin_simd_lane_count<T>()` | expression | `usize`: the lane count |
| `__builtin_simd_lane<T>` | type | the lane type (`bool` for a mask) |
| `__builtin_simd_mask<T>` | type | the mask type of `T`; for a mask, `T` |

The two predicates answer `false` for every other type, an alias seen through, and never fail. The other three on a type that is not one of the 42 are an error at the use that makes the instance, with a note suggesting `requires __builtin_simd_is_vector<V>()`. `lane` and `mask` are types and an error in an expression position, and the counting forms are values and an error in a type position. The lane width in bits is `__builtin_size_of<V>() * 8 / __builtin_simd_lane_count<V>()`.

```kairo
import std::io

type i32x8 = __builtin_i32x8

fn <V> sum_lanes(v: V) -> __builtin_simd_lane<V> requires __builtin_simd_is_vector<V>() {
    return __builtin_simd_reduce_add<V>(v)
}

fn <V> lanes_of() -> usize requires __builtin_simd_is_vector<V>() {
    return __builtin_simd_lane_count<V>()
}

fn main() -> i32 {
    var v: i32x8 = [1, 2, 3, 4, 5, 6, 7, 8]
    io::println(f"{sum_lanes(v)} {lanes_of<i32x8>()}")     // 36 8
    return 0
}
```

In a generic body the form is typed from its result column, and its operand rules are checked at each instance. Operators, subscripts and list literals on a value of a type parameter keep the rules of any generic body. A lane vector or mask is accepted as the type of a generic value parameter (`<eval V: __builtin_f32x4>`). A declaration that is never instantiated fails code generation with CL001E when the program has no other lane operation (see [Status](https://www.kairolang.org/docs/status/)).

---

## At compile time

Lane vectors and masks are [`eval`](../../compile-time/eval.md#lane-vectors) values: every operator, `as` and form above works in an `eval` binding, an `eval fn`, `eval e` and a `requires` clause, with the result run-time code gives. A constant lane index that is out of range is SC291E, and a variable one that is out of range inside an `eval fn` is an error at the call.

---

## In an f-string

A hole whose value is a lane vector or mask prints its lanes as a list, `[lane 0, lane 1, ...]`. Each lane prints exactly as `v[i]` would in the same hole with the same spec, separated by a comma and one space. The spec never pads the brackets or the separators, and a spec the lane type does not take is SC036E. Integer lanes print as numbers, `i8` and `u8` included; a mask prints `true` and `false`. The value is read once, at the hole's turn. A nullable `V?` is printed once proven non-null, as for any value (SC081E otherwise).

```kairo
import std::io

type f32x4 = __builtin_f32x4

fn main() -> i32 {
    var v: f32x4 = [1.0, -0.0, 2.5, 1e30]
    io::println(f"{v}")                                                     // [1, -0, 2.5, 1e+30]
    io::println(f"{v < __builtin_simd_splat<f32x4>(2.0)}")                  // [true, true, false, false]
    io::println(f"{__builtin_simd_splat<__builtin_u8x16>(255):#x}")        // sixteen lanes of 0xff
    return 0
}
```

---

## Floating-point rules

Float lanes are IEEE 754 binary32 and binary64, round to nearest even, with subnormals computed exactly. A lane operation is the scalar operation per lane, bit for bit, and `--fp-model` applies as for scalars. Which NaN an operation produces (its sign, quiet bit and payload) is not promised, for scalars or lanes; whether a lane is a NaN is exact. Moves, `select`, `shuffle`, `lookup`, bit casts, unary `-` and `abs` keep a NaN's bits.

Contraction follows the scalar rule. The compiler may fuse a lane multiply and add in one expression, `a * b + c`, into one rounding where the function's target features have a fused multiply-add for the lane type; where it has none, a multiply is rounded once and the add once. The same function can therefore differ by one rounding between two CPU levels, and between compile-time evaluation, which never fuses, and run time. [`__builtin_simd_fma`](#the-__builtin_simd_-forms) is one rounding everywhere. Write it, or bind the product in its own statement, or build with `--fp-contract=off`, when results must agree across levels. See [floating point](https://www.kairolang.org/docs/compilence/#floating-point-ieee-754-2019).

`--fp-model=fast` and `@float_mode(fast)` give up these rules at run time.

A program is entitled to the default floating-point environment: round to nearest even, no flush to zero, no trap. A hosted operating system starts every thread in it. Foreign code that changes it puts lane and scalar results outside these rules until it restores the default.

---

## Passing a vector by value

Argument passing for a 256-bit or 512-bit vector depends on the CPU features of the code that makes or receives the call. A caller and a callee built with different features would disagree about where the vector is, so Kairo refuses the combinations that could. Using a vector in a function, in a local, a field or through a pointer needs no feature at all.

- Between two functions of one file, a 256- or 512-bit vector, or a record or mask that holds one, passes by value only when both are built with the same features (error SC436E at the call). With a different `@target` on the two, pass a pointer.
- A function other files can call, that is not `inline` or generic, takes or returns such a vector by value only when the file's CPU level has the feature the width needs (`avx` for 256 bits, `avx512f` for 512 bits on x86-64). Otherwise mark it `priv`, `inline` or pass a pointer. The same rule applies to a call of an imported C or C++ function that takes one, and to an `@export` function.
- A function value (a function pointer or a closure) of a type that passes such a vector follows the same rule.
- An `inline` or generic function that takes such a vector by value can be called from a `@target` function whose features differ: the call adapts and inlines into the caller.
- Where the compile disables the vector registers (`--kernel-mode` on x86-64), passing a vector by value is an error, and everything else still compiles.

With no `--mcpu` the build's CPU level is the host's, so a signature that compiles on an AVX2 machine is an error in a baseline build (`--mcpu=baseline`). The 128-bit widths and every target whose by-value form does not depend on features (AArch64, RISC-V and most others) have no restriction.

```text
error [SC436E]: 'exported' is visible outside this file and takes '__builtin_f32x8' by value, which needs 'avx' at this file's CPU level
  note: mark it 'inline' or 'priv', or pass a pointer
```

On x86-64 macOS and on s390x the alignment of a wide vector itself depends on the file's features, so a type that holds one cannot be shared between two files built at different levels; that is a compile error where both levels are visible.

A C or C++ caller of an exported function sees a GNU vector type in the header that `--emit-headers` writes (helper functions for lane operations are written only where an inline body needs them), and a mask as a struct that holds the signed integer vector.

---

## Target features

`@target("avx2,fma")` builds one function with extra CPU features, and `@set_file_target` builds a whole file with them. A lane vector operator then uses the instructions of those features with no intrinsic. See [`@target` and `@set_file_target`](../../compile-time/attributes/builtin.md#target-and-set_file_target).

---

## Vector types imported from C

A vector type that a C or C++ header declares as a GNU `vector_size` or `ext_vector_type` vector, or as a fixed NEON vector (`float32x4_t`), is a lane vector when its element type and count match one of the 30 shapes and its alignment is the lane type's own. `__m128` is `__builtin_f32x4`, `__m128d` is `__builtin_f64x2`, and `__m128i`, `__m256i` and `__m512i` are `__builtin_i64x2`, `__builtin_i64x4` and `__builtin_i64x8`. Such a value has every lane operator, lane access and splat, and `__builtin_simd_is_vector` answers `true` for it.

A typedef that lowers the alignment (`__m128i_u`, `__m256_u`) is not the lane type: it stays an opaque type under its own name, and a value moves between it and the lane type with `__builtin_bitcast`. A pointer to a lane vector promises the lane type's alignment, so it does not convert to a pointer to the under-aligned type. Passing one to an unaligned-load intrinsic takes an explicit cast to the under-aligned type:

```kairo
var chunk: __m128i = _mm_loadu_si128(unsafe (p as unsafe *const __m128i_u))
```

Every other imported vector stays opaque: plain `char` or `bool` lanes, 128-bit and pointer elements, counts outside the table (`__m64`, three lanes) and the sizeless SVE types. An opaque vector is passed to and returned from the functions of its header by value and has no operators or element access; `__builtin_bitcast` converts between it and a lane vector of the same size. Two vector types never convert implicitly at an imported call: an `__builtin_u8x16` passed to an `__m128i` parameter is written `__builtin_bitcast<__builtin_i64x2, __builtin_u8x16>(a)`. An imported intrinsic keeps its instruction's behaviour, so a NEON float intrinsic on 32-bit ARM flushes subnormals as the instruction does.

---

## Diagnostics

| Code | Reported when |
|---|---|
| R021E | a `__builtin_` name of the lane shape that is not one of the 42 |
| R020E | a `__builtin_simd_` name that does not exist |
| SC402E | declaring a reserved spelling |
| SC027E | `as` between lane types of different count, or a mask and a float vector |
| SC066E | a scalar beside a lane vector, two different lane vector types, a bad shift count vector |
| SC067E | an operator the lane kind does not have |
| SC071E | a write to a lane of a `const` vector or a temporary |
| SC084E | a mask used as a `bool` |
| SC291E | a constant lane index outside the vector |
| SC036E, SC081E | an f-string spec the lane type does not take; an unproven nullable |
| SC422E | a form on a kind of lane it does not take |
| SC427E, SC428E, SC429E, SC430E | operands of the wrong type, and shuffle indices that are not a list literal, out of range or not constants |
| SC433E, SC434E | a call, or a function value, that needs target features the caller lacks |
| SC436E | a vector passed by value between two CPU levels |

Each code has an explanation: `kairo --explain SC291E`.
