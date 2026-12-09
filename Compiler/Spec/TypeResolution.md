# Type resolution

This document covers the part of Sema that resolves types: type resolution itself, the merging of function redeclarations, the late fold of `eval if`, and the binding of member chains. Interface composition runs with them and is specified in [Interfaces.md](Interfaces.md#interface-algebra). Their place in the order of phases is in [Pipeline.md](Pipeline.md#compilation-phases).

## Type resolution

Every written type gets a canonical type, or is marked as already reported.

### Rules

- Aliases expand on demand. A cycle such as `type A = B; type B = A` is one error (R035E), with every link as a note.
- A type resolves from what other TUs record for their own declarations; type resolution never resolves a node of another TU ([Pipeline.md](Pipeline.md#invariants), invariant 13).
- Unqualified lookup of a type head uses the imports of the TU in which the lookup starts (invariant 2).
- The depth of an alias chain is limited by `--cmax-type-alias-depth` (default 64), and the nesting of alias expansion by `--cmax-scope-depth`. Exceeding either is R036E.
- An alias may not be more visible than what it names: R050E, at the declaration of the alias.

### Declaration scope

The types of a declaration resolve in the declaration's own lexical scope, and never in the scope of whoever asked for them. The order of demand may change when a type is resolved, and never what it resolves to. So `class <T> Box { type Elem = T }` sees the `T` of `Box` however `Elem` is first reached.

### What is resolved

| Written | Resolution |
|---|---|
| a builtin type | by its keyword, before any lookup |
| `self` or `Self` in type position | the self type of the innermost type scope ([Self](#self)); `Self::Inner` is a head, and `Self<T>` is an error |
| a head | the generic parameters in scope, then local types, then the enclosing scopes and the file's imports; an out-of-line body of an imported member follows [NameResolution.md](NameResolution.md#out-of-line-bodies-of-imported-members) |
| a `::` segment | a step into the scope of the declaration before it, with an alias expanded first. A miss in a class searches its bases, Kairo and imported alike, so `Der::Inner` names `Base::Inner` at any depth, and `GDer<i32>::Elem` reads `GBase<T>::Elem` at `i32`. A use written above the class works. When two bases declare the name as different types, it is R028E, with a note at each base. Access through the base is checked separately (SC242E). |
| a generic parameter | the parameter of its declaration |
| an alias | its target; a generic alias checks arity and substitutes its arguments into the target, so `Mat<i32>` of `type <T> Mat = [[T]]` is `[[i32]]` |
| a nominal type | arity, then arguments by position and by name, then defaults, resolved in the scope of the primary; a default that names earlier parameters gets their arguments, so with `<K, V = K>`, `Pair<i32>` is `Pair<i32, i32>`; then the lookup of a specialization |
| a qualifier | a written `const` or `volatile` qualifies the type; on a reference it qualifies the referee |
| the receiver | `self` has the type of the enclosing record, and is const for `const self` |
| the underlying type of an enum | it must be a builtin integer (R046E); for an ADT enum, a tag type that cannot count the variants is R067E |
| the target of an `extend` | it is resolved first; a record target becomes `Self` |

### Dependent chains

`Foo<T>::Inner`, and `T::Item` on a `T` bounded by `derives`, are marked dependent and are resolved no further ([Pipeline.md](Pipeline.md#invariants), invariant 5). `T::Item` on a `T` bounded by an interface resolves through the bound, at the definition and never per instance ([Interfaces.md](Interfaces.md#associated-types)). `Foo<Args>::Inner` with concrete arguments is not dependent: it steps into the instance, unless a specialization of the generic hides the name or an imported instance cannot be filled. An imported class template that is named as the head of a path with no arguments is R032E when one of its parameters has no default.

### Self

The self type of a record body is the record over its own parameters. The self type of an extension is its target: inside `extend <T> Wrap<Box<T>>`, `self` is a `Wrap<Box<T>>` over the `T` of the extension, and `Self::make()` there sees the same type. `Self` inside `extend i32` is `i32`, and `Self::X` there is R026E.

### Function types

The declared panic set of a function is made of written types, resolved in the scope of the declaration together with its parameters, so a generic parameter of the function is in scope. On a `fn` type an element that failed to resolve fails the type. The set is part of the identity of a `fn` type: `fn() panic(A, B)` and `fn() panic(B, A)` are one type, and `fn() panic(A)` and the same type with no set are two ([Panic.md](Panic.md#the-fn-type)).

`unsafe fn(A) -> R` is the raw function pointer, a different type from the `fn` value. The raw pointer converts to the value and never back. The value type of a named function, and of a closure that captures nothing, is raw. Imported C and C++ function pointers are raw, and the `fn` parameters and result of an `ffi "c"` function are raw. `var g = f` and `var g = fn (...) {...}` infer the `fn` value and not the raw type, except that `var g = f` keeps the raw type when `f` has a calling convention.

`fn(A) @preserve_most -> R` carries a calling convention, which is part of the type. A type with a convention is always raw, since a closure cannot carry one. The value type of a named function carries the convention of the function. Conversion and deduction take a convention only to itself (SC028E, which names both), and structural conformance compares it.

### Effect qualifiers

`yield T` is the builtin library's `Yield<T>` and `async T` its `Future<T>`, so the value of a generator has the members that its library class declares (`g.next()`, `g.current()`). The qualifier itself is what makes a function a generator or `async`: a return type spelled out as `Yield<T>` is an ordinary return. An `async T` function types its `return`s against the inner `T`.

### Containers

`[T;]`, `[T]`, `{T}`, `{K: V}` and `string` are the builtin library's records `Slice<T>`, `Vector<T>`, `HashSet<T>`, `HashMap<K, V>` and `string`. Where the library does not declare the record, the use is R055E. `extend <T> [T]` is `extend <T> Vector<T>`.

`*T`, tuples, `fn` types and `[T; N]` are structural types. `[T; N]` is also the type of a C array. A `[...]` literal is a `Slice<E>`, or takes an expected `[E; N]` or `[E]` outright. The conversions between containers are specified in [ExprTyping.md](ExprTyping.md#user-conversions).

### Lane vector and mask types

There are 42 builtin types, each one canonical type of its own: 30 lane vectors `__builtin_<lane>x<N>`, with a lane of `i8 u8 i16 u16 i32 u32 i64 u64 f32 f64` and `N` times the lane width 128, 256 or 512 bits, and 12 masks `__builtin_m<W>x<N>` with `W` 8, 16, 32 or 64, one per lane width and count and shared by every lane type of that width. They are value types: copyable, with no destructor, and 16, 32 or 64 bytes.

The 42 spellings, and every name that starts `__builtin_simd_`, are reserved in every file, the builtin root included. They resolve before any scope is consulted, so they cannot be shadowed, imported, exported, qualified by a path or redeclared: a declaration with such a name is SC017E. A name of the reserved shape outside the 42 (`__builtin_f32x3`, `__builtin_f16x8`) is R021E, with a note listing the counts and lane types that exist. Nothing predeclares a short name; a program names a type with an ordinary transparent alias, and the alias and the builtin are one type. The naming lint does not fire on an alias whose name is the builtin spelling without `__builtin_`.

The query types `__builtin_simd_lane<T>` and `__builtin_simd_mask<T>` are the only `__builtin_simd_` names valid in a type position. Over a type parameter each is a type that is equal only to itself in the body, or to the type that `requires __builtin_is_same<...>()` names. At an instance where the argument is not one of the 42 types, each is an error at the use that makes the instance.

### Pointers

`unsafe *T` and `*T` are distinct types ([Ownership.md](Ownership.md#safe-pointers)).

### Array lengths and value arguments

An array length is folded during type resolution, before expressions are typed ([Eval.md](Eval.md#what-sema-folds)). A length or a value argument that does not fold is a computed value, which the backend evaluates; its identity, and when it folds after substitution, are specified in [Eval.md](Eval.md#value-arguments-and-extents). A computed value is accepted in any position, the type of a declaration included.

The alignment of a builtin type is the one the target gives the corresponding C++ type, so `u64` and `f64` are 4-byte aligned on i686 Linux. Sema's layout answers use it, so the layouts of `T?` and of ADTs agree with the backend's.

## Redeclaration merging

Redeclaration merging links the redeclarations of a function: declarations at file scope by signature, each out-of-line `fn Class::method` against the declarations in the class, and `inline` definitions.

### The signature

Two function declarations are one entity when their signatures agree:

| Component | In the signature |
|---|---|
| arity, the canonical parameter types in order, generic arity, the passing mode of each parameter, a C `...` tail | yes |
| the return type | no; a mismatch is a conflict, not an overload |
| `const` on the receiver | no for a declaration written in Kairo; yes for an imported one and for `op []`, `op ->` and the iteration form of `op in`, where a `self` and `const self` pair is two entities, chosen by the constness of the receiver |
| fixity | yes: `op l++` beside `op r++` is two functions |
| top-level `const` of a parameter | no: the `const` of the binding and a `const` at the top of the type. `f(x: const *i32)` and `f(x: *i32)` are one function; `f(*const i32)` and `f(*i32)` are two. |
| the `@copy` or `@move` marker | yes, when both declarations carry one |
| bounds | no ([Generic signatures](#generic-signatures)) |

Two constructors that both carry a marker are never merged: how many transfer constructors a class may have is a separate rule ([Ownership.md](Ownership.md#categories), SC057E).

Across the redeclarations of one function, the return type, the defaults, the linkage and the modifiers must agree. File scope permits repeated declarations. A type body does not: a repeat is R041E. Every `extend` block of one target in one file, in one module and under one `requires` condition, is one member list: a repeat across blocks is R041E at the later declaration, with a note at the earlier. Generic blocks are compared over the parameters of the first block when neither has a bound or a `requires` clause; other generic blocks are not compared. A `self` and `const self` pair of any other Kairo declaration is one entity and is an error: R041E in a type body, R039E elsewhere. `op []=` has no const pair.

A pair with distinct signatures whose parameters are all the same types on the target is R052E at the second declaration, as with `f(u64)` and `f(usize)` on a 64-bit target: the two would be one function in the target's C++ ABI. Only builtin types are compared this way (`usize` and `isize` against the fixed-width integer of the target's pointer width), and only pairs written in Kairo.

### Generic signatures

Generic signatures compare up to the names of their parameters. `fn <T impl G> g(x: T)` followed by `fn <U impl G> g(x: U) { ... }` is one function, out of line too (`fn <W> C::m`). Agreement of the return type is judged in the same way.

Bounds are not in the signature. A declaration and a definition that disagree about the bounds of a parameter, at file scope or an out-of-line method against its declaration in the class, are R061E at the later one. Only a pair with at most one body is linked: two generic definitions of one shape stay two overloads whatever their bounds (the members of a `where` group, or a pair ordered by constraints), and so do two members with no body that differ only in their bounds. Packs never align.

### `op as`

`op as` is the one operator whose return type is part of its identity: two `op as` with different result types are two entities, and R052E does not apply to them. Two with one result type are R041E. A cast selects by the exact result type, and the `op as -> T` of a generic record is compared through the source instance (`Wrap<i64> as i64`). Two `op as` requirements of an interface with different results are two requirements ([Interfaces.md](Interfaces.md#composition)).

### Defaults and `inline`

An out-of-line definition may not carry a default: R056E. The defaults of a method are those of its declaration in the class, and the definition is still linked. Redeclarations of a free function accumulate defaults.

`inline` is part of the agreement of modifiers for declarations written in Kairo (R039E). An `inline` function with no definition among its declarations in the TU is R062E: the body must be in the declaring file, which an importer needs anyway. `= default` and `= delete` count as bodies. A pure virtual method is a `virtual fn` with no body; the spelling `= virtual` is S047E, with a fix-it that removes it.

### Deferred `eval if` and `where` groups

Two functions in sibling branches of one deferred `eval if` are never paired, as one entity or as overloads: the fold keeps one of them.

Two functions with the same signature, either of which has a `where` guard, are never linked: they are members of one dispatch group. The first member in source order leads the group, and every safe function with the signature of a guarded one is a member. An `unsafe` function is never a member. Two unguarded definitions with one signature that are not generic are still linked, so a second fallback is R029E. Overload resolution treats a group as one candidate with one signature, and every call, in every TU, is bound to the lead. Generic groups are formed up to the names of their parameters ([SemanticChecks.md](SemanticChecks.md)).

## Late eval-if folding

A declaration-scope `eval if` that expansion deferred on a type fact ([Eval.md](Eval.md#deferred-conditions)) is decided after redeclaration merging and before interface composition and chain binding, so everything after it sees one branch. The taken branch takes the place of the `eval if` as in the first fold.

`sizeof` and `alignof` are answered for builtin types, pointers, arrays, plain enums and plain records of those; any other layout is SC230E, whose note points to a function-body `eval if`. `is_trivially_copyable!` and `is_trivially_destructible!` are answered from the lifecycle facts of the type ([Ownership.md](Ownership.md#lifecycle-facts)). A fact about a type parameter is SC132E: the members of a generic cannot differ per instance, and the note names the `requires`-selected partial specialization to write ([Generics.md](Generics.md#partial-selection)).

A fact about a record whose own members another deferred `eval if` still decides waits for it; this covers the record itself and one that it holds by value through a field, a base, an array element or a type argument. A name that only such branches declare waits as well. The fold repeats while a round decides something, and what still waits when a round decides nothing is SC230E. A use of a name that was bound to a discarded declaration is then bound to the surviving declaration of that name in that scope; with no survivor it is R020E. A TU that already has an error is not folded.

The value of an `eval` constant of the TU that the fold read through a type fact is checked against the value the backend computes, and a difference fails the build.

## Chain binding

Chain binding walks every member chain from left to right, from its head, and binds each step. It is the last part of type resolution. What a step such as `x.draw()` on an `x` of type `T` may bind to is exactly what the declaration of `T` promises in its bounds.

### Steps

| The base is | Step |
|---|---|
| a module | `::` looks the name up in every block of the module, with what the module re-exports; `.` is an error |
| a type | `::` is member lookup ([MemberLookup.md](MemberLookup.md)); `.` is an error |
| a value | `->`, `?.` and `?->` look through the pointer or the nullable and then do member lookup on the type; `.` on a pointer is R027E, except for `copy`; `::` is an error. `->` on a record goes through its `op ->`, repeated while the result is a record; the constness of the object picks the overload, and the pointee keeps its own constness. |
| a value of a type parameter | the bounds of the parameter ([Type parameters](#type-parameters)) |

What the head of a chain is decides the kind of its base:

| Head | Base |
|---|---|
| a parameter, a field, a variable with a written type | a value |
| a class, a struct, an enum, an interface, an alias | a type |
| `Self` in an extension | a type, the target of the extension |
| a module; an `ffi` alias | a module |
| a generic parameter | a type parameter; a value parameter of an `eval` class (`<eval C: Config>`) is a value of that class |
| a call, a variable with an inferred type, an overload set, an operator or a tuple index | left to expression typing |
| `.` or `->` on a value whose declared type is nullable | left to expression typing: whether the step reads the value depends on the nullness analysis at that use ([Nullables.md](Nullables.md#nullness-analysis)). A member that an `extend T?` declares is bound on the nullable. |

A module is searched in all of its blocks, so a name declared in the second `module Util { }` block is found through `Util::`. A type head with explicit arguments, as in `Box<i32>::make()`, is the instance. A dependent record is still searched by name, so `self.x` in `class <T> Foo` binds to the field.

A step that finds one declaration is bound to it. A step that finds only functions is bound to the overload set. Distinct entities under one name that are not all functions are an ambiguity (R028E). The other errors of a step are a name that is no member (R025E), the wrong separator (R027E), and a member of an unconstrained parameter (R051E).

### C++ templates over Kairo parameters

A `::` step on an instance of an imported record whose arguments are dependent, as in `cxx::std::is_trivially_destructible<T>::value`, is a dependent qualified name in C++: its members may come from a base, or from a partial specialization that the template itself does not show. A name that the template declares is bound. One that it lacks is left unbound, and the backend resolves it per instance. In an `eval if` such a name is read as a compile-time value. The form with concrete arguments, `<i32>`, is bound through the instance.

### Type parameters

A step on a value of a bare type parameter follows the regime of the parameter's declaration ([Generics.md](Generics.md#body-regimes); [Pipeline.md](Pipeline.md#invariants), invariant 17). An opaque `<T>` has no members and no `::`: a step on it is R051E at the definition. A bounded `<T impl I>` is searched in `I` and in what `I` derives, united across the bounds, and the step is bound to the requirement; a `derives B` bound exposes the members of `B` likewise. The check is at the definition: the error is on the generic and not on an instantiation.

A dependent composite, such as `*T`, `[T]` or `Foo<T>::Inner`, has no scope to look into under either regime.

### `eval if T impl I`

In a function body, the backend decides an `eval if T impl I` per instance and discards the other branch. In the taken branch `I` is a bound of `T` for the steps that chain binding binds, `T::f(...)` and `T::Assoc`: the step is bound to the requirement of `I`. Only `&&` conjuncts narrow, and only an `impl` over a generic parameter ([Eval.md](Eval.md#eval-for)); the `else` branch sees the declared bounds. A step on a value with the written type `T`, such as `x.f()`, is narrowed as well. A step on a value whose type is inferred, and operators, do not see the narrowing.

Operators, conversions, f-string holes and patterns on a bounded parameter follow the bounded rule as well ([ExprTyping.md](ExprTyping.md)).
