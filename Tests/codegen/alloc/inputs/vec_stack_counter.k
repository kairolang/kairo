// Counting global allocator for vec_stack_counts_run.k: it sets the global
// allocator in its own file, so the test file only declares the entry
// points and keeps its vectors' frees as calls. Every call is counted, per
// case (reset) and since reset_totals; free counts and frees nothing.

import std::io::println

@align(64) static arena:    [u8; 65536]
static            top:      usize       = 0
static            allocs:   i32         = 0
static            frees:    i32         = 0
static            total_a:  i32         = 0
static            total_f:  i32         = 0
static            resizes:  i32         = 0
static            reallocs: i32         = 0

pub class Counting {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        allocs += 1
        total_a += 1
        var base = unsafe &arena[0] as usize
        var at   = (base + top + align - 1) & ~(align - 1)
        if at - base + size > 65536 {
            return &null
        }

        top = at - base + size
        return unsafe &arena[at - base]
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        var unsafe *p = Counting::alloc(size, align)
        if p != &null {
            unsafe {
                __builtin_set_mem(p, 0 as byte, size)
            }
        }

        return p
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        frees += 1
        total_f += 1
    }

    pub static fn resize(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> bool {
        resizes += 1
        return false
    }

    pub static fn realloc(ptr:      unsafe *u8,
                          old_size: usize,
                          new_size: usize,
                          align:    usize) -> unsafe *u8 {
        reallocs += 1
        var unsafe *p = Counting::alloc(new_size, align)
        allocs -= 1
        total_a -= 1
        if p == &null {
            return &null
        }

        unsafe {
            __builtin_copy(
                p,
                ptr as unsafe *const u8,
                if old_size < new_size => old_size else => new_size,
            )
        }

        return p
    }
}

@set_global_allocator(Counting)

pub fn reset() {
    allocs   = 0
    frees    = 0
    resizes  = 0
    reallocs = 0
}

pub fn reset_totals() {
    total_a = 0
    total_f = 0
}

/// The counts since reset, read before the text is built (building it
/// allocates).
pub fn counts() -> string {
    var a = allocs
    var f = frees
    var z = resizes
    var m = reallocs
    return f"allocs {a} frees {f} resizes {z} reallocs {m}"
}

pub fn totals() -> string {
    var a = total_a
    var f = total_f
    return f"allocs {a} frees {f}"
}
