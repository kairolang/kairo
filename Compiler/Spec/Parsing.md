# Parsing

Document identifier: KS-SYN-0001  
Issue: 1.0-w01  
Date: 2026-12-23  
Quality state: draft  
Visibility: public  
Applicability: kairo 0.3.5 to 0.3.5, all targets  
Supersedes: none  
Author: D. Kartik,  
Kind: language  
Page code: PARSER  
Status: implemented (kairo 0.3.5).

## 2 Scope

This page states how the parser reads the preprocessed tokens of one file (see KS-LEX-0001 1.0-w01 3.5). The result is a syntax tree, a table of the declarations of each scope, and the syntax diagnostics of the file.

The parser uses recursive descent, with a Pratt loop for expressions. It runs twice for each file. An index pass records which names are types, generics and macros. The full parse then uses those records to settle the ambiguities of the grammar.

KS-TLC-0009 1.0-w01 3.2 states where parsing stands in a compilation.

## 3 Requirements

### 3.1 Parser structure

#### 3.1.1 Statement ends

PARSER-1 A newline or a `;` ends a statement.

PARSER-2 Inside a bracketed construct, the parser skips newlines up to the matching closer.

PARSER-3 The source range of a node ends at its last token. A newline that the parser skips inside brackets is never part of the range.

PARSER-4 An infix operator at the end of a line, outside brackets, takes its right operand from the next line.

PARSER-5 A line that ends in `..` or `..=` is an open range and takes no operand from the next line.

PARSER-6 An infix operator at the start of the next line continues the expression, with the exceptions of PARSER-8.

PARSER-7 A `.`, `->`, `?.` or `?->` at the start of the next line continues a member chain.

PARSER-8 Outside brackets, a token at the start of a line ends the expression of the line before when it can also begin an expression. These tokens are `+ - * & ~ ! ? @ = ++ -- .. ...` and `as`.

PARSER-177 The `{` that opens a body can stand on the line of its header or on any later line. Blank lines and comments can stand between. This holds for the body of every declaration, statement, closure and `ffi` block.

PARSER-175 A declaration without a body has no body only when the next token after the line breaks is not `{`. A `;` ends such a declaration before a block. In a script, a bare block directly under such a declaration is therefore its body.

PARSER-9 The keywords `impl` and `derives` are infix operators in an expression, where they form a conformance constraint.

EXAMPLE: The tokens `a`, a newline, `impl`, a newline and `T` are the one constraint `a impl T`.

#### 3.1.2 Comments as annotations

PARSER-10 A comment that reaches the parser becomes an annotation (see KS-LEX-0001 1.0-w01 3.2.3). It is an annotation on the next declaration, or a trailing annotation on the declaration before it.

#### 3.1.3 The two passes

PARSER-11 The index pass uses the declaration grammar of the full parse. It stops after the head of each declaration and skips signatures, function bodies and statements.

The head of a declaration is the name, the generic parameters and the specialization pattern.

PARSER-12 The index pass reports no diagnostics.

PARSER-13 For each name, the index pass records what the name declares and whether the name is generic.

A name declares a class, a struct, an enum, a union, an interface, a type alias, a function or a variable.

PARSER-14 The index pass reads every branch of an `eval if`, because Sema decides which branch the program takes.

PARSER-15 A declaration is generic when it has type parameters or is a primary template. An explicit or partial specialization does not make its name generic.

PARSER-16 The index pass runs for every file of the program before any full parse starts. A full parse can therefore consult the index of any imported file.

PARSER-17 The compiler reports diagnostics in file order, so a parallel run gives the output of a serial run.

PARSER-18 With `--syntax-only`, the compiler indexes every file and fully parses only the input file.

#### 3.1.4 Top level

PARSER-19 For each item at the top level, the parser reads in this order:

a. The leading annotations.

b. The attribute `@global_allocator(...)`, as a property of the program.

c. A bare `module a::b`, as the module pin of the file (see KS-SYN-0003 1.0-w01 3.7).

d. Anything else, as a declaration or as a statement (see 3.2).


PARSER-176 An attribute written before an `import` is an error. It is `SC143E` for a known attribute and `SC145E` for an unknown name.

A file can hold top-level statements. KS-SYN-0005 1.0-w01 3.1 states their meaning.

PARSER-20 An item that fails with no error of its own is `S063E` at its first token. The parser then resumes at the next line or declaration.

PARSER-21 The name of a function with a leading `::`, as in `fn ::gf` or `fn ::ns::f`, is `S093E` at the name. The parser reads the declaration on without the `::`.

#### 3.1.5 Parse output

PARSER-22 For each scope that declares names, the parser builds a table of the declarations.

PARSER-23 The parser reports nothing while it builds a table. Duplicates, forward declarations with their definitions, and specializations all stay in the table for Sema (see KS-SYN-0004 1.0-w01 3.3.2).

PARSER-24 The declarations of an anonymous container belong to the enclosing scope. An anonymous container is an anonymous module, a visibility group, an `eval` block or an `ffi` block.

PARSER-25 The members of an extension belong to the extension.

PARSER-174 An interface is declared at file or module scope. One nested in a type or a function is `SC504E` at its name, and the uses of it report nothing more.

PARSER-172 The body of an extension or of an interface holds functions and types and no field. A static, a constant or a variable there is `S048E`, in a visibility group too. A static inside a method stays.

PARSER-173 `@copy` and `@move` mark a constructor. On a method that an extension declares, each is `SC143E`, as on a method in a class body.

PARSER-26 A function in the body of a type that has the name of the type is a constructor.

PARSER-27 An out-of-line definition, `fn Class::method`, is in no table. The parser keeps it apart.

PARSER-28 Generic arguments after a segment of a qualifier, as in `Box<T>::`, belong to the qualifier only when `::` follows them.

PARSER-29 When no `::` follows, a `<` after the name in the head of a definition starts a specialization pattern.

PARSER-30 Locals and parameters are in no table.

PARSER-31 A type or a function that a function body declares has tables for its own members, and its name is in no table.

PARSER-32 Every file except the root also declares its own module, with the last segment of its module path as the name. A plain `import bar` therefore binds a declaration.

PARSER-33 The root file has no name and no such declaration.

### 3.2 Disambiguation

#### 3.2.1 How the parser settles an ambiguity

PARSER-34 The parser settles each ambiguity that tokens alone cannot settle at a fixed point. It uses these sources:

a. The lexical scope.

b. The index pass.

c. A tentative parse, where the other two give no answer.

#### 3.2.2 Generic arguments or comparison

The rules PARSER-35 to PARSER-44 apply to a `<` that follows a name in expression position. They apply in their order.

PARSER-35 A lexical binding of the name, such as a parameter or a local, shadows everything.

PARSER-36 A name is generic when its lexical binding is one of these:

a. A type parameter of the enclosing function or type.

b. A `var` that is bound to a generic closure.


PARSER-37 Any other lexical binding is a value, so a `<` after the name is a comparison.

EXAMPLE: A value parameter followed by `<` compares. With `T` a type parameter, `T<>` is a written empty list.

PARSER-38 Without a lexical binding, the index of the file decides. The parser searches from the innermost enclosing named module out to the top level of the file. The first level that has the name decides.

PARSER-39 One generic entry for the name in the index makes the name generic, whichever overload is first.

PARSER-40 When every entry for the name in the index is a variable, the `<` is a comparison.

PARSER-41 A known function or type that is not generic gives no verdict.

The text `foo<a>(10)` can therefore still report that `foo` takes no generic arguments, while `foo < limit` is a comparison.

PARSER-42 When the index of the file does not have the name, the parser asks the indexes of the files that the file imports:

a. For a wildcard import, with the name as written.

b. For a selective import, through the visible name of the item, which is its alias when it has one.


A hit makes the name generic.

PARSER-43 A plain import of a module contributes nothing to an unqualified name.

PARSER-44 Without a verdict, the parser reads generic arguments tentatively. It keeps the list only when all of these hold:

a. The list parses.

b. The list is not empty, or PARSER-35 to PARSER-42 show that the name is generic.

c. The next token can follow a generic name.


When one of these does not hold, the `<` is a comparison. The tokens that can follow a generic name are `(`, `.`, `->`, `::`, `?.`, `?->`, `[` and `{`. The others are `,`, `;`, `)`, `]`, `}`, a newline and the end of the file.

PARSER-45 A tentative list that holds a `&&` or a `||` outside brackets is a comparison too when a `(` follows its `>`.

EXAMPLE: The text `a.f < 0 || b.f > (c)` stays two comparisons.

PARSER-46 A generic call of a member takes an argument that is a logical value as an `eval` constant, as in `a.f<K>(c)`.

PARSER-47 `Self` never takes generic arguments, and a `<` after it is always a comparison.

PARSER-48 A generic argument that starts with `(` is a grouped or tuple type when its contents parse as a type, and a value expression otherwise.

EXAMPLE: `Arr<(2 + 1)>` passes the value 3, and `Box<(*i32)?>` passes the nullable pointer type.

PARSER-49 A tentative list reads an argument that starts with `(` only as a type, so `x.f < (1) || y > (2)` stays a comparison.

PARSER-50 After a name that is known to be generic, an argument that starts with `(` can be a value.

PARSER-51 In a tentative list, a tuple, a list or a struct literal is a value when its bracket ends the argument, as in `q.pick<(3, 1.5)>()`. An expression in parentheses is not a value there.

PARSER-52 Inside a list of generic arguments, a `>` or a `>>` is an operator when both of these hold:

a. The next token on the line is a literal, a name, `!`, `~`, `-`, `sizeof` or `alignof`.

b. A later `>` closes the list.


EXAMPLE: `Flag<N > 8>` and `Buf<N >> 1>` each hold such an operator.

PARSER-53 After the type of a cast, of `sizeof` or of `alignof`, a `-` or a `!` continues the expression instead.

PARSER-54 In a tentative list, the `>` of PARSER-52 is an operator only when it is chained to the `<` or the closer of the list. No comma and no operator as loose as a comparison stands between them.

PARSER-55 After a qualified name, as in `a::b::f<`, PARSER-38 to PARSER-41 apply at the scope that the qualifier names, when the file declares that scope. The scope is a module block, a nested module or a type.

PARSER-56 When the file does not declare the qualifier, or the scope lacks the name, PARSER-38 to PARSER-44 apply to the bare name.

PARSER-57 For a qualified name `a::b<`, PARSER-38 to PARSER-44 apply at the scope that `a` names. This scope is one of these:

a. A module or a type of the file.

b. The module or the type that an import handle names in the imported file.


An import handle is a name that a plain, aliased or symbol-path import, or a selective item, binds.

PARSER-58 These names give no scope, and PARSER-42 then applies to the last name of the path:

a. A name from a wildcard import.

b. A name that two imports bind.

c. A name that a lexical binding shadows.

#### 3.2.3 Generic lists closed by >> or >>>

PARSER-59 A `>>` or a `>>>` that closes generic lists is split between the lists that it closes.

PARSER-60 The parser reads the token after a list that closes that way as it reads the token after a single `>`. A newline after `f<i32, B<i32>>` therefore ends the statement.

PARSER-61 In a type, the parser reads a list that `>=` or `>>=` closes as closed and followed by `=`, with `S118W`.

PARSER-62 In an expression, `>=` stays a comparison.

The lexer already splits `>=>` and `>>=>` (see KS-LEX-0001 1.0-w01 3.2.2).

#### 3.2.4 Declaration or statement

PARSER-63 The first keyword of an item decides whether the item is a declaration or a statement, as table 1 lists in 3.2.4.

TABLE 1. Declaration or statement

| Lead | Declaration | Statement or expression |
|---|---|---|
| `var` | no form | a plain binding or a destructuring |
| `const` | before `static`, `thread`, `eval` or a function | any other form: a plain binding or a destructuring |
| `thread` | when a binding follows, as in `thread n: T` | any other form: an expression, as in `thread work()` |
| `eval` | `eval { }`, `eval fn`, `eval(maybe) fn` and `eval N = e` | `eval if`, `eval for` and `eval f(3)` |
| `fn` | any other form | an anonymous closure invoked in place, `fn () { }()` |
| `inline` | `inline fn` | an inline foreign block, `inline "..." { }` |
| any other declaration keyword | every form | no form |

PARSER-64 Both orders of the modifiers `const` and `static`, `thread` or `eval` build the same tree.

PARSER-65 The keyword `eval` begins an `eval(maybe)` function when both of these follow it:

a. On the same line, `(`, one name and `)`.

b. After them, a function declaration.


PARSER-66 A modifier that can stand before `fn` there, such as `inline` or `static`, can stand between the `)` and `fn`.

PARSER-67 A name other than `maybe` between these parentheses is `S121E`, with a fix-it. The parser reads the name as `maybe`.

PARSER-68 In any other position, `eval (e)` is the unary expression.

#### 3.2.5 Trailing function modifiers

PARSER-69 The parser reads the modifiers after a parameter list only up to the end of the line.

The modifiers are `const`, `volatile`, `unsafe`, `eval`, `async`, `final`, `panic` and `inline`.

PARSER-70 A keyword that starts the next line starts the next item. A declaration without a body can therefore stand before `eval if`, `eval N: T`, `inline fn` or `const x`.

PARSER-71 A trailing `const` makes a free function a const function (see KS-TLC-0013 1.0-w01 3.1.15).

PARSER-72 A trailing `const` on a method is `S047E`, because the form of a const method is `fn name(const self)`.

#### 3.2.6 Allocation attributes in expressions

PARSER-73 The parser reads an allocation attribute with its operand where the attribute takes one (see KS-SYN-0004 1.0-w01 3.1.4).

PARSER-74 The forms `@destroy(p)` and `@free(p)` are the spelling of `@destroy p` and `@free p` with parentheses. The one argument is the operand.

PARSER-75 A keyword argument of an allocation attribute is never the operand.

PARSER-76 The attributes `@alloc(size: n, align: a)` and `@alloc_zeroed(...)` take no operand. What follows belongs to the enclosing expression, as in `@alloc(size: n, align: a) as unsafe *Header`.

PARSER-77 The tokens `in :` start no expression, so `@create(in: A) T()` reads `in:` as a named argument.

The word `in` is a keyword and also the name of an argument.

PARSER-78 After `@alloc`, the name of a primitive type is a type, as in `@alloc i32` and `@alloc(count: n) u8`.

PARSER-79 In the argument list of an attribute, the name of a primitive type is a type, as in `in: i32`.

The name of a primitive type starts no expression in other positions.

PARSER-80 The form `@create<T>(args)` is `SC364E`.

#### 3.2.7 Other fixed rules

PARSER-81 A head is that of `if`, `while`, `for`, `match` or a similar construct. In a head, braces after a name or a `::` path are its initializer only where the block cannot stand. These are the two cases:

a. The braces hold `name: value` fields, and more of the head follows them.

b. The braces are empty, and one of the tokens of PARSER-82 follows them.


A label stands only before a loop, so a block cannot begin with `name: value`.

PARSER-82 After empty braces, these tokens make the braces an initializer:

a. An operator that cannot start a statement, as in `.a`, `== x` or `=>`.

b. A `{`, when the name is a type.


PARSER-83 For PARSER-82, a name is a type when the local scope, the declarations of the file or the imports say so.

PARSER-84 For PARSER-82, a name that none of these sources knows is a type when it has generic arguments.

PARSER-85 In every other case, the `{` in such a head opens the body.

PARSER-86 The keyword `unsafe` in expression position takes the form `unsafe (e)`.

PARSER-87 The form `unsafe { e }` in expression position is the set literal of one element, and is `S073E`. Two fix-its replace the braces by parentheses.

The message is `'unsafe { e }' in an expression is a set literal; the expression form is 'unsafe (e)'`.

PARSER-88 A set after `unsafe` with two or more elements, or with a trailing comma, stays a set.

The statement block `unsafe { ... }` is a different construct, and these rules do not change it.

PARSER-89 The form `const &x` in expression position is a form of the address-of `&x` (see KS-TYP-0001).

PARSER-90 The keyword `const` begins no other expression: `const` before anything but `&` or `unsafe &` is `S052E` with the message `expected expression, found 'const'`.

PARSER-91 A statement that starts with `const` is a declaration, so a bare `const &a` statement is `S046E`.

PARSER-92 The form `unsafe const &x` is the unsafe form of `const &x`.

PARSER-93 The form `const unsafe &x` is `S096E`, with the swap as its fix-it. The parser reads it as `unsafe const &x`.

PARSER-94 The forms `.Variant` and `.Variant { ... }` are an initializer without a head. Sema decides which enum the variant belongs to.

PARSER-95 The keyword `panic` with a `(` directly after it on the same line begins the declared panic set, never a tuple or a `panic` statement. The rule holds after the parameter list of a function, a closure or an `fn` type.

PARSER-96 A newline ends the `panic` specifier.

PARSER-97 An empty set `panic()` is `S055E`, with a fix-it that removes the parentheses. The parser reads it as a bare `panic`.

KS-ERR-0001 1.0-w01 3.1 states what the set means.

PARSER-98 The form `fn op panic (const self)` is an operator declaration, as `op await` is.

PARSER-99 The name of a function is an identifier. A keyword, as in `fn class`, `fn while` or `fn self`, or the name of a primitive type is `S047E`.

PARSER-100 The parser accepts `self` after `fn` only as the head of a qualified name, `fn self::...`.

PARSER-101 The name `op []=` in `fn op []=` is the place form of the subscript. It has three tokens, `[`, `]` and `=`, and the `=` touches the `]`.

PARSER-102 The spelling `op [] =`, with a space before the `=`, is `S045E` with a fix-it that closes the gap. The parser still reads it as `op []=`.

PARSER-103 The operator `op []=` is a different operator from `op []`.

PARSER-104 An operator declaration in a macro body can take its operator from a parameter of the macro.

EXAMPLE: With `t` bound to `<`, `fn op t (...)` declares `op <`.

PARSER-105 The parser recognizes `op []`, `op []=` and `op ()` in a macro body as well.

PARSER-106 In a pattern, a `(` at the start is always a tuple pattern.

PARSER-107 The parser classifies a literal or a path in a pattern by what follows it.

PARSER-108 The parser looks the first segment of a path in a pattern up in the index. A type that the index holds makes a constructor pattern, and a name that it lacks stays for Sema to resolve or to report.

PARSER-109 The parser never looks the dotted form `.Variant` in a pattern up in the index.

PARSER-110 A `[` or a `{` in primary position opens a container type that heads a path when `::` directly follows its matching closer.

EXAMPLE: The forms are `[T]::make()`, `{T}::make()` and `{K: V}::make()`.

PARSER-111 Such a container type names the vector, set or map type of the builtin library, whatever names are in scope.

No `::` follows a list, set or map literal, so PARSER-110 does not change the literals.

PARSER-112 A fixed array or a slice that heads a path in primary position is `S094E`.

PARSER-113 The heads of classes, structs and unions share one grammar, in this order:

a. Generic parameters, or the introduction of a specialization.

b. The name.

c. The arguments of a specialization.

d. The heritage.

e. An optional `requires` clause.


PARSER-114 A `where` clause in such a head is `S045E`.

PARSER-115 A class reads its modifiers before the name and its `derives` and `impl` lists in either order. Each of them can open a continuation line.

PARSER-116 A struct or a union reads only `impl` lists.

PARSER-117 A class, struct or union without a body is a forward declaration.

PARSER-118 A `requires` clause ends before the `{` of the body of the declaration.

PARSER-119 The body of a struct or a union accepts constructors and operators, and no named method (`S048E`).

PARSER-120 The form `else eval if c { }` is one link of a conditional chain. It means the nested `else { eval if c { } }`.

PARSER-121 The conditional after `else` in that form is an `eval if`, and the rest of its chain is `eval` as well.

PARSER-122 After a run-time `if`, the compiler decides the `eval` part of the chain inside that `else` branch.

PARSER-123 The lexer tells `t.0` and `.5` apart (see KS-LEX-0001 1.0-w01 3.2.2).

PARSER-124 An inline foreign block as a statement accepts only `inline "asm"`. Any other language, `"c++"` and `"c"` included, is `S095E` at the block.

Kairo does not embed C or C++ source. Declarations come in through `ffi "c++" import` (see KS-FFI-0001).

PARSER-125 An arm of an `if`, a `match` or a `try` has a value form, `=> e`, and a statement form, a block with no `=>`.

PARSER-126 An arm of the form `=> { ... }` is `S073E` with a fix-it. The fix-it depends on what the braces hold:

a. Around one expression, it removes the braces, because a value arm takes none.

b. Around statements, it removes the `=>`, because a statement arm takes none.


PARSER-127 A set literal of one element as the value of an arm takes a trailing comma, `=> { e, }`.

PARSER-128 The word `test` is a keyword only where a test block can start.

PARSER-129 The word `test` is an identifier in each of these places:

a. After `fn` in the body of a type.

b. After `Class::` in an out-of-line definition.

c. After `.`, `->`, `?.`, `?->` and `::`.


A method can therefore have the name `test`, and a program can call a C++ member with the name `test`.

PARSER-130 A function `fn test()` at the top level is `S047E`.

PARSER-131 A storage keyword, a modifier keyword or a declaration keyword is also a name when `::` starts where the keyword ends.

The keywords are `thread`, `static`, `test`, `type`, `inline`, `virtual`, `override`, `final`, `mutable`, `async`, `volatile`, `interface`, `class`, `struct`, `enum` and `union`.

PARSER-132 The rule PARSER-131 holds in code, in the holes of f-strings and in the path of a macro call, as in `thread::m!()`.

PARSER-133 In an import, a keyword of PARSER-131 can be a segment of the path, the bound name or the `as` name, as in `import self::thread`.

PARSER-134 With whitespace before the `::`, a keyword of PARSER-131 stays the keyword, so `thread ::m::f()` is a thread expression.

PARSER-135 The parser never reads these keywords as names in this way: a keyword that takes an operand, `macro`, `self`, `module` and `ffi`.

The word `#thread` is a separate name.

PARSER-167 The initializer of a variable or a field is `=` and an expression, or `=` and the keyword `default`. `_parse_binding_init` reads both forms.

PARSER-168 `default` is no expression. Where an expression is read, it is `S052E`.

PARSER-169 The word is the whole initializer. A token on the same line that would continue an expression is `S045E` at that token. The parser skips the rest of the declaration.

PARSER-170 The tokens of PARSER-169 are those of `at_value_expr_continuation`, and `::`, `++`, `--`, `?`, `...`, `{` and `default`.

PARSER-171 After the word, a token that begins a new statement or declaration is read as one. A line that starts with `(` or `[` is a statement of its own.

### 3.3 Error recovery

#### 3.3.1 The recovery node and resynchronization

PARSER-136 A production that fails reports a diagnostic, leaves a recovery node in the tree, and resynchronizes.

PARSER-137 A recovery node records which kind of node the parser tried to build, and keeps what the parser read of it.

PARSER-138 Resynchronization skips tokens, balances `()`, `[]` and `{}`, and stops at the boundary of the construct that failed.

PARSER-139 A macro use that the preprocessor rejects leaves a recovery node with no further diagnostic. The rule holds inside a hole of an f-string and anywhere else in an expression.

The preprocessor rejects an unknown macro, a wrong argument count and a cyclic expansion.

#### 3.3.2 What recovery never consumes

PARSER-140 A failed operand, type or pattern does not consume a token that ends something around it. These are the tokens:

a. A closer `)` or `]` whose opener is still open.

b. A closer `}` whose opener is still open, in the positions of PARSER-141.

c. A statement terminator, which is a `;` or a newline.

d. The end of the file.

e. In an expression, a `,` that separates the elements of a list.

f. In an expression, a `case` or a `default` that starts a line, which is the next arm of a `match`.


PARSER-141 The rule PARSER-140 covers a `}` only when the `}` ends its line or when `else`, `catch`, `;`, `,` or a closer follows it.

PARSER-142 The parser reports the failure and leaves the token in place. The code is `S052E` for an expression, `S053E` for a type and `S061E` for a pattern.

PARSER-143 The parser skips any other token in that position, a stray closer included.

PARSER-144 The construct that owns the token then continues. A block and the body of a `match` end at their `}`.

PARSER-145 A list treats the token in one of these ways:

a. At its own closer, the list ends.

b. At a `,`, the list takes a separator and goes on.

c. At a closer of something around it, the list stops, so that construct reports what is missing.


The lists are the arguments of a call, a tuple, a list, a set, a map, initializers and the parameters of a function pointer.

EXAMPLE: The text `foo(1,` followed by the `}` of the body is one `S054E` for the `)`, and the block still closes.

PARSER-146 The parser reports a closer that a failed operand reported only once.

PARSER-147 A type body that is still open at the end of the file is `S048E` at the last token that the parser read. A note stands at the `{` of the body.

PARSER-148 An absent element of a list is `S052E`, as in `[1, , 3]`, `f(1, , 2)` or `P { a: }`.

PARSER-149 An arm of a `match` whose value failed counts as neither form of arm, so it does not make the `match` mixed (`S075E`).

PARSER-150 A `case` whose pattern failed at the `}` of the `match` stops there without `S074E`.

#### 3.3.3 Packs written the other way round

A `...` before the name declares a pack, and a `...` after the name expands a pack.

PARSER-151 A pack that is declared with `...` after its name is `S106E`.

PARSER-152 A pack that is expanded with `...` before its name is `S107E`.

PARSER-153 A `..` in place of `...` is `S108E` in a generic parameter list, in a list of generic arguments and in a parameter.

PARSER-154 Each of `S106E`, `S107E` and `S108E` has a fix-it that moves the `...` or corrects its spelling.

PARSER-155 The parser builds the declaration or the expansion that the fix-it spells, so it reports nothing after the pack again.

PARSER-156 In an expression, `..` is a range, so `f(xs..)` passes an open range.

PARSER-157 A parameter `const ...T` without a name is a const pack.

#### 3.3.4 Depth limits

PARSER-158 Scopes that are nested deeper than `--cmax-scope-depth` are `S063E`, with an `S063N` note. The default is 256 levels.

PARSER-159 An expression that is nested deeper than `--cmax-expr-depth` is `S063E`, with an `S063N` note. The default is 512 levels.

PARSER-160 The parse ends after either error.

#### 3.3.5 Exact repairs

An exact repair is a syntax error whose fix-it spells exactly the tree that the parser built.

PARSER-161 These errors are exact repairs:

a. `S076E`, `S081E`, `S082E`, `S087E`, `S096E`, `S106E`, `S107E` and `S108E`.

b. The forms of `S045E`, `S047E` and `S058E` that drop or move a token that the tree already ignores.


PARSER-162 Sema checks the file in the same run only when each syntax error of the run is an exact repair.

### 3.4 Tree dump

PARSER-163 The flag `--print-ast` prints the tree as it is at the end of the parse, before Sema runs.

PARSER-164 The flag takes one of three formats: `tree`, `flat` or `canonical`. `--print-ast=` with nothing after it is `tree`, and `--print-ast` with no value is `U004E`.

PARSER-165 A `try` with a `finally` shows as a block that holds the `finally` first, then the `try`.

### 3.5 Grammar

The file `Grammar.ebnf` beside this page is the grammar of the language, generated from the tree-sitter grammar. Its notation is the extended Backus-Naur form in the style of the W3C. The file leaves out what this notation cannot say:

a. The precedence and the associativity of operators.

b. The conflicts that the tree-sitter grammar declares.

PARSER-166 Where `Grammar.ebnf` and the parser disagree, the parser is the authority.

The language reference defines what each construct means.
