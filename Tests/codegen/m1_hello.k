fn main() -> i32 {
    return 4
}

// NOTE: the code above MUST stay at the top of this file. Every CHECK below
// encodes a byte offset into it, so anything inserted before `fn` shifts the
// whole expected stream.

// RUN: { %kairo --target=x86_64-linux-gnu --print-cg %s || true; } | %FileCheck %s
// UNSUPPORTED: host-windows

// The M2 exit criterion: the emitted token stream for the simplest complete
// program, locked token-for-token.
//
// Every column is load-bearing:
//
//   kind      -- structural correctness of the emission
//   family    -- borrowed vs DIVERGENT. A borrowed token that starts
//                diverging means a literal path changed silently.
//   [fid:off, len) -- THE Kairo span, file-relative.
//   spelling  -- what clang actually receives.
//
// Tokens 0-156 are the per-TU preamble (the `__kairo_array` alias, the
// `__kairo_tmp` helper, the `__kairo_nd` non-deduced wrapper, the `__kairo_adt_variant` variant tag and the
// `__kairo_construct_at` / `__kairo_destroy_at` helpers, and the
// division-by-zero crash's declaration). It is synthesized
// and has no Kairo bytes, so it is emitted unanchored (EmitSink::unanchored):
// every token is an arena token with a location of its own, and none of them
// takes a byte of this file. Its fid prints as the invalid sentinel;
// wildcarded so the test does not pin that value. If these ever turn
// borrowed again, the preamble is eating the file's bytes, and every real
// token after it -- a declaration's name, which clang points its notes at --
// is pushed off its own span.
//
// The real tokens then claim their own bytes, each a UNIQUE location
// (duplicates corrupted clang's annotation cache, see TokenSink::_claim).
// `main` anchors at its name (3, len 4), and the name's first byte is kept
// for the first token that spells exactly `main`: the declaration's (162),
// in `namespace m1_hello { signed int main() noexcept; }` (157-167). The
// tokens around it walk on through the free bytes, `namespace` on 4 to the
// `;` on 12, with the `noexcept` every Kairo function carries
// (StmtTyping::_stamp_no_unwind); its closing `}` takes 1. The definition
// (168-182) and the program's `int main` that calls it (183-203) take one
// byte each after that. `4` is a
// borrowed LITERAL: CreateString gives it an expansion location of its own,
// so it is unique to clang whatever span it shows, and it does not claim its
// byte. Kairo elides the statement `;`, so token 180 is synthesized; it
// anchors on the `4` and takes that byte (30). The body's `}` lands on its
// own (32), and the namespace's closing `}` (182) spans the function (0, 33).
//
// Tokens 204-241 are the `[[gnu::used, gnu::section("__kairo_abi")]]
// static const unsigned char __kairo_abi_alloc[] = {...};` ABI blob. Its
// attribute tokens (204-217: `[[`, `gnu::used`, `gnu::section(...)`, `]]`)
// are synthesized, so they are unanchored like the preamble (divergent, fid
// printed as the invalid sentinel, wildcarded). They borrow no file
// bytes, so the divergent count is 204. The declaration proper (218 on)
// still borrows: `static` takes the free byte 2 and the rest continue from
// 47, past the bytes the declarations of `main` claim, because the attribute
// claims none.
//
// Tokens 242-285 are the blob after it, `__kairo_abi_number[]`, in the same
// form: its attribute borrows nothing, and its declaration (260 on) continues
// from 63. The number itself (281) is the compiler's KAIRO_ABI_NUMBER, so it
// is wildcarded, and the byte after it says that the object is a .k's (1) and
// has the blob before (4).

// CHECK: CODEGEN TOKEN STREAM: {{.*}}m1_hello.k
// CHECK-NEXT: -- 287 token(s), 204 divergent --
// CHECK-NEXT: 0  template  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "template"
// CHECK-NEXT: 1  less  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "<"
// CHECK-NEXT: 2  class  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "class"
// CHECK-NEXT: 3  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 4  comma  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ","
// CHECK-NEXT: 5  decltype  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "decltype"
// CHECK-NEXT: 6  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 7  sizeof  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "sizeof"
// CHECK-NEXT: 8  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 9  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "0"
// CHECK-NEXT: 10  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 11  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 12  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "N"
// CHECK-NEXT: 13  greater  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ">"
// CHECK-NEXT: 14  using  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "using"
// CHECK-NEXT: 15  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "__kairo_array"
// CHECK-NEXT: 16  equal  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "="
// CHECK-NEXT: 17  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 18  l_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "["
// CHECK-NEXT: 19  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "N"
// CHECK-NEXT: 20  r_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "]"
// CHECK-NEXT: 21  semi  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ";"
// CHECK-NEXT: 22  template  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "template"
// CHECK-NEXT: 23  less  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "<"
// CHECK-NEXT: 24  class  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "class"
// CHECK-NEXT: 25  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 26  greater  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ">"
// CHECK-NEXT: 27  constexpr  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "constexpr"
// CHECK-NEXT: 28  auto  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "auto"
// CHECK-NEXT: 29  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "__kairo_tmp"
// CHECK-NEXT: 30  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 31  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 32  ampamp  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "&&"
// CHECK-NEXT: 33  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "t"
// CHECK-NEXT: 34  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 35  l_brace  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "{"
// CHECK-NEXT: 36  return  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "return"
// CHECK-NEXT: 37  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "__builtin_addressof"
// CHECK-NEXT: 38  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 39  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "t"
// CHECK-NEXT: 40  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 41  semi  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ";"
// CHECK-NEXT: 42  r_brace  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "}"
// CHECK-NEXT: 43  template  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "template"
// CHECK-NEXT: 44  less  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "<"
// CHECK-NEXT: 45  class  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "class"
// CHECK-NEXT: 46  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 47  greater  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ">"
// CHECK-NEXT: 48  struct  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "struct"
// CHECK-NEXT: 49  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "__kairo_nd"
// CHECK-NEXT: 50  l_brace  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "{"
// CHECK-NEXT: 51  using  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "using"
// CHECK-NEXT: 52  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "type"
// CHECK-NEXT: 53  equal  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "="
// CHECK-NEXT: 54  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 55  semi  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ";"
// CHECK-NEXT: 56  r_brace  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "}"
// CHECK-NEXT: 57  semi  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ";"
// CHECK-NEXT: 58  template  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "template"
// CHECK-NEXT: 59  less  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "<"
// CHECK-NEXT: 60  unsigned  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "unsigned"
// CHECK-NEXT: 61  int  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "int"
// CHECK-NEXT: 62  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "I"
// CHECK-NEXT: 63  greater  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ">"
// CHECK-NEXT: 64  struct  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "struct"
// CHECK-NEXT: 65  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "__kairo_adt_variant"
// CHECK-NEXT: 66  l_brace  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "{"
// CHECK-NEXT: 67  explicit  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "explicit"
// CHECK-NEXT: 68  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "__kairo_adt_variant"
// CHECK-NEXT: 69  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 70  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 71  equal  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "="
// CHECK-NEXT: 72  default  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "default"
// CHECK-NEXT: 73  semi  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ";"
// CHECK-NEXT: 74  r_brace  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "}"
// CHECK-NEXT: 75  semi  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ";"
// CHECK-NEXT: 76  template  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "template"
// CHECK-NEXT: 77  less  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "<"
// CHECK-NEXT: 78  class  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "class"
// CHECK-NEXT: 79  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 80  comma  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ","
// CHECK-NEXT: 81  class  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "class"
// CHECK-NEXT: 82  ellipsis  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "..."
// CHECK-NEXT: 83  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "A"
// CHECK-NEXT: 84  greater  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ">"
// CHECK-NEXT: 85  inline  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "inline"
// CHECK-NEXT: 86  void  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "void"
// CHECK-NEXT: 87  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "__kairo_construct_at"
// CHECK-NEXT: 88  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 89  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 90  star  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "*"
// CHECK-NEXT: 91  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "p"
// CHECK-NEXT: 92  comma  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ","
// CHECK-NEXT: 93  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "A"
// CHECK-NEXT: 94  ampamp  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "&&"
// CHECK-NEXT: 95  ellipsis  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "..."
// CHECK-NEXT: 96  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "a"
// CHECK-NEXT: 97  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 98  l_brace  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "{"
// CHECK-NEXT: 99  new  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "new"
// CHECK-NEXT: 100  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 101  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "p"
// CHECK-NEXT: 102  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 103  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 104  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 105  static_cast  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "static_cast"
// CHECK-NEXT: 106  less  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "<"
// CHECK-NEXT: 107  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "A"
// CHECK-NEXT: 108  ampamp  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "&&"
// CHECK-NEXT: 109  greater  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ">"
// CHECK-NEXT: 110  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 111  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "a"
// CHECK-NEXT: 112  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 113  ellipsis  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "..."
// CHECK-NEXT: 114  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 115  semi  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ";"
// CHECK-NEXT: 116  r_brace  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "}"
// CHECK-NEXT: 117  template  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "template"
// CHECK-NEXT: 118  less  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "<"
// CHECK-NEXT: 119  class  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "class"
// CHECK-NEXT: 120  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 121  greater  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ">"
// CHECK-NEXT: 122  inline  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "inline"
// CHECK-NEXT: 123  void  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "void"
// CHECK-NEXT: 124  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "__kairo_destroy_at"
// CHECK-NEXT: 125  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 126  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 127  star  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "*"
// CHECK-NEXT: 128  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "p"
// CHECK-NEXT: 129  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 130  noexcept  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "noexcept"
// CHECK-NEXT: 131  l_brace  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "{"
// CHECK-NEXT: 132  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "p"
// CHECK-NEXT: 133  arrow  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "->"
// CHECK-NEXT: 134  tilde  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "~"
// CHECK-NEXT: 135  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "T"
// CHECK-NEXT: 136  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 137  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 138  semi  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ";"
// CHECK-NEXT: 139  r_brace  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "}"
// CHECK-NEXT: 140  extern  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "extern"
// CHECK-NEXT: 141  string_literal  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ""C""
// CHECK-NEXT: 142  l_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "["
// CHECK-NEXT: 143  l_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "["
// CHECK-NEXT: 144  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "noreturn"
// CHECK-NEXT: 145  comma  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ","
// CHECK-NEXT: 146  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "gnu"
// CHECK-NEXT: 147  coloncolon  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "::"
// CHECK-NEXT: 148  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "cold"
// CHECK-NEXT: 149  r_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "]"
// CHECK-NEXT: 150  r_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "]"
// CHECK-NEXT: 151  void  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "void"
// CHECK-NEXT: 152  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "kairo_rt_div_zero"
// CHECK-NEXT: 153  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 154  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 155  noexcept  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "noexcept"
// CHECK-NEXT: 156  semi  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ";"
// CHECK-NEXT: 157  namespace  borrowed   [0:4, 3)  "namespace"
// CHECK-NEXT: 158  identifier  borrowed   [0:5, 2)  "m1_hello"
// CHECK-NEXT: 159  l_brace  borrowed   [0:6, 1)  "{"
// CHECK-NEXT: 160  signed  borrowed   [0:7, 1)  "signed"
// CHECK-NEXT: 161  int  borrowed   [0:8, 1)  "int"
// CHECK-NEXT: 162  identifier  borrowed   [0:3, 4)  "main"
// CHECK-NEXT: 163  l_paren  borrowed   [0:9, 1)  "("
// CHECK-NEXT: 164  r_paren  borrowed   [0:10, 1)  ")"
// CHECK-NEXT: 165  noexcept  borrowed   [0:11, 1)  "noexcept"
// CHECK-NEXT: 166  semi  borrowed   [0:12, 1)  ";"
// CHECK-NEXT: 167  r_brace  borrowed   [0:1, 1)  "}"
// CHECK-NEXT: 168  namespace  borrowed   [0:13, 1)  "namespace"
// CHECK-NEXT: 169  identifier  borrowed   [0:14, 1)  "m1_hello"
// CHECK-NEXT: 170  l_brace  borrowed   [0:15, 1)  "{"
// CHECK-NEXT: 171  signed  borrowed   [0:16, 1)  "signed"
// CHECK-NEXT: 172  int  borrowed   [0:22, 1)  "int"
// CHECK-NEXT: 173  identifier  borrowed   [0:18, 1)  "main"
// CHECK-NEXT: 174  l_paren  borrowed   [0:19, 1)  "("
// CHECK-NEXT: 175  r_paren  borrowed   [0:20, 1)  ")"
// CHECK-NEXT: 176  noexcept  borrowed   [0:21, 1)  "noexcept"
// CHECK-NEXT: 177  l_brace  borrowed   [0:17, 1)  "{"
// CHECK-NEXT: 178  return  borrowed   [0:23, 6)  "return"
// CHECK-NEXT: 179  numeric_constant  borrowed   [0:30, 1)  "4"
// CHECK-NEXT: 180  semi  borrowed   [0:30, 1)  ";"
// CHECK-NEXT: 181  r_brace  borrowed   [0:32, 1)  "}"
// CHECK-NEXT: 182  r_brace  borrowed   [0:0, 33)  "}"
// CHECK-NEXT: 183  int  borrowed   [0:24, 1)  "int"
// CHECK-NEXT: 184  identifier  borrowed   [0:25, 1)  "main"
// CHECK-NEXT: 185  l_paren  borrowed   [0:26, 1)  "("
// CHECK-NEXT: 186  r_paren  borrowed   [0:27, 1)  ")"
// CHECK-NEXT: 187  noexcept  borrowed   [0:28, 1)  "noexcept"
// CHECK-NEXT: 188  l_brace  borrowed   [0:29, 1)  "{"
// CHECK-NEXT: 189  return  borrowed   [0:31, 1)  "return"
// CHECK-NEXT: 190  static_cast  borrowed   [0:33, 1)  "static_cast"
// CHECK-NEXT: 191  less  borrowed   [0:34, 1)  "<"
// CHECK-NEXT: 192  int  borrowed   [0:35, 1)  "int"
// CHECK-NEXT: 193  greater  borrowed   [0:36, 1)  ">"
// CHECK-NEXT: 194  l_paren  borrowed   [0:37, 1)  "("
// CHECK-NEXT: 195  coloncolon  borrowed   [0:38, 1)  "::"
// CHECK-NEXT: 196  identifier  borrowed   [0:39, 1)  "m1_hello"
// CHECK-NEXT: 197  coloncolon  borrowed   [0:40, 1)  "::"
// CHECK-NEXT: 198  identifier  borrowed   [0:41, 1)  "main"
// CHECK-NEXT: 199  l_paren  borrowed   [0:42, 1)  "("
// CHECK-NEXT: 200  r_paren  borrowed   [0:43, 1)  ")"
// CHECK-NEXT: 201  r_paren  borrowed   [0:44, 1)  ")"
// CHECK-NEXT: 202  semi  borrowed   [0:45, 1)  ";"
// CHECK-NEXT: 203  r_brace  borrowed   [0:46, 1)  "}"
// CHECK-NEXT: 204  l_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "["
// CHECK-NEXT: 205  l_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "["
// CHECK-NEXT: 206  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "gnu"
// CHECK-NEXT: 207  coloncolon  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "::"
// CHECK-NEXT: 208  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "used"
// CHECK-NEXT: 209  comma  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ","
// CHECK-NEXT: 210  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "gnu"
// CHECK-NEXT: 211  coloncolon  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "::"
// CHECK-NEXT: 212  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "section"
// CHECK-NEXT: 213  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 214  string_literal  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ""__kairo_abi""
// CHECK-NEXT: 215  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 216  r_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "]"
// CHECK-NEXT: 217  r_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "]"
// CHECK-NEXT: 218  static  borrowed   [0:2, 1)  "static"
// CHECK-NEXT: 219  const  borrowed   [0:47, 1)  "const"
// CHECK-NEXT: 220  unsigned  borrowed   [0:48, 1)  "unsigned"
// CHECK-NEXT: 221  char  borrowed   [0:49, 1)  "char"
// CHECK-NEXT: 222  identifier  borrowed   [0:50, 1)  "__kairo_abi_alloc"
// CHECK-NEXT: 223  l_square  borrowed   [0:51, 1)  "["
// CHECK-NEXT: 224  r_square  borrowed   [0:52, 1)  "]"
// CHECK-NEXT: 225  equal  borrowed   [0:53, 1)  "="
// CHECK-NEXT: 226  l_brace  borrowed   [0:54, 1)  "{"
// CHECK-NEXT: 227  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "0x7f"
// CHECK-NEXT: 228  comma  borrowed   [0:55, 1)  ","
// CHECK-NEXT: 229  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "0x4b"
// CHECK-NEXT: 230  comma  borrowed   [0:56, 1)  ","
// CHECK-NEXT: 231  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "0x41"
// CHECK-NEXT: 232  comma  borrowed   [0:57, 1)  ","
// CHECK-NEXT: 233  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "0x42"
// CHECK-NEXT: 234  comma  borrowed   [0:58, 1)  ","
// CHECK-NEXT: 235  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "0x49"
// CHECK-NEXT: 236  comma  borrowed   [0:59, 1)  ","
// CHECK-NEXT: 237  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "2"
// CHECK-NEXT: 238  comma  borrowed   [0:60, 1)  ","
// CHECK-NEXT: 239  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "1"
// CHECK-NEXT: 240  r_brace  borrowed   [0:61, 1)  "}"
// CHECK-NEXT: 241  semi  borrowed   [0:62, 1)  ";"
// CHECK-NEXT: 242  l_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "["
// CHECK-NEXT: 243  l_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "["
// CHECK-NEXT: 244  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "gnu"
// CHECK-NEXT: 245  coloncolon  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "::"
// CHECK-NEXT: 246  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "used"
// CHECK-NEXT: 247  comma  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ","
// CHECK-NEXT: 248  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "gnu"
// CHECK-NEXT: 249  coloncolon  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "::"
// CHECK-NEXT: 250  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "retain"
// CHECK-NEXT: 251  comma  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ","
// CHECK-NEXT: 252  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "gnu"
// CHECK-NEXT: 253  coloncolon  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "::"
// CHECK-NEXT: 254  identifier  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "section"
// CHECK-NEXT: 255  l_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "("
// CHECK-NEXT: 256  string_literal  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ""__kairo_abi""
// CHECK-NEXT: 257  r_paren  DIVERGENT  [{{[0-9]+}}:     ?, 1)  ")"
// CHECK-NEXT: 258  r_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "]"
// CHECK-NEXT: 259  r_square  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "]"
// CHECK-NEXT: 260  static  borrowed   [0:63, 1)  "static"
// CHECK-NEXT: 261  const  borrowed   [0:64, 1)  "const"
// CHECK-NEXT: 262  unsigned  borrowed   [0:65, 1)  "unsigned"
// CHECK-NEXT: 263  char  borrowed   [0:66, 1)  "char"
// CHECK-NEXT: 264  identifier  borrowed   [0:67, 1)  "__kairo_abi_number"
// CHECK-NEXT: 265  l_square  borrowed   [0:68, 1)  "["
// CHECK-NEXT: 266  r_square  borrowed   [0:69, 1)  "]"
// CHECK-NEXT: 267  equal  borrowed   [0:70, 1)  "="
// CHECK-NEXT: 268  l_brace  borrowed   [0:71, 1)  "{"
// CHECK-NEXT: 269  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "0x7f"
// CHECK-NEXT: 270  comma  borrowed   [0:72, 1)  ","
// CHECK-NEXT: 271  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "0x4b"
// CHECK-NEXT: 272  comma  borrowed   [0:73, 1)  ","
// CHECK-NEXT: 273  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "0x41"
// CHECK-NEXT: 274  comma  borrowed   [0:74, 1)  ","
// CHECK-NEXT: 275  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "0x42"
// CHECK-NEXT: 276  comma  borrowed   [0:75, 1)  ","
// CHECK-NEXT: 277  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "0x49"
// CHECK-NEXT: 278  comma  borrowed   [0:76, 1)  ","
// CHECK-NEXT: 279  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "3"
// CHECK-NEXT: 280  comma  borrowed   [0:77, 1)  ","
// CHECK-NEXT: 281  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "{{[0-9]+}}"
// CHECK-NEXT: 282  comma  borrowed   [0:78, 1)  ","
// CHECK-NEXT: 283  numeric_constant  DIVERGENT  [{{[0-9]+}}:     ?, 1)  "5"
// CHECK-NEXT: 284  r_brace  borrowed   [0:79, 1)  "}"
// CHECK-NEXT: 285  semi  borrowed   [0:80, 1)  ";"

// eof anchors at ksize-1, so its offset tracks the length of THIS FILE --
// including these comments. Wildcarded on purpose: an exact value would make
// the test assert a property of its own harness rather than of codegen, and
// every edit below would break it. Length 0 is the part that matters (it can
// never be confused with a real token) along with it resolving inside the
// file at all, which _loc already ICEs on.
// CHECK-NEXT: 286  eof  borrowed   [0:{{[0-9]+}}, 0)  ""