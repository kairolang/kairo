// An eval constructor that assigns a string field makes string's derived move
// `op =` constexpr, and it rebuilds the object through a helper the compiler
// writes itself: a target with no C++ library has no <memory>, so the
// program compiles there as it does on a hosted one.

pub class Tag {
    pub var name: string
    pub var id:   i32
    eval fn Tag(self, name: string, id: i32) {
        self.name = name
        self.id   = id
    }
}

eval T = Tag("kairo", 7)

fn main() -> i32 {
    return (T.name.size() + T.id as usize) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target=x86_64-unknown-none-elf -c -o %t.d/bare.o
// RUN: { %kairo %s --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR:      constexpr string & operator =( ::builtin::string::string && o) noexcept {
// IR:      ::std::__kairo_cx_construct_at(this, static_cast<string &&>(o));
// IR-NOT:  ::std::construct_at
