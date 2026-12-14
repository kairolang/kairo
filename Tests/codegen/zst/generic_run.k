// A field typed by a generic parameter holds no byte in an instance where
// the argument is zero-sized, and its full size everywhere else; the field
// reads and writes through the instance as any other field. A record
// holding a zero-sized instance, and an instance of such a record, follow.

struct Marker {}
struct <K, V> Entry { var key: K; var val: V }
struct <T> Inner { var t: T }
struct Holder { var i: Inner<Marker>; var x: u8 }
struct <T> Outer { var e: Entry<T, Marker>; var n: u32 }

fn <K, V> key_of(e: *Entry<K, V>) -> K { return e->key }
fn <K, V> set_key(e: *Entry<K, V>, k: K) { e->key = k }

fn main() -> i32 {
    if sizeof Entry<u64, Marker> != 8 { return 1 }
    if sizeof Entry<u64, void> != 8 { return 2 }
    if sizeof Entry<u64, u32> != 16 { return 3 }
    if sizeof Entry<Marker, Marker> != 0 { return 4 }
    if sizeof Holder != 1 { return 5 }
    if sizeof Outer<u64> != 16 { return 6 }

    var e = Entry<u64, Marker> { key: 7, val: Marker {} }
    set_key(&e, 9)
    if e.key != 9 || key_of(&e) != 9 { return 7 }

    var o = Outer<u64> { e: Entry<u64, Marker> { key: 5, val: Marker {} }, n: 2 }
    o.e.key += 1
    if o.e.key != 6 || o.n != 2 { return 8 }

    var f = Entry<u64, u32> { key: 3, val: 4 }
    if f.val != 4 { return 9 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
