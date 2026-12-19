// string::data() reads its bytes through a pointer cast between two Kairo
// types that C++ spells as one. It is written `static_cast`: a
// reinterpret_cast, even an identity one, is never a constant expression, and
// an eval fn indexes the pointer.

eval fn first(s: string) -> u8 { return s.data()[0] }

eval C = first("kairo")

fn main() -> i32 {
    return C as i32                                // 'k' == 107
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR:      static_cast<const unsigned char *>(this->p.ro.__value())
// IR:      static_cast<const unsigned char *>(this->raw())

// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 107
