/// --- The Kairo Project ----------------------- Memory/ArenaCleanups.k --- ///
///
///   ArenaCleanups: the destructors of objects built in an arena.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Placement.hh" // construct_at, destroy_n_in_place
ffi "c++" import "Native/Types.hh"

import Memory::ArenaAllocator::ArenaAllocator
import std
import std::io

/// The mark of a type built in an arena that owns heap memory of its own
/// (a string, a [T], a member with a destructor): ArenaCleanups::make and
/// adopt register its destructor, so the memory goes back when the arena
/// resets. Any other type built there costs no entry.
///
/// The class that is built derives it, also when the owning members come
/// from a mixin (each FFILinkage decl): with the generic FFILinkage
/// deriving it, the released compiler this tree builds with misreads
/// llvm::MapVector and DenseMap members in unrelated files. A node class
/// that owns such a member with no HeapOwner among its bases fails
/// Scripts/check_arena_owning.py.
pub class HeapOwner {
    fn HeapOwner(self) = default
    @move fn HeapOwner(self, other: Self) = default
}

/// An arena frees its blocks, never runs a destructor. An object built in
/// one that owns heap memory (a string, a [T]) leaks it on every reset
/// unless its destructor is registered here and run() goes first.
///
/// One entry per array, not per element: `n` objects of one type at `obj`.
/// run() destroys in reverse registration order (a later object may point
/// at an earlier one) and leaves the storage to the arena.
///
/// Not locked unless shared(): otherwise the owner serializes add() with
/// its own arena's allocations.
pub class ArenaCleanups {
    struct Entry {
        var obj: unsafe *void
        var n:   usize
        var run: fn(unsafe *void, usize)
    }

    priv var _list: [Self::Entry]
    /// shared(): taken by every add(); null for a list one thread writes.
    priv var _lock: unsafe *kairo::std::Mutex = &null

    pub fn ArenaCleanups(self) { }

    /// Make every add() take `mu`, which outlives this list: for the list
    /// of an arena several threads build in (ArenaAllocator::shared). `mu`
    /// may be that arena's own lock: add() never runs inside an alloc().
    pub fn shared(self, mu: unsafe *kairo::std::Mutex) {
        self._lock = mu
    }

    /// Registers the destructors of the `n` objects at `p`, every one of
    /// them already built. Returns `p`.
    pub fn <T> add(self, p: unsafe *T, n: usize) -> unsafe *T {
        if p == &null || n == 0 {
            return p
        }

        var e: Self::Entry
        e.obj = unsafe (p as unsafe *void)
        e.n   = n
        e.run = kairo::destroy_n_in_place<T>
        if self._lock == &null {
            self._list.push(e)
            return p
        }

        var lock = kairo::std::LockGuard(*self._lock)
        self._list.push(e)
        return p
    }

    /// Registers `p`'s destructor when T derives HeapOwner; for any other T
    /// nothing. Returns `p`.
    pub fn <T> adopt(self, p: unsafe *T) -> unsafe *T {
        eval if __builtin_is_base_of<HeapOwner, T>() {
            return self.add<T>(p, 1)
        }

        return p
    }

    /// A T built in `arena` and adopted: the one way a node-like object
    /// (an AST node, a registry entry) is made in an arena.
    pub fn <T> make(self, arena: *ArenaAllocator) -> unsafe *T {
        eval if !(__builtin_is_default_constructible<T>()) {
            compile_error!(r"ArenaCleanups::make<T>: T must be default-constructible")
        }

        var mem: unsafe *void = arena->alloc(sizeof(T), alignof(T))
        // Zeroed, THEN constructed. Zero alone is not a valid object for
        // every member type: an all-zero MSVC wstring has capacity 0, which
        // its own assign() turns into a heap pointer stored under an inline
        // capacity. The memset stays so trivial members with no initializer
        // keep reading 0.
        __builtin_set_mem(unsafe (mem as unsafe *u8), 0, sizeof(T))
        return self.adopt<T>(kairo::construct_at<T>(mem))
    }

    /// `v`'s elements moved into `arena` storage, built in place, their
    /// destructors registered here. `v` is left empty. Null when it was.
    ///
    /// Plain assignment into the storage would run T's `op =` on garbage
    /// and a bitwise copy would leave two owners of one heap buffer: an
    /// owning T needs a constructor run at the slot.
    pub fn <T> move_into(self, arena: *ArenaAllocator, @inout v: [T]) -> unsafe *T {
        var n = v.size()
        if n == 0 {
            return &null
        }

        var        mem: unsafe *void = arena->alloc(sizeof(T) * n, alignof(T))
        var unsafe *dst              = unsafe (mem as unsafe *T)
        var unsafe *src              = unsafe (unwrap!(v.c_ptr_mutable()) as unsafe *T)
        for var i: usize = 0; i < n; ++i {
            kairo::construct_at<T>(
                unsafe ((dst + i) as unsafe *void),
                std::move(src[i]),
            )
        }

        // the moved-from elements are still v's to destroy
        v.clear()
        return self.add<T>(dst, n)
    }

    /// Runs every registered destructor, newest first, and forgets them.
    pub fn run(self) {
        var n = self._list.size()
        for var i: usize = 0; i < n; ++i {
            var e = self._list[n - 1 - i]
            e.run(e.obj, e.n)
        }

        self._list.clear()
    }

    /// Gives back the list's spare capacity (a live check's poison pass).
    pub fn shrink_to_fit(self) {
        self._list.shrink_to_fit()
    }

    pub fn size(const self) -> usize {
        return self._list.size()
    }
}

/// # Test

class ArenaCleanupsChecks {
    var failed: i32 = 0

    fn that(self, ok: bool, what: string) {
        if !ok {
            io::println(f"ArenaCleanups: {what}")
            self.failed += 1
        }
    }
}

/// Probes alive: built minus destroyed. Test() only.
var g_cleanup_probes: i64 = 0

/// Move-only and owning: a bitwise copy into the arena would free `s`
/// twice and a missed destructor shows in g_cleanup_probes.
class ArenaCleanupsProbe {
    var s: string = ""

    fn ArenaCleanupsProbe(self, const t: string) {
        self.s = t.copy()
        g_cleanup_probes += 1
    }

    @move
    fn ArenaCleanupsProbe(self, o: Self) {
        self.s = std::move(o.s)
        g_cleanup_probes += 1
    }

    fn op finally (self) {
        g_cleanup_probes -= 1
    }
}

/// Fill, freeze, read, free: the path FrozenList::from_vec_owned takes.
pub fn Test() -> i32 {
    var checks          = ArenaCleanupsChecks()
    var arena           = ArenaAllocator(4096)
    var cl              = ArenaCleanups()
    var names: [string]
    for var i: usize = 0; i < 40; ++i {
        // long enough to own a heap buffer
        names.push(f"element {i} with a tail past any small-string buffer")
    }

    var unsafe *items = cl.move_into<string>(&arena, &names)
    checks.that(names.size() == 0, "the source is left empty")
    var same = true
    for var i: usize = 0; i < 40; ++i {
        if items[i] != f"element {i} with a tail past any small-string buffer" {
            same = false
        }
    }

    checks.that(same, "the frozen strings read back after the source died")

    var probes: [ArenaCleanupsProbe]
    for var i: usize = 0; i < 8; ++i {
        probes.push(ArenaCleanupsProbe(f"p{i}"))
    }

    var        before = g_cleanup_probes
    var unsafe *ps    = cl.move_into<ArenaCleanupsProbe>(&arena, &probes)
    checks.that(
        g_cleanup_probes == before,
        "8 built in the arena, the source's 8 moved-from ones destroyed",
    )

    checks.that(ps[7].s == "p7", "a moved element keeps its value")

    var empty: [string]
    checks.that(
        cl.move_into<string>(&arena, &empty) == &null,
        "an empty source freezes to null",
    )

    checks.that(cl.size() == 2, "one entry per array, none for an empty one")
    cl.run()
    checks.that(
        g_cleanup_probes == before - 8,
        "run() destroys every arena element once",
    )

    checks.that(cl.size() == 0, "run() forgets what it ran")
    cl.run()
    checks.that(
        g_cleanup_probes == before - 8,
        "a second run() destroys nothing",
    )

    return checks.failed
}
