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
| a requirement no member matches | the requirement itself, in the cases [Witnesses.md](Witnesses.md#rules) lists: a builtin operator, `op ==` on an imported C++ record, `hash` on a pointer or an imported C++ type, and `copy` on a COPY type with no member `copy` |

The match is exact on canonical types, after `Self` is replaced by `X` and the interface's parameters by the arguments of the bound: the same receiver constness, parameter count, modes and types, the same return type and the same calling convention. A method does not match a free function, and prefix `++` or `--` does not match postfix. The generic parameters of a requirement are matched by position, so `fn <U> put(u: U)` and `fn <V> put(v: V)` are one signature. An own member of a generic record is matched at the arguments of the instance.

A class, a struct or a union may declare `impl I`, and so may an extension. An array is not copyable.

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

Not granted: `%` on a float, `^^`, anything on `byte` beyond `==` and `!=`, `++` and `--`, and every operator but `==` and `!=` on a float that the library implements as a class (`f8e4m3`, `f8e5m2`, `f256`, `f512`). `!` cannot be a requirement, since it is not overloadable (S045E). A requirement that is not in the table fails with SC162E, as a missing member does. The other requirements of the same interface still need a member or an extension member. An imported C++ record keeps only the `==` grant; its other operators are its members.
