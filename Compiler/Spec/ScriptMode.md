# Script mode

Document identifier: KS-SYN-0005  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: SCRIPT  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

A script is a root file whose top level holds statements and no `fn main`. The compiler compiles a script as an ordinary program. The statements become the body of an implicit `fn main() -> i32`, and every top-level binding stays a global. The language reference states the language rules (modules, scripts).

## 3 Requirements

### 3.1 Script files

#### 3.1.1 Which file is a script

SCRIPT-1 A file is a script when all three of these hold:

a. The file is a root.

b. The file has at least one top-level statement.

c. The file has no `fn main`.


SCRIPT-2 A root is a file that the compiler was asked to compile. A command-line input is a root, also an input of `kcc`.

SCRIPT-3 A file reached through an import is never a root, and neither is a `.k` file that a C++ input includes.

SCRIPT-4 A binding (`var`, `const`, `static`, `thread`, `eval`) is not a statement, except a destructuring binding such as `var (a, b) = f()`, which counts as one.

SCRIPT-5 A file of declarations and bindings only, also one with `var g = load()`, is a library or an ordinary program. The compiler leaves such a file as it is.

SCRIPT-6 In a file of declarations and bindings only, a global whose initializer is not constant is initialized before `main` runs.

SCRIPT-7 Everything else at the top level is a statement: an expression, an `if`, a loop, a `return`, a block, a `finally`.

SCRIPT-8 A top-level statement in a file that is not a root is `SC234E`. The message is `a top-level statement runs only in the program's root file; this file is imported as a module`.

SCRIPT-9 A root that has both `fn main` and top-level statements is `SC234E` at the first statement, with a note at `main`.

RATIONALE: The statements of such a root never run.

#### 3.1.2 Command-line inputs

SCRIPT-10 Each command-line input may be a script.

SCRIPT-11 When the inputs are linked, two scripts are `SC142E` at the first statement of the second script, with a note at the first script.

SCRIPT-12 Without a link (`-c`, `--type-check-only`, `kcc -c`), more than one script is legal.

SCRIPT-13 A script linked with a Kairo input that defines `main` is `SC499E`, with a note at the first of the two inputs.

SCRIPT-14 For a script linked with a C++ file that defines `main`, the linker reports the duplicate symbol.

SCRIPT-15 An input that another input imports is analyzed as a module, whatever the order of the inputs. A top-level statement in such an input is `SC234E`.

#### 3.1.3 Redeclaration

SCRIPT-16 Two top-level bindings of one name are `R029E`, as KS-SYN-0004 1.0-w01 3.3.2 states.

SCRIPT-17 When both bindings are variables in the scope of the file, the `R029E` error carries a fix-it that renames the second one. The new name is the first `<name>N`, with N from 2, that names nothing in the file.

SCRIPT-18 SCRIPT-16 and SCRIPT-17 apply to every file, a script or otherwise.

SCRIPT-19 A top-level `var _`, `const _` or `static _` is a discard: it binds no name and redefines nothing.

SCRIPT-20 A file may hold any number of discards.

SCRIPT-21 Each discard is still a global with its own storage and initializer.

SCRIPT-22 A read of `_` is `R020E`.

#### 3.1.4 Constant and deferred initializers

SCRIPT-23 A top-level binding of a script is deferred when its initializer runs at its source line.

SCRIPT-24 A top-level binding of a script is not deferred when at least one of these holds:

a. The binding is `eval`.

b. The binding is `thread`.

c. The binding has no initializer.

d. The initializer of the binding is constant, as SCRIPT-25 states.


SCRIPT-25 An initializer is constant when it is one of these:

a. An integer, float, `char`, `bool` or `null` literal.

b. A string literal that is not an f-string.

c. `sizeof`, `alignof`, or an `offsetof` that names its type.

d. An integer that folds and fits the declared type, such as `-1`, `1 << 4` or an `eval` name.

e. A list literal that initializes a fixed array and whose every element is constant, nested arrays included.


SCRIPT-26 A binding with any other initializer is deferred. Examples are a call and any other list literal.

### 3.2 Desugaring

#### 3.2.1 The implicit fn main

SCRIPT-27 The top-level statements of a script become, in order, the body of an implicit public `fn main() -> i32`.

SCRIPT-28 Each top-level binding of a script stays a global and is never a local of `main`, because functions in the file name it.

SCRIPT-29 The initializer of a deferred binding runs at the position of the binding in `main`.

SCRIPT-30 The compiler reports the errors of 3.2.2 to 3.2.6 under `--type-check-only` as well.

#### 3.2.2 Deferred bindings that are not supported

SCRIPT-31 Each of these three shapes is `SC235E`:

a. A deferred binding of fixed-array type, as in `var a: [i32; 2] = [1, f()]`.

b. A deferred binding whose declared or inferred type is itself nullable, as in `var g: i32? = find()`.

c. A top-level destructuring binding, as in `var (a, b) = f()`.


SCRIPT-32 For a deferred binding of fixed-array type, the note suggests a list literal of constants and an assignment of the elements afterwards.

SCRIPT-33 For a deferred binding of nullable type, the note suggests `= null` and an assignment on the next line.

#### 3.2.3 Reads

SCRIPT-34 The result of a read of a deferred global `g` depends on the place of the read, as table 1 lists in 3.2.3.

TABLE 1. Reads

| Place of the read | Result | Rule |
|---|---|---|
| in the top-level code, in a statement after the line of `g` | an ordinary read | SCRIPT-35 |
| in the top-level code, at or before the line of `g` | the error `SC236E` | SCRIPT-36 |
| anywhere else | a check at run time | SCRIPT-37 |

SCRIPT-35 A read of `g` in the top-level code, in a statement after the line of `g`, is an ordinary read. The order of the statements proves that `g` has its value.

SCRIPT-36 A read of `g` in the top-level code, at or before the line of `g`, is `SC236E`, with a note at the binding. This includes the initializer of `g` itself. The message is `script variable 'g' is read before the line that gives it a value has run`.

SCRIPT-37 A read of `g` anywhere else is checked at run time:

a. In another function, or in a method.

b. In the body of any closure, also of one written in the top-level code.

c. In the initializer of a global that is not deferred.


SCRIPT-38 A read that fails its run-time check is a crash, as KS-ERR-0001 1.0-w01 3.7 states. The message is `script variable 'g' used before its line ran (<file>:<line>)`.

SCRIPT-39 The run-time check is present in every build mode, because the order of calls cannot be proven.

SCRIPT-40 The body of a closure is always checked, even when the closure is written in the top-level code. The body runs when the closure is called.

SCRIPT-41 The rules of table 1 are positional. A write `g = 5` before the line of the binding does not make a later read before that line legal.

SCRIPT-42 A whole-object write `g = e` as a statement of the top-level code, with the builtin assignment, is not a read for table 1. It is no `SC236E`, and it assigns the global with no run-time check.

#### 3.2.4 Reads through calls

SCRIPT-43 A direct call from the top-level code is `SC236E` at the call when all of these hold:

a. The call stands before the line of `g`.

b. The called function is in the same file.

c. The body of the called function reads `g` on every path.


SCRIPT-44 The message for such a call is `'f' reads script variable 'g' before the line that gives it a value has run`, with notes at the read and at the binding.

SCRIPT-45 A read is on every path when all of these hold:

a. The read is in no branch body, loop body, `match` arm, `try` or closure.

b. The read is in no right operand of `&&`, `||` or `??`.

c. No `return`, `panic`, `jump!` or call that never returns precedes the read in source order.


SCRIPT-46 The part of a construct that runs whenever the construct does counts with the construct:

a. The condition of an `if`, of a `while` or of an `if` expression.

b. The scrutinee of a `match`.

c. The iterable of a `for`.

d. The initializer of a C-style `for`.

e. The left operand of a short-circuit operator.


SCRIPT-47 A `try` has no part that counts with the construct.

SCRIPT-48 A call anywhere in a top-level statement, outside a closure, counts, even under an `if`: if the call runs, it reads.

SCRIPT-49 The compiler follows only one level of calls. A function `relay` that calls a function `report` that reads `g` is left to the run-time check.

SCRIPT-50 The compiler does not follow method calls and calls through values.

#### 3.2.5 Destruction

SCRIPT-51 The deferred globals are destroyed on every exit from the top-level code, which is a top-level `return` or the end of the file.

SCRIPT-52 The deferred globals are destroyed last declared first.

SCRIPT-53 The deferred globals are destroyed after everything the top-level code did.

SCRIPT-54 The deferred globals are destroyed before any global that is not deferred is destroyed.

SCRIPT-55 A deferred global whose line never ran has nothing to destroy.

#### 3.2.6 Control flow

SCRIPT-56 A top-level `return` returns from `main`, and a bare one is `return 0`.

SCRIPT-57 The value of a top-level `return`, when present, is the exit status.

SCRIPT-58 The value of a top-level `return` shall be an integer. Any other value is `SC237E`.

SCRIPT-59 A `return` inside a function or a closure belongs to that function or closure.

SCRIPT-60 The end of the file is an implicit `return 0`.

SCRIPT-61 A `jump!` is `SC238E` when the line of a deferred binding separates the `jump!` from its label, in either direction.

RATIONALE: A forward jump skips the initializer, and a backward jump runs the initializer twice.

KS-TLC-0013 1.0-w01 3.1.21 specifies jumps in scripts.

SCRIPT-62 A `jump!` in user code is itself refused, as KS-TLC-0013 1.0-w01 3.1.36 states.

SCRIPT-63 The compiler checks the top level for unreachable code as one block. Code after a top-level `return` is therefore `SC003W`, as KS-TLC-0013 1.0-w01 3.1.20 states.

SCRIPT-64 For panics, the compiler judges the top-level code as the body of `main`.

SCRIPT-65 The top-level code shall handle every panic, as `main` does (see KS-ERR-0001 1.0-w01 3.2.5).

#### 3.2.7 Diagnostics

Table 2 lists the diagnostics of scripts.

TABLE 2. Diagnostics

| Code | Meaning |
|---|---|
| `SC142E`, `SC142N` | two script files in one linked program |
| `SC499E`, `SC499N` | two entries in one linked program, not both scripts |
| `SC234E`, `SC234N` | a top-level statement in an imported module, or beside `fn main` |
| `SC235E`, `SC235N` | a deferred binding of nullable or array type, or a top-level destructuring |
| `SC236E`, `SC236N` | a read before the binding line, directly or through a direct call |
| `SC237E` | the value of a top-level `return` is not an integer |
| `SC238E`, `SC238N` | a `jump!` that crosses the line of a deferred binding |
| `R029E`, `R029N` | a redeclared top-level binding, with the rename fix-it |
