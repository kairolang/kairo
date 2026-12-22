// Counts the process heap's live blocks by mimalloc's heap walk, exited
// threads' blocks included. Declared by hand: a program's include path has no
// mimalloc.h.
#pragma once
#include <cstddef>

extern "C" {
typedef struct mi_heap_s mi_heap_t;
typedef bool(mi_block_visit_fun)(const mi_heap_t* heap, const void* area, void* block, std::size_t size, void* arg);
mi_heap_t* mi_heap_main(void) noexcept;
bool       mi_heap_visit_blocks(mi_heap_t* heap, bool visit_blocks, mi_block_visit_fun* visitor, void* arg) noexcept;
void       mi_collect(bool force) noexcept;
}

inline bool heap_blocks_one(const mi_heap_t*, const void*, void* block, std::size_t, void* arg) noexcept {
    if (block != nullptr) { ++*static_cast<std::size_t*>(arg); }
    return true;
}

inline std::size_t heap_blocks() noexcept {
    std::size_t n = 0;
    mi_collect(true);
    mi_heap_visit_blocks(mi_heap_main(), true, heap_blocks_one, &n);
    return n;
}
