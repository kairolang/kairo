// An eval constructor assigns a string field: the derived move `op =` of
// string runs in a constant expression, so it is `constexpr` and rebuilds
// through a helper in namespace std (C++ before 2c takes no placement `new` in
// a constant expression outside one).

pub class Tag {
    pub var name: string
    pub var id: i32
    eval fn Tag(self, name: string, id: i32) {
        self.name = name
        self.id = id
    }
}

eval T = Tag("kairo", 7)

fn main() -> i32 {
    return (T.name.size() + T.id as usize) as i32     // 5 + 7 == 12
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR:      constexpr string & operator =( ::builtin::string::string && o) noexcept {
// IR:      construct_at(this, static_cast<string &&>(o));

// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 12
