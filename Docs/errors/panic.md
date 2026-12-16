# Panic

`panic` is Kairo's error signaling mechanism. A function marked with the `panic` specifier can produce an error instead of its declared return type. Callers must handle the error via `try`/`catch` or propagate it by marking themselves `panic`. The compiler statically verifies that all error types are accounted for: unhandled error types are a compile error.

A panic never ends a program: every error is handled in `main` or below it, and the compiler checks that. Ending the program is the job of the [crash family](#main-and-crash): `crash!`, `todo!`, `unreachable!`, `unwrap!` on null and the library's bounds checks.

Unlike [C++ exceptions](../interop/exceptions.md), panics use no unwinding tables and no runtime. The codegen is zero-cost: every panic site becomes a tagged return value checked with a branch.

> [!NOTE]
> Panic is compiled, in generic functions too. A [generator may panic](#generators), and a `for` loop or `next()` steps it. Not supported yet: a panic in an `async` function, a call of a panicking `op []` that returns a pointer or of a panicking `op as`, a method that implements two requirements (or overrides a method and implements a requirement) whose panic sets differ, and keeping a caught error in another variable. See [Status](https://www.kairolang.org/docs/status/#not-compiled-yet).

---

## Error Types

Any type can be panicked. There is no base error class, no required shape, no required operator, and no standard error module: an error type is an ordinary struct, class or enum. The type only has to be movable (an error is returned and propagated by value), and it must be a value type, not a reference or `void`.

An error type may define [`op panic`](../abstraction/operator-overloading.md#op-panic) to give itself a human-readable message:

```kairo
struct ParseError {
    var message: string
    var position: i32

    fn op panic (const self) -> string {
        return f"{self.message} at {self.position}"
    }
}
```

`op panic` is optional. It takes `const self` and returns `string`. A panic can never reach `main` unhandled, so Kairo itself never needs an error's message; the message is shown only on the C++ side, where [`value_or_throw`](../interop/exceptions.md#converting-to-an-exception) turns an error into an exception whose `what()` uses it. Without `op panic`, `what()` gives the type name and source location instead. Raising, propagating and catching an error never call it.

- Panicking a type that isn't movable is a compile error, at the `panic`, at a [declared set](#declared-panic-sets) or at a `catch e: T` that names it.
- The library's raising forms use builtin error types that need no import: `ParseError`, `Utf8Error`, `KeyExists` and `AllocError`. See [the `X` and `try_X` rule](https://www.kairolang.org/docs/library/core/string/#fallible-operations-x-and-try_x).
- A type you don't own (a primitive, another module's type) can get `op panic` from an [`extend`](../abstraction/extends.md).
- A C++ type can be panicked too: it is just a value. It can't define a Kairo operator, so its `what()` is always the type name and location. Catching C++ *exceptions* is a separate mechanism; see [Exceptions](../interop/exceptions.md#exceptions).

The examples on this page use these error types and functions:

```kairo
struct IOError {
    var path: string
    fn op panic (const self) -> string { return f"cannot read {self.path}" }
}

struct RangeError {
    var value: i32
    fn op panic (const self) -> string { return f"{self.value} is out of range" }
}

struct EmptyInput {
    fn op panic (const self) -> string { return "empty input" }
}

fn read_file(path: string) panic(IOError) -> string { /* ... */ }
fn parse_and_validate() panic(RangeError, IOError) -> i32 { /* ... */ }
```

---

## The `panic` Specifier

Add `panic` after the parameter list to indicate a function may produce an error:

```kairo
fn parse_port(input: string) panic -> i32 {
    if input.size() == 0 {
        panic EmptyInput {}
    }

    var port = input.try_parse<i32>()

    if port < 0 || port > 65535 {
        panic RangeError { value: port }
    }

    return port
}
```

The `panic` statement inside the function body raises an error. The function's **panic set**, the error types it can produce, is inferred from its body: here `EmptyInput` and `RangeError`, plus whatever `try_parse` can propagate. To fix the set instead of inferring it, write it out: see [Declared Panic Sets](#declared-panic-sets).

---

## Handling Panics with `try`/`catch`

Callers handle panics with `try`/`catch`. The compiler tracks every error type that can propagate from the `try` body and verifies that all types are handled:

```kairo
fn load_config(path: string) -> Config {
    var port: i32

    try {
        port = parse_port(read_file(path))
    } catch e: IOError {
        std::io::println(f"cannot read file: {e.path}")
        port = 8080
    } catch e: RangeError {
        std::io::println(f"bad port: {e.value}")
        port = 8080
    } catch {
        port = 8080   // EmptyInput, and anything try_parse propagates
    }

    return Config(port)
}
```

### Exhaustiveness

The compiler enforces that every error type reachable from the `try` body is handled. If any type is missing, it is a compile error unless the function is itself marked `panic`:

```kairo
fn partial_handler() panic -> i32 {
    // This function only handles RangeError.
    // IOError propagates to the caller.
    try {
        return parse_and_validate()
    } catch e: RangeError {
        return -1
    }
    // IOError is not caught: it propagates because this function is marked panic
}
```

A bare `catch` (no type) acts as a catch-all and satisfies exhaustiveness for all remaining types:

```kairo
fn safe_handler() -> i32 {
    try {
        return parse_and_validate()
    } catch {
        // handles any error type
        return -1
    }
}
```

### Named and unnamed catch

The error value can be bound to a variable for inspection, or the catch block can omit the binding:

```kairo
try {
    risky_operation()
} catch e: IOError {
    // e is bound: can inspect the error
    log_error(e.path)
} catch {
    // no binding: catch-all, error value is discarded
}
```

A catch-all can bind the error too: `catch e` holds whichever error the earlier arms did not catch. It can be re-panicked with `panic e`, which keeps the original source location. Holding it in another variable (`var copy = e`) is not supported yet.

### Arms match exact types

A panic set is a set of **exact types**. There is no subtyping between error types: `catch e: Base` does not catch a panic whose type is a class derived from `Base`, and a set that holds both `Base` and `Derived` holds two distinct types, each caught by its own arm.

```kairo
class NetError {
    fn op panic (const self) -> string { return "network error" }
}

class TimeoutError derives NetError {
    fn op panic (const self) -> string { return "timed out" }
}

fn fetch() panic -> string {               // set: TimeoutError
    panic TimeoutError()
}

try {
    fetch()
} catch e: NetError {                      // warning: NetError is not in the set; this arm never runs
    // ...
} catch e: TimeoutError {                  // this arm catches it
    // ...
}
```

> [!IMPORTANT]
> This differs from C++, where `catch (const Base&)` also catches every derived exception. In Kairo each arm names one exact type, which keeps the dispatch a single compare per arm.

### Dead arms and arm order

- A `catch e: T` whose `T` is not in the `try` body's set can never run. It is a **warning**, with a fix-it removing the arm, not an error: a library that removes an error from a function's set must not break every caller that still catches it.
- Two arms for the same type are an error.
- Any arm after a bare `catch` is an error: the bare `catch` has already handled everything.

---

## Propagation

If a function calls a `panic` function without fully handling all error types, it must be marked `panic` itself. The unhandled errors propagate to the caller:

```kairo
fn read_config() panic -> Config {
    var content = read_file("config.txt")   // may panic with IOError
    var port = parse_port(content)           // may panic with EmptyInput or RangeError
    return Config(port)
    // all of them propagate: the caller must handle them
}
```

Calling a `panic` function without `try`/`catch` and without the `panic` specifier is a compile error. The error names every unhandled type; the fix-its add `panic` to the caller or wrap the call in `try`:

```kairo
fn bad() -> i32 {
    return parse_port("8080")   // compile error: parse_port may panic, but bad() is not marked panic
}
```

For each error type a call can panic with, including the re-panics and declared sets described below:

```mermaid
flowchart TD
    C["a call in f may panic with error type E"] --> T{"inside a try body?"}
    T -- "yes" --> A{"an arm for exactly E, or a bare catch?<br>(an arm for a base class does not count)"}
    A -- "yes" --> H["handled"]
    H -.->|"panic e in the arm"| P
    A -- "no" --> P
    T -- "no" --> P{"is f marked panic?"}
    P -- "no" --> X1["compile error naming the type,<br>with fix-its: add panic, or wrap in try"]
    P -- "yes, with a declared set that lacks E" --> X2["compile error, with a fix-it adding E to the set"]
    P -- "yes" --> U["E propagates to the caller of f,<br>which faces the same question"]
    U -.->|"the caller is main"| X3["compile error: main handles every error"]
```

### Re-panic

Inside a `catch` arm, `panic e` propagates the caught error to the caller, and its type joins the function's set. The error keeps its **original source location**: the site it reports is where it was first panicked, not the re-panic.

```kairo
fn load() panic -> i32 {
    try {
        return parse_and_validate()
    } catch e: RangeError {
        return -1
    } catch e: IOError {
        log_error(e.path)
        panic e                   // still reports the site inside read_file
    }
}
```

---

## Multiple Error Types

A single function can panic with any number of different error types. Without a declared set, the compiler infers the set from the function body:

```kairo
struct FormatError {
    var line: i32
    fn op panic (const self) -> string { return f"invalid format on line {self.line}" }
}

fn process(path: string) panic -> Data {
    if !file_exists(path) {
        panic IOError { path: path }
    }

    var content = read_file(path)

    if content.size() == 0 {
        panic EmptyInput {}
    }

    if !validate(content) {
        panic FormatError { line: 1 }
    }

    return parse_data(content)
}
```

Callers of `process` must handle `IOError`, `EmptyInput` and `FormatError` (plus any errors from `parse_data`), or propagate them.

The order of the `panic` statements does not matter. A set is unordered: two sets holding the same types are the same set.

---

## Declared Panic Sets

`panic(E1, E2)` names the set instead of inferring it. Library authors use it to pin their contract:

```kairo
fn load_port(path: string) panic(IOError, RangeError) -> i32 {
    var text = read_file(path)          // IOError: in the set
    return parse_port(text)             // compile error: 'EmptyInput' is not in the declared panic set of 'load_port'
}
```

Anything panicked or propagated outside the declared set is a compile error, labelled at the `panic` or at the propagating call, with a fix-it adding the type to the list.

The list is written right after `panic`, on the same line, wherever the specifier goes: after a function's or closure's parameter list, and after a function type's. There it is always the set, never a tuple. A line break ends the specifier, and in a function body `panic (x)` is the [`panic` statement](#the-panic-specifier) with a parenthesized value. A set names at least one type: `panic()` is an error whose fix-it removes the parentheses, leaving a bare `panic`.

```kairo
fn f() panic(IOError) -> (i32, i32)   // the set, then a tuple return type

fn g() panic -> i32 {
    panic (IOError { path: "x" })     // the statement, with a parenthesized value
}
```

### Where a declared set is required

A bare `panic` is enough on an ordinary function. A declared set is **required** in four positions, and a bare `panic` there is an error whose fix-it writes the inferred set:

| Position | Why |
|---|---|
| A [function type](../expressions/functions/README.md#function-pointers): `fn(string) panic(IOError) -> i32` | It has no body to infer from |
| An [interface requirement](../abstraction/interfaces/requirements.md#panicking-requirements) | No body, and it is a contract for every conformer |
| A [`virtual`](../types/classes/inheritance.md#virtual-dispatch) method of a base class | A contract for every override |
| A [closure](../expressions/closures.md#modifiers): `fn () panic(IOError) -> i32 { ... }` | A readability rule: the set is visible where the closure is written |

```kairo
interface Loader {
    fn load(self, path: string) panic(IOError) -> string
}

fn run(f: fn(string) panic(IOError, RangeError) -> i32) panic -> i32 { return f("port.txt") }

var retry = fn () panic(IOError) -> string { return read_file("data.txt") }
```

### Subsets

- An `override` may leave its set inferred, but the set must be a subset of the base method's.
- A conforming method's set must be a subset of the interface requirement's.
- A function whose set is `S` converts to a function type whose set is `S'` only when `S` is a subset of `S'`. A function that doesn't panic converts to any panicking function type.
- A raw `unsafe fn` converts only to a raw `unsafe fn` with the same panic set: a raw pointer holds no wrapper that could widen the set.
- A function used as a value (passed, stored, assigned) must declare its set: the value's type carries the set, and an inferred set is only known once the whole program is checked. The compiler's fix-it writes the inferred set.

### Public functions

An inferred set on a `pub` function is API surface that changes silently when the body changes. When building a library, the compiler warns about a `pub` function whose set is inferred, with a fix-it that writes the set out. The warning is off for executables. It applies to generic functions too.

---

## Generic Functions

A generic function, or a method of a generic type, may panic like any other. Its body is checked once, where it is defined, against its [bounds](../abstraction/generics.md), never per instantiation, and so is its set. The set of a generic body is:

- every type it panics with, which may be one of its type parameters (`panic x` with `x: T`);
- the sets of the ordinary functions it calls;
- the **declared** set of every [interface requirement](../abstraction/interfaces/requirements.md#panicking-requirements) it calls through a bound, at the bound's arguments: through `T impl Src<IOError>`, a requirement declared `panic(E)` panics with `IOError`;
- the set of every generic function it calls, at that call's type arguments.

```kairo
interface <E> Source {
    fn read(self) panic(E) -> i32
}

fn <E, T impl Source<E>> total(a: T, b: T) panic -> i32 {   // panics with E
    return a.read() + b.read()
}

fn <T> pick(x: T, first: bool) panic -> i32 {               // panics with T and Missing
    if first { panic x }
    panic Missing {}
}
```

A caller sees the set at its own arguments: `total<IOError, File>(f, g)` panics with `IOError`, and `pick(ParseError {}, true)` with `ParseError` and `Missing`. When two members of a set are the same type at some arguments (`pick(Missing {}, true)`), they are one: that call panics with `Missing` only.

Everything the body does is checked at the definition, with the bound's types: a requirement's error that is neither caught nor in the function's set is an unhandled panic, and a declared set (`panic(E)`) holds the body to it, whatever the arguments will be. Interface requirements must declare their sets (see [above](#where-a-declared-set-is-required)), so a bound always says what calling through it can raise. A set may name the interface's own type parameters, as `panic(E)` does here.

Two rules need the arguments:

- **Arms that meet at an instance.** `catch e: T` beside `catch e: Missing` are two arms in the generic body, but at `T = Missing` both catch the same type. That is the [duplicate-arm](#dead-arms-and-arm-order) error, reported where that instantiation is used (with the chain of generic calls that reached it, when there is one).
- **Ever-larger arguments.** A function that calls itself at a bigger type (`f(Box<T> { v: x })` inside `f<T>`) and lets that call's errors through would have a set that never stops growing. That is an error; declare the set, or catch what the recursive call raises.

Not supported yet: a generic closure that panics, and a [function type](../expressions/functions/README.md#function-pointers) whose set names a generic parameter (`fn() panic(E) -> i32`).

---

## Try/Catch as an Expression

```kairo
var port = try parse_port(input)
    catch e: RangeError => 8080
    catch => 3000
```

`try`/`catch` can produce a value. Each arm is `catch ... => value`, and every arm must produce the same type. `finally` is not permitted in expression form.

An arm may also leave instead of producing a value: `return` from the enclosing function, or `break` / `continue` out of an enclosing loop. Such an arm has type [`!`](../types/type-system/README.md#the-never-type-), so it fits beside arms of any type:

```kairo
fn port_or_default(input: string) -> i32 {
    var port = try parse_port(input) catch => return 3000
    return port
}
```

Inside a closure, `return` leaves the closure, as everywhere.

See [Control Flow](../expressions/control-flow.md#trycatch-as-an-expression) for the `=>` arm rules: arm forms, line breaks, and nesting.

---

## Finally

`finally` has two forms. Written directly after a `try`/`catch` (on the closing brace's line or a later one), it belongs to the `try`: it runs when the `try` statement is done, on every way out of it, and before the statement after it. Anywhere else it is a scope-exit block: it runs when control leaves the block it is written in, however it leaves (normal exit, `return`, `break`, `continue`, or a panic), and only if execution reached it.

```kairo
fn update() {
    try {
        acquire_lock()
        do_work()
    } catch e: IOError {
        handle_error(e)
    } finally {         // runs when the try is done
        release_lock()
    }
    log("done")         // runs after release_lock()
}
```

The form reads as a block that registers the `finally` first and then runs the `try`, so the `finally` is the last thing the `try` statement does.

### Standalone `finally` (scope exit)

`finally` can appear without a preceding `try`. In this form it runs when control leaves the enclosing scope, however it leaves: normal exit, `return`, `break`, `continue`, or a panic:

```kairo
fn process_file(path: string) panic {
    var fd = open(path)
    finally {
        close(fd)
    }

    var data = read(fd)
    if !validate(data) {
        return   // finally still runs
    }

    transform(data)
    // finally runs here too on normal exit
}
```

A standalone `finally` behaves like the [destructor](../types/classes/lifecycle.md#destructors---op-finally) of a local declared at the same point. It belongs to its enclosing block rather than the function, runs only if execution reached it, and runs in reverse declaration order (LIFO) together with the scope's destructors.

See [Control Flow](../expressions/control-flow.md#standalone-finally-scope-exit) for full `finally` semantics.

---

## `main` and `crash!`

`main` can never panic:

- `fn main() panic` is a compile error.
- A panic that would reach `main` unhandled is a compile error, naming each unhandled type and the call that propagates it. Every error is handled in `main` or below it.
- A [script](../modules/README.md#scripts)'s top-level code follows the same rule: it must handle every panic.

To stop the program, call `crash!()`. It terminates the process and never returns. It is not a panic: it is in no set and cannot be caught.

```kairo
fn main() -> i32 {
    var port = try parse_and_validate() catch => crash!()
    return serve(port)
}
```

`crash!("why")` writes `why` and a newline to stderr, then aborts; `crash!()` writes nothing. The rest of the crash family ends the program the same way, each with a message the compiler builds (what failed and its `file:line:col`): `unwrap!` on null, a failed checked `as` into a closed enum, and a failed [asserting downcast](../conversions/README.md#downcasting-base-to-derived) `p as *D`. The library's checks stop the program the same way, with a message that names what failed: an index or range outside a slice, vector or string (`index 3 is out of bounds for length 3`), a string index off a character boundary (`index 2 is not on a char boundary of text of length 6`) and a map lookup of a missing key (`key is not in the map`). Integer division or remainder by zero crashes the same way, with the message `kairo: division by zero`.

> [!NOTE]
> A crash runs on a program that is already broken, so it does only what a signal handler may: one `write` of an already-built message (at most 4096 bytes) to stderr, then `abort()`, with any `SIGABRT` handler the program installed reset first. No allocation, no locks, no Kairo code runs. `crash!` is expanded by the compiler ([what it may do](../compile-time/macros/builtin.md)).

---

## Panic and No-Return (`!`)

A function with return type `!` can never return normally: it crashes, loops forever, or calls another no-return function. The `panic` specifier and `!` cannot coexist, because `panic` implies an alternative return path (the error), while `!` guarantees no return at all:

```kairo
struct FatalError {
    var message: string
    fn op panic (const self) -> string { return self.message }
}

fn fatal(msg: string) panic -> ! {
    // compile error: panic and ! are contradictory
    panic FatalError { message: msg } // invalid, panic implies an error return, but ! means no return at all
}

fn fatal(msg: string) -> ! {
    std::io::println(msg)
    crash!() // valid: never returns
}
```

See [Functions](../expressions/functions/README.md#no-return-) and [Type System](../types/type-system/README.md#the-never-type-) for `!` semantics.

---

## What Is Not a Panic

Some failures stop the program instead of producing an error value. None of them is in a panic set, and none can be caught:

- `crash!()`.
- [`unwrap!`](../basics/nullables.md) on a null value.
- A failing [asserting downcast](../conversions/README.md#downcasting-base-to-derived), `p as *Derived`. The compiler warns on every asserting downcast and suggests the checked form `p as *Derived?`, which yields null instead.
- Integer division or remainder by zero ([overflow behavior](../basics/primitives/README.md#overflow-behavior)).

A bad cast or a null unwrap is a programmer error, not a recoverable condition. Making it a panic would add an error type to every function that downcasts, and to every caller above it.

---

## Where Panics Are Not Allowed

- **Global initializers.** A `panic`, a `try`, or a call to a panicking function in the initializer of a global variable is a compile error: there is no function for the error to propagate to. A [script](../modules/README.md#scripts)'s top-level variables are initialized as part of its top-level code, so they may use `try`.
- **Constructors and destructors.** No constructor or destructor can panic, and no panic may escape one: handle it inside, or stop with `crash!()`. Construction that can fail belongs in a static factory function. See [Class Lifecycle](../types/classes/lifecycle.md#constructors-and-destructors-never-panic).
- **`eval` functions.** `panic` in a function evaluated at compile time is an error. See [Eval](../compile-time/eval.md).
- **`async`.** For an [`async`](../memory/concurrency.md) function, an error surfaces where the caller resumes it: at the `await`, which handles or propagates it like any other panicking call. A `panic`, or a panicking call, inside an `async` body is not supported yet.

---

## Generators

A [generator](../expressions/functions/generators.md) may panic. It carries a panic set like any function, declared or inferred, on a free generator and on a method such as `op in`:

```kairo
struct IoError { var code: i32 }

class Reader {
    var fd: i32

    fn op in (self) panic(IoError) -> yield i32 {
        if self.fd < 0 { panic IoError { code: 9 } }
        yield 1
        yield 2
    }
}

fn total(r: Reader) -> i32 {
    var n: i32 = 0
    try {
        for e in r { n += e }
    } catch e: IoError {
        n = -e.code
    }
    return n
}
```

The error surfaces where the generator is resumed: at a step. A step is a turn of the `for` loop that drives it, or a call of `next()` on the generator. The error leaves the loop, or the call of `next()`, as a panic of the function it is in, under the rules of any panicking call. A `try` around it catches it, a `panic` function passes it on, and a step that does neither is a compile error.

When an error leaves a step, the generator is over: `next()` returns no value and a loop binds nothing. A generator that panicked never resumes. It is destroyed as it is when a loop ends or breaks: its locals are destroyed and its `finally` blocks run, once.

### Holding a generator

A generator with a declared set returns a `PanicYield<T, E...>`, a handle that carries the set. A variable or a field holds it, a function takes it or returns it, and `next()` steps it:

```kairo
fn numbers(fd: i32) panic(IoError) -> yield i32 {
    if fd < 0 { panic IoError { code: 9 } }
    yield 1
    yield 2
}

fn first(fd: i32) panic(IoError) -> i32? {
    var g = numbers(fd)
    return g.next()
}

fn total(g: PanicYield<i32, IoError>) panic(IoError) -> i32 {
    var n: i32 = 0
    for x in g { n += x }
    return n
}

fn open(fd: i32) -> PanicYield<i32, IoError> {
    return numbers(fd)
}
```

The call `numbers(fd)` makes the handle and cannot panic. `g.next()` and each turn of the loop over `g` may panic with the set of the handle, `IoError`. The elements of a set follow the order the compiler gives a panic result's, so a handle of two errors is written `PanicYield<T, A, B>` with `A` and `B` in that order. The handle is move-only. Dropping it destroys the generator.

A generator whose set is inferred (a bare `panic`) has no handle that carries the set, so it is called in the header of a `for` loop and nowhere else. Write the set to hold the generator.

Not supported yet: using a generator that may panic as a function value, a `panic` generator as an interface requirement or a `virtual` method, a panic set on a generator that names a generic parameter, and a `panic` `eval` generator.

---

## Codegen

Panics compile to zero-cost tagged return values. There are no [unwinding tables](../compile-time/attributes/builtin.md#unwinding), no runtime exception handler, and no stack unwinding. A function marked `panic` returns a tagged union holding either the success value or one of the errors in its set, together with the source location where the error was raised. Every Kairo function, panicking or not, is `nounwind` in LLVM IR.

At a call site, the compiler tests the tag where the call is, so arguments still run left to right and a call on the right of `&&` or `||` still runs only when that side is evaluated. On success, execution continues with the value. An error the caller doesn't handle is returned to its own caller as it is, keeping its tag and source location; the payload is moved, or copied as raw bytes when the two results have the same layout. A call in tail position (`return g()`) needs no test at all.

`try`/`catch` lowers to one tag compare per `catch` arm, in order, with a bare `catch` as the final fallback, and a catch binding refers to the error in place. An error type's tag is the same in every set that contains it, so passing an error up through callers with larger sets never translates it. When a `try` body holds a single panicking call, the arms read that call's result directly. With more than one, the first error is moved into storage that is only ever built on the error path, and moved out again before any arm runs, so every way of leaving an arm (falling through, `return`, `break`, `continue`, a re-panic) destroys it exactly once.

An override of a `virtual` method returns its base method's result type, whatever its own (smaller) set: callers through the base and through the derived type see one function.

A generic function is compiled once per instantiation. Its result names its type parameters, and at each instantiation the compiler orders that set, removing a type that appears twice, into the same order every other function with that set uses, so a generic function's result and a concrete caller's are one type. A function value whose type allows more errors than the function it holds (or any, when the function cannot panic) is wrapped where it is converted.

This means:

- No runtime overhead on the success path beyond a single branch (which the branch predictor handles efficiently)
- No stack unwinding: errors propagate via normal return values
- No unwinding tables for panics: smaller executables
- No Kairo function throws; only a C++ exception can unwind through Kairo code

> [!NOTE]
> The same `try`/`catch` syntax can also catch an exception thrown by C++ code called inside the `try` (`catch e: cxx::std::exception`). That path does use the platform unwinder: the exception is caught inside the function. See [Exceptions](../interop/exceptions.md#c-to-kairo) in C/C++ Interop.
>
> C++ code calling a panicking Kairo function gets the tagged union by value and reads it with `::builtin::ok`, `value`, `is<E>`, `error<E>` and `site`, or converts it to an exception with `::builtin::value_or_throw`. See [Kairo to C++](../interop/exceptions.md#kairo-to-c-kairo-never-throws).

> [!NOTE]
> The `panic` statement inside a function body (`panic SomeError { ... }`) does not halt the program. It produces the error as the function's return value. The term "panic" refers to the signaling mechanism, not to a crash. Because an error can never reach `main` unhandled, a panic never terminates the program; [`crash!`](#main-and-crash) does.

### Performance: keep error types small

The result of a panicking function is returned in registers only while it is at most 16 bytes (on x86-64): an 8-byte header holding the tag and the source location, plus the largest of the return type and the error types in its set. When every payload is at most 8 bytes, the result travels in two registers.

One large error type in a set changes that for every function whose result has that set: they all return through memory. That is correct, only slower. The compiler emits a remark when a result type exceeds 16 bytes, naming the payload that pushed it over. To keep a large error cheap, store its bulky part behind a pointer, or give the detailed context its own error type that only cold paths produce. Each error type over 8 bytes also gets a warning where the set is formed.

---

## Summary

```kairo
// An error type: any movable type (op panic gives it a message)
struct DivideByZero {
    fn op panic (const self) -> string { return "division by zero" }
}

// Function that may panic; its set is inferred: DivideByZero
fn divide(a: i32, b: i32) panic -> i32 {
    if b == 0 {
        panic DivideByZero {}
    }
    return a / b
}

// A declared set
fn checked_divide(a: i32, b: i32) panic(DivideByZero) -> i32 = divide(a, b)

// Full handling: no panic propagation
fn safe_divide(a: i32, b: i32) -> i32 {
    try {
        return divide(a, b)
    } catch e: DivideByZero {
        std::io::println("error: division by zero")
        return 0
    }
}

// Partial handling: propagates unhandled types
fn partial() panic -> i32 {
    return try parse_and_validate()
        catch e: RangeError => -1
    // IOError propagates
}

// Expression form, and an arm that leaves
fn expression_forms(s: string) -> i32 {
    var result = try divide(10, 0) catch => 0
    var port = try parse_port(s) catch => return result
    return port
}

// A closure declares its set
var risky = fn () panic(DivideByZero) -> i32 { return divide(1, 0) }

// A generic body: its set is the requirement's, at the bound (E)
fn <E, T impl Source<E>> first(src: T) panic -> i32 { return src.read() }

// Scope exit
fn with_cleanup() panic {
    var resource = acquire()
    finally { release(resource) }
    do_work(resource)
}

// Stopping the program
fn main() -> i32 {
    return try partial() catch => crash!()
}
```

## See also

- [Control Flow](../expressions/control-flow.md#error-handling)
- [Assert](../expressions/control-flow.md#assert)
- [Operator Overloading: `op panic`](../abstraction/operator-overloading.md#op-panic)
- [Exceptions & Panics](../interop/exceptions.md)
- [Unwinding](../compile-time/attributes/builtin.md#unwinding)
- [Requires and Panic](../abstraction/requires.md#requires-and-panic)
- [Where and Panic](../abstraction/where.md#where-and-panic)
- [Closure Modifiers](../expressions/closures.md#modifiers)
- [Diagnostics](diagnostics.md)
