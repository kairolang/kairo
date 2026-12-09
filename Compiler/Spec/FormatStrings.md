# Format strings

An f-string, such as `f"x={x:>4}"`, is compiled to straight-line writes into one buffer: one write per run of literal text and one write per hole. Nothing is parsed and nothing is dispatched at run time. The grammar of a format spec and what each spec means are in the language reference (strings, formatting).

## Holes

How each hole is formatted is decided when the f-string is typed, except for a deferred hole (below):

| The value is | It is formatted |
|---|---|
| a builtin number, `bool`, `char` or `byte` | by the formatter of that type |
| a string | as its text |
| a pointer | as the spelling of the pointee type and its address, as in `i32 @ 0x1234` |
| a lane vector or mask | as `[` lane 0 `, ` lane 1 ... `]`, each lane formatted as the scalar lane read `v[i]` would be in the same hole with the same spec; a mask lane is `true` or `false`. The spec never pads the brackets or the separators |
| a value of a plain enum | as its underlying integer |
| a record with a `repr` method | through `repr` |
| a record with an `op as` that returns `string` | through that `op as`; a `?` spec skips it |
| a struct with neither, each of whose stored fields has a formatter | as `Name { f: v, ... }`: the fields in declared order, each formatted as its own hole with the `?` spec |
| any other record with neither | as the name of its type and its address |

`repr` is preferred to `op as`. A `repr` counts when it is a method with no parameters that returns `string`. A tuple and the list, set and map types of the library are records with neither, so `f"{v}"` for a `[i32]` is `[i32] @` and an address. A fixed array has no formatter (SC081E).

In the field form a string or a `char` is quoted and escaped, a nested struct prints its fields, a nullable prints its value or `null`, and a fixed array prints its elements in brackets. An empty struct is `Name {}`. `{p}` and `{p:?}` print the same text, and a width, fill and alignment pad the whole of it; any other part of a spec is SC036E. A class, a union, a tuple, an `ffi` struct and a struct with a field that has no formatter are records with neither. The same text is printed for a deferred hole whose instance is a struct.

On a const value the hole calls `repr` or `op as` as `x.repr()` does: one whose `self` is not `const` is SC063E ([Ownership.md](Ownership.md)).

A spec that is malformed, or that the kind of the hole does not take, is SC036E; on a lane vector or mask the spec must be one the lane type takes. The value of a lane hole is read once, at the hole's turn, and printed from that copy. A deferred hole whose instance is a lane vector or mask prints the same text. A pointer takes no spec other than `?`.

A nullable place that is proven non-null formats as its value ([Nullables.md](Nullables.md#narrowed-reads)); an unproven one stays a `T?`, which has no formatter (SC081E). A checked generic parameter formats through a `repr` or `op as` requirement of its bounds ([Generics.md](Generics.md#body-regimes)), and its hole is deferred when no bound has one.

A hole whose type only the instance knows is deferred: the formatter is chosen for each instance ([Codegen.md](Codegen.md#model)), and each live instance is checked at its own type, under `--type-check-only` as well: an instance whose value has none is SC081E at the use that makes the instance. So is an instance whose value is const and whose `repr` or `op as` takes a mutable `self` (SC063E). An address print names the instance's type, as a concrete hole does. Where two Kairo types are one backend type (`usize` and `u64` on a target that makes them one), it names the type as the generic body spells it. Only an untyped hole is left to the backend. A spec on a deferred hole is SC080E.

## Lowering

The holes of an f-string run in source order, each once, so `f"{a()}{b()}"` calls `a` and then `b`. A value is read at its hole's turn, so `f"{G}{bump()}"` reads `G` before `bump` runs, and a hole printed by address takes its address at its turn. A `string` hole is taken by reference and never copied, and its bytes are formatted at its turn, so a write to it in a later hole does not show. An operand that is a parameter passed by reference (a `const` record parameter, an `@inout` or `@move` one) names the caller's object, so a later hole that writes it through a global or a pointer is a later effect on state, as for any other place ([Lowering.md](Lowering.md)). A temporary a hole creates lives to the end of the f-string: a string read through a pointer into it is formatted from the live object, and the temporary is destroyed after every hole has been read. A hole whose type only the instance knows follows its instance's rule. The value of an f-string is a `string`. An f-string with no holes is a plain string literal.
