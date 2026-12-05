// An eval local is evaluated where its function is defined, so the eval fn
// its initializer calls is defined first even when it is written below:
// from an eval fn, from a generic eval fn, through a generic eval fn written
// below, and from a run-time fn. Each value is distinct, so a wrong one
// changes the exit code.

eval fn plain() -> i64 {
    eval K = three()
    return K
}

eval fn <T> generic() -> i64 {
    eval K = five()
    return K
}

eval fn via_generic() -> i64 {
    eval K = seven<i64>()
    return K
}

fn runtime() -> i64 {
    eval K = eleven()
    return K
}

eval fn three() -> i64 {
    return 3
}

eval fn five() -> i64 {
    return 5
}

eval fn <T> seven() -> i64 {
    return 7
}

eval fn eleven() -> i64 {
    return 11
}

fn main() -> i32 {
    eval A = plain()
    eval B = generic<i32>()
    eval C = via_generic()
    return (A + B * 10 + C * 20 + runtime() * 2) as i32
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 215
