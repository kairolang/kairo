# Generators

A function is a **generator** when its return type is written `-> yield T`. Calling it does not run the body; it returns a sequence that runs the body a step at a time as values are asked for, most often by a [`for` loop](../control-flow.md#for-range-and-iterator).

```kairo
fn generate_numbers() -> yield i32 {
    for i in 0..10 {
        yield i
    }
}

for n in generate_numbers() {
    std::io::println(n)
}
```

Only the written return type makes a generator. A spelled-out `-> Yield<T>` is an ordinary function that returns a `Yield<T>` value, and a `yield` in the body does not turn a function into a generator.

In a generator's body:

- `yield e` produces the next value. `e` must convert to `T`.
- Yielding a slice literal is an error: its backing array ends at the suspension, before the caller sees the value.
- A bare `return` ends the sequence early. `return e` is an error, since a generator has no return value.
- Falling off the end of the body also ends the sequence. There is no missing-return error.
- A generator with no `yield` at all is valid and produces nothing.

```kairo
fn first_positive(xs: [i32;]) -> yield i32 {
    for x in xs {
        if x > 0 {
            yield x
            return      // ok: ends the sequence
        }
    }
}                       // ok: falling off the end also ends it
```

`yield` is an error ([SC111E](../../errors/diagnostics.md#sc111e-yield-where-nothing-can-yield)):

- outside a function;
- inside a [closure](../closures.md) (closures cannot yield yet);
- in a function not declared `-> yield T`.

These functions cannot be generators ([SC112E](../../errors/diagnostics.md#sc112e-this-kind-of-function-cannot-be-a-generator)): `main`, constructors, destructors (`op finally`), `eval` functions, C-variadic functions, and functions returning `!`.

## Generator lifetimes

A generator can do one thing an ordinary function cannot: its suspended body keeps references to `self`, to [`@inout` arguments](parameter-modes.md), and to `@move` and `const` record arguments after the call that created it has returned.

- A loop like `for x in xs.gen()` keeps `xs` alive for the whole loop, so it is safe.
- A generator stored in a variable can outlive what it refers to, and then dangles.

Do not keep a generator longer than the object it was created from.

```kairo
var it = make_list().gen()   // the list is destroyed at the end of this statement
for x in it { }              // it reads a destroyed list
```

> [!NOTE]
> The compiler reports a generator kept longer than what it borrows where the whole lifetime is in one function: a generator over a temporary that initializes a variable, is assigned or is returned, and a generator over a local or a by-value parameter that is returned or stored where it outlives the local. `var g = walk([1, 2])` is an error; `for x in walk([1, 2])` is fine. See [Implementation Status](https://www.kairolang.org/docs/status/#not-diagnosed).

## Special return types

These return type modifiers interact with Kairo's concurrency and type system. Each is covered in detail on its respective page:

| Return type | Description | Details |
|---|---|---|
| `yield T` | Generator: produces a sequence of `T` values | [Generators](#generators) |
| `atomic T` | Atomic wrapper thread-safe operations | [Concurrency](../../memory/concurrency.md) |

Yielding a const place (a field in a `const self` generator) yields a copy; a move-only value cannot be yielded from a const place (SC182E).

## See also

- [Functions](README.md)
- [Default, Named, and Variadic Parameters](parameters.md)
- [Parameter Passing Modes](parameter-modes.md)
- [Function Overloading](overloading.md)
- [Function Declarations](declarations.md)
- [Control Flow](../control-flow.md)
- [Concurrency](../../memory/concurrency.md)
- [Closures](../closures.md)
- [Diagnostics](../../errors/diagnostics.md)
