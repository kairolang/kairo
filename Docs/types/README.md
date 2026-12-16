# Types

- [Type System](type-system/README.md): The Kairo type system: inference, implicit conversions, subtyping, TypeInfo, typeof, nullable nesting, void and never, and function types.
  - [Type Aliases](type-system/type-aliases.md): Type aliases in Kairo: transparent and generic aliases, strict aliasing mode, visibility rules, and restrictions.
- [Structures](structures.md): Struct declarations, brace initialization, memberwise copy, comparison, hashing and printing, field visibility, generics, extends, layout control, and how structs differ from classes in Kairo.
- [Enums](enums/README.md): Enum declarations, discriminants, underlying types, ADT variants with payloads, generics, extends, and enum semantics in Kairo.
  - [Plain Enums](enums/plain.md): Plain enums in Kairo - named integer constants, discriminant values, bit flags, underlying types, casting, and forward declarations.
  - [ADT Enums](enums/adt.md): ADT enums in Kairo - variants with payloads, construction, destructuring with match, memory layout, lifecycle, generic and variadic enums, and casting.
- [Unions](unions.md): Untagged union declarations, memory overlay semantics, trivial-type restriction, generics, and layout rules in Kairo.
- [Classes](classes/README.md): Classes in Kairo: constructors, destructors, lifecycle categories, inheritance, virtual dispatch, abstract classes, generics, visibility and memory layout.
  - [Class Lifecycle](classes/lifecycle.md): Destructors (op finally) and lifecycle categories in Kairo classes: transfer constructors, COPY / MOVE / NON_TRANSFER, the Rule of Three and auto-derived assignment.
  - [Inheritance and Virtual Dispatch](classes/inheritance.md): Class inheritance in Kairo: derives, inheritance visibility, multiple and virtual inheritance, virtual destructors, virtual dispatch, abstract classes and final.
  - [Forward Declarations and Out-of-Line Definitions](classes/out-of-line.md): Forward-declaring Kairo classes and defining their methods, constructors, destructors and operators out of line with Class::method syntax.
