# Expression typing

Expression typing gives every expression in a TU its type and value category, resolves every call and user operator to one declaration, and checks every implicit conversion. Its place in the order of phases is in [Pipeline.md](Pipeline.md#compilation-phases), and the invariants it keeps are in [Pipeline.md](Pipeline.md#invariants).

Overload resolution, inference and checking are one system: choosing an overload needs the types of the arguments, typing the call needs the overload, and a type mismatch is what remains when no conversion exists.

## Expression typing

### Terminal states

Every expression ends in one of these states:

| State | Meaning |
|---|---|
| typed | it has a type |
| reported | an error was reported for it, and nothing further is checked on it |
| unknown | its type cannot be named yet: it is dependent, foreign, or left to a later step. Checks on it are skipped. |
| type-denoting or module-denoting | it names a type or a module; only a callee or the head of an initializer may be one |
| callable | it names a function or an overload set; it is legal only as a callee ([Chains](#chains)) |

A use of a declaration whose type failed to infer is reported, not unknown: the declaration, its written type, or the initializer or expression body it is inferred from is reported. The binders of a reported value are reported unless they write a type.

An expression that ends in none of these states is a compiler defect: I011W is reported at it, and then the internal error I003E.

An expression is unknown only when its type cannot be named. A dependent type that can be named is a type: in a generic body `Cell<T>{ x: v, n: 0 }` has the type `Cell<T>`. Its fields are looked up on the declaration of `Cell`, each value is typed against the field read through the arguments of the head, and convertibility is left to the instance when either side is dependent. The call form is treated in the same way: `Box<T>(p)` in a generic body has the type `Box<T>`, and its constructor is chosen as [Deferred constructor calls](#deferred-constructor-calls) describes. Unknown is reserved for a head with no record behind it, such as `T::Inner` on an unbounded `T`.

An expected type flows into an expression only where the expression uses it: a literal, `null`, an aggregate, named or anonymous initializer, and a closure.

### Literals

The language rules for literal inference are in the language reference (primitives, "Literal inference").

- A literal is untyped until it is assigned. The expected type is tried first, and the fit is checked at the literal. With none, an integer is `i32`, then `i64`, then `i128`, and is then too large without a suffix. A leading `-` is part of the fit.
- A suffixed literal is typed from its suffix: `iN` and `uN`, `usize` and `isize`, `fN` and `bf16`. A float suffix on an integer body, as in `5f32`, makes that float. Any other suffix is SC074E.
- Against a parameter, an untyped literal ranks Exact for any type it fits: it takes the type and is not converted. Non-negative builtin integer arithmetic over untyped literals, as in `ArenaAllocator(256 * 1024)`, ranks as one literal of the folded value.
- A byte string literal has the type `[const u8;]` whatever is expected, and no C string parameter takes it. In an eval context it is SC116E.

A range literal `a..b` whose bounds are integer literals takes its element type from the expected type: `v.drain(0..2)` is a `Range<usize>` because the parameter is one. `a..` and `..b` are accepted where a `RangeFrom` or a `RangeTo` is expected. A bound that has a type of its own decides the type of the range.

### List literals

A `[...]` literal takes its type from its target, as a scalar literal does: `[T; N]`, where the count must match, a slice `[T;]`, or a vector `[T]`. With no container target it is a `[T; N]` over the join of its elements. An empty literal with no target is an error, as `null` is.

In argument position a list literal is ranked by its shape and typed after the overload is selected. Against `[T; N]` with a matching count it ranks as its worst element does. Against a slice and against a vector it is Converted, and the two are unordered, so those two overloads alone are ambiguous. Against a dependent parameter the elements are joined, and the literal is an array, a slice or a vector by the shape of the parameter.

A slice-typed literal that is returned or yielded, used as an expression body, as the right side of `=`, as a field default or a parameter default, or as the value of a slice-typed field in an initializer is a lifetime error (SC082E): those positions have no scope that the backing array could live in.

`[T;]` to `[T]` is not implicit, because it allocates. `s as [T]` on a `[T;]` or a `[const T;]` is the slice's own `op as`, which makes a new vector that holds a copy of each element; its `requires T impl Copyable` is checked at the cast (SC153E). A cast to a vector of other elements is SC027E.

`[T; N]` is a C array. It is not copied (an array is initialized only from a list literal), not assigned, not passed by value (write `const` or `@inout`, or take a slice) and not returned (return a `[T]`, or fill an `@inout` parameter). It may be a local, a field, a literal, a `const` or `@inout` parameter, and what a slice views. Its members are those of its slice view ([MemberLookup.md](MemberLookup.md#fixed-array-members)).

### Dotted variants and variant construction

`.V` and `.V { .. }` take their enum from the expected type, as a `.V` pattern takes it from the scrutinee; a reference, constness and a nullable are looked through. With no expected type, with one that is not an enum, or with an enum that has no variant `V`, the form is SC123E. Against a bare generic parameter it is unknown, with no diagnostic. In argument position `.V` is deferred as a literal is: it is Exact against a parameter whose enum has that variant and matches nothing otherwise. A dependent parameter deduces nothing from it, so `f(.A)` against `fn <T> f(x: T)` has no viable candidate.

A variant construction is checked field by field: every field of the payload must be given exactly once. A variant of an ADT with no payload that is named as a value, as in `Opt::None`, is a construction too.

### Calls

| Callee | Meaning |
|---|---|
| a name | a function, an overload set, a type (a constructor call) or a `fn` value |
| a chain | a method or a set with the receiver of the chain, a type (a constructor call) or a `fn` value |
| anything else | must be a `fn` value |

A type with no constructor, called with no arguments, is default-constructed. Arguments are typed before resolution, except the deferred ones (untyped literals, list literals, `.V`), which are ranked by shape and typed afterwards. The type of the call is the declared return type; `-> !` never returns; the return type of an expression-bodied function with no annotation is inferred on demand.

The callee of an allocation attribute ([NameResolution.md](NameResolution.md#allocation-attributes)) is an overload set of the library function, chosen by the type of the operand. Its diagnostics name the attribute as written, such as `@alloc`.

An unqualified call gets argument-dependent lookup over its arguments ([MemberLookup.md](MemberLookup.md#argument-dependent-lookup)), unless ordinary lookup found a method.

Constructing an abstract class, one with a pure virtual method that it and its bases leave without an override, is SC249E at the construction, with the note SC249N at the method. A pointer to one is allowed.

The default parameters of a closure belong to the binding and not to its `fn` type. A call through a local that is initialized with a closure literal takes the defaults of the literal for the trailing arguments it omits; a `fn` value carries none. Only literal defaults are taken. The defaults apply only while the variable cannot hold another function: it is `const`, or nothing in its function assigns it, takes its address or captures it by pointer. A global that is not `const` never qualifies. Otherwise the short call is SC099E.

### Operators

Builtin operators on primitives follow the language reference (conversion lattice, section 6): `u32 + i32` is an error, a shift types its right operand on its own, and a compound assignment converts only its right operand.

Members and free functions are ranked together, so a tie between them is ambiguous.

Derived comparisons: `!=` comes from `op ==`; `<`, `<=`, `>` and `>=` come from `op <=>`; and `==` and `!=` come from `op <=>` when no `op ==` answers, which is a Kairo rule and is never applied to an imported record. A comparison declared beside an `op <=>` wins every use and is warned about as shadowing the derived one (SC202W).

`==` and `!=` on two values of one ADT enum with no `op ==` compare variants and not payloads. A nullable ADT operand keeps builtin equality, and two instances of one generic enum have no `==`.

An operand that takes its type from context (an untyped scalar literal, `null` or `&null`, a list literal, `.V`) takes the type of the other operand, on either side, so `1 + b`, `[1, 2] == a` and `.North == d` work as their mirrors do. Only the order of typing changes; evaluation stays left to right. The result of a shift has the type of its left operand, so a literal left operand takes the expected type, and otherwise the type of an integer count: `1 << 4u8` is a `u8` shift. Two such operands keep their defaults: `1 << 4` is an `i32`, and `.A == .B` is SC123E. `in` is not covered.

### Operators on builtin records

`[T]`, `{T}`, `{K: V}`, `[T;]` and `string` are records of the builtin library ([TypeResolution.md](TypeResolution.md#containers)), and every operator on one resolves as on any user type: its own members and those of its extensions, bounds, and generic instances.

### Checked parameters

A value of a bare type parameter with no `derives` bound follows the bounded rule; the table per construct is in [Generics.md](Generics.md#body-regimes). An operator (binary, unary, compound, `^^`, and the derived `!=`, relational operators and `a + b`), `===`, `as T` and an f-string hole bind only to the requirements of the bounds. With none, the use is R051E for an unbounded parameter and R025E for bounds that do not declare it, at the definition and never deferred.

The f-string hole is the exception: with no bound that grants a string it is deferred, and an instance whose value has no formatter fails at that instance ([FormatStrings.md](FormatStrings.md)).

A checked parameter is never nullable, and a pattern on it other than a binder or `_` is an error. An element of a pack (the binding of `for x in xs` over `...xs: T`) has the type of the pack and is the same checked parameter, held to the bounds that every element meets. A generic ADT at dependent arguments, `Rep<T>`, is matched against the variants of `Rep`.

The operators on a `derives`-bounded parameter follow the same rule over the interface bounds and then the bases: a base that declares the operator, or one that the derivations build from, binds it as an ordinary member, and an operator that no bound declares is R025E at the definition. The free operators of a base are not consulted (SC063E). The conversions, f-string holes and patterns of such a parameter read only the interface bounds, and otherwise defer.

### Control expressions

- `if`, `match` and `try` as expressions join their arms ([The implicit sequence](#the-implicit-sequence)), and every arm must convert to the join.
- A closure has its `fn` type. Its parameters must be annotated; the return type is declared or inferred.
- `a..b` is a `Range` of its element type; `await` on a `Future<T>` is a `T`; `spawn` and `thread` give a `Future<T>`; `sizeof` and `alignof` are `usize`.
- `typeof x` denotes a type. As a value it is SC271E. `var x: typeof x` is SC043E. A `typeof` type that is not the whole declared type of a variable (nested, or in a parameter, a return, a field or a cast) is SC270E.
- `unsafe e` is an unsafe context for `e`. `x.finally()` has the type `void`; a receiver that is not a plain name is SC305E, and arguments are SC382E ([Ownership.md](Ownership.md#destruction-and-freeing)). `@cxx::delete p` needs a pointer.
- `({ s...; e })` types its statements in order and then `e` against the expected type. The result is a temporary of the type of `e`, with top-level constness dropped; a fixed array is an error.
- A named initializer looks its fields up by name in the record and types each value against the type of the field, read through the receiver. An anonymous initializer needs an expected record type.

### Statements

- A `return` with no value in a function that returns a value, with a value in a `void` function, or at all in a `-> !` function, is an error.
- `var x = e` gives `x` the type of `e`. `var x` with neither a type nor an initializer is an error, and so is a `void` initializer.
- Conditions and guards must be `bool`.
- `for x in xs` takes its element from the `op in` of the container, the `char` of a string or the argument of a `Range`. Destructuring is by position or by field name.
- `yield e` is typed against the `yield T` of the function.
- A parameter default is typed against its parameter. It may not refer to another parameter or to `self` (SC106E), and it may not be a slice literal (SC082E).
- An enum discriminant is typed against the underlying type, `u32` when none is written, with the variants of the enum reading as that integer, and is then evaluated exactly. `~x` is taken in the type of `x`, so `~0` is all ones. A variant without a discriminant is the previous value plus one, and the first is 0; the value of an ADT variant is its position. Only variants above the one being defined may be read. A discriminant that does not evaluate or does not fit is SC128E (a literal that is too large for the underlying type is SC075E), and a value that repeats one above it is SC130E. ADTs and imported C++ enums are not checked.

## Conversions

The conversion classes (I, W, E, U, X), the primitive rule set and the binary operator table are in the language reference (conversion lattice, sections 1 to 6; primitives, "Implicit Conversions"). This section states the implicit relation.

### Boundary rules

Two rules apply only to the arguments of imported callees. Kairo signatures, assignments and joins never see them.

The C string literal rule ranks Exact. A plain string literal, not an f-string, not a byte string and not parenthesized, passed to an imported callee at a parameter that is a pointer of either kind to `const c_char` or `const u8`, or a C++ `const T&` or `T&&` whose `T` is one, binds as a C string, so a candidate that is not generic beats a template deduced from the literal's `string`. A C `...` tail takes a literal in the same way; any other `string` there is SC245E, with a `.c_str()` fix-it. A `string` that is not a literal at a C string parameter gets the same fix-it on its note.

## Overload resolution

### Viability

A candidate is viable when:

Defaults are looked up across all the redeclarations of the function. An imported C++ callee can omit only trailing defaults; a named argument that fills a parameter after an unfilled defaulted one is SC107E.

A forward declaration and its definition are one candidate. Specializations are not candidates ([Generics.md](Generics.md#function-specializations)).

A pack of one type ranks each argument against its element. A type pack deduces one element per argument, by value. The pattern of an imported pack through a reference deduces in the same way: `Args&&...` and `const Ts&...` take any argument, and `Ts&...` only an lvalue. An imported template parameter with a C++ default is not required of deduction: the backend fills it.

### Receiver seeding

The parameters of a member can be bound from the receiver before any argument is ranked. Once they are, a dependent parameter ranks as its substituted type, so a literal takes that type and an argument converts to it, and an extension whose parameters are still unbound is not viable.

- An extension member: the target of the extension is unified with the receiver, so `extend <T> Vec<Box<T>>` binds what it names, and a receiver that it does not match makes the candidate not viable.
- A member of a generic record reached through a concrete instance: on `Opt<i32>`, `fn Opt(self, v: T)` takes an `i32` and never deduces `T` from the call. Members that a generic base declares are read at the instance of the base.
- A qualified requirement call, `Container<i32>::get(b, 0)`, is seeded from its qualifier. A call through a bound, `c.get(1)` with `C impl PW<i32>`, is seeded from the first interface bound of the receiver's parameter that declares the requirement, so `-> Wrap<V>` reads `Wrap<i32>`.

### Deduction

Deduction is a structural unification of the type of the parameter against the type of the argument. Conflicting bindings fail, and there is no search for a common type. At the top level, for a parameter that is not dependent, unification may succeed through the implicit relation, as Converted; inside a structure it is exact or nothing. A defaulted type parameter of an imported function template that no argument deduced is bound to its default.

### Imported function templates

An imported function template that Kairo found viable is deduced again by the backend, so substitution failure removes it as in C++: `enable_if` on a defaulted parameter, on the return type or on a parameter, `decltype` and `void_t` expressions, and requires-clauses.

- Only a substitution failure removes a candidate; a deduction mismatch keeps Kairo's verdict. The reason given is the backend's.
- A removal that read a Kairo record, of which the backend sees the layout and no methods, is soft: the candidate stays viable and loses any tie to one that the backend kept.
- Kairo candidates in the set are not touched, and ranking among the survivors is unchanged.
- An argument that is still dependent defers the verdict.
- An imported template is called with the generic arguments that the call wrote, and the backend deduces the rest.

