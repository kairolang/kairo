// Untyped constants in braces of a generic body are worked out in the type of the
// field that takes them, for whichever declaration of the record serves the
// instance: each leaf is read at that type and the arithmetic done there, as in
// braces of a concrete struct. Each group prints the concrete struct first, then
// an aggregate and a class with a constructor.

import std::io::println

struct FaC {
    var v0:  f32 = 0.0
    var v1:  f32 = 0.0
    var v2:  f32 = 0.0
    var v3:  f32 = 0.0
    var v4:  f32 = 0.0
    var v5:  f32 = 0.0
    var v6:  f32 = 0.0
    var v7:  f32 = 0.0
    var v8:  f32 = 0.0
    var v9:  f32 = 0.0
    var v10: f32 = 0.0
}

struct <T> Fa {
    var v0:  f64 = 0.0
    var v1:  f64 = 0.0
    var v2:  f64 = 0.0
    var v3:  f64 = 0.0
    var v4:  f64 = 0.0
    var v5:  f64 = 0.0
    var v6:  f64 = 0.0
    var v7:  f64 = 0.0
    var v8:  f64 = 0.0
    var v9:  f64 = 0.0
    var v10: f64 = 0.0
}

struct <> Fa<bool> {
    var v0:  f32 = 0.0
    var v1:  f32 = 0.0
    var v2:  f32 = 0.0
    var v3:  f32 = 0.0
    var v4:  f32 = 0.0
    var v5:  f32 = 0.0
    var v6:  f32 = 0.0
    var v7:  f32 = 0.0
    var v8:  f32 = 0.0
    var v9:  f32 = 0.0
    var v10: f32 = 0.0
}

struct <T> Fa<*T> {
    var v0:  f32 = 0.0
    var v1:  f32 = 0.0
    var v2:  f32 = 0.0
    var v3:  f32 = 0.0
    var v4:  f32 = 0.0
    var v5:  f32 = 0.0
    var v6:  f32 = 0.0
    var v7:  f32 = 0.0
    var v8:  f32 = 0.0
    var v9:  f32 = 0.0
    var v10: f32 = 0.0
    fn Fa(self, n: i32) { }
}

fn <T> fa(t: T, k: bool) -> Fa<T> {
    return Fa<T> {
        v0:  0.1,
        v1:  1.0 / 3.0,
        v2:  2.0 * 3.14159,
        v3:  if k => 0.1 else => 0.2,
        v4:  -0.1,
        v5:  1,
        v6:  1 + 2,
        v7:  1.5 + 2.0,
        v8:  2 * 3,
        v9:  1 / 2,
        v10: if k => 0.5 else => 0.25,
    }
}

fn fa_text(k: bool) {
    var z: i32 = 0
    {
        var p = FaC {
            v0:  0.1,
            v1:  1.0 / 3.0,
            v2:  2.0 * 3.14159,
            v3:  if k => 0.1 else => 0.2,
            v4:  -0.1,
            v5:  1,
            v6:  1 + 2,
            v7:  1.5 + 2.0,
            v8:  2 * 3,
            v9:  1 / 2,
            v10: if k => 0.5 else => 0.25,
        }

        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }

    {
        var p = fa(true, k)
        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }

    {
        var p = fa(&z, k)
        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }
}

struct FbC {
    var v0:  f32 = 0.0
    var v1:  f32 = 0.0
    var v2:  f32 = 0.0
    var v3:  f32 = 0.0
    var v4:  f32 = 0.0
    var v5:  f32 = 0.0
    var v6:  f32 = 0.0
    var v7:  f32 = 0.0
    var v8:  f32 = 0.0
    var v9:  f32 = 0.0
    var v10: f32 = 0.0
}

struct <T> Fb {
    var v0:  f16 = 0.0
    var v1:  f16 = 0.0
    var v2:  f16 = 0.0
    var v3:  f16 = 0.0
    var v4:  f16 = 0.0
    var v5:  f16 = 0.0
    var v6:  f16 = 0.0
    var v7:  f16 = 0.0
    var v8:  f16 = 0.0
    var v9:  f16 = 0.0
    var v10: f16 = 0.0
}

struct <> Fb<bool> {
    var v0:  f32 = 0.0
    var v1:  f32 = 0.0
    var v2:  f32 = 0.0
    var v3:  f32 = 0.0
    var v4:  f32 = 0.0
    var v5:  f32 = 0.0
    var v6:  f32 = 0.0
    var v7:  f32 = 0.0
    var v8:  f32 = 0.0
    var v9:  f32 = 0.0
    var v10: f32 = 0.0
}

struct <T> Fb<*T> {
    var v0:  f32 = 0.0
    var v1:  f32 = 0.0
    var v2:  f32 = 0.0
    var v3:  f32 = 0.0
    var v4:  f32 = 0.0
    var v5:  f32 = 0.0
    var v6:  f32 = 0.0
    var v7:  f32 = 0.0
    var v8:  f32 = 0.0
    var v9:  f32 = 0.0
    var v10: f32 = 0.0
    fn Fb(self, n: i32) { }
}

fn <T> fb(t: T, k: bool) -> Fb<T> {
    return Fb<T> {
        v0:  0.1,
        v1:  1.0 / 3.0,
        v2:  2.0 * 3.14159,
        v3:  if k => 0.1 else => 0.2,
        v4:  -0.1,
        v5:  1,
        v6:  1 + 2,
        v7:  1.5 + 2.0,
        v8:  2 * 3,
        v9:  1 / 2,
        v10: if k => 0.5 else => 0.25,
    }
}

fn fb_text(k: bool) {
    var z: i32 = 0
    {
        var p = FbC {
            v0:  0.1,
            v1:  1.0 / 3.0,
            v2:  2.0 * 3.14159,
            v3:  if k => 0.1 else => 0.2,
            v4:  -0.1,
            v5:  1,
            v6:  1 + 2,
            v7:  1.5 + 2.0,
            v8:  2 * 3,
            v9:  1 / 2,
            v10: if k => 0.5 else => 0.25,
        }

        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }

    {
        var p = fb(true, k)
        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }

    {
        var p = fb(&z, k)
        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }
}

struct FcC {
    var v0:  f64 = 0.0
    var v1:  f64 = 0.0
    var v2:  f64 = 0.0
    var v3:  f64 = 0.0
    var v4:  f64 = 0.0
    var v5:  f64 = 0.0
    var v6:  f64 = 0.0
    var v7:  f64 = 0.0
    var v8:  f64 = 0.0
    var v9:  f64 = 0.0
    var v10: f64 = 0.0
}

struct <T> Fc {
    var v0:  f32 = 0.0
    var v1:  f32 = 0.0
    var v2:  f32 = 0.0
    var v3:  f32 = 0.0
    var v4:  f32 = 0.0
    var v5:  f32 = 0.0
    var v6:  f32 = 0.0
    var v7:  f32 = 0.0
    var v8:  f32 = 0.0
    var v9:  f32 = 0.0
    var v10: f32 = 0.0
}

struct <> Fc<bool> {
    var v0:  f64 = 0.0
    var v1:  f64 = 0.0
    var v2:  f64 = 0.0
    var v3:  f64 = 0.0
    var v4:  f64 = 0.0
    var v5:  f64 = 0.0
    var v6:  f64 = 0.0
    var v7:  f64 = 0.0
    var v8:  f64 = 0.0
    var v9:  f64 = 0.0
    var v10: f64 = 0.0
}

struct <T> Fc<*T> {
    var v0:  f64 = 0.0
    var v1:  f64 = 0.0
    var v2:  f64 = 0.0
    var v3:  f64 = 0.0
    var v4:  f64 = 0.0
    var v5:  f64 = 0.0
    var v6:  f64 = 0.0
    var v7:  f64 = 0.0
    var v8:  f64 = 0.0
    var v9:  f64 = 0.0
    var v10: f64 = 0.0
    fn Fc(self, n: i32) { }
}

fn <T> fc(t: T, k: bool) -> Fc<T> {
    return Fc<T> {
        v0:  0.1,
        v1:  1.0 / 3.0,
        v2:  2.0 * 3.14159,
        v3:  if k => 0.1 else => 0.2,
        v4:  -0.1,
        v5:  1,
        v6:  1 + 2,
        v7:  1.5 + 2.0,
        v8:  2 * 3,
        v9:  1 / 2,
        v10: if k => 0.5 else => 0.25,
    }
}

fn fc_text(k: bool) {
    var z: i32 = 0
    {
        var p = FcC {
            v0:  0.1,
            v1:  1.0 / 3.0,
            v2:  2.0 * 3.14159,
            v3:  if k => 0.1 else => 0.2,
            v4:  -0.1,
            v5:  1,
            v6:  1 + 2,
            v7:  1.5 + 2.0,
            v8:  2 * 3,
            v9:  1 / 2,
            v10: if k => 0.5 else => 0.25,
        }

        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }

    {
        var p = fc(true, k)
        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }

    {
        var p = fc(&z, k)
        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }
}

struct FdC {
    var v0:  f16 = 0.0
    var v1:  f16 = 0.0
    var v2:  f16 = 0.0
    var v3:  f16 = 0.0
    var v4:  f16 = 0.0
    var v5:  f16 = 0.0
    var v6:  f16 = 0.0
    var v7:  f16 = 0.0
    var v8:  f16 = 0.0
    var v9:  f16 = 0.0
    var v10: f16 = 0.0
}

struct <T> Fd {
    var v0:  f32 = 0.0
    var v1:  f32 = 0.0
    var v2:  f32 = 0.0
    var v3:  f32 = 0.0
    var v4:  f32 = 0.0
    var v5:  f32 = 0.0
    var v6:  f32 = 0.0
    var v7:  f32 = 0.0
    var v8:  f32 = 0.0
    var v9:  f32 = 0.0
    var v10: f32 = 0.0
}

struct <> Fd<bool> {
    var v0:  f16 = 0.0
    var v1:  f16 = 0.0
    var v2:  f16 = 0.0
    var v3:  f16 = 0.0
    var v4:  f16 = 0.0
    var v5:  f16 = 0.0
    var v6:  f16 = 0.0
    var v7:  f16 = 0.0
    var v8:  f16 = 0.0
    var v9:  f16 = 0.0
    var v10: f16 = 0.0
}

struct <T> Fd<*T> {
    var v0:  f16 = 0.0
    var v1:  f16 = 0.0
    var v2:  f16 = 0.0
    var v3:  f16 = 0.0
    var v4:  f16 = 0.0
    var v5:  f16 = 0.0
    var v6:  f16 = 0.0
    var v7:  f16 = 0.0
    var v8:  f16 = 0.0
    var v9:  f16 = 0.0
    var v10: f16 = 0.0
    fn Fd(self, n: i32) { }
}

fn <T> fd(t: T, k: bool) -> Fd<T> {
    return Fd<T> {
        v0:  0.1,
        v1:  1.0 / 3.0,
        v2:  2.0 * 3.14159,
        v3:  if k => 0.1 else => 0.2,
        v4:  -0.1,
        v5:  1,
        v6:  1 + 2,
        v7:  1.5 + 2.0,
        v8:  2 * 3,
        v9:  1 / 2,
        v10: if k => 0.5 else => 0.25,
    }
}

fn fd_text(k: bool) {
    var z: i32 = 0
    {
        var p = FdC {
            v0:  0.1,
            v1:  1.0 / 3.0,
            v2:  2.0 * 3.14159,
            v3:  if k => 0.1 else => 0.2,
            v4:  -0.1,
            v5:  1,
            v6:  1 + 2,
            v7:  1.5 + 2.0,
            v8:  2 * 3,
            v9:  1 / 2,
            v10: if k => 0.5 else => 0.25,
        }

        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }

    {
        var p = fd(true, k)
        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }

    {
        var p = fd(&z, k)
        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }
}

struct FeC {
    var v0:  f16 = 0.0
    var v1:  f16 = 0.0
    var v2:  f16 = 0.0
    var v3:  f16 = 0.0
    var v4:  f16 = 0.0
    var v5:  f16 = 0.0
    var v6:  f16 = 0.0
    var v7:  f16 = 0.0
    var v8:  f16 = 0.0
    var v9:  f16 = 0.0
    var v10: f16 = 0.0
}

struct <T> Fe {
    var v0:  f64 = 0.0
    var v1:  f64 = 0.0
    var v2:  f64 = 0.0
    var v3:  f64 = 0.0
    var v4:  f64 = 0.0
    var v5:  f64 = 0.0
    var v6:  f64 = 0.0
    var v7:  f64 = 0.0
    var v8:  f64 = 0.0
    var v9:  f64 = 0.0
    var v10: f64 = 0.0
}

struct <> Fe<bool> {
    var v0:  f16 = 0.0
    var v1:  f16 = 0.0
    var v2:  f16 = 0.0
    var v3:  f16 = 0.0
    var v4:  f16 = 0.0
    var v5:  f16 = 0.0
    var v6:  f16 = 0.0
    var v7:  f16 = 0.0
    var v8:  f16 = 0.0
    var v9:  f16 = 0.0
    var v10: f16 = 0.0
}

struct <T> Fe<*T> {
    var v0:  f16 = 0.0
    var v1:  f16 = 0.0
    var v2:  f16 = 0.0
    var v3:  f16 = 0.0
    var v4:  f16 = 0.0
    var v5:  f16 = 0.0
    var v6:  f16 = 0.0
    var v7:  f16 = 0.0
    var v8:  f16 = 0.0
    var v9:  f16 = 0.0
    var v10: f16 = 0.0
    fn Fe(self, n: i32) { }
}

fn <T> fe(t: T, k: bool) -> Fe<T> {
    return Fe<T> {
        v0:  0.1,
        v1:  1.0 / 3.0,
        v2:  2.0 * 3.14159,
        v3:  if k => 0.1 else => 0.2,
        v4:  -0.1,
        v5:  1,
        v6:  1 + 2,
        v7:  1.5 + 2.0,
        v8:  2 * 3,
        v9:  1 / 2,
        v10: if k => 0.5 else => 0.25,
    }
}

fn fe_text(k: bool) {
    var z: i32 = 0
    {
        var p = FeC {
            v0:  0.1,
            v1:  1.0 / 3.0,
            v2:  2.0 * 3.14159,
            v3:  if k => 0.1 else => 0.2,
            v4:  -0.1,
            v5:  1,
            v6:  1 + 2,
            v7:  1.5 + 2.0,
            v8:  2 * 3,
            v9:  1 / 2,
            v10: if k => 0.5 else => 0.25,
        }

        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }

    {
        var p = fe(true, k)
        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }

    {
        var p = fe(&z, k)
        println(
            f"{p.v0} {p.v1} {p.v2} {p.v3} {p.v4} {p.v5} {p.v6} {p.v7} {p.v8} {p.v9} {p.v10}",
        )
    }
}

struct IaC {
    var v0: i8 = 0
    var v1: i8 = 0
    var v2: i8 = 0
    var v3: i8 = 0
    var v4: i8 = 0
    var v5: i8 = 0
    var v6: i8 = 0
}

struct <T> Ia {
    var v0: i32 = 0
    var v1: i32 = 0
    var v2: i32 = 0
    var v3: i32 = 0
    var v4: i32 = 0
    var v5: i32 = 0
    var v6: i32 = 0
}

struct <> Ia<bool> {
    var v0: i8 = 0
    var v1: i8 = 0
    var v2: i8 = 0
    var v3: i8 = 0
    var v4: i8 = 0
    var v5: i8 = 0
    var v6: i8 = 0
}

struct <T> Ia<*T> {
    var v0: i8 = 0
    var v1: i8 = 0
    var v2: i8 = 0
    var v3: i8 = 0
    var v4: i8 = 0
    var v5: i8 = 0
    var v6: i8 = 0
    fn Ia(self, n: i32) { }
}

fn <T> ia(t: T, k: bool) -> Ia<T> {
    return Ia<T> {
        v0: 4 - 6,
        v1: -(4 * 2),
        v2: ({ 5 }),
        v3: ~0,
        v4: 100 + 100,
        v5: 7 % 4,
        v6: if k => 4 - 6 else => 1,
    }
}

fn ia_text(k: bool) {
    var z: i32 = 0
    {
        var p = IaC {
            v0: 4 - 6,
            v1: -(4 * 2),
            v2: ({ 5 }),
            v3: ~0,
            v4: 100 + 100,
            v5: 7 % 4,
            v6: if k => 4 - 6 else => 1,
        }

        println(
            f"{p.v0 as i32} {p.v1 as i32} {p.v2 as i32} {p.v3 as i32} {p.v4 as i32} {p.v5 as i32} {p.v6 as i32}",
        )
    }

    {
        var p = ia(true, k)
        println(
            f"{p.v0 as i32} {p.v1 as i32} {p.v2 as i32} {p.v3 as i32} {p.v4 as i32} {p.v5 as i32} {p.v6 as i32}",
        )
    }

    {
        var p = ia(&z, k)
        println(
            f"{p.v0 as i32} {p.v1 as i32} {p.v2 as i32} {p.v3 as i32} {p.v4 as i32} {p.v5 as i32} {p.v6 as i32}",
        )
    }
}

struct IbC {
    var v0: u8 = 0
    var v1: u8 = 0
    var v2: u8 = 0
    var v3: u8 = 0
    var v4: u8 = 0
    var v5: u8 = 0
}

struct <T> Ib {
    var v0: i32 = 0
    var v1: i32 = 0
    var v2: i32 = 0
    var v3: i32 = 0
    var v4: i32 = 0
    var v5: i32 = 0
}

struct <> Ib<bool> {
    var v0: u8 = 0
    var v1: u8 = 0
    var v2: u8 = 0
    var v3: u8 = 0
    var v4: u8 = 0
    var v5: u8 = 0
}

struct <T> Ib<*T> {
    var v0: u8 = 0
    var v1: u8 = 0
    var v2: u8 = 0
    var v3: u8 = 0
    var v4: u8 = 0
    var v5: u8 = 0
    fn Ib(self, n: i32) { }
}

fn <T> ib(t: T, k: bool) -> Ib<T> {
    return Ib<T> {
        v0: 4 - 6,
        v1: ({ 5 }),
        v2: ~0,
        v3: 100 + 100,
        v4: 7 % 4,
        v5: if k => 4 - 6 else => 1,
    }
}

fn ib_text(k: bool) {
    var z: i32 = 0
    {
        var p = IbC {
            v0: 4 - 6,
            v1: ({ 5 }),
            v2: ~0,
            v3: 100 + 100,
            v4: 7 % 4,
            v5: if k => 4 - 6 else => 1,
        }

        println(
            f"{p.v0 as i32} {p.v1 as i32} {p.v2 as i32} {p.v3 as i32} {p.v4 as i32} {p.v5 as i32}",
        )
    }

    {
        var p = ib(true, k)
        println(
            f"{p.v0 as i32} {p.v1 as i32} {p.v2 as i32} {p.v3 as i32} {p.v4 as i32} {p.v5 as i32}",
        )
    }

    {
        var p = ib(&z, k)
        println(
            f"{p.v0 as i32} {p.v1 as i32} {p.v2 as i32} {p.v3 as i32} {p.v4 as i32} {p.v5 as i32}",
        )
    }
}

struct WaC {
    var v0: i32 = 0
    var v1: i32 = 0
    var v2: i32 = 0
    var v3: i32 = 0
}

struct <T> Wa {
    var v0: f32 = 0.0
    var v1: f32 = 0.0
    var v2: f32 = 0.0
    var v3: f32 = 0.0
}

struct <> Wa<bool> {
    var v0: i32 = 0
    var v1: i32 = 0
    var v2: i32 = 0
    var v3: i32 = 0
}

struct <T> Wa<*T> {
    var v0: i32 = 0
    var v1: i32 = 0
    var v2: i32 = 0
    var v3: i32 = 0
    fn Wa(self, n: i32) { }
}

fn <T> wa(t: T, k: bool) -> Wa<T> {
    return Wa<T> { v0: 16777217, v1: 16777216 + 1, v2: if k => 16777217 else => 3, v3: 2 * 3 }
}

fn wa_text(k: bool) {
    var z: i32 = 0
    {
        var p = WaC { v0: 16777217, v1: 16777216 + 1, v2: if k => 16777217 else => 3, v3: 2 * 3 }
        println(f"{p.v0} {p.v1} {p.v2} {p.v3}")
    }

    {
        var p = wa(true, k)
        println(f"{p.v0} {p.v1} {p.v2} {p.v3}")
    }

    {
        var p = wa(&z, k)
        println(f"{p.v0} {p.v1} {p.v2} {p.v3}")
    }
}

struct DaC {
    var v0: f64 = 0.0
    var v1: f64 = 0.0
    var v2: f64 = 0.0
    var v3: f64 = 0.0
}

struct <T> Da {
    var v0: i32 = 0
    var v1: i32 = 0
    var v2: i32 = 0
    var v3: i32 = 0
}

struct <> Da<bool> {
    var v0: f64 = 0.0
    var v1: f64 = 0.0
    var v2: f64 = 0.0
    var v3: f64 = 0.0
}

struct <T> Da<*T> {
    var v0: f64 = 0.0
    var v1: f64 = 0.0
    var v2: f64 = 0.0
    var v3: f64 = 0.0
    fn Da(self, n: i32) { }
}

fn <T> da(t: T, k: bool) -> Da<T> {
    return Da<T> { v0: 2 * 3, v1: 2 + 3, v2: 4 - 6, v3: 1 / 2 }
}

fn da_text(k: bool) {
    var z: i32 = 0
    {
        var p = DaC { v0: 2 * 3, v1: 2 + 3, v2: 4 - 6, v3: 1 / 2 }
        println(f"{p.v0} {p.v1} {p.v2} {p.v3}")
    }

    {
        var p = da(true, k)
        println(f"{p.v0} {p.v1} {p.v2} {p.v3}")
    }

    {
        var p = da(&z, k)
        println(f"{p.v0} {p.v1} {p.v2} {p.v3}")
    }
}

fn side(n: i32) -> i32 {
    return n
}

struct LaC {
    var v0: i64 = 0
    var v1: i64 = 0
    var v2: i64 = 0
    var v3: i64 = 0
}

struct <T> La {
    var v0: i32 = 0
    var v1: i32 = 0
    var v2: i32 = 0
    var v3: i32 = 0
}

struct <> La<bool> {
    var v0: i64 = 0
    var v1: i64 = 0
    var v2: i64 = 0
    var v3: i64 = 0
}

struct <T> La<*T> {
    var v0: i64 = 0
    var v1: i64 = 0
    var v2: i64 = 0
    var v3: i64 = 0
    fn La(self, n: i32) { }
}

fn <T> la(t: T) -> La<T> {
    return La<T> {
        v0: 10 / (3 - 1),
        v1: 4096 / (8 * 4),
        v2: ({ side(1); 2 + 3 }),
        v3: ({ side(1); 100 % (4 + 3) * 2 }),
    }
}

fn la_text() {
    var z: i32 = 0
    {
        var p = LaC {
            v0: 10 / (3 - 1),
            v1: 4096 / (8 * 4),
            v2: ({ side(1); 2 + 3 }),
            v3: ({ side(1); 100 % (4 + 3) * 2 }),
        }

        println(f"{p.v0} {p.v1} {p.v2} {p.v3}")
    }

    {
        var p = la(true)
        println(f"{p.v0} {p.v1} {p.v2} {p.v3}")
    }

    {
        var p = la(&z)
        println(f"{p.v0} {p.v1} {p.v2} {p.v3}")
    }
}

fn main() -> i32 {
    fa_text(true)
    fb_text(true)
    fc_text(true)
    fd_text(true)
    fe_text(true)
    ia_text(true)
    ib_text(true)
    wa_text(true)
    da_text(true)
    la_text()
    return 0
}

// OUT:      0.1 0.33333334 6.28318 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.33333334 6.28318 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.33333334 6.28318 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.33333334 6.28318 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.33333334 6.28318 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.33333334 6.28318 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.3333333333333333 6.28318 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.3333333333333333 6.28318 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.3333333333333333 6.28318 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.3333 6.28 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.3333 6.28 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.3333 6.28 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.3333 6.28 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.3333 6.28 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: 0.1 0.3333 6.28 0.1 -0.1 1 3 3.5 6 0.5 0.5
// OUT-NEXT: -2 -8 5 -1 -56 3 -2
// OUT-NEXT: -2 -8 5 -1 -56 3 -2
// OUT-NEXT: -2 -8 5 -1 -56 3 -2
// OUT-NEXT: 254 5 255 200 3 254
// OUT-NEXT: 254 5 255 200 3 254
// OUT-NEXT: 254 5 255 200 3 254
// OUT-NEXT: 16777217 16777217 16777217 6
// OUT-NEXT: 16777217 16777217 16777217 6
// OUT-NEXT: 16777217 16777217 16777217 6
// OUT-NEXT: 6 5 -2 0.5
// OUT-NEXT: 6 5 -2 0.5
// OUT-NEXT: 6 5 -2 0.5
// OUT-NEXT: 5 128 5 4
// OUT-NEXT: 5 128 5 4
// OUT-NEXT: 5 128 5 4

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
