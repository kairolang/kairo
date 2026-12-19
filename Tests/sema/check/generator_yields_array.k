// A generator hands its element out as a function returns its value, so an
// array element is refused at the written yield type (SC044E).
fn fixed() -> yield [i32; 2] {
    yield [1, 2]
}

fn nested() -> yield [[i32; 2]; 2] {
    yield [[1, 2], [3, 4]]
}

fn runtime(n: usize) -> yield [i32; n] {
    loop { }
}

fn <T> generic(a: T) -> yield [T; 2] {
    yield [a, a]
}

fn main() -> i32 {
    for var r in fixed() { }
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="CL001E"
// CHECK: generator_yields_array.k:3:{{[0-9]+}}: error [SC044E]: 'fixed' yields an array; an array is not yielded by value, yield '[T]' or a record that holds the array
// CHECK: generator_yields_array.k:7:{{[0-9]+}}: error [SC044E]: 'nested' yields an array; an array is not yielded by value, yield '[T]' or a record that holds the array
// CHECK: generator_yields_array.k:11:{{[0-9]+}}: error [SC044E]: 'runtime' yields an array; an array is not yielded by value, yield '[T]' or a record that holds the array
// CHECK: generator_yields_array.k:15:{{[0-9]+}}: error [SC044E]: 'generic' yields an array; an array is not yielded by value, yield '[T]' or a record that holds the array
