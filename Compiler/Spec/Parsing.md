# Parsing

The parser turns the preprocessed tokens of one file ([Lexing.md](Lexing.md#preprocessor)) into a syntax tree, a table of the declarations of each scope, and the syntax diagnostics of the file. It is recursive descent, with a Pratt loop for expressions. It runs twice per file: an index pass records which names are types, generics and macros, and the full parse then uses those records to settle the ambiguities of the grammar. Where parsing sits in a compilation is in [Pipeline.md](Pipeline.md#compilation-phases).

## Parser structure

### Statement ends

A newline or a `;` ends a statement. Inside a bracketed construct, newlines are skipped up to the matching closer.

Two continuations cross a newline outside brackets. An infix operator at the end of a line takes its right operand from the next line; a line that ends in `..` or `..=` is an open range instead. An infix operator at the start of the next line continues the expression, and so does a `.`, `->`, `?.` or `?->` that continues a member chain. The tokens that can also begin an expression end it instead: `+ - * & ~ ! ? @ = ++ -- .. ...` and `as`. `impl` and `derives` are infix operators in an expression (a conformance constraint), so `a`, a newline, `impl`, a newline and `T` are the one constraint `a impl T`.

A comment that reaches the parser ([Lexing.md](Lexing.md#comments)) becomes an annotation on the next declaration, or a trailing annotation on the previous one.

### The two passes

The index pass uses the declaration grammar of the full parse, but it stops after the head of each declaration (the name, the generic parameters, the specialization pattern) and skips signatures, function bodies and statements. It reports no diagnostics. For each name it records what the name declares (a class, a struct, an enum, a union, an interface, a type alias, a function, a variable) and whether it is generic. Every branch of an `eval if` is indexed, since Sema decides which branch is taken. A declaration is generic when it has type parameters or is a primary template; an explicit or partial specialization does not make its name generic.

The index pass runs for every file of the program before any full parse starts, so a full parse can consult the index of any imported file. Diagnostics are reported in file order, so the output of a parallel run is that of a serial one. `--syntax-only` indexes every file and fully parses only the input file.

### Top level

For each top-level item the parser reads the leading annotations, takes `@set_global_allocator(...)` as a property of the program, takes a bare `module a::b` as the module pin of the file ([Imports.md](Imports.md#module-pinning)), and reads anything else as a declaration or as a statement ([Disambiguation](#disambiguation)). A file may hold top-level statements; what they mean is in [ScriptMode.md](ScriptMode.md#script-files).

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
2. Otherwise the index of the file decides. Any generic entry for the name makes it generic, whichever overload is first. If every entry is a variable, `<` is a comparison. A known function or type that is not generic gives no verdict, so `foo<a>(10)` can still report that `foo` takes no generic arguments while `foo < limit` is a comparison.
3. When the index of the file does not have the name, the indexes of the files it imports are asked: a wildcard import with the name as written, and a selective import through the visible name of the item (its alias, if it has one). A plain import of a module contributes nothing to an unqualified name. A hit makes the name generic.
4. Without a verdict, generic arguments are parsed tentatively and kept only if the list parsed, is not empty (an empty list is kept where the name is known generic, by rules 1 to 3), and the next token can follow a generic name: `(`, `.`, `->`, `::`, `?.`, `?->`, `[`, `{`, `,`, `;`, `)`, `]`, `}`, a newline or the end of the file. Otherwise `<` is a comparison.

`Self` never takes generic arguments, and `<` after it is always a comparison.

A generic list that is closed by `>>` or `>>>` splits the token between the lists it closes. The lexer already splits `>=>` and `>>=>` ([Lexing.md](Lexing.md#operators-and-punctuation)).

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

## Grammar

[Grammar.ebnf](Grammar.ebnf) is the grammar of the language in W3C-style EBNF, generated from the tree-sitter grammar. It leaves out what EBNF cannot say: operator precedence and associativity, and the conflicts that the tree-sitter grammar declares. Where the two disagree the parser is the authority, and the language reference defines what each construct means.
