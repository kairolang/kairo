# Type resolution

Document identifier: KS-TYP-0005  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: TYPERES  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Subject and related pages

This page covers the part of Sema that resolves types. That part is type resolution itself, the merging of function redeclarations, the late fold of `eval if`, and the binding of member chains. Interface composition runs with them, and KS-GEN-0003 1.0-w01 3.2 specifies it. KS-TLC-0009 1.0-w01 3.2 gives their place in the order of phases.

## 3 Requirements

### 3.1 Type resolution

#### 3.1.1 The result of type resolution

TYPERES-1 Type resolution gives every written type a canonical type, or marks the type as already reported.

#### 3.1.2 Aliases, lookup and other TUs

TYPERES-2 An alias expands on demand.

TYPERES-3 A cycle of aliases, such as `type A = B; type B = A`, is one error, `R035E`, with every link of the cycle as a note.

TYPERES-4 A type resolves from what another translation unit records for its own declarations. Type resolution never resolves a node of another translation unit, as PIPELINE-59 states.

TYPERES-5 Unqualified lookup of a type head uses the imports of the translation unit in which the lookup starts, as PIPELINE-45 states.

KS-TLC-0009 1.0-w01 3.4 lists these invariants.

TYPERES-6 The option `--cmax-type-alias-depth`, with the default 64, limits the depth of an alias chain. Going past this limit is `R036E`.

TYPERES-7 The option `--cmax-scope-depth` limits the nesting of alias expansion. Going past this limit is `R036E`.

TYPERES-8 An alias shall not be more visible than what it names.

TYPERES-9 An alias that is more visible than what it names is `R050E`, at the declaration of the alias.

#### 3.1.3 Declaration scope

TYPERES-10 The types of a declaration resolve in the lexical scope of the declaration, and never in the scope of the place that asked for them.

TYPERES-11 The order of demand can change when a type is resolved. It never changes what the type resolves to.

EXAMPLE: In `class <T> Box { type Elem = T }`, `Elem` sees the `T` of `Box` however `Elem` is first reached.

#### 3.1.4 What is resolved

TYPERES-12 Each written form of a type resolves as table 1 lists in 3.1.4.

TABLE 1. Resolution of each written form

| Written | Resolution |
|---|---|
| a builtin type | by its keyword, before any lookup |
| `self` or `Self` in type position | the self type of the innermost type scope (see 3.1.6) |
| a head | a lookup in the order of TYPERES-14 |
| a `::` segment | a step into a scope, as TYPERES-15 states |
| a generic parameter | the parameter of its declaration |
| an alias | its target, as TYPERES-20 states for a generic alias |
| a nominal type | its arguments, then a specialization, as TYPERES-21 states |
| a qualifier | the qualified type, as TYPERES-23 states |
| the receiver | `self` has the type of the enclosing record |
| the underlying type of an enum | a builtin integer |
| the target of an `extend` | resolved first, and a record target becomes `Self` |

TYPERES-13 The form `Self::Inner` is a head, and `Self<T>` is an error.

TYPERES-14 A head is looked up in this order:

a. The generic parameters in scope.

b. The local types.

c. The enclosing scopes and the imports of the file.


KS-SYN-0004 1.0-w01 3.3.5 states the lookup in an out-of-line body of an imported member.

TYPERES-15 A `::` segment is a step into the scope of the declaration before it. An alias before the segment is expanded first.

TYPERES-16 When a `::` segment finds no member in a class, the lookup searches the bases of the class, both Kairo bases and imported bases.

EXAMPLE: The path `Der::Inner` names `Base::Inner` at any depth, and `GDer<i32>::Elem` reads `GBase<T>::Elem` at `i32`.

TYPERES-17 A use of a member type through a derived class can stand before that class in the source.

TYPERES-18 When two bases declare the name of a `::` segment as different types, the use is `R028E`, with a note at each base.

TYPERES-19 Access through the base of TYPERES-16 is checked separately, with `SC242E`.

TYPERES-20 A generic alias checks its arity and substitutes its arguments into its target.

EXAMPLE: With `type <T> Mat = [[T]]`, the type `Mat<i32>` is `[[i32]]`.

TYPERES-21 A nominal type resolves in this order:

a. Its arity.

b. Its arguments, by position and by name.

c. Its default arguments, resolved in the scope of the primary.

d. The lookup of a specialization.


TYPERES-22 A default that names earlier parameters gets the arguments of those parameters.

EXAMPLE: With `<K, V = K>`, the type `Pair<i32>` is `Pair<i32, i32>`.

TYPERES-23 A written `const` or `volatile` qualifies the type. On a reference it qualifies the referee.

TYPERES-24 The type of `self` is const for `const self`.

TYPERES-25 The underlying type of an enum shall be a builtin integer. Any other type is `R046E`.

TYPERES-26 For an ADT enum, a tag type that cannot count the variants is `R067E`.

#### 3.1.5 Dependent chains

TYPERES-27 The forms `Foo<T>::Inner`, and `T::Item` on a `T` bounded by `derives`, are marked dependent and are resolved no further. PIPELINE-55 states this rule (see KS-TLC-0009 1.0-w01 3.4).

TYPERES-28 The form `T::Item` on a `T` bounded by an interface resolves through the bound. It resolves at the definition and never per instance.

KS-GEN-0003 1.0-w01 3.3 specifies associated types.

TYPERES-29 The form `Foo<Args>::Inner` with concrete arguments is not dependent. It steps into the instance, except in one of these cases:

a. A specialization of the generic hides the name.

b. An imported instance cannot be filled.


TYPERES-30 An imported class template that is the head of a path with no arguments is `R032E` when one of its parameters has no default.

#### 3.1.6 Self

TYPERES-31 The self type of the body of a record is the record over its own parameters.

TYPERES-32 The self type of an extension is the target of the extension.

EXAMPLE: Inside `extend <T> Wrap<Box<T>>`, `self` is a `Wrap<Box<T>>` over the `T` of the extension. The call `Self::make()` there sees the same type.

TYPERES-33 The type `Self` inside `extend i32` is `i32`, and `Self::X` there is `R026E`.

#### 3.1.7 Function types

TYPERES-34 The declared panic set of a function consists of written types. They resolve in the scope of the declaration, together with the parameters of the function. A generic parameter of the function is therefore in scope.

TYPERES-35 On a `fn` type, an element of the panic set that failed to resolve fails the type.

TYPERES-36 The panic set is part of the identity of a `fn` type, and the order of its elements is not.

EXAMPLE: The types `fn() panic(A, B)` and `fn() panic(B, A)` are one type. The type `fn() panic(A)` and the same type with no set are two types.

KS-ERR-0001 1.0-w01 3.2.4 specifies the panic set of a `fn` type.

TYPERES-37 The type `unsafe fn(A) -> R` is the raw function pointer, and it is a different type from the `fn` value.

TYPERES-38 The raw function pointer converts to the `fn` value, and the `fn` value never converts to the raw function pointer.

TYPERES-39 The type of each of these is the raw function pointer:

a. The value of a named function.

b. The value of a closure that captures nothing.

c. An imported C or C++ function pointer.

d. A `fn` parameter or a `fn` result of an `ffi "c"` function.


TYPERES-40 The declarations `var g = f` and `var g = fn (...) {...}` infer the `fn` value and not the raw type, except where TYPERES-41 keeps the raw type.

TYPERES-41 The declaration `var g = f` keeps the raw type when `f` has a calling convention.

TYPERES-42 The calling convention in `fn(A) @preserve_most -> R` is part of the type.

TYPERES-43 A `fn` type with a calling convention is always raw.

RATIONALE: A closure cannot carry a calling convention.

TYPERES-44 The type of the value of a named function carries the calling convention of the function.

TYPERES-45 Conversion and deduction take a calling convention only to itself. A mismatch is `SC028E`, which names both conventions.

TYPERES-46 Structural conformance compares the calling convention.

#### 3.1.8 Effect qualifiers

TYPERES-47 The type `yield T` is `Yield<T>` of the builtin library, and `async T` is `Future<T>` of the builtin library.

The value of a generator therefore has the members that its library class declares, such as `g.next()` and `g.current()`.

TYPERES-48 The qualifier itself makes a function a generator or `async`. A return type that is written out as `Yield<T>` is an ordinary return type.

TYPERES-49 An `async T` function types each of its `return` statements against the inner `T`.

#### 3.1.9 Containers

TYPERES-50 The container types and `string` are records of the builtin library, as follows:

a. `[T;]` is `Slice<T>`.

b. `[T]` is `Vector<T>`.

c. `{T}` is `HashSet<T>`.

d. `{K: V}` is `HashMap<K, V>`.

e. `string` is the record of the same name.


TYPERES-51 A use of one of these types is `R055E` where the library does not declare its record.

TYPERES-52 The form `extend <T> [T]` is `extend <T> Vector<T>`.

TYPERES-53 The types `*T` and `[T; N]`, tuples and `fn` types are structural types.

TYPERES-54 The type `[T; N]` is also the type of a C array.

TYPERES-55 An array with a run-time length has a type of its own, as KS-TYP-0003 1.0-w01 3.1.2 states.

TYPERES-56 A `[...]` literal is a `Slice<E>`, or takes an expected `[E; N]` or `[E]` outright.

KS-TYP-0001 1.0-w01 3.2.6 specifies the conversions between containers.

#### 3.1.10 Lane vector and mask types

TYPERES-57 There are 42 builtin lane types, each one canonical type of its own. They are 30 lane vectors and 12 masks.

TYPERES-58 A lane vector is written `__builtin_<lane>x<N>`. The lane is one of `i8`, `u8`, `i16`, `u16`, `i32`, `u32`, `i64`, `u64`, `f32` and `f64`. The count `N` times the width of the lane is 128, 256 or 512 bits.

TYPERES-59 A mask is written `__builtin_m<W>x<N>`, where `W` is 8, 16, 32 or 64 bits. There is one mask for each lane width and count, and every lane type of that width shares the mask.

TYPERES-60 The lane vectors and masks are value types. They are copyable, have no destructor, and have a size of 16, 32 or 64 bytes.

TYPERES-61 The 42 spellings, and every name that starts with `__builtin_simd_`, are reserved in every file, also in the builtin root.

TYPERES-62 The reserved spellings resolve before any scope is consulted. They therefore cannot be shadowed, imported, exported, qualified by a path or redeclared.

TYPERES-63 A declaration with a reserved lane name is `SC402E`.

TYPERES-64 A name of the reserved shape that is not one of the 42, such as `__builtin_f32x3` or `__builtin_f16x8`, is `R021E`. A note lists the counts and lane types that exist.

TYPERES-65 Nothing predeclares a short name for a lane type. A program names a lane type with an ordinary transparent alias, and the alias and the builtin type are one type.

TYPERES-66 The naming lint does not fire on an alias whose name is the builtin spelling without `__builtin_`.

TYPERES-67 The query types `__builtin_simd_lane<T>` and `__builtin_simd_mask<T>` are the only `__builtin_simd_` names that are valid in a type position.

TYPERES-68 Over a type parameter, a query type is equal in the body only to itself, or to the type that `requires __builtin_is_same<...>()` names.

TYPERES-69 A query type whose argument at an instance is not one of the 42 types is an error at the use that makes the instance.

#### 3.1.11 Pointers

TYPERES-70 The types `unsafe *T` and `*T` are distinct types.

KS-MEM-0002 1.0-w01 3.3 specifies safe pointers.

#### 3.1.12 Array lengths and value arguments

TYPERES-71 An array length is folded during type resolution, before expressions are typed.

KS-SYN-0002 1.0-w01 3.1.2 states what is folded.

TYPERES-72 A length or a value argument that does not fold is a computed value, which the backend evaluates.

KS-SYN-0002 1.0-w01 3.1.6 specifies the identity of a computed value, and when it folds after substitution.

TYPERES-73 A computed value of TYPERES-72 is accepted in any position, also in the type of a declaration.

TYPERES-74 In the type of a variable or a parameter, a length that is a run-time value makes the array runtime-sized. Expression typing types that length.

KS-TYP-0003 1.0-w01 3.1.1 states when an array is runtime-sized.

#### 3.1.13 Alignment and layout

TYPERES-75 The alignment of a builtin type is the alignment that the target gives to the corresponding C++ type.

EXAMPLE: The types `u64` and `f64` are 4-byte aligned on i686 Linux.

TYPERES-76 The layout answers of Sema use the alignment of TYPERES-75, so the layouts of `T?` and of ADT enums agree with those of the backend.

KS-TYP-0007 1.0-w01 3.2 specifies the types of size 0. KS-TYP-0007 1.0-w01 3.3 specifies the layout of a record that holds one.

### 3.2 Redeclaration merging

#### 3.2.1 What redeclaration merging links

TYPERES-77 Redeclaration merging links the redeclarations of a function. It links these:

a. Declarations at file scope, by signature.

b. Each out-of-line `fn Class::method`, against the declarations in the class.

c. `inline` definitions.

#### 3.2.2 The signature

TYPERES-78 Two function declarations are one entity when their signatures agree.

TYPERES-79 Table 2 in 3.2.2 lists which components are in the signature.

TABLE 2. Components of the signature

| Component | In the signature |
|---|---|
| arity | yes |
| the canonical parameter types, in order | yes |
| generic arity | yes |
| the passing mode of each parameter | yes |
| a C `...` tail | yes |
| the return type | no: a mismatch is a conflict and not an overload |
| `const` on the receiver of a declaration written in Kairo | no, except for the operators of TYPERES-80 |
| `const` on the receiver of an imported declaration | yes |
| fixity | yes: `op l++` beside `op r++` is two functions |
| top-level `const` of a parameter | no, as TYPERES-82 states |
| the `@copy` or `@move` marker | yes, when both declarations carry one |
| bounds | no (see 3.2.4) |

TYPERES-80 `const` on the receiver is in the signature of `op []`, of `op ->` and of the iteration form of `op in`.

TYPERES-81 Where `const` on the receiver is in the signature, a `self` and `const self` pair is two entities. The constness of the receiver chooses between them.

TYPERES-82 The `const` of the binding of a parameter, and a `const` at the top of the type of a parameter, are not in the signature.

EXAMPLE: The declarations `f(x: const *i32)` and `f(x: *i32)` are one function. The declarations `f(*const i32)` and `f(*i32)` are two functions.

TYPERES-83 Two constructors that both carry a `@copy` or `@move` marker are never merged. A separate rule, `SC057E`, limits how many transfer constructors a class can have.

KS-MEM-0002 1.0-w01 3.1.3 states the rule of `SC057E`.

TYPERES-84 The redeclarations of one function shall agree in their return type, their linkage and their modifiers, `const`, `volatile` and visibility included. A definition that writes no visibility or no linkage takes that of its declaration. At most one of them gives a parameter its default: a second default is `R040E`.

TYPERES-85 File scope permits repeated declarations of a function. A type body does not, and a repeat there is `R041E`.

TYPERES-86 All `extend` blocks of one target in one file, in one module and under one `requires` condition, are one member list. A repeat across these blocks is `R041E` at the later declaration, with a note at the earlier one.

TYPERES-87 Generic `extend` blocks are compared over the parameters of the first block when neither block has a bound or a `requires` clause. Other generic blocks are not compared.

TYPERES-88 A `self` and `const self` pair of a Kairo declaration, other than the operators of TYPERES-80, is one entity and is an error. The error is `R041E` in a type body and `R039E` elsewhere.

TYPERES-89 The operator `op []=` has no const pair.

#### 3.2.3 Distinct signatures with the same types on the target

TYPERES-90 Two declarations with distinct signatures whose parameters all have the same types on the target are `R052E` at the second declaration. The two would be one function in the C++ ABI of the target.

EXAMPLE: The declarations `f(u64)` and `f(usize)` collide on a 64-bit target.

TYPERES-91 Only builtin types are compared this way. `usize` and `isize` are compared against the fixed-width integer that has the pointer width of the target.

TYPERES-92 Only pairs that are written in Kairo are compared this way.

#### 3.2.4 Generic signatures

TYPERES-93 Generic signatures compare up to the names of their parameters, also out of line, as in `fn <W> C::m`.

EXAMPLE: The declaration `fn <T impl G> g(x: T)` followed by `fn <U impl G> g(x: U) { ... }` is one function.

TYPERES-94 Agreement of the return types of generic signatures is judged up to the names of their parameters as well.

TYPERES-95 Bounds are not in the signature.

TYPERES-96 A declaration and a definition that disagree about the bounds of a parameter are `R061E` at the later one. This holds at file scope, and for an out-of-line method against its declaration in the class.

TYPERES-97 Only a pair of generic declarations with at most one body is linked. Two generic definitions of one shape stay two overloads whatever their bounds.

EXAMPLE: The members of a `where` group stay two overloads, and so does a pair that constraints order.

TYPERES-98 Two members with no body that differ only in their bounds stay two overloads.

TYPERES-99 Packs never align.

#### 3.2.5 Operator op as

TYPERES-100 The operator `op as` is the one operator whose return type is part of its identity. Two `op as` with different result types are two entities, and `R052E` does not apply to them.

TYPERES-101 Two `op as` with one result type are `R041E`.

TYPERES-102 A cast selects an `op as` by the exact result type.

TYPERES-103 The `op as -> T` of a generic record is compared through the source instance, as in `Wrap<i64> as i64`.

TYPERES-104 Two `op as` requirements of an interface with different results are two requirements.

KS-GEN-0003 1.0-w01 3.2.3 specifies the composition of requirements.

#### 3.2.6 Defaults and inline

TYPERES-105 An out-of-line definition shall not carry a default.

TYPERES-106 A default on an out-of-line definition is `R056E`. The defaults of the method are those of its declaration in the class, and the definition is still linked.

TYPERES-107 Redeclarations of a free function accumulate defaults.

TYPERES-108 For declarations written in Kairo, `inline` is part of the agreement of modifiers, and a disagreement is `R039E`.

TYPERES-109 The body of an `inline` function shall be in the declaring file.

TYPERES-110 An `inline` function with no definition among its declarations in the translation unit is `R062E`.

RATIONALE: An importer of an `inline` function needs its body.

TYPERES-111 For `R062E`, `= default` and `= delete` count as bodies.

TYPERES-112 A pure virtual method is a `virtual fn` with no body. The spelling `= virtual` is `S047E`, with a fix-it that removes it.

#### 3.2.7 Deferred eval if and where groups

TYPERES-113 Two functions in sibling branches of one deferred `eval if` are never paired, either as one entity or as overloads. The fold keeps one of them.

TYPERES-114 Two functions with the same signature are never linked when at least one of them has a `where` guard. They are members of one dispatch group.

TYPERES-115 The first member in source order leads a dispatch group. Every safe function with the signature of a guarded function is a member.

TYPERES-116 An `unsafe` function is never a member of a dispatch group.

TYPERES-117 Two unguarded definitions with one signature that are not generic are still linked. A second fallback in a dispatch group is therefore `R029E`.

TYPERES-118 Overload resolution treats a dispatch group as one candidate with one signature. Every call, in every translation unit, is bound to the lead.

TYPERES-119 Generic dispatch groups are formed up to the names of their parameters.

KS-TLC-0013 1.0-w01 3.1.22 specifies the checks of `where` groups.

### 3.3 Late eval if folding

KS-SYN-0002 1.0-w01 3.2.3 states when expansion defers an `eval if` on a type fact.

TYPERES-120 A deferred `eval if` at declaration scope is decided after redeclaration merging, and before interface composition and chain binding. Everything after it sees one branch.

TYPERES-121 The taken branch takes the place of the `eval if`, as in the first fold.

TYPERES-122 The late fold answers `sizeof` and `alignof` for these types:

a. Builtin types.

b. Pointers.

c. Arrays.

d. Plain enums.

e. Plain records of these types.


TYPERES-123 In the late fold, any other layout is `SC230E`. Its note points to an `eval if` in a function body.

TYPERES-124 The late fold answers `is_trivially_copyable!` and `is_trivially_destructible!` from the lifecycle facts of the type.

KS-MEM-0002 1.0-w01 3.1.1 specifies the lifecycle facts.

TYPERES-125 In the late fold, a fact about a type parameter is `SC132E`. The note names the `requires`-selected partial specialization to write.

RATIONALE: The members of a generic cannot differ per instance. KS-GEN-0002 1.0-w01 3.2.5 specifies the selection of a partial specialization.

TYPERES-126 The late fold of a condition waits when the condition reads one of these:

a. A fact about a record whose own members another deferred `eval if` still decides.

b. A fact about a record that holds such a record by value.

c. A name that only the branches of an undecided `eval if` declare.


TYPERES-127 A record holds another record by value through a field, a base, an array element or a type argument.

TYPERES-128 The late fold repeats while a round decides something. A condition that still waits when a round decides nothing is `SC230E`.

TYPERES-129 After the late fold, a use that was bound to a discarded declaration is bound again. It is bound to the surviving declaration of that name in that scope. With no surviving declaration, the use is `R020E`.

TYPERES-130 A translation unit that already has an error is not folded.

TYPERES-131 The value of an `eval` constant that the late fold read through a type fact is checked against the value that the backend computes. The constant is one of the translation unit. A difference fails the build.

### 3.4 Chain binding

#### 3.4.1 Binding of a member chain

TYPERES-132 Chain binding goes over every member chain from left to right, from its head, and binds each step.

TYPERES-133 Chain binding is the last part of type resolution.

TYPERES-134 A step such as `x.draw()` on an `x` of type `T` can bind exactly to what the declaration of `T` promises in its bounds.

#### 3.4.2 Steps

TYPERES-135 What a step binds to depends on its base, as table 3 lists in 3.4.2.

TABLE 3. Steps by base

| Base and separator | Step |
|---|---|
| a module, with `::` | a lookup in every block of the module and in its re-exports |
| a module, with `.` | an error |
| a type, with `::` | member lookup |
| a type, with `.` | an error |
| a value, with `->`, `?.` or `?->` | through the pointer or the nullable, then member lookup on the type |
| a pointer, with `.` | `R027E`, except for `copy` |
| a value, with `::` | an error |
| a value of a type parameter | the bounds of the parameter (see 3.4.4) |

KS-TYP-0008 1.0-w01 3.1 specifies member lookup.

TYPERES-136 The step `->` on a record goes through the `op ->` of the record, and repeats while the result is a record.

TYPERES-137 The constness of the object picks the overload of `op ->`, and the pointee keeps its own constness.

TYPERES-138 The head of a chain decides the kind of its base, as table 4 lists in 3.4.2.

TABLE 4. Base by head

| Head | Base |
|---|---|
| a parameter, a field, a variable with a written type | a value |
| a class, a struct, an enum, an interface, an alias | a type |
| `Self` in an extension | a type, the target of the extension |
| a module | a module |
| an `ffi` alias | a module |
| a generic parameter | a type parameter |
| a value parameter of an `eval` class, such as `<eval C: Config>` | a value of that class |
| a call, a variable with an inferred type, an overload set | left to expression typing |
| an operator or a tuple index | left to expression typing |
| `.` or `->` on a value whose declared type is nullable | left to expression typing |

TYPERES-139 Whether `.` or `->` on a value of a nullable type reads the value depends on the nullness analysis at that use.

KS-TYP-0002 1.0-w01 3.3 specifies the nullness analysis.

TYPERES-140 A member that an `extend T?` declares is bound on the nullable.

TYPERES-141 A module is searched in all of its blocks. A name declared in the second `module Util { }` block is found through `Util::`.

TYPERES-142 A type head with explicit arguments, as in `Box<i32>::make()`, is the instance.

TYPERES-143 A dependent record is still searched by name, so `self.x` in `class <T> Foo` binds to the field.

TYPERES-144 A step that finds one declaration is bound to that declaration. A step that finds only functions is bound to the overload set.

TYPERES-145 Distinct entities under one name that are not all functions are an ambiguity, `R028E`.

TYPERES-146 The other errors of a step are these:

a. `R025E` is a name that is no member.

b. `R027E` is the wrong separator.

c. `R051E` is a member of an unconstrained parameter.

#### 3.4.3 C++ templates over Kairo parameters

TYPERES-147 A `::` step on an instance of an imported record with dependent arguments is a dependent qualified name in C++. Its members can come from a base, or from a partial specialization that the template itself does not show.

EXAMPLE: The path `cxx::std::is_trivially_destructible<T>::value` is such a name.

TYPERES-148 In a step of TYPERES-147, a name that the template declares is bound. A name that the template lacks is left unbound, and the backend resolves it per instance.

TYPERES-149 In an `eval if`, a name of TYPERES-147 is read as a compile-time value.

TYPERES-150 The form with concrete arguments, such as `<i32>`, is bound through the instance.

#### 3.4.4 Type parameters

TYPERES-151 A step on a value of a bare type parameter follows the regime of the declaration of the parameter, as PIPELINE-64 states.

KS-GEN-0002 1.0-w01 3.1.2 specifies the regimes, and KS-TLC-0009 1.0-w01 3.4 lists the invariants.

TYPERES-152 An opaque `<T>` has no members and no `::`. A step on it is `R051E` at the definition.

TYPERES-153 A step on a value of a bounded `<T impl I>` is searched in `I` and in what `I` derives, united across the bounds. The step is bound to the requirement.

TYPERES-154 A `derives B` bound exposes the members of `B` in the same way.

TYPERES-155 The check of a step on a type parameter is at the definition. The error is on the generic and not on an instantiation.

TYPERES-156 A dependent composite, such as `*T`, `[T]` or `Foo<T>::Inner`, has no scope to look into under either regime.

#### 3.4.5 Condition eval if T impl I

TYPERES-157 In a function body, the backend decides an `eval if T impl I` per instance and discards the other branch.

TYPERES-158 In the taken branch of `eval if T impl I`, `I` is a bound of `T` for the steps that chain binding binds, `T::f(...)` and `T::Assoc`. Such a step is bound to the requirement of `I`.

TYPERES-159 Only the conjuncts of `&&` narrow, and only an `impl` over a generic parameter narrows.

TYPERES-160 The `else` branch of `eval if T impl I` sees the declared bounds.

TYPERES-164 A comparison of two types, `T == i32` or `T != U`, is decided at compile time, as `typeof x == i32` is. A type can stand on either side, in a condition, as a value, in a `requires` clause and outside a function body.

KS-SYN-0002 1.0-w01 3.3.6 specifies `eval for`.

TYPERES-161 In the taken branch of TYPERES-158, a step on a value with the written type `T`, such as `x.f()`, is narrowed as well.

TYPERES-162 A step on a value whose type is inferred sees the narrowing of TYPERES-158, and so do operators and conversions.

#### 3.4.6 Operators, conversions, f-string holes and patterns on a bounded parameter

TYPERES-163 These follow the bounded rule of 3.4.4 on a bounded parameter:

a. Operators.

b. Conversions.

c. The holes of f-strings.

d. Patterns.


KS-TYP-0001 1.0-w01 3.1 specifies operators, conversions, f-string holes and patterns.
