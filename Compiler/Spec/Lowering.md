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

## Rules

- Every node kind that lowering removes has one owning lowering. A range is the one kind with two: a range that a loop iterates is lowered with the loop, and every other range on its own. A node of such a kind that reaches the backend is an internal compiler error. Two leftovers escape that: a null test that its lowering missed is reported under another lowering's name, and a narrowed read of a nullable that its lowering missed is not caught.
- A closure's body is lowered as a function's body is.
- Generators are not lowered, and neither is the destruction at scope exit of a local that nothing ends early. Both are left to the backend ([Codegen.md](Codegen.md#model)).
- The decision tree of a `match` is produced by a check that runs before lowering. Lowering renders the tree and decides nothing about the patterns.

## Families

A lowering belongs to one of three families: sugar, control flow or lifecycle.

### Sugar

A sugar lowering replaces a form with the Kairo it abbreviates. The forms are an implicit conversion through an extension's `op as`, the construction of an enum variant, an expression-bodied function, a `where` group, a field initializer, a tuple, a user operator, named and default arguments, a range, a call of an extension member, a list literal, and a string or byte-string literal. Format strings ([FormatStrings.md](FormatStrings.md#lowering)), the nullable operators ([Nullables.md](Nullables.md)) and the top-level statements of a script ([ScriptMode.md](ScriptMode.md#desugaring)) are specified in their own documents.

- An implicit conversion through an extension's `@implicit op as` becomes the explicit conversion it stands for ([MemberLookup.md](MemberLookup.md#conversion-hop)). An implicit conversion through a member's `op as` is written out at a conversion hop and is otherwise applied by the backend.
- Every construction of a variant of an ADT enum becomes one form, with the payload fields in declaration order. `.V` of a plain enum is the enumerator itself. Where the fields were written in another order and one of them has a side effect, the fields are evaluated in the order written.
- An expression-bodied function becomes the block it abbreviates: `return e` when its written signature has a return type other than `!`, and `e;` otherwise. For a closure the resolved return type decides, so a closure that returns `void` or `!` takes `e;`.
- A `where` group becomes one function. It tests the guards in dispatch order and calls the candidate of the first guard that holds. The last candidate is called without a test.
- A field initializer becomes the field's default value. An initializer that names another member of the object reads that member, which is initialized first.
- A tuple is the generic record of its arity, with one field per element. A tuple written as a type, the type of a tuple literal and a tuple produced by substitution are one type. An index such as `t.1` names a field and is an lvalue.
- `var (a, _, c) = e` evaluates `e` once and binds each name from its field. Where the type of `e` moves and no binder is a pointer binder `*x`, the declaration is a transfer, and a later read of `e` is SC052E. With a `*x` binder the value is read in place, and a plain binder of a part that cannot be copied is SC182E. Destructuring a struct, `var {r, g} = c`, is rejected with SC116E.
- Every user operator that is declared in Kairo, on operands whose types are known, becomes the call that expression typing selected. An operator on a dependent operand stays an operator until the instance. An imported C++ free binary operator stays an operator expression, which the backend resolves. `==` on two values of an ADT enum that declares no comparison compares the variants and calls nothing. A member operator is called on its left operand, and a free operator is called with both operands as its arguments. `x in xs` calls `op in` on its right operand. A comparison that the type does not declare is derived from `op ==` or `op <=>`. A compound assignment calls the compound operator where the type declares it, and otherwise assigns the result of the binary operator, with the left operand evaluated once. The table gives each form and the call it is equivalent to.

| Source | Equivalent to |
|---|---|
| `a + b`, with `op +` a member | `a.op+(b)` |
| `-v`, with `op -` a member | `v.op-()` |
| `a[i]` | `a.op[](i)` |
| `x in xs` | `xs.op in(x)` |
| `a != b`, from `op ==` | `!(a.op==(b))` |
| `a += b`, with `op +=` | `a.op+=(b)` |
| `a += b`, with only `op +` | `a = a.op+(b)`, `a` evaluated once |

