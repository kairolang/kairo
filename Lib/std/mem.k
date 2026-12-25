/// --- The Kairo Project -------------------------------- Lib/std/mem.k --- ///
///
///   Heap allocation, re-exported from Lib/builtin/base/alloc.k. Memory is
///   allocated and freed with the allocation attributes (@create, @destroy,
///   @alloc, @free, @resize, ...), which have no function form; this module
///   holds the allocator interfaces and the helpers that are not attributes.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// Heap allocation API, re-exported from `builtin::base::alloc`. Memory is allocated and
/// freed with the allocation attributes (`@create T(args)`, `@destroy p`, `@alloc`, `@free`,
/// `@resize`, ...), which have no function form.
///
/// The functions without an `_in` suffix use the allocator in effect: the innermost open
/// allocator scope (`@allocator`) on this thread, otherwise `Global`. The
/// `*_in<.., A>` functions name the allocator `A` explicitly. Each re-exported item is documented
/// in the core library reference.
pub import builtin::base::alloc::{
    Allocator,
    ArenaAllocator,
    FullAllocator,
    Global,
    Reallocator,
    Resizer,
    ScopedAllocator,
    ScopedFullAllocator,
    System,
    Uninitialized,
    UninitializedSlice,
    ZeroAllocator,
    destroy_in,
    destroy_slice,
    destroy_slice_in,
    oom,
    realloc_by_copy,
    release_in,
    set_oom_handler,
    uninitialized_from,
}
