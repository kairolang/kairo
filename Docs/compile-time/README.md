# Compile time

- [Compile-Time Eval](eval.md): Eval variables, eval functions, eval if, eval for, compile-time evaluation rules, restrictions, and interaction with generics in Kairo.
- [Macros](macros/README.md): Token-level macros, macro definitions, built-in macros, variadic helpers, source location, diagnostics, code generation, and macro hygiene in Kairo.
  - [Built-in Macros](macros/builtin.md): Compiler-provided macros in Kairo - token manipulation, variadic helpers, source location, diagnostics, code generation, conditional checks, and compiler intrinsic macros.
- [Attributes](attributes/README.md): AST-level code transformations, attribute definitions, arguments, expansion order, overloading, built-in attributes, and the std::AST API in Kairo.
  - [Built-in Attributes](attributes/builtin.md): Every attribute the Kairo compiler handles itself - layout, branch hints, diagnostics, unwinding, function hints, calling conventions, enums, conversions, ownership, C++ interop and the global allocator - with arguments, placement rules and examples.
