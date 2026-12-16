# Built-in Macros

Kairo provides a set of compiler-intrinsic macros for common tasks.

Builtin names are reserved: defining a macro with a builtin's name (`macro first!(...)`, `macro paste!(...)`) is a compile error. Qualified macros (`mymod::first!`) do not collide; builtins only claim the unqualified names.

## Token manipulation

| Macro | Description |
|---|---|
| `paste!(a, b)` | Paste identifier tokens into a single identifier |
| `stringify!(a)` | Convert a token to a string literal |
| `unstringify!(s)` | Convert a string literal back to tokens |

```kairo
var name = paste!(my, _var)        // becomes: my_var
var s = stringify!(some_ident)     // becomes: "some_ident"
```

`paste!` joins the spelling of every argument token and produces one identifier; the result must be a valid identifier.

> [!WARNING]
> `unstringify!` converts a string into raw tokens that are injected into the source. This is a potential injection risk only use with trusted, compile-time-known strings.

## Variadic helpers

| Macro | Description |
|---|---|
| `count!(...args)` | Number of arguments |
| `first!(...args)` | First argument |
| `last!(...args)` | Last argument |
| `rest!(...args)` | All arguments except the first |
| `butlast!(...args)` | All arguments except the last |

```kairo
count!(a, b, c)     // 3
first!(a, b, c)     // a
last!(a, b, c)      // c
rest!(a, b, c)      // b, c
butlast!(a, b, c)   // a, b
```

These builtins expand macro invocations in their arguments first, then split on top-level commas, so they compose:

```kairo
count!(rest!(a, b, c))   // 2
first!(rest!(a, b, c))   // b
```

`stringify!` and `defined!` are the exceptions: they operate on their arguments' raw tokens (quoting and name-probing would be destroyed by expansion).

## Source location

| Macro | Description |
|---|---|
| `file!` | Current file path as a string literal, after `--remap-path-prefix` |
| `line!` | Current line number as an integer literal |
| `column!` | Current column number as an integer literal |
| `module_path!` | Current module path as a string literal |

```kairo
std::io::println(f"logged from {file!}:{line!}")
```

## Reported line and file

A generator can make errors in its output point at its input:

```kairo
@file("shapes.def")
@line(12)
fn area(w: i32, h: i32) -> i32 {
    return w * h        // reported as shapes.def:13
}
```

`@line(N)` gives the next source line the number N, and counting goes on from there. `@file("path")` sets the file reported for the lines after it. Each holds until the next one or the end of the file. They apply to diagnostics and to `line!` and `file!`. Module paths and imports do not change.

Write each on a line of its own, where a declaration, a member or a statement can start. `N` is an integer literal from 1 to 2147483647 and the path is a plain string literal. A directive inside an expression is an error (SC143E).

## Diagnostics

| Macro | Description |
|---|---|
| `compile_error!(msg)` | Emit a compile error with the given message |
| `compile_warn!(msg)` | Emit a compile warning |
| `compile_note!(msg)` | Emit a compile note |

```kairo
eval if defined!(__wasm__) {
    compile_error!("WebAssembly is not supported yet")
}
```

The `compile_` prefix keeps these distinct from runtime logging: `compile_error!` aborts the build, it does not log.

A diagnostic macro in an `eval if` branch is reported only if that branch is kept, so a guard like the one above fires only on the target it names.

## Code generation

| Macro | Description |
|---|---|
| `include!(path)` | Paste file contents as tokens. Not yet supported: SC116E |
| `embed_str!(path)` | File contents as a string literal |
| `embed!(path)` | File contents as a byte array (`[byte]`). Not yet supported: SC116E |
| `unique_id!` / `unique_id!(tag)` | Generate a unique identifier |
| `todo!(msg)` | Placeholder that crashes at runtime, with an optional message |
| `unreachable!(msg)` | Assert a code path is unreachable (crashes if reached) |
| `unreachable_unchecked!` | Optimizer hint: path is dead (UB if reached) |
| `crash!()` / `crash!(msg)` | End the process: write `msg` (if given) and a newline to stderr, then abort. Never returns |

```kairo
// Embed a shader as a string
eval VERTEX_SHADER = embed_str!("shaders/vertex.glsl")

// Embed a binary resource
eval ICON_DATA = embed!("assets/icon.png")

// Mark unfinished code
fn process() -> Config {
    todo!("implement config parsing")
}
```

`todo!()` and `unreachable!()` are SAFE: both crash at runtime if reached, like [`crash!()`](../../errors/panic.md#main-and-crash) (neither is a [panic](../../errors/panic.md): they join no panic set, so `fn process() -> Config { todo!(...) }` needs no `panic` specifier), with `unreachable!()` signaling a logic error rather than missing code. `unreachable_unchecked!()` is the unsafe variant: it is a hard assertion to the optimizer that the path is dead, and reaching it at runtime is undefined behavior. Reach for `unreachable_unchecked!` only when the crash branch of `unreachable!` shows up in a profile.

`crash!` is expanded by the compiler, and every file sees it without an import, the way it sees the builtin types. It expands to a call to the builtin crash function, whatever names are in scope: a function or a local named `crash_with` is not called. That function returns [`!`](../../errors/panic.md#panic-and-no-return-), so the compiler knows nothing after it runs: a function returning `T` may end in `crash!()` with no `return` after it. Like `todo!()`, it is not a [panic](../../errors/panic.md): it joins no panic set and no `try` catches it, and `main` may call it. It is not a reserved name: a macro named `crash!` that a file declares or imports itself takes precedence.

What a crash may do is deliberately small, because it runs on a program that has just proved itself wrong (its stack or heap may be damaged). It behaves like a signal handler: it writes the message and a newline to stderr in a single `write`, then aborts, and does nothing else. It never allocates, takes no lock, and runs no Kairo code, so `msg` is not formatted at crash time. A literal costs nothing; a runtime `string` is fine too, but only its bytes are written, as they are, and at most 4096 of them. A crash during a crash ends the process at once. Any `SIGABRT` handler the program installed is reset before the abort, so the process always dies of `SIGABRT` (exit status 134 from a shell). `unwrap!` on null, a failed checked `as` into a closed enum, and a failed [asserting downcast](../../conversions/README.md#downcasting-base-to-derived) end the program the same way, with a message the compiler writes (the expression, and its `file:line:col`). Integer division or remainder by zero does too, with the message `kairo: division by zero`.

Untagged, `unique_id!` produces a fresh identifier on every invocation. The tagged form `unique_id!(tag)` is stable within one dynamic macro expansion: every `unique_id!(guard)` inside the same expansion instance yields the SAME identifier, letting a macro body refer to one generated name in several places, while separate invocations of the macro still get distinct names.

## Conditional

| Macro | Description |
|---|---|
| `defined!(name)` | `true` if a macro with the given name exists, `false` otherwise |

```kairo
eval if defined!(DEBUG_MODE) {
    fn log(msg: string) { std::io::println(f"[DEBUG] {msg}") }
} else {
    fn log(msg: string) { }
}
```

`defined!` sees Kairo macros (a `macro NAME!` defined earlier, or `-D NAME` on the command line) and C/C++ macros: the target's predefined macros (`__linux__`, `_WIN32`, `__x86_64__`, `__aarch64__`, ...) and every macro the file's [`ffi`](../../interop/README.md) headers define. `--cxx-define` and `--cxx-undefine` change what `defined!` sees for every file. That makes it the way to select platform code, and to ask for the target's byte order (`__LITTLE_ENDIAN__` or `__BIG_ENDIAN__`; exactly one is defined for every target):

```kairo
ffi "c" import "config.h"     // #define HAVE_FAST_PATH 1

eval if defined!(__linux__) && defined!(HAVE_FAST_PATH) {
    fn init() { /* ... */ }
} else {
    fn init() { /* fallback */ }
}
```

A branch of an `eval if` whose condition asks `defined!` is not expanded when the condition is false: macros in it need not exist. When the name is not a Kairo macro or `-D` name, the compiler decides the branch after reading C headers, and an unknown macro in it is an error only if the branch is kept. A branch the preprocessor decides is false defines no macro, so a fallback `eval if !defined!(SIZE) { macro SIZE! { 64 } }` yields to `-D SIZE=128`, and a branch and its `else` may each define the same macro. The preprocessor decides a condition made only of `true`, `false`, `!`, `&&`, `||`, parentheses and `defined!`; in a file with no `ffi` import, `defined!` of a name that is no Kairo macro and no `-D` name is answered from the target's predefined macros. A macro defined in a branch it cannot decide (a condition that reads an `eval` constant, a comparison, a type fact, or a macro an `ffi` header defines) is S109E, because macros expand before the branch is chosen and the macro would exist whether or not the branch is kept. Define the macro outside the branch and select its value with an `eval` constant. A macro inside a block the branch declares, such as a function body, goes with the branch. The text of a decided-false branch other than its macros is still read by the parser, so it must parse, and is dropped at type check.

An `ffi` import inside such a branch is read only where the branch is taken, so a header for one target can be imported under a test for it:

```kairo
eval if defined!(__SSE2__) {
    ffi "c" import "emmintrin.h"
} else if defined!(__ARM_NEON) {
    ffi "c" import "arm_neon.h"
}
```

The condition of such an import may use only `defined!`, `true`, `false`, `!`, `&&`, `||` and parentheses, and it sees every macro defined by the file's other `ffi` imports that are not under such a condition, wherever they sit in the file. Under any other condition the import is read on every target.

`-D NAME=VALUE` on the command line defines the macro `NAME!`; C++ headers see `--cxx-define`, not `-D`.

---

## Compiler Intrinsic Macros

Some macros are compiler intrinsics that perform operations beyond token substitution:

| Macro | Description | Details |
|---|---|---|
| `label!(name)` | Declare a jump target | [Control Flow](../../expressions/control-flow.md#jumps) |
| `jump!(name)` | Unconditional jump to a label | [Control Flow](../../expressions/control-flow.md#jumps) |
| `forget!(ptr)` | Drop a pointer from Tether tracking | [Unsafe](../../memory/unsafe.md#forget) |
| `is_trivially_copyable!(T)` | `true` when a `T` is copied as its bytes (C++ `__is_trivially_copyable`) | [Eval](../eval.md) |
| `is_trivially_destructible!(T)` | `true` when destroying a `T` runs no code | [Eval](../eval.md) |
| `unwrap!(expr)` | Force-unwrap a nullable; aborts the program on null | [Nullables](../../basics/nullables.md#force-unwrap) |
| `mref!(T)` | Produce an rvalue reference type (`&&T`) | [Core library](https://www.kairolang.org/docs/library/core/) |

These use macro syntax (`name!`) to make their usage explicit and searchable in a codebase, but they are not user-definable they are built into the compiler.

---

## See also

- [Macros](README.md)
- [Attributes](../attributes/README.md)
- [Built-in Attributes](../attributes/builtin.md)
- [Eval](../eval.md#eval-if)
- [Diagnostics](../../errors/diagnostics.md)
- [Panic](../../errors/panic.md)
