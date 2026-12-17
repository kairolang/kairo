// A nullable place proven non-null reads as its value where an array's
// extent is written: the length of a declared type, the count of `[x; n]`
// and the length in `sizeof` / `alignof` over an array type. The proof is a
// check (`if n? {`), a guard that leaves (`if not n? { return }`) or a
// condition that holds it (`n? and n > 2`). Not proven, the extent keeps
// its integer error: one SC407E per position in each `bad_*`, none per `ok_*`.

fn get() -> usize? {
    return 5
}

fn ok_declared(n: usize?) -> usize {
    if n? {
        var a: [i32; n] = [0; n]
        return a.size()
    }

    return 0
}

fn ok_repeat(n: usize?) -> usize {
    if n? {
        var b = [0; n]
        return b.size()
    }

    return 0
}

fn ok_sizeof() -> usize {
    var n? = get()
    if n? {
        return sizeof [i32; n] + alignof [i32; n]
    }

    return 0
}

fn ok_guard() -> usize {
    var n? = get()
    if not n? {
        return 0
    }

    var a: [u8; n] = [0; n]
    var b          = [1; n]
    return a.size() + b.size() + sizeof [u16; n]
}

fn ok_condition(n: usize?) -> usize {
    if n? and n > 2 {
        var a = [0; n]
        return a.size() + sizeof [u8; n]
    }

    return 0
}

fn bad_declared(n: usize?) -> usize {
    var a: [i32; n] = [0; n]
    return 0
}

fn bad_repeat(n: usize?) -> usize {
    var b = [0; n]
    return 0
}

fn bad_sizeof(n: usize?) -> usize {
    return sizeof [i32; n] + alignof [i32; n]
}

fn bad_after_if(n: usize?) -> usize {
    if n? {
        return 1
    }

    var b = [0; n]
    return 0
}

fn bad_reassigned(n: usize?, m: usize?) -> usize {
    var k? = n
    if not k? {
        return 0
    }

    k = m
    return sizeof [i32; k]
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
// DIAG: narrow_array_extent.k:60:18: error [SC407E]: an array length must be an integer; this is 'usize?'
// DIAG: narrow_array_extent.k:60:27: error [SC407E]: the count of '[x; n]' must be an integer; this is 'usize?'
// DIAG: narrow_array_extent.k:65:17: error [SC407E]: the count of '[x; n]' must be an integer; this is 'usize?'
// DIAG: narrow_array_extent.k:70:25: error [SC407E]: an array length must be an integer; this is 'usize?'
// DIAG: narrow_array_extent.k:70:44: error [SC407E]: an array length must be an integer; this is 'usize?'
// DIAG: narrow_array_extent.k:78:17: error [SC407E]: the count of '[x; n]' must be an integer; this is 'usize?'
// DIAG: narrow_array_extent.k:89:25: error [SC407E]: an array length must be an integer; this is 'usize?'
