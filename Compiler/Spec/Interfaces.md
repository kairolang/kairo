# Interfaces

How the compiler normalizes interfaces, decides conformance and resolves associated types. The language rules are in the language reference (interfaces, interface requirements). Calls through a bound are in [Witnesses.md](Witnesses.md), and generic instances and their checking are in [Generics.md](Generics.md).

## Conformance

Conformance is decided wherever the `P impl I` bound of a generic meets a concrete argument, and at every declared `impl` clause.

### Rows

A row records, for a conformer `X` and an interface instance `I`, the declaration on `X` that implements each requirement of the composed list of `I` ([Interface algebra](#interface-algebra)). A candidate is anything member lookup on `X` finds: an own or inherited member, an extension member, an imported C++ member. A candidate is skipped when it is an extension member whose bounds `X` does not meet or that the file cannot see, when it is not accessible, and when its `requires` clause is false for the instance. Three kinds of requirement are met in other ways:

| Requirement | Met by |
|---|---|
| a constructor | a constructor of `X` itself, never a base's, matched on the parameters after `self`. A record that declares no constructor meets a zero-parameter one. A builtin type meets none. |
| a lifecycle requirement (`@copy fn Copy(self, const other: Self)`, `@move`) | the lifecycle category of `X` ([Ownership.md](Ownership.md#copy-and-move)): `@copy` by a COPY type, `@move` by a COPY or MOVE type, builtin types included. A type whose declared `@copy` has a `requires` clause that is false for the instance does not meet `@copy`. |
| a requirement no member matches | the requirement itself, in the cases [Witnesses.md](Witnesses.md#rules) lists: a builtin operator, `op ==` on an imported C++ record, `hash` on a pointer or an imported C++ type, `copy` on a COPY type with no Kairo member `copy`, and Eq's `op ==` and Hash's `hash` on a tuple whose elements meet them; a member an imported C++ record declares is C++'s own and does not count |

The match is exact on canonical types, after `Self` is replaced by `X` and the interface's parameters by the arguments of the bound: the same receiver constness, parameter count, modes and types (a by-value member meets a `const` requirement only if its type copies, else SC162E with a fix-it), the same return type and the same calling convention. A method does not match a free function, and prefix `++` or `--` does not match postfix. The generic parameters of a requirement are matched by position, so `fn <U> put(u: U)` and `fn <V> put(v: V)` are one signature. An own member of a generic record is matched at the arguments of the instance.

A class, a struct or a union may declare `impl I`, and so may an extension. An array is not copyable. A fixed array conforms structurally through its slice view ([MemberLookup.md](MemberLookup.md#fixed-array-members)).

Rows are keyed on the arguments of the interface, so `impl VectorI<i32>` and `impl VectorI<string>` on one type coexist. An interface bound must name every interface argument, as in `T impl VectorI<U>`; a bound that names none is R032E when a parameter of the interface has no default. There is one row per key.

The rows of an instance are the rows of the `impl` bounds of its primary, in bound order, with the rows of the `impl` bounds of an extension it is a member of. One row covers the whole composed list of its interface, inherited requirements included, so no row is added for an interface that a bound derives. A `derives` bound whose concrete argument does not derive the record it names is SC156E.

### Program-wide rows, per-TU visibility

The rows of `X<A> impl I` are the same in every TU: an instance's rows are the union of what every TU that checked it found, in the order they were first found.

Which rows a TU may use is a filter on that set. A row is usable in a TU when its extension members are in the TU's transitive import set and, for a member of a conditional extension, the condition of that extension holds. The files of the builtin library always count as imported. Only extension members are tested: an own member is visible wherever its type is. Where a row exists and is not usable in the TU, the requirement match runs again without the extension members the TU cannot see, and its result is not recorded. A matching member that the TU cannot see is SC162E "implemented by an extension this file does not import", with a note at the member and no fix-it. An implementation in the TU that differs from the row's is SC163E "conforms ... through a different implementation here than elsewhere in the program", with notes at both.

A row that does not hold is not recorded: it is one TU's view.

A direct use of an instance that another TU made live is checked once more in each TU, against that TU's view, and reported at that use with no instantiation chain. An instance that already failed is not checked again. An instance reached through another is not checked again either: its rows follow from the bounds of its root.

### Conformance diagnostics

| Code | Condition |
|---|---|
| SC153E | the `requires` clause of a member does not hold at the call |
| SC154E | the default of an interface's own associated type does not meet its bound, checked at the interface |
| SC155E | a qualified requirement call names an interface that no bound on the argument provides |
| SC156E | the concrete argument of a `derives` bound does not derive the record the bound names |
| SC161E | a declared `impl` that lacks only associated types, at its clause; an associated type whose supplied type misses its bounds; two different inherited defaults; a generic arity mismatch; no associated type declared |
| SC162E | a requirement the conformer does not meet at a use: a missing member, constructor or lifecycle requirement; a witness hidden by visibility, or not public with no `impl` in its file; a declared `impl` that does not hold, at its clause |
| SC163E | two implementations of one conformance |

An unmet bound is reported at the use of the instance, with its instantiation chain ([Generics.md](Generics.md#instance-diagnostics)).

A declared `impl I`, on a class, struct or union or on an `extend X impl I`, is checked at its clause. When every requirement that the conformer does not meet is a plain method, of `I` or of an interface that `I` derives, the clause is SC162E, with a note at the declaration of each missing requirement and a fix-it that inserts a stub for each missing method with no member of its name. A member of that name with another signature gets a note and no stub, and so does a requirement with generic parameters. When a missing requirement is of another kind (an associated type, a constructor or lifecycle requirement, a witness the file cannot see), the clause gets the report a use would get: it names the first failure only, a missing associated type first (SC161E), and has no stub.

The check runs against what the declaring file sees: its own members and the extensions of the files it imports. A generic conformer is checked only for what no argument can change: a method requirement with no member of its name, and an associated type that it neither declares nor has a default for. Signatures and bounds that read a type parameter are checked per instance. A declared `impl Copyable` with no `copy` of its own holds, because each COPY instance meets `copy` natively. Not reported at the clause: instances, imported records, interfaces imported from C++, a record nested in a generic, a conformer that depends on an enclosing generic, and a conformance with two implementations.

Two complete implementations of one conformance in different files each hold at their declaration; the clash is SC163E at the use that sees both. A record that is redeclared with the clause is one conformance: it is reported at the clause of the definition when that names the interface, and otherwise at the first redeclaration that does. Only the definition carries the stub fix-it.

A pointer to an interface is rejected: `*I` of a `virtual interface` is SC116E, and `*I` of a plain interface is SC332E, as `I` itself is when used as a type ([SemanticChecks.md](SemanticChecks.md#unsupported-constructs)).

## Interface algebra

`interface F derives (X + (Y - Z)) & W` composes requirement sets. Every interface is normalized into a plain requirement list before binding and conformance see it.

### Syntax

| Form | Meaning |
|---|---|
| `derives <expr>` | the only form; `derives A, B` is sugar for `A + B` |
| `+` | union: both sets are required |
| `-` | difference |
| `&` | intersection: only the shared requirements |
| `( )` | grouping |

`+` and `-` bind tighter than `&`, as in an expression, so `A + B & C` is `(A + B) & C`. Mixing them without parentheses is S085W, with fix-its that insert the parentheses: `derives X + (Y - Z) & W` draws it, and `derives (X + (Y - Z)) & W` is the same composition with no warning. There is no `|`, no `^`, and no complement, since a requirement set has no universe. `interface F impl X` is S087E, with a fix-it that replaces `impl` by `derives`. Removing a single member, as in `X - fn goo`, is S086E: requirements come and go by whole interface.

### Composition

An operand interface is composed before the interface that names it, and a cycle is SC164E. The result is one requirement list per interface, its own members included, so `derives A, B` and `derives A + B` remove duplicates the same way.

Two method requirements are the same element when they agree on the name, the receiver (none, `self`, `const self`), their own generic parameters with their bounds, and the parameter modes and canonical types, with the `Self` of each source read as that of the composed interface and its parameters bound by the arguments written. The return type is not part of identity, except for `op as`. Bounds compare as the set of `impl` and `derives` conjuncts per own parameter, and a requirement that carries a value predicate is identical only to itself. So `A::process<T>(val: T)` and `B::process<T impl Serialize>(val: T)` are two elements, and `A - B` keeps the first.

| Operation | Methods | Associated types (by name) |
|---|---|---|
| `+` | the same identity is one element; the same identity with different return types is SC167E | one element with the union of both bounds; one default is kept; two different defaults are SC168E |
| `-` | removed on identity alone, whatever the return type | removed, whatever its bounds |
| `&` | kept on identity alone | kept with the bounds both state, and with a default only if both give the same |

Other errors: an operand that is not an interface is SC166E, as is `impl V` where `V` is a class; a kept method that names `Self::N` for an associated type the composition removed is SC169E; an interface whose list is empty, a written `interface Marker {}` included, is SC165E, unless an undecided `eval if` remains in it ([Eval.md](Eval.md#deferred-conditions)). An empty interface would constrain nothing, because conformance is structural. The `requires` clause of an operand is not carried into the composition.

Is-a follows from structure: a type that meets `F` meets `X` wherever every requirement of `X` is in the list of `F`. A call to an inherited requirement goes through the bound's interface, not through the interface that declares it ([Witnesses.md](Witnesses.md#rules)).

## Associated types

### Syntax

An associated type is declared inside an interface only. Outside one, a `type` with no `=` is S050E, and an `impl` bound on it is S088E.

```text
type N                      // bare
type N impl X               // bound
type N impl X, Y            // several bounds
type N = usize              // default
type N impl X = Default     // bound and default
type <K impl Hash> M    // generic associated type
```

`type N impl X + Y`, with an interface expression as the bound, is not accepted.

### Naming an associated type

An associated type is named as `Self::N`, as bare `N` inside the interface, and as `T::N` on a parameter with interface bounds. It is always dependent. Inside a generic interface `Self` is the interface over its own parameters. The name is looked up in the bounds: a name that no bound declares is R025E, and one that two bounds declare is R028E. A generic associated type is named with exactly its arity, as in `T::Map<K>`. A path of any depth, such as `H::A::B` or `Self::Item::Inner`, is resolved head by head, in a type and in an expression.

Through a bound composed with `+`, two associated types of one name are one type: a requirement of either operand that names `Self::N` reads the bound's `N`.

### What it is for a type

What `N` is for a conformer `X` is the alias of that name on `X`: a member, an inherited one or an extension's, read through the arguments of `X`. Failing that, and for an explicit conformance only (an `impl` on `X`, an `extend X impl`, or one of an interface that derives it), it is the default, with `Self` read as `X`. The conformance match, the result of a call through a bound and the per-instance fact (`T::Node` is `S` at a call) are the same computation.

A structural conformer must declare every associated type, and the supplied type must meet the associated type's own bounds. A bound that stays dependent is not checked there. A derived interface may give a default to an inherited associated type, as in `interface D derives G { type Node = i64 }`, and a conformer that declares the derived interface takes it. Where two declared interfaces give different defaults for one inherited requirement, neither applies, and conformance fails with SC161E, which names both, unless the conformer declares the type itself. A default must meet its own bounds. For an interface's own associated type that is checked once, at the interface (SC154E); a default that a derived interface gives to an inherited one is checked per conformer.

A generic associated type is supplied by a generic alias of the same arity. The bounds of its parameters are checked at a written use with concrete arguments. An alias of a generic extension that supplies an associated type, as in `extend <I impl It> D<I> impl It { type Item = I::Item }`, is read at the extension's own parameters. A requirement may name `Self::Item?`.

A body uses a value of an associated type only through the bounds of that type: operators, conversions, formatting, null tests and patterns on it follow the rules for a checked parameter ([Generics.md](Generics.md#body-regimes)). Construction, `T::Node{}` or `T::Node(args)`, needs a constructor requirement of that arity in the bounds of the associated type and is SC251E otherwise; the argument types are checked per instance by the backend. A field list is always rejected (SC088E). The members of such a value are exactly those its own bounds declare, at any depth.

A non-generic ADT enum nested in a generic class is SC116E when the lifecycle of its payload is not known until instantiation.

## Builtin operators as witnesses

A builtin type meets an operator requirement through its native operator. The requirement must be a method with no generic parameters and with `const self` (`self` for a compound assignment), its operands all `Self`, and its result the result of the native operator: `void` for a compound assignment, `bool` for a comparison, `Ordering` for `<=>`, and `Self` otherwise.

| Operator | Native on |
|---|---|
| `==` `!=` | integers, floats, `bool`, `char`, the C character types, `byte`, pointers |
| `<` `<=` `>` `>=` | integers, floats, `char`, the C character types, pointers |
| `<=>` | integers, floats, `bool`, `char` |
| `+` `-` `*` `/` | integers, floats |
| `%` `<<` `>>`, unary `~` | integers |
| `&` `\|` `^` | integers, `bool` |
| unary `-` | signed integers, floats |
| unary `+` | integers, floats |
| a compound assignment | wherever its binary operator gives back `Self` |

A comparison requirement is also met through the operator it derives from: `a == b` on a type with only `op <=>` is `(a <=> b) == Equal`, so such a type meets `Eq` and `Ord`, and an `op !=` or `op <` requirement is met by `op ==` or `op <=>`. A declared operator of another shape still wins.

Not granted: `%` on a float, `^^`, anything on `byte` beyond `==` and `!=`, `++` and `--`, and every operator but `==` and `!=` on a float that the library implements as a class (`f8e4m3`, `f8e5m2`, `f256`, `f512`). `!` cannot be a requirement, since it is not overloadable (S045E). A requirement that is not in the table fails with SC162E, as a missing member does. The other requirements of the same interface still need a member or an extension member. An imported C++ record keeps only the `==` grant; its other operators are its members.
