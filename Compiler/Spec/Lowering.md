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
- named and anonymous initializers of aggregates, in declaration order, whatever order the fields are stored in;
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
- Every construction of a variant of an ADT enum becomes one form, with the payload fields in declaration order. `.V` of a plain enum is the enumerator itself. Where the fields were written in another order and one of them has a side effect, the fields are evaluated in the order written. The payload fields run in declaration order, not in the order a variant stores them.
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

- After lowering every call has one positional argument list in parameter order, with two exceptions: the trailing defaults of an imported C++ function are left for the backend to supply, and a type pack stays one argument per element. Explicit arguments are evaluated left to right as written, whatever parameter each one names, and defaults are evaluated after them, in parameter order. A call whose result is a record value or a reference is the exception: its named arguments and defaults are placed without that ordering, so they are evaluated in parameter order. A pack over one type is passed as one slice over an array that lives for the call's full-expression. A call whose callee is chosen per instance is left as written. A call bound to one function whose generic arguments are still dependent gets its defaults like any other call, at those arguments.
- A range becomes the range record of its shape, formed from its bounds in the order written, so `f()..g()` evaluates its left bound first. An open range is valid only as a slice index, or where a `RangeFrom` or `RangeTo` is expected.

| Range | Record |
|---|---|
| `a..b`, `a..=b` | `Range<T>`, with its begin, its end and whether it is inclusive |
| `a..` | `RangeFrom<T>`, with its begin |
| `..b`, `..=b` | `RangeTo<T>`, with its end and whether it is inclusive |
| `..` | `RangeFrom<T>`, beginning at 0, with `T` the expected element type, or `usize` when there is none |

- A call of an extension member becomes a call of the function the extension declares, with the receiver as its first argument ([MemberLookup.md](MemberLookup.md#extensions)). A receiver that is a temporary lives to the end of the full-expression, or to the end of the loop when the call is in a `for` header. A member found on a base class receives the base. A call through an interface bound goes through the bound's witness ([Witnesses.md](Witnesses.md#calls-through-a-bound)).
- A list, set or map literal becomes the construction that expression typing decided for it ([ExprTyping.md](ExprTyping.md#list-literals)): an array, a slice over a backing array, a vector constructed from such a slice, a set or a map. The backing array of a slice literal lives for the full-expression. Where expression typing extends the literal to the lifetime of the variable it initializes, the backing array lives as long as that variable. A vector, set or map literal whose elements cannot be copied takes each element by move.
- A string literal becomes a `string` that borrows the literal's bytes. Escapes are decoded once, into UTF-8, and adjacent parts are concatenated. A byte string becomes a slice of constant bytes, and no `string` is constructed. A literal that is passed as a C string argument stays its bytes.

### Control flow

A control-flow lowering rewrites a statement into the core's conditions, loops, labels and jumps, and fixes the order of evaluation. The forms are the ranged `for`, `match`, and `break` and `continue` with a label. `panic`, `try` and `catch` are specified in [Panic.md](Panic.md).

- A ranged `for` iterates a range, an array `[T; N]`, a slice `[T;]`, a type that declares `op in`, a generator, and an imported C++ range. Only an imported record is iterated through its member or free `begin` and `end`. `op in` is the one way a Kairo type is iterable, so `begin` and `end` on a Kairo class never drive a `for`.
- `a..=b` never computes a value past its upper bound, so `lo..=T::MAX` does not overflow.
- Every temporary that the loop header creates lives until the loop ends: the receiver of the iterated call, its arguments, and what those are made from. Each is destroyed once, after the last iteration, however the loop is left. A record temporary created under an `if`, `else if`, `&&` or `||` arm is destroyed at the loop's end only if the arm ran.
- A plain binder `x` copies the element, or refers to it when its type cannot be copied. Over a generator value, a value whose type moves is moved into `x`, and so are the parts that a list of binders takes. A pointer binder `*x` points at the element, or at a per-iteration copy when the loop is over a range. A tuple binder `(k, v)` binds the tuple element once and each name from its field. A plain binder in a list is a copy of its part, and one whose part cannot be copied is SC182E.
- A `for` over a type pack is not lowered. The backend unrolls it, once per element.
- A `match` evaluates its scrutinee once. A tuple-literal scrutinee is never constructed: each element is evaluated once, in order. A `var` binder copies the part it matches, or refers to it when its type cannot be copied, and a `const` binder refers to it. A `var` binder that is the whole value of its arm is moved out. `break` and `continue` in an arm reach the enclosing loop.
- An exhaustive `match` over an ADT enum or a closed plain enum treats an undeclared value as unreachable. Under `--hardening=enum-tags` such a value traps, except in an ADT enum that is laid out without a tag, whose last variant is taken untested.
- `break L` leaves the loop labeled `L`. `continue L` starts its next iteration.
- Kairo evaluates left to right: a call's receiver and then its arguments as written, a binary operator's left operand and then its right, a subscript's base and then its index, an assignment's place, then its value, then the store, and an initializer's fields as written. The order holds where the expression is written, so a short circuit still skips its right operand and an expression in a loop header still runs once per iteration.
- An earlier operand that is a value is read before a later operand runs, so a later effect does not change it. An operand that is a place, or an lvalue whose type cannot be copied, is taken by reference, and a later operand that writes it is the program's own aliasing. The holes of an f-string are the exception: a `string` hole is still taken by reference, but its bytes are formatted at its turn, so a later hole that writes it does not change what it printed ([FormatStrings.md](FormatStrings.md)).
- A field that reads a local is evaluated before the field that moves it, in the order written. This holds for a local that a later operand assigns, increments, moves or changes through a method. An initializer of a type that depends on a type parameter runs its fields as written in every instance, whichever declaration serves it. A field whose type cannot be moved is built in place; where a declaration that may serve the instance orders such fields otherwise than written, the initializer is SC001E.
- An initializer whose fields cannot all run in declaration order and that holds a value built in place is built field by field in storage of its own, in the order written. That storage is a local (array locals and C-style `for` variables included), or a temporary only borrowed by the full-expression it is made in. Every temporary its field values make lives to the end of that declaration or full-expression. If a field value leaves the build, the fields built so far and the temporaries made so far are destroyed in reverse order of construction. A global whose initializer cannot run as written in a value built whole is built in place the same way, where its declaration stands among the file's globals. Its name refers to that object for the whole program, and before the build has run the object reads as zero-initialized storage. A global whose fields run in declaration order, or can be reordered as values, is unchanged. `thread` globals, array globals, globals with an attribute and a record's `static` fields are not built this way and keep SC001E. A field value whose type is known only per instance of a generic body stays where it is written; the other fields are ordered around it.
- Two calls keep the backend's order of evaluation, because the order cannot be written without changing the result: a call that returns a reference, as an imported C++ function that returns `T&` or `T&&` does, and a call in a generic body whose result type depends on the instance.
- A receiver that is a record temporary lives to the end of the full-expression. Where a call on it returns a pointer and a further call is made on that result, the temporary lives to the end of the statement, so the pointer stays valid.
- A record temporary passed to a `const` parameter lives to the end of the full-expression, also where a later argument's effect makes it be evaluated ahead of the call. A pointer the call returns into it can be read in the same statement: dereferenced, through a field, or passed to another call.

### Lifecycle

A lifecycle lowering makes construction, transfer and destruction explicit. The forms are a constructor that initializes fields before the object exists, a `finally` block, `x.finally()` on a local, and a move out of a local whose moved-from object need not be destroyed. Copies and moves are specified in [Ownership.md](Ownership.md#copy-and-move).

- `finally { body }` runs `body` at the end of its enclosing block, on every exit, in reverse order of declaration with the destruction of the block's other locals. The body reads the enclosing function's locals and parameters in place. Statics and globals are not captured.
- `x.finally()` runs the destructor of the local `x` where it is written, and the end of the scope does not run it again.
- A whole assignment `x = e` to a local that `x.finally()` ended constructs the new value in place: neither the old value's destructor nor an assignment operator runs. The local is usable again, the end of the scope destroys it unless another `x.finally()` ends it, and a second `x.finally()` after the assignment is legal.
- `x.finally()` on a local whose type is a generic parameter, or depends on one, is decided per instance. An instance with a destructor runs it, and a trivially destroyed type runs nothing.
- A local of a destructive type that a real transfer moves out of is not destroyed at the end of its scope ([Ownership.md](Ownership.md#destructive-moves)). A real transfer is a Kairo move construction, move assignment or return of the value into the same type, through a slot whose declaration is known: a variable, an assignment, a by-value parameter, a function's return or a by-value capture. After any other move the moved-from object is destroyed.
- A whole assignment to a local that has been moved from is a construction, and no assignment operator runs. A loop that moves and rebuilds a local runs one destructor per value constructed.
- A field moved out of a local, `var x = p.a`, leaves the other fields to be destroyed one by one, last declared first. This applies only in a function that is neither a method nor generic, where every exit of the scope sees the same fields moved out, each of a destructive type that cannot be copied, and each record on the path is a Kairo class that has no `op finally` of its own, has no base and is not polymorphic, declared in the function's own file and namespace. A move in a method, a closure or a generic body, on some paths only, or out of a class with a destructor keeps the whole local and destroys it whole.

## Monomorphization

Instance enumeration and instance facts follow lowering in each TU's analysis. Both are specified in [Generics.md](Generics.md).
