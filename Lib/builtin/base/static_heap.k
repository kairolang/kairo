/// --- The Kairo Project --------------- Lib/builtin/base/static_heap.k --- ///
///
/// StaticHeap: the heap of a program that has no operating system to ask.
///
///   \detail
///     A two-level segregated fit allocator over pools of memory. The first
///     pool is a static buffer; `add_region` and the grow hook add more.
///
///     A pool is laid out as
///
///         [Pool][Block payload][Block payload] ... [Block, size 0]
///
///     Every block starts with a header of two words: the address of the
///     block before it in the pool (null for the first) and its payload
///     size, whose bit 0 says the block is free. A free block keeps its
///     two free-list links in the first two words of its payload, so the
///     smallest payload is two words. Sizes and payload addresses are
///     multiples of GRAN (two words).
///
///     The last header of a pool has size 0 and is never free. It ends
///     every walk and every join at the pool's end; the null back link of
///     the first block ends them at the start. Blocks of different pools
///     never join.
///
///     Free blocks are kept in lists by size class: SL_COUNT classes of one
///     size each below SMALL, then SL_COUNT equal steps per power of two.
///     One bitmap says which first levels have a block, one bitmap per
///     first level says which of its classes do, so finding a block is two
///     bit scans.
///
///     Invariants the functions below keep:
///       - no two neighbouring blocks are both free (a freed block joins
///         its free neighbours before it is listed);
///       - a block's size, added to its payload address, is the next
///         header, and that header's back link is the block;
///       - a free block is on the list of its size class, and a class's bit
///         is set exactly when its list is not empty;
///       - a used block is less than HDR + GRAN bytes larger than the
///         request it serves, rounded to GRAN.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import builtin::alloc_raw::*
import builtin::base::intrinsics::*

// COMPILER-WORKAROUND(macro-in-untaken-eval-if): the size is declared in
// each branch rather than through a fallback `macro KAIRO_STATIC_HEAP!`
// under `eval if !defined!(...)`: a macro in an untaken branch still takes
// effect and would override the define's value.
eval if defined!(KAIRO_STATIC_HEAP) {
    priv eval STATIC_HEAP_BYTES: usize = KAIRO_STATIC_HEAP!
} else {
    // 16-bit code: no buffer, its statics and stack share the first 64 KiB;
    // the heap is what the memory map leaves above the image, reached in
    // unreal mode (Lib/os/include/legacy_start.cc)
    eval if defined!(__kairo_env_code16__) {
        priv eval STATIC_HEAP_BYTES: usize = 0
    } else {
        priv eval STATIC_HEAP_BYTES: usize = 65536
    }
}

priv eval WORD: usize = sizeof usize
priv eval BITS: usize = 8 * WORD

/// Sizes and payload addresses are multiples of this: 16 with 64-bit
/// pointers, 8 with 32-bit ones.
priv eval GRAN:      usize = 2 * WORD
priv eval GRAN_LOG2: usize = 2 + WORD / 4

/// Bytes of a block header, and of a pool header.
priv eval HDR: usize = 2 * WORD

priv eval SL_LOG2:  usize = 4
priv eval SL_COUNT: usize = 16

/// Payloads below SMALL have one class per size.
priv eval FL_SHIFT: usize = SL_LOG2 + GRAN_LOG2
priv eval SMALL:    usize = 1usize << FL_SHIFT

/// A payload is below 2^MAX_LOG2 bytes (2^39 with 64-bit pointers, 2^31 with
/// 32-bit ones), which bounds the first level; a larger region becomes
/// several pools.
priv eval MAX_LOG2:  usize = 23 + 2 * WORD
priv eval FL_COUNT:  usize = MAX_LOG2 - FL_SHIFT + 1
priv eval BLOCK_MAX: usize = (1usize << MAX_LOG2) - GRAN

/// A pool header, one block of the smallest payload and the end header.
priv eval POOL_MIN: usize = 3 * HDR + GRAN

priv eval FREE: usize = 1

priv struct Block {
    var prev_phys: unsafe *Block
    var size:      usize
    // only while the block is free
    var next_free: unsafe *Block
    var prev_free: unsafe *Block
}

priv struct Pool {
    var next: unsafe *Pool
    var last: unsafe *Block // the size 0 header
}

@align(16) priv static heap_mem:   [u8; STATIC_HEAP_BYTES]
priv static            heap_ready: bool                                 = false
priv static            pools:      unsafe *Pool                         = &null
priv static            fl_map:     usize                                = 0
priv static            sl_map:     [usize; FL_COUNT]
priv static            heads:      [unsafe *Block; FL_COUNT * SL_COUNT]

// The heap's grow hooks, Kairo's shape and C's. No exception crosses a call of
// one: a pointer that may unwind makes the program link the C++ exception
// runtime. A compiler that refuses `@unwind(never)` on a type takes the plain
// spelling.
eval if defined!(__kairo_unwind_fn_types__) {
    prot type GrowHook = @unwind(never) unsafe fn(usize) -> (unsafe *u8, usize)
    prot type CGrowHook = @unwind(never) unsafe fn(usize, unsafe *usize) -> unsafe *u8
} else {
    prot type GrowHook = unsafe fn(usize) -> (unsafe *u8, usize)
    prot type CGrowHook = unsafe fn(usize, unsafe *usize) -> unsafe *u8
}

priv static grow_hook: GrowHook = no_grow

priv fn no_grow(min_bytes: usize) -> (unsafe *u8, usize) {
    return (&null, 0)
}

/// The payload a request of `size` bytes gets. `size` is at most BLOCK_MAX,
/// so the rounding cannot wrap.
priv inline fn payload_for(size: usize) -> usize {
    return if size <= GRAN => GRAN else => align_up(size, GRAN)
}

priv inline fn next_phys(b: unsafe *Block) -> unsafe *Block {
    unsafe {
        return ((b as unsafe *u8) + HDR + (b->size & ~FREE)) as unsafe *Block
    }
}

priv inline fn top_bit(v: usize) -> usize {
    return BITS - 1 - __builtin_clz(v) as usize
}

/// The free list a block of `size` payload bytes is on: first level times
/// SL_COUNT, plus second level. Below FL_COUNT * SL_COUNT for every size up
/// to BLOCK_MAX.
priv inline fn class_of(size: usize) -> usize {
    if size < SMALL {
        return size >> GRAN_LOG2
    }

    var m = top_bit(size)
    return ((m - (FL_SHIFT - 1)) << SL_LOG2) + ((size >> (m - SL_LOG2)) ^ SL_COUNT)
}

priv fn list_insert(b: unsafe *Block) {
    unsafe {
        var        c  = class_of(b->size & ~FREE)
        var unsafe *h = heads[c]
        b->next_free = h
        b->prev_free = &null
        if h != &null {
            h->prev_free = b
        }

        heads[c] = b
        sl_map[c >> SL_LOG2] |= 1usize << (c & (SL_COUNT - 1))
        fl_map |= 1usize << (c >> SL_LOG2)
    }
}

/// Takes a free block off its list. Traps when a neighbour on the list does
/// not link back to it: something wrote to the block after it was freed.
priv fn list_remove(b: unsafe *Block) {
    unsafe {
        var        c  = class_of(b->size & ~FREE)
        var unsafe *n = b->next_free
        var unsafe *p = b->prev_free
        if n != &null {
            if n->prev_free != b {
                __builtin_trap()
            }

            n->prev_free = p
        }

        if p != &null {
            if p->next_free != b {
                __builtin_trap()
            }

            p->next_free = n
            return
        }

        if heads[c] != b {
            __builtin_trap()
        }

        heads[c] = n
        if n == &null {
            var fl = c >> SL_LOG2
            sl_map[fl] &= ~(1usize << (c & (SL_COUNT - 1)))
            if sl_map[fl] == 0 {
                fl_map &= ~(1usize << fl)
            }
        }
    }
}

/// Adds `n`, the block after `b` and already off its list, to `b`. `b` keeps
/// its free bit.
priv inline fn join(b: unsafe *Block, n: unsafe *Block) {
    unsafe {
        b->size += HDR + (n->size & ~FREE)
        next_phys(b)->prev_phys = b
    }
}

/// Cuts the used block `b` down to `need` payload bytes when what is left
/// can stand as a block, and frees what is left.
priv fn trim(b: unsafe *Block, need: usize) {
    unsafe {
        var rest = b->size - need
        if rest < HDR + GRAN {
            return
        }

        b->size = need
        var unsafe *r = next_phys(b)
        r->prev_phys = b
        r->size      = (rest - HDR) | FREE
        var unsafe *n = next_phys(r)
        n->prev_phys = r
        // only a resize gets here w/ a free block after, alloc cut `b` out of a free one
        if (n->size & FREE) != 0 {
            list_remove(n)
            join(r, n)
        }

        list_insert(r)
    }
}

/// A free block of at least `need` payload bytes, off its list and with its
/// free bit still set, or null.
///
/// Looks at the first block of `need`'s own class, then at the first block
/// of the nearest class whose every block is large enough. A block that
/// fits but sits behind the first of `need`'s own class is not found: that
/// is what keeps the search free of loops.
priv fn take(need: usize) -> unsafe *Block {
    unsafe {
        var        c  = class_of(need)
        var unsafe *b = heads[c]
        if b == &null || (b->size & ~FREE) < need {
            var want = need
            if need >= SMALL {
                want = need + (1usize << (top_bit(need) - SL_LOG2)) - 1
            }

            c = class_of(want)
            var fl = c >> SL_LOG2
            if fl >= FL_COUNT {
                return &null
            }

            var m = sl_map[fl] & (~0usize << (c & (SL_COUNT - 1)))
            if m == 0 {
                var f = fl_map & ((~0usize << fl) << 1)
                if f == 0 {
                    return &null
                }

                fl = __builtin_ctz(f) as usize
                m  = sl_map[fl]
                if m == 0 {
                    __builtin_trap() // the two bitmaps disagree
                }
            }

            b = heads[(fl << SL_LOG2) + __builtin_ctz(m) as usize]
            if b == &null || (b->size & ~FREE) < need {
                __builtin_trap() // a set bit over an empty or wrong list
            }
        }

        list_remove(b)
        return b
    }
}

/// Makes `[ptr, ptr + len)` one pool, or several when it is larger than a
/// block can be. False, with nothing changed, when the range is null, wraps,
/// overlaps a pool, or is too small once its ends are rounded to GRAN.
priv fn add_pool(ptr: unsafe *u8, len: usize) -> bool {
    var a = ptr as usize
    if ptr == &null || len < POOL_MIN || len > ~0usize - a {
        return false
    }

    var lo = align_up(a, GRAN)
    var hi = (a + len) & ~(GRAN - 1)
    if hi < lo || hi - lo < POOL_MIN {
        return false
    }

    unsafe {
        for var unsafe *q = pools; q != &null; q = q->next {
            if lo < (q->last as usize) + HDR && (q as usize) < hi {
                return false
            }
        }

        while hi - lo >= POOL_MIN {
            var n = hi - lo
            if n > BLOCK_MAX + 3 * HDR {
                n = BLOCK_MAX + 3 * HDR
            }

            var unsafe *pl  = lo as unsafe *Pool
            var unsafe *b   = (lo + HDR) as unsafe *Block
            var unsafe *end = (lo + n - HDR) as unsafe *Block
            pl->next       = pools
            pl->last       = end
            pools          = pl
            b->prev_phys   = &null
            b->size        = (n - 3 * HDR) | FREE
            end->prev_phys = b
            end->size      = 0
            list_insert(b)
            lo += n
        }
    }

    return true
}

priv inline fn ensure_ready() {
    @unlikely
    if !heap_ready {
        heap_ready = true
        // a static buffer too small for a pool is fine, the heap then starts
        // empty; the guard keeps `heap_mem[0]` out of a 0-byte build
        eval if STATIC_HEAP_BYTES >= POOL_MIN {
            add_pool(unsafe &heap_mem[0], STATIC_HEAP_BYTES)
        }
    }
}

/// `take` after the grow hook was asked for a region that holds `want`
/// payload bytes whatever its alignment.
@cold_path @no_inline
priv fn take_grown(want: usize) -> unsafe *Block {
    // three headers, and up to GRAN lost at each end to rounding
    var r = grow_hook(want + 3 * HDR + 2 * GRAN)
    if !add_pool(r.0, r.1) {
        return &null
    }

    return take(want)
}

/// The header of the used block whose payload is `ptr`. Traps unless the
/// header agrees with a block of `size` bytes that this heap handed out and
/// that is not free: bit 0 of the size clear, the size within what a request
/// of `size` gets, and the next header linking back.
priv inline fn block_of(ptr: unsafe *u8, size: usize) -> unsafe *Block {
    unsafe {
        if ptr == &null || ((ptr as usize) & (GRAN - 1)) != 0 || size > BLOCK_MAX {
            __builtin_trap()
        }

        var unsafe *b   = (ptr - HDR) as unsafe *Block
        var        s    = b->size
        var        need = payload_for(size)
        if (s & (GRAN - 1)) != 0 || s < need || s - need >= HDR + GRAN {
            __builtin_trap()
        }

        if next_phys(b)->prev_phys != b {
            __builtin_trap()
        }

        return b
    }
}

/// Walks every pool and every free list. Returns whether the invariants in
/// the file header hold, and the number of used blocks.
priv fn audit() -> (bool, usize) {
    var used:   usize = 0
    var free:   usize = 0
    var listed: usize = 0
    unsafe {
        for var unsafe *pl = pools; pl != &null; pl = pl->next {
            var unsafe *b                  = ((pl as usize) + HDR) as unsafe *Block
            var        prev: unsafe *Block = &null
            var        end                 = pl->last as usize
            while (b as usize) != end {
                var s = b->size & ~FREE
                if b->prev_phys != prev
                    || s < GRAN
                    || (s & (GRAN - 1)) != 0
                    || s > end - (b as usize) - HDR {
                    return (false, 0)
                }

                if (b->size & FREE) == 0 {
                    used += 1
                } else {
                    if prev != &null && (prev->size & FREE) != 0 {
                        return (false, 0)
                    }

                    free += 1
                }

                prev = b
                b    = next_phys(b)
            }

            if b->prev_phys != prev || b->size != 0 {
                return (false, 0)
            }
        }

        for var c: usize = 0; c < FL_COUNT * SL_COUNT; c++ {
            var unsafe *b                  = heads[c]
            var        prev: unsafe *Block = &null
            var        bit                 = (sl_map[c >> SL_LOG2] >> (c & (SL_COUNT - 1))) & 1
            if (b != &null) != (bit != 0) {
                return (false, 0)
            }

            while b != &null {
                listed += 1
                if listed > free
                    || (b->size & FREE) == 0
                    || class_of(b->size & ~FREE) != c
                    || b->prev_free != prev {
                    return (false, 0)
                }

                prev = b
                b    = b->next_free
            }
        }

        for var fl: usize = 0; fl < FL_COUNT; fl++ {
            if (sl_map[fl] != 0) != (((fl_map >> fl) & 1) != 0) {
                return (false, 0)
            }
        }
    }

    return (listed == free, used)
}

/// The heap of a program with no operating system: a general-purpose
/// allocator over a static buffer and any memory the program adds.
///
/// Blocks are freed in any order and a freed block joins its free neighbours
/// at once, so the space is reused. `alloc`, `free` and `resize` take a
/// bounded number of steps whatever the heap holds.
///
/// The static buffer is `-DKAIRO_STATIC_HEAP=<bytes>` large, 64 KiB by
/// default (none in 16-bit code, whose statics share the first 64 KiB with
/// its stack).
/// `add_region` adds memory the program owns (pages from the firmware, a
/// range of the memory map), and `set_grow` installs a function the heap
/// calls for more memory when a request does not fit. Memory that was added
/// is never given back.
///
/// Where the os layer supplies the runtime (UEFI, x86 with no OS) this heap
/// is the global allocator, and the start code feeds it: on UEFI a grow hook
/// over the firmware's pages, and after `exit_boot_services` the free ranges
/// of the memory map; on the BIOS targets the usable ranges of the memory
/// map the boot loader or the BIOS reports.
///
/// A block's size is rounded up to a multiple of two words and each block
/// costs two more words of bookkeeping; each region costs six words.
///
/// Failure is `&null`: the heap never calls the out-of-memory handler
/// itself.
///
/// Single-threaded and not reentrant: there is no locking, and an allocation
/// made from an interrupt handler while the interrupted code is inside the
/// heap corrupts it.
///
/// ```kairo
/// @global_allocator(StaticHeap)
/// ```
pub class StaticHeap impl FullAllocator {
    /// Returns `size` bytes aligned to `align`, or `&null` when no free block
    /// holds them and the grow hook gives no region that does.
    ///
    /// Any power-of-two `align` is honoured. A request of more than two
    /// words of alignment needs a free block of about `size + align` bytes,
    /// and what it skips to reach an aligned address stays free.
    ///
    /// \panics Traps when `align` is not a power of two.
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        if !is_pow2(align) {
            __builtin_trap()
        }

        if size > BLOCK_MAX {
            return &null
        }

        var need = payload_for(size)
        var want = need
        if align > GRAN {
            // room to move the payload up to an aligned address w/ the skipped
            // front left as a block of its own: the gap is 0 or >= HDR + GRAN,
            // and at most align + GRAN
            if align >= BLOCK_MAX || need > BLOCK_MAX - align - GRAN {
                return &null
            }

            want = need + align + GRAN
        }

        ensure_ready()
        var unsafe *b = take(want)
        if b == &null {
            b = take_grown(want)
            if b == &null {
                return &null
            }
        }

        unsafe {
            b->size &= ~FREE
            if align > GRAN {
                var p  = (b as usize) + HDR
                var at = align_up(p, align)
                if at != p && at - p < HDR + GRAN {
                    at += align
                }

                if at != p {
                    var unsafe *nb = (at - HDR) as unsafe *Block
                    nb->prev_phys            = b
                    nb->size                 = b->size - (at - p)
                    next_phys(nb)->prev_phys = nb
                    // `b` was free so the block before it is used, nothing to join
                    b->size = (at - p - HDR) | FREE
                    list_insert(b)
                    b = nb
                }
            }

            trim(b, need)
            return (b as unsafe *u8) + HDR
        }
    }

    /// Gives a block back. It joins the free blocks before and after it.
    ///
    /// \safety `ptr` must be a block this heap returned and has not freed,
    /// and `size` the size it was allocated or last resized with.
    ///
    /// \panics Traps when the block's header does not match: a block freed
    /// twice, a `size` the block was not made with, or a pointer that is not
    /// the start of a block. The check reads only the header, so a pointer
    /// from outside the heap is caught only when the bytes before it do not
    /// look like a header.
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        var unsafe *b = block_of(ptr, size)
        unsafe {
            b->size |= FREE
            var unsafe *n = next_phys(b)
            if (n->size & FREE) != 0 {
                list_remove(n)
                join(b, n)
            }

            var unsafe *p = b->prev_phys
            if p != &null && (p->size & FREE) != 0 {
                list_remove(p)
                join(p, b)
                b = p
            }

            list_insert(b)
        }
    }

    /// Resizes a block without moving it. A shrink always succeeds and
    /// frees the tail when it is large enough to be a block. A growth
    /// succeeds when the block after this one is free and large enough.
    /// Returns false, with the block untouched, otherwise.
    ///
    /// \panics Traps as `free` does when the block's header does not match.
    pub static fn resize(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> bool {
        var unsafe *b = block_of(ptr, old_size)
        if new_size > BLOCK_MAX {
            return false
        }

        var need = payload_for(new_size)
        unsafe {
            if need > b->size {
                var unsafe *n = next_phys(b)
                if (n->size & FREE) == 0 || b->size + HDR + (n->size & ~FREE) < need {
                    return false
                }

                list_remove(n)
                join(b, n)
            }

            trim(b, need)
        }

        return true
    }

    /// `resize` when it succeeds; otherwise a new block holding the first
    /// `min(old_size, new_size)` bytes, the old one freed. Returns `&null`,
    /// with the old block untouched, when no block fits.
    pub static fn realloc(ptr:      unsafe *u8,
                          old_size: usize,
                          new_size: usize,
                          align:    usize) -> unsafe *u8 {
        if StaticHeap::resize(ptr, old_size, new_size, align) {
            return ptr
        }

        return realloc_by_copy<StaticHeap>(ptr, old_size, new_size, align)
    }

    /// `alloc`, then zeroed: a reused block holds old bytes.
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        var unsafe *p = StaticHeap::alloc(size, align)
        if p != &null {
            __builtin_set_mem(p, 0, size)
        }

        return p
    }

    /// Gives the heap `len` more bytes at `ptr` to allocate from. The heap
    /// keeps them for the rest of the program.
    ///
    /// Returns false, and takes nothing, when `ptr` is null, the range
    /// overlaps memory the heap already has, or it is smaller than eight
    /// words once both ends are rounded to two words. Regions do not join:
    /// no block spans two of them, even when they touch.
    ///
    /// \safety The range must be writable memory nothing else uses.
    pub static fn add_region(ptr: unsafe *u8, len: usize) -> bool {
        ensure_ready()
        return add_pool(ptr, len)
    }

    /// Installs the function the heap calls when no free block holds a
    /// request, before the request fails.
    ///
    /// `hook(min_bytes)` returns a region `(ptr, len)` the heap may keep, as
    /// `add_region` takes it, or `(&null, 0)` when there is no more memory.
    /// A region of `min_bytes` bytes at any alignment holds the request;
    /// returning more (whole pages) saves later calls. A smaller region is
    /// kept too, and the request then fails. The hook is called once per
    /// failed search, and must not allocate from or free to this heap.
    ///
    /// ```kairo
    /// fn more(min_bytes: usize) -> (unsafe *u8, usize) {
    ///     var pages = (min_bytes + 4095) / 4096
    ///     return (firmware_pages(pages), pages * 4096)
    /// }
    ///
    /// StaticHeap::set_grow(more)
    /// ```
    pub static fn set_grow(hook: GrowHook) {
        grow_hook = hook
    }

    /// Returns the number of blocks handed out and not yet freed.
    ///
    /// Walks the whole heap; meant for tests and leak checks.
    pub static fn live_blocks() -> usize {
        return audit().1
    }

    /// Returns whether the heap's bookkeeping is consistent: every block
    /// links to its neighbours, no two free blocks touch, and the free lists
    /// hold exactly the free blocks. With `live_blocks() == 0` it follows
    /// that every region is one free block.
    ///
    /// Walks the whole heap; meant for tests and for finding a stray write.
    pub static fn check() -> bool {
        return audit().0
    }
}

// The os layer's runtime (Lib/os/include) is linked: UEFI, and x86 with no
// OS. The driver defines the macro there. System is then this heap
// (alloc_raw.k), and the runtime's C (malloc, operator new, the memory map
// it hands over) reaches it through the C names below.
eval if defined!(__KAIRO_SYSTEM_STATIC_HEAP__) {
    // where the runtime's grow hook gets more memory: (min_bytes, &len) ->
    // ptr, the tuple-free shape C can define
    priv static grow_c: CGrowHook = no_grow_c

    priv fn no_grow_c(min_bytes: usize, len: unsafe *usize) -> unsafe *u8 {
        return &null
    }

    priv fn c_grow(min_bytes: usize) -> (unsafe *u8, usize) {
        var        n: usize = 0
        var unsafe *p       = grow_c(min_bytes, unsafe &n)
        return (p, n)
    }

    // 16-bit code's threads share this heap as their only one: each C name
    // holds the heap's lock (Lib/rt/heap_lock.h, which the os layer's
    // nolibc_rt.c defines there). Elsewhere these are mimalloc's page
    // source, and its prim layer holds the lock around them.
    eval if defined!(__kairo_env_code16__) {
        ffi "c" {
            fn kairo_rt_heap_take()
            fn kairo_rt_heap_give()
        }

        priv inline fn c_lock() {
            unsafe kairo_rt_heap_take()
        }

        priv inline fn c_unlock() {
            unsafe kairo_rt_heap_give()
        }
    } else {
        priv inline fn c_lock() { }

        priv inline fn c_unlock() { }
    }

    ffi "c" fn kairo_static_heap_alloc(size: usize, align: usize) -> unsafe *u8 {
        c_lock()
        var unsafe *p = StaticHeap::alloc(size, align)
        c_unlock()
        return p
    }

    ffi "c" fn kairo_static_heap_alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        c_lock()
        var unsafe *p = StaticHeap::alloc_zeroed(size, align)
        c_unlock()
        return p
    }

    ffi "c" fn kairo_static_heap_free(ptr: unsafe *u8, size: usize, align: usize) {
        c_lock()
        StaticHeap::free(ptr, size, align)
        c_unlock()
    }

    ffi "c" fn kairo_static_heap_resize(ptr:      unsafe *u8,
                                        old_size: usize,
                                        new_size: usize,
                                        align:    usize) -> bool {
        c_lock()
        const ok = StaticHeap::resize(ptr, old_size, new_size, align)
        c_unlock()
        return ok
    }

    ffi "c" fn kairo_static_heap_realloc(ptr:      unsafe *u8,
                                         old_size: usize,
                                         new_size: usize,
                                         align:    usize) -> unsafe *u8 {
        c_lock()
        var unsafe *p = StaticHeap::realloc(ptr, old_size, new_size, align)
        c_unlock()
        return p
    }

    ffi "c" fn kairo_static_heap_add_region(ptr: unsafe *u8, len: usize) -> bool {
        return StaticHeap::add_region(ptr, len)
    }

    // set_grow for C: `hook(min_bytes, &len)` returns the region and stores
    // its length, or returns null
    ffi "c" fn kairo_static_heap_set_grow(hook: CGrowHook) {
        grow_c = hook
        StaticHeap::set_grow(c_grow)
    }
}
