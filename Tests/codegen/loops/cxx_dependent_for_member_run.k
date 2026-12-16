// A loop over a C++ container whose type only an instance knows
// (`unordered_map<K, V>` from a generic call or local): the element's
// members, and a value kept from one, are the instance's, as the element is.

ffi "c++" import "unordered_map"
ffi "c++" import "vector"

fn <K impl Default, V impl Default> make() -> cxx::std::unordered_map<K, V> {
    var out = cxx::std::unordered_map<K, V>()
    out.insert(cxx::std::pair<K, V>(K::make_default(), V::make_default()))
    return out
}

fn <K impl Default, V impl Default> over_call() -> i64 {
    var n: i64 = 0
    for p in make<K, V>() {
        n += p.second as i64 + 1
    }

    return n
}

fn <K impl Default, V impl Default> over_local() -> i64 {
    var n: i64 = 0
    var m      = make<K, V>()
    for p in m {
        n += p.first as i64 + p.second as i64 + 1
    }

    return n
}

fn <K, V> nested(v: cxx::std::vector<cxx::std::pair<K, cxx::std::pair<K, V>>>) -> i64 {
    var n: i64 = 0
    for p in v {
        for q in v {
            n += p.second.first as i64 * q.second.second as i64
        }

        n += p.first as i64
    }

    return n
}

fn <K, V impl Default> kept(v: cxx::std::vector<cxx::std::pair<K, V>>) -> i64 {
    var n: i64 = 0
    for p in v {
        var s = p.second
        n += s as i64
    }

    for *p in v {
        p->second = V::make_default()
    }

    for p in v {
        n += p.second as i64
    }

    return n
}

fn main() -> i32 {
    if over_call<i32, i32>() != 1 || over_call<i64, u8>() != 1 {
        return 1
    }

    if over_local<i32, i64>() != 1 {
        return 2
    }

    var v = cxx::std::vector<cxx::std::pair<i32, i64>>()
    v.push_back(cxx::std::pair<i32, i64>(1, 20))
    v.push_back(cxx::std::pair<i32, i64>(2, 30))
    if kept<i32, i64>(v) != 50 {
        return 3
    }

    var w = cxx::std::vector<cxx::std::pair<i32, cxx::std::pair<i32, i64>>>()
    w.push_back(
        cxx::std::pair<i32, cxx::std::pair<i32, i64>>(
            7,
            cxx::std::pair<i32, i64>(2, 5),
        ),
    )

    if nested<i32, i64>(w) != 17 {
        return 4
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d > %t.out 2>&1
// RUN: %FileCheck %s --check-prefix=DIAG --input-file=%t.out --allow-empty
// DIAG-NOT: {{error|I011W}}
// RUN: %t.exe
