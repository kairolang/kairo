// A string literal's bytes as EmitIR writes them: a literal in which a byte
// that is not printable ASCII is an octal escape of three digits, so a quote,
// a backslash, a control byte, an escape followed by a digit (`\x07` then
// `9`) and `??=` / `??/` all reach the program unchanged. The string is
// built from that array, its byte count and its character count
import std::io

fn main() -> i32 {
    var a = "quote\" back\\ tab\t nl\n cr\r nul-ish\x01 del\x7f"
    var b = "\x079 then digits \x1b[0m ??= ??/ trigraph-like"
    var c = "café 世界 high\xff\xfe"
    io::println(a)
    io::println(b)
    io::println(c)
    return (a.size() + b.size() + c.size()) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-DAG: 39, "quote\" back\\ tab\011 nl\012 cr\015 nul-ish\001 del\177"
// CXX-DAG: 41, "\0079 then digits \033[0m ??= ??/ trigraph-like"
// CXX-DAG: 14, "caf\303\251 \344\270\226\347\225\214 high\303\277\303\276"

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out; test $? -eq 101
