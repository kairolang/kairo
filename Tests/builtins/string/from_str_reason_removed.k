// FromString's second requirement is `try_from_string`; a conformer that writes
// only `from_str_reason` in its place does not meet the interface.

// CHECK: error [{{[A-Z0-9]+}}]: {{.*}}try_from_string

struct Old {
    var v: u32
}

extend Old impl FromString {
    static fn from_string(const s: string) -> Old? = Old { v: 0 }

    static fn from_str_reason(const s: string, @inout err: ParseError) -> Old? = Old { v: 0 }
}

fn main() -> i32 {
    const o = "0".try_parse<Old>()
    return o.v as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
