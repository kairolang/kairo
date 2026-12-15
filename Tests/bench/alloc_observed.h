#pragma once
// The same compiler barrier alloc.cc uses: the pointer escapes, so the
// allocation cannot be removed.
inline void bench_keep(void* p) { asm volatile("" :: "r"(p) : "memory"); }
