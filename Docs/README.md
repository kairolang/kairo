# Kairo Language Reference

The reference in reading order, one folder per topic. The same pages, with search, are at
[www.kairolang.org/docs/language](https://www.kairolang.org/docs/language/), next to the
[toolchain](https://www.kairolang.org/docs/toolchain/), the [library](https://www.kairolang.org/docs/library/) and the
[status of each feature](https://www.kairolang.org/docs/status/). These pages describe 0.3.3 and what has landed since.

This folder is a copy. The pages are edited in
[kairolang/kairo-docs](https://github.com/kairolang/kairo-docs), and the next sync replaces what is here.

## Basics

- [Primitives](basics/primitives/README.md): Built-in data types in Kairo integers, floats, booleans, characters, strings, pointers, collections, and their semantics.
  - [Lane Vectors](basics/primitives/lane-vectors.md): Lane vector and mask types in Kairo: the 30 vector types and 12 masks, lane-wise operators, comparisons, conversions, the __builtin_simd_ forms, generic code, compile-time evaluation, f-strings, and passing a vector by value.
- [Collections](basics/collections.md): Built-in collection types in Kairo arrays, slices, vectors, list literals, maps, sets, tuples, and function pointers.
- [Variables & Bindings](basics/variables.md): Variable declarations, constants, static, type inference, shadowing, destructuring, const semantics, and scope rules in Kairo.
- [Nullables](basics/nullables.md): `T?` is sugar for `Null<T>`, a built-in type that holds either a value of type `T` or `null`.
- [Operators](basics/operators.md): Arithmetic, comparison, logical, bitwise, assignment, range, null-safe access, operator overloading, and precedence rules in Kairo.
- [Comments & Documentation](basics/comments.md): Comments in Kairo: line and block comments, documentation comments, and the Markdown convention for documenting declarations.

## Statements & expressions

- [Control Flow](expressions/control-flow.md): Conditionals, match, loops, labeled breaks, try/catch/finally, panic, assert, jumps, compile-time branching, and branch hints in Kairo.
- [Pattern Matching](expressions/pattern-matching.md): match in Kairo: value, enum, ADT, struct, and range patterns, where guards, match expressions, and exhaustiveness.
- [Functions](expressions/functions/README.md): Function declarations, parameters, return types, overloading, modifiers, generics, variadic functions, and calling conventions in Kairo.
  - [Default, Named, and Variadic Parameters](expressions/functions/parameters.md): Default parameters, named arguments, and variadic functions in Kairo.
  - [Parameter Passing Modes](expressions/functions/parameter-modes.md): The `x: T`, `@inout`, and `@move` parameter modes, call-site syntax, and reference returns from C++.
  - [Function Overloading](expressions/functions/overloading.md): Overloading by parameter types and modes, tie-breaks, unsafe overloads, and the const overloading restriction.
  - [Generators](expressions/functions/generators.md): Generator functions declared with `-> yield T`, generator lifetimes, and special return types.
  - [Function Declarations](expressions/functions/declarations.md): Function modifiers, visibility, ABI and linkage, and forward declarations in Kairo.
- [Closures](expressions/closures.md): Anonymous functions, capture modes, lambda syntax, and how closures interact with Tether in Kairo.

## Types

- [Type System](types/type-system/README.md): The Kairo type system: inference, implicit conversions, subtyping, TypeInfo, typeof, nullable nesting, void and never, and function types.
  - [Type Aliases](types/type-system/type-aliases.md): Type aliases in Kairo: transparent and generic aliases, strict aliasing mode, visibility rules, and restrictions.
- [Structures](types/structures.md): Struct declarations, brace initialization, memberwise copy, comparison, hashing and printing, field visibility, generics, extends, layout control, and how structs differ from classes in Kairo.
- [Enums](types/enums/README.md): Enum declarations, discriminants, underlying types, ADT variants with payloads, generics, extends, and enum semantics in Kairo.
  - [Plain Enums](types/enums/plain.md): Plain enums in Kairo - named integer constants, discriminant values, bit flags, underlying types, casting, and forward declarations.
  - [ADT Enums](types/enums/adt.md): ADT enums in Kairo - variants with payloads, construction, destructuring with match, memory layout, lifecycle, generic and variadic enums, and casting.
- [Unions](types/unions.md): Untagged union declarations, memory overlay semantics, trivial-type restriction, generics, and layout rules in Kairo.
- [Classes](types/classes/README.md): Classes in Kairo: constructors, destructors, lifecycle categories, inheritance, virtual dispatch, abstract classes, generics, visibility and memory layout.
  - [Class Lifecycle](types/classes/lifecycle.md): Destructors (op finally) and lifecycle categories in Kairo classes: transfer constructors, COPY / MOVE / NON_TRANSFER, the Rule of Three and auto-derived assignment.
  - [Inheritance and Virtual Dispatch](types/classes/inheritance.md): Class inheritance in Kairo: derives, inheritance visibility, multiple and virtual inheritance, virtual destructors, virtual dispatch, abstract classes and final.
  - [Forward Declarations and Out-of-Line Definitions](types/classes/out-of-line.md): Forward-declaring Kairo classes and defining their methods, constructors, destructors and operators out of line with Class::method syntax.

## Abstraction

- [Interfaces](abstraction/interfaces/README.md): Interfaces in Kairo: structural conformance, generic interfaces, interface inheritance, operator and constructor requirements, and zero-cost contracts.
  - [Interface Requirements](abstraction/interfaces/requirements.md): Operator, constructor, static method, and Self return type requirements in Kairo interfaces.
- [Extends](abstraction/extends.md): Extend blocks for adding methods, operators, static functions, and interface conformance to structs, enums, and classes in Kairo.
- [Generics](abstraction/generics.md): Generic type parameters in Kairo: how generic bodies are checked, implicit capabilities, kind bounds and interface bounds.
- [Requires Clauses](abstraction/requires.md): Requires clauses in Kairo: compile-time constraints on functions, types and interfaces, and how they restrict generic code.
- [Where Clauses](abstraction/where.md): Where clauses in Kairo attach runtime-conditional constraints to declarations. They are evaluated at runtime and can dispatch on values or types.
- [Operator Overloading](abstraction/operator-overloading.md): Defining operators on user-defined types with fn op methods, including const overloads, special operators, place operators and op finally.

## Conversions

- [Casting](conversions/README.md): Explicit type conversions with as, numeric truncation, pointer casts, downcasting, provenance rules, cast safety rules, and user-defined conversions in Kairo.
  - [Implicit Conversions](conversions/implicit.md): Conversions Kairo applies without as numeric widening and derived-to-base pointer upcasts.
  - [Kairo Primitive Conversion Lattice](conversions/conversion-lattice.md): Normative specification for implicit and explicit conversions between primitive types.

## Memory & concurrency

- [Pointers & Raw Pointers](memory/pointers.md): Pointers in Kairo: safe and unsafe raw pointers, null semantics, pointer arithmetic, smart pointer promotion, void and double pointers, and safety rules.
- [Ownership](memory/ownership.md): Transfer semantics, pointer aliasing, closure captures, and destruction order in Kairo's ownership model.
- [Moves](memory/moves.md): Moves in Kairo: move-only types as affine types, what the move checker catches and what it does not, and destructive moves.
- [Tether](memory/tether/README.md): Tether, Kairo's compile-time proof engine for pointer safety: bounds, provenance, lifetime, ownership and data-race freedom proved over the whole program.
  - [Proof Model](memory/tether/proof-model.md): How Tether proves a dereference safe: the dereference obligation, the proof lattice, and the per-clause residual table.
  - [Bounds and Provenance](memory/tether/bounds.md): Tether's bounds and use-after-free analysis: pointer arithmetic, hoisting, one-past-the-end, provenance and epochs, and interior pointers.
  - [Ownership and Promotion](memory/tether/promotion.md): How Tether promotes heap pointers to std::Unique, std::Shared or std::Weak, and how stack-pointer escapes are reported and fixed.
  - [Threading](memory/tether/threading.md): Tether's threading analysis: strict mode inside a task's extent, the race-freedom rule set, and sharing syntax for closures and async functions, analysis levels, and thread crossing through C and C++ calls.
  - [Tether Internals](memory/tether/internals.md): Tether at the edges: C/C++ interop, generic code, .amt summaries, and soundness and testing.
- [Allocators](memory/allocators.md): Global, scoped and freestanding allocators in Kairo, the static Allocator interface, and how allocators meet C++.
- [Unsafe](memory/unsafe.md): Unsafe blocks, unsafe pointers, unsafe functions, Tether suspension, forget, and the safety boundary model in Kairo.
- [Concurrency](memory/concurrency.md): Async/await, spawn, yield, coroutines, atomic types, thread-local storage, and synchronization primitives in Kairo.

## Errors

- [Panic](errors/panic.md): The panic specifier, error types and op panic, inferred and declared panic sets, try/catch exhaustiveness, panic propagation, main and crash!, and zero-cost codegen in Kairo.
- [Diagnostics](errors/diagnostics.md): Kairo compiler error messages explained: arrays, slices, overload resolution, default arguments, lifecycle, enums, scripts and value arms, and how to fix each one.

## Compile time

- [Compile-Time Eval](compile-time/eval.md): Eval variables, eval functions, eval if, eval for, compile-time evaluation rules, restrictions, and interaction with generics in Kairo.
- [Macros](compile-time/macros/README.md): Token-level macros, macro definitions, built-in macros, variadic helpers, source location, diagnostics, code generation, and macro hygiene in Kairo.
  - [Built-in Macros](compile-time/macros/builtin.md): Compiler-provided macros in Kairo - token manipulation, variadic helpers, source location, diagnostics, code generation, conditional checks, and compiler intrinsic macros.
- [Attributes](compile-time/attributes/README.md): AST-level code transformations, attribute definitions, arguments, expansion order, overloading, built-in attributes, and the std::AST API in Kairo.
  - [Built-in Attributes](compile-time/attributes/builtin.md): Every attribute the Kairo compiler handles itself - layout, branch hints, diagnostics, unwinding, function hints, calling conventions, enums, conversions, ownership, C++ interop and the global allocator - with arguments, placement rules and examples.

## Program structure

- [Modules](modules/README.md): How Kairo modules work: file-to-module mapping, scripts, library entry files, module namespaces, visibility, circular dependencies and module reopening.
- [Imports](modules/imports.md): How imports work in Kairo: bringing names from other modules into scope, import forms, resolution semantics, visibility rules and FFI header imports.

## Interop

- [C & C++ Interoperability](interop/README.md): Bidirectional C and C++ interop in Kairo: the kairo and kcc drivers, FFI imports, templates, allocators, ownership and the kld ABI contract.
  - [kairo, kcc & Cross-compilation](interop/toolchain.md): The Kairo toolchain model: the kairo and kcc drivers, the pinned Clang, cross-compilation with curated sysroots, and compiler flags across the C++ boundary.
  - [Calling C and C++ from Kairo](interop/calling.md): Importing C and C++ headers with ffi, operators and argument conversions on C++ types, linkage, namespace mapping, inline assembly, pointers and references, strings, and templates and concepts.
  - [Using Kairo in C++](interop/exposing.md): Exposing Kairo to C++: including .k files with kcc, generated per-module headers, how Kairo declarations and generics appear in C++, and tuples across the boundary.
  - [Allocators & Ownership](interop/memory.md): How heap ownership crosses the C++ boundary: class-specific operator new and delete, the global allocator, CxxNewAllocator, and ownership and lifetime annotations in generated headers.
  - [Exceptions & Panics](interop/exceptions.md): How Kairo panics and C++ exceptions meet at the boundary: catching C++ exceptions in Kairo, why Kairo never throws, and converting Kairo results to exceptions on the C++ side.
  - [ABI Contract & Verification](interop/abi.md): The Kairo C++ ABI contract: link-time ABI verification with kld, name mangling, platform ABI compatibility, stability across compiler stages, and declaration ordering in emitted headers.
