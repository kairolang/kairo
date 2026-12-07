// `DenseMap<u64, Self::Entry>` keyed by a u32 fid widened at the call, the
// shape of a per-file registry: `find(fid as u64)`, `[fid as u64]` and
// `find` on a `u64` element all take the key as `u64`. A `DenseMap<u64,
// usize>` and a `DenseMap<usize, u32>` sit in the same file: all three key
// types are `unsigned long` to clang, and the key parameter of `find` must
// still come back as each map's own Kairo key type. The usize-valued map is
// written through `try_emplace` and read with `as usize`, which hold whether
// its mapped value reads back as u64 or usize.
//
// Through -c as well as --type-check-only: the object path types the same
// calls and then hands them to the backend, and the key parameter must not
// be left an unresolved foreign type on either path.

ffi "c++" import "llvm/ADT/DenseMap.h"

pub class Registry {
    struct Entry {
        pub var fid:  u32
        pub var name: string
    }

    priv var _by_fid: llvm::DenseMap<u64, Self::Entry>
    priv var _sizes:  llvm::DenseMap<u64, usize>
    priv var _by_pos: llvm::DenseMap<usize, u32>

    pub fn put(self, fid: u32, size: usize) {
        var *entry = &self._by_fid[fid as u64]
        entry->fid = fid
        self._sizes.try_emplace(fid as u64, size)
        self._by_pos[size] = fid
    }

    pub fn has(self, fid: u32) -> bool {
        var it = self._by_fid.find(fid as u64)
        return it != self._by_fid.end()
    }

    pub fn fid_of(self, fid: u32) -> u32 {
        var it = self._by_fid.find(fid as u64)
        if it == self._by_fid.end() {
            return 0
        }

        return it->second.fid
    }

    pub fn size_of(self, fid: u32) -> usize {
        var it = self._sizes.find(fid as u64)
        if it == self._sizes.end() {
            return 0
        }

        return it->second as usize
    }

    pub fn fid_at(self, pos: usize) -> u32 {
        var it = self._by_pos.find(pos)
        if it == self._by_pos.end() {
            return 0
        }

        return it->second
    }

    pub fn count_known(self, fids: [u64]) -> i32 {
        var n = 0
        for i in 0..fids.size() {
            var it = self._by_fid.find(fids[i])
            if it != self._by_fid.end() {
                n += 1
            }
        }

        return n
    }
}

fn main() -> i32 {
    var r = Registry()
    r.put(3, 8)
    if !r.has(3) {
        return 1
    }

    if r.fid_at(r.size_of(3)) != r.fid_of(3) {
        return 2
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo -A SC031 %s --type-check-only -I %S/../../../Lib/llvm-runtimes/llvm/include -I %S/../../../build/llvm/include 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -rf %t.d %t.o
// RUN: { %kairo -A SC031 %s -c -o %t.o --cache-dir %t.d -I %S/../../../Lib/llvm-runtimes/llvm/include -I %S/../../../build/llvm/include 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: test -s %t.o
// DIAG-NOT: {{error|warning|Internal Compiler Error}}
