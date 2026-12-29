# Lexing and preprocessing

Document identifier: KS-LEX-0001  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: LEXER  
Status: partly implemented (kairo 0.3.5).

## 2 Scope

### 2.1 From a source file to the token stream

This page specifies how the front end turns each source file into the token stream that the parser reads.

The lexer produces tokens. The preprocessor takes them one at a time, records imports and macro definitions, expands macro invocations, and hands the result to the parser.

KS-TLC-0009 1.0-w01 3.2 specifies where these steps are in a compilation. KS-SYN-0001 specifies what the parser does with the tokens.

The language reference defines what identifiers, literals and macros mean. This page specifies how the compiler recognizes them.

## 3 Requirements

### 3.1 Source files

#### 3.1.1 UTF-8 input, file size and lexical errors

LEXER-1 A source file is UTF-8.

LEXER-2 The compiler reads a file once, when it loads the file. A file that is rewritten on disk during a compile therefore does not change what is compiled.

LEXER-3 Each maximal run of invalid bytes is reported once, as `S072E`, and lexing continues past it.

LEXER-4 An invalid byte reads as U+FFFD and counts as a name character. A bad byte inside a name therefore does not split the name and cause a second error.

LEXER-5 Each run of NUL bytes is reported once, as `S011E`.

LEXER-6 A NUL byte is otherwise whitespace between tokens, and content inside a string or a comment.

LEXER-7 A file larger than `--cmax-file-size-mb` (default 256) is `S066E`.

LEXER-8 Malformed input never stops lexing. A lexical error produces an error token, or a diagnostic on an otherwise normal token, and the scan resumes after it.

#### 3.1.2 Character classes

LEXER-9 Every code point belongs to one of the classes that table 1 lists in 3.1.2. The class of the first character of a token selects how the token is read.

TABLE 1. Character classes

| Class | ASCII members | Other members |
|---|---|---|
| identifier | `A-Z a-z _ #` | `XID_Start` |
| number | `0-9` | none |
| operator | `{ } ( ) [ ] + - * / % ^ \| & ~ < > ! = ? @ : ; , .` | none |
| string | `" '` | none |
| whitespace | 0x00 to 0x20, except newline characters | `White_Space` |
| newline | line feed, carriage return | none |
| illegal | `$`, `` ` ``, DEL, and `\` outside a literal | anything else |


LEXER-10 The Unicode properties are those of Unicode 17.0.0.

LEXER-11 Inside a name, a character outside ASCII continues the name when it is `XID_Continue`.

LEXER-12 A run of characters outside ASCII that are neither `XID_Continue` nor `White_Space` is reported once as `S011E`, and it stays in the name.

LEXER-13 An `XID_Continue` character that is not `XID_Start`, at the start of a name, is `S011E`, "cannot start an identifier".

LEXER-14 A run of illegal ASCII characters is one token, reported once as `S011E`.

### 3.2 Tokens

#### 3.2.1 Identifiers

LEXER-15 A name is a run of name characters.

LEXER-16 A name is a candidate for a keyword only while these hold:

a. Every character is ASCII `[A-Za-z0-9_]`.

b. The name is at most 32 bytes long.


LEXER-17 The first `#` or character outside ASCII makes the name an identifier.

LEXER-18 A candidate that spells a keyword is that keyword (see 3.3), and any other candidate is an identifier.

LEXER-19 An identifier has no length limit.

LEXER-20 An identifier that spells a string prefix, directly followed by a quote, is read as that prefix (see 3.4.2).

#### 3.2.2 Operators and punctuation

LEXER-21 An operator is the longest run of up to four operator characters that spells one of these:

```text
{ } ( ) [ ] ; : , . :: ... ..  ..=
+ - * / % ^ ^^ & | ~ ! ? ?? @ = ++ --
+= -= *= /= %= &= |= ^= <<= >>= @=
== != === < > <= >= <=> << >> && ||
-> ->* => . .* ?. ?.* ?-> ?->*
```


The rules in the rest of this clause override the longest match.

LEXER-22 The pairs `//` and `/*` start comments, and a stray `*/` is an error token.

LEXER-23 A `.` followed by a digit starts a float, as in `.5`, unless the previous token can end a postfix chain.

Such a token is an identifier, a keyword, a literal, `)` or `]`.

LEXER-24 After such a token the `.` is member access.

EXAMPLE: Each of `t.0`, `(a, b).1` and `arr[i].0` has a `.` and an integer.

LEXER-25 A `>=` or a `>>=` that is directly followed by `>` gives up its `=`, so that the `=` can form `=>`.

EXAMPLE: The text `case Box<i32>=> 1` is read with `>` and `=>`.

LEXER-26 The parser splits a remaining `>>` when it closes generic lists.

#### 3.2.3 Comments

LEXER-27 A line comment runs from `//` to the end of the line, without the newline.

LEXER-28 A block comment runs from `/*` to the matching `*/`, and block comments nest.

LEXER-29 An unterminated block comment is an error token, which the parser reports as an unexpected token (`S063E`).

LEXER-30 Comments are dropped unless `--preserve-comments` is given.

LEXER-31 A comment that reaches the parser becomes an annotation on the next declaration (see KS-SYN-0001).

#### 3.2.4 Whitespace and newlines

LEXER-32 A maximal run of whitespace and newlines is one unit.

LEXER-33 A run with no newline is discarded.

LEXER-34 A run that contains a newline reaches the parser as a newline token, because a newline ends a statement.

#### 3.2.5 Conflict markers

LEXER-35 A run of seven or more of one of `<`, `=` and `>` at the start of a line is a git conflict marker.

LEXER-36 The compiler consumes the rest of the line, and the whole is one error token. The parser reports it as an unexpected token (`S063E`).

LEXER-37 A run in the middle of a line is ordinary operators, so seven nested generic closers are read as such.

### 3.3 Keywords

LEXER-38 A *keyword* is a name that passes the candidate test of 3.2.1 and spells one of the words that table 2 lists in 3.3.

TABLE 2. Keywords

| Group | Keywords |
|---|---|
| Control flow | `return` `break` `continue` `panic` `match` `case` `default` `catch` `try` |
| Control flow | `finally` `if` `else` `while` `for` `assert` `loop` |
| Declarations | `var` `const` `fn` `op` `class` `union` `enum` `type` `struct` `interface` `extend` |
| Declarations | `module` `test` `macro` `import` `override` `final` `ffi` `impl` `derives` `where` `requires` |
| Access control | `pub` `priv` `prot` |
| Specifiers and qualifiers | `eval` `unsafe` `static` `async` `inline` `atomic` `volatile` `virtual` `mutable` |
| Special identifiers | `self` |
| Literals | `true` `false` `null` |
| Binary operators | `in` `as` |
| Word operators | `and` `and_eq` `bitand` `bitor` `compl` `not` `not_eq` `or` `or_eq` `xor` `xor_eq` |
| Primitive types | `void` `bool` `byte` `char` `usize` `isize` |
| Primitive types | `f8` `f8e4m3` `f8e5m2` `bf16` `f16` `f32` `f64` `f80` `f128` `f256` `f512` |
| Primitive types | `u8` `u16` `u32` `u64` `u128` `u256` `u512` |
| Primitive types | `i8` `i16` `i32` `i64` `i128` `i256` `i512` |
| Unary keywords | `await` `thread` `spawn` `yield` `sizeof` `alignof` `typeof` |
| Reserved | `delete` |
| Builtins | `__file__` `__line__` `__column__` `__function__` `__module__` `Self` |


LEXER-39 A spelling outside the table is an identifier, including the name of a type that the library declares, such as `string`.

Because `#` is a name character that occurs in no keyword, `#op` or `#type` is an identifier that is spelled like a keyword.

LEXER-40 The word `test` is contextual: it is a member name after `fn` in a type body and after an access operator (see KS-SYN-0001).

LEXER-41 A storage, modifier or declaration keyword that is directly followed by `::` is a name (see KS-SYN-0001).

LEXER-42 Each word operator is an alternative spelling of an operator. The lexer replaces the word, and nothing later reads it.

EXAMPLE: The word `and` is `&&`, `bitand` is `&`, and `xor_eq` is `^=`.

LEXER-43 The names of primitive types are keywords and never identifiers, so `i32` needs no lookup.

LEXER-44 The word `Self` is a keyword, so no declaration, including an enum variant, can have the name `Self`.

LEXER-45 In an expression and in a pattern, `Self` is an ordinary name and never takes generic arguments.

LEXER-46 The word `delete` is reserved, although Kairo has no `delete` expression. The text `delete p` is `S091E`, with a fix-it to `@destroy`.

LEXER-47 The texts `fn op delete(self)` and `x.op delete()` are `S090E`, with a fix-it to `finally`.

The word `delete` is also the body `= delete` and the second word of `@cxx::delete`.

### 3.4 Literals

#### 3.4.1 Numbers

LEXER-48 A number literal has the parts that table 3 lists in 3.4.1.

TABLE 3. Numbers

| Part | Rule |
|---|---|
| Prefix | `0b` or `0B`, `0o` or `0O`, `0x` or `0X` |
| Digits | the digits of the base, and `_` |
| Fraction | `.` in base 10 or 16, once |
| Exponent | `e` or `E` in base 10, `p` or `P` in base 16 |
| Suffix | name characters directly after the digits |


LEXER-49 The prefix gives base 2 for `0b` or `0B`, base 8 for `0o` or `0O`, and base 16 for `0x` or `0X`. A number with no prefix is in base 10.

LEXER-50 An `_` is accepted only directly after a digit.

LEXER-51 The `.` of a fraction is accepted only when a digit of the base follows, and not after `_`.

EXAMPLE: The text `1.` is the integer `1` and a `.`, so `1.foo()` is a call.

LEXER-52 A `..` ends the number, so `1..5` is a range.

LEXER-53 A number that directly follows `.`, `->`, `?.` or `?->` is a tuple index and never takes a fraction.

EXAMPLE: The text `t.0.1` is two member accesses.

LEXER-54 After the letter of an exponent come an optional sign and decimal digits.

LEXER-55 A literal has at most one exponent. Bases 2 and 8 have no fraction and no exponent.

LEXER-56 A literal with a fraction or an exponent is a float literal, and any other is an integer literal.

KS-TYP-0001 1.0-w01 3.1.3 specifies the range checks against a target type.

LEXER-57 Any name after the digits is a suffix. The compiler checks the place of an underscore only against the character before it.

#### 3.4.2 Strings and characters

##### 3.4.2.1 Opening quote, prefixes and escapes

LEXER-58 A `"` starts a string literal, and a `'` starts a character literal.

LEXER-59 A string opened with `"""` is triple-quoted. It ends at the next `"""`, and a lone `"` inside it is content.

LEXER-60 A character literal is never triple-quoted.

LEXER-61 A *string prefix* is an identifier of one or two letters written directly before the quote. Table 4 lists the prefixes in 3.4.2.1.

TABLE 4. String prefixes

| Prefix | Meaning |
|---|---|
| `f`, `F` | format string, with `{...}` holes |
| `r`, `R` | raw string: a backslash is literal |
| `fr`, `rf`, in any case | raw format string |
| `b`, `B` | byte string (see 3.4.2.2) |


LEXER-62 No other prefix exists, and `b` is a prefix only before `"`.

LEXER-63 The words `br`, `rb`, `bf` and `fb` before a quote are `S097E`, and the literal is still one token.

LEXER-64 An escape follows the rules that table 5 lists in 3.4.2.1.

TABLE 5. Escapes

| Escape | Rule |
|---|---|
| `\n \r \t \v \f \a \b \' \" \\` | accepted |
| `\{ \}` | accepted in format strings; elsewhere `S022W` |
| `\xHH` | exactly two hex digits (`S023E`) |
| `\o`, `\oo`, `\ooo` | one to three octal digits, at most 0xFF (`S027E`) |
| `\uHHHH` | exactly four hex digits (`S028E`) |
| `\UHHHHHHHH` | exactly eight hex digits (`S028E`) |
| anything else | `S033E` |


LEXER-65 After `S022W` the literal stands.

LEXER-66 An octal escape is accepted with `S025W` outside a byte string, and without a diagnostic inside one.

LEXER-67 A `\U` escape for a value greater than U+10FFFF is `S030E`. A `\u` or `\U` escape for a surrogate is `S031E`.

LEXER-68 In a raw string a backslash is content.

LEXER-69 In a raw string that is not triple-quoted, a `\` before the closing quote is `S017W`, because the quote ends the string.

LEXER-70 A missing closing quote is `S012E`.

##### 3.4.2.2 Byte strings

LEXER-71 Each of these in a byte string is an error, with the code that follows it:

a. The escapes `\u` and `\U` (`S029E`).

b. The escape `\b` (`S032E`).

c. A run of bytes outside ASCII, reported once for each run (`S097E`).

d. A suffix (`S097E`).


LEXER-72 A chain (see 3.4.2.5) that joins a byte string and a string that is not one is `S097E`.

LEXER-73 Each escape in a byte string stands for one byte.

##### 3.4.2.3 Holes

LEXER-74 In a format string, `{` opens a hole.

LEXER-75 The lexer tracks nested braces, brackets and parentheses in the hole, and skips string literals inside it.

LEXER-76 At the top level of the hole, outside brackets, a `:` that is not half of `::` starts the format spec.

LEXER-77 An `=` directly before `}` or `:` marks a self-documenting hole, `{x=}`. An `=` that is the second character of `==`, `!=`, `<=` or `>=` does not.

LEXER-78 A newline inside a hole is `S018E`.

LEXER-79 An unmatched `}` is `S016E`.

LEXER-80 The expression of each hole is lexed as code, and the format spec is not.

KS-TLC-0017 1.0-w01 3.1 specifies how holes are formatted.

##### 3.4.2.4 Suffix after the closing quote

LEXER-81 Name characters directly after the closing quote are the suffix of the literal.

LEXER-82 A string prefix directly before a following `"`, as in `"a"f"b"`, is not a suffix. It starts the next segment of a chain.

##### 3.4.2.5 Adjacent string literals

LEXER-83 Adjacent string literals that only spaces, tabs and newlines separate form one logical string, whatever their prefixes. This string is a *chain*, and each literal is a segment of it.

LEXER-84 The next segment starts with `"`, or with a string prefix directly before its quote.

LEXER-85 Each of these does not continue a chain:

a. A prefix with a space before its quote, as in `"a" f "b"`.

b. A word that is not a prefix, as in `ff"b"`.

c. A character literal.


LEXER-86 A triple-quoted literal joins a chain as any other.

LEXER-87 Each segment is read under its own prefix, so its escapes and its holes are its own.

LEXER-88 A diagnostic names the segment that a byte came from.

LEXER-89 When no literal follows, the newline after a lone string still ends its statement.

LEXER-90 A chain is one string literal. A chain with a format segment is one format string. Its value is the joined segments, and its holes are evaluated in source order.

LEXER-91 A chain with no format segment is one compile-time literal.

LEXER-92 A literal suffix on any segment is the suffix of the whole chain.

EXAMPLE: The chain `"12" "3"_km` is `"123"_km`.

LEXER-93 A chain with a suffix and no format segment is `SC276W`. When the text of the segments can be joined, a fix-it joins them into one literal.

Joining is possible when every segment has the prefix of the first and none is a format string, triple-quoted or made by a macro.

LEXER-94 Segments that spell different suffixes are `SC277E`.

LEXER-95 A suffix on any segment of a chain with a format segment is `SC074E`.

### 3.5 Preprocessor

#### 3.5.1 One run for each compilation

LEXER-96 The preprocessor runs once for each compilation, over the entry file and every file that it imports, directly or not.

#### 3.5.2 Import graph

LEXER-97 The preprocessor reads the import statements of each file first, and resolves each path (see KS-SYN-0003 1.0-w01 3.3).

LEXER-98 An import that closes a cycle is reported at that import, with a note at each import of the cycle.

LEXER-99 Every import that is on a cycle is on at least one reported cycle.

LEXER-100 An import that no earlier report passes through gets its own report at that import, along the shortest cycle through it.

LEXER-101 The report is `R058W` by default. Under `-fno-import-cycles` it is `R058E`, which stops the build after the parse.

LEXER-102 A cycle inside the builtin library is not reported.

Semantic analysis compiles a cycle as one group (see KS-TLC-0009 1.0-w01 3.2).

LEXER-103 An import chain deeper than `--cmax-import-depth` (default 512) is `R019E`.

LEXER-104 The compiler adds the imports that table 6 lists in 3.5.2, which no file wrote.

TABLE 6. Import graph

| From | To | Condition |
|---|---|---|
| the entry file | the builtin library | unless `--no-builtins` |
| the entry file | each `--force-include` file | always |
| each file that uses an allocation attribute | the allocation module of the library | with the default prelude only |
| every file outside the builtin library | the builtin library | with the default prelude only |


LEXER-105 The flag `--prelude <file>` puts that file in the place of the builtin library in the import of the entry file.

The import from every file defines the builtin macros before any file expands one.

#### 3.5.3 Walk

LEXER-106 A file is preprocessed after every file that it imports.

An import cycle makes a strongly connected group of files.

LEXER-107 The preprocessor lexes each group in full before it walks any file of the group, and registers the module-level macro definitions of the group then.

Every file of the group therefore reads every module-level macro that the group defines.

LEXER-108 A macro that a file re-exports with `pub import` around a cycle resolves in the same way at any thread count and in any scan order.

LEXER-109 The preprocessor handles each token of a file by its kind, as table 7 lists in 3.5.3.

TABLE 7. Walk

| Token | Action |
|---|---|
| `ffi` | records header imports, and passes `ffi` blocks to the parser |
| `import` | records the import |
| `macro` | registers a token macro |
| `pub`, `priv`, `prot` | before `import` or `macro`, sets the visibility and is consumed |
| `name!` | expands the macro invocation (see 3.6) |
| anything else | passes the token on |


KS-FFI-0001 specifies the imports of headers. The compiler records them in source order.

LEXER-110 The language string of `ffi` and what it applies to share a line. A line break after `ffi "lang"` is `S064E`, with a fix-it that joins the lines.

LEXER-111 The default visibility of an import is `priv`.

LEXER-112 The default visibility of a macro at the top level is that of any top-level declaration (see KS-SYN-0003 1.0-w01 3.5.2).

LEXER-113 An import and a macro definition do not reach the parser.

LEXER-114 A `pub`, `priv` or `prot` that is not before `import` or `macro` is passed on.

LEXER-115 A file with more tokens than `--cmax-token-count` is `S065E`. The default is no limit.

LEXER-116 The flag `-D NAME[=VALUE]` defines a token macro whose body is `VALUE`, or `1` when none is given.

LEXER-117 An empty name after `-D` is `U006E`.

### 3.6 Macros

#### 3.6.1 Language rules for token macros

The language reference gives the language rules for token macros: parameters, defaults, variadics, pattern expansion and scope.

#### 3.6.2 Definitions

LEXER-118 The header of a macro is `name ! ( params )?`, where a parameter has one of these forms:

a. The form `IDENT`.

b. The form `IDENT = default`.

c. The form `...IDENT`.

d. The form `...`.


LEXER-119 The `!` is required (`S037E`).

LEXER-120 A variadic parameter is last, and it cannot follow a parameter with a default. A required parameter cannot follow one either. Each violation is `S042E`.

LEXER-121 The body of a macro is a run of tokens with balanced braces.

LEXER-122 A definition whose body contains `import` or `macro` is `R012E`.

LEXER-123 A program cannot redefine the name of a builtin macro.

LEXER-124 A macro is visible after its definition, inside its scope, subject to `pub`, `priv` and `prot`.

LEXER-125 A macro defined in a branch of an `eval if` belongs to the enclosing scope.

LEXER-126 A macro defined in a block ends at the `}` of the block. Such a block is a function body, a type body or a nested block.

LEXER-171 An imported macro follows the scope of its import. A macro that an `eval if` branch decided false imports is not bound. A macro that a block imports ends at the `}` of the block.

LEXER-127 Each of these is `S040E`:

a. A macro of a block has the name of a macro that an enclosing block defines.

b. A macro of a block has the name of a macro that the enclosing module scope of the file defines.

c. A module scope defines one macro name twice.


LEXER-128 Unqualified lookup of a macro searches these scopes, in this order:

a. The open blocks, innermost first.

b. The current module scope.

c. The named imports.

d. The wildcard imports.

e. The prelude.

f. The global scope.


LEXER-129 An imported macro is visible after the preprocessor finishes its file.

LEXER-130 An unqualified use for which the wildcard imports bring two distinct macros is `R016E` at the use, with one note `R016N` for each macro.

The imports themselves are well-formed. One macro that two re-export paths reach counts once.

LEXER-131 A named import comes earlier in the search, so `import Foo::mac!` settles the choice.

LEXER-132 In a branch of an `eval if` that is not yet decided, the `R016E` of LEXER-130 is reported only if the branch is kept.

LEXER-133 A `pub import` re-exports the macros that it brings in, as it re-exports declarations (see KS-SYN-0003 1.0-w01 3.6).

LEXER-134 A wildcard `pub import` re-exports every `pub` macro of its target. A named or braced macro item re-exports that one macro.

LEXER-135 A re-export of a re-export carries the macros on, also through an import cycle.

LEXER-136 Each of these imports makes a macro that `Foo` defines visible by its bare name:

a. The import `import Foo::mac!`.

b. The import `import Foo::{mac!}`.

c. The import `import Foo::*`.


LEXER-137 A plain or aliased import of a module makes the macro visible as `Foo::mac!`.

LEXER-138 An `as` on a macro import is an error.

LEXER-139 The bare `import Foo::mac` names a declaration. When `Foo` defines only the macro, the import is `R015E` and a use `mac!` is `R013E`.

Each of these two errors has a note and a fix-it that inserts the `!`.

#### 3.6.3 Expansion

LEXER-140 The preprocessor tries an unqualified name as a builtin before anything else.

The builtin names are `file`, `line`, `column`, `module_path`, `count`, `first`, `last`, `rest`, `butlast`, `paste`, `stringify`, `unstringify`, `defined`, `todo`, `unreachable` and `unreachable_unchecked`.

The rest are `unique_id`, `include`, `embed_str`, `embed`, `compile_error`, `compile_warn` and `compile_note`.

LEXER-141 The names `label`, `jump` and `unwrap` are reserved as well, and are passed to the parser.

LEXER-142 Any other name is looked up (see 3.6.2), and an unknown macro is `R013E`.

LEXER-143 An unknown bare `NAME!` in a file with an `ffi` import is not `R013E` here. It is a use of a C macro, which semantic analysis decides (see KS-FFI-0001 1.0-w01 3.1.11).

LEXER-144 The preprocessor decides this at the end of the file, because an `ffi` import can follow the use.

LEXER-145 A macro with parameters that is written without arguments, or with fewer than its required parameters, is `R006E`.

LEXER-146 A macro whose definition has no parameter list is `R007E` when it is written with `(...)`.

LEXER-147 Each of these is `R008E`:

a. An expansion deeper than `--cmax-macro-depth` (default 128).

b. More than `--cmax-macro-expansions` expansions in a file (default 65536).

c. A macro that reaches itself.

d. A call with more arguments than the macro has parameters.


LEXER-148 The depth error is reported once for each outermost invocation.

LEXER-149 Arguments are expanded first, in the context of the caller, so `square!(square!(x))` is not a cycle.

LEXER-150 A user macro splits its arguments before any of them is expanded, so expansion never changes how many arguments it has.

LEXER-151 A value-position builtin expands its arguments and then splits them at top-level commas, so `count!(rest!(a, b, c))` is 2.

The value-position builtins are `count!`, `first!`, `last!`, `rest!`, `butlast!`, `paste!` and `unstringify!`.

LEXER-152 The preprocessor scans the expanded body again, so invocations inside it are expanded in turn.

LEXER-153 The condition `defined!(NAME)` is `true` in the preprocessor for a Kairo macro or a `-D` name.

LEXER-154 For any other name, `defined!` is undecided there, and is decided after the C headers are read (see KS-SYN-0002 1.0-w01 3.2.2).

LEXER-155 In a file with no `ffi` import, the predefined macros of the target answer `defined!` of any other name.

LEXER-156 The preprocessor decides a condition made of `true`, `false`, `!`, `&&`, `||`, parentheses and `defined!`.

LEXER-157 A branch of an `eval if` whose condition is decided false is skipped without expansion, so macros used in it can be undefined.

EXAMPLE: The condition `!defined!(M)` is decided false for a Kairo macro `M`.

LEXER-158 After a condition that is decided true, the rest of the chain is dropped.

LEXER-159 A branch that is decided false defines no macro, and a collecting read of an import cycle drops it as well.

LEXER-160 The other text of such a branch still reaches the parser, and the type check drops it.

LEXER-161 A macro defined in a branch that the preprocessor leaves undecided is `S109E`, with a note at the condition left open.

LEXER-162 A macro of a block inside such a branch goes with the branch.

LEXER-163 An unknown macro inside an undecided branch is reported only if the branch is kept (see KS-SYN-0002 1.0-w01 3.2.1).

LEXER-164 A macro parameter in a hole of a format string, as in `macro g!(x) { f"v={x}" }`, is substituted with the body.

LEXER-165 An invocation inside a hole, `f"v={m!}"`, is expanded with the string, so a hole has the same expansion as the code around it.

LEXER-166 A failed expansion is reported once: the parser reports no second error at the invocation.

LEXER-167 The flag `--macro-debug` prints each expansion to standard error. The flags `--macro-debug-filter` and `--cmacro-trace-depth` limit what it prints.

#### 3.6.4 Origin tracking

LEXER-168 A token that an expansion produced is located at the outermost invocation, and it keeps the chain of expansions that it came through.

LEXER-169 For each expansion the chain holds the invocation, the definition and the name of the macro.

LEXER-170 A syntax diagnostic attaches the expansion backtrace from that chain, up to `--cmax-macro-backtrace` levels (default 8).
