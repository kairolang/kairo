# Compile-time evaluation

How the compiler checks and folds `eval` constructs. The language rules (what may be `eval`, the restriction table, eval classes) are in the language reference (eval).

## Evaluation model

The backend evaluates `eval` values ([Codegen.md](Codegen.md#model)). Sema type-checks every eval construct and checks that it is evaluable ([Eval contexts](#eval-contexts)). An `eval` constant needs an initializer (SC185E). A static assert is evaluated by the backend as well, so a condition that only Kairo could evaluate fails there (CL001E).

### What Sema folds

Sema computes a value only where Sema itself decides something from it:

| Consumer | Why Sema needs the value |
|---|---|
| a declaration-scope `eval if`, and one in a body that can be folded | which declarations exist, before name resolution |
| an array extent, `[T; N]` | type identity: `[i32; N]` is `[i32; 3]` |
| a generic value argument, `Buf<N>` | instance identity |
| an enum discriminant, a pattern bound | layout and exhaustiveness |

Floats, strings and aggregates are not folded by Sema: no consumer decides anything from them. What Sema folds is integer arithmetic: integer literals, unary `-` `~` `+`, the builtin `+ - * | & ^ << >>` (and `bitor`, `bitand`, `xor`), parentheses, `as` to an integer type, a `const` or `eval` name or eval field whose initializer folds, an imported C++ `constexpr` variable of integer type, `a.size()` on a fixed array, and, in a discriminant, an earlier variant of the same enum. The arithmetic is exact, except for a shift typed at 64 bits or fewer, which is the run-time shift. Range checks happen at the end.

An array extent is folded during type resolution, before expressions are typed. What folds there is literals, eval names, `+ - * / % << >> | & ^` (and `bitor`, `bitand`, `xor`), unary `-` and `+`, and an `as` over those. `~` in an extent is not folded by Sema: the extent is then a computed value, which the backend evaluates. After substitution, a value whose operands are all values folds.

### Evaluable values

These literals are compile-time values as the initializer of an `eval` binding:

| Literal | As a compile-time value |
|---|---|
| integers, floats, `bool`, `char` | the scalar |
| `[a, b, c]` as `[T; N]` | a constant array |
| `(a, b, c)` | a constant tuple |
| a string literal | a constant `string` over the literal's bytes |
| a vector `[T]`, a set `{a, b}`, a map `{k: v}`, an f-string | none: SC116E |

In the condition of a function-body `eval if`, the iterable of an `eval for` and a `requires` predicate, a tuple literal is reported as a run-time value (SC192E).

### Generic value parameters

A value parameter is written `<eval N: T>`, as in `fn <eval N: i32>` and `class <eval N: usize>`. `<const N: T>` is an error, with a fix-it that rewrites `const` to `eval`. A value argument must be eval-able: a literal, an `eval` name, a value parameter, the binding of an `eval for`, an enum variant, a call of an `eval fn` or of an eval constructor, or an expression of those. A `const` name that is not `eval` is an error, with a fix-it that adds `eval` at its declaration when the declaration is in the user's code.

The type of a value parameter is an integer, a plain enum, or a structural eval class ([Eval classes](#eval-classes)). A class that is not structural is SC183E, and any other type, such as `bool` or a float, is SC116E. A default for a value parameter, `<eval N: usize = 4>`, does not parse. A value parameter used as a type is R023E.

An array whose extent is a value parameter, `[u8; N]` or `[u8; N + 1]`, views as a slice with that expression as its length: in the generic body it slices, passes to a `[const T;]` parameter and returns as a slice.

### Value arguments and extents

The identity of a computed extent or value argument is structural: `[i32; f(3)]` is the same type as `[i32; f(3)]`, and not the same type as `[i32; 3]`, even when `f(3)` is 3. After substitution a value whose operands are all values folds, so `[T; N + 1]` in `Buf<3>` is `[T; 4]`. A computed extent or argument is a non-deduced context.

- A call of a function that is not `eval` in an extent or an argument is SC192E, with a fix-it that adds `eval`. A `const` name there is SC192E too, since a `const` is not evaluated at compile time.
- An extent or an argument that is negative or too wide is SC193E.
- An `eval` constructor call is a value argument, as in `Grid<Pt(2, 3)>`. An eval binding whose initializer is a constructor call over literals or such calls stands for that call, so `Grid<P>` with `eval P = Pt(2, 3)` and `Grid<Pt(2, 3)>` are one type. A binding that an `eval fn` computes is identified by its name.

The binding of an `eval for` is a value inside the loop, so it is usable there as an extent or as a generic argument. Inside an `eval fn` the loop is an ordinary loop, and the binding is not a constant.

`[i32; K]` as a field of the class that declares the eval field `K`, where `K` does not fold, is SC116E at the length, with a note at the constant and a fix-it that moves it to module scope. An eval field that folds is accepted in its own class, and `[i32; Grid::W]` works anywhere.

### Eval classes

A class is an eval class when it has an `eval` constructor; there is no keyword. A struct with no constructors is an eval value when every field is.

- The same eval constructor builds run-time objects from constant arguments.
- `eval fn` methods run at compile time. An eval binding is const, so an eval method on one takes `const self`. A regular method is not callable from an eval context.
- An `eval` field is a class constant: one value per class. Per-object compile-time state is a `var` that the eval constructor sets.
- An eval constant, or a local of an `eval fn`, whose type has a user-written destructor is SC184E: a compile-time object is never destroyed.

An eval class may be the type of a generic value parameter when it is structural: every field is `pub` (an unmarked class field is private), no field is `mutable` or a pointer to mutable memory, the classes of its fields are structural in turn, every constructor of the class itself is `eval`, and it has no destructor. A class that holds a `string` is not structural. Otherwise SC183E names the first offender, through nested fields, with a note at it. An argument is an eval binding or an eval constructor call.

### Requires predicates

A `requires` value predicate, as opposed to a `T impl I` or `T derives B` conjunct, is an eval context. One that reads a run-time value is SC186E "requires expression is not compile-time evaluable", with a label at the run-time part. Its note suggests `where`. A function's predicates are evaluated by the backend, once for a plain function and per instance for a generic one.

## `eval if`

### Folding

An `eval if` whose condition decides which declarations exist is folded by Sema, after import resolution, so that an imported `eval` constant is reachable, and before verification and name resolution, so that no later stage sees an untaken branch, which may name what does not exist on the target.

```kairo
eval if WIDE { eval LINE = 64  fn f() {} } else { eval LINE = 128 }
```

With `WIDE` true, the declarations of the first branch stand where the `eval if` stood, and the other branch contributes nothing.

| Position | Where the taken branch goes |
|---|---|
| file scope | its statements replace the `eval if` |
| module body | its declarations replace it in the module |
| class body | each `var` becomes a field, laid out where the branch is written, and each `fn` a method |
| function body | its statements are spliced into the enclosing block, with no scope of their own; a branch that is decided late stays a block |

In a class branch a binding with no type is SC231E, since a field declares its type. A statement that is not a declaration in a module or class branch is SC231E. An `eval for` in a module or class body is SC116E.

