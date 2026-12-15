// A C++ parameter written through a private or protected alias of its class
// (`key_arg_t<K>`, `key_t`) takes its argument as any other does. On Darwin
// size_t is `unsigned long` and u64 `unsigned long long`, so a `usize` there
// is passed as the parameter's own C++ type: an alias the call may not name
// is spelled as the type it stands for.

ffi "c++" import "./inputs/hidden_alias_param.h"

fn all_usize(m: *KeyMap<usize, u32>, p: usize) -> bool {
    var q = p
    return m->by_template_alias(p)
        && m->by_alias(p)
        && m->by_alias_ref(p)
        && m->by_open_alias(p)
        && m->by_pointer_alias(unsafe &q)
}

fn all_u64(m: *KeyMap<u64, u32>, p: u64) -> bool {
    var q = p
    return m->by_template_alias(p)
        && m->by_alias(p)
        && m->by_alias_ref(p)
        && m->by_open_alias(p)
        && m->by_pointer_alias(unsafe &q)
}

fn main() -> i32 {
    var m = KeyMap<usize, u32>()
    var n = KeyMap<u64, u32>()
    m.put(3, 4)
    n.put(3, 4)
    if !all_usize(&m, 3) {
        return 1
    }

    if !all_u64(&n, 3) {
        return 2
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
