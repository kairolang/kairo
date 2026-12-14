# Lexing and preprocessing

The front end turns each source file into the token stream that the parser reads. The lexer produces tokens. The preprocessor takes them one at a time, records imports and macro definitions, expands macro invocations, and hands the result to the parser. Where these steps sit in a compilation is in [Pipeline.md](Pipeline.md#compilation-phases), and what the parser does with the tokens is in [Parsing.md](Parsing.md).

What identifiers, literals and macros mean is defined by the language reference (variables, primitives, macros, builtin macros). This document specifies how the compiler recognizes them.

## Source files

A source file is UTF-8. A file is read once, when it is loaded, so a file that is rewritten on disk during a compile does not change what is compiled.

Each maximal run of invalid bytes is reported once, as S072E. Lexing continues past it: an invalid byte reads as U+FFFD and counts as a name character, so a bad byte inside a name does not split the name and cause a second error. Each run of NUL bytes is reported once, as S011E; NUL is otherwise whitespace between tokens and content inside a string or a comment.

A file larger than `--cmax-file-size-mb` (default 256) is S066E.

Malformed input never stops lexing. A lexical error produces an error token, or a diagnostic on an otherwise normal token, and scanning resumes after it.

### Character classes

Every code point falls in one class, and the class of the first character of a token selects how the token is read.

| Class | ASCII members | Other members |
|---|---|---|
| identifier | `A-Z a-z _ #` | `XID_Start` |
| number | `0-9` | none |
| operator | `{ } ( ) [ ] + - * / % ^ \| & ~ < > ! = ? @ : ; , .` | none |
| string | `" '` | none |
| whitespace | 0x00 to 0x20, except newline characters | `White_Space` |
| newline | line feed, carriage return | none |
| illegal | `$`, `` ` ``, DEL, and `\` outside a literal | anything else |

The Unicode properties are those of Unicode 17.0.0. Inside a name, a character outside ASCII continues the name when it is `XID_Continue`.

A run of characters outside ASCII that are neither `XID_Continue` nor `White_Space` is reported once as S011E and stays in the name. An `XID_Continue` character that is not `XID_Start` at the start of a name is S011E "cannot start an identifier". A run of illegal ASCII characters is one token, reported once as S011E.

## Tokens

### Identifiers

A name is a run of name characters. It is a candidate for a keyword only while every character is ASCII `[A-Za-z0-9_]` and it is at most 32 bytes long; the first `#` or character outside ASCII makes it an identifier. A candidate that spells a keyword is that keyword ([Keywords](#keywords)), and anything else is an identifier. Identifiers have no length limit.

An identifier that spells a string prefix and is directly followed by a quote is read as that prefix ([Strings and characters](#strings-and-characters)).

### Operators and punctuation

An operator is the longest run of up to four operator characters that spells one of:

```text
{ } ( ) [ ] ; : , . :: ... ..  ..=
+ - * / % ^ ^^ & | ~ ! ? ?? @ = ++ --
+= -= *= /= %= &= |= ^= <<= >>= @=
== != === < > <= >= <=> << >> && ||
-> ->* => . .* ?. ?.* ?-> ?->*
```

Three rules override the longest match:

- `//` and `/*` start comments, and a stray `*/` is an error token.
- `.` followed by a digit starts a float with a leading dot, as in `.5`, unless the previous token can end a postfix chain: an identifier or a keyword, a literal, `)` or `]`. After those, `.` is member access, so `t.0`, `(a, b).1` and `arr[i].0` are a `.` and an integer.
- `>=` directly followed by `>`, and `>>=` directly followed by `>`, give up their `=` so that it can form `=>`: `case Box<i32>=> 1` is read as `>` and `=>`. The parser splits a remaining `>>` when it closes generic lists.

### Comments

A line comment runs from `//` to the end of the line, without the newline. A block comment runs from `/*` to the matching `*/`, and block comments nest. An unterminated block comment is an error token, which the parser reports as an unexpected token (S063E). Comments are dropped unless `--preserve-comments` is given. A comment that reaches the parser becomes an annotation on the next declaration ([Parsing.md](Parsing.md)).

### Whitespace and newlines

A maximal run of whitespace and newlines is one unit. A run with no newline is discarded. A run that contains a newline reaches the parser as a newline token, because newlines end statements.

### Conflict markers

A run of seven or more of one of `<`, `=` and `>` at the start of a line is a git conflict marker. The rest of the line is consumed and the whole is one error token, which the parser reports as an unexpected token (S063E). A run in the middle of a line is ordinary operators, so seven nested generic closers are read as such.

## Keywords

A keyword is a name that passes the candidate test of [Identifiers](#identifiers) and spells one of the words below. Since `#` is a name character that occurs in no keyword, `#op` or `#type` is an identifier that is spelled like a keyword. A spelling outside the table is an identifier, type names that the library declares, such as `string`, included.

| Group | Keywords |
|---|---|
| Control flow | `return` `break` `continue` `panic` `match` `case` `default` `catch` `try` `finally` `if` `else` `while` `for` `assert` `loop` |
| Declarations | `var` `const` `fn` `op` `class` `union` `enum` `type` `struct` `interface` `extend` `module` `test` `macro` `import` `override` `final` `ffi` `impl` `derives` `where` `requires` |
| Access control | `pub` `priv` `prot` |
| Specifiers and qualifiers | `eval` `unsafe` `static` `async` `inline` `atomic` `volatile` `virtual` `mutable` |
| Special identifiers | `self` |
| Literals | `true` `false` `null` |
| Binary operators | `in` `as` |
| Word operators | `and` `and_eq` `bitand` `bitor` `compl` `not` `not_eq` `or` `or_eq` `xor` `xor_eq` |
| Primitive types | `void` `bool` `byte` `char` `usize` `isize` `f8` `f8e4m3` `f8e5m2` `bf16` `f16` `f32` `f64` `f80` `f128` `f256` `f512` `u8` `u16` `u32` `u64` `u128` `u256` `u512` `i8` `i16` `i32` `i64` `i128` `i256` `i512` |
| Unary keywords | `await` `thread` `spawn` `yield` `sizeof` `alignof` `typeof` |
| Reserved | `delete` |
| Builtins | `__file__` `__line__` `__column__` `__function__` `__module__` `Self` |

- `test` is contextual: it is a member name after `fn` in a type body and after an access operator ([Parsing.md](Parsing.md)). A storage, modifier or declaration keyword directly followed by `::` is a name too ([Parsing.md](Parsing.md)).
- Each word operator is an alternative spelling of an operator: `and` is `&&`, `bitand` is `&`, `xor_eq` is `^=`, and so on. The lexer replaces the word, and nothing later sees it.
- The names of primitive types are keywords and never identifiers, so `i32` needs no lookup.
- `Self` is a keyword, so no declaration, an enum variant included, can be named `Self`. In expression and pattern position it is an ordinary name and never takes generic arguments.
- `delete` is reserved although Kairo has no `delete` expression: `delete p` is S091E, with a fix-it to `@destroy`, and `fn op delete(self)` and `x.op delete()` are S090E, with a fix-it to `finally`. It is also the body `= delete` and the second word of `@cxx::delete`.

## Literals

### Numbers

| Part | Rule |
|---|---|
| Prefix | `0b` or `0B` (base 2), `0o` or `0O` (base 8), `0x` or `0X` (base 16); otherwise base 10 |
| Digits | the digits of the base; `_` is accepted only directly after a digit |
| Fraction | `.` in base 10 or 16, only when a digit of the base follows, only once, and not after `_`. `1.` is the integer `1` and a `.`, so `1.foo()` is a call. `..` ends the number, so `1..5` is a range. |
| Tuple index | a number that directly follows `.`, `->`, `?.` or `?->` never takes a fraction: `t.0.1` is two member accesses |
| Exponent | `e` or `E` in base 10, `p` or `P` in base 16, then an optional sign and decimal digits; once per literal. Bases 2 and 8 have no fraction and no exponent. |
| Suffix | name characters directly after the digits |

A literal with a fraction or an exponent is a float literal, and any other is an integer literal. Range checks against a target type belong to Sema ([ExprTyping.md](ExprTyping.md#literals)).

Any name after the digits is a suffix, and the placement of an underscore is checked only against the character before it.

### Strings and characters

`"` starts a string literal and `'` a character literal. A string opened with `"""` is triple-quoted: it ends at the next `"""`, and a lone `"` inside it is content. Character literals are never triple-quoted.

A prefix is an identifier of one or two letters written directly before the quote:

| Prefix | Meaning |
|---|---|
| `f`, `F` | format string, with `{...}` holes |
| `r`, `R` | raw string: a backslash is literal |
| `fr`, `rf`, in any case | raw format string |
| `b`, `B` | byte string ([Byte strings](#byte-strings)) |

No other prefix exists. `b` is a prefix only before `"`. `br`, `rb`, `bf` and `fb` are S097E, and the literal is still one token.

| Escape | Rule |
|---|---|
| `\n \r \t \v \f \a \b \' \" \\` | accepted |
| `\{ \}` | accepted in format strings; elsewhere S022W, and the literal stands |
| `\xHH` | exactly two hex digits (S023E) |
| `\o`, `\oo`, `\ooo` | one to three octal digits, with a value of at most 0xFF (S027E); accepted with S025W outside a byte string, and silently inside one |
| `\uHHHH` | exactly four hex digits (S028E); a surrogate is S031E |
| `\UHHHHHHHH` | exactly eight hex digits (S028E); above U+10FFFF is S030E; a surrogate is S031E |
| anything else | S033E |

In a raw string a backslash is content. In a raw string that is not triple-quoted, `\` followed by the closing quote warns S017W: the quote ends the string. A missing closing quote is S012E.

#### Byte strings

In a byte string, `\u` and `\U` are S029E, and `\b` is S032E. Each run of bytes outside ASCII is S097E. A suffix is S097E. A chain whose segments differ in being byte strings is S097E. Each escape stands for one byte.

#### Holes

In a format string, `{` opens a hole. Nested braces, brackets and parentheses are tracked, and string literals inside the hole are skipped. At the top level of the hole, outside brackets, a `:` that is not half of `::` starts the format spec. An `=` directly before `}` or `:`, and not the second character of `==`, `!=`, `<=` or `>=`, marks a self-documenting hole, `{x=}`. A newline inside a hole is S018E, and an unmatched `}` is S016E. The expression of each hole is lexed as code; the spec is not. How holes are formatted is specified in [FormatStrings.md](FormatStrings.md#holes).

Name characters directly after the closing quote are the suffix of the literal, except a string prefix that is glued to a following `"`, as in `"a"f"b"`: that starts the next segment of a chain.

#### Adjacent string literals

Adjacent string literals that are separated only by spaces, tabs and newlines form one logical string, whatever their prefixes. The next literal is one that starts with `"`, or with a string prefix glued to its quote. A prefix with a space before its quote (`"a" f "b"`), a word that is not a prefix (`ff"b"`) and a character literal do not continue a chain. Triple-quoted literals chain as any other. Each segment is read under its own prefix, so its escapes and its holes are its own, and a diagnostic names the segment that a byte came from. When no literal follows, the newline after a lone string still ends its statement.

A chain is one string literal. If any segment is a format string, the chain is one format string: its value is that of the segments joined, and its holes are evaluated in source order. A chain with no format segment is one compile-time literal.

A literal suffix on any segment is the suffix of the whole chain: `"12" "3"_km` is `"123"_km`. A chain with a suffix and no format segment warns SC276W, with a fix-it that joins the segments into one literal when their text can be joined (every segment has the prefix of the first, and none is a format string, triple-quoted or made by a macro). Segments that spell different suffixes are SC277E. A suffix on any segment of a chain with a format segment is SC074E.

## Preprocessor

The preprocessor runs once per compilation, over the entry file and every file that it imports, directly or not.

### Import graph

The import statements of each file are read first, and each path is resolved ([Imports.md](Imports.md#path-resolution)). An import that closes a cycle is reported at that import, with a note at each import of the cycle. Every import that lies on a cycle is on at least one reported cycle: an import that no earlier report passes through gets a report of its own, at that import, along the shortest cycle through it. The report is R058W by default, and R058E under `-fno-import-cycles`, which stops the build after parsing. A cycle inside the builtin library is not reported. Sema compiles a cycle as one group ([Pipeline.md](Pipeline.md#compilation-phases)). An import chain deeper than `--cmax-import-depth` (default 512) is R019E.

Some imports are added that no file wrote:

| Import | Condition |
|---|---|
| from the entry file to the builtin library | unless `--no-builtins`; `--prelude <file>` puts that file in its place |
| from the entry file to each `--force-include` file | always |
| from each file that uses an allocation attribute to the library's allocation module | with the default prelude only |
| from every file outside the builtin library to the builtin library | so that builtin macros are defined before any file expands one |

### Walk

A file is preprocessed after every file it imports. Import cycles form strongly connected groups of files. Each group is lexed in full before any file of it is walked, and the module-level macro definitions of the group are registered then, so every file of the group sees every module-level macro that the group defines. A macro that a file re-exports with `pub import` around a cycle resolves the same at any thread count and in any scan order.

Each token of a file is handled by its kind:

| Token | Action |
|---|---|
| `ffi` | records header imports, in source order, and passes `ffi` blocks on to the parser ([Interop.md](Interop.md)). The language string and what it applies to share a line: a line break after `ffi "lang"` is S064E, with a fix-it that joins the lines. |
| `import` | records the import; its default visibility is `priv`. Imports do not reach the parser. |
| `macro` | registers a token macro; its default visibility is `pub`. The definition does not reach the parser. |
| `pub`, `priv`, `prot` | before `import` or `macro`, sets the visibility of that declaration and is consumed; otherwise it is passed on |
| `name!` | a macro invocation, which is expanded ([Macros](#macros)) |
| anything else | passed on |

A file with more tokens than `--cmax-token-count` is S065E; the default is no limit.

`-D NAME[=VALUE]` defines a token macro whose body is `VALUE`, or `1` when none is given. An empty name is U006E.

## Macros

The language rules for token macros (parameters, defaults, variadics, pattern expansion, scoping) are in the language reference (macros, builtin macros).

### Definitions

The header of a macro is `name ! ( params )?`, where a parameter is `IDENT`, `IDENT = default`, `...IDENT` or `...`. The `!` is required (S037E), a variadic parameter is last and cannot follow a defaulted one (S042E), and a required parameter cannot follow a defaulted one. The body is a run of tokens with balanced braces. A definition whose body contains `import` or `macro` is R012E. The name of a builtin macro cannot be redefined.

Visibility depends on order and on scope: a macro is visible after its definition, inside its scope, subject to `pub`, `priv` and `prot`. A macro defined in a branch of an `eval if` belongs to the enclosing scope. A macro defined in a block (a function body, a type body, a nested block) is dropped at the `}` of the block. A macro of a block may not reuse the name of a macro that an enclosing block, or the enclosing module scope of the file, defines, and a module scope may not define one name twice (S040E).

Unqualified lookup of a macro searches the open blocks, innermost first, then the current module scope, named imports, wildcard imports, the prelude, and the global scope. An imported macro is visible once its file has been preprocessed. Within the wildcard tier, two distinct macros of one name make an unqualified use R016E at the use, with one note R016N per macro; the imports themselves are well-formed, and one macro reached along two re-export paths counts once. A named import is an earlier tier, so `import Foo::mac!` settles the choice. In a branch of an `eval if` that is not yet decided, the error is reported only if the branch is kept.

A `pub import` re-exports the macros it brings in, as it re-exports declarations ([Re-exports](Imports.md#re-exports)): a wildcard import re-exports every `pub` macro of its target, a named or braced macro item re-exports that one macro, and a re-export of a re-export carries them on, an import cycle included.

`import Foo::mac!`, `import Foo::{mac!}` and `import Foo::*` make a macro that `Foo` defines visible by its bare name, and a plain or aliased import of a module makes it visible as `Foo::mac!`. An `as` on a macro import is an error. The bare `import Foo::mac` names a declaration: when `Foo` defines only the macro, the import is R015E and a use `mac!` is R013E, each with a note and a fix-it that inserts the `!`.

### Expansion

1. An unqualified name is tried as a builtin before anything else: `file`, `line`, `column`, `module_path`, `count`, `first`, `last`, `rest`, `butlast`, `paste`, `stringify`, `unstringify`, `defined`, `todo`, `unreachable`, `unreachable_unchecked`, `unique_id`, `include`, `embed_str`, `embed`, `compile_error`, `compile_warn` and `compile_note`. The names `label`, `jump` and `unwrap` are reserved as well and are passed to the parser.
2. Otherwise the name is looked up. An unknown macro is R013E, except a bare `NAME!` in a file with an `ffi` import, which is a C macro use that Sema decides ([Interop.md](Interop.md#macro-constants)). The preprocessor decides this at the end of the file, since an `ffi` import may follow the use. A macro with parameters that is written without arguments, or with fewer than its required parameters, is R006E, and the reverse is R007E.
3. An expansion deeper than `--cmax-macro-depth` (default 128), more than `--cmax-macro-expansions` expansions in a file (default 65536), a macro that reaches itself, and a call with more arguments than the macro has parameters are each R008E. The depth error is reported once per outermost invocation.
4. Arguments are expanded first, in the context of the caller, so `square!(square!(x))` is not a cycle. A user macro splits its arguments before any of them is expanded, so expansion never changes how many arguments it has. A value-position builtin (`count!`, `first!`, `last!`, `rest!`, `butlast!`, `paste!`, `unstringify!`) expands its arguments and then splits them at top-level commas, so `count!(rest!(a, b, c))` is 2.
5. The expanded body is scanned again, so invocations inside it are expanded in turn.

`defined!(NAME)` is `true` in the preprocessor for a Kairo macro or a `-D` name. For any other name it is undecided there, and is decided once the C headers are read ([Eval.md](Eval.md#defined)). A branch of an `eval if` whose condition is decided false, as `!defined!(M)` is for a Kairo macro `M`, is skipped without expansion, so macros used in it need not exist. After a condition that is decided true, the rest of the chain is dropped. The preprocessor decides a condition made of `true`, `false`, `!`, `&&`, `||`, parentheses and `defined!`; in a file with no `ffi` import, `defined!` of a name that is no Kairo macro and no `-D` name is answered from the target's predefined macros. A branch so decided false defines no macro, and a collecting read of an import cycle drops it as well; its other text still reaches the parser and is dropped at type check. A macro defined in a branch still undecided after that is S109E, with a note at the condition left open; a macro of a block inside the branch goes with the branch. An unknown macro inside an undecided branch is reported only if the branch is kept ([Eval.md](Eval.md#folding)).

A macro parameter that is written in a hole of a format string, as in `macro g!(x) { f"v={x}" }`, is substituted with the body, and an invocation inside a hole, `f"v={m!}"`, is expanded with the string, so holes see the same expansion as the code around them.

A failed expansion is reported once: the parser reports no second error at the invocation. `--macro-debug`, with `--macro-debug-filter` and `--cmacro-trace-depth`, prints each expansion to standard error.

### Origin tracking

A token that an expansion produced is located at the outermost invocation, and it keeps the chain of expansions it came through: for each, the invocation, the definition and the name of the macro. Syntax diagnostics attach the expansion backtrace from that chain, limited by `--cmax-macro-backtrace` (default 8).
