# Parsing

The parser turns the preprocessed tokens of one file ([Lexing.md](Lexing.md#preprocessor)) into a syntax tree, a table of the declarations of each scope, and the syntax diagnostics of the file. It is recursive descent, with a Pratt loop for expressions. It runs twice per file: an index pass records which names are types, generics and macros, and the full parse then uses those records to settle the ambiguities of the grammar. Where parsing sits in a compilation is in [Pipeline.md](Pipeline.md#compilation-phases).

## Parser structure

### Statement ends

A newline or a `;` ends a statement. Inside a bracketed construct, newlines are skipped up to the matching closer. A node's source range ends at its last token; newlines skipped inside brackets are never part of it.

Two continuations cross a newline outside brackets. An infix operator at the end of a line takes its right operand from the next line; a line that ends in `..` or `..=` is an open range instead. An infix operator at the start of the next line continues the expression, and so does a `.`, `->`, `?.` or `?->` that continues a member chain. The tokens that can also begin an expression end it instead: `+ - * & ~ ! ? @ = ++ -- .. ...` and `as`. `impl` and `derives` are infix operators in an expression (a conformance constraint), so `a`, a newline, `impl`, a newline and `T` are the one constraint `a impl T`.

A comment that reaches the parser ([Lexing.md](Lexing.md#comments)) becomes an annotation on the next declaration, or a trailing annotation on the previous one.

### The two passes

The index pass uses the declaration grammar of the full parse, but it stops after the head of each declaration (the name, the generic parameters, the specialization pattern) and skips signatures, function bodies and statements. It reports no diagnostics. For each name it records what the name declares (a class, a struct, an enum, a union, an interface, a type alias, a function, a variable) and whether it is generic. Every branch of an `eval if` is indexed, since Sema decides which branch is taken. A declaration is generic when it has type parameters or is a primary template; an explicit or partial specialization does not make its name generic.

The index pass runs for every file of the program before any full parse starts, so a full parse can consult the index of any imported file. Diagnostics are reported in file order, so the output of a parallel run is that of a serial one. `--syntax-only` indexes every file and fully parses only the input file.

### Top level

For each top-level item the parser reads the leading annotations, takes `@set_global_allocator(...)` as a property of the program, takes a bare `module a::b` as the module pin of the file ([Imports.md](Imports.md#module-pinning)), and reads anything else as a declaration or as a statement ([Disambiguation](#disambiguation)). A file may hold top-level statements; what they mean is in [ScriptMode.md](ScriptMode.md#script-files).

An item never fails silently: an item that fails with no error of its own is S063E at its first token, and parsing resumes at the next line or declaration. A function name with a leading `::`, as in `fn ::gf` or `fn ::ns::f`, is S093E at the name, and the declaration is parsed on without the `::`.

### Parse output

For each scope that declares names, the parser builds a table of them. It reports nothing while it does: duplicates, forward declarations with their definitions, and specializations all stay in the table for Sema ([NameResolution.md](NameResolution.md#declaration-validation)).

- The declarations of an anonymous container (an anonymous module, a visibility group, an `eval` block, an `ffi` block) belong to the enclosing scope.
- The members of an extension belong to the extension.
- A function in the body of a type that is named as the type is a constructor.
- An out-of-line definition, `fn Class::method`, is in no table and is kept apart. Generic arguments after a qualifier segment (`Box<T>::`) belong to the qualifier only when `::` follows them; otherwise `<` after the name is a specialization pattern.
- Locals and parameters are in no table. A type or a function declared in a function body has tables for its own members, and its name is in none.

Every file except the root also declares its own module, named by the last segment of its module path, so a plain `import bar` binds a declaration. The root file has no name and no such declaration.

## Disambiguation

The grammar has ambiguities that tokens alone cannot settle. The parser settles each at a fixed point, from lexical scope, from the index pass and, where those give no answer, from a tentative parse.

### Generic arguments or comparison

When `<` follows a name in expression position:

1. A lexical binding (a parameter, a local) shadows everything. A type parameter of the enclosing function or type, or a `var` bound to a generic closure, is generic. Any other binding is a value, so `<` is a comparison: a value parameter followed by `<` compares, and `T<>` with `T` a type parameter is a written empty list.
2. Otherwise the index of the file decides, looked up from the innermost enclosing named module out to the file's top level; the first level that has the name decides. Any generic entry for the name makes it generic, whichever overload is first. If every entry is a variable, `<` is a comparison. A known function or type that is not generic gives no verdict, so `foo<a>(10)` can still report that `foo` takes no generic arguments while `foo < limit` is a comparison.
3. When the index of the file does not have the name, the indexes of the files it imports are asked: a wildcard import with the name as written, and a selective import through the visible name of the item (its alias, if it has one). A plain import of a module contributes nothing to an unqualified name. A hit makes the name generic.
4. Without a verdict, generic arguments are parsed tentatively and kept only if the list parsed, is not empty (an empty list is kept where the name is known generic, by rules 1 to 3), and the next token can follow a generic name: `(`, `.`, `->`, `::`, `?.`, `?->`, `[`, `{`, `,`, `;`, `)`, `]`, `}`, a newline or the end of the file. Otherwise `<` is a comparison.

A list parsed tentatively that holds a `&&` or `||` outside brackets is a comparison too when a `(` follows its `>`: `a.f < 0 || b.f > (c)` stays two comparisons. A member's generic call whose argument is a logical value takes it as an `eval` constant (`a.f<K>(c)`).

`Self` never takes generic arguments, and `<` after it is always a comparison.

A generic argument that starts with `(` is a grouped or tuple type when its contents parse as a type, and a value expression otherwise: `Arr<(2 + 1)>` passes the value 3, `Box<(*i32)?>` the nullable pointer type. A list parsed tentatively reads an argument that starts with `(` only as a type, so `x.f < (1) || y > (2)` stays a comparison; after a name known to be generic such an argument may be a value. A tuple, a list or a struct literal whose bracket ends the argument is a value in a tentative list too, `q.pick<(3, 1.5)>()`; a parenthesized expression is not.

Inside a generic argument list a `>` or `>>` is an operator when the next token on the line is a literal, a name, `!`, `~`, `-`, `sizeof` or `alignof`, and a later `>` closes the list: `Flag<N > 8>`, `Buf<N >> 1>`. After the type of a cast, `sizeof` or `alignof`, `-` and `!` continue the expression instead. A list parsed tentatively also needs the `>` to be chained to the list's `<` or to its closer, with no comma and no operator as loose as a comparison between them.

After a qualified name (`a::b::f<`), the same rule applies at the scope the qualifier names when the file declares it (a module block, a nested module, a type); a qualifier the file does not declare, or a name that scope lacks, falls back to rules 2 to 4 for the bare name. A qualified name `a::b<` is decided by rules 2 to 4 at the scope `a` names: a module or type of the file, or, for a handle that a plain, aliased or symbol-path import or a selective item binds, the module or type it names in the imported file. A wildcard import, a name two imports bind and a name a lexical binding shadows give no scope, and rule 3 then applies to the last name.

A generic list that is closed by `>>` or `>>>` splits the token between the lists it closes. The token after a list closed that way is read as it is after a single `>`: a newline after `f<i32, B<i32>>` ends the statement. The lexer already splits `>=>` and `>>=>` ([Lexing.md](Lexing.md#operators-and-punctuation)).

### Declaration or statement

The first keyword of an item decides whether it is a declaration or a statement:

| Lead | The item is |
|---|---|
| `var`, `const` | a statement, which is a plain binding or a destructuring; `const static`, `const thread`, `const eval`, and `const` before a function are declarations, so both orders of the modifiers build the same tree |
| `thread` | a declaration when a binding follows (`thread n: T`), and otherwise an expression (`thread work()`) |
| `eval` | a declaration for `eval { }`, `eval fn` and `eval N = e`; `eval if`, `eval for` and `eval f(3)` are statements |
| `fn` | a declaration; an anonymous closure that is invoked in place, `fn () { }()`, is a statement |
| `inline` | a declaration for `inline fn`; an inline foreign block, `inline "..." { }`, is a statement |
| any other declaration keyword | a declaration |

### Trailing function modifiers

The modifiers after a parameter list (`const`, `volatile`, `unsafe`, `eval`, `async`, `final`, `panic`, `inline`) are read only up to the end of the line. A keyword that starts the next line starts the next item, so a declaration without a body can be followed by `eval if`, `eval N: T`, `inline fn` or `const x`. A trailing `const` makes a free function a const function ([SemanticChecks.md](SemanticChecks.md#const-fn-and-pure)); on a method it is S047E, since a const method is written `fn name(const self)`.

### Allocation attributes in expressions

An allocation attribute ([NameResolution.md](NameResolution.md#allocation-attributes)) is parsed with its operand where it takes one.

- `@destroy(p)` and `@free(p)` are the parenthesized spelling of `@destroy p`: the one argument is the operand, and a keyword argument is never the operand.
- `@alloc(size: n, align: a)` and `@alloc_zeroed(...)` take no operand. What follows belongs to the enclosing expression, as in `@alloc(size: n, align: a) as unsafe *Header`.
- `in` is a keyword and also the name of an argument. `in :` starts no expression, so `@create(in: A) T()` reads `in:` as a named argument.
- After `@alloc`, the name of a primitive type is a type, as in `@alloc i32` and `@alloc(count: n) u8`, although it opens no expression elsewhere. In an attribute's argument list the name of a primitive type is likewise a type (`in: i32`).
- `@create<T>(args)` is SC364E.

### Other fixed rules

- In the head of `if`, `while`, `for`, `match` and similar constructs, braces after a name or a `::` path are its initializer only where the block cannot stand: braces holding `name: value` fields (a label stands only before a loop) followed by more of the head; or empty braces followed by an operator that cannot start a statement (`.a`, `== x`, `=>`), or by `{` when the name is a type. A name is a type when the local scope, the file's declarations or the imports say so, and a name none of them knows is one when it has generic arguments. Otherwise the `{` opens the body.
- `unsafe` in expression position takes `unsafe (e)`. `unsafe { e }` there is the set literal of one element and is S073E ("'unsafe { e }' in an expression is a set literal; the expression form is 'unsafe (e)'"), with two fix-its that replace the braces by parentheses. A set of two or more elements, or one with a trailing comma, stays a set, and the statement block `unsafe { ... }` is unaffected.
- `const &x` in expression position is a form of the address-of `&x` ([ExprTyping.md](ExprTyping.md)). `const` begins no other expression: `const` before anything but `&` or `unsafe &` is S052E "expected expression, found 'const'". A statement that starts with `const` is a declaration, so a bare `const &a` statement is S046E. `unsafe const &x` is the unsafe form. `const unsafe &x` is S096E, with the swap as its fix-it, and is read as `unsafe const &x`.
- `.Variant` and `.Variant { ... }` are an initializer without a head. Sema decides which enum is meant.
- `panic` directly followed by `(` on the same line, after the parameter list of a function, a closure or an `fn` type, is the declared panic set, and never a tuple or a `panic` statement. A newline ends the specifier. An empty set `panic()` is S055E, with a fix-it that removes the parentheses, and is read as a bare `panic`. What the set means is in [Panic.md](Panic.md#model).
- `fn op panic (const self)` is an operator declaration, as `op await` is.
- The name of a function is an identifier. A keyword (`fn class`, `fn while`, `fn self`) or the name of a primitive type is S047E. `self` after `fn` is accepted only as the head of a qualified name, `fn self::...`.
- `fn op []=`, the place form of the subscript, is three tokens, `[`, `]` and `=`, with the `=` touching the `]`. Written apart, as `op [] =`, it is S045E, with a fix-it that closes the gap, and it is still read as `op []=`. It is a different operator from `op []`.
- An operator declaration in a macro body may take its operator from a parameter: `fn op t (...)` with `t` bound to `<` declares `op <`. `op []`, `op []=` and `op ()` are recognized there as well.
- In a pattern, `(` at the start is always a tuple pattern. A literal or a path is classified by what follows it. The first segment of a path is looked up in the index: a type found there makes a constructor pattern, and a miss is left for Sema to resolve or to report. The dotted form `.Variant` is never looked up.
- A `[` or `{` in primary position whose matching closer is directly followed by `::` opens a container type that heads a path: `[T]::make()`, `{T}::make()`, `{K: V}::make()`. It names the vector, set or map type of the builtin library, whatever names are in scope. No list, set or map literal is followed by `::`, so the literals are unaffected. A fixed array or a slice in that position is S094E.
- The heads of classes, structs and unions share one grammar: generic parameters or a specialization intro, the name, specialization arguments, heritage, and an optional `requires` clause. A `where` there is S045E. A class reads its lead modifiers and its `derives` and `impl` lists in either order, and each may open a continuation line. A struct or a union reads `impl` lists only. A missing body is a forward declaration. A `requires` clause ends before the declaration's body `{`. The body of a struct or a union admits constructors and operators and no named method (S048E).
- `else eval if c { }` is a link of a conditional chain: it is the nested `else { eval if c { } }` written as one. The conditional after `else` is an `eval if`, and the rest of its chain is `eval` as well. After a run-time `if`, the `eval` part is decided inside that `else` branch.
- `t.0` and `.5` are told apart by the lexer ([Lexing.md](Lexing.md#operators-and-punctuation)).
- An inline foreign block as a statement accepts only `inline "asm"`. Any other language, `"c++"` and `"c"` included, is S095E at the block. Kairo does not embed C or C++ source; declarations come in through `ffi "c++" import` ([Interop.md](Interop.md)).
- An arm of an `if`, a `match` or a `try` has a value form, `=> e`, and a statement form, a block with no `=>`. An arm written `=> { ... }` is S073E, with a fix-it: braces around one expression are a value arm, which takes no braces, and braces around statements are a statement arm, which takes no `=>`. A set literal of one element as the value of an arm takes a trailing comma, `=> { e, }`.
- `test` is a keyword only where a test block can start. It is an identifier after `fn` in a type body, after `Class::` in an out-of-line definition, and after `.`, `->`, `?.`, `?->` and `::`, so a method may be named `test`, and a C++ member named `test` can be called. A top-level `fn test()` is S047E.
- A storage, modifier or declaration keyword (`thread`, `static`, `test`, `type`, `inline`, `virtual`, `override`, `final`, `mutable`, `async`, `volatile`, `interface`, `class`, `struct`, `enum`, `union`) is also a name when `::` starts where the keyword ends. This holds in code, in f-string holes and in a macro call's path (`thread::m!()`). In an import such a keyword may be a path segment, the bound name or the `as` name (`import self::thread`). With whitespace before the `::` it stays the keyword, so `thread ::m::f()` is a thread expression. Keywords that take an operand, `macro`, `self`, `module` and `ffi` are never read this way, and `#thread` is a separate name.

## Error recovery

A production that fails reports a diagnostic, leaves a recovery node in the tree, and resynchronizes. A recovery node records which kind of node was intended and keeps what was parsed of it.

Resynchronization skips tokens, balancing `()`, `[]` and `{}`, and stops at the boundary of the construct that failed.

A macro use the preprocessor rejected (an unknown macro, a wrong argument count, a cyclic expansion) leaves a recovery node with no further diagnostic, inside an f-string hole as well as anywhere else in an expression.

An exact repair is a syntax error whose fix-it spells exactly the tree the parser built: S106E, S107E, S108E, S082E, S087E, S076E, S081E, S096E, and the S045E, S047E and S058E forms that drop or move a token the tree already ignores. Only exact repairs let the checks run in the same run.

### What recovery never consumes

A failed operand, type or pattern does not consume a token that ends something around it:

- a closer (`}`, `)`, `]`) whose opener is still open. A `}` must in addition end its line or be followed by `else`, `catch`, `;`, `,` or a closer;
- a statement terminator: a `;` or a newline;
- the end of the file;
- in an expression, a `,` that separates the elements of a list, and a `case` or `default` that starts a line, which is the next arm of a `match`.

The failure is reported (S052E for an expression, S053E for a type, S061E for a pattern) and the token is left in place. Anything else in that position, a stray closer included, is skipped.

The construct that owns the token then continues. A block and the body of a `match` end on their `}`. A list (call arguments, a tuple, a list, a set, a map, initializers, the parameters of a function pointer) ends on its own closer, takes a `,` as a separator and goes on, and stops at a closer of something around it, so that construct reports what is missing. `foo(1,` followed by the `}` of the body is one S054E for the `)`, and the block still closes.

- A closer that a failed operand reported is reported once.
- A type body that is still open at the end of the file is S048E at the last token read, with a note at the `{` of the body.
- A list element that is absent, as in `[1, , 3]`, `f(1, , 2)` or `P { a: }`, is S052E.
- A `match` arm whose value failed counts as neither form of arm, so it does not make the `match` mixed (S075E). A `case` whose pattern failed on the `}` of the `match` stops there without S074E.

A pack is declared with `...` before its name and expanded with `...` after it. Written the other way round, or with `..` for `...` in a generic parameter list, a generic argument list or a parameter, it is S106E (where a pack is declared), S107E (where one is expanded) or S108E (`..`), with a fix-it that moves or respells the `...`. The parser builds the declaration or expansion the fix-it spells, so nothing after it is reported again. In an expression `..` is a range, so `f(xs..)` passes an open range. An unnamed `const ...T` parameter is a const pack.

### Depth limits

Scopes nested deeper than `--cmax-scope-depth` (default 256) and an expression nested deeper than `--cmax-expr-depth` (default 512) are S063E, with an S063N note. The parse then ends.

## Tree dump

`--print-ast` prints the tree as it is at the end of parsing, before Sema runs, in one of three formats: `tree` (the default), `flat` and `canonical`. A `try` with a `finally` shows as a block that holds the `finally` first, then the `try`.

## Grammar

[Grammar.ebnf](Grammar.ebnf) is the grammar of the language in W3C-style EBNF, generated from the tree-sitter grammar. It leaves out what EBNF cannot say: operator precedence and associativity, and the conflicts that the tree-sitter grammar declares. Where the two disagree the parser is the authority, and the language reference defines what each construct means.
