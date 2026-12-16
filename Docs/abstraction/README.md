# Abstraction

- [Interfaces](interfaces/README.md): Interfaces in Kairo: structural conformance, generic interfaces, interface inheritance, operator and constructor requirements, and zero-cost contracts.
  - [Interface Requirements](interfaces/requirements.md): Operator, constructor, static method, and Self return type requirements in Kairo interfaces.
- [Extends](extends.md): Extend blocks for adding methods, operators, static functions, and interface conformance to structs, enums, and classes in Kairo.
- [Generics](generics.md): Generic type parameters in Kairo: how generic bodies are checked, implicit capabilities, kind bounds and interface bounds.
- [Requires Clauses](requires.md): Requires clauses in Kairo: compile-time constraints on functions, types and interfaces, and how they restrict generic code.
- [Where Clauses](where.md): Where clauses in Kairo attach runtime-conditional constraints to declarations. They are evaluated at runtime and can dispatch on values or types.
- [Operator Overloading](operator-overloading.md): Defining operators on user-defined types with fn op methods, including const overloads, special operators, place operators and op finally.
