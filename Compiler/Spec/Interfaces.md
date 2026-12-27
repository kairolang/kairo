# Interfaces

Document identifier: KS-GEN-0003  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: IFACE  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 Subject and related pages

This page specifies how the compiler normalizes interfaces, decides conformance and resolves associated types. The language rules are in the language reference (interfaces, interface requirements). KS-GEN-0004 specifies calls through a bound. KS-GEN-0002 specifies generic instances and their checking.

## 3 Requirements

### 3.1 Conformance

#### 3.1.1 Where conformance is decided

IFACE-1 The compiler decides conformance wherever the `P impl I` bound of a generic meets a concrete argument, and at every declared `impl` clause.

#### 3.1.2 Rows

##### 3.1.2.1 What a row records

IFACE-2 A row belongs to a conformer `X` and an interface instance `I`. It records the declaration on `X` that implements each requirement of the composed list of `I` (see 3.2).

IFACE-3 A candidate is anything that member lookup on `X` finds: an own or inherited member, an extension member, an imported C++ member.

IFACE-4 A candidate is skipped when at least one of these holds:

a. The candidate is an extension member whose bounds `X` does not meet.

b. The candidate is an extension member that the file cannot see.

c. The candidate is not accessible.

d. The `requires` clause of the candidate is false for the instance.


IFACE-5 Three kinds of requirement are met in other ways, as table 1 lists in 3.1.2.1.

TABLE 1. What a row records

| Requirement | Met by |
|---|---|
| a constructor | a constructor of `X` itself, as IFACE-6 states |
| a lifecycle requirement (`@copy fn Copy(self, const other: Self)`, `@move`) | the lifecycle category of `X`, as IFACE-8 states |
| a requirement that no member matches | the requirement itself, in the cases of IFACE-10 |

IFACE-6 A constructor requirement is met by a constructor of `X` itself and never by one of a base. The match is on the parameters after `self`.

IFACE-7 A record that declares no constructor meets a constructor requirement with no parameters. A builtin type meets no constructor requirement.

IFACE-8 A COPY type meets a `@copy` requirement, and a COPY or MOVE type meets a `@move` requirement, builtin types included (see KS-MEM-0002 1.0-w01 3.1).

IFACE-9 A type whose declared `@copy` has a `requires` clause that is false for the instance does not meet `@copy`.

IFACE-10 A requirement that no member matches is met by itself in these cases, which KS-GEN-0004 1.0-w01 3.2 lists:

a. A builtin operator.

b. `op ==` on an imported C++ record.

c. `hash` on a pointer or an imported C++ type.

d. `copy` on a COPY type with no Kairo member `copy`.

e. The `op ==` of `Eq` and the `hash` of `Hash` on a tuple whose elements meet them.

f. The `op ==` of `Eq` and the `hash` of `Hash` on an enum with payloads that has no member for them.


IFACE-11 A member that an imported C++ record declares belongs to C++ and does not count as a member for IFACE-10.

##### 3.1.2.2 Exact match

IFACE-12 The match is exact on canonical types, after `X` replaces `Self` and the arguments of the bound replace the parameters of the interface. All of these are the same:

a. The constness of the receiver.

b. The number, the modes and the types of the parameters.

c. The return type.

d. The calling convention.


IFACE-13 A by-value member meets a `const` requirement only if its type copies. Otherwise it is `SC162E` with a fix-it.

IFACE-14 A method does not match a free function.

IFACE-15 A prefix `++` or `--` does not match a postfix one.

IFACE-16 The generic parameters of a requirement are matched by position, so `fn <U> put(u: U)` and `fn <V> put(v: V)` are one signature.

IFACE-17 An own member of a generic record is matched at the arguments of the instance.

##### 3.1.2.3 Declared impl of a type or an extension, and the fixed array

IFACE-18 A class, a struct, a union or an extension may declare `impl I`.

An array is not copyable.

IFACE-19 A fixed array conforms structurally through its slice view, as KS-TYP-0008 1.0-w01 3.1.5 states.

##### 3.1.2.4 The key of a row and the arguments of a bound

IFACE-20 Rows are keyed on the arguments of the interface, so `impl VectorI<i32>` and `impl VectorI<string>` on one type coexist. There is one row for each key.

IFACE-21 An interface bound shall name every interface argument, as in `T impl VectorI<U>`.

IFACE-22 A bound that names no interface argument is `R032E` when a parameter of the interface has no default.

##### 3.1.2.5 Rows of an instance

IFACE-23 The rows of an instance are the rows of the `impl` bounds of its primary, in bound order. For a member of an extension, the rows of the `impl` bounds of that extension are added.

IFACE-24 One row covers the whole composed list of its interface, inherited requirements included. No row is therefore added for an interface that a bound derives.

IFACE-25 A `derives` bound whose concrete argument does not derive the record it names is `SC156E`.

#### 3.1.3 Program-wide rows, per-TU visibility

IFACE-26 The rows of `X<A> impl I` are the same in every translation unit.

IFACE-27 The rows of an instance are the union of what every translation unit that checked it found. They are in the order in which they were first found.

IFACE-28 Which rows a translation unit may use is a filter on that set. A row is usable in a translation unit when both of these hold:

a. The extension members of the row are in the transitive import set of the translation unit.

b. For a member of a conditional extension, the condition of that extension holds.


IFACE-29 The files of the builtin library always count as imported.

IFACE-30 Only extension members are tested, because an own member is visible wherever its type is.

IFACE-31 Where a row exists and is not usable in the translation unit, the requirement match runs again without the extension members not visible there. The result of this match is not recorded.

IFACE-32 A matching member that the translation unit cannot see is `SC162E`, with a note at the member and no fix-it. The message says `implemented by an extension this file does not import`.

IFACE-33 An implementation in the translation unit that differs from the implementation of the row is `SC163E`, with notes at both. The message says `conforms ... through a different implementation here than elsewhere in the program`.

IFACE-34 A row that does not hold is not recorded, because it is the view of one translation unit.

IFACE-35 A direct use of an instance that another translation unit made live is checked once more in each translation unit, against its own view. A failure is reported at that use with no instantiation chain.

IFACE-36 An instance that already failed is not checked again.

IFACE-37 An instance reached through another one is not checked again either, because its rows follow from the bounds of its root.

#### 3.1.4 Conformance diagnostics

IFACE-38 The conditions of conformance have the diagnostics that table 2 lists in 3.1.4.

TABLE 2. Conformance diagnostics

| Code | Condition |
|---|---|
| `SC153E` | the `requires` clause of a member does not hold at the call |
| `SC154E` | a default that misses its bound as IFACE-39 states |
| `SC155E` | a qualified requirement call as IFACE-40 states |
| `SC156E` | an unmet `derives` bound as IFACE-41 states |
| `SC161E` | a failure on associated types or arity as IFACE-42 states |
| `SC162E` | a requirement the conformer does not meet as IFACE-43 states |
| `SC163E` | two implementations of one conformance |

IFACE-39 `SC154E` is reported when the default of an own associated type of an interface does not meet its bound. It is checked at the interface.

IFACE-40 `SC155E` is reported for a qualified requirement call that names an interface that no bound on the argument provides.

IFACE-41 `SC156E` is reported when the concrete argument of a `derives` bound does not derive the record that the bound names.

IFACE-42 `SC161E` is reported in each of these cases:

a. A declared `impl` lacks only associated types. The report is at the clause.

b. The type supplied for an associated type misses the bounds of that associated type.

c. Two inherited defaults differ.

d. The generic arity does not match.

e. The conformer declares no associated type.


IFACE-43 `SC162E` is reported for a requirement that the conformer does not meet, in each of these cases:

a. A member, a constructor or a lifecycle requirement is missing at a use.

b. A witness is hidden by visibility at a use.

c. A witness is not public at a use, and its file has no `impl`.

d. A declared `impl` does not hold. The report is at the clause.


IFACE-44 An unmet bound is reported at the use of the instance, with the instantiation chain of the instance (see KS-GEN-0002 1.0-w01 3.3.3).

#### 3.1.5 The check of a declared impl

IFACE-45 A declared `impl I`, on a class, a struct, a union or an `extend X impl I`, is checked at its clause.

IFACE-46 The clause is `SC162E`, with a note at the declaration of each missing requirement, when every missing requirement is a plain method. The method is one of `I` or of an interface that `I` derives.

IFACE-47 For IFACE-46, a fix-it inserts a stub for each missing method when the conformer has no member of its name.

IFACE-48 For IFACE-46, a member of that name with another signature gets a note and no stub, and so does a requirement with generic parameters.

IFACE-49 When a missing requirement is of another kind, the clause gets the report that a use gets. The report names the first failure only, a missing associated type first (`SC161E`), and it has no stub.

The other kinds are an associated type, a constructor or lifecycle requirement, and a witness that the file cannot see.

IFACE-50 The check runs against what the declaring file sees: its own members and the extensions of the files that it imports.

IFACE-51 The clause of a generic conformer is checked only for what no argument can change:

a. A method requirement with no member of its name.

b. An associated type that the conformer neither declares nor has a default for.


IFACE-52 Signatures and bounds that read a type parameter are checked for each instance.

IFACE-53 A declared `impl Copyable` with no `copy` of its own holds, because each COPY instance meets `copy` natively.

IFACE-54 The check of the clause does not report these:

a. Instances.

b. Imported records.

c. Interfaces imported from C++.

d. A conformance with two implementations.


IFACE-55 Two complete implementations of one conformance in different files each hold at their declaration. The clash is `SC163E` at the use that sees both.

IFACE-56 A record that is redeclared with the clause is one conformance. It is reported at the clause of the definition when that clause names the interface, and otherwise at the first redeclaration that names it.

IFACE-57 Only the definition carries the fix-it that inserts the stub.

#### 3.1.6 Pointers to interfaces

IFACE-58 A pointer to an interface is rejected: `*I` of a `virtual interface` is `SC116E`, and `*I` of a plain interface is `SC332E`.

IFACE-59 An interface `I` used as a type is `SC332E` too.

KS-TLC-0013 1.0-w01 3.1.36 lists the constructs that are not supported.

### 3.2 Interface algebra

#### 3.2.1 Requirement sets

IFACE-60 A `derives` clause composes requirement sets, as in `interface F derives (X + (Y - Z)) & W`.

IFACE-61 Every interface is normalized into a plain list of requirements before binding and conformance see it.

#### 3.2.2 Syntax

IFACE-62 The composition of interfaces has the forms that table 3 lists in 3.2.2.

TABLE 3. Syntax

| Form | Meaning |
|---|---|
| `derives <expr>` | the only form, where `derives A, B` is sugar for `A + B` |
| `+` | union: both sets are required |
| `-` | difference |
| `&` | intersection: only the shared requirements |
| `( )` | grouping |

IFACE-63 `+` and `-` bind tighter than `&`, as in an expression, so `A + B & C` is `(A + B) & C`.

IFACE-64 A mix of `&` with `+` or `-` without parentheses is `S085W`, with fix-its that insert the parentheses.

EXAMPLE: `derives X + (Y - Z) & W` draws `S085W`. `derives (X + (Y - Z)) & W` is the same composition with no warning.

IFACE-65 There is no `|`, no `^`, and no complement, because a requirement set has no universe.

IFACE-66 `interface F impl X` is `S087E`, with a fix-it that replaces `impl` by `derives`.

IFACE-67 The removal of a single member, as in `X - fn goo`, is `S086E`: requirements come and go by whole interface.

IFACE-121 Every member of an interface is `pub`. `priv` or `prot` on a member, or on a group of members, is `S122E`. A written `pub` has no effect.

#### 3.2.3 Composition

IFACE-68 An operand interface is composed before the interface that names it, and a cycle is `SC164E`.

IFACE-69 The result is one requirement list for each interface, its own members included. `derives A, B` and `derives A + B` therefore remove duplicates the same way.

IFACE-70 Two method requirements are the same element when they agree on all of these:

a. The name.

b. The receiver: none, `self` or `const self`.

c. Their own generic parameters, with the bounds of these parameters.

d. The modes and the canonical types of the parameters.


IFACE-71 For IFACE-70, the `Self` of each source reads as the `Self` of the composed interface. The arguments written bind the parameters of each source.

IFACE-72 The return type is not part of the identity of a requirement, except for `op as`.

IFACE-73 Bounds compare as the set of `impl` and `derives` conjuncts for each own parameter. A requirement that carries a value predicate is identical only to itself.

EXAMPLE: `A::process<T>(val: T)` and `B::process<T impl Serialize>(val: T)` are two elements, and `A - B` keeps the first.

IFACE-74 Each operation acts on methods and on associated types as table 4 lists in 3.2.3. Associated types are compared by name.

TABLE 4. Composition

| Operation | Methods | Associated types (by name) |
|---|---|---|
| `+` | as IFACE-75 states | as IFACE-76 states |
| `-` | removed on identity alone, and a different return type is `SC167E` | removed, whatever its bounds |
| `&` | kept on identity alone, and a different return type is `SC167E` | as IFACE-77 states |

IFACE-75 Under `+`, two methods of the same identity are one element. The same identity with different return types is `SC167E`.

IFACE-76 Under `+`, two associated types of one name are one element with the union of both bounds. One default is kept, and two different defaults are `SC168E`.

IFACE-77 Under `&`, an associated type is kept with the bounds that both state, and with a default only if both give the same one.

IFACE-78 An operand that is not an interface is `SC166E`, as is `impl V` where `V` is a class.

IFACE-79 A kept method that names `Self::N` for an associated type that the composition removed is `SC169E`.

IFACE-80 An interface whose list is empty is `SC165E`, a written `interface Marker {}` included, unless an undecided `eval if` remains in it (see KS-SYN-0002 1.0-w01 3.2.3).

RATIONALE: An empty interface constrains nothing, because conformance is structural.

IFACE-81 The `requires` clause of an operand is not carried into the composition.

#### 3.2.4 Is-a from structure, and inherited requirements

IFACE-82 Is-a follows from structure: a type that meets `F` meets `X` wherever every requirement of `X` is in the list of `F`.

IFACE-83 A call to an inherited requirement goes through the interface of the bound, and not through the interface that declares it (see KS-GEN-0004 1.0-w01 3.2).

### 3.3 Associated types

#### 3.3.1 Syntax

IFACE-84 An associated type is declared inside an interface only. Outside an interface, a `type` with no `=` is `S050E`, and an `impl` bound on a `type` is `S088E`.

IFACE-85 The declaration of an associated type has one of these forms:

```text
type N                      // bare
type N impl X               // bound
type N impl X, Y            // several bounds
type N = usize              // default
type N impl X = Default     // bound and default
type <K impl Hash> M    // generic associated type
```


IFACE-86 `type N impl X + Y`, with an interface expression as the bound, is not accepted.

#### 3.3.2 Naming an associated type

IFACE-87 An associated type is named as `Self::N`, as bare `N` inside the interface, and as `T::N` on a parameter with interface bounds.

IFACE-88 An associated type is always dependent. Inside a generic interface, `Self` is the interface over its own parameters.

IFACE-89 The name of an associated type is looked up in the bounds. A name that no bound declares is `R025E`, and a name that two bounds declare is `R028E`.

IFACE-90 A generic associated type is named with exactly its arity, as in `T::Map<K>`.

IFACE-91 A path of any depth, such as `H::A::B` or `Self::Item::Inner`, is resolved head by head, in a type and in an expression.

IFACE-92 Through a bound composed with `+`, two associated types of one name are one type. A requirement of either operand that names `Self::N` reads the `N` of the bound.

#### 3.3.3 What an associated type is for a conformer

IFACE-93 What `N` is for a conformer `X` is the alias of that name on `X`, read through the arguments of `X`. The alias is a member, an inherited member or a member of an extension.

IFACE-94 When `X` has no alias of that name and the conformance is explicit, `N` is the default, with `Self` read as `X`.

IFACE-95 A conformance is explicit when it is one of these:

a. An `impl` on `X`.

b. An `extend X impl`.

c. An `impl` on `X` or an `extend X impl` of an interface that derives the interface.


IFACE-96 The conformance match, the result of a call through a bound and the fact for each instance are the same computation. An example of such a fact is that `T::Node` is `S` at a call.

IFACE-97 A structural conformer shall declare every associated type.

IFACE-98 The supplied type shall meet the own bounds of the associated type. A bound that stays dependent is not checked there.

IFACE-99 A derived interface may give a default to an inherited associated type, as in `interface D derives G { type Node = i64 }`. A conformer that declares the derived interface takes this default.

IFACE-100 Where two declared interfaces give different defaults for one inherited requirement, neither default applies. Conformance fails with `SC161E`, which names both defaults, unless the conformer declares the type itself.

IFACE-101 A default shall meet its own bounds.

IFACE-102 The default of an own associated type of an interface is checked once, at the interface (`SC154E`). A default that a derived interface gives to an inherited associated type is checked for each conformer.

IFACE-103 A generic associated type is supplied by a generic alias of the same arity. The bounds of its parameters are checked at a written use with concrete arguments.

IFACE-104 An alias of a generic extension that supplies an associated type is read at the own parameters of the extension.

EXAMPLE: `extend <I impl It> D<I> impl It { type Item = I::Item }` supplies such an alias.

IFACE-105 A requirement may name `Self::Item?`.

#### 3.3.4 Values of an associated type

IFACE-106 A body uses a value of an associated type only through the bounds of that type. Operators, conversions, formatting, null tests and patterns on it follow the rules for a checked parameter (see KS-GEN-0002 1.0-w01 3.1.2).

IFACE-107 The construction `T::Node{}` or `T::Node(args)` is `SC251E` unless the bounds of the associated type have a constructor requirement of that arity.

IFACE-108 The backend checks the argument types of such a construction for each instance.

IFACE-109 A field list in such a construction is always rejected (`SC088E`).

IFACE-110 The members of a value of an associated type are exactly the members that its own bounds declare, at any depth.

### 3.4 Builtin operators as witnesses

IFACE-111 A builtin type meets an operator requirement through its native operator, as table 5 lists in 3.4.

TABLE 5. Builtin operators as witnesses

| Operator | Native on |
|---|---|
| `==` `!=` | integers, floats, `bool`, `char`, the C character types, `byte`, pointers |
| `==` `!=`, also | plain enums, and a `T?` whose `T` has them |
| `<` `<=` `>` `>=` | integers, floats, `char`, the C character types, pointers |
| `<=>` | integers, floats, `bool`, `char` |
| `+` `-` `*` `/` | integers, floats |
| `%` `<<` `>>`, unary `~` | integers |
| `&` `\|` `^` | integers, `bool` |
| unary `-` | signed integers, floats |
| unary `+` | integers, floats |
| a compound assignment | wherever its binary operator gives back `Self` |

IFACE-112 The operator requirement shall be a method that meets all of these:

a. It has no generic parameters.

b. Its receiver is `const self`, or `self` for a compound assignment.

c. All its operands are `Self`.

d. Its result is the result of the native operator.


IFACE-113 The result of the native operator is `void` for a compound assignment, `bool` for a comparison, `Ordering` for `<=>`, and `Self` otherwise.

IFACE-114 A comparison requirement is also met through the operator that it derives from. An `op !=` or `op <` requirement is met by `op ==` or `op <=>`.

EXAMPLE: `a == b` on a type with only `op <=>` is `(a <=> b) == Equal`, so such a type meets `Eq` and `Ord`.

IFACE-115 A declared operator of another shape still wins over IFACE-114.

IFACE-116 These operators are not granted:

a. `%` on a float.

b. `^^`.

c. Anything on `byte` beyond `==` and `!=`.

d. `++` and `--`.

e. Every operator but `==` and `!=` on a float that the library implements as a class (`f8e4m3`, `f8e5m2`, `f256`, `f512`).


IFACE-117 `!` cannot be a requirement, because it is not overloadable (`S045E`).

IFACE-118 A requirement that is not in table 5 fails with `SC162E`, as a missing member does.

IFACE-119 The other requirements of the same interface still need a member or an extension member.

IFACE-120 An imported C++ record keeps only the `==` grant. Its other operators are its members.

## 5 Current behavior

### 5.1 Enums nested in a generic class

A non-generic ADT enum nested in a generic class is `SC116E` when the lifecycle of its payload is not known until instantiation.
