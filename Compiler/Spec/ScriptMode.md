# Script mode

A script is a root file whose top level holds statements and no `fn main`. It is compiled as an ordinary program: the statements become the body of an implicit `fn main() -> i32`, and every top-level binding stays a global. The language rules are in the language reference (modules, scripts).

## Script files

### Which file is a script

A file is a script when all three hold:

- it is a root: a file that the compiler was asked to compile. A command-line input is a root, one given to `kcc` included. A file reached through an import, or a `.k` file that a C++ input includes, is never a root;
- it has at least one top-level statement;
- it has no `fn main`.

A binding (`var`, `const`, `static`, `thread`, `eval`) is not a statement, except a destructuring binding, `var (a, b) = f()`, which counts as one. A file of declarations and bindings only, `var g = load()` included, is a library or an ordinary program and is left as it is: a global there whose initializer is not constant is initialized before `main` runs. Everything else at the top level is a statement: an expression, an `if`, a loop, a `return`, a block, a `finally`.

A top-level statement in a file that is not a root is SC234E ("a top-level statement runs only in the program's root file; this file is imported as a module"). A root that has both `fn main` and top-level statements is SC234E at the first statement, with a note at `main`: the statements would never run.

### Several inputs

Each command-line input may be a script. When the inputs are linked, two scripts are SC142E at the first statement of the second, with a note at the first. Without a link (`-c`, `--type-check-only`, `kcc -c`) several scripts are legal. A script linked with a file that defines `main`, in Kairo or in C++, is left to the linker's duplicate-symbol error. An input that another input imports is analysed as a module, whatever the order of the inputs, so a statement in it is SC234E.

### Redeclaration

Two top-level bindings of one name are R029E ([NameResolution.md](NameResolution.md#declaration-validation)). When both are variables at file scope, the error carries a fix-it that renames the second to the first `<name>N`, with N from 2, that names nothing in the file. This applies to every file, a script or otherwise.

A top-level `var _`, `const _` or `static _` is a discard: it binds no name and redefines nothing, so a file may hold any number of them. Each is still a global with its own storage and initializer, and `_` cannot be read (R020E).

### Constant and deferred initializers

A top-level binding of a script is deferred when its initializer has to run at its source line. A binding is not deferred when it is `eval`, when it is `thread`, when it has no initializer, or when its initializer is constant:

- an integer, float, `char`, `bool` or `null` literal;
- a string literal that is not an f-string;
- `sizeof` or `alignof`;
- an integer that folds and fits the declared type, such as `-1`, `1 << 4` or an `eval` name;
- a list literal that initializes a fixed array and whose every element is constant, nested arrays included.

Every other initializer is deferred: a call or any other list literal, for example.

## Desugaring

The top-level statements of a script become, in order, the body of an implicit public `fn main() -> i32`. Each top-level binding stays a global and is never a local of `main`, because functions in the file name it. The initializer of a deferred binding runs at the position of the binding in `main`.

The errors of this section are reported under `--type-check-only` as well.

### Deferred bindings that are not supported

Three shapes are SC235E:

- a deferred binding of fixed-array type, as in `var a: [i32; 2] = [1, f()]`. The note suggests a list literal of constants and assigning the elements afterwards;
- a deferred binding whose type, declared or inferred, is itself nullable, as in `var g: i32? = find()`. The note suggests `= null` and an assignment on the next line;
- a top-level destructuring binding, as in `var (a, b) = f()`.

### Reads

A read of a deferred global `g` depends on where it stands:

| Where | The read |
|---|---|
| in the top-level code, in a statement after the line of `g` | is an ordinary read: the order of the statements proves that `g` has its value |
| in the top-level code, at or before the line of `g`, its own initializer included | is SC236E "script variable 'g' is read before the line that gives it a value has run", with a note at the binding |
| anywhere else: another function, a method, the body of any closure (one written in the top-level code included), the initializer of a global that is not deferred | is checked at run time |

A read that fails its run-time check is a crash ([Panic.md](Panic.md#crashes-are-not-panics)), with the message "script variable 'g' used before its line ran (`<file>`:`<line>`)". The check is present in every build mode, because the order of calls cannot be proven.

The body of a closure is always checked, even when the closure is written in the top-level code: it runs when it is called. The rule is positional: a write `g = 5` before the line of the binding does not make a later read before that line legal.

A whole-object write `g = e` as a statement of the top-level code, with the builtin assignment, is not a read for the table above: it is no SC236E, and it assigns the global with no run-time check.

### Reads through calls

A direct call from the top-level code, made before the line of `g`, of a function in the same file whose body reads `g` on every path is SC236E at the call ("'f' reads script variable 'g' before the line that gives it a value has run"), with notes at the read and at the binding.

A read is on every path when it is in no branch body, loop body, `match` arm, `try`, right operand of `&&`, `||` or `??`, or closure, and when no `return`, `panic` or `jump!` precedes it in source order. The part of a construct that runs whenever the construct does counts with the construct: the condition of an `if` or a `while`, the scrutinee of a `match`, the iterable of a `for`, the initializer of a C-style `for`, the condition of an `if` expression, the left operand of a short-circuit operator. A `try` has no such part. A call anywhere in a top-level statement, outside a closure, counts, even under an `if`: if it runs, it reads.

Only one level is followed: a function `relay` that calls a function `report` that reads `g` is left to the run-time check. Method calls and calls through values are not followed.

### Destruction

The deferred globals are destroyed on every exit from the top-level code (a top-level `return`, or the end of the file), last declared first, after everything the top-level code did and before any global that is not deferred is destroyed. A global whose line never ran has nothing to destroy.

### Control flow

- A top-level `return` returns from `main`. A bare one is `return 0`. Its value, when present, is the exit status and must be an integer (SC237E otherwise). A `return` inside a function or closure is that function's own.
- The end of the file is an implicit `return 0`.
- A `jump!` whose source and label are separated by the line of a deferred binding is SC238E, in either direction: forward it would skip the initializer, and backward it would run the initializer twice ([SemanticChecks.md](SemanticChecks.md#jumps-in-scripts)). `jump!` in user code is itself refused ([SemanticChecks.md](SemanticChecks.md#unsupported-constructs)).
- The top level is checked for unreachable code as one block, so code after a top-level `return` is SC003W ([SemanticChecks.md](SemanticChecks.md#unreachable-code)).
- The top-level code is judged as the body of `main` for panics: it must handle every panic, as `main` must ([Panic.md](Panic.md#where-nothing-may-leave)).

### Diagnostics

| Code | Meaning |
|---|---|
| SC142E, SC142N | two script files in one linked program |
| SC234E, SC234N | a top-level statement in an imported module, or beside `fn main` |
| SC235E, SC235N | a deferred binding of nullable or array type; a top-level destructuring |
| SC236E, SC236N | a read before the line of the binding, directly or through a direct call |
| SC237E | the value of a top-level `return` is not an integer |
| SC238E, SC238N | a `jump!` that crosses the line of a deferred binding |
| R029E, R029N | a redeclared top-level binding, with the rename fix-it |
