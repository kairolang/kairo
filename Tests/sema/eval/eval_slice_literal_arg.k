// A list literal typed as a slice, a byte string and an array viewed as a
// slice are built by the library's Slice constructor, and C++ cannot run that
// in a constant expression yet. Passing one to an `eval fn`, from run-time
// code or from another eval context, is SC116E at the argument, not the
// backend's error about the library's constructor. A fixed array parameter
// is the compile-time form.

eval fn first(s: [i32;]) -> i32 {
    return s[0]
}

eval fn head(s: [const u8;]) -> u8 {
    return s[0]
}

eval fn view(s: [const i32;]) -> i32 {
    return s[0]
}

eval fn nested() -> i32 {
    return first([4, 5])
}

eval ARR: [i32; 3] = [1, 2, 3]

fn main() -> i32 {
    var a = first([1, 2, 3])
    var b = head(b"abc")
    var c = view(ARR)
    return a + b as i32 + c
}

eval fn nested_array() -> i32 {
    return view(ARR)
}

eval fn nested_bytes() -> u8 {
    return head(b"xy")
}

// --- lit wiring ---
// RUN: { %kairo %s -c -o %t.o 2>&1 || true; } | %FileCheck %s --implicit-check-not="CL001E" --implicit-check-not="error ["
// CHECK: eval_slice_literal_arg.k:21:{{[0-9]+}}: error [SC116E]: a slice in an eval context is not yet supported: write a fixed array
// CHECK: eval_slice_literal_arg.k:27:{{[0-9]+}}: error [SC116E]: a slice in an eval context is not yet supported: write a fixed array
// CHECK: eval_slice_literal_arg.k:28:{{[0-9]+}}: error [SC116E]: a byte string in an eval context is not yet supported
// CHECK: eval_slice_literal_arg.k:29:{{[0-9]+}}: error [SC116E]: an array passed as a slice in an eval context is not yet supported: take it as a fixed array
// CHECK: eval_slice_literal_arg.k:34:{{[0-9]+}}: error [SC116E]: an array passed as a slice in an eval context is not yet supported: take it as a fixed array
// CHECK: eval_slice_literal_arg.k:38:{{[0-9]+}}: error [SC116E]: a byte string in an eval context is not yet supported
