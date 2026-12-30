/// --- The Kairo Project ----------------------------- Native/Shims.hh --- ///
///
///   One-line C/C++ spellings that Kairo has no syntax for, given names so
///   Kairo code can use them.
///
///   WHY C++: each of these is a C++ expression at its use site, and none of
///   them is worth a language feature on its own:
///
///     volatile_i64    `volatile` is not a Kairo qualifier on a local.
///     posix_stat      `struct stat`: in C++ the function stat() hides the
///                     struct's name, so it needs the elaborated specifier.
///     sync_fd         each host has its own call, macOS's a macro.
///
///   It also includes the platform headers behind the POSIX calls Kairo
///   code names (mmap, open, isatty, ...), under the same guards.
///
///   The parts of the shims that are ordinary code (the build-wide
///   counters, the exact-bytes file write, the f8 literal encoder) are in
///   Native/Shims.k.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#pragma once

#include "Prelude.hh"
#include "AddrRanges.hh"
#include <llvm/ADT/APFloat.h>

#if !defined(_WIN32)
#include <sys/stat.h>
// The POSIX calls Kairo code names: mmap / munmap / PROT_* / MAP_*
// (MMapRegion.k), open / O_RDONLY (MMapRegion.k), close / isatty
// (MMapRegion.k, PrettyConsumer.k, Config/Diagnostic.k). A .k file that
// names them imports this header, so the platform choice stays in C++.
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>
#include <signal.h>
#include <langinfo.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <time.h>
#else
// isatty / fileno (the console checks): <io.h> declares the POSIX names.
#include <io.h>
#endif
#if defined(__ARM_NEON)
#include <arm_neon.h>
#endif
#include <algorithm>
#include <atomic>
#include <clocale>
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>
#if defined(__GLIBC__)
#include <malloc.h>
#endif

// LLVM_VERSION_MAJOR (kairo::llvm_version_major below); the compiler always
// builds against LLVM, but the guard keeps this header usable without it.
#if __has_include(<llvm/Config/llvm-config.h>)
#include <llvm/Config/llvm-config.h>
#include <llvm/Support/FileSystem.h>
#include <llvm/Support/raw_ostream.h>
#endif

namespace kairo {

/// A local the optimizer must materialize on every store. The timer-overhead
/// probes store into one so the clock reads between the stores are not
/// folded away.
using volatile_i64 = volatile i64;

#if !defined(_WIN32)
/// The POSIX stat record, for fstat(). Value-initialize it: `posix_stat()`.
using posix_stat = struct ::stat;
#endif

/// Waits until what was written to \p fd is on the device. False, with errno,
/// when the device refused it; a file that cannot be waited for (a pipe) is no
/// failure.
inline bool sync_fd(int fd) {
#if defined(_WIN32)
    return ::_commit(fd) == 0;
#else
#if defined(__APPLE__)
    // fsync there stops at the drive's own cache
    if (::fcntl(fd, F_FULLFSYNC, 0) == 0) { return true; }
#endif
    return ::fsync(fd) == 0 || errno == EINVAL || errno == ENOTSUP;
#endif
}

} // namespace kairo

// The runtime's heap is mimalloc wherever it replaces malloc (Lib/rt/
// mimalloc.c: ELF and wasm). Its headers are on that one file's include
// path only, so the three entry points the census below needs are declared
// here, weakly: a link without mimalloc leaves them null and the census
// says 0.
extern "C" {
struct kairo_mi_heap_area {
    void  *blocks;
    size_t reserved;
    size_t committed;
    size_t used;       ///< blocks in use
    size_t block_size; ///< bytes of one
    size_t full_block_size;
    void  *reserved1;
};
struct mi_heap_s;
#if defined(__ELF__)
__attribute__((weak)) struct mi_heap_s *mi_heap_main(void);
__attribute__((weak)) void mi_collect(bool force);
__attribute__((weak)) bool mi_heap_visit_blocks(struct mi_heap_s *heap,
                                                bool              visit_blocks,
                                                bool (*visitor)(const struct mi_heap_s *,
                                                                const struct kairo_mi_heap_area *,
                                                                void *,
                                                                size_t,
                                                                void *),
                                                void *arg);
// Lib/rt/heap.h: the large blocks the runtime maps outside mimalloc. Weak
// for the same reason; a runtime without it walks mimalloc's blocks only.
__attribute__((weak)) void kairo_rt_heap_visit_mapped(bool (*visit)(void *block, size_t size, void *arg), void *arg) noexcept;
// The runtime lists its mapped blocks only in a program that defines this.
__attribute__((used)) inline const char kairo_rt_heap_listed = 1;
#endif
}

namespace kairo {

/// What the heap holds, by block size: every mimalloc page of the process
/// (all threads) and every mapped large block, blocks in use times their size.
struct HeapCensus {
    static constexpr size_t SLOTS = 512;
    size_t in_use    = 0; ///< bytes in blocks handed out and not freed
    size_t committed = 0; ///< bytes of the pages holding them
    size_t n         = 0;
    size_t size[SLOTS]  = {};
    size_t count[SLOTS] = {};

    void add(size_t block_size, size_t used) {
        in_use += block_size * used;
        for (size_t i = 0; i < n; ++i) {
            if (size[i] == block_size) {
                count[i] += used;
                return;
            }
        }

        // Past the table every block is one of the huge ones, each its own
        // size: they share the last slot (size 0).
        if (n == SLOTS - 1) {
            size[n] = 0;
            ++n;
        }

        size_t at = (n < SLOTS) ? n++ : SLOTS - 1;
        if (at == SLOTS - 1 && size[at] == 0) {
            count[at] += block_size * used;
            return;
        }

        size[at]  = block_size;
        count[at] = used;
    }
};

#if defined(__ELF__)
inline bool heap_census_visit(const struct mi_heap_s *,
                              const struct kairo_mi_heap_area *area,
                              void *,
                              size_t,
                              void *arg) {
    auto *c = static_cast<HeapCensus *>(arg);
    c->committed += area->committed;
    c->add(area->block_size, area->used);
    return true;
}
#endif

#if defined(__ELF__)
/// A block the runtime mapped outside mimalloc: one block of its own size.
inline bool heap_census_mapped(void *, size_t size, void *arg) {
    auto *c = static_cast<HeapCensus *>(arg);
    c->committed += size;
    c->add(size, 1);
    return true;
}
#endif

/// Fills \p out, with mimalloc's blocks and the runtime's mapped ones; false
/// where the heap is not mimalloc. Not a fast call: it walks every page (a
/// debug line's, KAIRO_LIVE_DEBUG).
inline bool heap_census(HeapCensus &out) {
#if defined(__ELF__)
    if (mi_heap_main == nullptr || mi_heap_visit_blocks == nullptr) {
        return false;
    }

    if (!mi_heap_visit_blocks(mi_heap_main(), false, &heap_census_visit, &out)) {
        return false;
    }

    if (kairo_rt_heap_visit_mapped != nullptr) {
        kairo_rt_heap_visit_mapped(&heap_census_mapped, &out);
    }

    return true;
#else
    (void)out;
    return false;
#endif
}

/// The block sizes whose bytes in use moved most between \p a and \p b,
/// as text: `+12.3 MB in 4096 B blocks (+3150)`, largest first, \p top of
/// them.
inline ::std::string heap_census_delta(const HeapCensus &a, const HeapCensus &b, size_t top) {
    struct Row {
        size_t    size;
        long long blocks;
        long long bytes;
    };
    ::std::vector<Row> rows;
    for (size_t i = 0; i < b.n; ++i) {
        long long was = 0;
        for (size_t k = 0; k < a.n; ++k) {
            if (a.size[k] == b.size[i]) {
                was = (long long)a.count[k];
            }
        }

        long long d = (long long)b.count[i] - was;
        if (d != 0) {
            rows.push_back({b.size[i], d, b.size[i] == 0 ? d : d * (long long)b.size[i]});
        }
    }

    ::std::sort(rows.begin(), rows.end(), [](const Row &x, const Row &y) {
        return (x.bytes < 0 ? -x.bytes : x.bytes) > (y.bytes < 0 ? -y.bytes : y.bytes);
    });

    ::std::string out;
    char        buf[160];
    for (size_t i = 0; i < rows.size() && i < top; ++i) {
        if (rows[i].size == 0) {
            snprintf(buf, sizeof buf, "  %+.2f MB in huge blocks\n", (double)rows[i].bytes / 1048576.0);
        } else {
            snprintf(buf, sizeof buf, "  %+.2f MB in %zu B blocks (%+lld)\n", (double)rows[i].bytes / 1048576.0, rows[i].size, rows[i].blocks);
        }

        out += buf;
    }

    return out;
}

/// One word of the heap that holds an address inside a dead range.
struct HeapScanHit {
    uintptr_t block;  ///< the heap block holding the word
    size_t    size;   ///< its size
    size_t    offset; ///< the word's offset in it
    uintptr_t value;
};

struct HeapScan {
    const AddrRanges *dead;
    const AddrRanges *own; ///< the dead trees' own heap objects: not holders
    HeapScanHit      *hits;
    size_t            cap;
    size_t            n     = 0; ///< hits kept
    size_t            total = 0; ///< hits met
    size_t            words = 0;
    const void       *skip[4] = {};
};

#if defined(__ELF__)
/// One block in use and its size; false stops the walk.
using HeapBlockVisit = bool (*)(void *block, size_t size, void *arg);

struct HeapVisit {
    HeapBlockVisit visit;
    void          *arg;
};

inline bool heap_visit_mi(const struct mi_heap_s *, const struct kairo_mi_heap_area *, void *block, size_t size, void *arg) {
    auto *v = static_cast<HeapVisit *>(arg);
    return block == nullptr || v->visit(block, size, v->arg);
}

/// Every heap block in use, mimalloc's and then the runtime's mapped ones
/// (a vector or string of 128 KiB or more on Linux is one), until \p visit
/// returns false. Caller checks mi_heap_visit_blocks is linked.
inline void heap_visit_blocks(HeapBlockVisit visit, void *arg) {
    HeapVisit v{visit, arg};
    if (mi_heap_visit_blocks(mi_heap_main(), true, &heap_visit_mi, &v) && kairo_rt_heap_visit_mapped != nullptr) {
        kairo_rt_heap_visit_mapped(visit, arg);
    }
}

inline bool heap_scan_visit(void *block, size_t block_size, void *arg) {
    auto *s = static_cast<HeapScan *>(arg);
    // A dead tree's own block (kept by the arena recycler, or poisoned) is
    // not a holder; nor are this scan's tables.
    if (s->dead->find((uintptr_t)block) != nullptr || s->own->find((uintptr_t)block) != nullptr) {
        return true;
    }

    for (const void *k : s->skip) {
        if (k == block) {
            return true;
        }
    }

    const uintptr_t *w = static_cast<const uintptr_t *>(block);
    size_t           n = block_size / sizeof(uintptr_t);
    s->words += n;
    for (size_t i = 0; i < n; ++i) {
        uintptr_t v = w[i];
        if (v < s->dead->lo || v >= s->dead->hi) {
            continue;
        }

        // The first byte of a range is not counted: a block that ends
        // where a dead one starts has its one-past-the-end pointers there
        // (a vector's end and capacity).
        const AddrRanges::Range *r = s->dead->find(v);
        if (r == nullptr || r->lo == v) {
            continue;
        }

        ++s->total;
        if (s->n < s->cap) {
            s->hits[s->n++] = {(uintptr_t)block, block_size, i * sizeof(uintptr_t), v};
        }
    }

    return true;
}
#endif

/// heap_scan_report prints who holds the holder for the first
/// HEAP_SCAN_CHAINS hits, HEAP_SCAN_CHAIN_DEPTH blocks up.
inline constexpr size_t HEAP_SCAN_CHAINS      = 6;
inline constexpr int    HEAP_SCAN_CHAIN_DEPTH = 5;

struct HeapHolder {
    uintptr_t lo;
    uintptr_t hi;
    uintptr_t skip;
    uintptr_t block = 0;
    size_t    size  = 0;
    size_t    offset = 0;
};

#if defined(__ELF__)
inline bool heap_holder_visit(void *block, size_t block_size, void *arg) {
    auto *s = static_cast<HeapHolder *>(arg);
    if ((uintptr_t)block == s->skip) {
        return true;
    }

    const uintptr_t *w = static_cast<const uintptr_t *>(block);
    size_t           n = block_size / sizeof(uintptr_t);
    for (size_t i = 0; i < n; ++i) {
        if (w[i] >= s->lo && w[i] < s->hi) {
            s->block  = (uintptr_t)block;
            s->size   = block_size;
            s->offset = i * sizeof(uintptr_t);
            return false;
        }
    }

    return true;
}
#endif

/// \brief every word of every live heap block that holds an address inside
///        \p dead, as text: how many, and the first \p max of them with
///        the block that holds each (\p where names it when it is a block
///        of a labelled range: a kept tree's arena, a store's) and the
///        range pointed into. `clean` when there is none.
///
/// \details A conservative scan: a word is taken for a pointer by its
///          value. It reads what the allocator has handed out and nothing
///          else, so not the stacks, the globals or thread-locals; and a
///          vector's spare capacity or a dead object in a store's arena
///          still counts, which is why the stores scrub what they drop.
///          \p own is the dead trees' own heap objects (their contexts,
///          their arenas' block records), which are not holders. A
///          live check's self-check after it frees replaced trees
///          (KAIRO_LIVE_DEBUG): anything it reports is a pointer that
///          dangles, except one limit: a mapped block reused from the
///          runtime's cache can be up to twice its length, and stale words
///          from an earlier block in that tail can be reported too.
inline ::std::string heap_scan_report(const AddrRanges &dead, const AddrRanges &own, const AddrRanges &where, size_t max, size_t &total) {
    total = 0;
#if defined(__ELF__)
    if (mi_heap_main == nullptr || mi_heap_visit_blocks == nullptr || dead.ranges.empty()) {
        return "not scanned";
    }

    // A block freed and not yet back on its page's free list is visited
    // as live, with whatever it held.
    if (mi_collect != nullptr) {
        mi_collect(true);
    }

    ::std::vector<HeapScanHit> hits(max);
    HeapScan                   scan{&dead, &own, hits.data(), max};
    scan.skip[0] = hits.data();
    scan.skip[1] = dead.ranges.data();
    scan.skip[2] = where.ranges.data();
    scan.skip[3] = own.ranges.data();
    heap_visit_blocks(&heap_scan_visit, &scan);
    total = scan.total;
    char          buf[512];
    ::std::string out;
    snprintf(buf, sizeof buf, "%zu MB scanned, %zu words point into a freed tree\n", scan.words * sizeof(uintptr_t) / 1048576, scan.total);
    out += buf;
    for (size_t i = 0; i < scan.n; ++i) {
        const HeapScanHit       &h  = hits[i];
        const AddrRanges::Range *in = where.find(h.block + h.offset);
        const AddrRanges::Range *to = dead.find(h.value);
        snprintf(buf,
                 sizeof buf,
                 "  %s: block %#zx of %zu B, word at +%zu -> %#zx in %s\n",
                 in != nullptr ? where.labels[in->label].c_str() : "the heap",
                 (size_t)h.block,
                 h.size,
                 h.offset,
                 (size_t)h.value,
                 to != nullptr ? dead.labels[to->label].c_str() : "?");
        out += buf;
        // Who holds the holder, a few blocks up: the first block found
        // with a word into it, so one path of possibly several.
        if (i >= HEAP_SCAN_CHAINS) {
            continue;
        }

        uintptr_t lo = h.block, hi = h.block + h.size;
        for (int up = 0; up < HEAP_SCAN_CHAIN_DEPTH; ++up) {
            HeapHolder hh{lo, hi, lo};
            heap_visit_blocks(&heap_holder_visit, &hh);
            if (hh.block == 0) {
                break;
            }

            const AddrRanges::Range *hin = where.find(hh.block + hh.offset);
            snprintf(buf,
                     sizeof buf,
                     "      held by %s: block %#zx of %zu B, word at +%zu\n",
                     hin != nullptr ? where.labels[hin->label].c_str() : "the heap",
                     (size_t)hh.block,
                     hh.size,
                     hh.offset);
            out += buf;
            if (hin != nullptr) {
                break;
            }

            lo = hh.block;
            hi = hh.block + hh.size;
        }
    }

    return out;
#else
    (void)where;
    (void)max;
    return "not scanned";
#endif
}

/// Hands the allocator's free pages back to the system now (mimalloc: a
/// forced collect, which purges them; it does that by itself only as later
/// allocations come by). For the moment after a large free in a process
/// that then sits idle: a live check that has just freed the trees of a
/// core file's re-check, whose host judges it by its resident size.
inline void heap_trim() {
#if defined(__ELF__)
    if (mi_collect != nullptr) {
        mi_collect(true);
    }
#endif
}

/// Bytes the C allocator has handed out and not got back, in KiB (mimalloc:
/// the census; glibc:
/// mallinfo2's in-use arena bytes plus its mmapped blocks), or 0 where the
/// allocator does not say. Against the resident size it tells memory that
/// something still HOLDS from memory the allocator merely has not returned
/// to the system (a live check's debug line, KAIRO_LIVE_DEBUG).
inline unsigned long long heap_in_use_kib() {
    HeapCensus census;
    if (heap_census(census)) {
        return (unsigned long long)census.in_use / 1024ull;
    }

#if defined(__GLIBC__) && defined(__GLIBC_PREREQ)
#if __GLIBC_PREREQ(2, 33)
    struct mallinfo2 mi = mallinfo2();
    return (unsigned long long)(mi.uordblks + mi.hblkhd) / 1024ull;
#else
    return 0ull;
#endif
#else
    return 0ull;
#endif
}

/// The resident size of this process in KiB (Linux: /proc/self/statm), or
/// 0 where that is not read.
inline unsigned long long resident_kib() {
#if defined(__linux__)
    FILE *f = fopen("/proc/self/statm", "r");
    if (f == nullptr) {
        return 0ull;
    }

    unsigned long long size = 0, res = 0;
    int                got  = fscanf(f, "%llu %llu", &size, &res);
    fclose(f);
    return got == 2 ? res * (unsigned long long)sysconf(_SC_PAGESIZE) / 1024ull : 0ull;
#else
    return 0ull;
#endif
}

// C macros have no name a Kairo file can use (an ffi import brings in
// declarations, not the preprocessor), so the ones Kairo code needs are
// spelled here as values and functions, under the same platform guards.
/// setlocale's categories (Native/Locale.k).
inline constexpr int lc_all   = LC_ALL;
inline constexpr int lc_ctype = LC_CTYPE;

#if !defined(_WIN32)
/// nl_langinfo(CODESET): CODESET is a macro on musl, an enumerator spelled
/// through a macro on glibc.
inline const char *langinfo_codeset() noexcept { return ::nl_langinfo(CODESET); }

inline constexpr int o_rdonly    = O_RDONLY;
inline constexpr int prot_read   = PROT_READ;
inline constexpr int map_private = MAP_PRIVATE;
inline constexpr int prot_write    = PROT_WRITE;
inline constexpr int map_anonymous = MAP_ANONYMOUS;
/// MAP_FAILED is `((void *)-1)`: a cast, so not a constant expression.
inline void *map_failed() noexcept { return MAP_FAILED; }

/// The width of the terminal on stderr into \p cols, when it says
/// (ProgressMeter). TIOCGWINSZ is a macro, and ioctl's request parameter is
/// `unsigned long` on glibc and `int` on musl.
inline void stderr_term_cols(int *cols) noexcept {
    struct winsize w;
    if (::ioctl(2, TIOCGWINSZ, &w) == 0 && w.ws_col > 0) { *cols = w.ws_col; }
}
#endif

/// Prefetch for reading into every cache level (`_mm_prefetch(p,
/// _MM_HINT_T0)` on x86, where the scanners used it). The builtin is the
/// same instruction there and the nearest equivalent elsewhere.
inline void prefetch_t0(const void *p) noexcept { __builtin_prefetch(p, 0, 3); }

/// Object-like macros Kairo code reads as values. LLVM_VERSION_MAJOR comes from
/// llvm-config.h (EmitIR's ABI note).
#ifdef LLVM_VERSION_MAJOR
inline constexpr int llvm_version_major() noexcept { return LLVM_VERSION_MAJOR; }
/// "23.1.6": the LLVM this tool is built against, which its runtimes must
/// match (SysrootManifest::toolchain_llvm_version, the llvm_version a staged root records).
inline const char *llvm_version_string() noexcept { return LLVM_VERSION_STRING; }
#endif
#if defined(KAIRO_VERSION_EXTERN)
/// build.py: the version is defined once, in the tool's meta object
/// (write_meta), not as a define on every TU. A define is a cc1 word, so it is
/// in every incremental object key, and it differs per tool and per day: the
/// tools could not share one object cache (Compiler/Spec/Incremental.md).
extern "C" const char *kairo_version_cstr() noexcept;
inline const char *version_string() noexcept { return kairo_version_cstr(); }
/// The LLVM fork revision the runtimes come from (build.py
/// runtimes_revision(), the same string Scripts/release/package.py writes to
/// share/kairo/runtimes/REVISION). ksys refuses a share tree whose REVISION
/// differs: its runtimes would not match this compiler's headers and ABI.
extern "C" const char *kairo_runtimes_revision_cstr() noexcept;
inline const char *runtimes_revision_string() noexcept { return kairo_runtimes_revision_cstr(); }
/// build.py build_id(): one hash of everything a build compiles the tools
/// from (sources, library, builder, LLVM, options), the same in every tool
/// of that build, so kairo and kcc share one object store directory. ""
/// where the build gave none.
extern "C" const char *kairo_build_id_cstr() noexcept;
inline const char *build_id_string() noexcept { return kairo_build_id_cstr(); }
#else
inline const char *version_string() noexcept { return "unknown"; }
inline const char *runtimes_revision_string() noexcept { return "unknown"; }
inline const char *build_id_string() noexcept { return ""; }
#endif

#if defined(__ARM_NEON)
/// NEON loads and stores as functions: arm_neon.h defines vld1q_u8 / vst1q_u8 as
/// macros (statement expressions over __builtin_neon_*), which ffi cannot call;
/// vdupq_n_u8 / vceqq_u8 are real inline functions and need nothing.
inline uint8x16_t neon_ld_u8(const uint8_t *p) noexcept { return vld1q_u8(p); }
inline void neon_st_u8(uint8_t *p, uint8x16_t v) noexcept { vst1q_u8(p, v); }
#endif

/// --- a copy of the process, to try something in and throw away -------------
///
/// A live check (Tooling/LiveCheck.k) keeps one checked graph. A text that
/// must not become part of it (a buffer that does not parse yet, a buffer
/// with a completion marker in it) is checked in a COPY of the process: the
/// copy re-checks the file as any edit is re-checked, reports, and ends; the
/// original never saw the text. fork() is the copy: copy-on-write, so its
/// cost is the page tables (milliseconds per GB) and the pages the re-check
/// touches. The copy has the calling thread only, which is all a re-check
/// in place uses (FrontendAction::refresh runs on its caller's thread), and
/// it must end through aside_exit: no destructor of the original's state may
/// run in it (scratch files, child processes, joins of threads it has not).
///
/// Windows has no fork: aside_fork() is -1 there and the callers fall back
/// (kals: the last good index answers, completion is a process per request).

/// 0 in the copy, its pid in the original, -1 when there is no copy to be had.
inline long long aside_fork() noexcept {
#if defined(_WIN32)
    return -1;
#else
    // Buffered output would be written by both.
    ::fflush(stdout);
    ::fflush(stderr);
    return (long long)::fork();
#endif
}

/// Ends the copy at once, with its buffered output written and nothing else.
[[noreturn]] inline void aside_exit(int code) noexcept {
    ::fflush(stdout);
    ::fflush(stderr);
    ::_exit(code);
}

/// How often aside_wait looks at the copy: half a millisecond, where a
/// re-check is tens of them.
inline constexpr long ASIDE_POLL_NS = 500000;

/// aside_poll's answer for a copy that has not ended.
inline constexpr int ASIDE_RUNNING = -3;

/// One look at the copy \p pid: its exit status (0 to 255), -1 when it ended
/// any other way, ASIDE_RUNNING while it runs.
inline int aside_poll(long long pid) noexcept {
#if defined(_WIN32)
    (void)pid;
    return -1;
#else
    int st = 0;
    pid_t r = ::waitpid((pid_t)pid, &st, WNOHANG);
    if (r == (pid_t)pid) {
        return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
    }

    // A signal that interrupts the call says nothing about the copy.
    return (r < 0 && errno != EINTR) ? -1 : ASIDE_RUNNING;
#endif
}

/// Ends the copy \p pid from the original.
inline void aside_kill(long long pid) noexcept {
#if defined(_WIN32)
    (void)pid;
#else
    int st = 0;
    ::kill((pid_t)pid, SIGKILL);
    // Reaped whatever interrupts the wait: an unreaped copy stays a
    // zombie for the life of this process.
    while (::waitpid((pid_t)pid, &st, 0) < 0 && errno == EINTR) {}
#endif
}

/// Waits for the copy \p pid, at most \p timeout_ms: aside_poll's answer, or
/// -2 when it was still running and has been killed.
inline int aside_wait(long long pid, int timeout_ms) noexcept {
#if defined(_WIN32)
    (void)pid;
    (void)timeout_ms;
    return -1;
#else
    struct timespec t0;
    ::clock_gettime(CLOCK_MONOTONIC, &t0);
    for (;;) {
        int rc = aside_poll(pid);
        if (rc != ASIDE_RUNNING) {
            return rc;
        }

        struct timespec now;
        ::clock_gettime(CLOCK_MONOTONIC, &now);
        long long ms = (long long)(now.tv_sec - t0.tv_sec) * 1000 + (now.tv_nsec - t0.tv_nsec) / 1000000;
        if (ms >= (long long)timeout_ms) {
            aside_kill(pid);
            return -2;
        }

        struct timespec nap = {0, ASIDE_POLL_NS};
        ::nanosleep(&nap, nullptr);
    }
#endif
}

/// The C streams as functions. stdout / stderr are macros on Darwin (__stdoutp) and
/// MinGW (__acrt_iob_func(1)), which ffi cannot name; a function returns what
/// the macro expands to on every libc.
inline FILE *std_out() noexcept { return stdout; }
inline FILE *std_err() noexcept { return stderr; }

}  // namespace kairo
