// An exponent sign belongs to the literal only right after `e` / `E` (or `p`
// / `P` in a hex float). After the exponent's digits a `+` or `-` is an
// operator: `1e5-2` is `1e5`, `-`, `2`, so 99998.

fn main() -> i32 {
    var a = 1e5-2
    var b = 0x1p3-2
    var c = 2e1+1
    var d = 1e-2
    var e = 1E+2
    if a != 99998.0 || b != 6.0 || c != 21.0 || d != 0.01 || e != 100.0 {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only --print-tokens 2>/dev/null || true; } | %FileCheck %s --check-prefix=TOK
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
// TOK:      identifier 'a'
// TOK-NEXT: = '='
// TOK-NEXT: floating point '100000'
// TOK:      - '-'
// TOK-NEXT: integer '2'
// TOK:      identifier 'b'
// TOK-NEXT: = '='
// TOK-NEXT: floating point
// TOK:      - '-'
// TOK-NEXT: integer '2'
// TOK:      identifier 'c'
// TOK-NEXT: = '='
// TOK-NEXT: floating point '20'
// TOK:      + '+'
// TOK-NEXT: integer '1'
// TOK:      identifier 'd'
// TOK-NEXT: = '='
// TOK-NEXT: floating point
// TOK-NOT:  - '-'
// TOK:      identifier 'e'
// TOK-NEXT: = '='
// TOK-NEXT: floating point '100'
// TOK-NEXT: `- float
// TOK-NEXT: new line
