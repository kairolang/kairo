/// --- The Kairo Project ------------------------ Optimize/FieldOrder.k --- ///
///
/// The order a record's fields are stored in, as arithmetic over their
/// sizes and alignments: the one picker the layout and the padding lint
/// share.
///
///   \detail
///     A record is laid out field by field, each at its alignment, so a
///     narrow field ahead of a wider one leaves a gap:
///
///         struct S { var a: u8; var b: u64; var c: u8 }   // 24 bytes as declared
///                                                         // stored b, a, c: 16
///
///     field_order_pick places the fields one at a time: of the fields
///     still to place, the one that needs the least padding at the current
///     offset, then the widest alignment, then the largest size, then the
///     one declared first. From offset 0 that is the fields sorted by
///     alignment, then size, both descending, equal fields in declared
///     order; behind a tag (an enum payload) it fills the gap after the tag
///     first.
///
///     Not every field may move. A field is Free, or a Barrier: one whose
///     default member initializer runs code, or whose type runs code to
///     build or destroy a value. A default may read the fields declared
///     before it, defaults run in storage order, and fields are built in
///     storage order and destroyed in reverse, so no field crosses a
///     Barrier in either direction: the fields between two Barriers are
///     ordered among themselves.
///
///     Nothing here says whether an order is used: the caller compares
///     field_order_size of the pick with the declared order's and keeps
///     the declared one unless the pick is smaller
///     (EnumLayoutQuery::field_plan).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// A field with no order to keep against the others.
pub fn field_free() -> u8 {
    return 0
}

/// A field no other field crosses (file header).
pub fn field_barrier() -> u8 {
    return 1
}

pub fn field_order_round(n: u64, a: u64) -> u64 {
    if a <= 1 {
        return n
    }

    return (n + a - 1) / a * a
}

/// The fields in declared order: 0, 1, .. n - 1.
pub fn field_order_declared(n: usize) -> [usize] {
    var out: [usize]
    for var i: usize = 0; i < n; ++i {
        out.push(i)
    }

    return out
}

/// The size of the fields laid out in `order` from offset `start`, where
/// the alignment so far is `sal`: each at its alignment, the whole rounded
/// to the widest.
pub fn field_order_size(const order:  [usize],
                        const sizes:  [u64],
                        const aligns: [u64],
                        start:        u64,
                        sal:          u64) -> u64 {
    var off = start
    var al  = sal
    for var i: usize = 0; i < order.size(); ++i {
        var k = order[i]
        off = field_order_round(off, aligns[k]) + sizes[k]
        if aligns[k] > al {
            al = aligns[k]
        }
    }

    return field_order_round(off, al)
}

/// The order the fields are placed in from offset `start` (file header).
/// `kinds` is field_free() or field_barrier() per field.
pub fn field_order_pick(const kinds:  [u8],
                        const sizes:  [u64],
                        const aligns: [u64],
                        start:        u64) -> [usize] {
    var out:  [usize]
    var off           = start
    var from: usize   = 0
    while from < kinds.size() {
        if kinds[from] == field_barrier() {
            out.push(from)
            off = field_order_round(off, aligns[from]) + sizes[from]
            from += 1
            continue
        }

        var to = from
        while to < kinds.size() && kinds[to] != field_barrier() {
            to += 1
        }

        var placed: [u8]
        for var i: usize = from; i < to; ++i {
            placed.push(0)
        }

        for var n: usize = from; n < to; ++n {
            var best     = usize::MAX
            var pad: u64 = 0
            for var i: usize = from; i < to; ++i {
                if placed[i - from] != 0 {
                    continue
                }

                var p = field_order_round(off, aligns[i]) - off
                if best == usize::MAX
                    || p < pad
                    || (p == pad
                        && (aligns[i] > aligns[best]
                            || (aligns[i] == aligns[best] && sizes[i] > sizes[best]))) {
                    best = i
                    pad  = p
                }
            }

            placed[best - from] = 1
            out.push(best)
            off = off + pad + sizes[best]
        }

        from = to
    }

    return out
}
