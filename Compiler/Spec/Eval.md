# Compile-time evaluation

How the compiler checks and folds `eval` constructs. The language rules (what may be `eval`, the restriction table, eval classes) are in the language reference (eval).

## Evaluation model

The backend evaluates `eval` values ([Codegen.md](Codegen.md#model)). Sema type-checks every eval construct and checks that it is evaluable ([Eval contexts](#eval-contexts)). An `eval` constant needs an initializer (SC185E). An `eval assert` ([below](#eval-assert)) is evaluated by the backend as well, so a condition that only Kairo could evaluate fails there (CL001E).

### What Sema folds

Sema computes a value only where Sema itself decides something from it:

| Consumer | Why Sema needs the value |
|---|---|
| a declaration-scope `eval if`, and one in a body that can be folded | which declarations exist, before name resolution |
| an array extent, `[T; N]` | type identity: `[i32; N]` is `[i32; 3]` |
| a generic value argument, `Buf<N>` | instance identity |
| an enum discriminant, a pattern bound | layout and exhaustiveness |

Floats, strings and aggregates are not folded by Sema: no consumer decides anything from them. What Sema folds is integer arithmetic: integer literals, unary `-` `~` `+`, the builtin `+ - * | & ^ << >>` (and `bitor`, `bitand`, `xor`), parentheses, `as` to an integer type, a `const` or `eval` name or eval field whose initializer folds, an imported C++ `constexpr` variable of integer type, `a.size()` on a fixed array, and, in a discriminant, an earlier variant of the same enum. The arithmetic is exact, except for a shift typed at 64 bits or fewer, which is the run-time shift. Range checks happen at the end.

An array extent is folded during type resolution, before expressions are typed. What folds there is literals, eval names, `+ - * / % << >> | & ^` (and `bitor`, `bitand`, `xor`), unary `-` and `+`, and an `as` over those. `~` in an extent is not folded by Sema: the extent is then a computed value, which the backend evaluates. After substitution, a value whose operands are all values folds.

### Evaluable values

These literals are compile-time values as the initializer of an `eval` binding:

| Literal | As a compile-time value |
|---|---|
| integers, floats, `bool`, `char` | the scalar |
| `[a, b, c]` as `[T; N]` | a constant array |
| `(a, b, c)` | a constant tuple |
| a string literal | a constant `string` over the literal's bytes |
| `[a, b, c, d]` as a lane vector or mask type | a constant lane vector, one element per lane |
| a vector `[T]`, a set `{a, b}`, a map `{k: v}`, an f-string | none: SC116E |

In the condition of a function-body `eval if`, the iterable of an `eval for` and a `requires` predicate, a tuple literal is reported as a run-time value (SC192E).

A tuple's `==` and `!=` are evaluable where every element is a primitive or a pointer, or a tuple of those.

### Float and lane values

A float operation in an eval context gives the IEEE 754 result with round-to-nearest-even and exact subnormals, for every float that an eval context takes (`f16`, `bf16`, `f32`, `f64`, `f80`, `f128`). No operation is refused for its value: an invalid operation (`0.0 / 0.0`, `inf - inf`, `0.0 * inf`) is a NaN, a zero divisor gives an infinity, and a NaN operand gives a NaN. Which NaN is not specified. Eval never contracts a multiply and an add, so a contractible expression can differ from run time by one rounding where the function has a fused multiply-add. `--fp-model=fast` and `@float_mode(fast)` do not change eval.

Lane vectors and masks are eval values: an `eval` binding or field, an `eval fn` parameter, local and result, the operand of `eval e`, and the operands of a `requires` predicate or an `eval if` condition (which must still end in a `bool`). A lane read is eval-able, and so are a lane write and compound assignment on a local of an `eval fn`, every lane operator, `as`, and every `__builtin_simd_` form. Each gives, lane for lane, the bits run time gives on every target and CPU level, with two exceptions: the bits of a computed NaN, and the contraction above. Moves, select, shuffle, lookup, unary `-` and `abs` keep a NaN's bits. A constant lane index out of range is SC291E; a variable one out of range while an `eval fn` runs is an error at the call that started the evaluation, as for a fixed array. An f-string, a lane hole included, is SC116E.

In a declaration-scope `eval if`, `sizeof` and `alignof` of a lane vector or mask, and the lane queries of a concrete type (`__builtin_simd_is_vector`, `__builtin_simd_is_mask`, `__builtin_simd_lane_count`), are type facts and are answered by Sema. A query on a type parameter there is SC132E.

### Generic value parameters

A value parameter is written `<eval N: T>`, as in `fn <eval N: i32>` and `class <eval N: usize>`. `<const N: T>` is an error, with a fix-it that rewrites `const` to `eval`. A value argument must be eval-able: a literal, an `eval` name, a value parameter, the binding of an `eval for`, an enum variant, a call of an `eval fn` or of an eval constructor, or an expression of those. A `const` name that is not `eval` is an error, with a fix-it that adds `eval` at its declaration when the declaration is in the user's code. A value argument may be written as a `::` path to any of these, through a record, an alias or a generic record's instance (`Buf<Grid::W>`, `Buf<Box<i16>::K>`).

A loop over an array whose length is an eval call or expression over no generic parameter iterates by the array's run-time length; one over a generic parameter is SC116E.

The type of a value parameter is an integer, `bool`, `char`, `byte`, a float from f16 to f128, a plain enum, a lane vector or mask, a structural eval class ([Eval classes](#eval-classes)), or a struct, tuple or fixed array of such types. It may name an earlier parameter of the same list: `<T, eval V: T>`, `<eval N: usize, eval A: [u8; N]>`. A class that is not structural is SC183E, and any other type, such as a `string`, a pointer, a nullable or an enum with payloads, is SC116E. An argument is converted to its parameter's type where the list is written: a value the type cannot hold is SC193E, and one of another kind SC028E. Two arguments with one value name one instance, however they are written. The value of a float is its bits, so 0.0 and -0.0 are two values, and every NaN computed in an argument is one. A struct that declares an `eval` constructor is given by a call of it; braces are SC192E. A value parameter takes a default, `<eval N: usize = 4>`, which may name an earlier parameter. A value parameter used as a type is R023E.

An array whose extent is a value parameter, `[u8; N]` or `[u8; N + 1]`, views as a slice with that expression as its length: in the generic body it slices, passes to a `[const T;]` parameter and returns as a slice.

### Value arguments and extents

The identity of a computed extent or value argument is structural: `[i32; f(3)]` is the same type as `[i32; f(3)]`, and not the same type as `[i32; 3]`, even when `f(3)` is 3. After substitution a value whose operands are all values folds, so `[T; N + 1]` in `Buf<3>` is `[T; 4]`. A computed extent or argument is a non-deduced context.

A length or value argument that calls an `eval` fn, or an `eval` binding computed by one, is its value: `[i32; three()]` is `[i32; 3]` and `B<three()>` is `B<3>`, so overloads that differ only that way are R029E. One the compiler cannot compute keeps its form, which is its identity.

A computed call keeps the explicit generic arguments of its callee name, and they take precedence over deduction from its value arguments. Two calls to one eval function are the same value only when both their generic arguments and their value arguments are the same: `[i32; sz<i32>()]` and `[i32; sz<i64>()]` are different types.

Integer arithmetic in a value argument, an extent and an `eval if` condition wraps at the type of its operands, as at run time. An expression over literals only is exact, and its value must fit where it stands.

- A call of a function that is not `eval` in an extent or an argument is SC192E, with a fix-it that adds `eval`. A `const` name there is SC192E too, since a `const` is not evaluated at compile time.
- An extent or an argument that is negative or too wide is SC193E.
- An `eval` constructor call is a value argument, as in `Grid<Pt(2, 3)>`. An eval binding whose initializer is a constructor call over literals or such calls stands for that call, so `Grid<P>` with `eval P = Pt(2, 3)` and `Grid<Pt(2, 3)>` are one type. A binding that an `eval fn` computes is identified by its name.

The binding of an `eval for` is a value inside the loop, so it is usable there as an extent or as a generic argument. Inside an `eval fn` the loop is an ordinary loop, and the binding is not a constant.

`[i32; K]` as a field of the class that declares the eval field `K`, where `K` does not fold, is SC116E at the length, with a note at the constant and a fix-it that moves it to module scope. An eval field that folds is accepted in its own class, and `[i32; Grid::W]` works anywhere.

### Eval classes

A class is an eval class when it has an `eval` constructor; there is no keyword. A struct with no constructors is an eval value when every field is.

- The same eval constructor builds run-time objects from constant arguments.
- `eval fn` methods run at compile time. An eval binding is const, so an eval method on one takes `const self`. A regular method is not callable from an eval context.
- An `eval` field is a class constant: one value per class. Per-object compile-time state is a `var` that the eval constructor sets.
- An eval constant, or a local of an `eval fn`, whose type has a user-written destructor is SC184E: a compile-time object is never destroyed.

An eval class may be the type of a generic value parameter when it is structural: every field is `pub` (an unmarked class field is private), no field is `mutable` or a pointer to mutable memory, the classes of its fields are structural in turn, every constructor of the class itself is `eval`, and it has no destructor. A class that holds a `string` is not structural. Otherwise SC183E names the first offender, through nested fields, with a note at it. An argument is an eval binding or an eval constructor call.

### Requires predicates

A `requires` value predicate, as opposed to a `T impl I` or `T derives B` conjunct, is an eval context. One that reads a run-time value is SC186E "requires expression is not compile-time evaluable", with a label at the run-time part. Its note suggests `where`. A function's predicates are evaluated by the backend, once for a plain function and per instance for a generic one.

## `eval if`

### Folding

An `eval if` whose condition decides which declarations exist is folded by Sema, after import resolution, so that an imported `eval` constant is reachable, and before verification and name resolution, so that no later stage sees an untaken branch, which may name what does not exist on the target.

```kairo
eval if WIDE { eval LINE = 64  fn f() {} } else { eval LINE = 128 }
```

With `WIDE` true, the declarations of the first branch stand where the `eval if` stood, and the other branch contributes nothing.

| Position | Where the taken branch goes |
|---|---|
| file scope | its statements replace the `eval if` |
| module body | its declarations replace it in the module |
| class body | each `var` becomes a field, laid out where the branch is written, and each `fn` a method |
| function body | its statements are spliced into the enclosing block, with no scope of their own; a branch that is decided late stays a block |

A condition folds from literals, `!`, `&&`, `||`, comparisons, integer arithmetic, parentheses, an `eval` name whose initializer folds, a C macro use ([Interop.md](Interop.md#macro-constants)), `defined!` and `__builtin_is_declared`. `~`, an `as` cast and a `const` name do not fold in a condition (SC230E), and a shift there is exact. A local of a function body is not visible to the fold, so a body `eval if` on a local eval constant does not fold.

A branch the preprocessor decides false defines no macro, and a macro defined in a branch it cannot decide is S109E ([Lexing.md](Lexing.md#expansion)). An unknown macro in an untaken branch is no error: the deferred R013E reports ([Lexing.md](Lexing.md)) are issued only outside discarded branches; in a chain a macro expands to, the branch is the one whose `{` the diagnostic's expansion sits in. A `compile_error!`, `compile_warn!` or `compile_note!` in an `eval if` branch is reported only if the branch is kept; in an `eval if` decided by a type fact it is reported once that fact is decided. A `compile_error!` in a branch of a per-instance `eval if` is checked by the backend at each instance that takes the branch.

A condition that does not fold is SC230E at declaration scope, at the sub-expression that fails and with the reason. In a function body, a condition on a type fact of a concrete type is deferred ([Deferred conditions](#deferred-conditions)). A body condition that cannot be folded otherwise is left for the backend to decide: both branches are resolved and typed, the declarations of each branch are local to it, and the condition must still be eval-able. A condition on a type parameter is decided per instance.

In a class branch a binding with no type is SC231E, since a field declares its type. A statement that is not a declaration in a module or class branch is SC231E. An `eval for` in a module or class body is SC116E.

An interface body and an extension body are declaration scopes too. In an interface, a `fn` of the taken branch is a requirement and an associated type is a member; in an extension, a `fn` of the taken branch is a method. An untaken branch contributes nothing, and a branch `var` is SC231E. `__builtin_is_declared` in the `eval if` of an interface is SC342E, as in a class. SC132E on a condition that reads a fact of a type parameter carries the note SC132N, which points to `extend <...> requires <condition>`, in a generic extension, and no note in an interface.

### `defined!`

`defined!(NAME)` answers from Kairo's macro table and from the macros of the C and C++ headers the file imports. A file with no such headers gets the target's predefined macros, after `--cxx-define` and `--cxx-undefine`, applied in order. The result is a `bool`; `defined!(X) as i32` gives the integer. A platform test is written `defined!(__linux__)`.

An `ffi import` inside an `eval if` branch whose condition uses only `defined!`, `true`, `false`, `!`, `&&`, `||` and parentheses is read only for the targets where the branch is taken. The condition is decided as the C preprocessor decides `#if`: from the target's predefined macros, Kairo and `-D` macros, and the macros of every `ffi` import of the file that is not under such a condition, wherever those imports sit in the file. An `else` branch takes the negation of the earlier conditions, and nested branches combine their conditions. A header imported under several conditions is read where any of them holds. Under any other condition the import is unconditional.

Imports under a condition are read after the unconditional ones, in source order, so a condition also sees the macros of the guarded imports written before it. Sema then folds the same `eval if` with the macros of every header the file imports, and that fold decides which declarations exist. The two answers differ only where a guarded header defines a macro its own condition, or a later one, reads. In that case the header is read as the preprocessor decided and the branch follows Sema's fold:

```kairo
eval if !defined!(HAVE_FOO) {
    ffi "c" import "foo_fallback.h"     // defines HAVE_FOO
    fn foo() -> i32 { return fallback_foo() }
}
// foo_fallback.h is read (HAVE_FOO is undefined at its condition), and
// foo() does not exist (Sema folds !defined!(HAVE_FOO) to false)
```

### Deferred conditions

`sizeof`, `alignof`, `is_trivially_copyable!(T)` and `is_trivially_destructible!(T)` need resolved types, which the first fold does not have. Each declaration-scope condition therefore folds at once, is an error at once, or is deferred. A failure anywhere is reported at once. `false && <fact>`, `<fact> && false`, `true || <fact>` and `<fact> || true` still fold at once. Anything else that touches a type fact, directly or through the initializer of an `eval` constant, waits, and so does a condition that names a constant only a deferred branch declares.

A primitive limit a type lacks (`bool::MAX`) is reported only where its branch is kept. Out-of-line definitions in a deferred branch are matched to their declarations after the branch is kept, and a bound use in a `typeof` branch is left to the instance.

Until a deferred `eval if` is decided, name resolution and type resolution see every branch. Two declarations in different branches of one deferred `eval if` never coexist, so they are neither a redefinition nor one entity. A deferred branch may not declare a type (SC231E). A `sizeof`, `alignof` or triviality fact of a type parameter in a declaration-scope condition is SC132E, and the note SC132N names the `requires`-selected partial specialization to write in its place. A value parameter or a `typeof` of a type parameter there is SC230E.

The deferred conditions are decided once types are resolved ([TypeResolution.md](TypeResolution.md#late-eval-if-folding)). `sizeof` and `alignof` are answered for builtin types, pointers, arrays, plain enums and records of those. Another layout, a triviality fact with no answer, and two `eval if`s that wait on each other are SC230E; for a layout that Sema does not predict, the note SC230N points to a function-body `eval if`, where the backend decides. In a function body, the taken branch stays as a block and the untaken branches are discarded without being typed. A condition that cannot be answered then, such as one on a type parameter, is left for the backend.

In a function body, `typeof A == B` over two concrete types is decided by Sema, and the untaken branch is dropped before it is typed. A branch under a `typeof` comparison that depends on a generic parameter, as in `eval if typeof T == U`, is typed once with its diagnostics suppressed, since it may be valid for some instances only. An operand pair of two concrete types that does not unify is still reported.

`__builtin_is_base_of`, `__builtin_is_convertible` and `__builtin_is_constructible` are not folded by Sema. In a function-body `eval if` the backend decides them.

## Eval contexts

An eval context is the body of an `eval fn`, the initializer of an `eval` binding or field, the operand of `eval e`, the condition of a function-body `eval if`, the iterable of an `eval for`, and a `requires` value predicate. The backend evaluates every eval value, so a mistake left to it would be reported on the backend's terms; Sema reports the ones it can name, at the Kairo source, each with a label, a note at the offending callee or declaration, and a fix-it where one is obvious.

The rules of the table apply to the body of an `eval fn`, to the initializer of an `eval` binding or field, and to the operand of `eval e`. The condition of a function-body `eval if`, the iterable of an `eval for` and a `requires` predicate are checked only for being eval-able: a call there that is not `eval` is SC192E, SC190E and SC186E in turn.

| Rule | Code |
|---|---|
| a call only of an `eval fn`, an eval constructor or an eval operator, with a fix-it that adds `eval` to a callee in the user's code | SC189E |
| no mutable global, static or thread variable, and no global that is not `eval`; outside an `eval fn`, no run-time local | SC189E |
| an `eval fn` takes no pointer parameter | SC188E |
| no pointer operations (`&x`, `*p`, `->`), and no pointer-typed, static or thread local in an `eval fn` | SC194E |
| no `await`, `spawn` or `panic` | SC194E |
| no local of a type with a user-written destructor, in an `eval fn`; a defaulted destructor does not count | SC184E |
| an `eval fn` has no `where` clause | SC187E |
| a destructor is not `eval` | SC290E |
| no vector, set or map value, no f-string, no byte string and no value of a float that the library implements as a class, and no `eval fn` parameter or return of those types | SC116E |
| no `eval` constant of slice type, `[T;]` | SC116E at the declaration |
| a compile-time value where one is required | SC192E |

Eval-able: literals; `null`; a variant of a plain enum; `sizeof`, `alignof`, `typeof`, the triviality facts and an `impl` test; builtin operators and casts over eval-able operands; `a.size()` on a fixed array; an `eval` variable or field; an imported C++ `constexpr` variable, a static data member included; a generic value parameter; the binding of an enclosing `eval for`; and a call of an `eval fn`, or of a C++ `constexpr` or `consteval` function, with eval-able arguments; `__builtin_bitcast` between two types of one size, scalars and lane vectors included; and `offsetof` in its type form. An imported `constexpr` variable of integer or enumeration type also folds where Kairo needs the number: `Buf<K>` is `Buf<4>` when the header has `constexpr unsigned K = 4;`. A C++ variable that is not `constexpr` is a run-time value, a `const int` and an in-class `static const` member included. A declaration-scope `eval if` cannot read an imported `constexpr` variable (SC230E).

The body of an `eval fn` is part of its interface, as the body of an `inline` function is: an importer needs it to evaluate a call.

A use of an `eval fn` that no file of the build defines is an error at the use, with a note at the declaration; so is a use of a member template of a record that is not generic. A free generic function and a member of a generic record are not checked, since a specialization may serve them.

An early eval item that needs its own declaring record complete (through `sizeof`, a local, a member of it, or a record that holds it by value) is SC195E, and an eval binding whose value reaches itself is SC196E, each with a note. A generic record is checked on its primary.

A closure inside an `eval fn` is accepted, and its body is checked as an eval context. Recursion depth is not checked by Sema: the backend's limits apply. A run-time call of an `eval fn` with arguments that are not constant is accepted by Sema and rejected by the backend.

An integer division or remainder whose divisor is 0 at compile time is SC470E in an eval context as everywhere else ([ExprTyping.md](ExprTyping.md#operators)), so `eval M: i32 = 64 / 0` is reported at the divisor and never reaches the backend. A zero that only evaluation produces, such as an `eval fn` parameter divided by and called with 0, is the backend's CL001E.

### `eval for`

The iterable of an `eval for` is a range with eval-able bounds, an eval-able array (an `eval` constant, or a list literal of eval-able elements), or a call of an eval generator, `eval fn g() -> yield T`. Anything else is SC190E, with a fix-it that adds `eval` to a generator that is not `eval`. It has one binding (SC194E), no label (SC116E) and no C-style form (SC190E), and a range that lacks a bound is SC194E. An eval generator may be called only as the iterable of an `eval for`.

An `eval for` is unrolled: its body is copied once per value, and in each copy the binding is a constant. `continue` ends the copy, and `break` ends the copies. A `return` with a value from inside it must be of a scalar type, a pointer, a plain enum or a generic parameter type; another type is SC116E. A failing call inside a copy reaches a `try` around the loop.

A function-body `eval if` may test `impl` only on a generic parameter of the function or of its class, and may not test `derives` (SC191E).

Inside an `eval fn` an `eval for` is an ordinary loop, possibly over a parameter, and none of these rules applies.

### `eval assert`

`eval assert cond, "message"` is the compile-time assertion; `assert static` is the same statement. The condition must be eval-able. It may stand in a function body, at file scope of any module, in a module body, and in a struct, class or union body, where it is checked once the type is complete and its `sizeof` and `offsetof` read the whole layout; in a generic record it is checked per instance. In an interface or extension body it is S048E: such a body adds no layout to check. A file-scope assertion makes no file a script and is accepted beside `fn main`.
