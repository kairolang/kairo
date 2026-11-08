# Lexing and preprocessing

The front end turns each source file into the token stream that the parser reads. The lexer produces tokens. The preprocessor takes them one at a time, records imports and macro definitions, expands macro invocations, and hands the result to the parser. Where these steps sit in a compilation is in [Pipeline.md](Pipeline.md#compilation-phases), and what the parser does with the tokens is in [Parsing.md](Parsing.md).

## Source files

A source file is UTF-8. A file is read once, when it is loaded, so a file that is rewritten on disk during a compile does not change what is compiled.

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

