# Generics

Document identifier: KS-GEN-0002  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: GENERIC  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Subject and related pages

This page specifies how the compiler checks, enumerates and instantiates generic declarations. The language reference specifies the language rules, on its pages about generics, `requires` and `where`. KS-GEN-0003 1.0-w01 specifies conformance and associated types. KS-GEN-0004 1.0-w01 specifies calls through a bound.

## 3 Requirements

### 3.1 Instantiation model

#### 3.1.1 Checks at the definition and work per instance

GENERIC-1 The compiler checks a generic body once, at its definition, against its bounds. It does not type the body again for an instance.

Kairo has no pass that copies a body per instance. The compiler enumerates the instances that it sees and never clones a body.

GENERIC-2 The compiler computes the facts of an instance by substitution of its arguments into what the bounds declare.

GENERIC-3 These checks depend on the facts of an instance, and the compiler makes them per instance:

a. The lifecycle rules.

b. A use after move that is found at the instance.

c. The rules for a base that is a type parameter.


GENERIC-4 A call through a `const` object of a dependent instance of an imported class template is checked early. When every candidate that the primary template declares is a non-const method, the call is `SC063E`.

GENERIC-5 Any other call on an imported dependent type is resolved per instance.

GENERIC-6 The backend itself selects what differs per instance and reaches the backend. Where the compiler predicts the choice, the prediction is checked when the instance is compiled (see KS-TLC-0001 1.0-w01 3.1).

GENERIC-7 The discovery of instances runs to a fixpoint in a deterministic order. Its depth is a reported limit (see 3.3.1).

GENERIC-8 The compiler computes the panic set of a generic body at its definition, from the declared sets of its bounds (see 3.3.2).

GENERIC-9 The type `void` and every other zero-sized type is a type argument like any other. A field whose type is such an argument takes no storage in that instance.

KS-TYP-0007 1.0-w01 specifies zero-sized types.

GENERIC-10 A runtime-sized array is not a type argument (see KS-TYP-0003 1.0-w01 3.1.2).

GENERIC-11 A diagnostic about an instance is reported at the use that made the instance live, with one note per instantiation hop (see 3.3.3).

GENERIC-12 The conformances of an instance are facts of the whole program. Each translation unit filters them by visibility (see KS-GEN-0003 1.0-w01 3.1).

#### 3.1.2 Body regimes

##### 3.1.2.1 Opaque, bounded and unchecked parameters

GENERIC-13 The declaration of a generic parameter alone decides how its uses are checked. A program declares opaque parameters and bounded parameters.

GENERIC-14 An *opaque parameter* is written `<T>`. A member step on `T` is `R051E`, with the message "'T' has no members". Its note suggests a bound.

GENERIC-15 An operator or a conversion on a value of an opaque parameter is an error at the definition.

GENERIC-16 A *bounded parameter* is written `<T impl I>` or `<T derives B>`. A member step on `T` binds the requirement of the bound or the member of the base.

GENERIC-17 An operator, a conversion or an f-string hole on a bounded parameter uses the requirements of the bounds, interfaces first and then bases.

Table 1 of 3.1.2.2 gives the code for each construct.

GENERIC-18 A pointer to a parameter with a `derives` bound converts to a pointer to the base that the bound names or reaches. The conversion is implicit, and `as` makes it too.

An *unchecked generic body* is a body with a `: type` parameter. Some generic bodies in the builtin and standard libraries are unchecked. They are not checked against bounds, and the backend checks each of their instances.

GENERIC-19 In an unchecked generic body, a member call reaches the members of the type of the instance and the methods of its extensions. A member of the type itself is preferred.

##### 3.1.2.2 Constructs on a checked parameter

GENERIC-20 A *checked parameter* is a bare type parameter with no `derives` bound. A pack element is checked too, against the bounds that every element meets.

GENERIC-21 For operators, a parameter with a `derives` bound is checked as in GENERIC-20. An associated type is checked so where table 1 names it.

GENERIC-22 A dependent composite, such as `*T`, `[T]` or `Holder<T>`, keeps its own rules.

GENERIC-23 Table 1 of 3.1.2.2 gives the rule and the code for each construct on a checked parameter.

TABLE 1. Constructs on a checked parameter

| Construct on a checked `T` | Rule | Code |
|---|---|---|
| unary, binary and compound operators, `^^` | a requirement of the bounds, called through the witness | `R051E` with no bound, `R025E` with bounds |
| `1 + t` with a bounded `T` on the right | always an error | `SC066E` |
| `&&` and `\|\|` | always an error | `SC067E` |
| `===` on `T?` | the `op ==` of the bounds | `R051E` with no bound, `R025E` with bounds |
| `===` on operands that are never nullable | always an error | `SC034E` |
| `t?`, `t == null`, `unwrap!(t)` | `T` is never nullable | the code for a value that is not nullable |
| `as X` | the `op as` of the bounds | `R051E` with no bound, `R025E` with bounds |
| f-string hole | the rule of GENERIC-172 | none at the definition |
| `match` | the rule of GENERIC-28 | `SC257E` for another pattern, `SC120E` when not exhaustive |
| `T(args)` or `T{}` on an associated type | a constructor requirement of that arity in its bounds | `SC251E` |
| a field list on an associated type | always an error | `SC088E` |

GENERIC-24 The error for an operator or a conversion names what grants it.

GENERIC-25 The rule that `===` compares pointees never applies through `T`.

GENERIC-26 An f-string hole uses the requirement of the bounds that has the name and signature `Repr` declares, and then the one `ToString` declares. With neither, the hole is deferred, and each instance selects its formatter (see KS-TLC-0017 1.0-w01 3.2).

GENERIC-27 An instance with no formatter for a deferred hole is `SC081E` at the use that makes the instance (see 3.3.3).

GENERIC-28 A `match` on a checked parameter takes only a binder, `_` and `default`, with `where` guards. It is exhaustive when an unguarded binder, `_` or `default` ends it.

RATIONALE: The domain of a checked parameter is opaque.

GENERIC-29 A generic ADT at dependent arguments is not opaque. A `match` on `Rep<T>` resolves against the variants of `Rep` and is checked for exhaustiveness.

GENERIC-30 The operator `==` on two values of one such instance compares the variants, when the enum declares neither `op ==` nor `op <=>`.

GENERIC-31 A pack-expanded variant at a dependent type is `SC116E`.

GENERIC-32 The expression `T()` on a checked parameter requires a constructor requirement with no parameters in a bound. It is `R051E` with no bound, and `R025E` when no bound declares one.

GENERIC-33 A declaration `var x: T` with no initializer has no default without the requirement of GENERIC-32. A use before an assignment is then `SC179E` (see KS-TLC-0013 1.0-w01 3.1.28).

GENERIC-34 The expression `T{}` on a checked parameter has the type `T`, through the requirement of GENERIC-32. Without one it is `R051E`, or `R025E` for the builtin `Default`.

GENERIC-35 A field list on a checked parameter is `SC088E`.

GENERIC-36 The expression `T(args)` on a parameter is checked against the constructor requirements of its bounds, with `Self` as `T`. Arguments that no requirement takes are `SC063E` at the construction.

GENERIC-37 The expression `T{}` on a `: type` parameter has the type `T` and is left to the instance.

GENERIC-38 A literal never takes the type of a checked type parameter. These are `SC028E` at the literal:

a. A literal that is written into a value of that type.

b. A literal that is passed where the parameter of the callee is bound to that type.


GENERIC-252 In braces with an inferred head, a value is `SC028E` when the type of its field depends on arguments inferred from a later value, that type can give another number, and a nullable is known there. In a generic body, a number in braces that the field of the specialization does not take without `as` is `SC028E`, also in a method that is never called.

In item b of GENERIC-38, the parameter is bound by deduction from another argument, by an explicit argument or by a recursive call.

##### 3.1.2.3 Inferred arguments of a generic class

GENERIC-39 The construction of a generic class with no argument list infers the arguments as a call of a generic function does. The parameters of each constructor deduce those of the class, and a default fills an argument that nothing gives.

GENERIC-40 A construction such as `Stack()`, with nothing to deduce `T` from, is an error that names `T`.

GENERIC-41 Inside the body of the class, the bare name is the current instance.

GENERIC-42 The arguments of a nested generic record and of a generic alias are not inferred.

#### 3.1.3 Moves of a value of a type parameter's type

GENERIC-43 Every type parameter is movable in a generic body.

GENERIC-44 An instance whose argument is a `NON_TRANSFER` type, which cannot be moved, is ill-formed in these cases:

a. The generic takes or returns a value of the type of that parameter by value.

b. The generic initializes a local or a field of that type from an existing object.


GENERIC-45 A value of the type of the parameter that is built in place is never moved. It is built by a declaration with no initializer, a construction, a call or a literal.

GENERIC-46 The error of GENERIC-44 is reported at the use of the instance, with the reason of the type. A note at the generic names the parameter, result, local or field.

GENERIC-47 A pointer to the parameter, a `const` parameter and a temporary are not cases of GENERIC-44.

#### 3.1.4 Substitution

##### 3.1.4.1 Facts that substitution gives

Every fact of an instance is the result of a substitution. The arguments of an instance, or the deduced arguments of a call, take the place of the generic parameters.

GENERIC-48 A default argument that names earlier parameters is substituted. With `<K, V = K>`, `Pair<i32>` is `Pair<i32, i32>`.

GENERIC-49 The conversion from a derived type to a base follows a generic base through its arguments, hop by hop. With `Const<T>` that `derives Source<T>`, `Const<i32>` reaches `Source<i32>`.

GENERIC-50 A constructor, a static member or a method of a primary can be called on a concrete instance. The call is ranked with the arguments of the instance bound. The members of a selected partial specialization are ranked so too.

GENERIC-51 An inherited member of a generic base is ranked with the arguments of the base instance.

GENERIC-52 An application of a generic alias, such as `Mat<i32>`, is the aliased type substituted at the arguments, concrete or dependent.

GENERIC-53 An empty argument list `<>` is an argument list, and it is checked against the parameters like any other. A type with no generic parameters, a type parameter and a non-generic alias refuse it with `R032E`.

GENERIC-54 For a type whose parameters are all one pack, the list of GENERIC-53 names the instance with an empty pack. In a type position the bare name denotes that same type.

GENERIC-55 In an expression, the bare name is the generic type itself, and `Seq<>` is the instance.

GENERIC-56 Substitution of an empty pack into `Seq<T...>` gives the instance `Seq<>`.

GENERIC-57 The type pack of a primary type, of a generic function or of a partial specialization shall be its last generic parameter. Another position is `SC116E`.

GENERIC-250 A method parameter typed over the type pack of its class accepts the matching argument.

GENERIC-251 In a loop over a type pack, `T` is the type of the current argument, also in `f<T>()` and `Seq<T>`. The form `T...` is the whole list.

GENERIC-58 The result of a call through an interface bound is an ordinary value. Members bind on it, and initializers and returns are checked. Arguments are ranked against the types of the bound.

GENERIC-59 In a call of GENERIC-58 with no written qualifier, the first interface bound of the receiver that reaches the requirement gives its interface parameters. A bound reaches a requirement also through its `derives` chain.

GENERIC-60 When two bounds declare one requirement at different arguments, GENERIC-59 selects the first bound.

##### 3.1.4.2 A base that is a type parameter

GENERIC-61 A class can derive one of its own type parameters, as in `class <A derives B> M derives A`.

GENERIC-62 For an instance with a class argument, the base is that argument.

GENERIC-63 Inside the body of the class, and where the argument is itself a parameter, the base is the class that the `derives` bound names.

GENERIC-64 A form that a body cannot be checked against is `SC351E` at the declaration. A base initializer `A::A(self, ..)` is such a form.

GENERIC-65 These arguments cannot be a base, and each is `SC352E` at the instance:

a. A type that is not a class.

b. A class that is only forward-declared.

c. A `final` class.

d. A Kairo class with no default constructor.

e. A class with a member that hides a non-virtual member of the bound.

f. A class with a virtual destructor that the bound lacks.


GENERIC-66 A partial specialization with a `derives` bound is `SC116E`.

#### 3.1.5 Unified types

GENERIC-67 The clause `requires __builtin_is_same<A, B>()` makes `A` and `B` one type inside the declaration. The declaration is a function, or a generic class with its extensions.

GENERIC-68 A use whose arguments do not meet the clause of GENERIC-67 is `SC300E`.

GENERIC-69 Without the clause of GENERIC-67, two type parameters or associated types are distinct. A conversion between two types that only bounds describe is `SC028E`.

GENERIC-70 A generic extension binds from a dependent receiver. Its members are found on a receiver that names the parameters of the enclosing generic.

#### 3.1.6 Member types of a generic instance

GENERIC-71 A record that is nested in a generic record and named through an instance has the instance as part of its identity. The types `L<i32>::P` and `L<f64>::P` are two types. The same holds for a deeper path such as `L<i32>::M::P`.

GENERIC-72 A field read on a value of the type `L<i32>::P` sees the arguments of the enclosing instance.

GENERIC-73 Deduction unifies the enclosing instances, as in `fn <T> f(r: L<T>::P)`.

GENERIC-74 Each `::` step of such a path is read at the instance that the path has reached. That instance alone names the rest of the chain.

An example of GENERIC-74 is `struct <T> Node { type Next = Node<*T> }`. There, `Node<i32>::Next::Next` is `Node<**i32>`.

GENERIC-75 Each qualifier instance is checked against the bounds of its generic as a use of the type is. The path `Holder<i32>::Element` is an error when `i32` misses the bound.

GENERIC-76 A member that neither the instance nor its partial specialization declares is `R025E`. The same holds through a template that has partial specializations.

GENERIC-77 A type alias that an `extend` block declares is a member type of the instances that its target matches. It is named through `::`, as a member type of the body is. It is read with the binding of the target.

An example of GENERIC-77 is `extend <T> Wrap<Box<T>> { type U = T }`. There, `Wrap<Box<i32>>::U` is `i32`. For a plain type, the path is one such as `Seq::A`.

GENERIC-78 A block whose target does not match the instance contributes nothing, so `Wrap<i32>::U` is `R025E` in the example of GENERIC-77.

GENERIC-79 The bounds of the block of GENERIC-77 are checked at the use, as for a method. With `extend <T impl Named> Bag<T>`, an `i32` that is not `Named` makes `Bag<i32>::G` `SC162E` at the member.

GENERIC-80 Inside the body of its generic owner, a nested record names the current instantiation of the owner.

GENERIC-81 A generic type or call whose argument holds such a record is dependent. Its instances are formed per instance of the owner.

#### 3.1.7 Where groups on generic functions

GENERIC-82 A `where` group whose members are generic becomes one dispatcher. Every guard is an ordinary run-time `if`, also a guard that reads only the types of the parameters, such as `sizeof T > 4`.

GENERIC-83 The compiler checks every candidate of GENERIC-82 against the shared bounds.

RATIONALE: Each candidate is well-formed for every argument that the bounds admit, so a run-time test of a constant of the instance is correct.

GENERIC-84 Two generic functions are one signature when they agree in these, with the parameters of one read as those of the other:

a. The number and the kinds of their generic parameters.

b. Their parameter types and modes.


GENERIC-85 The test of GENERIC-84 is made only when one of the pair is guarded. An unguarded declaration and its definition keep plain identity.

GENERIC-86 The members of a group shall agree on these:

a. The names of the generic parameters.

b. The bounds.

c. The return type.

d. `const self`, `inline`, `-> !` and the linkage.


GENERIC-87 A mismatch in item d of GENERIC-86 is `SC228E`.

GENERIC-88 A second unguarded member is `R029E`.

GENERIC-89 A pack parameter in a group is `SC116E`.

### 3.2 Specializations

#### 3.2.1 Full specializations of a record

GENERIC-90 An explicit full specialization of a record, `class <> Foo<i32> { ... }`, is its own declaration. It is checked as such and is never an instance.

GENERIC-91 A specialization of a record is written in the module of its primary. In another module no primary is visible to it, which is `R042E`.

In another module, the record is extended instead.

GENERIC-92 A generic extension of the primary, with its `impl` clause, does not apply to an explicit full specialization. The specialization has the members and conformances that it declares, or that an `extend` written for it declares.

GENERIC-93 A call on the specialization of a member that only an extension of GENERIC-92 declares is an error, with a note at the extension.

GENERIC-94 A partial specialization takes the extensions of the primary.

#### 3.2.2 A primary with no body

GENERIC-95 The primary can have no body. A use at arguments that a specialization covers runs that specialization.

GENERIC-96 A use of a primary with no body at other arguments is `SC496E` at the use. This holds for a free generic function and for a member template of a class that is not generic.

GENERIC-97 For GENERIC-96, a specialization in a module that the using file does not import counts too, by name.

#### 3.2.3 Member specializations

GENERIC-98 A method of a class that is not generic can be specialized too. In an extension of that class, `fn <> m<i32>(self)` has form C of table 2 of 3.2.3.

GENERIC-99 The method can have no body. Each instance that a specialization covers then runs that specialization, and any other instance is an error.

GENERIC-100 A method of a generic class is specialized in an extension of the class. A specialization in the class body is `SC116E`.

GENERIC-101 The compiler pairs the three forms of table 2 of 3.2.3 with a method `m` of the class body that has the same name.

TABLE 2. Forms of a member specialization

| Form | Example | Applies to |
|---|---|---|
| A | `extend <T> G<T> { fn <> m<i32>(self) }` | `m<i32>` on every instance |
| B | `extend G<u8> { fn <U> m(self) }`, or a non-generic `m` | every `m` on `G<u8>` |
| C | `extend G<u8> { fn <> m<i32>(self) }` | `m<i32>` on `G<u8>` |

GENERIC-102 The signature of the specialization shall be that of the method in these:

a. The parameter types and modes.

b. The return type.

c. The constness of the receiver.

d. The qualifiers `static`, `unsafe`, `eval`, `panic` and `-> !`.


GENERIC-103 For GENERIC-102, form A reads the parameters of the class as those of the extension. Forms B and C read them as the arguments of the instance.

GENERIC-104 For GENERIC-102, forms A and C read the parameters of the method as the arguments of the specialization. Form B reads them as its own parameters.

GENERIC-105 The return type is not compared when either side infers it from an expression body.

GENERIC-106 A specialization of form A or C that matches no method, or more than one, is `SC330E`. A member of form B that does not match stays an ordinary member of the extension.

GENERIC-107 These are `SC116E`:

a. An extension whose target is neither the pattern `extend <T> G<T>` nor one instance.

b. A constructor, a virtual method or an overriding method.

c. A `requires` clause on the method or on the extension.

d. A pack or value parameter on the method or on the class.

e. A class that is nested in a generic class.


GENERIC-108 On an instance whose body is a partial or an explicit specialization of the record, form A or C is `R042E`. A member of form B there stays an ordinary member of the extension.

GENERIC-109 A member specialization is never a call candidate, so a member of form B is no overload beside `m`. Every call names the method of the class.

GENERIC-110 A member specialization holds for the whole compilation, as a function specialization does. Code that is compiled in another compilation does not see it.

GENERIC-111 Where a form A and a form B both apply to one instance and argument list, neither is more specialized. The overlap is `SC333E` at the specialization, unless a form C fixes that combination.

GENERIC-112 Two specializations that fix the same arguments are `SC333E` too.

GENERIC-248 Two member specializations whose arguments are two Kairo types and one type for the target, as `usize` and `u64` on x86_64 Linux, are `R052E`. This holds for the arguments of the method and for those of the class. On macOS `usize` and `u64` are two types, and both specializations stand.

GENERIC-113 The compiler reports GENERIC-111 after the last import group, when every file that can specialize the method has its types. Therefore `--type-check-only` and the language server report it.

GENERIC-114 While a file of GENERIC-113 has errors that stop it earlier, the overlap is not reported.

#### 3.2.4 Function specializations

GENERIC-115 The compiler pairs a full function specialization, such as `fn <> p<u8>() -> i32`, with its primary.

GENERIC-116 The primary is in the scope of the specialization. A specialization at the top level of a file can have no primary there. The generic functions of that name that the imports of the file bring in then count.

A module can therefore specialize a function of another module.

GENERIC-117 A specialization of GENERIC-116 holds for the whole compilation. A translation unit that calls `p<u8>()` and does not import the specializing module still runs the body of the specialization.

GENERIC-118 Code in another compilation than the specializing module does not see the specialization. These use the body of the primary for those arguments:

a. A library that is compiled without the specializing module.

b. A C++ translation unit that includes the header of the primary and not that of the specializing module.


GENERIC-119 Two modules of one program that specialize one primary at the same arguments both define it. The link reports the duplicate symbol.

GENERIC-120 The primary is a generic function of the same name that meets these conditions together:

a. The arguments of the specialization fill its generic parameters one for one.

b. Its parameters, read with those arguments substituted, are those of the specialization, mode for mode.


GENERIC-121 The specialization shall agree with its primary on the return type and on `const`, `unsafe`, `async`, `eval`, `panic` and `-> !`.

GENERIC-122 The return type is not compared when either side infers it from an expression body.

GENERIC-123 Table 3 of 3.2.4 lists the errors of a function specialization.

TABLE 3. Errors of a function specialization

| Case | Diagnostic |
|---|---|
| GENERIC-116 finds no generic function of that name | `R042E` |
| no primary matches, or more than one does | `SC330E`, with a note at each candidate |
| the match disagrees on the return type or on a qualifier | `SC330E`, with a note at the primary |
| a second specialization at the same arguments | `R029E` for two definitions, `R041E` in a type body |
| a specialization in the body of a generic type | `SC116E` |
| a specialization of an operator | `SC116E` |
| a specialization in an extension that 3.2.3 does not accept | `SC116E` |

GENERIC-124 A call never takes a specialization as a candidate. It resolves to the primary at the arguments, and the call is typed against that.

GENERIC-125 The backend selects which body runs (see KS-TLC-0001 1.0-w01 3.1).

#### 3.2.5 Partial selection

GENERIC-126 The compiler selects the partial specialization that serves an instance when the instance is first formed. It matches a partial that is registered afterwards against the instances that exist.

GENERIC-127 The pattern of each partial is matched structurally and exactly against the arguments. There are no conversions, and qualifiers match exactly.

GENERIC-128 Candidates are ordered by the partial ordering of [temp.class.order], simplified.

GENERIC-129 A dependent use, such as `Store<*P>` as the receiver of an extension, selects the same way, with its parameters opaque.

GENERIC-130 A qualified argument is a pattern, so `<P> V<const P>` is a partial specialization. A match strips the qualifier that it matched.

With GENERIC-130, `V<const i32>` binds `P = i32`, and `V<i32>` never matches the pattern.

GENERIC-131 A pattern list that ends with an expansion of the type pack of the partial matches its leading patterns one to one. It binds the pack to every argument that is left, none included.

GENERIC-132 The pack of GENERIC-131 shall be the last generic parameter of the partial.

GENERIC-133 A pack that is bound twice shall be bound to the same arguments.

GENERIC-134 A parameter that is not a pack never binds an expansion.

GENERIC-135 Any other expansion in a pattern is `SC116E` at that expansion. A pack that is named without `...` is `SC203E`.

GENERIC-136 Every generic parameter of a partial specialization shall appear in its pattern, directly or inside another argument. One that does not is `SC466E` at its declaration, with a note at the pattern.

RATIONALE: A parameter that is not in the pattern is never bound, so the partial can never be selected.

GENERIC-137 A pattern can hold any type form at any depth, tuples and `[T]` included.

GENERIC-138 A partial with a `requires` clause is a candidate only where the clause holds at the bindings.

GENERIC-139 The compiler decides these in the clause of GENERIC-138:

a. Literals of integer and `bool` types.

b. `sizeof` and `alignof` of a type whose layout the compiler knows there, also through a bound parameter.

c. The operators `+`, `-`, `*`, `/` and `%`, comparisons and `!`.

d. Short-circuit `&&` and `||`, where a decided side can settle an undecided one.


The layout of item b is known for a builtin, a pointer, a plain record and a zero-sized type. It is also known for a fixed array of builtins or pointers.

GENERIC-140 Table 4 of 3.2.5 lists the errors of the selection.

TABLE 4. Errors of partial selection

| Outcome | Diagnostic |
|---|---|
| two partials match, and neither is more specialized | `SC157E` at a naming site, once |
| the clause of a matching partial is undecided | `SC158E` at the use, once, and the partial is not selected |
| a `derives` conjunct in a selecting clause | `SC116E` at the partial |
| a conformance in a selecting clause, outside the form of GENERIC-141 | `SC116E` at the partial |
| a type names a member of an instantiation of GENERIC-142 | `SC158E` at the type |

A clause that reads the size of a C++ type or of a class with a base is undecided. The size of a generic instance that is not zero-sized leaves it undecided too, and so does an `eval` call or a value parameter.

GENERIC-141 A conjunct `P impl I` on a type parameter of the partial, as a bound or in the clause, is decided by the conformance check. The conjunct stands alone or under `&&`, and not under `!`, `||` or parentheses.

GENERIC-142 A type can name a member of an instantiation before conformance can be tested. The conjunct of GENERIC-141 is then taken to hold and is tested afterwards. One that does not hold is `SC158E` at that type.

GENERIC-143 Inside a partial, its own `Self` is that partial.

GENERIC-144 An instance takes its body from the partial that is selected for it, and otherwise from the primary.

GENERIC-145 When the declaration of GENERIC-144 has no body, the instance is only forward-declared. It can be named and pointed to.

GENERIC-146 These uses of an instance of GENERIC-145 are errors at the use, with a note at the declaration that has no body:

a. Holding it by value.

b. Building it.

c. Naming one of its members.


GENERIC-147 A partial that is written without a body is a forward declaration.

GENERIC-148 Two partial specializations of one primary whose patterns are the same over renamed parameters are a redefinition, `R029E`.

GENERIC-149 Two partials whose patterns differ only in what the backend does not tell apart are `R052E`. The differences are these:

a. The safety of a pointer.

b. `usize` against its fixed-width integer, where the target fixes it.


GENERIC-150 Partials with bounds or a `requires` clause are not compared for GENERIC-148 or for GENERIC-149.

GENERIC-151 Of two equivalent patterns, the one with a `requires` clause is more specialized.

GENERIC-152 Two equivalent patterns that both have a clause are unordered and tie. The compiler reports the ambiguity and never selects by a comparison of the clauses.

### 3.3 Instances

#### 3.3.1 Discovery of live instances and its depth limit

GENERIC-153 An instance becomes live when the tree names it at a use. Its bounds are then checked.

GENERIC-154 Each other translation unit that uses the instance checks the bounds once more against its own imports. An instance that failed is not checked again.

GENERIC-155 An instance that is formed only by substitution, for example into an overload candidate that is not selected, is never live. Its bounds are never checked and its body is never walked.

GENERIC-156 The compiler walks the body of each live instance for the instances that it reaches in turn. Those become live one hop deeper. The walk ends when it makes nothing new live.

GENERIC-157 An `eval if` that is left in a generic body contributes only its conditions to the walk of GENERIC-156. Its branches are not walked.

GENERIC-158 The compiler establishes for the instance the conformances that the conditions of an `eval if` test. It also establishes those that the generics in a decided branch test.

A condition therefore holds exactly where a bound holds.

GENERIC-159 The option `--cmax-generic-depth` limits the depth of the chain. Its default is 128 and its minimum is 1.

GENERIC-160 A deeper chain is `SC160E`, "instantiation depth exceeds N", at the use of the root. The message names the first three and the last three instances of the chain.

GENERIC-161 The error of GENERIC-160 has a note at the use in the deepest body and a second note, which names the flag. It is reported once per root.

GENERIC-162 Polymorphic recursion through a pointer, such as `*L<Wrap<T>>` inside `L<T>`, gives the error of GENERIC-160.

GENERIC-244 The conformance of an instance can depend on the conformance of another instance of its declaration. More than twice `--cmax-generic-depth` such questions inside each other are `SC160E`, "conformance depth exceeds N", at the declaration. It is reported once per file.

GENERIC-245 A conformance that depends on itself through a `requires` clause holds unless another part of the clause is false.

GENERIC-249 The instances of one declaration that ask for one interface inside each other are limited to twice `--cmax-generic-depth`. More than that is `SC160E` at the declaration.

GENERIC-246 A clause under which a type conforms to an interface only if it does not is an error at the test that contradicts itself.

GENERIC-247 An extension whose `requires` clause is false for a type gives that type no member. A `T impl I` test and a bound then do not count its members.

#### 3.3.2 Panic set of a generic body

GENERIC-163 The compiler computes the panic set of a generic body once, at its definition. The set names the parameters of the body.

GENERIC-164 A call substitutes its arguments into the declared set of the requirement, of the generic function or of the method.

KS-ERR-0001 1.0-w01 specifies panic sets.

#### 3.3.3 Instance diagnostics

GENERIC-165 An error about an instance is reported at the use that made the root of its chain live. Examples are an unmet bound, a failed lifecycle rule, an undecided partial, and a use after move that is found at the instance.

GENERIC-166 The compiler appends one note per hop, innermost first, such as `in instantiation of 'inner<Wrap<Metric>>' required here`. The root gets no such note.

GENERIC-167 A hop through a record type, such as the `Box<T>` of a field, gets a note too.

GENERIC-168 The option `--cmax-generic-backtrace` caps the notes of GENERIC-166. Its default is 5, and 0 shows all.

GENERIC-169 For a chain of more than N hops, the report shows the first ceil(N/2) and the last floor(N/2) notes. One note between them counts the other instantiations and names the flag.

GENERIC-170 A list literal whose array type has a value parameter as its extent is counted at each instance that takes the body. A wrong element count is `SC079E` at the use.

GENERIC-171 An instance with more than one wrong literal of GENERIC-170 gets one report. It has the message of the first literal with a note at it, and one note for each further wrong literal.

GENERIC-172 A deferred f-string hole is checked at each live instance, also under `--type-check-only` (see KS-TLC-0017 1.0-w01 3.2).

GENERIC-173 An instance whose hole of GENERIC-172 has no formatter is `SC081E` at the use that makes the instance.

GENERIC-174 A `repr` or an `op as` to `string` that does not fit its interface is `SC162E` at the use that makes the instance.

GENERIC-175 A failing instance is reported once. A second use of it, or a second chain that reaches it, reports nothing.

GENERIC-176 The error for the depth of a chain names the chain in its message and has no notes for the hops.

### 3.4 Generics across modules

#### 3.4.1 Home TU of an instance

GENERIC-177 Each enumerated instance has a home translation unit, where it is compiled once. The home is the same on every run.

GENERIC-178 Two kinds of instance have no home, and every translation unit that uses one compiles it for itself:

a. An instance over a value argument that the backend computes.

b. An instance of a generic constructor.

#### 3.4.2 Checks at the instantiation site

GENERIC-179 The compiler checks value predicates, kind bounds and conformance at the instantiation site.

GENERIC-180 A bound on a type pack is checked there for each element of the pack.

GENERIC-181 Table 5 of 3.4.2 gives the code for each top-level bound or conjunct that fails.

TABLE 5. Codes for a bound or a conjunct that fails

| Bound or conjunct | Code |
|---|---|
| `P impl I` | `SC162E` |
| `P impl I`, when only an associated type is missing | `SC161E` |
| `P derives B` | `SC156E` |
| a kind bound | `SC292E` |
| another conjunct of the clause of a function or of a record | `SC300E` |

GENERIC-182 The `SC300E` of GENERIC-181 is reported at the use when the conjunct is known false at the arguments of the instance. A note on the conjunct says why.

The clause of a member of a record has its own code (see 3.6).

GENERIC-183 The evaluation decides these:

a. Literals.

b. `sizeof` and `alignof` of builtins and pointers.

c. Arithmetic, comparisons, `!`, `&&`, `||` and parentheses.

d. The facts about triviality.

e. `P impl I` and `P derives B` as truth values.


GENERIC-184 A conformance is undecided when it fails only because its witness is hidden from the file (see 3.5.4). The witness is then a member that is not `pub`, or a member of an extension that is not imported.

GENERIC-185 An argument whose type is a parameter of the enclosing generic conforms when the declared bounds of that parameter grant it. These bounds grant it:

a. For `impl`, a bound that is the interface, or an interface that derives a non-generic one.

b. For `derives`, a base that is or derives the base.


GENERIC-186 A dependent record argument conforms when its class or a matching extension lists the interface.

GENERIC-187 Neither the conformance of a parameter in GENERIC-185 nor that of a dependent record is ever known false.

GENERIC-188 Anything else that is undecided is left to the backend.

GENERIC-189 The `impl` bounds of a generic constructor, as in `pub fn <S impl Bytes> Holder(self, const s: S)`, are checked at the construction. An argument that does not conform is `SC162E` there, with a note at the bound.

GENERIC-190 The `impl` bounds of an extension, in its parameter list or in its `requires` clause, are checked at every instance of one of its members. A receiver that does not meet one is `SC162E` at the use, with a note on the bound.

GENERIC-242 The value conditions in the `requires` clause of an extension belong to each of its members. A member whose condition is false for the receiver is not viable for that receiver. No conformance, copy or implicit conversion comes from such a member.

GENERIC-243 A use that finds only a member that is not viable by GENERIC-242 is an error. It is `SC153E` for a call by name and for an `op as` cast, and `SC300E` for an operator and for a static use.

GENERIC-191 An instance of a generic operator is an instantiation site, as the instance of a call is.

GENERIC-192 A translation unit that uses an instance that another translation unit made live checks its bounds again, against its own imports (see KS-GEN-0003 1.0-w01 3.1).

RATIONALE: The instances of different translation units share their conformance facts.

### 3.5 Selection by requires

#### 3.5.1 Viability of a candidate with a clause

GENERIC-193 A generic candidate whose clause is known false for its deduced arguments is not viable.

By GENERIC-193, `requires T impl I` beside `requires !(T impl I)` never tie. Neither do `sizeof T <= 4` and `sizeof T > 4`.

GENERIC-194 An inline bound counts as a conjunct of the clause, so a failed `<T impl I>` counts the same.

GENERIC-195 An undecided clause leaves the candidate viable.

Sema decides the `sizeof` of a builtin type, a pointer, an array, a plain struct, a class and an enum without payloads. It leaves open the `sizeof` of a class with a base and of a generic instance that is not zero-sized. It also leaves open the `sizeof` of an enum with payloads and of a C++ type.

GENERIC-196 When the clause is the only thing against the one viable candidate, the candidate stays selected. The check of the instance reports it, as `SC162E` or `SC300E`.

GENERIC-197 When every candidate is rejected, each rejection is a note of `SC063E`.

#### 3.5.2 Ordering by constraints

GENERIC-198 Two generic candidates that are still tied after partial ordering are ordered by their constraints, by [temp.func.order]/6 and [temp.constr.order].

GENERIC-199 The rule of GENERIC-198 applies only when all of these hold:

a. Every tied candidate is generic, and all are free functions or all are members.

b. No candidate has a pack or a C variadic slot.

c. Each candidate is at least as specialized as the other.

d. The generic parameter lists of the candidates are equivalent, as in GENERIC-200.

e. Both clauses are known to hold for the arguments of the call.

f. The function parameter lists have the same length, defaulted parameters included.

g. Both clauses hold only the forms of GENERIC-201.


GENERIC-200 Two generic parameter lists are equivalent when they have as many parameters, of the same kinds. Position for position, the parameters of the second are deducible from the parameter types of the first.

GENERIC-201 A clause that orders candidates holds only these:

a. A conformance to a concrete interface.

b. A `derives` bound on a type parameter of the function itself.

c. A value predicate over literals, value parameters, `sizeof` and `alignof` under builtin operators.


Overloads that differ only by a call or by a test of a trait are not ordered by this rule.

GENERIC-202 The constraints of a candidate are its own clause together with the clause of its extension.

GENERIC-203 A candidate is at least as constrained as another that has no clause. When both have a clause, it is so when its clause subsumes that of the other. More constrained means at least as constrained one way only.

GENERIC-204 One clause subsumes another by their normal forms. Every clause of the disjunctive form of the first shares an atom with every clause of the conjunctive form of the second.

GENERIC-205 A `derives` bound is one atom for each pair of parameter and base.

By GENERIC-205, `requires T derives B` beats no clause. The clause `requires T derives B && X` beats `requires T derives B`.

GENERIC-206 Bounds on two different bases are not ordered, and neither are negations.

GENERIC-207 The conjunct `P impl I` with a concrete `I` is one atom wherever it is written. The position of `P` in the parameter list of the candidate or of its extension identifies it.

GENERIC-208 When `P` in GENERIC-207 belongs to an enclosing record, the parameter itself identifies the atom.

GENERIC-209 The place where it is written identifies each other atom. These are a negation, a value predicate, a dependent `impl` bound and a conformance of a pack parameter.

For example, `!(T impl I)` in one overload is never the same atom as in another.

GENERIC-210 A normal form of more than 256 clauses orders nothing.

GENERIC-211 Table 6 of 3.5.2 lists the results of the rule for common clauses.

TABLE 6. Results of the ordering by constraints

| Clause of the first | Clause of the second | Result |
|---|---|---|
| `requires T impl I` | none | the first is selected |
| `<T impl I>` | none | the first is selected |
| `requires T impl I && T impl J` | `requires T impl I` | the first is selected |
| `requires T impl I` | `requires T impl I \|\| T impl J` | the first is selected |
| `requires T impl I` | `requires T impl J` | `SC064E` |
| `requires !(T impl I)` | `requires !(T impl I) && T impl J` | `SC064E` |

GENERIC-212 The atom `T impl Derived` does not subsume `T impl Base`.

#### 3.5.3 Calls in a generic body

GENERIC-213 A call in a generic body is resolved by the bounds of the body, and not per instance. A bound decides the conformance of a candidate.

An example of GENERIC-213 is `fn <T impl Loud> relay(x: T) = say(x)`. There, `requires T impl Loud` holds and `requires !(T impl Loud)` is false. The `say` whose clause holds is therefore selected where the call is written.

GENERIC-214 A tie that remains among candidates whose clauses test a parameter of the enclosing generic is `SC320E`.

GENERIC-215 A note of GENERIC-214 for each candidate says one of these:

a. The bound that selects the candidate.

b. That the interface is not public, when the calling file cannot name it.

c. That no bound can select the candidate.


No bound can select a candidate with a negated conformance or a value predicate, or one with no clause beside a constrained one.

GENERIC-216 The error of GENERIC-214 has notes for at most 6 candidates.

GENERIC-217 A tie among imported templates that wait on substitution is left to the instance.

#### 3.5.4 Hidden witnesses

GENERIC-218 A conformance whose witness the calling file cannot use is undecided, and not false. Such a witness is one of these:

a. A member that is not `pub`, in a type whose file declares no `impl`.

b. A member of an extension that is not imported.


RATIONALE: The witness exists for the backend whether or not the file can use it.

GENERIC-219 When a conformance of GENERIC-218 keeps candidates tied, the call is `SC162E`. The error names the member and the interface that it implements, with a note on the test that tells the overloads apart.

GENERIC-220 For a member that is not `pub`, the fix-it of GENERIC-219 makes the member `pub`. For an extension, the note names the file to import.

GENERIC-221 An extension member that member lookup does not return at all leaves no hidden witness, and the conformance is false.

### 3.6 Members with a requires clause

GENERIC-222 A clause `requires P impl I` on a member, with `P` a parameter of its record, belongs to that member alone. The body of the member has the members of `I` on `P`.

GENERIC-223 An instance that does not meet the clause of GENERIC-222 has no such member. A call of the member on that instance is `SC153E`.

GENERIC-224 These are `SC153E` too:

a. A subscript through a constrained `op []` or `op []=`.

b. A false value predicate of the clause of the member.

c. A cast through a constrained `op as`.


GENERIC-225 A call from a generic body is checked against the bounds of that body. The arguments of the receiver bind the parameters of the record.

GENERIC-226 In such a call, a conjunct that the bounds do not grant is `R051E` for an unbounded parameter, and `R025E` for a bounded one.

GENERIC-227 The conjuncts `X impl I` of the clause of these declarations give the members of `I` on `X` in the body too:

a. A member of an extension.

b. An extension.

c. A free function.


In GENERIC-227, `X` is a parameter of an enclosing record or an associated type.

GENERIC-228 At a call of a member, its clause is checked against the arguments of the receiver and of the call. This includes conjuncts on associated types. A note on the `SC153E` names the conjunct that fails.

GENERIC-229 When an instance does not meet the clause of a member, it does not reach the instances that the body of the member uses.

A class that is instantiated for a type that does not conform therefore compiles, as long as the bounded member is not called.

### 3.7 Conditional extensions

GENERIC-230 An extension is conditional when `__builtin_is_declared<P>()` is a direct operand of the `&&` chain of its `requires` clause.

GENERIC-231 These are `SC342E`:

a. The query of GENERIC-230 under `!` or `||`.

b. An `impl` on a conditional extension.

c. The query in an `eval if` of the body of a type.


RATIONALE: A type has one member list in every file that sees it.

GENERIC-232 A query that is reached through an `eval fn` that the clause calls does not make the extension conditional.

GENERIC-233 The file of the extension decides the block, once (see KS-SYN-0004 1.0-w01 3.1.7). Each path is looked up in the scope of that file, and then in every C++ header of the build.

GENERIC-234 When GENERIC-233 finds every path, the block is live. It is then resolved and type-checked as any other, and its errors are reported in the file of the extension.

GENERIC-235 A path that only the headers declare is bound to that declaration in the scope of the block itself.

By GENERIC-235, `cxx::std::string` resolves in the block. The name `cxx::std::move` does not resolve there, unless the clause asks about it.

GENERIC-236 When GENERIC-233 finds one path nowhere, the block is dropped as an `eval if` that is not taken is. Nothing in it is resolved.

GENERIC-237 A class, struct or union that is only forward-declared does not count as declared, and neither does an alias of one.

GENERIC-238 The build decides whether a type is complete, and the file decides whether the name is visible. A file can include headers that only name a type. It still sees the block when another file of the build includes a header that defines the type.

GENERIC-239 Each file that sees the extension tests whether every path resolves in its own scope to the same declaration (see KS-TYP-0008 1.0-w01 3.2.6).

GENERIC-240 The members of the block use each other with no such test.

GENERIC-241 Some path of the clause can be declared only in the headers. A use of a member of the block from unconditional code of the same file is then `SC343E` (see KS-TLC-0013 1.0-w01 3.1.25).
