# Format strings

Document identifier: KS-TLC-0017  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: toolchain  
Page code: FSTR  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

An f-string, such as `f"x={x:>4}"`, compiles to straight-line writes into one buffer when it has at least one hole. One write covers each run of literal text, and one write covers each hole. Nothing is parsed at run time, and nothing is dispatched at run time.

The language reference gives the grammar of a format spec and the meaning of each spec, on its pages about strings and formatting.

## 3 Requirements

### 3.1 Holes

#### 3.1.1 Formatter of each kind of value

FSTR-1 The compiler chooses the formatter of a hole when it types the f-string, unless the hole is deferred (see 3.1.5).

FSTR-2 The kind of the value decides the text that a hole prints, as table 1 lists in 3.1.1.

TABLE 1. Formatter of each kind of value

| The value is | It is formatted |
|---|---|
| a builtin number, `bool`, `char` or `byte` | by the formatter of that type |
| a value of a C character type, such as `c_char` | as its unsigned code |
| a string | as its text |
| a pointer | as the spelling of its pointee type and address, as in `i32 @ 0x1234` |
| a lane vector or a mask | as a list of its lanes, as FSTR-7 states |
| a value of a plain enum | as its underlying integer |
| a record with a `repr` method | through `repr` |
| a record with an `op as` that returns `string` | through that `op as`, as FSTR-3 states |
| a struct with neither, whose stored fields all have a formatter | as `Name { f: v, ... }`, as FSTR-11 states |
| any other record with neither | as the name of its type and its address |

FSTR-3 A record with a `repr` method and an `op as` formats through `repr`. A `?` spec skips the `op as` of a record, also when the record has no `repr`.

FSTR-4 A `repr` counts when it is a method with no parameters that returns `string`.

FSTR-5 A tuple and the list, set and map types of the library are records with neither conversion of table 1.

The f-string `f"{v}"` for a `[i32]` therefore prints `[i32] @` and an address.

FSTR-6 A fixed array that is the value of a hole has no formatter, and the hole is `SC081E`.

FSTR-7 A lane vector or a mask prints as `[`, its lanes from lane 0 with `, ` between them, and `]`.

FSTR-8 Each lane prints as the scalar lane read `v[i]` prints in the same hole with the same spec.

FSTR-9 A lane of a mask prints as `true` or `false`.

FSTR-10 The spec of a lane vector or a mask never pads the brackets or the separators.

FSTR-11 A struct with neither conversion, whose stored fields all have a formatter, prints its fields in declared order as `Name { f: v, ... }`. Each field is formatted as its own hole with the `?` spec.

FSTR-12 Inside the field form of FSTR-11, these fields print as follows:

a. A string or a `char` prints quoted and escaped.

b. A nested struct prints its fields.

c. A nullable prints its value or `null`.

d. A fixed array prints its elements in brackets.


FSTR-13 An empty struct prints as `Name {}`.

FSTR-14 For a struct that prints its fields, `{p}` and `{p:?}` print the same text.

FSTR-15 For a struct that prints its fields, a width, a fill and an alignment pad the whole text. Any other part of a spec is `SC036E`.

FSTR-16 With neither conversion, each of these values prints the name of its type and its address:

a. A class.

b. A union.

c. A tuple.

d. An `ffi` struct.

e. A struct with a field that has no formatter.


FSTR-17 A deferred hole whose instance is a struct prints the same text as a hole of that struct type.

#### 3.1.2 Conversions on a const value

FSTR-18 On a const value `x`, a hole calls `repr` or `op as` as `x.repr()` does. A conversion whose `self` is not `const` is `SC063E` on that value.

KS-MEM-0002 1.0-w01 specifies the rules on `const`.

#### 3.1.3 Specs of a hole

FSTR-19 A spec is `SC036E` when at least one of these holds:

a. The spec is malformed.

b. The kind of the hole does not take the spec.

c. The spec holds a part with no effect.


FSTR-20 The spec of a hole of a lane vector or a mask shall be one that the lane type takes. Any other spec is `SC036E`.

FSTR-21 The program reads the value of a lane hole once, at the turn of the hole, and prints that copy.

FSTR-22 A deferred hole whose instance is a lane vector or a mask prints the same text as a hole of that type.

FSTR-23 A pointer takes a width, a fill, an alignment and `?`, and no other part of a spec.

FSTR-24 The format type `f` applies to the builtin floats except `f256` and `f512`.

#### 3.1.4 Nullable values and generic parameters

FSTR-25 A nullable place that is proven non-null formats as its value.

KS-TYP-0002 1.0-w01 3.3.9 specifies the reads of a place that is proven non-null.

FSTR-26 A nullable place that is not proven non-null stays a `T?` in a hole. A `T?` has no formatter as the value of a hole, and the hole is `SC081E`.

FSTR-27 A checked generic parameter formats through a `repr` or `op as` requirement of its bounds. The hole is deferred when no bound has such a requirement.

KS-GEN-0002 1.0-w01 3.1.2 defines a checked generic parameter.

#### 3.1.5 Deferred holes

FSTR-28 A hole whose type only the instance knows is deferred. The compiler chooses its formatter for each instance.

KS-TLC-0001 1.0-w01 3.1 specifies how one generic body serves its instances.

FSTR-29 The compiler checks a deferred hole in each live instance at the type of that instance, also under `--type-check-only`.

FSTR-30 An instance whose value has no formatter is `SC081E` at the use that makes the instance.

FSTR-31 An instance whose value is const and whose `repr` or `op as` takes a mutable `self` is `SC063E` at the use that makes the instance.

FSTR-32 A deferred hole that prints an address names the type of the instance, as a hole of a concrete type does.

FSTR-33 Where two Kairo types are one backend type, a deferred hole that prints an address names the type as the generic body spells it.

The types `usize` and `u64` are an example, on a target that makes them one type.

FSTR-34 The compiler leaves only an untyped hole to the backend.

FSTR-35 A spec on a deferred hole is `SC080E`.

### 3.2 Evaluation of the holes and the value of an f-string

FSTR-36 The program evaluates the holes of an f-string in source order, each exactly once. The f-string `f"{a()}{b()}"` calls `a` and then `b`.

FSTR-37 The program reads the value of a hole at the turn of the hole. The f-string `f"{G}{bump()}"` reads `G` before `bump` runs.

FSTR-38 A hole that prints an address takes the address at its turn.

FSTR-39 A hole takes a `string` by reference and never copies it.

FSTR-40 The program formats the bytes of a `string` hole at the turn of the hole. A write to the string in a later hole does not show.

FSTR-41 An operand that is a parameter passed by reference names the object of the caller. A later hole that writes the object through a global or a pointer is a later effect on state.

A `const` record parameter, an `@inout` parameter and an `@move` parameter are passed by reference. The rule of FSTR-41 is the same for any other place, and KS-TLC-0007 1.0-w01 specifies the order of effects.

FSTR-42 A temporary that a hole creates lives to the end of the statement that contains the f-string. The program reads every hole before it destroys the temporary.

FSTR-43 The program formats a string that it reads through a pointer into such a temporary from the live object.

FSTR-44 A hole whose type only the instance knows follows the rule of its instance.

FSTR-45 The value of an f-string is a `string`.

FSTR-46 An f-string with no holes is a plain string literal.
