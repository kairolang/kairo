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

