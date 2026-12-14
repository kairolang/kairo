// A step of a pointer whose pointee is zero-sized moves it by 0 and still
// evaluates its operand once, in the order written: known zero-sized and
// decided per instance alike.

struct Marker { }

var calls: i32 = 0
fn n() -> usize {
    calls += 1
    return 3
}

fn <T> stepped(p: unsafe *T) -> unsafe *T {
    unsafe {
        var q = p + n()
        q = q - n()
        var r = n() + q
        q += n()
        ++q
        q++
        return &q[n()]
    }
}

fn main() -> i32 {
    var m = Marker {}
    unsafe {
        var p = &m as unsafe *Marker
        var q = p + n()
        q = q - n()
        q += n()
        ++q
        q--
        var e = &q[n()]
        if calls != 4 || (q as usize) != (p as usize) || (e as usize) != (p as usize) {
            return 1
        }
    }

    calls = 0
    var pm = unsafe (&m as unsafe *Marker)
    if stepped<Marker>(pm) != pm || calls != 5 {
        return 2
    }

    var xs: [u32; 64]
    calls = 0
    var b = unsafe (&xs[0] as unsafe *u32)
    if stepped<u32>(b) != unsafe (b + 8) || calls != 5 {
        return 3
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
