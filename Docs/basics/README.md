# Basics

- [Primitives](primitives/README.md): Built-in data types in Kairo integers, floats, booleans, characters, strings, pointers, collections, and their semantics.
  - [Lane Vectors](primitives/lane-vectors.md): Lane vector and mask types in Kairo: the 30 vector types and 12 masks, lane-wise operators, comparisons, conversions, the __builtin_simd_ forms, generic code, compile-time evaluation, f-strings, and passing a vector by value.
- [Collections](collections.md): Built-in collection types in Kairo arrays, slices, vectors, list literals, maps, sets, tuples, and function pointers.
- [Variables & Bindings](variables.md): Variable declarations, constants, static, type inference, shadowing, destructuring, const semantics, and scope rules in Kairo.
- [Nullables](nullables.md): `T?` is sugar for `Null<T>`, a built-in type that holds either a value of type `T` or `null`.
- [Operators](operators.md): Arithmetic, comparison, logical, bitwise, assignment, range, null-safe access, operator overloading, and precedence rules in Kairo.
- [Comments & Documentation](comments.md): Comments in Kairo: line and block comments, documentation comments, and the Markdown convention for documenting declarations.
