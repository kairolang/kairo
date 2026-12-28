// A thread's exit frees what its allocator scopes made the scope stack
// allocate, on the os layer's scheduler too (no RUN line: the thread run
// tests of this directory and of Tests/os/uefi build it). Each thread leaves
// a block out of a closed scope and nests past the stack's first chunk, then
// does both again from the destructor of a thread_local, which runs after the
// thread's function and before the release.
import builtin::base::alloc::*
import sys::error::*
import sys::osthread

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
}

// what grows when a thread leaves storage behind: the live blocks of
// mimalloc's heap, and in 16-bit code, whose StaticHeap cannot be walked, how
// far up a large block has to go
eval if defined!(__kairo_env_code16__) {
    fn heap_used() -> usize {
        unsafe {
            var unsafe *p = @alloc(size: 262144, align: 8)
            const      at = p as usize
            @free(size: 262144, align: 8) p
            return at
        }
    }

    eval SLACK: usize = 65536
} else {
    ffi "c++" import "heap_blocks.h"

    fn heap_used() -> usize {
        return heap_blocks()
    }

    eval SLACK: usize = 20
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

static arena: [u8; 256]
static made:  usize
static freed: usize

class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        made += 1
        unsafe {
            return &arena[0] as unsafe *u8
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        freed += 1
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return &null
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Bump::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            var unsafe *lo = &arena[0] as unsafe *u8
            return (lo, lo + 256)
        }
    }
}

// the blocks are never written: what is counted is the stack's own storage
@allocator(Bump)
fn nest(n: i32) -> usize {
    if n > 1 {
        return nest(n - 1)
    }

    return @alloc(size: 16, align: 8) as usize
}

class Late {
    pub var armed: bool = false

    fn Late(self) { }

    @copy
    fn Late(self, const other: Self) = delete

    fn op finally(self) {
        if self.armed {
            nest(40)
        }
    }
}

thread late: Late = Late()

static ran: usize

fn work(arg: unsafe *void) {
    late.armed = true
    nest(40)
    ran += 1
}

fn run(n: usize) panic {
    for var i: usize = 0; i < n; ++i {
        var t = unsafe osthread::create(work, &null, osthread::Options {})
        osthread::join(t)
    }
}

fn report() panic {
    run(10)
    const warm = heap_used()
    run(500)
    const end = heap_used()
    say(
        f"scope threads: {ran} ran, {made} blocks made, bounded {end < warm + SLACK}",
    )

    say(f"scope threads: heap {warm}, then {end}")
    say("threads: done")
}

fn main() -> i32 {
    try {
        report()
    } catch e: OutOfMemory {
        say("scope threads: out of memory")
    } catch e {
        say("scope threads: no thread")
    }

    return 0
}
