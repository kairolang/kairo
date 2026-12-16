# Attributes

Attributes are compile-time AST transformations. They modify the structure of declarations renaming fields, injecting code, adding members with full access to the parsed syntax tree and type information. Unlike [macros](../macros/README.md), which operate on raw tokens before parsing, attributes run after parsing and can inspect and modify typed AST nodes.

| Property | Guarantee |
|---|---|
| Type safety | Yes |
| Hygiene | Yes |
| Scope | Yes |
| Expansion time | Compile time |
| Expansion order | Inner to outer |
| Expansion context | The node the attribute is attached to |

---

## Defining Attributes

> Attribute macros parse, but the compiler does not expand them yet: using one is rejected with [SC116E](../../errors/diagnostics.md#sc116e-a-feature-is-not-yet-supported) rather than doing nothing. See [Status](https://www.kairolang.org/docs/status/).

Attributes are defined with the `macro` keyword followed by `@name` and a parameter list. The first parameter is always a pointer to the AST node being transformed:

```kairo
import std::AST

macro @add_logging(node: *AST::FunctionDecl) {
    node->body.prepend(
        AST::parse!(std::io::println(f"entering {stringify!(node->name)}"))
    )
    node->body.append(
        AST::parse!(std::io::println(f"exiting {stringify!(node->name)}"))
    )
}
```

```kairo
@add_logging
fn process_data(x: i32) -> i32 {
    return x * 2
}
```

After expansion:

```kairo
fn process_data(x: i32) -> i32 {
    std::io::println("entering process_data")
    var __result = x * 2
    std::io::println("exiting process_data")
    return __result
}
```

### Node preservation rule

Attributes must preserve the node type. An attribute attached to a function declaration receives a `*AST::FunctionDecl` and must leave it as a function declaration it cannot replace it with a class or a variable. This ensures the expansion process is deterministic and the AST remains structurally consistent.

To add new nodes, create them with `@create AST::NodeType()` and attach them to the existing node (e.g., appending statements to a function body, adding members to a class).

---

## Attribute Arguments

Attributes can take additional arguments beyond the implicit node parameter:

```kairo
macro @repeat(block: *AST::Block, times: i32) {
    var original = block->clone()
    var *expanded = @create AST::Block()

    for i in 0..times {
        expanded->body.append(original.clone())
    }

    *block = *expanded
}

@repeat(3)
{
    std::io::println("hello")
}
```

After expansion:

```kairo
{
    { std::io::println("hello") }
    { std::io::println("hello") }
    { std::io::println("hello") }
}
```

Arguments are passed in parentheses after the attribute name at the use site. The node parameter is implicit it is always the declaration or block the attribute is attached to. The type of that parameter (`*AST::FunctionDecl`, `*AST::ClassDecl`, `*AST::Block`) is what decides where the attribute applies; there are no separate target keywords, and a name such as `@any` or `@stmt` is an unknown attribute.

An attribute's argument may be a type, written where the argument goes: `@name(Type)`. The built-in [`@set_global_allocator(A)`](builtin.md#set_global_allocator) already takes one, an allocator type.

---

## Overloading

Attribute definitions can be overloaded by node type or argument types. The compiler selects the correct overload based on what the attribute is attached to:

```kairo
macro @serialize(node: *AST::ClassDecl) {
    // generate serialization for a class
}

macro @serialize(node: *AST::StructDecl) {
    // generate serialization for a struct
}
```

```kairo
@serialize
class Config { ... }    // calls the ClassDecl overload

@serialize
struct Point { ... }    // calls the StructDecl overload
```

---

## Expansion Order

When multiple attributes are stacked on a single declaration, they expand inner to outer the attribute closest to the declaration runs first:

```kairo
@deserialize    // runs second, on the result of @serializable
@serializable   // runs first, on the original class
class Config {
    var host: string
    var port: i32
}
```

This allows attributes to compose `@serializable` can add serialization methods, and `@deserialize` can then inspect those methods to generate the inverse.

---

## Attaching Attributes

Attributes can be attached to any AST node:

```kairo
// On a function
@no_unwind
fn checksum(data: [u8;]) -> u32 { ... }

// On a class
@packed
class Header { ... }

// On a struct
@align(16)
struct SimdData { ... }

// On a block
@repeat(3)
{ std::io::println("repeated") }

// On a variable (if the attribute accepts VariableDecl)
@deprecated("use new_config instead")
var old_config: Config
```

An attribute can also be applied to an expression: `@name operand`, or `@name(args) operand`. The operand is one unary expression, including its calls, member accesses and initializers, so `@create Config(8080)` applies to the whole constructor call. Binary operators bind looser (`@a x + 1` is `(@a x) + 1`), and a member access on the result needs parentheses: `(@create Config(8080))->port`. At the start of a statement, an `@name` is an expression attribute when an expression follows it on the same line (`@destroy p`, `@create Config(8080)`); it attaches to the statement or declaration instead when what follows is a declaration (`@deprecated var`, `@copy fn`), a keyword statement (`@likely if`), a block (`@repeat(3) { ... }`), a loop label, or a line break.

> The [allocation attributes](builtin.md#the-allocation-attributes) (`@create`, `@try_create`, `@destroy`, `@alloc`, `@alloc_zeroed`, `@free`, `@resize`, `@resize_in_place`, `@try_resize_in_place`) have a meaning, in both construction forms (`@create T(args)`, `@create T { ... }`). Every other expression attribute parses but is rejected with [SC116E](../../errors/diagnostics.md#sc116e-a-feature-is-not-yet-supported). See [Status](https://www.kairolang.org/docs/status/).

---

## Built-in Attributes

The compiler handles a fixed set of attributes itself, with no `macro` definition behind them: layout, branch hints, diagnostics, unwinding, function hints, calling conventions, enums, conversions, ownership, C++ interop and the global allocator. They are listed, with their arguments, where each applies and an example of each, on [Built-in Attributes](builtin.md).

### Unknown and misplaced attributes

An attribute is never accepted and ignored. An attribute name the compiler does not know is an error, `unknown attribute '@name'`, with a fix-it that removes it and a suggestion when the name is close to a built-in one (`@pakced`: did you mean `@packed`?). A built-in attribute written where it does not apply is an error that says where it does (`'@packed' applies only to a class, struct or union`), also with a fix-it that removes it. A [user-defined attribute](#defining-attributes) is rejected with [SC116E](../../errors/diagnostics.md#sc116e-a-feature-is-not-yet-supported) for now: attribute macros parse, but they are not expanded yet.

---

## The `std::AST` API

Attribute definitions interact with the AST through the `std::AST` module. This module provides types representing each kind of AST node (`FunctionDecl`, `ClassDecl`, `StructDecl`, `Block`, `VariableDecl`, etc.) and methods for inspecting and modifying them.

> [!IMPORTANT]
> The `std::AST` API is under development. The full set of node types, their fields, and available methods will be documented once the API is finalized. The examples on this page demonstrate the intended usage patterns.

Key operations available on AST nodes:

| Operation | Description |
|---|---|
| `node->name` | Access the declaration name |
| `node->body` | Access the body (for functions, blocks) |
| `node->body.append(stmt)` | Add a statement to the end |
| `node->body.prepend(stmt)` | Add a statement to the beginning |
| `node->clone()` | Deep-copy the node |
| `AST::parse!(code)` | Parse a code fragment into an AST node |
| `@create AST::T()` | Create a new AST node of type T |

---

## Macros vs Attributes

| | Macros | Attributes |
|---|---|---|
| Operates on | Raw tokens | AST nodes |
| Type awareness | No | Yes |
| Expansion time | Before parsing | After parsing |
| Can modify structure | Token substitution only | Can transform the AST |
| Syntax | `name!(args)` | `@name` on declarations |
| Must preserve node type | N/A | Yes |

Use macros for simple substitutions and [conditional compilation](../macros/builtin.md#conditional). Use attributes for structural transformations that need to inspect or modify declarations.

See [Macros](../macros/README.md) for the token-level macro system.

---

## Summary

```kairo
// Define an attribute
import std::AST

macro @timer(node: *AST::FunctionDecl) {
    node->body.prepend(
        AST::parse!(var __start = std::time::now())
    )
    node->body.append(
        AST::parse!(std::io::println(f"elapsed: {std::time::now() - __start}ms"))
    )
}

// Use an attribute
@timer
fn expensive_computation() {
    // ... work ...
}

// Attribute with arguments
macro @version(node: *AST::ClassDecl, ver: string) {
    // add a static VERSION member to the class
}

@version("2.1.0")
class MyLibrary { ... }

// Stacked attributes (inner to outer)
@json_output
@validate_fields
struct ApiResponse {
    var status: i32
    var body: string
}

// Built-in attributes
@packed
@align(16)
struct CacheLine {
    var data: [u8; 64]
}

@likely if hot_path {
    fast_operation()
}
```

## See also

- [Macros](../macros/README.md)
- [Built-in Attributes](builtin.md)
- [Built-in Macros](../macros/builtin.md)
- [Compile-Time Eval](../eval.md)
- [Structures](../../types/structures.md#memory-layout)
- [Unions](../../types/unions.md#memory-layout)
- [Exceptions & Panics](../../interop/exceptions.md)
- [Operator Overloading](../../abstraction/operator-overloading.md#implicit-op-as)

## Pages in this folder

- [Built-in Attributes](builtin.md): Every attribute the Kairo compiler handles itself - layout, branch hints, diagnostics, unwinding, function hints, calling conventions, enums, conversions, ownership, C++ interop and the global allocator - with arguments, placement rules and examples.
