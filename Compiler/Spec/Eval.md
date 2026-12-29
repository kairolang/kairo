# Compile-time evaluation

Document identifier: KS-SYN-0002  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: EVALCT  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Subject and language rules

This page specifies how the compiler checks and folds `eval` constructs. The language rules are in the language reference (eval): what can be `eval`, the restriction table and eval classes.

## 3 Requirements

### 3.1 Evaluation model

#### 3.1.1 Evaluation by the backend and checks by Sema

EVALCT-1 The backend evaluates `eval` values (see KS-TLC-0001 1.0-w01 3.1). Sema type-checks every eval construct and checks that it is evaluable (see 3.3).

EVALCT-2 An `eval` constant with no initializer is `SC185E`.

EVALCT-3 The backend evaluates an `eval assert` as well (see 3.3.7), so a condition that only Kairo could evaluate fails there (`CL001E`).

A function is evaluable in one of two ways:

a. An `eval` function (`fn` marked `eval`) runs only at compile time.

b. An `eval(maybe) fn` has one body for both times.

EVALCT-4 An eval context may call an `eval(maybe) fn`, which then runs at compile time. Run-time code calls it as an ordinary function, with run-time arguments.

EVALCT-5 A construct that may call an `eval` function on this page can call an `eval(maybe) fn` too.

#### 3.1.2 What Sema folds

EVALCT-6 Sema computes a value only where Sema itself decides something from it, as table 2 lists in 3.1.2.

TABLE 2. What Sema folds

| Consumer | Why Sema needs the value |
|---|---|
| an `eval if` at declaration scope, or in a body that folds | which declarations exist, before name resolution |
| an array extent, `[T; N]` | type identity: `[i32; N]` is `[i32; 3]` |
| a generic value argument, `Buf<N>` | instance identity |
| an enum discriminant, a pattern bound | layout and exhaustiveness |

EVALCT-7 The condition of an `eval if` does not fold a float, a string or an aggregate (`SC230E`).

A generic value argument can be a float or an aggregate (see EVALCT-42 and EVALCT-43).

EVALCT-8 Sema folds integer arithmetic over these:

a. Integer literals.

b. Unary `-`, `~` and `+`.

c. The builtin `+`, `-`, `*`, `|`, `&`, `^`, `<<` and `>>`, with `bitor`, `bitand` and `xor`.

d. Parentheses.

e. `as` to an integer type.

f. A `const` or `eval` name or an eval field whose initializer folds.

g. An imported C++ `constexpr` variable of integer type.

h. `a.size()` on a fixed array.

i. In a discriminant, an earlier variant of the same enum.


EVALCT-9 The arithmetic is exact, except for a shift typed at 64 bits or fewer, which is the run-time shift. Range checks happen at the end.

EVALCT-10 An array extent is folded during type resolution, before expressions are typed. These fold there:

a. Literals and eval names.

b. `+`, `-`, `*`, `/`, `%`, `<<`, `>>`, `|`, `&` and `^`, with `bitor`, `bitand` and `xor`.

c. Unary `-` and `+`.

d. An `as` over those.


EVALCT-11 Sema does not fold `~` in an extent. The extent is then a computed value, which the backend evaluates.

EVALCT-12 After substitution, a value whose operands are all values folds.

#### 3.1.3 Evaluable values

EVALCT-13 The literals that table 3 lists in 3.1.3 are compile-time values as the initializer of an `eval` binding, except those of its last row.

TABLE 3. Evaluable values

| Literal | As a compile-time value |
|---|---|
| integers, floats, `bool`, `char` | the scalar |
| `[a, b, c]` as `[T; N]` | a constant array |
| `(a, b, c)` | a constant tuple |
| a string literal | a constant `string` over the literal's bytes |
| `[a, b, c, d]` as a lane vector or mask type | a constant lane vector, one element for each lane |
| a vector `[T]`, a set `{a, b}`, a map `{k: v}`, an f-string | none: `SC116E` |

EVALCT-14 An eval context may call `size()`, `data()` and `is_empty()` of a `string`. Every other method of a `string` runs at run time only (`SC189E`).

EVALCT-15 The pointer that `data()` returns may only be indexed and read, as in `s.data()[i]`. Holding it in a local or dereferencing it is `SC194E`.

EVALCT-16 A tuple literal is reported as a run-time value (`SC192E`) in each of these:

a. The condition of an `eval if` in a function body.

b. The iterable of an `eval for`.

c. A `requires` predicate.


EVALCT-17 The `==` and `!=` of a tuple are evaluable where every element is a primitive, a pointer or a tuple of those.

#### 3.1.4 Float and lane values

EVALCT-18 A float operation in an eval context gives the IEEE 754 result, with round-to-nearest-even and exact subnormals. This holds for every float that an eval context takes: `f16`, `bf16`, `f32`, `f64`, `f80`, `f128`, `f256` and `f512`.

EVALCT-19 An `f256` or `f512` operator, conversion or method gives in eval the bits that it gives at run time.

EVALCT-20 An `f256` or `f512` method that reads text (`from_string`) is not evaluable (`SC189E`). A conversion between `f80` and `f256` or `f512` is `SC116E`.

EVALCT-21 No operation is refused for its value:

a. An invalid operation (`0.0 / 0.0`, `inf - inf`, `0.0 * inf`) is a NaN.

b. A zero divisor gives an infinity.

c. A NaN operand gives a NaN.


Which NaN results is not specified.

EVALCT-22 Eval never contracts a multiply and an add. A contractible expression can therefore differ from run time by one rounding where the function has a fused multiply-add.

EVALCT-23 `--fp-model=fast` and `@float_mode(fast)` do not change eval.

EVALCT-24 Lane vectors and masks are eval values in each of these positions:

a. An `eval` binding or field.

b. A parameter, a local and the result of an `eval` function.

c. The operand of `eval e`.

d. The operands of a `requires` predicate or of an `eval if` condition, whose result is still a `bool`.


EVALCT-25 These operations on lanes are eval-able:

a. A lane read.

b. A lane write and a compound assignment on a local of an `eval` function.

c. Every lane operator, and `as`.

d. Every `__builtin_simd_` form.


EVALCT-26 Each operation of EVALCT-25 gives, lane for lane, the bits that run time gives on every target and processor level. The bits of a computed NaN and the contraction are the two exceptions.

EVALCT-27 Moves, select, shuffle and lookup keep the bits of a NaN. Unary `-` and `abs` change only its sign bit.

EVALCT-28 A constant lane index out of range is `SC291E`.

EVALCT-29 A variable lane index that is out of range while an `eval` function runs is an error, as for a fixed array. It is reported at the call that started the evaluation.

EVALCT-30 An f-string in an eval context is `SC116E`, one with a lane hole included.

EVALCT-31 In an `eval if` at declaration scope, these are type facts, which Sema answers:

a. `sizeof` and `alignof` of a lane vector or mask.

b. The lane queries `__builtin_simd_is_vector`, `__builtin_simd_is_mask` and `__builtin_simd_lane_count` of a concrete type.


EVALCT-32 A lane query on a type parameter there is `SC132E`.

#### 3.1.5 Generic value parameters

EVALCT-33 A value parameter is written `<eval N: T>`, as in `fn <eval N: i32>` and `class <eval N: usize>`. `<const N: T>` is an error, with a fix-it that rewrites `const` to `eval`.

EVALCT-34 A value argument shall be eval-able, which means that it is one of these or an expression of them:

a. A literal.

b. An `eval` name.

c. A value parameter.

d. The binding of an `eval for`.

e. An enum variant.

f. A call of an `eval` function or of an eval constructor.


EVALCT-35 A `const` name that is not `eval` is an error as a value argument. A fix-it adds `eval` at its declaration when the declaration is in the user's code.

EVALCT-36 A value argument may be written as a `::` path to any item of EVALCT-34, through a record, an alias or a generic instance.

EXAMPLE: `Buf<Grid::W>` and `Buf<Box<i16>::K>` are value arguments written as paths.

EVALCT-37 A loop over an array whose length is an eval call or expression over no generic parameter iterates by the run-time length of the array. A loop over a length that depends on a generic parameter is `SC116E`.

EVALCT-38 The type of a value parameter is one of these:

a. An integer, `bool`, `char`, `byte`, or a float from `f16` to `f128`.

b. A plain enum.

c. A lane vector or mask.

d. A structural eval class (see 3.1.7).

e. A struct, tuple or fixed array of such types.


EVALCT-39 The type of a value parameter may name an earlier parameter of the same list, as in `<T, eval V: T>` and `<eval N: usize, eval A: [u8; N]>`.

EVALCT-40 A class that is not structural is `SC183E` as the type of a value parameter. Any other type outside EVALCT-38 is `SC116E`, such as a `string`, a pointer, a nullable or an enum with payloads.

EVALCT-41 An argument is converted to the type of its parameter where the list is written. A value that the type cannot hold is `SC193E`, and a value of another kind is `SC028E`.

EVALCT-42 Two arguments with one value name one instance, however they are written.

EVALCT-43 The value of a float is its bits, so 0.0 and -0.0 are two values. Every NaN computed in an argument is one value.

EVALCT-44 A struct that declares an `eval` constructor is given by a call of it, and braces are `SC192E`.

EVALCT-45 A value parameter takes a default, as in `<eval N: usize = 4>`, which may name an earlier parameter.

EVALCT-46 A value parameter used as a type is `R023E`.

EVALCT-47 An array whose extent is a value parameter, as in `[u8; N]` or `[u8; N + 1]`, views as a slice with that expression as its length. In the generic body it slices, passes to a `[const T;]` parameter and returns as a slice.

#### 3.1.6 Value arguments and extents

EVALCT-48 A length or a value argument that calls an `eval` function, or that names an `eval` binding computed by one, is its value. `[i32; three()]` is `[i32; 3]` and `B<three()>` is `B<3>`.

EVALCT-49 Overloads that differ only in the way of EVALCT-48 are `R029E`.

EVALCT-50 An extent or a value argument that the compiler cannot compute keeps its form, and its identity is structural. `[i32; f(3)]` is then the same type as `[i32; f(3)]`, and not the same type as `[i32; 3]`.

EVALCT-51 After substitution, a value whose operands are all values folds, so `[T; N + 1]` in `Buf<3>` is `[T; 4]`.

EVALCT-52 A computed extent or argument is a non-deduced context.

EVALCT-53 A computed call keeps the explicit generic arguments of its callee name. They take precedence over deduction from its value arguments.

EVALCT-54 Two calls of EVALCT-50 to one eval function are the same value only when both their generic arguments and their value arguments are the same.

EXAMPLE: `[i32; sz<i32>()]` and `[i32; sz<i64>()]` are different types where `sz<T>()` is the size of `T`.

EVALCT-55 Integer arithmetic in a value argument, an extent and an `eval if` condition wraps at the type of its operands, as at run time.

EVALCT-56 An expression over untyped literals only is exact, and its value shall fit where it stands. A literal with a suffix has its type, and arithmetic on it wraps at that type.

EVALCT-57 In a value argument, and in the extent of a type alias or of a static field of a class, these are `SC192E`:

a. A call of a function that is not `eval`, with a fix-it that adds `eval`.

b. A `const` name, since a `const` is not evaluated at compile time.


EVALCT-58 In the extent of the array of a variable or a parameter, either makes the array runtime-sized (see KS-TYP-0003 1.0-w01 3.1.1).

EVALCT-59 An extent or an argument that is negative or too wide is `SC193E`.

EVALCT-60 The `eval` function of an extent or an argument can have no value at an instance, because it divides by zero there. This is `SC192E` at the length or the argument, and the message names the instance.

EVALCT-61 An `eval` constructor call is a value argument, as in `Grid<Pt(2, 3)>`.

EVALCT-62 An eval binding whose initializer is a constructor call over literals or such calls stands for that call. `Grid<P>` with `eval P = Pt(2, 3)` and `Grid<Pt(2, 3)>` are one type.

EVALCT-63 A binding that an `eval` function computes, and whose value the compiler cannot compute, is identified by its name.

EVALCT-64 The binding of an `eval for` is a value inside the loop, so it is usable there as an extent or as a generic argument.

EVALCT-65 Inside an `eval` function the `eval for` is an ordinary loop, and the binding is not a constant.

EVALCT-184 A loop over the arguments of a type pack is written `eval for`. A plain `for` over a pack with arguments of different types is unrolled too, with the warning `SC514W` and a fix-it.

EVALCT-185 In a generic `eval(maybe)` body, a run-time argument to an `eval` function is `SC192E` at the declaration.

EVALCT-66 `[i32; K]` as a field of the class that declares the eval field `K` is `SC116E` at the length where `K` does not fold. It has a note at the constant and a fix-it that moves the constant to module scope.

EVALCT-67 An eval field that folds is accepted as an extent in its own class, and `[i32; Grid::W]` works anywhere.

#### 3.1.7 Eval classes

EVALCT-68 A class is an eval class when it has an `eval` constructor. There is no keyword for it.

EVALCT-69 A struct with no constructors is an eval value when every field is.

EVALCT-70 The same eval constructor builds run-time objects from constant arguments.

EVALCT-71 `eval` methods run at compile time. An eval binding is const, so an eval method called on one takes `const self`.

EVALCT-72 A regular method is not callable from an eval context.

EVALCT-73 An `eval` field is a class constant, with one value for each class. Compile-time state of one object is a `var` that the eval constructor sets.

EVALCT-74 An eval constant, or a local of an `eval` function, whose type has a user-written destructor is `SC184E`.

RATIONALE: A compile-time object is never destroyed.

EVALCT-75 An eval class may be the type of a generic value parameter when it is structural. All of these then hold:

a. Every field is `pub`. An unmarked class field is private.

b. No field is `mutable` or a pointer to mutable memory.

c. The classes of its fields are structural in turn.

d. Every constructor of the class itself is `eval`.

e. The class has no destructor.


EVALCT-76 A class that holds a `string` is not structural.

EVALCT-77 For a class that is not structural, `SC183E` names the first offender, through nested fields, with a note at it.

EVALCT-78 An argument for a parameter of an eval class type is an eval binding or an eval constructor call.

#### 3.1.8 Predicates of a requires clause

EVALCT-79 A `requires` value predicate is an eval context. A `T impl I` or `T derives B` conjunct is not a value predicate.

EVALCT-80 A predicate that reads a run-time value is `SC186E` "requires expression is not compile-time evaluable". It has a label at the run-time part, and its note suggests `where`.

EVALCT-81 The backend evaluates the predicates of a function, once for a plain function and once for each instance of a generic one.

### 3.2 Conditional code with eval if

#### 3.2.1 Folding

##### 3.2.1.1 Fold by Sema and the place of the taken branch

EVALCT-82 Sema folds an `eval if` whose condition decides which declarations exist. The fold runs after import resolution, and before verification and name resolution.

RATIONALE: After import resolution an imported `eval` constant is reachable. No later stage sees an untaken branch, which can name what does not exist on the target.

EXAMPLE: With `WIDE` true, the declarations of the first branch stand where the `eval if` stood, and the other branch contributes nothing:

```kairo
eval if WIDE { eval LINE = 64  fn f() {} } else { eval LINE = 128 }
```

EVALCT-83 The statements or declarations of the taken branch go to the place that table 4 lists in 3.2.1.1.

TABLE 4. Fold by Sema and the place of the taken branch

| Position | Where the taken branch goes |
|---|---|
| the file | its statements replace the `eval if` |
| module body | its declarations replace it in the module |
| class body | as EVALCT-84 states |
| function body | as EVALCT-85 states |

EVALCT-84 In a class body, each `var` becomes a field, laid out where the branch is written, and each `fn` becomes a method.

EVALCT-85 In a function body, the statements are spliced into the enclosing block, with no scope of their own. A branch that is decided late stays a block.

##### 3.2.1.2 Conditions that fold

EVALCT-86 A condition folds from these:

a. Literals and parentheses.

b. `!`, `&&`, `||`, comparisons and integer arithmetic.

c. An `eval` name whose initializer folds.

d. An imported C++ `constexpr` variable of integer, `bool` or unscoped enumeration type.

e. A C macro use (see KS-FFI-0001 1.0-w01 3.1.11).

f. `defined!` and `__builtin_is_declared`.


EVALCT-87 `~`, an `as` cast and a `const` name do not fold in a condition (`SC230E`). A shift there is exact when its operands are literals.

EVALCT-88 A local of a function body is not visible to the fold, so an `eval if` there on a local eval constant does not fold.

##### 3.2.1.3 Macros and compile_error! in a branch

EVALCT-89 A branch that the preprocessor decides false defines no macro. A macro defined in a branch that it cannot decide is `S109E` (see KS-LEX-0001 1.0-w01 3.6.3).

EVALCT-90 An unknown macro in an untaken branch is no error. The deferred `R013E` reports (see KS-LEX-0001) are issued only outside discarded branches.

EVALCT-91 In a chain that a macro expands to, the branch is the one whose `{` the expansion of the diagnostic sits in.

EVALCT-92 A `compile_error!`, `compile_warn!` or `compile_note!` in an `eval if` branch is reported only if the branch is kept. In an `eval if` decided by a type fact it is reported once that fact is decided.

EVALCT-93 The backend checks a `compile_error!` in a branch of an `eval if` that each instance decides. It checks it at each instance that takes the branch.

##### 3.2.1.4 Conditions that do not fold

EVALCT-94 A condition at declaration scope that does not fold is `SC230E`, at the sub-expression that fails and with the reason.

EVALCT-95 In a function body, a condition on a type fact of a concrete type is deferred (see 3.2.3).

EVALCT-96 A condition in a function body that cannot be folded otherwise is left for the backend to decide. Both branches are resolved and typed, and the declarations of each branch are local to it.

EVALCT-97 The condition of EVALCT-96 shall still be eval-able.

EVALCT-98 A condition on a type parameter is decided for each instance.

EVALCT-182 A condition `T impl I` has the answer that the bound `T impl I` has for the same instance. The visibility of the members of `T` counts in both.

##### 3.2.1.5 A branch in a class, module, interface or extension body

EVALCT-99 In a class branch a binding with no type is `SC231E`, since a field declares its type.

EVALCT-100 A statement that is not a declaration in a module or class branch is `SC231E`.

EVALCT-101 An `eval for` in a module or class body is `SC116E`.

EVALCT-102 An interface body and an extension body are declaration scopes too:

a. In an interface, a `fn` of the taken branch is a requirement and an associated type is a member.

b. In an extension, a `fn` of the taken branch is a method.


EVALCT-103 An untaken branch in an interface or extension body contributes nothing, and a `var` in a branch there is `SC231E`.

EVALCT-104 `__builtin_is_declared` in the `eval if` of an interface is `SC342E`, as in a class.

EVALCT-105 `SC132E` on a condition that reads a fact of a type parameter has the note `SC132N` in a generic extension. In an interface it has no note. The note points to `extend <...> requires <condition>`.

#### 3.2.2 Macro defined!

##### 3.2.2.1 Value of defined!

EVALCT-106 `defined!(NAME)` answers from the macro table of Kairo and from the macros of the C and C++ headers that the file imports.

EVALCT-107 A file with no such headers gets the predefined macros of the target, after `--cxx-define` and `--cxx-undefine`, applied in order.

EVALCT-108 The result is a `bool`, and `defined!(X) as i32` gives the integer.

EXAMPLE: A platform test is written `defined!(__linux__)`.

##### 3.2.2.2 FFI imports under a condition

EVALCT-109 An `ffi import` inside an `eval if` branch is read only for the targets where the branch is taken, when the condition uses only these:

a. `defined!`, `true` and `false`.

b. `!`, `&&`, `||` and parentheses.


EVALCT-110 The condition of EVALCT-109 is decided as the C preprocessor decides `#if`, from these:

a. The predefined macros of the target.

b. Kairo macros and `-D` macros.

c. The macros of every `ffi` import that is not under such a condition, wherever the file has it.


EVALCT-111 An `else` branch takes the negation of the earlier conditions, and nested branches combine their conditions.

EVALCT-112 A header imported under more than one condition is read where any of them holds.

EVALCT-113 Under any other condition than those of EVALCT-109, the import is unconditional.

EVALCT-114 Imports under a condition are read after the unconditional ones, in source order. A condition therefore also sees the macros of the guarded imports written before it.

EVALCT-115 Sema then folds the same `eval if` with the macros of every header that the file imports. That fold decides which declarations exist.

EVALCT-116 The two answers differ only where a guarded header defines a macro that its own condition, or a later one, reads. In that case the header is read as the preprocessor decided, and the branch follows the fold of EVALCT-115.

EXAMPLE: The header is read and the function does not exist:

```kairo
eval if !defined!(HAVE_FOO) {
    ffi "c" import "foo_fallback.h"     // defines HAVE_FOO
    fn foo() -> i32 { return fallback_foo() }
}
// foo_fallback.h is read (HAVE_FOO is undefined at its condition), and
// foo() does not exist (Sema folds !defined!(HAVE_FOO) to false)
```

#### 3.2.3 Deferred conditions

##### 3.2.3.1 Conditions that wait for types

`sizeof`, `alignof`, `is_trivially_copyable!(T)` and `is_trivially_destructible!(T)` need resolved types, which the first fold does not have.

EVALCT-117 Each condition at declaration scope therefore folds at once, is an error at once, or is deferred. A failure anywhere is reported at once.

EVALCT-118 `false && <fact>`, `<fact> && false`, `true || <fact>` and `<fact> || true` still fold at once.

EVALCT-119 A condition is deferred when it does not fold at once and one of these holds:

a. It touches a type fact, directly or through the initializer of an `eval` constant.

b. It names a constant that only a deferred branch declares.


EVALCT-120 A primitive limit that a type lacks (`bool::MAX`) is reported only where its branch is kept.

EVALCT-121 Out-of-line definitions in a deferred branch are matched to their declarations after the branch is kept.

EVALCT-122 A bound use in a `typeof` branch is left to the instance.

EVALCT-123 Until a deferred `eval if` is decided, name resolution and type resolution see every branch.

EVALCT-124 Two declarations in different branches of one deferred `eval if` never coexist, so they are neither a redefinition nor one entity.

EVALCT-125 A type declared in a deferred branch is `SC231E`.

EVALCT-126 A `sizeof`, `alignof` or triviality fact of a type parameter in a condition at declaration scope is `SC132E`. The note `SC132N` names the partial specialization selected by `requires` to write in its place.

EVALCT-127 A value parameter or a `typeof` of a type parameter in a condition at declaration scope is `SC230E`.

##### 3.2.3.2 Decision once types are resolved

EVALCT-128 The deferred conditions are decided once types are resolved (see KS-TYP-0005 1.0-w01 3.3).

EVALCT-129 `sizeof` and `alignof` are answered for builtin types, pointers, arrays, plain enums and records of those.

EVALCT-130 Each of these is `SC230E`:

a. Another layout.

b. A triviality fact with no answer.

c. Two `eval if` statements that wait on each other.


EVALCT-131 For a layout that Sema does not predict, the note `SC230N` points to an `eval if` in a function body, where the backend decides.

EVALCT-132 In a function body, the taken branch stays as a block, and the untaken branches are discarded without being typed.

EVALCT-133 A condition in a function body that cannot be answered then, such as one on a type parameter, is left for the backend.

EVALCT-134 A call of `__builtin_is_nullable` in an `eval if` of a function body over a type parameter is left for the backend, as `__builtin_is_same` is.

#### 3.2.4 Type queries, typeof and impl in a function body

EVALCT-135 In a function body, Sema decides `typeof A == B` over two concrete types, and the untaken branch is dropped before it is typed.

EVALCT-183 A comparison of two known types keeps the answer of Sema where the target has one type for both, as with `usize` and `u64`, or `*T` and `unsafe *T`.

EVALCT-138 Sema does not fold `__builtin_is_base_of`, `__builtin_is_convertible` and `__builtin_is_constructible`. In an `eval if` of a function body the backend decides them.

EVALCT-139 An `eval if` in a function body may test `impl` only on a generic parameter of the function or of its class. Another `impl` test there is `SC191E`, and so is a `derives` test.

### 3.3 Eval contexts

#### 3.3.1 Contexts and their rules

EVALCT-140 An eval context is one of these:

a. The body of an `eval` function or of an `eval(maybe) fn`.

b. The initializer of an `eval` binding or field.

c. The operand of `eval e`.

d. The condition of an `eval if` in a function body.

e. The iterable of an `eval for`.

f. A `requires` value predicate.


EVALCT-141 Sema reports the mistakes that it can name at the Kairo source. Each report has a label, a note at the offending callee or declaration, and a fix-it where one is obvious.

RATIONALE: The backend evaluates every eval value, so a mistake left to it would be reported on the terms of the backend.

EVALCT-142 The rules that table 5 lists in 3.3.1 apply to these:

a. The body of an `eval` function.

b. The initializer of an `eval` binding or field.

c. The operand of `eval e`.


EVALCT-143 The condition of an `eval if` in a function body, the iterable of an `eval for` and a `requires` predicate are checked only for being eval-able. A call there that is not `eval` is `SC192E`, `SC190E` and `SC186E` in turn.

EVALCT-144 The signature and the body of an `eval(maybe) fn` follow the rules of an `eval` function. They are checked at the declaration, whether or not anything calls it.

EVALCT-145 Only the first construct that is not allowed in an `eval(maybe) fn` is reported, with `SC189N` at the declaration.

EVALCT-146 A run-time argument in a run-time call of an `eval(maybe) fn` is no error.

TABLE 5. Contexts and their rules

| Rule | Code |
|---|---|
| calls as EVALCT-147 states | `SC189E` |
| variables as EVALCT-148 states | `SC189E` |
| an `eval` function takes no pointer parameter | `SC188E` |
| no pointers as EVALCT-149 states | `SC194E` |
| no `await`, `spawn` or `panic` | `SC194E` |
| no local with a user-written destructor as EVALCT-150 states | `SC184E` |
| an `eval` function has no `where` clause | `SC187E` |
| a destructor is not `eval` | `SC290E` |
| no value of a kind that EVALCT-151 lists | `SC116E` |
| no `eval` constant of slice type, `[T;]` | `SC116E` at the declaration |
| a compile-time value where one is required | `SC192E` |

EVALCT-147 A call in the contexts of EVALCT-142 is only of an `eval` function, an eval constructor or an eval operator. The fix-it of `SC189E` adds `eval` to a callee in the user's code.

EVALCT-148 The contexts of EVALCT-142 read no mutable global, static or thread variable, and no global that is not `eval`. Outside an `eval` function they read no run-time local.

EVALCT-149 The contexts of EVALCT-142 have no pointer operations (`&x`, `*p`, `->`). An `eval` function has no pointer-typed, static or thread local.

EVALCT-150 An `eval` function has no local of a type with a user-written destructor. A defaulted destructor does not count.

EVALCT-151 These are `SC116E` in the contexts of EVALCT-142, and as a parameter or the return of an `eval` function:

a. A vector, set or map value.

b. An f-string.

c. A byte string.

d. An `f8e4m3` or `f8e5m2` value.

e. A conversion between `f80` and `f256` or `f512`.

#### 3.3.2 Eval-able expressions and the imported constexpr variable

EVALCT-152 These expressions are eval-able:

a. Literals and `null`.

b. A variant of a plain enum.

c. `sizeof`, `alignof`, `typeof`, the triviality facts and an `impl` test.

d. Builtin operators and casts over eval-able operands.

e. `a.size()` on a fixed array.

f. An `eval` variable or field.

g. An imported C++ `constexpr` variable, a static data member included.

h. A generic value parameter.

i. The binding of an enclosing `eval for`.

j. A call of an `eval` function with eval-able arguments.

k. A call of a C++ `constexpr` or `consteval` function with eval-able arguments.

l. `__builtin_bitcast` between two types of one size, scalars and lane vectors included.

m. `offsetof` in its type form.


EVALCT-153 An imported `constexpr` variable of integer or enumeration type also folds where Kairo needs the number.

EXAMPLE: `Buf<K>` is `Buf<4>` when the header has `constexpr unsigned K = 4;`.

EVALCT-154 A C++ variable that is not `constexpr` is a run-time value, a `const int` and an in-class `static const` member included.

#### 3.3.3 The body and the calls of an eval fn

EVALCT-155 The body of an `eval` function is part of its interface, as the body of an `inline` function is.

RATIONALE: An importer needs the body to evaluate a call.

EVALCT-156 A use of an `eval` function that no file of the build defines is an error at the use, with a note at the declaration. The same holds for a member template of a record that is not generic.

EVALCT-157 A free generic function and a member of a generic record are not checked in this way, since a specialization may serve them.

EVALCT-158 A closure inside an `eval` function is accepted, and its body is checked as an eval context.

EVALCT-159 Sema does not check recursion depth, and the limits of the backend apply.

EVALCT-160 An argument that is not constant, in a run-time call of an `eval` function, is `SC192E` at the argument.

#### 3.3.4 Order of an early eval item

EVALCT-161 An early eval item that needs its own declaring record complete is `SC195E`, with a note. The need arises in one of these ways:

a. Through `sizeof`.

b. Through a local.

c. Because the item is a member of the declaring record.

d. Through a record that holds the declaring record by value.


EVALCT-162 An eval binding whose value reaches itself is `SC196E`, with a note.

EVALCT-163 A generic record is checked on its primary.

#### 3.3.5 Integer division by zero

EVALCT-164 An integer division or remainder whose divisor is 0 at compile time is `SC470E` in an eval context as everywhere else (see KS-TYP-0001 1.0-w01 3.1.13).

EXAMPLE: `eval M: i32 = 64 / 0` is reported at the divisor and never reaches the backend.

EVALCT-165 A zero that only evaluation produces is the `CL001E` of the backend. An example is an `eval` function that divides by a parameter and is called with 0.

#### 3.3.6 Loops with eval for

EVALCT-166 The iterable of an `eval for` is one of these:

a. A range with eval-able bounds.

b. An eval-able array: an `eval` constant, or a list literal of eval-able elements.

c. A call of an eval generator, an `eval` function declared `-> yield T`.


EVALCT-167 Any other iterable is `SC190E`, with a fix-it that adds `eval` to a generator that is not `eval`.

EVALCT-168 The form of an `eval for` has these limits:

a. More than one binding is `SC194E`.

b. A label is `SC116E`.

c. The C-style form is `SC190E`.

d. A range that lacks a bound is `SC194E`.


EVALCT-169 An eval generator may be called only as the iterable of an `eval for`.

EVALCT-170 An `eval for` is unrolled: its body is copied once for each value, and in each copy the binding is a constant.

EVALCT-171 `continue` ends the copy, and `break` ends the copies.

EVALCT-172 A `return` with a value from inside an `eval for` is of a scalar type, a pointer, a plain enum or a generic parameter type. Another type is `SC116E`.

EVALCT-173 A failing call inside a copy reaches a `try` around the loop.

EVALCT-174 Inside an `eval` function an `eval for` is an ordinary loop, which can be over a parameter, and none of the rules of this clause applies.

#### 3.3.7 Assertions with eval assert

EVALCT-175 `eval assert cond, "message"` is the compile-time assertion, and its condition shall be eval-able.

EVALCT-176 The spelling `assert static` is `S117E`, with a fix-it that rewrites it to `eval assert`.

EVALCT-177 The assertion may stand in each of these places:

a. A function body.

b. The top level of a file, in any module.

c. A module body.

d. A struct, class or union body.


EVALCT-178 In a struct, class or union body the assertion is checked once the type is complete, and its `sizeof` and `offsetof` read the whole layout.

EVALCT-179 In a generic record the assertion is checked for each instance.

EVALCT-180 In an interface or extension body the assertion is `S048E`, because such a body adds no layout to check.

EVALCT-181 An assertion at the top level of a file is accepted beside `fn main` and makes no file a script.
