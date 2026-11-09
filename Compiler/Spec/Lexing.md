# Lexing and preprocessing

The front end turns each source file into the token stream that the parser reads. The lexer produces tokens. The preprocessor takes them one at a time, records imports and macro definitions, expands macro invocations, and hands the result to the parser. Where these steps sit in a compilation is in [Pipeline.md](Pipeline.md#compilation-phases), and what the parser does with the tokens is in [Parsing.md](Parsing.md).

What identifiers, literals and macros mean is defined by the language reference (variables, primitives, macros, builtin macros). This document specifies how the compiler recognizes them.

## Source files

A source file is UTF-8. A file is read once, when it is loaded, so a file that is rewritten on disk during a compile does not change what is compiled.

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

#### Holes

In a format string, `{` opens a hole. Nested braces, brackets and parentheses are tracked, and string literals inside the hole are skipped. At the top level of the hole, outside brackets, a `:` that is not half of `::` starts the format spec. An `=` directly before `}` or `:`, and not the second character of `==`, `!=`, `<=` or `>=`, marks a self-documenting hole, `{x=}`. A newline inside a hole is S018E, and an unmatched `}` is S016E. The expression of each hole is lexed as code; the spec is not. How holes are formatted is specified in [FormatStrings.md](FormatStrings.md#holes).

## Macros

The language rules for token macros (parameters, defaults, variadics, pattern expansion, scoping) are in the language reference (macros, builtin macros).

### Definitions

The header of a macro is `name ! ( params )?`, where a parameter is `IDENT`, `IDENT = default`, `...IDENT` or `...`. The `!` is required (S037E), a variadic parameter is last and cannot follow a defaulted one (S042E), and a required parameter cannot follow a defaulted one. The body is a run of tokens with balanced braces. A definition whose body contains `import` or `macro` is R012E. The name of a builtin macro cannot be redefined.

