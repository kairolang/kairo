#pragma once
// KAIRO_HASH_SEED pins the seed the library's tables start from
namespace builtin::base::hash { unsigned long process_seed() noexcept; }
inline bool seed_is_pinned() {
    return builtin::base::hash::process_seed() == 0x243f6a8885a308d3ul;
}
