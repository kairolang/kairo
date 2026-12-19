// A function under @allocator passes an f-string that spills
// past the inline storage to a `const string` parameter. The view's buffer
// is made after the scope opens and dies before it closes, so its block
// goes back to the scoped allocator: the global allocator's free sees no
// block of the scoped arena. The exit code counts such stray frees.
import builtin::base::alloc::*

static stray: i32 = 0
static buf:   [u8; 65536]
static bused: usize = 0

fn in_bump(p: unsafe *u8) -> bool {
    unsafe {
        var lo = &buf[0] as unsafe *u8
        return p >= lo && p < lo + 65536
    }
}

class G {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { return System::alloc(size, align) }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        if in_bump(ptr) {
            stray += 1
            return
        }
        System::free(ptr, size, align)
    }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return realloc_by_copy<G>(ptr, o, n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return System::alloc_zeroed(size, align) }
}

@global_allocator(G)

class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { var p = align_up(bused, align); bused = p + size; unsafe { return (&buf[0] as unsafe *u8) + p } }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return n <= o }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return realloc_by_copy<Bump>(ptr, o, n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Bump::alloc(size, align) }
    pub static fn enter() -> usize { return bused }
    pub static fn leave(m: usize) { bused = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { unsafe { return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 65536) } }
}

fn take(const s: string) -> usize { return s.size() }

@allocator(Bump)
fn scoped(const text: string) -> usize {
    return take(f"{text}|{text}")
}

fn main() -> i32 {
    var text = "0123456789012345678901234567890123456789012345678901234567890123456789"
    var n = scoped(text)
    return stray + (if n == 141 => 0 else => 10)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
