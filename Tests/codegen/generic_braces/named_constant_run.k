// A constant that is no plain literal, as an arm of an `if` or a `match` with an
// operator around it, in braces of a generic body: a name of an `eval` or a `const`, a
// call at compile time, a limit, a size, a value of an enum, a value parameter, the last
// of a row of names each worked out from the one before it. The field is wider in the
// specialization, and takes the number both types come to.

import std::io::println

eval  HALF:  f32      = 0.5
const KEPT:  f32      = 0.5
eval  MAYBE: f32?     = 0.5
eval  PAIR:  [f32; 2] = [0.5, 0.125]

const ROW_0: f32 = 0.5
const ROW_1      = ROW_0 + ROW_0 - ROW_0
const ROW_2      = ROW_1 + ROW_1 - ROW_1
const ROW_3      = ROW_2 + ROW_2 - ROW_2
const ROW_4      = ROW_3 + ROW_3 - ROW_3
const ROW_5      = ROW_4 + ROW_4 - ROW_4
const ROW_6      = ROW_5 + ROW_5 - ROW_5
const ROW_7      = ROW_6 + ROW_6 - ROW_6
const ROW_8      = ROW_7 + ROW_7 - ROW_7
const ROW_9      = ROW_8 + ROW_8 - ROW_8
const ROW_10     = ROW_9 + ROW_9 - ROW_9
const ROW_11     = ROW_10 + ROW_10 - ROW_10
const ROW_12     = ROW_11 + ROW_11 - ROW_11
const ROW_13     = ROW_12 + ROW_12 - ROW_12
const ROW_14     = ROW_13 + ROW_13 - ROW_13
const ROW_15     = ROW_14 + ROW_14 - ROW_14
const ROW_16     = ROW_15 + ROW_15 - ROW_15
const ROW_17     = ROW_16 + ROW_16 - ROW_16
const ROW_18     = ROW_17 + ROW_17 - ROW_17
const ROW_19     = ROW_18 + ROW_18 - ROW_18
const ROW_20     = ROW_19 + ROW_19 - ROW_19
const ROW_21     = ROW_20 + ROW_20 - ROW_20
const ROW_22     = ROW_21 + ROW_21 - ROW_21
const ROW_23     = ROW_22 + ROW_22 - ROW_22
const ROW_24     = ROW_23 + ROW_23 - ROW_23

enum Level { Low = 2, High = 7 }

struct Unit {
    eval         PART: f32 = 0.5
    static const HELD: f32 = 0.5
}

struct Point { var x: f32 = 0.0 }
eval ORIGIN: Point = Point { x: 0.5 }

eval fn halved(n: f32) -> f32 {
    return n / 2
}

struct <T> Half { var v: T; var a: f32; var b: f32; var c: f32; var d: f32 }
struct <T> Half<*T> { var v: *T; var a: f64; var b: f64; var c: f64; var d: f64 }
struct <T> Whole { var v: T; var a: i32; var b: i32; var c: i32; var d: i32 }
struct <T> Whole<*T> { var v: *T; var a: i64; var b: i64; var c: i64; var d: i64 }
struct <T> Small { var v: T; var a: i8; var b: i8; var c: i8; var d: i8 }
struct <T> Small<*T> { var v: *T; var a: i32; var b: i32; var c: i32; var d: i32 }

fn <T> eval_global(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => HALF else => 0.25),
        b: (if b => HALF else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => HALF default => 0.25 }),
        d: (match q { case 1 => HALF default => 0.25 }) + 1.5,
    }
}

fn <T> const_global(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => KEPT else => 0.25),
        b: (if b => KEPT else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => KEPT default => 0.25 }),
        d: (match q { case 1 => KEPT default => 0.25 }) + 1.5,
    }
}

fn <T> eval_local(t: T, b: bool, q: i32) -> Half<T> {
    eval own: f32 = 0.5
    return Half<T> {
        v: t,
        a: 1.5 + (if b => own else => 0.25),
        b: (if b => own else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => own default => 0.25 }),
        d: (match q { case 1 => own default => 0.25 }) + 1.5,
    }
}

fn <T> const_local(t: T, b: bool, q: i32) -> Half<T> {
    const own: f32 = 0.5
    return Half<T> {
        v: t,
        a: 1.5 + (if b => own else => 0.25),
        b: (if b => own else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => own default => 0.25 }),
        d: (match q { case 1 => own default => 0.25 }) + 1.5,
    }
}

fn <T> eval_member(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => Unit::PART else => 0.25),
        b: (if b => Unit::PART else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => Unit::PART default => 0.25 }),
        d: (match q { case 1 => Unit::PART default => 0.25 }) + 1.5,
    }
}

fn <T> const_member(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => Unit::HELD else => 0.25),
        b: (if b => Unit::HELD else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => Unit::HELD default => 0.25 }),
        d: (match q { case 1 => Unit::HELD default => 0.25 }) + 1.5,
    }
}

fn <T> eval_call(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => halved(1.0) else => 0.25),
        b: (if b => halved(1.0) else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => halved(1.0) default => 0.25 }),
        d: (match q { case 1 => halved(1.0) default => 0.25 }) + 1.5,
    }
}

fn <T> largest(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: (if b => f32::MAX else => f32::MIN) / 2,
        b: (if b => f32::MAX else => f32::MIN) / 2,
        c: (match q { case 1 => f32::MAX default => f32::MIN }) / 2,
        d: (match q { case 1 => f32::MAX default => f32::MIN }) / 2,
    }
}

fn <T> negated(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => -HALF else => 0.25),
        b: (if b => -HALF else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => -HALF default => 0.25 }),
        d: (match q { case 1 => -HALF default => 0.25 }) + 1.5,
    }
}

fn <T> parens(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => (HALF) else => 0.25),
        b: (if b => (HALF) else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => (HALF) default => 0.25 }),
        d: (match q { case 1 => (HALF) default => 0.25 }) + 1.5,
    }
}

fn <T> doubled(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => HALF * 2 else => 0.25),
        b: (if b => HALF * 2 else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => HALF * 2 default => 0.25 }),
        d: (match q { case 1 => HALF * 2 default => 0.25 }) + 1.5,
    }
}

fn <T> worked_out(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => (KEPT * 2 - HALF) else => 0.25),
        b: (if b => (KEPT * 2 - HALF) else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => (KEPT * 2 - HALF) default => 0.25 }),
        d: (match q { case 1 => (KEPT * 2 - HALF) default => 0.25 }) + 1.5,
    }
}

fn <T> suffix(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => 0.5f32 else => 0.25),
        b: (if b => 0.5f32 else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => 0.5f32 default => 0.25 }),
        d: (match q { case 1 => 0.5f32 default => 0.25 }) + 1.5,
    }
}

fn <T> casted(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => (0.5 as f32) else => 0.25),
        b: (if b => (0.5 as f32) else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => (0.5 as f32) default => 0.25 }),
        d: (match q { case 1 => (0.5 as f32) default => 0.25 }) + 1.5,
    }
}

fn <T> cast_kept(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => (KEPT as f32) else => 0.25),
        b: (if b => (KEPT as f32) else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => (KEPT as f32) default => 0.25 }),
        d: (match q { case 1 => (KEPT as f32) default => 0.25 }) + 1.5,
    }
}

fn <T> field(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => ORIGIN.x else => 0.25),
        b: (if b => ORIGIN.x else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => ORIGIN.x default => 0.25 }),
        d: (match q { case 1 => ORIGIN.x default => 0.25 }) + 1.5,
    }
}

fn <T> element(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => PAIR[0] else => 0.25),
        b: (if b => PAIR[0] else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => PAIR[0] default => 0.25 }),
        d: (match q { case 1 => PAIR[0] default => 0.25 }) + 1.5,
    }
}

fn <T> nullable(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => (MAYBE ?? 0.125) else => 0.25),
        b: (if b => (MAYBE ?? 0.125) else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => (MAYBE ?? 0.125) default => 0.25 }),
        d: (match q { case 1 => (MAYBE ?? 0.125) default => 0.25 }) + 1.5,
    }
}

fn <T> enum_real(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => (Level::High as i32 as f32) else => 0.25),
        b: (if b => (Level::High as i32 as f32) else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => (Level::High as i32 as f32) default => 0.25 }),
        d: (match q { case 1 => (Level::High as i32 as f32) default => 0.25 }) + 1.5,
    }
}

fn <T> enum_whole(t: T, b: bool, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        a: 1 + (if b => (Level::High as i32) else => 3),
        b: (if b => (Level::High as i32) else => 3) + 1,
        c: 1 + (match q { case 1 => (Level::High as i32) default => 3 }),
        d: (match q { case 1 => (Level::High as i32) default => 3 }) + 1,
    }
}

fn <T, eval N: i32> param(t: T, b: bool, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        a: 1 + (if b => N else => 3),
        b: (if b => N else => 3) + 1,
        c: 1 + (match q { case 1 => N default => 3 }),
        d: (match q { case 1 => N default => 3 }) + 1,
    }
}

fn <T> size_of(t: T, b: bool, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        a: 1 + (if b => sizeof(i64) as i32 else => 3),
        b: (if b => sizeof(i64) as i32 else => 3) + 1,
        c: 1 + (match q { case 1 => sizeof(i64) as i32 default => 3 }),
        d: (match q { case 1 => sizeof(i64) as i32 default => 3 }) + 1,
    }
}

fn <T> align_of(t: T, b: bool, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        a: 1 + (if b => alignof(i16) as i32 else => 3),
        b: (if b => alignof(i16) as i32 else => 3) + 1,
        c: 1 + (match q { case 1 => alignof(i16) as i32 default => 3 }),
        d: (match q { case 1 => alignof(i16) as i32 default => 3 }) + 1,
    }
}

fn <T> size_of_param(t: T, b: bool, q: i32) -> Whole<T> {
    return Whole<T> {
        v: t,
        a: 1 + (if b => sizeof(T) as i32 else => 3),
        b: (if b => sizeof(T) as i32 else => 3) + 1,
        c: 1 + (match q { case 1 => sizeof(T) as i32 default => 3 }),
        d: (match q { case 1 => sizeof(T) as i32 default => 3 }) + 1,
    }
}

fn <T> last_of_row(t: T, b: bool, q: i32) -> Half<T> {
    return Half<T> {
        v: t,
        a: 1.5 + (if b => ROW_24 else => 0.25),
        b: (if b => ROW_24 else => 0.25) + 1.5,
        c: 1.5 + (match q { case 1 => ROW_24 default => 0.25 }),
        d: (match q { case 1 => ROW_24 default => 0.25 }) + 1.5,
    }
}

fn <T> most(t: T, b: bool, q: i32) -> Small<T> {
    return Small<T> {
        v: t,
        a: 1 - (if b => i8::MAX else => 3),
        b: 1 - (if b => i8::MAX else => 3),
        c: 1 - (match q { case 1 => i8::MAX default => 3 }),
        d: 1 - (match q { case 1 => i8::MAX default => 3 }),
    }
}

fn main() -> i32 {
    var y:            i32 = 3
    var eval_global_a     = eval_global(&y, true, 1)
    var eval_global_b     = eval_global(&y, false, 2)
    println(
        f"eval_global {eval_global_a.a} {eval_global_a.b} {eval_global_a.c} {eval_global_a.d}",
    )

    println(
        f"eval_global {eval_global_b.a} {eval_global_b.b} {eval_global_b.c} {eval_global_b.d}",
    )

    var const_global_a = const_global(&y, true, 1)
    var const_global_b = const_global(&y, false, 2)
    println(
        f"const_global {const_global_a.a} {const_global_a.b} {const_global_a.c} {const_global_a.d}",
    )

    println(
        f"const_global {const_global_b.a} {const_global_b.b} {const_global_b.c} {const_global_b.d}",
    )

    var eval_local_a = eval_local(&y, true, 1)
    var eval_local_b = eval_local(&y, false, 2)
    println(
        f"eval_local {eval_local_a.a} {eval_local_a.b} {eval_local_a.c} {eval_local_a.d}",
    )

    println(
        f"eval_local {eval_local_b.a} {eval_local_b.b} {eval_local_b.c} {eval_local_b.d}",
    )

    var const_local_a = const_local(&y, true, 1)
    var const_local_b = const_local(&y, false, 2)
    println(
        f"const_local {const_local_a.a} {const_local_a.b} {const_local_a.c} {const_local_a.d}",
    )

    println(
        f"const_local {const_local_b.a} {const_local_b.b} {const_local_b.c} {const_local_b.d}",
    )

    var eval_member_a = eval_member(&y, true, 1)
    var eval_member_b = eval_member(&y, false, 2)
    println(
        f"eval_member {eval_member_a.a} {eval_member_a.b} {eval_member_a.c} {eval_member_a.d}",
    )

    println(
        f"eval_member {eval_member_b.a} {eval_member_b.b} {eval_member_b.c} {eval_member_b.d}",
    )

    var const_member_a = const_member(&y, true, 1)
    var const_member_b = const_member(&y, false, 2)
    println(
        f"const_member {const_member_a.a} {const_member_a.b} {const_member_a.c} {const_member_a.d}",
    )

    println(
        f"const_member {const_member_b.a} {const_member_b.b} {const_member_b.c} {const_member_b.d}",
    )

    var eval_call_a = eval_call(&y, true, 1)
    var eval_call_b = eval_call(&y, false, 2)
    println(
        f"eval_call {eval_call_a.a} {eval_call_a.b} {eval_call_a.c} {eval_call_a.d}",
    )

    println(
        f"eval_call {eval_call_b.a} {eval_call_b.b} {eval_call_b.c} {eval_call_b.d}",
    )

    var largest_a = largest(&y, true, 1)
    var largest_b = largest(&y, false, 2)
    println(f"largest {largest_a.a} {largest_a.b} {largest_a.c} {largest_a.d}")
    println(f"largest {largest_b.a} {largest_b.b} {largest_b.c} {largest_b.d}")

    var negated_a = negated(&y, true, 1)
    var negated_b = negated(&y, false, 2)
    println(f"negated {negated_a.a} {negated_a.b} {negated_a.c} {negated_a.d}")
    println(f"negated {negated_b.a} {negated_b.b} {negated_b.c} {negated_b.d}")

    var parens_a = parens(&y, true, 1)
    var parens_b = parens(&y, false, 2)
    println(f"parens {parens_a.a} {parens_a.b} {parens_a.c} {parens_a.d}")
    println(f"parens {parens_b.a} {parens_b.b} {parens_b.c} {parens_b.d}")

    var doubled_a = doubled(&y, true, 1)
    var doubled_b = doubled(&y, false, 2)
    println(f"doubled {doubled_a.a} {doubled_a.b} {doubled_a.c} {doubled_a.d}")
    println(f"doubled {doubled_b.a} {doubled_b.b} {doubled_b.c} {doubled_b.d}")

    var worked_out_a = worked_out(&y, true, 1)
    var worked_out_b = worked_out(&y, false, 2)
    println(
        f"worked_out {worked_out_a.a} {worked_out_a.b} {worked_out_a.c} {worked_out_a.d}",
    )

    println(
        f"worked_out {worked_out_b.a} {worked_out_b.b} {worked_out_b.c} {worked_out_b.d}",
    )

    var suffix_a = suffix(&y, true, 1)
    var suffix_b = suffix(&y, false, 2)
    println(f"suffix {suffix_a.a} {suffix_a.b} {suffix_a.c} {suffix_a.d}")
    println(f"suffix {suffix_b.a} {suffix_b.b} {suffix_b.c} {suffix_b.d}")

    var casted_a = casted(&y, true, 1)
    var casted_b = casted(&y, false, 2)
    println(f"casted {casted_a.a} {casted_a.b} {casted_a.c} {casted_a.d}")
    println(f"casted {casted_b.a} {casted_b.b} {casted_b.c} {casted_b.d}")

    var cast_kept_a = cast_kept(&y, true, 1)
    var cast_kept_b = cast_kept(&y, false, 2)
    println(
        f"cast_kept {cast_kept_a.a} {cast_kept_a.b} {cast_kept_a.c} {cast_kept_a.d}",
    )

    println(
        f"cast_kept {cast_kept_b.a} {cast_kept_b.b} {cast_kept_b.c} {cast_kept_b.d}",
    )

    var field_a = field(&y, true, 1)
    var field_b = field(&y, false, 2)
    println(f"field {field_a.a} {field_a.b} {field_a.c} {field_a.d}")
    println(f"field {field_b.a} {field_b.b} {field_b.c} {field_b.d}")

    var element_a = element(&y, true, 1)
    var element_b = element(&y, false, 2)
    println(f"element {element_a.a} {element_a.b} {element_a.c} {element_a.d}")
    println(f"element {element_b.a} {element_b.b} {element_b.c} {element_b.d}")

    var nullable_a = nullable(&y, true, 1)
    var nullable_b = nullable(&y, false, 2)
    println(
        f"nullable {nullable_a.a} {nullable_a.b} {nullable_a.c} {nullable_a.d}",
    )

    println(
        f"nullable {nullable_b.a} {nullable_b.b} {nullable_b.c} {nullable_b.d}",
    )

    var enum_real_a = enum_real(&y, true, 1)
    var enum_real_b = enum_real(&y, false, 2)
    println(
        f"enum_real {enum_real_a.a} {enum_real_a.b} {enum_real_a.c} {enum_real_a.d}",
    )

    println(
        f"enum_real {enum_real_b.a} {enum_real_b.b} {enum_real_b.c} {enum_real_b.d}",
    )

    var enum_whole_a = enum_whole(&y, true, 1)
    var enum_whole_b = enum_whole(&y, false, 2)
    println(
        f"enum_whole {enum_whole_a.a} {enum_whole_a.b} {enum_whole_a.c} {enum_whole_a.d}",
    )

    println(
        f"enum_whole {enum_whole_b.a} {enum_whole_b.b} {enum_whole_b.c} {enum_whole_b.d}",
    )

    var param_a = param<*i32, 5>(&y, true, 1)
    var param_b = param<*i32, 5>(&y, false, 2)
    println(f"param {param_a.a} {param_a.b} {param_a.c} {param_a.d}")
    println(f"param {param_b.a} {param_b.b} {param_b.c} {param_b.d}")

    var size_of_a = size_of(&y, true, 1)
    var size_of_b = size_of(&y, false, 2)
    println(f"size_of {size_of_a.a} {size_of_a.b} {size_of_a.c} {size_of_a.d}")
    println(f"size_of {size_of_b.a} {size_of_b.b} {size_of_b.c} {size_of_b.d}")

    var align_of_a = align_of(&y, true, 1)
    var align_of_b = align_of(&y, false, 2)
    println(
        f"align_of {align_of_a.a} {align_of_a.b} {align_of_a.c} {align_of_a.d}",
    )

    println(
        f"align_of {align_of_b.a} {align_of_b.b} {align_of_b.c} {align_of_b.d}",
    )

    var size_of_param_a = size_of_param(&y, true, 1)
    var size_of_param_b = size_of_param(&y, false, 2)
    println(
        f"size_of_param {size_of_param_a.a} {size_of_param_a.b} {size_of_param_a.c} {size_of_param_a.d}",
    )

    println(
        f"size_of_param {size_of_param_b.a} {size_of_param_b.b} {size_of_param_b.c} {size_of_param_b.d}",
    )

    var most_a = most(&y, true, 1)
    var most_b = most(&y, false, 2)
    println(f"most {most_a.a} {most_a.b} {most_a.c} {most_a.d}")
    println(f"most {most_b.a} {most_b.b} {most_b.c} {most_b.d}")

    var row_a = last_of_row(&y, true, 1)
    var row_b = last_of_row(&y, false, 2)
    println(f"row {row_a.a} {row_a.b} {row_a.c} {row_a.d}")
    println(f"row {row_b.a} {row_b.b} {row_b.c} {row_b.d}")

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      eval_global 2 2 2 2
// OUT-NEXT: eval_global 1.75 1.75 1.75 1.75
// OUT-NEXT: const_global 2 2 2 2
// OUT-NEXT: const_global 1.75 1.75 1.75 1.75
// OUT-NEXT: eval_local 2 2 2 2
// OUT-NEXT: eval_local 1.75 1.75 1.75 1.75
// OUT-NEXT: const_local 2 2 2 2
// OUT-NEXT: const_local 1.75 1.75 1.75 1.75
// OUT-NEXT: eval_member 2 2 2 2
// OUT-NEXT: eval_member 1.75 1.75 1.75 1.75
// OUT-NEXT: const_member 2 2 2 2
// OUT-NEXT: const_member 1.75 1.75 1.75 1.75
// OUT-NEXT: eval_call 2 2 2 2
// OUT-NEXT: eval_call 1.75 1.75 1.75 1.75
// OUT-NEXT: largest 1.7014117331926443e+38 1.7014117331926443e+38 1.7014117331926443e+38 1.7014117331926443e+38
// OUT-NEXT: largest -1.7014117331926443e+38 -1.7014117331926443e+38 -1.7014117331926443e+38 -1.7014117331926443e+38
// OUT-NEXT: negated 1 1 1 1
// OUT-NEXT: negated 1.75 1.75 1.75 1.75
// OUT-NEXT: parens 2 2 2 2
// OUT-NEXT: parens 1.75 1.75 1.75 1.75
// OUT-NEXT: doubled 2.5 2.5 2.5 2.5
// OUT-NEXT: doubled 1.75 1.75 1.75 1.75
// OUT-NEXT: worked_out 2 2 2 2
// OUT-NEXT: worked_out 1.75 1.75 1.75 1.75
// OUT-NEXT: suffix 2 2 2 2
// OUT-NEXT: suffix 1.75 1.75 1.75 1.75
// OUT-NEXT: casted 2 2 2 2
// OUT-NEXT: casted 1.75 1.75 1.75 1.75
// OUT-NEXT: cast_kept 2 2 2 2
// OUT-NEXT: cast_kept 1.75 1.75 1.75 1.75
// OUT-NEXT: field 2 2 2 2
// OUT-NEXT: field 1.75 1.75 1.75 1.75
// OUT-NEXT: element 2 2 2 2
// OUT-NEXT: element 1.75 1.75 1.75 1.75
// OUT-NEXT: nullable 2 2 2 2
// OUT-NEXT: nullable 1.75 1.75 1.75 1.75
// OUT-NEXT: enum_real 8.5 8.5 8.5 8.5
// OUT-NEXT: enum_real 1.75 1.75 1.75 1.75
// OUT-NEXT: enum_whole 8 8 8 8
// OUT-NEXT: enum_whole 4 4 4 4
// OUT-NEXT: param 6 6 6 6
// OUT-NEXT: param 4 4 4 4
// OUT-NEXT: size_of 9 9 9 9
// OUT-NEXT: size_of 4 4 4 4
// OUT-NEXT: align_of 3 3 3 3
// OUT-NEXT: align_of 4 4 4 4
// OUT-NEXT: size_of_param 9 9 9 9
// OUT-NEXT: size_of_param 4 4 4 4
// OUT-NEXT: most -126 -126 -126 -126
// OUT-NEXT: most -2 -2 -2 -2
// OUT-NEXT: row 2 2 2 2
// OUT-NEXT: row 1.75 1.75 1.75 1.75
