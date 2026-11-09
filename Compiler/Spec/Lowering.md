# Lowering

Lowering reduces the checked tree of a translation unit (TU) to the core, the small set of forms that the backend takes ([Codegen.md](Codegen.md#model)). It runs once per TU and takes the TU from the checked state to the lowered state ([Pipeline.md](Pipeline.md#overview)).

## The core

The core is what a TU consists of after lowering:

- names and member chains;
- calls;
- literals, primitive operators and casts;
- `if`, `while`, `loop` and the C-style `for`;
- `return`, and `break` and `continue` without a label;
- labels, jumps to a label, and a switch whose cases are jumps;
- local declarations and blocks;
- named and anonymous initializers of aggregates, in declaration order;
- array initializer lists, and the construction of a variant of an ADT enum;
- `sizeof` and `alignof`, type traits, and `impl` and `derives` tests;
- `unsafe` blocks;
- `assert` and `static_assert`;
- `yield`;
- `eval` expressions and pack expansions;
- `@cxx::new` and `@cxx::delete`;
- statement expressions, `({ ... })`, whose value is the last statement;
- closures;
- the operations on a panic result that the lowering of `panic` and `try` leaves ([Panic.md](Panic.md));
- a `try` with a C++ exception arm;
- a ranged `for` in the forms that lowering leaves to the backend: over a type pack, over an imported C++ range in a generic body, over a range whose type depends on the instance, and an `eval for`.

A label and a jump can be written as `label!(name)` and `jump!(name)`, which a check rejects in user code (SC116E). The switch and the operations on a panic result have no surface syntax, and only lowering produces them.

