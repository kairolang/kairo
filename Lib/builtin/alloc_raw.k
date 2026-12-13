/// --- The Kairo Project ---------------------- Lib/builtin/alloc_raw.k --- ///
///
/// The allocator model's byte layer: the allocator interfaces, the
/// OOM hook, the global allocator (Global, System), the per-thread
/// scope stack, the guard that pushes and pops it, and
/// the current-allocator family alloc_raw / free_raw / resize_raw.
///
///   \detail
///     Split out of base/alloc.k so a builtin type can own memory: it
///     imports neither the builtin root nor string, so string.k (which the
///     root imports) can allocate through it without an import cycle.
///     alloc.k `pub import`s it, so std::mem and every user of
///     builtin::base::alloc see the same API as before. The contracts are
///     alloc.k's (see its header). Nothing here may use a string literal,
///     `T?` or another lang item the root declares; so an `assert` here has
///     no message (its message is typed `string`) and says why in a
///     comment, which the crash text quotes with the condition.
///
///     At the builtin root, not in base/: a program's objects mirror the
///     module tree, and code that links builtin/*.o by hand (the lit tests,
///     kcc users) then gets it beside string.o, which needs it.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "rt/alloc.h"

import builtin::base::intrinsics::*

// --- interfaces -------------------------------------------------------------

/// Everything a type must have to be used as an allocator: `alloc` and `free`, both static.
///
/// Failure is `&null`; an allocator never aborts or panics (the OOM policy belongs to the front
/// end). See `base/alloc.k` for the full contract.
pub interface Allocator {
    /// Returns `size` bytes aligned to `align`, or `&null` on failure.
    ///
    /// ### Parameters
    /// - `size`: Nonzero; the front end never forwards a zero-size request.
    /// - `align`: A power of two.
    static fn alloc(size: usize, align: usize) -> unsafe *u8
    /// Gives a block back.
    ///
    /// \safety `ptr` must be a non-null block this allocator returned, and `size` and `align` must
    /// be
    /// the values it was allocated (or last successfully resized) with.
    static fn free(ptr: unsafe *u8, size: usize, align: usize)
}

/// An allocator that can grow or shrink a block without moving it.
pub interface Resizer derives Allocator {
    /// Resizes the block in place. Returns false, with the block untouched, when it cannot.
    static fn resize(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> bool
}

/// An allocator that can grow or shrink a block, moving it if it has to.
pub interface Reallocator derives Allocator {
    /// Resizes the block, moving it if needed, and returns the new pointer. Returns `&null`, with
    /// the
    /// original block untouched, on failure.
    static fn realloc(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> unsafe *u8
}

/// An allocator that gets zeroed memory for free (fresh pages, `calloc`).
pub interface ZeroAllocator derives Allocator {
    /// Like `alloc`, but every returned byte is zero. Returns `&null` on failure.
    static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8
}

/// An allocator usable with `@set_scoped_allocator`.
///
/// `enter()` returns a token that `leave()` takes back, and `range()` is the address range every
/// block it hands out lies in while the scope is open. No two open scopes may have overlapping
/// ranges.
pub interface ScopedAllocator derives Allocator {
    /// Called when a scope opens; returns a token that is passed back to `leave`.
    static fn enter() -> usize
    /// Called when the scope closes, with the token `enter` returned.
    static fn leave(mark: usize)
    /// Returns the half-open address range `[lo, hi)` that all of this allocator's blocks lie in.
    static fn range() -> (unsafe *u8, unsafe *u8)
}

/// An allocator with every capability: `Allocator` plus resize, realloc and zeroed allocation.
///
/// What the front end and `@set_global_allocator` take until `eval if` can test a capability per
/// instantiation; then the front end will take `Allocator` and fall back where one is missing.
pub interface FullAllocator derives Resizer + Reallocator + ZeroAllocator { }

/// A `FullAllocator` that is also a `ScopedAllocator`: what `@set_scoped_allocator` takes on a function or block.
pub interface ScopedFullAllocator derives ScopedAllocator + FullAllocator { }

// --- helpers ----------------------------------------------------------------

/// Returns true when `v` is a power of two (zero is not).
pub inline fn is_pow2(v: usize) -> bool {
    return v != 0 && (v & (v - 1)) == 0
}

/// Rounds `v` up to the next multiple of `align`.
///
/// ### Parameters
/// - `align`: A power of two.
pub inline fn align_up(v: usize, align: usize) -> usize {
    return (v + align - 1) & ~(align - 1)
}

/// Returns a non-null, aligned pointer that owns nothing: what a zero-size request gets.
///
/// \safety Never dereference or free the result.
pub inline fn dangling(align: usize) -> unsafe *u8 {
    unsafe {
        return align as unsafe *u8
    }
}


/// A `realloc` for an allocator with no faster path: allocates, copies, frees the old block.
///
/// Returns `&null`, with the original block untouched, when the new allocation fails.
///
/// \safety `ptr` must be a block `A` allocated with `old_size` and `align`.
pub fn <A impl Allocator> realloc_by_copy(ptr:      unsafe *u8,
                                          old_size: usize,
                                          new_size: usize,
                                          align:    usize) -> unsafe *u8 {
    var unsafe *n = A::alloc(new_size, align)
    if n == &null {
        return &null
    }

    __builtin_copy(n, ptr, if old_size < new_size => old_size else => new_size)
    A::free(ptr, old_size, align)
    return n
}

// --- out of memory ----------------------------------------------------------

static oom_handler: fn(usize, usize) -> ! = default_oom

/// The message as bytes, not a string literal: this file sits below the
/// string lang item (string.k allocates through it), so it cannot name one.
static OOM_MSG: [u8; 20] = [ // "kairo: out of memory"
    107, 97,  105, 114, 111, 58, 32,  111,
    117, 116, 32,  111, 102, 32, 109, 101,
    109, 111, 114, 121,
]

fn default_oom(size: usize, align: usize) -> ! {
    __builtin_crash(&OOM_MSG[0], 20, 134)
}

/// Replaces what `create` does when the allocator returns `&null` and the program's
/// `@oom_handler`, if it has one, did not ask for another try.
///
/// The handler never returns. The default writes `kairo: out of memory` to stderr and exits with
/// code 134. The handler is process-wide, not per thread, and the call is not synchronized.
pub fn set_oom_handler(h: fn(usize, usize) -> !) {
    oom_handler = h
}

// The program's `@oom_handler` function, under the C name the compiler
// defines it as. Declared only in a program one of whose files writes the
// attribute: the driver then defines the macro for every file it compiles.
eval if defined!(__KAIRO_OOM_HANDLER_SET__) {
    ffi "c" {
        fn kairo_oom_handler(size: usize, align: usize) -> bool
    }
}

/// Runs the out-of-memory path for a failed allocation of `size` bytes at `align`, and returns
/// only when the allocation is to be tried again.
///
/// The program's `@oom_handler` runs first. When it returns `true` this returns, and the caller
/// allocates again; it calls this again if that fails too. When it returns `false`, or the
/// program has none, the handler `set_oom_handler` installed runs (the default crashes with
/// `kairo: out of memory`), which never returns.
///
/// With no `@oom_handler` nothing can ask for another try, so this is `-> !`: LLVM then folds a
/// caller's null test and may remove an allocation nothing reads. Every retry loop calls this
/// last in its body, so neither form leaves code after a call that never returns.
eval if defined!(__KAIRO_OOM_HANDLER_SET__) {
    @cold_path @no_inline
    pub fn oom_retry(size: usize, align: usize) {
        if kairo_oom_handler(size, align) {
            return
        }

        oom_handler(size, align)
    }
} else {
    @cold_path @no_inline
    pub fn oom_retry(size: usize, align: usize) -> ! {
        oom_handler(size, align)
    }
}

/// Runs the out-of-memory path for a failed allocation of `size` bytes at `align`; never
/// returns. A caller that can allocate again uses `oom_retry`: here the program's `@oom_handler`
/// runs and its answer is not read, since nothing is tried again, and the handler
/// `set_oom_handler` installed follows.
pub fn oom(size: usize, align: usize) -> ! {
    eval if defined!(__KAIRO_OOM_HANDLER_SET__) {
        kairo_oom_handler(size, align)
    }

    oom_handler(size, align)
}

// --- the global allocator ---------------------------------------------------

/// The program's global allocator: the kairo_global_* symbols
/// (rt/global_alloc.h), which the runtime defines weakly as System and the
/// file that writes @set_global_allocator(A) defines strongly as A. Chosen
/// when the program links, so no file has to know which one it gets. A
/// freestanding target defines the symbols itself, or uses the *_in family
/// with an allocator of its own.
///
/// Without LTO the symbols cost a call and System's alignment test per
/// allocation, so they are used only when some file in the program sets an
/// allocator: the driver then defines __KAIRO_GLOBAL_ALLOCATOR_SET__ for every
/// file it compiles (the old spelling, without the trailing __, is read too
/// through 0.3.x). Otherwise Global is System itself, inlined into every caller.
eval if !defined!(__KAIRO_GLOBAL_ALLOCATOR_SET__) && !defined!(__KAIRO_GLOBAL_ALLOCATOR_SET) {
    /// The program's global allocator.
    ///
    /// Chosen when the program links: the `kairo_global_*` symbols are defined weakly as `System`,
    /// and
    /// the file that writes `@set_global_allocator(A)` defines them strongly as `A`. Without LTO
    /// those
    /// symbols cost a call per allocation, so they are used only when some file sets an allocator
    /// (the driver then defines `__KAIRO_GLOBAL_ALLOCATOR_SET__`); otherwise `Global` is `System`
    /// itself, inlined into every caller. A freestanding target defines the symbols itself, or uses
    /// the `*_in` family with an allocator of its own.
    pub type Global = System
} else {
    /// The program's global allocator, forwarding to the `kairo_global_*` symbols; see the alias
    /// above.
    pub class Global impl FullAllocator {
        static inline fn alloc(size: usize, align: usize) -> unsafe *u8 {
            return kairo_global_alloc(size, align)
        }

        static inline fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
            return kairo_global_alloc_zeroed(size, align)
        }

        static inline fn free(ptr: unsafe *u8, size: usize, align: usize) {
            kairo_global_free(ptr, size, align)
        }

        static inline fn resize(ptr:      unsafe *u8,
                                old_size: usize,
                                new_size: usize,
                                align:    usize) -> bool {
            return kairo_global_resize(ptr, old_size, new_size, align)
        }

        static inline fn realloc(ptr:      unsafe *u8,
                                 old_size: usize,
                                 new_size: usize,
                                 align:    usize) -> unsafe *u8 {
            return kairo_global_realloc(ptr, old_size, new_size, align)
        }
    }
}

// --- scoped allocation: runtime dispatch ------------------------------------
// A function cannot be emitted once per caller's allocator, so the active
// scoped allocator is runtime state: a per-thread stack of frames. Allocation
// goes to the top frame; freeing goes to the frame whose range holds the
// address, so a block from the global heap freed inside a scope still goes
// back to the global heap.
//
// The frames live in per-thread chunks of SCOPE_CHUNK: the first is in
// thread-local storage (rt/alloc.h), the rest are allocated the first time a thread nests
// that deep and kept for reuse. Each frame also carries the bounding box of
// every range open at or below it, so a free of a block that no open scope
// owns -- the common case inside deeply nested libraries -- is decided by the
// top frame alone at any depth. Only a block from a scope below the top is
// looked up, by a scan of each chunk's packed range arrays.

/// Frames per chunk.
eval SCOPE_CHUNK: usize = 16

/// Bytes rt/alloc.h reserves per thread for the first chunk
/// (KAIRO_RT_SCOPE_FIRST_BYTES there; keep the two equal).
eval SCOPE_FIRST_BYTES: usize = 1536

/// One active scope: the allocator's static functions as pointers, the range
/// snapshot taken when it opened, and the bounding box of it and every scope
/// below it. 64 bytes on a 64-bit target: one cache line.
pub struct ScopeFrame {
    var alloc:   unsafe fn(usize, usize) -> unsafe *u8
    var free:    unsafe fn(unsafe *u8, usize, usize)
    var resize:  unsafe fn(unsafe *u8, usize, usize, usize) -> bool
    var realloc: unsafe fn(unsafe *u8, usize, usize, usize) -> unsafe *u8
    var lo:      unsafe *u8
    var hi:      unsafe *u8
    var agg_lo:  unsafe *u8
    var agg_hi:  unsafe *u8
}

/// SCOPE_CHUNK frames, plus their ranges packed for the scan: lo[i + 1] and
/// span[i + 1] = hi - lo for frames[i], so a hit is one subtract and one
/// unsigned compare. Slot 0 is a sentinel (lo 0, span MAX) that every address
/// hits, which ends the scan of a chunk without a bounds check.
pub struct ScopeChunk {
    var frames: [ScopeFrame; 16]
    var lo:     [usize; 17]
    var span:   [usize; 17]
    var base:   usize              // depth of frames[0]
    var prev:   unsafe *ScopeChunk
    var next:   unsafe *ScopeChunk
}

// The stack is per thread. Hosted targets have thread-local storage, and so
// does a target whose os layer supplies the runtime (UEFI, x86 with no OS:
// Lib/os/include/thread_rt.c sets the thread register of every thread),
// except 16-bit code; a target with neither runs one thread.
//
// The optimiser reads three facts off scope_top (Compiler/Optimize/LLVM/
// AllocSplit.k), which every edit here keeps: only scope_push and scope_pop
// store to it; its address is used for nothing but a load or a store; and no
// allocator entry point (System's, Global's, the kairo_global_* symbols)
// returns with a scope opened or closed. With those it joins the no-scope
// arm of an allocation to the no-scope arm of its free.
eval if defined!(__linux__) || defined!(_WIN32) || defined!(__APPLE__)
     || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__OpenBSD__)
     || defined!(__ANDROID__) || defined!(__wasi__) || defined!(__EMSCRIPTEN__)
     || (defined!(__KAIRO_SYSTEM_STATIC_HEAP__) && !defined!(__kairo_env_code16__)) {
    thread scope_top:   unsafe *ScopeFrame = &null
    thread scope_depth: usize              = 0
    thread scope_chunk: unsafe *ScopeChunk = &null
} else {
    static scope_top:   unsafe *ScopeFrame = &null
    static scope_depth: usize              = 0
    static scope_chunk: unsafe *ScopeChunk = &null
}

/// The next chunk after c, allocated the first time this thread nests this
/// deep. Kept after the scopes close, so nesting there again costs nothing.
@cold_path @no_inline
fn scope_grow(c: unsafe *ScopeChunk) -> unsafe *ScopeChunk {
    unsafe {
        var unsafe *n = c->next
        if n == &null {
            var m: unsafe *u8 = &null
            while true {
                m = System::alloc(sizeof ScopeChunk, alignof ScopeChunk)
                @likely
                if m != &null {
                    break
                }

                oom_retry(sizeof ScopeChunk, alignof ScopeChunk)
            }

            n          = m as unsafe *ScopeChunk
            n->base    = c->base + SCOPE_CHUNK
            n->lo[0]   = 0
            n->span[0] = ~0usize
            n->prev    = c
            n->next    = &null
            c->next    = n
        }

        return n
    }
}

/// The open scope below the top whose range holds ptr, or &null: a scan of
/// the packed ranges, newest first, one subtract and one compare per frame.
@cold_path @no_inline
fn owner_scan(ptr: unsafe *u8) -> unsafe *ScopeFrame {
    // One cursor over lo[]: span[k] sits a fixed distance after lo[k], and the
    // frame index is computed only on a hit.
    var        a: usize = 0
    var unsafe *c       = scope_chunk
    var        n: usize = 0
    unsafe {
        a = ptr as usize
        n = scope_depth - c->base
        while true {
            var unsafe *lo0 = &c->lo[0] as unsafe *usize
            var unsafe *q   = lo0 + n
            while a - *q >= *(q + 17) {
                q = q - 1
            }

            var k = ((q as usize) - (lo0 as usize)) / sizeof usize
            if k != 0 {
                return unsafe &c->frames[k - 1]
            }

            c = c->prev
            if c == &null {
                return &null
            }

            n = SCOPE_CHUNK
        }
    }
}

/// The innermost open scope whose range holds ptr; &null means the global
/// heap. The top frame answers both common cases: its own block, and a block
/// outside every open range.
inline fn owner_of(ptr: unsafe *u8) -> unsafe *ScopeFrame {
    var unsafe *f = scope_top
    if f == &null {
        return &null
    }

    unsafe {
        if ptr >= f->lo && ptr < f->hi {
            return f
        }

        if ptr < f->agg_lo || ptr >= f->agg_hi {
            return &null
        }
    }

    return owner_scan(ptr)
}

/// True when [lo, hi) overlaps no open scope's range, except the same
/// allocator nested in itself (same range, same free): a block there goes to
/// the innermost frame, which frees it through the same allocator.
@cold_path @no_inline
fn range_is_free(lo:   unsafe *u8,
                 hi:   unsafe *u8,
                 free: unsafe fn(unsafe *u8, usize, usize)) -> bool {
    var unsafe *c       = scope_chunk
    var        n: usize = 0
    unsafe {
        n = scope_depth - c->base
    }

    while c != &null {
        unsafe {
            while n > 0 {
                n -= 1
                var unsafe *f   = unsafe &c->frames[n]
                var        same = f->lo == lo && f->hi == hi && f->free == free
                if !same && lo < f->hi && f->lo < hi {
                    return false
                }
            }

            c = c->prev
        }

        n = SCOPE_CHUNK
    }

    return true
}

/// Pushes a frame; returns its depth, which scope_pop takes back.
/// prot: base/alloc.k's arena guard is its one caller outside this file.
prot inline fn scope_push(alloc:   unsafe fn(usize, usize) -> unsafe *u8,
                          free:    unsafe fn(unsafe *u8, usize, usize),
                          resize:  unsafe fn(unsafe *u8, usize, usize, usize) -> bool,
                          realloc: unsafe fn(unsafe *u8, usize, usize, usize) -> unsafe *u8,
                          lo:      unsafe *u8,
                          hi:      unsafe *u8) -> usize {
    var        d             = scope_depth
    var unsafe *top          = scope_top
    var unsafe *c            = scope_chunk
    var        i:      usize = 0
    var unsafe *agg_lo       = lo
    var unsafe *agg_hi       = hi
    unsafe {
        if top == &null {
            // The first chunk's storage is in rt/alloc.h (see there for why).
            assert sizeof ScopeChunk <= SCOPE_FIRST_BYTES // ScopeChunk outgrew its first-chunk storage
            c           = kairo_rt_scope_first() as unsafe *ScopeChunk
            scope_chunk = c
            c->lo[0]    = 0
            c->span[0]  = ~0usize
        } else {
            // O(1) when the new range lies outside everything open; the scan
            // only runs when it falls inside the bounding box.
            if lo < top->agg_hi && top->agg_lo < hi {
                assert range_is_free(lo, hi, free) // a scoped allocator's range overlaps an open scope's
            }

            if top->agg_lo < agg_lo {
                agg_lo = top->agg_lo
            }

            if top->agg_hi > agg_hi {
                agg_hi = top->agg_hi
            }

            i = d - c->base
            @unlikely
            if i == SCOPE_CHUNK {
                c           = scope_grow(c)
                scope_chunk = c
                i           = 0
            }
        }

        var unsafe *f = unsafe &c->frames[i]
        f->alloc       = alloc
        f->free        = free
        f->resize      = resize
        f->realloc     = realloc
        f->lo          = lo
        f->hi          = hi
        f->agg_lo      = agg_lo
        f->agg_hi      = agg_hi
        c->lo[i + 1]   = lo as usize
        c->span[i + 1] = (hi as usize) - (lo as usize)
        scope_top      = f
    }

    scope_depth = d + 1
    return d
}

/// Pops the frame scope_push returned d for. Scopes close in reverse order.
prot inline fn scope_pop(d: usize) {
    assert scope_depth == d + 1 // allocator scopes must close in reverse order
    scope_depth = d
    if d == 0 {
        scope_top = &null
        return
    }

    unsafe {
        var unsafe *c = scope_chunk
        var        i  = d - c->base
        if i == 0 {
            c           = c->prev
            scope_chunk = c
            i           = SCOPE_CHUNK
        }

        scope_top = unsafe &c->frames[i - 1]
    }
}

/// What every supported malloc guarantees: 8 on 32-bit, 16 on 64-bit.
eval MAX_ALIGN: usize = 2 * sizeof usize

/// mimalloc's small-object limit, 128 words (rt/alloc.h kairo_rt_small_max).
eval SMALL_MAX: usize = 128 * sizeof usize

// --- scoped allocation: the guard -------------------------------------------
// What `@set_scoped_allocator` opens on a function or a block. Here, beside
// the stack it drives, because every program already has this file: the
// builtin root re-exports the guard (no import, as the other __builtin_
// intrinsics) without adding a file, and without alloc.k's thread globals
// for the class form, which a dlopen'd library has no static TLS room for.

/// Opens a scoped allocator for the rest of the enclosing block: every allocation through the
/// non-`_in` family (`create`, `alloc_raw`, containers), in this function and everything it calls
/// on this thread, comes from `A` until the guard is destroyed.
///
/// Movable: the frame lives in the thread's scope stack, not in the guard. Scopes must close in
/// reverse order of opening, and a block freed inside a scope goes back to whichever allocator's
/// range holds it, so a global-heap block freed inside a scope still reaches the global heap.
pub class <A impl ScopedFullAllocator> __builtin_set_scoped_allocator {
    priv var mark:   usize
    priv var depth:  usize
    priv var active: bool

    /// Opens the scope: calls `A::enter()` and pushes a frame holding `A`'s functions and range.
    ///
    /// \panics Crashes when `A::range()` overlaps the range of an open scope.
    pub inline fn __builtin_set_scoped_allocator(self) {
        self.mark = A::enter()
        var r = A::range()
        self.depth = scope_push(
            A::alloc,
            A::free,
            A::resize,
            A::realloc,
            r.0,
            r.1,
        )

        self.active = true
    }

    /// Move-only (a @move constructor makes the class non-copyable). The
    /// scope stays open; other no longer closes it.
    @move
    pub fn __builtin_set_scoped_allocator(self, other: Self) {
        self.mark    = other.mark
        self.depth   = other.depth
        self.active  = other.active
        other.active = false
    }

    /// Idempotent. Scopes close in reverse order of opening.
    fn op finally(self) {
        if !self.active {
            return
        }

        self.active = false
        scope_pop(self.depth)
        A::leave(self.mark)
    }
}

// --- the current-allocator family -------------------------------------------

/// Allocates `size` bytes from the allocator in effect: the innermost open allocator scope, else
/// `Global`. Returns `&null` on failure.
///
/// A zero `size` returns `dangling(align)`. Pair the block with `free_raw`.
///
/// ### Parameters
/// - `align`: A power of two (asserted).
///   \safety The result is uninitialized memory; free it with `free_raw` using the same `size` and
///   `align`.
pub inline fn alloc_raw(size: usize, align: usize) -> unsafe *u8 {
    assert is_pow2(align) // alignment must be a power of two
    var unsafe *f = scope_top
    @likely
    if f == &null {
        // One test turns away both a zero size and a large one, and tells
        // System's inlined entry that the size is in its small range, so
        // the small path is a compare and a call. The two calls are the
        // same call to an allocator that does not tell sizes apart.
        @likely
        if size - 1 < SMALL_MAX {
            return Global::alloc(size, align)
        }

        if size == 0 {
            return dangling(align)
        }

        return Global::alloc(size, align)
    }

    if size == 0 {
        return dangling(align)
    }

    unsafe {
        return f->alloc(size, align)
    }
}

/// What an allocation that does not report failure does after `alloc_raw` returned `&null`:
/// runs the out-of-memory path (`oom_retry`) and allocates again, for as long as the program's
/// `@oom_handler` asks. Returns the block; never `&null`. Inline so that a program with no
/// handler sees the `-> !` call and its null test folds; the loop stays out of line.
pub inline fn alloc_raw_after_oom(size: usize, align: usize) -> unsafe *u8 {
    oom_retry(size, align)
    eval if defined!(__KAIRO_OOM_HANDLER_SET__) {
        return alloc_raw_retry(size, align)
    }
}

/// `alloc_raw_after_oom`'s loop, after the first `oom_retry`.
@cold_path @no_inline
pub fn alloc_raw_retry(size: usize, align: usize) -> unsafe *u8 {
    while true {
        var unsafe *p = alloc_raw(size, align)
        if p != &null {
            return p
        }

        oom_retry(size, align)
    }
}

/// What a block that must grow does after `resize_raw` returned `&null`: runs the out-of-memory
/// path (`oom_retry`) and resizes again, for as long as the program's `@oom_handler` asks.
/// Returns the (possibly new) pointer; never `&null`. Inline as `alloc_raw_after_oom` is.
///
/// \safety As `resize_raw`; `new_size` is not 0.
pub inline fn resize_raw_after_oom(ptr:      unsafe *u8,
                                   old_size: usize,
                                   new_size: usize,
                                   align:    usize) -> unsafe *u8 {
    oom_retry(new_size, align)
    eval if defined!(__KAIRO_OOM_HANDLER_SET__) {
        return resize_raw_retry(ptr, old_size, new_size, align)
    }
}

/// `resize_raw_after_oom`'s loop, after the first `oom_retry`.
///
/// \safety As `resize_raw`; `new_size` is not 0.
@cold_path @no_inline
pub fn resize_raw_retry(ptr:      unsafe *u8,
                        old_size: usize,
                        new_size: usize,
                        align:    usize) -> unsafe *u8 {
    while true {
        var unsafe *p = resize_raw(ptr, old_size, new_size, align)
        if p != &null {
            return p
        }

        oom_retry(new_size, align)
    }
}

/// Gives a block back to whichever allocator it came from: the open scope whose range holds it,
/// else `Global`.
///
/// With no scope open this is one thread-local load, one test of the size and a call into
/// `Global::free`. A zero `size` is a no-op.
///
/// \safety `ptr` must come from `alloc_raw` / `resize_raw` (or `dangling` for size 0), with the
/// `size` and `align` it was last allocated with.
pub inline fn free_raw(ptr: unsafe *u8, size: usize, align: usize) {
    @likely
    if scope_top == &null {
        // As in alloc_raw: one test for "not zero and small".
        @likely
        if size - 1 < SMALL_MAX {
            Global::free(ptr, size, align)
            return
        }

        if size != 0 {
            Global::free(ptr, size, align)
        }

        return
    }

    if size == 0 {
        return
    }

    free_scoped(ptr, size, align)
}

/// free_raw's slow path: a scope is open, so find the block's owner.
@cold_path @no_inline
fn free_scoped(ptr: unsafe *u8, size: usize, align: usize) {
    var unsafe *f = scope_top
    unsafe {
        if ptr >= f->lo && ptr < f->hi {
            f->free(ptr, size, align)
            return
        }

        if ptr < f->agg_lo || ptr >= f->agg_hi {
            Global::free(ptr, size, align)
            return
        }
    }

    free_below(ptr, size, align)
}

/// free_scoped's slowest path: the block is inside the bounding box but not
/// the top frame's, so scan the frames below.
@cold_path @no_inline
fn free_below(ptr: unsafe *u8, size: usize, align: usize) {
    var unsafe *f = owner_scan(ptr)
    if f == &null {
        Global::free(ptr, size, align)
        return
    }

    unsafe {
        f->free(ptr, size, align)
    }
}

/// Resizes a block with the allocator it came from: in place if that allocator can, else moved.
/// Returns the (possibly new) pointer, or `&null` with the block untouched on failure.
///
/// A `new_size` of 0 frees the block and returns `dangling(align)`; an `old_size` of 0 is an
/// `alloc_raw`.
///
/// \safety `ptr` must come from `alloc_raw` / `resize_raw` with `old_size` and `align`.
pub fn resize_raw(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> unsafe *u8 {
    if new_size == 0 {
        free_raw(ptr, old_size, align)
        return dangling(align)
    }

    if old_size == 0 {
        return alloc_raw(new_size, align)
    }

    var f: unsafe *ScopeFrame = &null
    if scope_top != &null {
        f = owner_of(ptr)
    }

    if f == &null {
        if Global::resize(ptr, old_size, new_size, align) {
            return ptr
        }

        return Global::realloc(ptr, old_size, new_size, align)
    }

    unsafe {
        if f->resize(ptr, old_size, new_size, align) {
            return ptr
        }

        return f->realloc(ptr, old_size, new_size, align)
    }
}

// --- the container family ---------------------------------------------------
// What the builtin containers allocate through. Every size is nonzero and
// every alignment a power of two by construction, so these skip alloc_raw's
// checks; a container frees with free_raw. With no scope open each is one
// thread-local load and a test in
// front of the inlined Global call; with one open, an out-of-line call. A
// container's block stays with the allocator that made it: growing or
// replacing a block goes to its owner (owner_of), not to the scope in effect.

/// `alloc_raw` for a nonzero `size` and a power-of-two `align`.
prot inline fn alloc_nz_raw(size: usize, align: usize) -> unsafe *u8 {
    var unsafe *f = scope_top
    @likely
    if f == &null {
        return Global::alloc(size, align)
    }

    unsafe {
        return f->alloc(size, align)
    }
}

/// `alloc_nz_raw` with every byte zero. A scoped allocator has no zeroed
/// entry point in its frame, so the scope path clears the block itself.
prot inline fn alloc_zeroed_raw(size: usize, align: usize) -> unsafe *u8 {
    @likely
    if scope_top == &null {
        return Global::alloc_zeroed(size, align)
    }

    return alloc_zeroed_scoped(size, align)
}

@cold_path @no_inline
fn alloc_zeroed_scoped(size: usize, align: usize) -> unsafe *u8 {
    var unsafe *f            = scope_top
    var        p: unsafe *u8 = &null
    unsafe {
        p = f->alloc(size, align)
    }

    if p != &null {
        __builtin_set_mem(p, 0 as byte, size)
    }

    return p
}

/// Allocates `size` bytes (nonzero) from the allocator that owns the live
/// block `like`: what a container uses for the block that replaces `like`,
/// so the container keeps its allocator when it grows inside another scope.
prot inline fn alloc_like_raw(like: unsafe *u8, size: usize, align: usize) -> unsafe *u8 {
    @likely
    if scope_top == &null {
        return Global::alloc(size, align)
    }

    return alloc_like_scoped(like, size, align)
}

@cold_path @no_inline
fn alloc_like_scoped(like: unsafe *u8, size: usize, align: usize) -> unsafe *u8 {
    var unsafe *f = owner_of(like)
    if f == &null {
        return Global::alloc(size, align)
    }

    unsafe {
        return f->alloc(size, align)
    }
}

/// Resizes a block in place with the allocator that owns it; false, with the
/// block untouched, when that allocator cannot. Both sizes are nonzero.
prot inline fn resize_in_place_raw(ptr:      unsafe *u8,
                                   old_size: usize,
                                   new_size: usize,
                                   align:    usize) -> bool {
    @likely
    if scope_top == &null {
        return Global::resize(ptr, old_size, new_size, align)
    }

    return resize_in_place_scoped(ptr, old_size, new_size, align)
}

@cold_path @no_inline
fn resize_in_place_scoped(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> bool {
    var unsafe *f = owner_of(ptr)
    if f == &null {
        return Global::resize(ptr, old_size, new_size, align)
    }

    unsafe {
        return f->resize(ptr, old_size, new_size, align)
    }
}

/// Resizes a block with the allocator that owns it, moving it if it must;
/// `&null`, with the block untouched, on failure. Both sizes are nonzero.
prot inline fn realloc_raw(ptr:      unsafe *u8,
                           old_size: usize,
                           new_size: usize,
                           align:    usize) -> unsafe *u8 {
    @likely
    if scope_top == &null {
        return Global::realloc(ptr, old_size, new_size, align)
    }

    return realloc_scoped(ptr, old_size, new_size, align)
}

@cold_path @no_inline
fn realloc_scoped(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> unsafe *u8 {
    var unsafe *f = owner_of(ptr)
    if f == &null {
        return Global::realloc(ptr, old_size, new_size, align)
    }

    unsafe {
        return f->realloc(ptr, old_size, new_size, align)
    }
}

// --- System: the default global allocator -----------------------------------
// mimalloc (rt/mimalloc.c), on every target but 16-bit code. On ELF and wasm
// targets it is also the C heap, so C, C++ and Kairo share one heap, except
// for Linux's large blocks (rt/heap.h); see rt/mimalloc.c for Windows and
// Apple. Where the os layer supplies the runtime (UEFI, x86 with no OS) its
// pages come from StaticHeap and the os layer's malloc is mimalloc's. Size and alignment are usually
// constants here, so the small-object paths below fold to one direct call
// each.

eval if defined!(__KAIRO_SYSTEM_STATIC_HEAP__) && defined!(__kairo_env_code16__) {
    // static_heap.k defines these when the macro is set: StaticHeap's
    // functions by C name, since that file imports this one
    ffi "c" {
        fn kairo_static_heap_alloc(size: usize, align: usize) -> unsafe *u8
        fn kairo_static_heap_alloc_zeroed(size: usize, align: usize) -> unsafe *u8
        fn kairo_static_heap_free(ptr: unsafe *u8, size: usize, align: usize)
        fn kairo_static_heap_resize(ptr:      unsafe *u8,
                                    old_size: usize,
                                    new_size: usize,
                                    align:    usize) -> bool
        fn kairo_static_heap_realloc(ptr:      unsafe *u8,
                                     old_size: usize,
                                     new_size: usize,
                                     align:    usize) -> unsafe *u8
    }

    /// The default global allocator of 16-bit code, whose os layer supplies the runtime:
    /// `StaticHeap`, which grows from what the BIOS's memory map hands over. C and C++ code
    /// allocates from the same heap.
    pub class System impl FullAllocator {
        static inline fn alloc(size: usize, align: usize) -> unsafe *u8 {
            return kairo_static_heap_alloc(size, align)
        }

        static inline fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
            return kairo_static_heap_alloc_zeroed(size, align)
        }

        static inline fn free(ptr: unsafe *u8, size: usize, align: usize) {
            kairo_static_heap_free(ptr, size, align)
        }

        static inline fn resize(ptr:      unsafe *u8,
                                old_size: usize,
                                new_size: usize,
                                align:    usize) -> bool {
            return kairo_static_heap_resize(ptr, old_size, new_size, align)
        }

        static inline fn realloc(ptr:      unsafe *u8,
                                 old_size: usize,
                                 new_size: usize,
                                 align:    usize) -> unsafe *u8 {
            return kairo_static_heap_realloc(ptr, old_size, new_size, align)
        }
    }
} else {
    /// The default global allocator: mimalloc (`rt/mimalloc.c`), and on Linux a mapping of its own for
    /// each block of at least 128 KiB (`rt/heap.h`), grown with mremap.
    ///
    /// On ELF and wasm targets mimalloc is also the C heap, so C, C++ and Kairo share one heap; a large
    /// block is the exception: C must not free one. Alignments up to 2 * `sizeof usize` use the plain
    /// malloc paths; larger ones use the aligned entry points.
    pub class System impl FullAllocator {
        /// Allocates from mimalloc.
        static inline fn alloc(size: usize, align: usize) -> unsafe *u8 {
            @likely
            if align <= MAX_ALIGN {
                return kairo_rt_malloc(size)
            }

            return kairo_rt_aligned_alloc(size, align)
        }

        /// Allocates zeroed memory from mimalloc.
        static inline fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
            @likely
            if align <= MAX_ALIGN {
                return kairo_rt_calloc(size)
            }

            return kairo_rt_aligned_calloc(size, align)
        }

        /// Frees to mimalloc.
        static inline fn free(ptr: unsafe *u8, size: usize, align: usize) {
            @likely
            if align <= MAX_ALIGN {
                kairo_rt_free(ptr, size)
                return
            }

            kairo_rt_aligned_free(ptr, size, align)
        }

        /// Grows in place within mimalloc's block (or, on Linux, a large
        /// block's mapping); a shrink keeps the block, except where the block
        /// would change path (rt/heap.h, rt/alloc.h), which only realloc can do.
        static inline fn resize(ptr:      unsafe *u8,
                                old_size: usize,
                                new_size: usize,
                                align:    usize) -> bool {
            return kairo_rt_heap_resize(ptr, old_size, new_size, align)
        }

        /// Reallocates through the runtime heap, moving the block if it has to.
        static fn realloc(ptr:      unsafe *u8,
                          old_size: usize,
                          new_size: usize,
                          align:    usize) -> unsafe *u8 {
            return kairo_rt_heap_realloc(ptr, old_size, new_size, align)
        }
    }
}
