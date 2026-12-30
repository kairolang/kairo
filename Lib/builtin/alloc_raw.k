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

/// An allocator usable with `@allocator`.
///
/// `enter()` returns a token that `leave()` takes back, and `range()` is the address range every
/// block it hands out lies in while the scope is open. No two open scopes may have overlapping
/// ranges.
///
/// A block can outlive the scope that made it: it is still grown and freed through this
/// allocator's functions, on the thread that made it. So the allocator outlives its scope: its
/// functions stay callable, and the range stays its own (never handed to another allocator), for
/// as long as such a block can still be freed.
///
/// Once no block still out is used, grown or freed again, the allocator may give its memory back,
/// and the heap may reuse it. A block there that came from another thread, from C or C++ code, or
/// from `in: Global` is freed the way it was made, not with a plain `@free` or `@destroy` on this
/// thread.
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
/// What the front end and `@global_allocator` take until `eval if` can test a capability per
/// instantiation; then the front end will take `Allocator` and fall back where one is missing.
pub interface FullAllocator derives Resizer + Reallocator + ZeroAllocator { }

/// A `FullAllocator` that is also a `ScopedAllocator`: what `@allocator` takes on a function or block.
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
static const OOM_MSG: [u8; 20] = [ // "kairo: out of memory"
    107, 97,  105, 114, 111, 58, 32,  111,
    117, 116, 32,  111, 102, 32, 109, 101,
    109, 111, 114, 121,
]

fn default_oom(size: usize, align: usize) -> ! {
    __builtin_crash(&OOM_MSG[0], 20, 134)
}

/// Replaces what `create` does when the allocator returns `&null` and the program's
/// `@handler(oom)`, if it has one, did not ask for another try.
///
/// The handler never returns. The default writes `kairo: out of memory` to stderr and exits with
/// code 134. The handler is process-wide, not per thread, and the call is not synchronized.
pub fn set_oom_handler(h: fn(usize, usize) -> !) {
    oom_handler = h
}

// The program's `@handler(oom)` function, under the C name the compiler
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
/// The program's `@handler(oom)` runs first. When it returns `true` this returns, and the caller
/// allocates again; it calls this again if that fails too. When it returns `false`, or the
/// program has none, the handler `set_oom_handler` installed runs (the default crashes with
/// `kairo: out of memory`), which never returns.
///
/// With no `@handler(oom)` nothing can ask for another try, so this is `-> !`: LLVM then folds a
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
/// returns. A caller that can allocate again uses `oom_retry`: here the program's `@handler(oom)`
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
/// file that writes @global_allocator(A) defines strongly as A. Chosen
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
    /// the file that writes `@global_allocator(A)` defines them strongly as `A`. Without LTO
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
// Which allocator a block belongs to, at every point:
//   - made with no scope open (on a thread with no retired frame): Global's,
//     for its whole life, whatever opens later
//   - made in a scope: that scope's allocator while the scope is open, and
//     after it closes too: a frame that closes with blocks still out (its
//     live count is not 0) is retired, i.e. its routing stays on this
//     thread's stack, and the block is grown and freed through it
//   - nested: a callee with no attribute allocates from the innermost open
//     scope, which owns the block as above; a block of a closed inner scope
//     freed while an outer one is open still finds the inner allocator
//   - a scope that opens over the same allocator and a range covering a
//     retired one takes it over (count included); any other scope that opens
//     over a retired range, or a global block made or freed over one, ends
//     that retired range: by the ScopedAllocator contract nothing of the old
//     allocator is live there
//   - the class form (an object's arena) never retires: its blocks are
//     reached only inside the object's own scopes, and its arena closes with
//     the object
//   - freed on another thread: that thread's stack decides, so a block of a
//     closed scope reaches its allocator only on the thread that made it (or
//     one with a scope over the same allocator open); elsewhere it goes to
//     Global, as any scoped block always did
//   - the allocator object gone: not detectable here; the ScopedAllocator
//     contract makes the allocator outlive every block it can still be asked
//     to free
// A thread that never opens a scope never reaches any of this: its
// scope_top stays null and every call takes the inlined global path.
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

/// Bytes rt/alloc.h reserves per thread for the first chunk and the dead frame
/// behind it (KAIRO_RT_SCOPE_FIRST_BYTES there; keep the two equal).
eval SCOPE_FIRST_BYTES: usize = 1536

// What a scope calls through. No exception crosses these calls: a pointer that
// may unwind makes the program link the C++ exception runtime. A compiler that
// refuses `@unwind(never)` on a type takes the plain spelling.
eval if defined!(__kairo_unwind_fn_types__) {
    prot type ScopeAllocFn = @unwind(never) unsafe fn(usize, usize) -> unsafe *u8
    prot type ScopeFreeFn = @unwind(never) unsafe fn(unsafe *u8, usize, usize)
    prot type ScopeResizeFn = @unwind(never) unsafe fn(unsafe *u8, usize, usize, usize) -> bool
    prot type ScopeReallocFn = @unwind(never) unsafe fn(unsafe *u8, usize, usize, usize) -> unsafe *u8
    prot type ScopeOwnerFn = @unwind(never) unsafe fn(unsafe *u8) -> unsafe *ScopeFrame
    prot type ScopeAllocLikeFn = @unwind(never) unsafe fn(unsafe *u8, usize, usize) -> unsafe *u8

    prot inline fn held_alloc(f: unsafe fn(usize, usize) -> unsafe *u8) -> ScopeAllocFn {
        return unsafe (f as ScopeAllocFn)
    }

    prot inline fn held_free(f: unsafe fn(unsafe *u8, usize, usize)) -> ScopeFreeFn {
        return unsafe (f as ScopeFreeFn)
    }

    prot inline fn held_resize(f: unsafe fn(unsafe *u8, usize, usize, usize) -> bool) -> ScopeResizeFn {
        return unsafe (f as ScopeResizeFn)
    }

    prot inline fn held_realloc(f: unsafe fn(unsafe *u8, usize, usize, usize) -> unsafe *u8) -> ScopeReallocFn {
        return unsafe (f as ScopeReallocFn)
    }
} else {
    prot type ScopeAllocFn = unsafe fn(usize, usize) -> unsafe *u8
    prot type ScopeFreeFn = unsafe fn(unsafe *u8, usize, usize)
    prot type ScopeResizeFn = unsafe fn(unsafe *u8, usize, usize, usize) -> bool
    prot type ScopeReallocFn = unsafe fn(unsafe *u8, usize, usize, usize) -> unsafe *u8
    prot type ScopeOwnerFn = unsafe fn(unsafe *u8) -> unsafe *ScopeFrame
    prot type ScopeAllocLikeFn = unsafe fn(unsafe *u8, usize, usize) -> unsafe *u8

    prot inline fn held_alloc(f: unsafe fn(usize, usize) -> unsafe *u8) -> ScopeAllocFn {
        return f
    }

    prot inline fn held_free(f: unsafe fn(unsafe *u8, usize, usize)) -> ScopeFreeFn {
        return f
    }

    prot inline fn held_resize(f: unsafe fn(unsafe *u8, usize, usize, usize) -> bool) -> ScopeResizeFn {
        return f
    }

    prot inline fn held_realloc(f: unsafe fn(unsafe *u8, usize, usize, usize) -> unsafe *u8) -> ScopeReallocFn {
        return f
    }
}

/// One active scope: the allocator's static functions as pointers, the range
/// snapshot taken when it opened, the bounding box of it, every scope below it
/// and every retired range, and how many of its blocks are out. 72 bytes on a
/// 64-bit target. A retired frame keeps the same shape.
prot struct ScopeFrame {
    var alloc:   ScopeAllocFn
    var free:    ScopeFreeFn
    var resize:  ScopeResizeFn
    var realloc: ScopeReallocFn
    var lo:      unsafe *u8
    var hi:      unsafe *u8
    var agg_lo:  unsafe *u8
    var agg_hi:  unsafe *u8
    // blocks this frame's allocator handed out (scope_counted_alloc) minus
    // frees routed to it: signed, since a block made with the `in:` form and
    // freed here only counts down
    var live: isize
}

/// SCOPE_CHUNK frames, plus their ranges packed for the scan: lo[i + 1] and
/// span[i + 1] = hi - lo for frames[i], so a hit is one subtract and one
/// unsigned compare. Slot 0 is a sentinel (lo 0, span MAX) that every address
/// hits, which ends the scan of a chunk without a bounds check.
prot struct ScopeChunk {
    var frames: [ScopeFrame; 16]
    var lo:     [usize; 17]
    var span:   [usize; 17]
    var base:   usize              // depth of frames[0]
    var prev:   unsafe *ScopeChunk
    var next:   unsafe *ScopeChunk
    var ops:    unsafe *ScopeOps   // always &SCOPE_OPS
}

/// What the out-of-line scope arms (free_scoped and the like) run: everything
/// that looks a block's owner up, the retired frames included. They reach it
/// only through a chunk's `ops`, which opening a scope sets, so a program that
/// opens none does not link it: 16-bit code has 64 KiB for all of its code.
/// Never call one of these by name outside this table's functions.
prot struct ScopeOps {
    var free:         ScopeFreeFn
    var owner:        ScopeOwnerFn
    var alloc_zeroed: ScopeAllocFn
    var alloc_like:   ScopeAllocLikeFn
    var resize:       ScopeResizeFn
    var realloc:      ScopeReallocFn
}

static SCOPE_OPS: ScopeOps = ScopeOps {
    free:         owned_free,
    owner:        owned_by,
    alloc_zeroed: owned_alloc_zeroed,
    alloc_like:   owned_alloc_like,
    resize:       owned_resize,
    realloc:      owned_realloc,
}

/// The thread's retired frames: closed scopes whose blocks are still out.
/// `base` is what scope_top points at while some are retired and no scope is
/// open (scope_rest holds &base then, else &null): it allocates from Global,
/// owns no address (lo == hi), and its box spans every retired range. Made
/// the first time a frame retires and kept until the thread ends
/// (scope_release), so base's address is stable.
prot struct ScopeRetired {
    var base:  ScopeFrame
    var items: unsafe *ScopeFrame
    var n:     usize
    var cap:   usize
}

/// What the thread's exit frees the stack's storage by. It is reached through
/// the runtime's hook (rt/heap.c), not through the thread variables: macOS may
/// have freed those by then. `release` comes first, the runtime calls it.
prot struct ScopeExit {
    var release: unsafe fn(unsafe *void, bool) -> bool
    var chunks:  unsafe *ScopeChunk // the second chunk on, the first is the thread's own
    var retired: unsafe *ScopeRetired
}

// The stack is per thread. Hosted targets have thread-local storage, and so
// does a target whose os layer supplies the runtime (UEFI, x86 with no OS,
// 16-bit code included: Lib/os/include/thread_rt.c sets the thread register
// of every thread); a target with neither runs one thread.
//
// The optimizer reads three facts off scope_top (Compiler/Optimize/
// AllocSplit.k), which every edit here keeps: only the stack's own code stores
// to it (scope_push, scope_pop, and the retired list going empty with no scope
// open, which happens only inside an out-of-line call); its address is used
// for nothing but a load or a store; and no allocator entry point (System's,
// Global's, the kairo_global_* symbols) returns with a scope opened or closed.
// With those it joins the no-scope arm of an allocation to the no-scope arm
// of its free.
eval if defined!(__linux__) || defined!(_WIN32) || defined!(__APPLE__)
     || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__OpenBSD__)
     || defined!(__ANDROID__) || defined!(__wasi__) || defined!(__EMSCRIPTEN__)
     || defined!(__KAIRO_SYSTEM_STATIC_HEAP__) {
    thread scope_top:     unsafe *ScopeFrame   = &null
    thread scope_depth:   usize                = 0
    thread scope_chunk:   unsafe *ScopeChunk   = &null
    thread scope_retired: unsafe *ScopeRetired = &null
    thread scope_rest:    unsafe *ScopeFrame   = &null
    thread scope_exit:    unsafe *ScopeExit    = &null
} else {
    static scope_top:     unsafe *ScopeFrame   = &null
    static scope_depth:   usize                = 0
    static scope_chunk:   unsafe *ScopeChunk   = &null
    static scope_retired: unsafe *ScopeRetired = &null
    static scope_rest:    unsafe *ScopeFrame   = &null
    static scope_exit:    unsafe *ScopeExit    = &null
}

/// A block from System for the stack's own storage (chunks, the retired
/// frames); runs the OOM path until it gets one. Not from Global or a scope:
/// the stack must not route its own memory.
@cold_path @no_inline
fn scope_storage(size: usize, align: usize) -> unsafe *u8 {
    while true {
        var unsafe *m = System::alloc(size, align)
        @likely
        if m != &null {
            return m
        }

        oom_retry(size, align)
    }
}

/// Frees chunk c and every chunk after it.
fn scope_free_chunks(c: unsafe *ScopeChunk) {
    var unsafe *at = c
    while at != &null {
        unsafe {
            var unsafe *next = at->next
            System::free(
                at as unsafe *u8,
                sizeof ScopeChunk,
                alignof ScopeChunk,
            )

            at = next
        }
    }
}

// --- scoped allocation: the dead frame ---------------------------------------
// A thread whose exit runs out of destructor rounds with blocks still out gives
// up the stack's storage. One frame stays, in the first chunk's own
// thread-local buffer behind the ScopeChunk, over the box of everything that
// was out, so a destructor that runs later frees or grows such a block without
// handing Global a pointer it does not own. The block stays with its
// allocator. A block of Global's inside the box is not freed either: a leak in
// a dying thread, never a wrong free.

fn scope_dead_free(ptr: unsafe *u8, size: usize, align: usize) { }

fn scope_dead_resize(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> bool {
    return false
}

fn scope_dead_realloc(ptr:      unsafe *u8,
                      old_size: usize,
                      new_size: usize,
                      align:    usize) -> unsafe *u8 {
    var unsafe *p = retired_global_alloc(new_size, align)
    if p != &null {
        __builtin_copy(
            p,
            ptr,
            if old_size < new_size => old_size else => new_size,
        )
    }

    return p
}

/// Run by the thread's exit once per round of its destructors from the second
/// on (on Windows once in all, after them); `last` says no round follows.
/// False, with nothing touched, while blocks are out and a round is left: a
/// destructor still to run may free them. Else frees the stack's storage and
/// the record, and leaves the thread as one that never opened a scope or, with
/// blocks out, with the dead frame in effect. No function of a scoped
/// allocator is called.
@cold_path @no_inline
fn scope_release(record: unsafe *void, last: bool) -> bool {
    var        out = scope_depth != 0
    var unsafe *r  = scope_retired
    unsafe {
        if r != &null && r->n != 0 {
            out = true
        }
    }

    if out && !last {
        return false
    }

    var unsafe *dead = &null as unsafe *ScopeFrame
    unsafe {
        var unsafe *x = record as unsafe *ScopeExit

        // &null where the thread variables are gone already (macOS), else the
        // first chunk is found from the current one: kairo_rt_scope_first()
        // here would link its storage into every shared library
        var unsafe *first = scope_chunk
        if first != &null {
            while first->prev != &null {
                first = first->prev
            }

            // the current one may be a later chunk, whose storage goes below
            first->next = &null
            scope_chunk = first
        }

        // the top frame's box spans everything open and retired; read before
        // its storage goes
        var unsafe *lo = &null as unsafe *u8
        var unsafe *hi = &null as unsafe *u8
        if out {
            var unsafe *top = scope_top
            lo = top->agg_lo
            hi = top->agg_hi
        }

        scope_free_chunks(x->chunks)
        var unsafe *list = x->retired
        if list != &null {
            if list->cap != 0 {
                System::free(
                    list->items as unsafe *u8,
                    list->cap * sizeof ScopeFrame,
                    alignof ScopeFrame,
                )
            }

            System::free(
                list as unsafe *u8,
                sizeof ScopeRetired,
                alignof ScopeRetired,
            )
        }

        if out {
            dead          = (first as unsafe *u8 + sizeof ScopeChunk) as unsafe *ScopeFrame
            dead->alloc   = retired_global_alloc
            dead->free    = scope_dead_free
            dead->resize  = scope_dead_resize
            dead->realloc = scope_dead_realloc
            dead->lo      = lo
            dead->hi      = hi
            dead->agg_lo  = lo
            dead->agg_hi  = hi
            dead->live    = 0
        }

        System::free(record as unsafe *u8, sizeof ScopeExit, alignof ScopeExit)
    }

    scope_top     = dead
    scope_rest    = dead
    scope_retired = &null
    scope_depth   = 0
    scope_exit    = &null
    return true
}

/// The thread's exit record, made and hooked at the first storage the stack
/// allocates.
@cold_path @no_inline
fn scope_exit_record() -> unsafe *ScopeExit {
    if scope_exit == &null {
        unsafe {
            var unsafe *x = scope_storage(sizeof ScopeExit, alignof ScopeExit) as unsafe *ScopeExit
            x->release = scope_release
            x->chunks  = &null
            x->retired = &null
            scope_exit = x
            kairo_rt_scope_at_thread_exit(x as unsafe *void)
        }
    }

    return scope_exit
}

/// The next chunk after c, allocated the first time this thread nests this
/// deep. Kept after the scopes close, so nesting there again costs nothing.
@cold_path @no_inline
fn scope_grow(c: unsafe *ScopeChunk) -> unsafe *ScopeChunk {
    unsafe {
        var unsafe *n = c->next
        if n == &null {
            n          = scope_storage(sizeof ScopeChunk, alignof ScopeChunk) as unsafe *ScopeChunk
            n->base    = c->base + SCOPE_CHUNK
            n->lo[0]   = 0
            n->span[0] = ~0usize
            n->prev    = c
            n->next    = &null
            n->ops     = c->ops
            c->next    = n

            var unsafe *x = scope_exit_record()
            if x != &null && c->base == 0 {
                x->chunks = n
            }
        }

        return n
    }
}

/// The open scope below the top whose range holds ptr, else the retired frame
/// whose range holds it, else &null: a scan of the packed ranges, newest
/// first, one subtract and one compare per frame.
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
                return retired_find(ptr)
            }

            n = SCOPE_CHUNK
        }
    }
}

/// The innermost open scope whose range holds ptr, else the retired frame
/// whose range holds it; &null means the global heap. The top frame answers
/// both common cases: its own block, and a block outside every range.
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

/// SCOPE_OPS.owner: owner_of, out of line.
@no_inline
fn owned_by(ptr: unsafe *u8) -> unsafe *ScopeFrame {
    return owner_of(ptr)
}

/// True when [lo, hi) overlaps no open scope's range, except the same
/// allocator nested in itself (same range, same free): a block there goes to
/// the innermost frame, which frees it through the same allocator.
@cold_path @no_inline
fn range_is_free(lo: unsafe *u8, hi: unsafe *u8, free: ScopeFreeFn) -> bool {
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

// --- scoped allocation: retired frames ---------------------------------------
// A frame that closes with blocks still out stays on this thread as a retired
// frame, so those blocks are grown and freed by the allocator that made them
// (see the invariants above). Everything here is off the no-scope path: a
// thread reaches it only after one of its scopes closed with blocks out.

/// The retired frame whose range holds ptr, or &null.
@cold_path @no_inline
fn retired_find(ptr: unsafe *u8) -> unsafe *ScopeFrame {
    var unsafe *r = scope_retired
    if r == &null {
        // with no list, scope_rest is the dead frame or &null
        var unsafe *dead = scope_rest
        unsafe {
            if dead != &null && ptr >= dead->lo && ptr < dead->hi {
                return dead
            }
        }

        return &null
    }

    unsafe {
        var i = r->n
        while i > 0 {
            i -= 1
            var unsafe *f = r->items + i
            if ptr >= f->lo && ptr < f->hi {
                return f
            }
        }
    }

    return &null
}

/// Recomputes base's box from the retired ranges left. The open frames keep
/// theirs: a box too wide only sends a free through the scan.
fn retired_box(r: unsafe *ScopeRetired) {
    var lo: unsafe *u8 = &null
    var hi: unsafe *u8 = &null
    unsafe {
        for var i: usize = 0; i < r->n; i += 1 {
            var unsafe *f = r->items + i
            if i == 0 || f->lo < lo {
                lo = f->lo
            }

            if i == 0 || f->hi > hi {
                hi = f->hi
            }
        }

        r->base.agg_lo = lo
        r->base.agg_hi = hi
    }
}

/// Drops retired frame i. With none left and no scope open, the thread is back
/// on the inlined global path: the one store to scope_top outside push and pop,
/// always inside an out-of-line call.
fn retired_remove(r: unsafe *ScopeRetired, i: usize) {
    unsafe {
        r->n -= 1
        *(r->items + i) = *(r->items + r->n)
    }

    retired_box(r)
    if r->n == 0 {
        scope_rest = &null
        if scope_depth == 0 {
            scope_top = &null
        }
    }
}

/// A free took f's count to zero: when f is retired, nothing of it is out any
/// more, so it is dropped.
@cold_path @no_inline
fn retired_drain(f: unsafe *ScopeFrame) {
    var unsafe *r = scope_retired
    if r == &null {
        return
    }

    unsafe {
        if f >= r->items && f < r->items + r->n {
            retired_remove(
                r,
                ((f as usize) - (r->items as usize)) / sizeof ScopeFrame,
            )
        }
    }
}

/// Drops every retired frame whose range overlaps [lo, hi): that memory is
/// another allocator's now, so by the ScopedAllocator contract nothing of the
/// old one is out there. The dead frame stays, its box covers pointers that
/// must never reach Global. Walks down, so a swapped-in frame was already seen.
@cold_path @no_inline
fn retired_forget(lo: unsafe *u8, hi: unsafe *u8) {
    var unsafe *r = scope_retired
    if r == &null {
        return
    }

    unsafe {
        var i = r->n
        while i > 0 {
            i -= 1
            var unsafe *f = r->items + i
            if lo < f->hi && f->lo < hi && f->free != scope_dead_free {
                retired_remove(r, i)
            }
        }
    }
}

/// A scope opening over [lo, hi) with `free`: a retired frame of the same
/// allocator whose range it covers is taken over, and its count is returned
/// for the new frame, which now routes those blocks; any other retired frame
/// it overlaps is dropped (retired_forget's reason).
@cold_path @no_inline
fn retired_claim(lo: unsafe *u8, hi: unsafe *u8, free: ScopeFreeFn) -> isize {
    var unsafe *r          = scope_retired
    var        live: isize = 0
    if r == &null {
        return 0
    }

    unsafe {
        var i = r->n
        while i > 0 {
            i -= 1
            var unsafe *f = r->items + i
            if lo < f->hi && f->lo < hi && f->free != scope_dead_free {
                if f->free == free && lo <= f->lo && f->hi <= hi {
                    live += f->live
                }

                retired_remove(r, i)
            }
        }
    }

    return live
}

/// What Global just handed out, p. A block over a retired range means that
/// range's memory went back and was reused, so the range is dropped before the
/// block can be freed to the wrong allocator.
fn retired_global_block(p: unsafe *u8, size: usize) -> unsafe *u8 {
    var unsafe *r = scope_retired
    unsafe {
        @unlikely
        if r != &null && p != &null && p < r->base.agg_hi && p + size > r->base.agg_lo {
            retired_forget(p, p + size)
        }
    }

    return p
}

/// base's alloc and the dead frame's: Global's.
fn retired_global_alloc(size: usize, align: usize) -> unsafe *u8 {
    return retired_global_block(Global::alloc(size, align), size)
}

/// Appends a copy of f to the retired frames, and widens base's box and every
/// open frame's over f's range: a box test must never send f's blocks to
/// Global.
@cold_path @no_inline
fn retired_add(f: unsafe *ScopeFrame) {
    var unsafe *r = scope_retired
    unsafe {
        if r == &null {
            var unsafe *dead = scope_rest
            r = scope_storage(sizeof ScopeRetired, alignof ScopeRetired) as unsafe *ScopeRetired
            r->base.alloc   = retired_global_alloc
            r->base.free    = Global::free
            r->base.resize  = Global::resize
            r->base.realloc = Global::realloc
            r->base.lo      = &null
            r->base.hi      = &null
            r->base.live    = 0
            r->items        = &null
            r->n            = 0
            r->cap          = 0
            scope_retired   = r

            var unsafe *x = scope_exit_record()
            if x != &null {
                x->retired = r
            }

            // the dead frame joins the list, or its box is lost with scope_rest
            if dead != &null {
                retired_add(dead)
            }
        }

        if r->n == r->cap {
            var cap: usize = if r->cap == 0 => 4 else => r->cap * 2
            var unsafe *m = scope_storage(
                cap * sizeof ScopeFrame,
                alignof ScopeFrame,
            )

            if r->n != 0 {
                __builtin_copy(
                    m,
                    r->items as unsafe *u8,
                    r->n * sizeof ScopeFrame,
                )

                System::free(
                    r->items as unsafe *u8,
                    r->cap * sizeof ScopeFrame,
                    alignof ScopeFrame,
                )
            }

            r->items = m as unsafe *ScopeFrame
            r->cap   = cap
        }

        *(r->items + r->n) = *f
        r->n += 1
        scope_rest = unsafe &r->base
    }

    retired_box(r)

    var unsafe *c = scope_chunk
    var        n  = 0usize
    unsafe {
        n = scope_depth - c->base
    }

    while c != &null {
        unsafe {
            while n > 0 {
                n -= 1
                var unsafe *g = unsafe &c->frames[n]
                if f->lo < g->agg_lo {
                    g->agg_lo = f->lo
                }

                if f->hi > g->agg_hi {
                    g->agg_hi = f->hi
                }
            }

            c = c->prev
        }

        n = SCOPE_CHUNK
    }
}

/// scope_pop's slow path: frame f closed with blocks out. An open frame of the
/// same allocator and range (one allocator may nest in itself) takes the count
/// over, since it routes those blocks now; otherwise f is retired. A frame
/// with an empty range owns no address, so no free can reach it: dropped.
@cold_path @no_inline
fn scope_retire(f: unsafe *ScopeFrame) {
    var unsafe *c = scope_chunk
    var        n  = 0usize
    unsafe {
        if f->lo >= f->hi {
            return
        }

        n = scope_depth - c->base
    }

    while c != &null {
        unsafe {
            while n > 0 {
                n -= 1
                var unsafe *g = unsafe &c->frames[n]
                if g->lo == f->lo && g->hi == f->hi && g->free == f->free {
                    g->live += f->live
                    return
                }
            }

            c = c->prev
        }

        n = SCOPE_CHUNK
    }

    retired_add(f)
}

/// Pushes a frame; returns its depth, which scope_pop takes back.
/// prot: base/alloc.k's arena guard is its one caller outside this file.
///
/// The parameters take any of an allocator's functions, one that may unwind
/// under `-funwind` included: `held_free` and its like are where an allocator's
/// promise never to fail by unwinding is taken.
prot inline fn scope_push(alloc:   unsafe fn(usize, usize) -> unsafe *u8,
                          free:    unsafe fn(unsafe *u8, usize, usize),
                          resize:  unsafe fn(unsafe *u8, usize, usize, usize) -> bool,
                          realloc: unsafe fn(unsafe *u8, usize, usize, usize) -> unsafe *u8,
                          lo:      unsafe *u8,
                          hi:      unsafe *u8) -> usize {
    // First, so the top read below is what is left once the new range has
    // taken over or ended the retired frames it overlaps. base's box spans
    // every retired range, so one that misses it overlaps none.
    var        live: isize = 0
    var unsafe *rest       = scope_rest
    @unlikely
    if rest != &null {
        unsafe {
            if lo < rest->agg_hi && rest->agg_lo < hi {
                live = retired_claim(lo, hi, held_free(free))
            }
        }
    }

    var        d             = scope_depth
    var unsafe *top          = scope_top
    var unsafe *c            = scope_chunk
    var        i:      usize = 0
    var unsafe *agg_lo       = lo
    var unsafe *agg_hi       = hi
    unsafe {
        if d == 0 {
            // The first chunk's storage is in rt/alloc.h (see there for why),
            // and holds the dead frame behind the chunk.
            eval assert sizeof ScopeChunk + sizeof ScopeFrame <= SCOPE_FIRST_BYTES
            c           = kairo_rt_scope_first() as unsafe *ScopeChunk
            scope_chunk = c
            c->lo[0]    = 0
            c->span[0]  = ~0usize
            c->ops      = unsafe &SCOPE_OPS
        } else {
            // O(1) when the new range lies outside everything open; the scan
            // only runs when it falls inside the bounding box.
            if lo < top->agg_hi && top->agg_lo < hi {
                assert range_is_free(lo, hi, held_free(free)) // a scoped allocator's range overlaps an open scope's
            }

            i = d - c->base
            @unlikely
            if i == SCOPE_CHUNK {
                c           = scope_grow(c)
                scope_chunk = c
                i           = 0
            }
        }

        // With no scope open top is base when some frame is retired: the new
        // box spans the retired ranges too.
        if top != &null {
            if top->agg_lo < agg_lo {
                agg_lo = top->agg_lo
            }

            if top->agg_hi > agg_hi {
                agg_hi = top->agg_hi
            }
        }

        var unsafe *f = unsafe &c->frames[i]
        f->alloc       = held_alloc(alloc)
        f->free        = held_free(free)
        f->resize      = held_resize(resize)
        f->realloc     = held_realloc(realloc)
        f->lo          = lo
        f->hi          = hi
        f->agg_lo      = agg_lo
        f->agg_hi      = agg_hi
        f->live        = live
        c->lo[i + 1]   = lo as usize
        c->span[i + 1] = (hi as usize) - (lo as usize)
        scope_top      = f
    }

    scope_depth = d + 1
    return d
}

/// scope_pop when d is not the top frame. A guard kept on the heap may be
/// destroyed after the thread's last exit round ended its scope: scope_release
/// left the dead frame then, and there is nothing to pop. Anything else closes
/// scopes out of order.
@cold_path @no_inline
fn scope_pop_released(d: usize) {
    var unsafe *r    = scope_retired
    var        ended = r == &null && scope_rest != &null
    if r != &null {
        unsafe {
            for var i: usize = 0; i < r->n; i += 1 {
                if (r->items + i)->free == scope_dead_free {
                    ended = true
                }
            }
        }
    }

    assert ended && scope_depth <= d // allocator scopes must close in reverse order
}

/// Pops the frame scope_push returned d for. Scopes close in reverse order.
///
/// With `retire`, a frame that closes with blocks out keeps routing them
/// (scope_retire). The class form passes false: an object's arena blocks are
/// reached only inside its own scopes (the compiler rejects one leaving
/// them, SC368E), and its arena closes with the object.
prot inline fn scope_pop(d: usize, retire: bool) {
    @unlikely
    if scope_depth != d + 1 {
        scope_pop_released(d)
        return
    }

    var unsafe *f = scope_top
    scope_depth = d
    if d != 0 {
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

    unsafe {
        @unlikely
        if retire && f->live != 0 {
            scope_retire(f)
        }
    }

    if d == 0 {
        scope_top = scope_rest
    }
}

/// What every supported malloc guarantees: 8 on 32-bit, 16 on 64-bit.
eval MAX_ALIGN: usize = 2 * sizeof usize

/// mimalloc's small-object limit, 128 words (rt/alloc.h kairo_rt_small_max).
eval SMALL_MAX: usize = 128 * sizeof usize

// --- scoped allocation: the guard -------------------------------------------
// What `@allocator` opens on a function or a block. Here, beside
// the stack it drives, because every program already has this file: the
// builtin root re-exports the guard (no import, as the other __builtin_
// intrinsics) without adding a file, and without alloc.k's thread globals
// for the class form, which a dlopen'd library has no static TLS room for.

/// What a scope's frame holds as its alloc: `A::alloc`, counting each block on the top frame,
/// the frame every allocation through the stack serves (alloc_like_scoped moves the count to the
/// owner it allocates for). Out of line, so the inlined scope arm of alloc_raw is the indirect
/// call it was.
fn <A impl ScopedFullAllocator> scope_counted_alloc(size: usize, align: usize) -> unsafe *u8 {
    var unsafe *p = A::alloc(size, align)
    if p != &null {
        unsafe {
            scope_top->live += 1
        }
    }

    return p
}

/// Opens a scoped allocator for the rest of the enclosing block: every allocation through the
/// non-`_in` family (`create`, `alloc_raw`, containers), in this function and everything it calls
/// on this thread, comes from `A` until the guard is destroyed.
///
/// Movable: the frame lives in the thread's scope stack, not in the guard. Scopes must close in
/// reverse order of opening, and a block freed inside a scope goes back to whichever allocator's
/// range holds it, so a global-heap block freed inside a scope still reaches the global heap. A
/// block made in the scope and still out when it closes stays `A`'s: on this thread it is grown
/// and freed through `A`'s functions after the scope closed.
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
            scope_counted_alloc<A>,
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
        scope_pop(self.depth, true)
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
prot inline fn alloc_raw(size: usize, align: usize) -> unsafe *u8 {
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
/// `@handler(oom)` asks. Returns the block; never `&null`. Inline so that a program with no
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
/// path (`oom_retry`) and resizes again, for as long as the program's `@handler(oom)` asks.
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

/// Gives a block back to whichever allocator it came from: the scope whose range holds it (open, or
/// closed with blocks still out on this thread), else `Global`.
///
/// With no scope open this is one thread-local load, one test of the size and a call into
/// `Global::free`. A zero `size` is a no-op.
///
/// \safety `ptr` must come from `alloc_raw` / `resize_raw` (or `dangling` for size 0), with the
/// `size` and `align` it was last allocated with.
prot inline fn free_raw(ptr: unsafe *u8, size: usize, align: usize) {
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
    unsafe {
        scope_chunk->ops->free(ptr, size, align)
    }
}

/// SCOPE_OPS.free.
@no_inline
fn owned_free(ptr: unsafe *u8, size: usize, align: usize) {
    var unsafe *f = scope_top
    unsafe {
        if ptr >= f->lo && ptr < f->hi {
            f->live -= 1
            f->free(ptr, size, align)
            return
        }

        // The whole block outside the box: no frame's range, open or retired,
        // touches it.
        if ptr >= f->agg_hi || ptr + size <= f->agg_lo {
            Global::free(ptr, size, align)
            return
        }
    }

    free_below(ptr, size, align)
}

/// owned_free's slowest path: the block is inside the bounding box but not
/// the top frame's, so scan the frames below and the retired ones.
@cold_path @no_inline
fn free_below(ptr: unsafe *u8, size: usize, align: usize) {
    var unsafe *f = owner_scan(ptr)
    if f == &null {
        // A global block over a retired range: its memory went back to the
        // heap, so the range is not that allocator's any more.
        retired_forget(ptr, ptr + size)
        Global::free(ptr, size, align)
        return
    }

    unsafe {
        // Read before the count drops: draining a retired frame moves another
        // into its slot, and the allocator's free may reenter the stack.
        var fr = f->free
        f->live -= 1
        if f->live == 0 {
            retired_drain(f)
        }

        fr(ptr, size, align)
    }
}

/// Resizes a block with the allocator it came from: in place if that allocator can, else moved.
/// Returns the (possibly new) pointer, or `&null` with the block untouched on failure.
///
/// A `new_size` of 0 frees the block and returns `dangling(align)`; an `old_size` of 0 is an
/// `alloc_raw`.
///
/// \safety `ptr` must come from `alloc_raw` / `resize_raw` with `old_size` and `align`.
prot fn resize_raw(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> unsafe *u8 {
    if new_size == 0 {
        free_raw(ptr, old_size, align)
        return dangling(align)
    }

    if old_size == 0 {
        return alloc_raw(new_size, align)
    }

    var f: unsafe *ScopeFrame = &null
    if scope_top != &null {
        unsafe {
            f = scope_chunk->ops->owner(ptr)
        }
    }

    if f == &null {
        if Global::resize(ptr, old_size, new_size, align) {
            return ptr
        }

        return realloc_raw(ptr, old_size, new_size, align)
    }

    unsafe {
        // Both read before either call: a call may reenter the stack and
        // move a retired frame.
        var rs = f->resize
        var rl = f->realloc
        if rs(ptr, old_size, new_size, align) {
            return ptr
        }

        return rl(ptr, old_size, new_size, align)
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
    unsafe {
        return scope_chunk->ops->alloc_zeroed(size, align)
    }
}

/// SCOPE_OPS.alloc_zeroed.
@no_inline
fn owned_alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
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
    unsafe {
        return scope_chunk->ops->alloc_like(like, size, align)
    }
}

/// SCOPE_OPS.alloc_like.
@no_inline
fn owned_alloc_like(like: unsafe *u8, size: usize, align: usize) -> unsafe *u8 {
    var unsafe *f = owner_of(like)
    if f == &null {
        return retired_global_alloc(size, align)
    }

    var unsafe *t                 = scope_top
    var        before: isize      = 0
    var        p:      unsafe *u8 = &null
    unsafe {
        before = t->live
        p      = f->alloc(size, align)
    }

    // A counting alloc (scope_counted_alloc) put the block on the top frame;
    // it is the owner's. Only what it added moves (the class form's alloc
    // counts nothing), and the owner is found again: the call may have moved
    // a retired frame.
    unsafe {
        var counted = t->live - before
        @unlikely
        if counted != 0 && t != f {
            t->live -= counted
            var unsafe *o = owner_of(like)
            if o != &null {
                o->live += counted
            }
        }
    }

    return p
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
    unsafe {
        return scope_chunk->ops->resize(ptr, old_size, new_size, align)
    }
}

/// SCOPE_OPS.resize.
@no_inline
fn owned_resize(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> bool {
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
    unsafe {
        return scope_chunk->ops->realloc(ptr, old_size, new_size, align)
    }
}

/// SCOPE_OPS.realloc.
@no_inline
fn owned_realloc(ptr: unsafe *u8, old_size: usize, new_size: usize, align: usize) -> unsafe *u8 {
    var unsafe *f = owner_of(ptr)
    if f == &null {
        return retired_global_block(
            Global::realloc(ptr, old_size, new_size, align),
            new_size,
        )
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
