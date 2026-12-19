// size(), data() and is_empty() are the string methods an eval context may
// call (they read a literal's length and bytes). Any other run-time method
// of string is still refused as a run-time function is (SC189E).
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

eval fn readers(s: string) -> usize {
    var n = s.size()
    if s.is_empty() {
        return 0
    }

    return n + s.data()[0] as usize
}

eval fn ascii(s: string) -> bool {
    // CHECK: eval_string_reader.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC189E]: an eval context can call only 'eval' functions; 'is_ascii' is a function that is not 'eval'
    return s.is_ascii()
}

eval fn boundary(s: string) -> bool {
    // CHECK: eval_string_reader.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC189E]: an eval context can call only 'eval' functions; 'is_char_boundary' is a function that is not 'eval'
    return s.is_char_boundary(1)
}

// the readers stay callable from run time
fn main() -> i32 {
    var s = "ab"
    if s.is_empty() {
        return 1
    }

    return (s.size() + (s.data()[0] as usize)) as i32
}
