# Statements & expressions

- [Control Flow](control-flow.md): Conditionals, match, loops, labeled breaks, try/catch/finally, panic, assert, jumps, compile-time branching, and branch hints in Kairo.
- [Pattern Matching](pattern-matching.md): match in Kairo: value, enum, ADT, struct, and range patterns, where guards, match expressions, and exhaustiveness.
- [Functions](functions/README.md): Function declarations, parameters, return types, overloading, modifiers, generics, variadic functions, and calling conventions in Kairo.
  - [Default, Named, and Variadic Parameters](functions/parameters.md): Default parameters, named arguments, and variadic functions in Kairo.
  - [Parameter Passing Modes](functions/parameter-modes.md): The `x: T`, `@inout`, and `@move` parameter modes, call-site syntax, and reference returns from C++.
  - [Function Overloading](functions/overloading.md): Overloading by parameter types and modes, tie-breaks, unsafe overloads, and the const overloading restriction.
  - [Generators](functions/generators.md): Generator functions declared with `-> yield T`, generator lifetimes, and special return types.
  - [Function Declarations](functions/declarations.md): Function modifiers, visibility, ABI and linkage, and forward declarations in Kairo.
- [Closures](closures.md): Anonymous functions, capture modes, lambda syntax, and how closures interact with Tether in Kairo.
