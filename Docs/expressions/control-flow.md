# Control Flow

Kairo's control flow is block-scoped and brace-delimited. Every statement-form branch, loop, and error-handling construct uses `{ ... }` there are no single-statement bodies. The value forms of `if`, `match`, and `try` write each arm as `=> expr` instead. Conditions are bare expressions (no parentheses required, though permitted for clarity). A struct literal may be used in a condition, as in `if P { a: 1 }.a == 1 { }`.

`=>` introduces exactly one value; `{ }` after a control keyword is always a statement block.

## In this section

- [Pattern Matching](pattern-matching.md): `match`, guards, destructuring, ranges, and exhaustiveness.

---

## Conditionals

### `if` / `else if` / `else`

```kairo
if x > 0 {
    std::io::println("positive")
} else if x == 0 {
    std::io::println("zero")
} else {
    std::io::println("negative")
}
```

Braces are mandatory on all branches. The condition must evaluate to [`bool`](../basics/primitives/README.md#bool) no implicit conversion from integers or pointers.

### `if` as an expression (ternary equivalent)

Kairo has no ternary `? :` operator. Use `if` as an expression instead:

```kairo
var x = if condition => 10 else => 20

var z = if a == b => 2 else if b > 2 => 1 else => 0
```

The form is `if cond => value else if cond => value else => value`. Every arm is one expression, and the final `else` is mandatory. All arms must produce the same type. Arms that are all untyped literals take the wider of their defaults: `if c => 1.0 else => 1e400` is not an error. With an expected type (an annotation or a parameter), every arm takes it: `take(if ro => 1 else => 2)` passes a `u16` to `fn take(m: u16)`.

When the arms have a [move-only](../memory/ownership.md#move-types) type, an arm that names a local or a by-value parameter moves it into the value. An arm that names a field, an element, a `const` parameter or a pointer's target is [SC182E](../errors/diagnostics.md#sc182e-a-value-that-cannot-be-copied-or-moved-out): copy it or borrow it instead.

```kairo
fn pick(c: bool, m: M) -> M {
    return if (c) => (m) else => M(2)        // moves the parameter m
}

fn field(c: bool, h: *H) -> M {
    return if (c) => (h->m) else => M(2)     // error SC182E: a field is not moved
}
```

#### Arms are expressions, not blocks

A braced arm is an error ([S073E](../errors/diagnostics.md#s073e-braced-value-arm-in-an-if-try-or-match-expression)), and the compiler offers a fix-it. An arm needs a value: `=>` with nothing after it is an error. For several statements, use a [statement expression](../basics/operators.md#statement-expressions): So is `=>` followed by braces, in an `if` or a `match` arm: `=> { e }` loses its braces and `=> { x(); y(); }` loses its `=>` (the fix-it does either). A one-element set as an arm's value takes a trailing comma, `=> { e, }`; two or more elements and map literals are unaffected.

```kairo
var v = if ready => ({ var t = load(); t.normalize(); (t.value); }) else => 0
```

#### How far an arm extends

The last arm takes everything to its right that is part of the same expression:

```kairo
var z = if c => 1 else => 0 + 5     // else => (0 + 5)
```

An arm stops at `,`, `)`, `]`, `}`, and the end of the line, so call arguments work without parentheses:

```kairo
draw(if wide => 80 else => 40, height)
```

Using an `if` as the operand of an operator is legal, but it produces a warning ([S078W](../errors/diagnostics.md#s078w-if-or-try-expression-as-an-operators-operand)). Parenthesize it:

```kairo
var w = base + (if wide => 80 else => 40)
```

#### Line breaks

You may break before or after `=>`, and before `else`:

```kairo
var z = if a == b
    => 2
    else if b > 2
    => 1
    else
    => 0
```

Inside an arm the ordinary rule applies: break after an operator, not before it.

#### Nesting

A nested `if` in any arm except the last must be in parentheses, and so must an `if` used as a condition. Otherwise it is a compile error ([S077E](../errors/diagnostics.md#s077e-nested-if-or-try-expression-must-be-parenthesized)), and the compiler offers a fix-it. A nested `if` in the final `else` arm is allowed, but write it as `else if`: `else => if` produces a warning ([S079W](../errors/diagnostics.md#s079w--between-else-and-if-is-redundant)).

```kairo
var r = if a => (if b => 1 else => 2) else => 3     // ok
var r = if a => if b => 1 else => 2 else => 3       // error: parenthesize the inner if
```

#### In statement position

A value-form `if` in statement position is an ordinary expression statement. Its value is discarded:

```kairo
if verbose => log_full(e) else => log_short(e)
```

> [!TIP]
> The compiler warns if `else if` nesting exceeds 3 levels. Consider restructuring deeply nested conditionals into a `match` or separate function.

### Empty branches

Empty branches are legal in statement form. The compiler will not warn this is intentional for cases where only one side of a conditional has work to do:

```kairo
if condition {
    // intentionally empty
} else {
    handle_false_case()
}
```

---

## `match`

`match` is covered in [Pattern Matching](pattern-matching.md).

---

## Loops

### `for` range and iterator

Range-based and iterator-based `for` loops use the `in` keyword:

```kairo
for i in 0..10 {
    // i = 0, 1, 2, ..., 9
}

for i in 0..=10 {
    // i = 0, 1, 2, ..., 10
}

for item in collection {
    // iterates using the collection's fn op in (self) -> yield T
}
```

The range operators `..` and `..=` produce a `Range` object that implements the iterator protocol. Any type that defines `fn op in (self) -> yield T` is iterable. Defining `begin()` and `end()` on a Kairo class does not make it iterable. See [Operators](../basics/operators.md#ranges) for the `Step` interface and [Operators](../abstraction/operator-overloading.md#special-operators) for the `op in` overload. A `const` iterable uses `op in (const self)`, and so does any loop over a mutable iterable that has no `*x` binder, so a by-value parameter a loop only reads is passed by reference; a type whose `op in` takes `self` cannot be iterated through a const value (SC063E). A plain binder is a copy of each element of a copyable type; a binder of a non-copyable element borrows it read-only, and a `const` binder always borrows. A binder with a written type converts into a new value, as `var y: T = elem` does.

```kairo
for y: i64 in xs { }     // converts each element to i64
for const s in names { } // borrows, no copy
for s in names { }       // borrows when string is not copyable here
```

Over a generator (a call of a `-> yield T` function, or a `Yield<T>` value) a move-only element is moved into the binder instead: the generator gives each value up when it is resumed. The binder is then an ordinary variable; it can be passed on, and reading it after that is SC052E. Bind `*x` for the element's address. Over a generator whose declaration yields a pointer (`-> yield *T`, such as a map's `keys()`, which yields `*const K`), a single `*k` or `const *k` binder is the pointer the generator yielded, as over an `op in` that yields `*T`: `k->copy()` copies the key, `k.copy()` the pointer. A plain binder there is the pointer itself.

An [imported C++ class](../interop/calling.md) iterates the way a C++ range-based `for` does: through its member `begin()` and `end()`, or else through free `begin()` and `end()` functions found by argument-dependent lookup.

The header expression is evaluated once. The temporaries a call in it creates live until the loop ends: the object a method is called on, a value passed to a `const` parameter, and what those are built from. `for line in read_file(path).lines()` and `for part in text.split(';')` are safe, because the generator reads its receiver and its pattern on every step. Each is destroyed once, after the last iteration, however the loop is left. A temporary created inside an `if`, `&&` or `||` arm of the header lives until the loop ends too, and is destroyed after the last iteration only if its arm ran. The elements of an array literal in the header are temporaries of the header as well.

### Multi-variable iteration

If the collection yields [tuples](../basics/collections.md#tuples-t1-t2-), [destructure](../basics/variables.md#destructuring) directly in the loop header:

```kairo
for (key, value) in some_map {
    std::io::println(f"{key} = {value}")
}

for (a, b) in pairs {
    // a and b are the first and second elements of each yielded tuple
}
```

The tuple arity in the loop header must match the arity yielded by the collection.

### `for` C-style

Traditional three-part `for` loops are also supported:

```kairo
for var i = 0; i < 10; i++ {
    // classic index loop
}
```

The init clause declares a new variable scoped to the loop body. The condition and step are bare expressions.

The init clause may be empty, to loop over a variable declared before the loop:

```kairo
var i = 0
for ; i < 10; i += 1 {
    if i == 3 { continue }   // the step still runs
    // ...
}
```

Unlike the equivalent `while` loop, `continue` in a C-style `for` still runs the step.

### `while`

```kairo
while condition {
    // loop body
}
```

The condition is evaluated before each iteration. No implicit conversion from integers must be `bool`.

### `loop`

`loop` is an unconditional infinite loop. It runs until an explicit `break` or `return`:

```kairo
loop {
    var input = read_line()
    if input == "quit" {
        break
    }
    process(input)
}
```

### Labeled loops

Labels allow `break` and `continue` to target a specific enclosing loop. The syntax is `label: for`/`while`/`loop`:

```kairo
outer: for i in 0..10 {
    inner: for j in 0..10 {
        if some_condition {
            break outer    // exits the outer loop entirely
        }
        if other_condition {
            continue inner // skips to next iteration of the inner loop
        }
    }
}
```

Labels follow the same [naming conventions](../basics/variables.md#naming-conventions) as variables (`snake_case`). `break` and `continue` without a label target the innermost enclosing loop.

---

## `break` and `continue`

| Statement | Behavior |
|---|---|
| `break` | Exits the innermost loop |
| `break label` | Exits the loop identified by `label` |
| `continue` | Skips to the next iteration of the innermost loop |
| `continue label` | Skips to the next iteration of the loop identified by `label` |

`break` and `continue` are statements, not expressions they do not produce values. Inside a `match` nested within a loop, `break` exits the **loop**, not the match (match cases are already isolated blocks with no fall-through by default).

---

## Error Handling

### `try` / `catch`

`try`/`catch` handles panics from functions annotated with the `panic` specifier. The compiler statically verifies that `catch` blocks cover all panic types that can propagate from the `try` body uncovered types are a compile error. See [Panic](../errors/panic.md) for the full panic model.

```kairo
try {
    risky_operation()
} catch {
    // catch-all any panic type
    std::io::println("something went wrong")
}
```

Catch blocks can filter by specific error types. An error type is any movable type; it may define [`op panic`](../abstraction/operator-overloading.md#op-panic) to give itself a message. The compiler checks exhaustiveness against the panic sets of the called functions:

```kairo
struct IOError {
    var path: string
    fn op panic (const self) -> string { return f"cannot read {self.path}" }
}

struct ParseError {
    var line: i32
    fn op panic (const self) -> string { return f"parse error on line {self.line}" }
}

fn load_data(path: string) panic(IOError, ParseError) -> Data { /* ... */ }

try {
    load_data("data.txt")
} catch e: IOError {
    std::io::println(f"IO error: cannot read {e.path}")
} catch e: ParseError {
    std::io::println(f"parse error on line {e.line}")
}
```

A bare `catch` (no type) acts as a catch-all and satisfies exhaustiveness for any remaining types. Each typed arm catches exactly its type, with no subtyping between error types; an arm for a type the body cannot panic with is a warning. See [Panic](../errors/panic.md#arms-match-exact-types).

### `try`/`catch` as an expression

```kairo
var n = try parse(s) catch e: ParseError => -1 catch => 0
```

The form is `try operand catch ... => value`. There is no arrow after `try` itself; the operand runs until the first `catch`. Every catch arm takes one of these forms:

```kairo
var a = try f() catch => v               // catch-all
var b = try f() catch e => v             // catch-all, binds e
var c = try f() catch var e => v         // binds e as var
var d = try f() catch const e => v       // binds e as const
var g = try f() catch e: ParseError => v // only ParseError
```

A bare name after `catch` is a binding, not a type: `catch ParseError => v` binds a variable named `ParseError`. Filter by type with `catch e: T`. At least one arm is required, and a default arm must be last. All arms must produce the same type. `finally` is not permitted in expression form.

Catch arms that are all untyped number literals take the wider of their defaults, as the arms of an `if` do.

Each `catch` may start a new line:

```kairo
var n = try parse(s)
    catch e: ParseError => -1
    catch => 0
```

A bare `try {` always begins a statement-form `try`. To `try` several statements as a value, use a statement expression: `try ({ ...; (value); }) catch => ...`.

{/* TODO(docs): how to `try` a set literal or anonymous initializer as the operand. `try ({1, 2})` parses as a statement expression and is rejected (S052E), although the S073E explain text recommends it. */}

A `try` inside another `try`'s operand or arms must be parenthesized. Without the parentheses, the inner `try` would take every following `catch`:

```kairo
var n = try (try f() catch => 1) catch => 2
```

The last arm of a `try` extends as far right as it can, like the last arm of an `if`. See [How far an arm extends](#how-far-an-arm-extends).

### `finally`

A `finally` written directly after a `try`/`catch` belongs to the `try`: it runs when the `try` statement is done, on every way out of it (normal exit, `return`, `break`, `continue` or an uncaught panic), and before the statement that follows.

```kairo
fn work() {
    try {
        do_work()
    } catch e: IOError {
        handle_error(e)
    } finally {            // runs when the try is done, a return included
        release_resource()
    }
    log("done")            // runs after release_resource()
}
```

The form reads as `{ finally { release_resource() } try { ... } catch { ... } }`: the `finally` is registered first, in a block of its own that holds the `try`. A `finally` anywhere else is the standalone scope-exit form described below.

### Standalone `finally` (scope exit)

`finally` can also appear without a preceding `try`. In this form it is a scope-exit block: its body runs when control leaves the enclosing scope, however it leaves:

```kairo
fn process_file(path: string) panic -> void {
    var fd = open(path)
    finally {
        close(fd)   // runs on normal return, panic, or early return
    }

    // ... work with fd ...
    if bad_data {
        return   // finally still runs
    }
    // ... more work ...
}
```

A standalone `finally` behaves like the [destructor](../types/classes/lifecycle.md#destructors---op-finally) (`fn op finally(self)`) of a local declared at the same point (the compiler lowers it to exactly that):

- **It is tied to the enclosing block, not the function.** A `finally` inside an `if` body or a loop body runs when that block ends. In a loop it runs at the end of every iteration that reached it.
- **It only runs if execution reached it.** A `return` or panic before the `finally` statement skips it, just as a local that was never declared is never destroyed.
- **It runs on every exit from the scope.** That includes falling off the end, `return`, `break`, `continue`, and a panic leaving the scope.
- **It runs in reverse order with everything else in the scope.** Multiple `finally` blocks and local destructors run in reverse declaration order (LIFO), so a `finally` written after a local runs before that local is destroyed.

```kairo
fn copy_all(paths: [string]) {
    for path in paths {
        var fd = open(path)
        finally {
            close(fd)   // runs at the end of each iteration, not when copy_all returns
        }
        copy(fd)
    }
}
```

A `finally` body is checked against every exit where it runs. Whatever the rest of the block does after the `finally` may already have happened when the body runs, so a nullable checked before the `finally` is non-null in the body only if nothing after the `finally` in that block can make it maybe null. A write in the body takes effect where the body runs: the statements after the `finally` do not see it, and the code after the block does. See [`finally` bodies](../basics/nullables.md#finally-bodies).

---

## `assert`

`assert` checks a condition. It takes an expression and an optional diagnostic message:

```kairo
assert index < len, "index out of bounds"
assert count > 0
```

An `assert` is checked in every build, at every optimization level. The condition is evaluated; if it is false, the program aborts with the message or a generated diagnostic. Where a check must cost nothing in an optimized build, use [`@assume`](#assume).

The message is evaluated once, only when the condition is false, and printed after the source location and the condition. It must be a `string` (SC028E otherwise).

The `-fassert-mode` compiler flag replaces the default failure behavior:

| Mode | Behavior |
|---|---|
| `crash`  | Crashes with the provided message or a generated diagnostic: prints it with the source location and terminates, like [`crash!()`](../errors/panic.md#main-and-crash). A failed assert is never a [panic](../errors/panic.md): it joins no panic set and cannot be caught |
| `return` | Returns a default-constructed value of the function's return type |
| `log` | Logs the assertion failure and continues execution |

> [!WARNING]
> `return` mode silently swallows assertion failures and produces a default-constructed value. This can mask bugs and produce incorrect results downstream.

Asserts cannot appear at file scope they are only valid inside function bodies.

---

## `panic`

`panic` is a statement that raises an error from the current function: the function returns the error to its caller instead of a value. Functions that can panic must be annotated with the `panic` specifier in their signature, and the compiler enforces that callers handle the panic via `try`/`catch` or propagate it. The value panicked can be of any movable type (see [Error Types](../errors/panic.md#error-types)).

```kairo
struct DivideByZero {
    fn op panic (const self) -> string { return "division by zero" }
}

fn divide(a: i32, b: i32) panic -> i32 {
    if b == 0 {
        panic DivideByZero {}
    }
    return a / b
}
```

A panic never stops the program: an error can't reach `main` unhandled. To stop the program, use `crash!()`. See [Panic](../errors/panic.md) for the full panic model, including panic sets, `main` and `crash!`, and the zero-cost codegen strategy.

---

## `return`

`return` exits the current function with a value. If the function returns `void`, `return` takes no operand.

```kairo
fn max(a: i32, b: i32) -> i32 {
    return if a > b => a else => b
}
```

A statement written after a `return` in the same block (or after a `break`, `continue`, `panic` or `jump!`) can never run, and the compiler warns about it ([SC003W](../errors/diagnostics.md#sc003w-unreachable-code)). A `return` inside a closure ends only the closure.

## Blocks and Scope

A block is a brace-delimited sequence of statements. Every block introduces a new lexical scope variables declared inside are not visible outside, and [destructors run at the closing brace](../memory/ownership.md#destruction-order) in reverse declaration order.

```kairo
{
    var x = 42
    var y = compute(x)
    // x and y are live here
}
// x and y are destroyed and no longer accessible
```

A plain block does not produce a value. To compute a value with statements, use a [statement expression](../basics/operators.md#statement-expressions), whose value is its last expression:

```kairo
var result = ({
    var tmp = expensive_computation()
    tmp * 2   // result = tmp * 2
})
```

A branch of an `if` or `match` expression that needs statements can use one too.

Anonymous blocks are useful for limiting the lifetime of temporary resources without introducing a function:

```kairo
fn process() {
    var config = load_config()

    {
        var lock = acquire_mutex()
        // critical section
        write_shared_state(config)
    }
    // lock is destroyed here mutex released

    do_unrelated_work()
}
```

All control flow constructs (`if`, `match`, `for`, `while`, `loop`, `try`) create implicit blocks their bodies follow the same scoping and destruction rules.

See [Variables](../basics/variables.md#scope-and-lifetime) and [Tether](../memory/tether/README.md) for full lifetime semantics.

---

## Jumps

For low-level control flow (state machines, interpreters, hot loops), Kairo provides labeled jumps via [compiler intrinsics](../compile-time/macros/builtin.md#compiler-intrinsic-macros):

```kairo
label!(entry)
// ... code ...
jump!(entry)   // unconditional jump to 'entry'
```

`jump!` can only target labels within the same function cross-function jumps are a compile error. Labels declared with `label!` are not the same as loop labels; they are raw branch targets with no structured control flow guarantees.

> [!CAUTION]
> `jump!` bypasses destructors and `finally` blocks. Jumping over a variable's declaration and then referencing it is undefined behavior. Use structured control flow (`loop`, `break`, `return`) unless you have a concrete reason not to.

Kairo does not have a `goto` keyword. `label!` and `jump!` are compiler intrinsics surfaced with macro syntax to make jump usage explicit and greppable in a codebase. They are not user-defined macros see [Macros](../compile-time/macros/README.md) for the macro system.

---

## Compile-Time Branching

`eval if` selects a branch at compile time. The condition must be a compile-time constant expression if it is not, the compiler emits an error. Only the selected branch is included in the final program; the other branches are discarded entirely (no codegen, no type-checking).

```kairo
eval if defined!(__linux__) {
    fn init() { /* linux-specific init */ }
} else if defined!(_WIN32) {
    fn init() { /* windows-specific init */ }
} else {
    fn init() { /* fallback */ }
}
```

This is equivalent to `#if` / `#elif` / `#else` in C/C++, but operates on Kairo's compile-time evaluation system rather than a preprocessor. See [Eval](../compile-time/eval.md) for details on what qualifies as a compile-time constant.

---

## Branch Hints

Kairo provides [attributes](../compile-time/attributes/builtin.md#branch-hints) to communicate branch likelihood to the compiler's optimizer. These map directly to LLVM's branch weight metadata and `__builtin_expect` semantics in the generated code.

```kairo
@likely if hot_path {
    fast_operation()
} else {
    slow_fallback()
}

@unlikely if rare_error {
    handle_error()
}
```

| Attribute | Meaning |
|---|---|
| `@likely` | The condition is expected to be true in the common case |
| `@unlikely` | The condition is expected to be false in the common case |
| `@unpredictable` | The condition follows no pattern; the optimizer may select between both sides instead of branching |
| `@unreachable` | Reserved: rejected with SC116E; use `__builtin_unreachable()` |

### Hints on `else` and `else if`

The hint on the first `if` goes in front of it. A hint for a later branch goes in front of the `else` that opens it: each one is for the branch it precedes.

```kairo
@likely if a {
    ...
} @unlikely else if b {
    ...
} @unlikely else {
    ...
}
```

`@unlikely else if b` is the hint for the `else if` branch; `@unlikely else` is the hint for the final block. A newline may separate the `}` from the attribute, so this is the same chain:

```kairo
@likely if a {
    ...
}
@unlikely else if b {
    ...
}
@unlikely else {
    ...
}
```

Only `@likely` and `@unlikely` may precede `else`; any other attribute there is an error. An attribute that is not followed by `else` is not taken: it belongs to the next statement.

### `@assume`

`@assume(cond)` tells the optimizer that `cond` is true at that point, so it can drop checks and pick better code for everything after. It is a statement of its own, alone on its line (a trailing `;` is fine), and attaches to nothing.

```kairo
fn sum(xs: *i32, n: usize) -> i32 {
    @assume(n > 0)          // the loop below runs at least once
    var total = 0
    for var i: usize = 0; i < n; ++i {
        total += xs[i]
    }
    return total
}
```

`@assume(x > y) foo()` on one line is an error, with a fix-it that puts `foo()` on its own line: the attribute form would suggest the assumption applies to `foo()`, and it does not. The condition must be a `bool`, and `@assume` takes exactly one.

In an optimized build a false assumption is undefined behavior: the compiler does not check it and may build code that is wrong for every input that breaks it.

An unoptimized build (`-O0`, which is the `debug` profile) checks it instead. The condition is evaluated, and a false one stops the program with a trap at that `@assume`, so a debugger shows the line of the assumption that did not hold. Nothing is printed. From `-O1` up the check is gone and the condition is not evaluated, so do not put a call the program relies on inside it. Use [`assert`](control-flow.md) when you want a check that stays in every build.

Outside an [`unsafe`](../memory/unsafe.md) block, `@assume` and `__builtin_unreachable()` are a warning ([SC362W](../errors/diagnostics.md#sc362w-an-unchecked-assumption-outside-unsafe)) from `-O1` up, where the assert is stripped and a false condition is undefined behavior. At `-O0` the condition is asserted and there is no warning. Wrapping the statement in `unsafe` acknowledges the risk:

```kairo
fn f(n: i32) -> i32 {
    @assume(n > 0)             // warning at -O1 and above
    unsafe { @assume(n > 1) }  // acknowledged: no warning
    return n
}
```

`@unreachable` is reserved for a branch that never executes. It is not implemented: it is rejected with [SC116E](../errors/diagnostics.md#sc116e-a-feature-is-not-yet-supported). See [`@unreachable`](../compile-time/attributes/builtin.md#unreachable). To tell the optimizer a point is never reached, call `__builtin_unreachable()`; reaching it is undefined behavior, and outside `unsafe` it warns from `-O1` up (SC362W).

Branch hints cannot be applied to `eval if` branches compile-time branches are resolved before codegen and have no runtime cost to optimize.

---

## The Never Type

Functions that never return (they crash, loop forever, or call a noreturn function) use `!` as their return type. A `-> !` function cannot be [`panic`](../errors/panic.md#panic-and-no-return-):

```kairo
fn fatal(msg: string) -> ! {
    std::io::println(msg)
    crash!()
}

fn event_loop() -> ! {
    loop {
        process_events()
    }
}
```

`!` is the **never type**. It is a subtype of every type, meaning it can appear anywhere a value is expected. This makes it valid in expression contexts:

```kairo
var x: i32 = if valid => compute() else => fatal("invalid state")
// fatal() returns ! which coerces to i32
```

Because a call to a `-> !` function never comes back, a statement after it in the same block is unreachable, and the compiler warns ([SC003W](../errors/diagnostics.md#sc003w-unreachable-code)). The same holds after an `if` whose every branch leaves, an exhaustive `match` whose every arm leaves, and a `loop` or `while true` that no `break` exits.

See [Functions](functions/README.md) for return type syntax and [Type System](../types/type-system/README.md) for how `!` interacts with type inference.

---

## `return`

`return` exits the current function with a value. See [Functions](functions/README.md) for full details on return types, `void` returns, and expression-bodied functions.

---

## Short-Circuit Evaluation

`&&` and `||` are guaranteed left-to-right with short-circuit evaluation. The right operand is not evaluated if the left operand determines the result:

```kairo
if ptr != null && *ptr == 42 {
    // safe: *ptr is only evaluated if ptr (a *i32?) is non-null, so ptr is narrowed there
}
```

This is identical to C/C++ behavior and is guaranteed by the language specification, not an optimizer artifact.

---

## Control Flow Not in Kairo

For C++ developers the following C++ constructs have no equivalent in Kairo:

| C++ Construct | Kairo Alternative |
|---|---|
| `? :` (ternary) | `if`/`else` expressions |
| `goto` | `label!` / `jump!` intrinsics |
| `do { ... } while` | `loop` with a conditional `break` at the end |
| `switch` fall-through | `match` but [no fall-through](pattern-matching.md#no-fall-through) |
| `throw` / C++ exceptions | `panic` / `try`/`catch` (see [Panic](../errors/panic.md)) |
| `#if` / `#ifdef` | `eval if` (see [Eval](../compile-time/eval.md)) |
| `constexpr` / `consteval` | `eval` functions / vars (see [Eval](../compile-time/eval.md)) |

## See also

- [Pattern Matching](pattern-matching.md)
- [Operators](../basics/operators.md)
- [Panic](../errors/panic.md)
- [Eval](../compile-time/eval.md)
- [Functions](functions/README.md)
- [Variables](../basics/variables.md#scope-and-lifetime)
- [Attributes](../compile-time/attributes/builtin.md#branch-hints)

`const` on a pointer binder stops reseating it (`x = &y` is an error); whether `*x` may be written follows what the iterable yields: over a call of a `-> yield *T` generator, a mutable fixed array or a mutable slice it may, over a type's `op in` the binder selects `op in (const self)`. Over a type's own `op in`, including the builtin containers, what `op in` yields decides the binders: `for *x` needs an `op in` that yields `*T`, and over a const container it is `for const *x` (SC298E otherwise). Over a map, `for (k, v) in m` binds each key and value by the rule below, and `for (k, *v) in m` binds a pointer to the stored value, so `*v = x` changes the map; a key is never writable through a loop. Each plain binder in a binder list copies its part when the part's type can be copied, and otherwise borrows it read-only; a `const` binder always borrows. `for (const *k, const *v) in m` reads every entry with no copy. Over a generator value the tuple is given up at each step, and its parts are moved into the binders. Over a call of a generator, `for *x` binds a pointer to const unless every `yield` names a mutable place (SC071E for a write through it). Over a generator value held in a variable or returned as a `Yield<T>`, the loop cannot see the yields: the binder is written `for const *x` (an error with a fix-it otherwise). See [Iteration: `op in` and loop binders](../abstraction/operator-overloading.md#iteration-op-in-and-loop-binders).
