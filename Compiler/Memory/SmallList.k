/// --- The Kairo Project --------------------------- Memory/SmallList.k --- ///
///
///   push_small: append to a list that usually keeps one element.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// Appends `x` to `v`. The first element gets a block of its own size: a
/// vector's first block otherwise holds 64 bytes of elements (eight
/// pointers), and the hash buckets and per-entry lists this is for mostly
/// keep one, one list per canonical type, instance or extension target. A
/// second element grows the block as a push does.
pub fn <T impl Copyable> push_small(v: *[T], const x: T) {
    if v->capacity() == 0 {
        *v = Vector<T>::filled(1, x)
        return
    }

    v->push(x)
}
