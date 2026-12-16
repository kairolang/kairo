# Plain Enums

A plain enum is a set of named integer constants:

```kairo
enum Direction {
    North,
    East,
    South,
    West,
}

fn main() -> i32 {
    var dir = Direction::North
    return 0
}
```

Variants are comma-separated and scoped to the enum name. The trailing comma is optional.

Plain enums (no payloads) cannot be [generic](../../abstraction/generics.md) there is nothing for a type parameter to parameterize.

## Discriminant values

Variants are assigned sequential integers starting from 0 by default. Explicit values can be assigned with `=`:

```kairo
enum HttpStatus {
    Ok = 200,
    NotFound = 404,
    InternalError = 500,
    ServiceUnavailable,   // 501
}
```

A discriminant is an integer constant expression evaluated by the compiler: literals, `+ - * | & ^ << >>`, unary `-` and `~`, parentheses, `as` to an integer type, and earlier variants of the same enum. Inside a discriminant, an earlier variant has the enum's [underlying type](#underlying-type), so `Exec = Read << 2` and `RW = Read | Write` work. `~` works in the underlying type: `All = ~0` in a `u32` enum is `0xFFFFFFFF`. A variant without a discriminant is the previous value plus one, or 0 if it is first.

A value that doesn't evaluate or doesn't fit the underlying type is [SC128E](../../errors/diagnostics.md#sc128e-an-enum-discriminant-does-not-evaluate-or-does-not-fit). Two variants with the same value is [SC130E](../../errors/diagnostics.md#sc130e-two-variants-of-an-enum-have-the-same-value); imported C++ enums are exempt.

Compound expressions are valid for bit flags:

```kairo
enum FileMode derives u8 {
    Read    = 1 << 0,   // 1
    Write   = 1 << 1,   // 2
    Execute = 1 << 2,   // 4
    RW      = (Read | Write),       // 3
    All     = (Read | Write | Execute),  // 7
}

fn main() -> i32 {
    var perms: FileMode = .RW
    if (perms as u8 & FileMode::Read as u8) != 0 {
        // has read permission
    }
    return 0
}
```

[Bitwise operators](../../basics/operators.md#bitwise) are not defined on the enum type itself, so test a flag on the underlying integer: cast both sides with `as` and compare the result with `0`.

A combination no variant names (`Read | Execute`, 5 above) is not a value of a [closed](#closed-and-open-enums) enum, so casting it back with `as` fails. A flags enum that is meant to hold any combination is declared `@open`.

---

## Underlying Type

A closed enum without `derives` is stored in the narrowest unsigned integer that holds every variant's value: `u8` when none is above 255, `u16` up to 65535, `u32` above that. An `@open` enum is `u32`. A variant whose value does not fit `u32` is [SC128E](../../errors/diagnostics.md#sc128e-an-enum-discriminant-does-not-evaluate-or-does-not-fit), and the note names the type to write after `derives` (`enum Big derives u64 { ... }`). No enum is stored wider than `u32` unless `derives` names a wider type. A closed enum with one variant and no `derives` is zero-sized: `sizeof` is 0, and `as` reads its value, 0. It cannot be the parameter or result of an `@export` or `ffi "c"` function (SC369E); naming `derives u8` gives it a byte.

Specify an explicit underlying type with `derives` followed by an integer type:

```kairo
enum Opcode derives u8 {
    Nop  = 0x00,
    Load = 0x01,
    Store = 0x02,
    Halt = 0xFF,
}
```

Only integer types (`u8`, `u16`, `u32`, `u64`, `i8`, `i16`, `i32`, `i64`, `usize`, `isize`) are permitted. The compiler errors if any discriminant does not fit in the specified type.

> [!NOTE]
> `derives` on an enum specifies the underlying integer type. This is distinct from `derives` on a [class](../classes/inheritance.md#inheritance), which declares inheritance.

---

## Default value

A variable or field of a plain enum type that is declared without an initializer holds the variant of value 0, wherever that variant stands:

```kairo
enum Level derives i8 { Low = -1, Normal = 0, High = 1 }

fn main() -> i32 {
    var l: Level            // Level::Normal
    return l as i8 as i32
}
```

A [closed](#closed-and-open-enums) enum with no variant of value 0 has no default value. A local of one may be declared first and assigned later, and reading it before an assignment is [SC179E](../../errors/diagnostics.md). A field of one holds no value until it is set, as a `bool` field does; see [Default Initialization](../../basics/variables.md#default-initialization).

```kairo
enum Color { Red = 1, Green = 5 }

fn pick(b: bool) -> Color {
    var c: Color            // no value yet
    if b { c = .Red } else { c = .Green }
    return c
}
```

`Color()` (SC250E) and `Color{}` (SC088E) are errors for such an enum. An `@open` enum may hold any value of its underlying type, and its default is 0 even when no variant has that value.

## No Associated Data in Variants (Plain Enums Only)

For plain enums without the `{ field: Type }` payload syntax, variants are strictly integer constants. If you need per-variant data, use an [ADT enum](adt.md#adt-enums).

For untagged memory overlays where you manage the active member yourself, use [Unions](../unions.md).

---

## Casting

Plain enum values can be [cast](../../conversions/README.md#plain-enums) to an integer type and back. A closed enum without `derives` casts to any integer type that holds every one of its values, and any integer type casts back into it, checked against its variants. An enum with `derives`, or an `@open` one, casts back only from its exact underlying type:

```kairo
enum Direction { North, East, South, West }

fn main() -> i32 {
    var dir = Direction::North
    var raw = dir as u8            // 0

    var back = raw as Direction    // Direction::North
    var wide: u64 = 2
    var south = wide as Direction  // Direction::South
    return 0
}
```

Casting back is checked, unless the enum is `@open`: see the next section.

---

## Closed and open enums

A plain enum is **closed** by default: it only ever holds one of its variants' values. Every way to make a value of it keeps that true:

- `n as E` with a **constant** `n` that is no variant's value is a compile error, SC252E, with a fix-it that declares the enum `@open`.
- `n as E` with any other `n` is checked when it runs. A value that is no variant's **crashes** the program, like a failed bounds check: it prints the cast and where it is, then aborts. It is not a [`panic`](../../errors/panic.md): no `try` catches it. The check compares the integer before the cast, so when the compiler can see the value it costs nothing: `v >= 3` for an enum whose values are `0`, `1`, `2`, and one compare per variant when the values are explicit.

Because a closed enum never holds anything else, the compiler can use the values past its variants: `Color?` is one byte, `null` stored as a value no `Color` has (see [ADT memory layout](adt.md#memory-layout)), and a `match` that covers every variant needs no fallback for an undeclared value.

The `@open` attribute declares an **open** enum, one that may hold any value of its underlying type, as a C++ enum does (clang's `enum_extensibility(open)`):

```kairo
@open enum Signal derives u8 {
    Hup = 1,
    Int = 2,
    Kill = 9,
}

fn main() -> i32 {
    var s = 15 as Signal    // fine: Signal is open, 15 is a value it may hold
    return 0
}
```

An open enum gets no `as` check, no niche (`Signal?` keeps a tag), and a complete `match` over it traps on an undeclared value below `-O3`. Use it for flags whose combinations are values, for codes another program may extend, and for anything filled in by C or C++.

- `@open` applies to a plain enum only. On an enum with payloads, a struct, a function or anything else it is an error with a fix-it that removes it. Written on a [forward declaration](#forward-declarations) or the definition, it opens the enum.
- An enum [imported from C or C++](../../interop/README.md) is always open: clang owns its values.
- An enum with no variants holds no value at all unless it is `@open`; declare one that is a raw word, like the builtin `Byte`, `@open`.

`unsafe` code can still put an undeclared value into a closed enum without `as`: a reinterpreting pointer cast (`&n as unsafe *Color`), a [union](../unions.md), or C or C++ code writing through a pointer it was handed. That is undefined behavior: the value may read back as `null` through a `Color?`, and a `match` may take any arm. Declare the enum `@open` when other code writes it.

---

## Forward Declarations

Enums can be forward-declared when the underlying type is specified:

```kairo
enum Opcode derives u8    // forward declaration: size is known

fn is_halt(code: Opcode) -> bool { return code == .Halt }

enum Opcode derives u8 {
    Nop  = 0x00,
    Load = 0x01,
    Store = 0x02,
    Halt = 0xFF,
}
```

Without an explicit underlying type, forward declaration is not permitted the compiler needs the size, which depends on the variant count and payload sizes.

## See also

- [Enums](README.md)
- [ADT Enums](adt.md)
- [Unions](../unions.md)
- [Casting](../../conversions/README.md)
- [Built-in Attributes](../../compile-time/attributes/builtin.md#open)
- [Extends](../../abstraction/extends.md#enums)
- [Pattern Matching](../../expressions/pattern-matching.md#enum-variant-matching)
