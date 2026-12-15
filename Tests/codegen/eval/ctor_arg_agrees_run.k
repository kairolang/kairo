// A generic value argument is the object its eval constructor leaves at run
// time. Each eval constructor below has a twin with the same body that is not
// 'eval'. The twin runs on numbers read out of a global the compiler can not
// see through, and every field that differs is printed.
import std::io

var zero: i32 = 0

var failed: i32 = 0

fn check(ok: bool, what: string) {
    if !ok {
        failed += 1
        io::println(what)
    }
}

struct Nu8 {
    var add:  u8
    var sub:  u8
    var mul:  u8
    var div:  u8
    var rem:  u8
    var band: u8
    var bor:  u8
    var bxor: u8
    var inv:  u8
    var shl:  u8
    var shr:  u8
    var shv:  u8
    var sav:  u8
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: u8
    var back: u8
    var wide: i64
    var low:  u8
    var fl:   f64
    var acc:  u8
    var cnt:  u8
    eval fn Nu8(self, a: u8, b: u8) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = a * b
        self.fl   = b as f64 + 0.5
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Ni8 {
    var add:  i8
    var sub:  i8
    var mul:  i8
    var div:  i8
    var rem:  i8
    var band: i8
    var bor:  i8
    var bxor: i8
    var inv:  i8
    var shl:  i8
    var shr:  i8
    var shv:  i8
    var sav:  i8
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: i8
    var back: i8
    var wide: i64
    var low:  u8
    var fl:   f64
    var neg:  i8
    var acc:  i8
    var cnt:  i8
    eval fn Ni8(self, a: i8, b: i8) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        self.neg  = -a
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Nu16 {
    var add:  u16
    var sub:  u16
    var mul:  u16
    var div:  u16
    var rem:  u16
    var band: u16
    var bor:  u16
    var bxor: u16
    var inv:  u16
    var shl:  u16
    var shr:  u16
    var shv:  u16
    var sav:  u16
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: u16
    var back: u16
    var wide: i64
    var low:  u8
    var fl:   f64
    var acc:  u16
    var cnt:  u16
    eval fn Nu16(self, a: u16, b: u16) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Ni32 {
    var add:  i32
    var sub:  i32
    var mul:  i32
    var div:  i32
    var rem:  i32
    var band: i32
    var bor:  i32
    var bxor: i32
    var inv:  i32
    var shl:  i32
    var shr:  i32
    var shv:  i32
    var sav:  i32
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: i32
    var back: i32
    var wide: i64
    var low:  u8
    var fl:   f64
    var neg:  i32
    var acc:  i32
    var cnt:  i32
    eval fn Ni32(self, a: i32, b: i32) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        self.neg  = -a
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Nu32 {
    var add:  u32
    var sub:  u32
    var mul:  u32
    var div:  u32
    var rem:  u32
    var band: u32
    var bor:  u32
    var bxor: u32
    var inv:  u32
    var shl:  u32
    var shr:  u32
    var shv:  u32
    var sav:  u32
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: u32
    var back: u32
    var wide: i64
    var low:  u8
    var fl:   f64
    var acc:  u32
    var cnt:  u32
    eval fn Nu32(self, a: u32, b: u32) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Ni64 {
    var add:  i64
    var sub:  i64
    var mul:  i64
    var div:  i64
    var rem:  i64
    var band: i64
    var bor:  i64
    var bxor: i64
    var inv:  i64
    var shl:  i64
    var shr:  i64
    var shv:  i64
    var sav:  i64
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: i64
    var back: i64
    var wide: i64
    var low:  u8
    var fl:   f64
    var neg:  i64
    var acc:  i64
    var cnt:  i64
    eval fn Ni64(self, a: i64, b: i64) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        self.neg  = -a
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Nu64 {
    var add:  u64
    var sub:  u64
    var mul:  u64
    var div:  u64
    var rem:  u64
    var band: u64
    var bor:  u64
    var bxor: u64
    var inv:  u64
    var shl:  u64
    var shr:  u64
    var shv:  u64
    var sav:  u64
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: u64
    var back: u64
    var wide: i64
    var low:  u8
    var fl:   f64
    var acc:  u64
    var cnt:  u64
    eval fn Nu64(self, a: u64, b: u64) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = (a - b) as i64
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Nu128 {
    var add:  u128
    var sub:  u128
    var mul:  u128
    var div:  u128
    var rem:  u128
    var band: u128
    var bor:  u128
    var bxor: u128
    var shl:  u128
    var shr:  u128
    var shv:  u128
    var sav:  u128
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: u128
    var back: u128
    var wide: i64
    var low:  u8
    var fl:   f64
    var acc:  u128
    var cnt:  u128
    eval fn Nu128(self, a: u128, b: u128) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = (a - b) as i64
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Nf32 {
    var add:   f32
    var sub:   f32
    var mul:   f32
    var div:   f32
    var neg:   f32
    var lit:   f32
    var third: f32
    var lt:    bool
    var near:  bool
    var wide:  f64
    var acc:   f32
    eval fn Nf32(self, a: f32, b: f32) {
        self.add   = a + b
        self.sub   = a - b
        self.mul   = a * b
        self.div   = a / b
        self.neg   = -a
        self.lit   = a * 0.1 + 1.5
        self.third = 1 / 3
        self.lt    = a < b
        self.near  = a * 0.1 > 1.3
        self.wide  = a
        var x = a
        x += 0.1
        x *= b
        x -= 1
        x /= 3
        self.acc = x
    }
}

struct Nf64 {
    var add:   f64
    var sub:   f64
    var mul:   f64
    var div:   f64
    var neg:   f64
    var lit:   f64
    var third: f64
    var lt:    bool
    var near:  bool
    var wide:  f64
    var acc:   f64
    eval fn Nf64(self, a: f64, b: f64) {
        self.add   = a + b
        self.sub   = a - b
        self.mul   = a * b
        self.div   = a / b
        self.neg   = -a
        self.lit   = a * 0.1 + 1.5
        self.third = 1 / 3
        self.lt    = a < b
        self.near  = a * 0.1 > 1.3
        self.wide  = a
        var x = a
        x += 0.1
        x *= b
        x -= 1
        x /= 3
        self.acc = x
    }
}

// # what each statement and expression kind leaves

struct Cfg {
    var n: u8
    var m: i32 = 70000
}

eval CFG: Cfg = Cfg { n: 200 }

eval TENTH = 0.1

struct Pt {
    var x: i32
    var y: i32
    eval fn Pt(self, x: i32, y: i32) {
        self.x = x
        self.y = y
    }
}

class Cnt {
    pub var n: i32 = 0
    eval fn Cnt(self) { }
    pub eval fn next(self) -> i32 {
        self.n += 1
        return self.n
    }

    pub eval fn add(self, k: i32) -> i32 {
        return self.n * 10 + k
    }

    pub eval fn inc(self) {
        self.n += 1
    }
}

eval fn down(n: i32) -> i32 {
    if n <= 0 {
        return 0
    }

    return n + down(n - 1)
}

eval fn opt(a: i32, b: i32 = 5) -> i32 {
    return a * 10 + b
}

struct Types {
    var pick: i32
    var arms: i32
    var held: i32
    var big:  i64
    var one:  i32
    var shl:  i64
    var arg:  i64
    var inv:  i32
    var cfg:  i32
    var list: i64
    var fl:   f64
    var f3:   bool
    var lit:  f64
    eval fn Types(self, n: i32, a: u8) {
        var b: i32 = 1
        self.pick = ((if n > 0 => a else => b) + 100)
        self.arms = ((if n > 0 => a else => 7) + 100)
        var z = if n > 0 => a else => b
        self.held = (z + 100)
        var two = 2000000000
        self.big = two + two
        var y = 1 << n
        self.one = y
        self.shl = 1 << n
        self.arg = down(1 << n)
        self.inv = ~0
        self.cfg = (CFG.n + CFG.n) as i32 + CFG.m
        var l = [2000000000, two]
        self.list = l[0] + l[1]
        self.fl   = n / 2 * 1.0
        var t: f32 = 0.1
        self.f3  = t * 3 + 1 > 1.3
        self.lit = TENTH * 3 + 1.5
    }
}

struct Order {
    var recv:  i32
    var index: i32
    var left:  i32
    var post:  i32
    var sum:   i32
    var brace: i32
    var reps:  i32
    var at:    [i32; 3] = [0, 0, 0]
    var comp:  [i32; 3] = [5, 6, 7]
    eval fn Order(self, n: i32) {
        var c = Cnt()
        self.recv = c.add(c.next())
        var e        = [Cnt(), Cnt()]
        var k: usize = 0
        e[k++].inc()
        self.index = e[0].n * 100 + e[1].n * 10 + k as i32
        var q = n
        self.left = q + q++
        self.post = q++ + q
        self.sum  = opt(q++, q) + opt(q)
        var m = n
        var p = Cfg { m: m++, n: m++ as u8 }
        self.brace = p.m * 10 + p.n as i32
        var r = [m++; 3]
        self.reps = r[0] * 100 + r[1] * 10 + r[2] + m
        var j: usize = 0
        self.at[j] = (j++) as i32 + n
        self.at[2] = n
        var i: usize = 1
        self.comp[i++] += i as i32 * 10
    }
}

struct Loops {
    var each:  i32
    var typed: i64
    var last:  i32
    var nest:  i32
    var step:  i32
    var arm:   i32
    var a:     [i32; 3] = [1, 2, 3]
    eval fn Loops(self, n: i32) {
        self.each = 0
        for x in self.a {
            self.a[2] = 100 + n
            self.each += x
        }

        self.typed = 0
        for x: i64 in 0..n {
            self.typed += x * 2000000000
        }

        self.last = 0
        var lo: u8 = 250
        for x in lo..=255 {
            self.last += x
        }

        self.nest = 0
        outer: for i in 0..5 {
            for k in 0..5 {
                if k == 3 {
                    continue outer
                }

                if i == n {
                    break outer
                }

                self.nest += i * k + 1
            }
        }

        self.step = 0
        for var i = 0; i < 10; i += 3 {
            if i == 3 {
                continue
            }

            self.step += i
        }

        var w = n
        while w > 0 {
            w -= 2
        }

        self.step += w
        self.arm = 0
        match n {
            case 1 {
                self.arm = 1
            } case 2 {
                self.arm = 20
            } default {
                self.arm = 300 + down(n)
            }
        }
    }
}

class Root {
    pub var b: i32 = 8
    pub eval fn Root(self) {
        self.b = 9
    }

    pub eval fn bump(self, by: i32) {
        self.b += by
    }
}

class Kid derives Root {
    pub var d: i32 = 0
    pub var e: i32
    pub eval fn Kid(self, n: i32) {
        self.b += 1
        self.bump(n)
        self.d = self.b
        self.e = self.d * 2
    }
}

struct Forms {
    var named: i32
    var alias: i32
    var over:  i32
    var width: i32
    var on:    [bool; 2]
    var conv:  f64
    var local: i32
    var self_: i32
    var flat:  i32
    var tup:   i32
    var cut:   i32
    eval fn Forms(self, n: i32) {
        self.named = sub(b: n, a: 2) + sub(n, b: 1)
        type W = i32
        var x: W = n
        self.alias = x * 2
        self.over  = kind(n) * 10 + kind(n as i64)
        self.width = Sized(n).k * 100 + Sized(n as u8).k * 10 + Sized(n as i64).k
        self.on[0] = n > 1
        self.on[1] = n < 3
        self.conv  = 0
        var fs: [f32; 2] = [0.1, 0.3]
        for v: f64 in fs {
            self.conv += v
        }

        var p = Below(n, 2)
        self.local = p.x + p.y
        p.x        = 50
        var q = p
        q.y        = 9
        self.self_ = p.x + p.y * 10 + q.y * 100
        var grid = [[1, 2], [3, n]]
        grid[1][0] += 4
        self.flat = grid[0][1] + grid[1][0] * 10 + grid[1][1] * 100
        var t = (n, 7)
        self.tup = t.0 * 10 + t.1
        self.cut = (n * 100) as u8 as i32 + (if n > 2 && 10 / n > 2 => 1 else => 0)
    }
}

struct Sized {
    var k: i32
    eval fn Sized(self, a: i32) {
        self.k = 1
    }

    eval fn Sized(self, a: i64) {
        self.k = 2
    }

    eval fn Sized(self, a: u8) {
        self.k = 3
    }
}

struct Below {
    var x: i32
    var y: i32
    eval fn Below(self, x: i32, y: i32) {
        self.x = x
        self.y = y
    }
}

eval fn sub(a: i32, b: i32) -> i32 {
    return a * 10 - b
}

eval fn kind(a: i32) -> i32 {
    return 1
}

eval fn kind(a: i64) -> i32 {
    return 2
}

// # the same bodies at run time

struct FormsRt {
    var named: i32
    var alias: i32
    var over:  i32
    var width: i32
    var on:    [bool; 2]
    var conv:  f64
    var local: i32
    var self_: i32
    var flat:  i32
    var tup:   i32
    var cut:   i32
    fn FormsRt(self, n: i32) {
        self.named = sub_rt(b: n, a: 2) + sub_rt(n, b: 1)
        type W = i32
        var x: W = n
        self.alias = x * 2
        self.over  = kind_rt(n) * 10 + kind_rt(n as i64)
        self.width = SizedRt(n).k * 100 + SizedRt(n as u8).k * 10 + SizedRt(
            n as i64,
        ).k
        self.on[0] = n > 1
        self.on[1] = n < 3
        self.conv  = 0
        var fs: [f32; 2] = [0.1, 0.3]
        for v: f64 in fs {
            self.conv += v
        }

        var p = BelowRt(n, 2)
        self.local = p.x + p.y
        p.x        = 50
        var q = p
        q.y        = 9
        self.self_ = p.x + p.y * 10 + q.y * 100
        var grid = [[1, 2], [3, n]]
        grid[1][0] += 4
        self.flat = grid[0][1] + grid[1][0] * 10 + grid[1][1] * 100
        var t = (n, 7)
        self.tup = t.0 * 10 + t.1
        self.cut = (n * 100) as u8 as i32 + (if n > 2 && 10 / n > 2 => 1 else => 0)
    }
}

struct SizedRt {
    var k: i32
    fn SizedRt(self, a: i32) {
        self.k = 1
    }

    fn SizedRt(self, a: i64) {
        self.k = 2
    }

    fn SizedRt(self, a: u8) {
        self.k = 3
    }
}

struct BelowRt {
    var x: i32
    var y: i32
    fn BelowRt(self, x: i32, y: i32) {
        self.x = x
        self.y = y
    }
}

fn sub_rt(a: i32, b: i32) -> i32 {
    return a * 10 - b
}

fn kind_rt(a: i32) -> i32 {
    return 1
}

fn kind_rt(a: i64) -> i32 {
    return 2
}

struct Nu8Rt {
    var add:  u8
    var sub:  u8
    var mul:  u8
    var div:  u8
    var rem:  u8
    var band: u8
    var bor:  u8
    var bxor: u8
    var inv:  u8
    var shl:  u8
    var shr:  u8
    var shv:  u8
    var sav:  u8
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: u8
    var back: u8
    var wide: i64
    var low:  u8
    var fl:   f64
    var acc:  u8
    var cnt:  u8
    fn Nu8Rt(self, a: u8, b: u8) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = a * b
        self.fl   = b as f64 + 0.5
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Ni8Rt {
    var add:  i8
    var sub:  i8
    var mul:  i8
    var div:  i8
    var rem:  i8
    var band: i8
    var bor:  i8
    var bxor: i8
    var inv:  i8
    var shl:  i8
    var shr:  i8
    var shv:  i8
    var sav:  i8
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: i8
    var back: i8
    var wide: i64
    var low:  u8
    var fl:   f64
    var neg:  i8
    var acc:  i8
    var cnt:  i8
    fn Ni8Rt(self, a: i8, b: i8) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        self.neg  = -a
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Nu16Rt {
    var add:  u16
    var sub:  u16
    var mul:  u16
    var div:  u16
    var rem:  u16
    var band: u16
    var bor:  u16
    var bxor: u16
    var inv:  u16
    var shl:  u16
    var shr:  u16
    var shv:  u16
    var sav:  u16
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: u16
    var back: u16
    var wide: i64
    var low:  u8
    var fl:   f64
    var acc:  u16
    var cnt:  u16
    fn Nu16Rt(self, a: u16, b: u16) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Ni32Rt {
    var add:  i32
    var sub:  i32
    var mul:  i32
    var div:  i32
    var rem:  i32
    var band: i32
    var bor:  i32
    var bxor: i32
    var inv:  i32
    var shl:  i32
    var shr:  i32
    var shv:  i32
    var sav:  i32
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: i32
    var back: i32
    var wide: i64
    var low:  u8
    var fl:   f64
    var neg:  i32
    var acc:  i32
    var cnt:  i32
    fn Ni32Rt(self, a: i32, b: i32) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        self.neg  = -a
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Nu32Rt {
    var add:  u32
    var sub:  u32
    var mul:  u32
    var div:  u32
    var rem:  u32
    var band: u32
    var bor:  u32
    var bxor: u32
    var inv:  u32
    var shl:  u32
    var shr:  u32
    var shv:  u32
    var sav:  u32
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: u32
    var back: u32
    var wide: i64
    var low:  u8
    var fl:   f64
    var acc:  u32
    var cnt:  u32
    fn Nu32Rt(self, a: u32, b: u32) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Ni64Rt {
    var add:  i64
    var sub:  i64
    var mul:  i64
    var div:  i64
    var rem:  i64
    var band: i64
    var bor:  i64
    var bxor: i64
    var inv:  i64
    var shl:  i64
    var shr:  i64
    var shv:  i64
    var sav:  i64
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: i64
    var back: i64
    var wide: i64
    var low:  u8
    var fl:   f64
    var neg:  i64
    var acc:  i64
    var cnt:  i64
    fn Ni64Rt(self, a: i64, b: i64) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = a - b
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        self.neg  = -a
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Nu64Rt {
    var add:  u64
    var sub:  u64
    var mul:  u64
    var div:  u64
    var rem:  u64
    var band: u64
    var bor:  u64
    var bxor: u64
    var inv:  u64
    var shl:  u64
    var shr:  u64
    var shv:  u64
    var sav:  u64
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: u64
    var back: u64
    var wide: i64
    var low:  u8
    var fl:   f64
    var acc:  u64
    var cnt:  u64
    fn Nu64Rt(self, a: u64, b: u64) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.inv  = ~a
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = (a - b) as i64
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Nu128Rt {
    var add:  u128
    var sub:  u128
    var mul:  u128
    var div:  u128
    var rem:  u128
    var band: u128
    var bor:  u128
    var bxor: u128
    var shl:  u128
    var shr:  u128
    var shv:  u128
    var sav:  u128
    var lt:   bool
    var ge:   bool
    var ne:   bool
    var half: u128
    var back: u128
    var wide: i64
    var low:  u8
    var fl:   f64
    var acc:  u128
    var cnt:  u128
    fn Nu128Rt(self, a: u128, b: u128) {
        self.add  = a + b
        self.sub  = a - b
        self.mul  = a * b
        self.div  = a / b
        self.rem  = a % b
        self.band = a & b
        self.bor  = a | b
        self.bxor = a ^ b
        self.shl  = a << 3
        self.shr  = a >> 1
        self.shv  = a << b
        self.sav  = a >> b
        self.lt   = a < b
        self.ge   = a - b >= a
        self.ne   = a != b && !(a == b)
        self.half = (a + b) / 2
        self.back = (a * 2) >> 1
        self.wide = (a - b) as i64
        self.low  = (a * b) as u8
        self.fl   = b as f64 + 0.5
        var x = a
        x += b
        x *= 3
        x -= 1
        x /= 2
        x ^= b
        x |= 1
        x <<= 1
        self.acc = x
        var y = b
        y++
        ++y
        y--
        self.cnt = y++ + y
    }
}

struct Nf32Rt {
    var add:   f32
    var sub:   f32
    var mul:   f32
    var div:   f32
    var neg:   f32
    var lit:   f32
    var third: f32
    var lt:    bool
    var near:  bool
    var wide:  f64
    var acc:   f32
    fn Nf32Rt(self, a: f32, b: f32) {
        self.add   = a + b
        self.sub   = a - b
        self.mul   = a * b
        self.div   = a / b
        self.neg   = -a
        self.lit   = a * 0.1 + 1.5
        self.third = 1 / 3
        self.lt    = a < b
        self.near  = a * 0.1 > 1.3
        self.wide  = a
        var x = a
        x += 0.1
        x *= b
        x -= 1
        x /= 3
        self.acc = x
    }
}

struct Nf64Rt {
    var add:   f64
    var sub:   f64
    var mul:   f64
    var div:   f64
    var neg:   f64
    var lit:   f64
    var third: f64
    var lt:    bool
    var near:  bool
    var wide:  f64
    var acc:   f64
    fn Nf64Rt(self, a: f64, b: f64) {
        self.add   = a + b
        self.sub   = a - b
        self.mul   = a * b
        self.div   = a / b
        self.neg   = -a
        self.lit   = a * 0.1 + 1.5
        self.third = 1 / 3
        self.lt    = a < b
        self.near  = a * 0.1 > 1.3
        self.wide  = a
        var x = a
        x += 0.1
        x *= b
        x -= 1
        x /= 3
        self.acc = x
    }
}

struct PtRt {
    var x: i32
    var y: i32
    fn PtRt(self, x: i32, y: i32) {
        self.x = x
        self.y = y
    }
}

class CntRt {
    pub var n: i32 = 0
    fn CntRt(self) { }
    pub fn next(self) -> i32 {
        self.n += 1
        return self.n
    }

    pub fn add(self, k: i32) -> i32 {
        return self.n * 10 + k
    }

    pub fn inc(self) {
        self.n += 1
    }
}

fn down_rt(n: i32) -> i32 {
    if n <= 0 {
        return 0
    }

    return n + down_rt(n - 1)
}

fn opt_rt(a: i32, b: i32 = 5) -> i32 {
    return a * 10 + b
}

struct TypesRt {
    var pick: i32
    var arms: i32
    var held: i32
    var big:  i64
    var one:  i32
    var shl:  i64
    var arg:  i64
    var inv:  i32
    var cfg:  i32
    var list: i64
    var fl:   f64
    var f3:   bool
    var lit:  f64
    fn TypesRt(self, n: i32, a: u8) {
        var b: i32 = 1
        self.pick = ((if n > 0 => a else => b) + 100)
        self.arms = ((if n > 0 => a else => 7) + 100)
        var z = if n > 0 => a else => b
        self.held = (z + 100)
        var two = 2000000000
        self.big = two + two
        var y = 1 << n
        self.one = y
        self.shl = 1 << n
        self.arg = down_rt(1 << n)
        self.inv = ~0
        self.cfg = (CFG.n + CFG.n) as i32 + CFG.m
        var l = [2000000000, two]
        self.list = l[0] + l[1]
        self.fl   = n / 2 * 1.0
        var t: f32 = 0.1
        self.f3  = t * 3 + 1 > 1.3
        self.lit = TENTH * 3 + 1.5
    }
}

struct OrderRt {
    var recv:  i32
    var index: i32
    var left:  i32
    var post:  i32
    var sum:   i32
    var brace: i32
    var reps:  i32
    var at:    [i32; 3] = [0, 0, 0]
    var comp:  [i32; 3] = [5, 6, 7]
    fn OrderRt(self, n: i32) {
        var c = CntRt()
        self.recv = c.add(c.next())
        var e        = [CntRt(), CntRt()]
        var k: usize = 0
        e[k++].inc()
        self.index = e[0].n * 100 + e[1].n * 10 + k as i32
        var q = n
        self.left = q + q++
        self.post = q++ + q
        self.sum  = opt_rt(q++, q) + opt_rt(q)
        var m = n
        var p = Cfg { m: m++, n: m++ as u8 }
        self.brace = p.m * 10 + p.n as i32
        var r = [m++; 3]
        self.reps = r[0] * 100 + r[1] * 10 + r[2] + m
        var j: usize = 0
        self.at[j] = (j++) as i32 + n
        self.at[2] = n
        var i: usize = 1
        self.comp[i++] += i as i32 * 10
    }
}

struct LoopsRt {
    var each:  i32
    var typed: i64
    var last:  i32
    var nest:  i32
    var step:  i32
    var arm:   i32
    var a:     [i32; 3] = [1, 2, 3]
    fn LoopsRt(self, n: i32) {
        self.each = 0
        for x in self.a {
            self.a[2] = 100 + n
            self.each += x
        }

        self.typed = 0
        for x: i64 in 0..n {
            self.typed += x * 2000000000
        }

        self.last = 0
        var lo: u8 = 250
        for x in lo..=255 {
            self.last += x
        }

        self.nest = 0
        outer: for i in 0..5 {
            for k in 0..5 {
                if k == 3 {
                    continue outer
                }

                if i == n {
                    break outer
                }

                self.nest += i * k + 1
            }
        }

        self.step = 0
        for var i = 0; i < 10; i += 3 {
            if i == 3 {
                continue
            }

            self.step += i
        }

        var w = n
        while w > 0 {
            w -= 2
        }

        self.step += w
        self.arm = 0
        match n {
            case 1 {
                self.arm = 1
            } case 2 {
                self.arm = 20
            } default {
                self.arm = 300 + down_rt(n)
            }
        }
    }
}

class RootRt {
    pub var b: i32 = 8
    pub fn RootRt(self) {
        self.b = 9
    }

    pub fn bump(self, by: i32) {
        self.b += by
    }
}

class KidRt derives RootRt {
    pub var d: i32 = 0
    pub var e: i32
    pub fn KidRt(self, n: i32) {
        self.b += 1
        self.bump(n)
        self.d = self.b
        self.e = self.d * 2
    }
}

fn at_u8(v: u8) -> u8 {
    return v + (zero as u8)
}

fn at_i8(v: i8) -> i8 {
    return v + (zero as i8)
}

fn at_u16(v: u16) -> u16 {
    return v + (zero as u16)
}

fn at_i32(v: i32) -> i32 {
    return v + (zero)
}

fn at_u32(v: u32) -> u32 {
    return v + (zero as u32)
}

fn at_i64(v: i64) -> i64 {
    return v + (zero as i64)
}

fn at_u64(v: u64) -> u64 {
    return v + (zero as u64)
}

fn at_u128(v: u128) -> u128 {
    return v + (zero as u128)
}

fn at_f32(v: f32) -> f32 {
    return v + (zero as f32)
}

fn at_f64(v: f64) -> f64 {
    return v + (zero as f64)
}

fn at(v: i32) -> i32 {
    return v + zero
}

fn <eval V: Nu8> same_u8(const r: Nu8Rt) {
    check(V.add == r.add, "u8 add")
    check(V.sub == r.sub, "u8 sub")
    check(V.mul == r.mul, "u8 mul")
    check(V.div == r.div, "u8 div")
    check(V.rem == r.rem, "u8 rem")
    check(V.band == r.band, "u8 band")
    check(V.bor == r.bor, "u8 bor")
    check(V.bxor == r.bxor, "u8 bxor")
    check(V.inv == r.inv, "u8 inv")
    check(V.shl == r.shl, "u8 shl")
    check(V.shr == r.shr, "u8 shr")
    check(V.shv == r.shv, "u8 shv")
    check(V.sav == r.sav, "u8 sav")
    check(V.lt == r.lt, "u8 lt")
    check(V.ge == r.ge, "u8 ge")
    check(V.ne == r.ne, "u8 ne")
    check(V.half == r.half, "u8 half")
    check(V.back == r.back, "u8 back")
    check(V.wide == r.wide, "u8 wide")
    check(V.low == r.low, "u8 low")
    check(V.fl == r.fl, "u8 fl")
    check(V.acc == r.acc, "u8 acc")
    check(V.cnt == r.cnt, "u8 cnt")
}

fn <eval V: Ni8> same_i8(const r: Ni8Rt) {
    check(V.add == r.add, "i8 add")
    check(V.sub == r.sub, "i8 sub")
    check(V.mul == r.mul, "i8 mul")
    check(V.div == r.div, "i8 div")
    check(V.rem == r.rem, "i8 rem")
    check(V.band == r.band, "i8 band")
    check(V.bor == r.bor, "i8 bor")
    check(V.bxor == r.bxor, "i8 bxor")
    check(V.inv == r.inv, "i8 inv")
    check(V.shl == r.shl, "i8 shl")
    check(V.shr == r.shr, "i8 shr")
    check(V.shv == r.shv, "i8 shv")
    check(V.sav == r.sav, "i8 sav")
    check(V.lt == r.lt, "i8 lt")
    check(V.ge == r.ge, "i8 ge")
    check(V.ne == r.ne, "i8 ne")
    check(V.half == r.half, "i8 half")
    check(V.back == r.back, "i8 back")
    check(V.wide == r.wide, "i8 wide")
    check(V.low == r.low, "i8 low")
    check(V.fl == r.fl, "i8 fl")
    check(V.neg == r.neg, "i8 neg")
    check(V.acc == r.acc, "i8 acc")
    check(V.cnt == r.cnt, "i8 cnt")
}

fn <eval V: Nu16> same_u16(const r: Nu16Rt) {
    check(V.add == r.add, "u16 add")
    check(V.sub == r.sub, "u16 sub")
    check(V.mul == r.mul, "u16 mul")
    check(V.div == r.div, "u16 div")
    check(V.rem == r.rem, "u16 rem")
    check(V.band == r.band, "u16 band")
    check(V.bor == r.bor, "u16 bor")
    check(V.bxor == r.bxor, "u16 bxor")
    check(V.inv == r.inv, "u16 inv")
    check(V.shl == r.shl, "u16 shl")
    check(V.shr == r.shr, "u16 shr")
    check(V.shv == r.shv, "u16 shv")
    check(V.sav == r.sav, "u16 sav")
    check(V.lt == r.lt, "u16 lt")
    check(V.ge == r.ge, "u16 ge")
    check(V.ne == r.ne, "u16 ne")
    check(V.half == r.half, "u16 half")
    check(V.back == r.back, "u16 back")
    check(V.wide == r.wide, "u16 wide")
    check(V.low == r.low, "u16 low")
    check(V.fl == r.fl, "u16 fl")
    check(V.acc == r.acc, "u16 acc")
    check(V.cnt == r.cnt, "u16 cnt")
}

fn <eval V: Ni32> same_i32(const r: Ni32Rt) {
    check(V.add == r.add, "i32 add")
    check(V.sub == r.sub, "i32 sub")
    check(V.mul == r.mul, "i32 mul")
    check(V.div == r.div, "i32 div")
    check(V.rem == r.rem, "i32 rem")
    check(V.band == r.band, "i32 band")
    check(V.bor == r.bor, "i32 bor")
    check(V.bxor == r.bxor, "i32 bxor")
    check(V.inv == r.inv, "i32 inv")
    check(V.shl == r.shl, "i32 shl")
    check(V.shr == r.shr, "i32 shr")
    check(V.shv == r.shv, "i32 shv")
    check(V.sav == r.sav, "i32 sav")
    check(V.lt == r.lt, "i32 lt")
    check(V.ge == r.ge, "i32 ge")
    check(V.ne == r.ne, "i32 ne")
    check(V.half == r.half, "i32 half")
    check(V.back == r.back, "i32 back")
    check(V.wide == r.wide, "i32 wide")
    check(V.low == r.low, "i32 low")
    check(V.fl == r.fl, "i32 fl")
    check(V.neg == r.neg, "i32 neg")
    check(V.acc == r.acc, "i32 acc")
    check(V.cnt == r.cnt, "i32 cnt")
}

fn <eval V: Nu32> same_u32(const r: Nu32Rt) {
    check(V.add == r.add, "u32 add")
    check(V.sub == r.sub, "u32 sub")
    check(V.mul == r.mul, "u32 mul")
    check(V.div == r.div, "u32 div")
    check(V.rem == r.rem, "u32 rem")
    check(V.band == r.band, "u32 band")
    check(V.bor == r.bor, "u32 bor")
    check(V.bxor == r.bxor, "u32 bxor")
    check(V.inv == r.inv, "u32 inv")
    check(V.shl == r.shl, "u32 shl")
    check(V.shr == r.shr, "u32 shr")
    check(V.shv == r.shv, "u32 shv")
    check(V.sav == r.sav, "u32 sav")
    check(V.lt == r.lt, "u32 lt")
    check(V.ge == r.ge, "u32 ge")
    check(V.ne == r.ne, "u32 ne")
    check(V.half == r.half, "u32 half")
    check(V.back == r.back, "u32 back")
    check(V.wide == r.wide, "u32 wide")
    check(V.low == r.low, "u32 low")
    check(V.fl == r.fl, "u32 fl")
    check(V.acc == r.acc, "u32 acc")
    check(V.cnt == r.cnt, "u32 cnt")
}

fn <eval V: Ni64> same_i64(const r: Ni64Rt) {
    check(V.add == r.add, "i64 add")
    check(V.sub == r.sub, "i64 sub")
    check(V.mul == r.mul, "i64 mul")
    check(V.div == r.div, "i64 div")
    check(V.rem == r.rem, "i64 rem")
    check(V.band == r.band, "i64 band")
    check(V.bor == r.bor, "i64 bor")
    check(V.bxor == r.bxor, "i64 bxor")
    check(V.inv == r.inv, "i64 inv")
    check(V.shl == r.shl, "i64 shl")
    check(V.shr == r.shr, "i64 shr")
    check(V.shv == r.shv, "i64 shv")
    check(V.sav == r.sav, "i64 sav")
    check(V.lt == r.lt, "i64 lt")
    check(V.ge == r.ge, "i64 ge")
    check(V.ne == r.ne, "i64 ne")
    check(V.half == r.half, "i64 half")
    check(V.back == r.back, "i64 back")
    check(V.wide == r.wide, "i64 wide")
    check(V.low == r.low, "i64 low")
    check(V.fl == r.fl, "i64 fl")
    check(V.neg == r.neg, "i64 neg")
    check(V.acc == r.acc, "i64 acc")
    check(V.cnt == r.cnt, "i64 cnt")
}

fn <eval V: Nu64> same_u64(const r: Nu64Rt) {
    check(V.add == r.add, "u64 add")
    check(V.sub == r.sub, "u64 sub")
    check(V.mul == r.mul, "u64 mul")
    check(V.div == r.div, "u64 div")
    check(V.rem == r.rem, "u64 rem")
    check(V.band == r.band, "u64 band")
    check(V.bor == r.bor, "u64 bor")
    check(V.bxor == r.bxor, "u64 bxor")
    check(V.inv == r.inv, "u64 inv")
    check(V.shl == r.shl, "u64 shl")
    check(V.shr == r.shr, "u64 shr")
    check(V.shv == r.shv, "u64 shv")
    check(V.sav == r.sav, "u64 sav")
    check(V.lt == r.lt, "u64 lt")
    check(V.ge == r.ge, "u64 ge")
    check(V.ne == r.ne, "u64 ne")
    check(V.half == r.half, "u64 half")
    check(V.back == r.back, "u64 back")
    check(V.wide == r.wide, "u64 wide")
    check(V.low == r.low, "u64 low")
    check(V.fl == r.fl, "u64 fl")
    check(V.acc == r.acc, "u64 acc")
    check(V.cnt == r.cnt, "u64 cnt")
}

fn <eval V: Nu128> same_u128(const r: Nu128Rt) {
    check(V.add == r.add, "u128 add")
    check(V.sub == r.sub, "u128 sub")
    check(V.mul == r.mul, "u128 mul")
    check(V.div == r.div, "u128 div")
    check(V.rem == r.rem, "u128 rem")
    check(V.band == r.band, "u128 band")
    check(V.bor == r.bor, "u128 bor")
    check(V.bxor == r.bxor, "u128 bxor")
    check(V.shl == r.shl, "u128 shl")
    check(V.shr == r.shr, "u128 shr")
    check(V.shv == r.shv, "u128 shv")
    check(V.sav == r.sav, "u128 sav")
    check(V.lt == r.lt, "u128 lt")
    check(V.ge == r.ge, "u128 ge")
    check(V.ne == r.ne, "u128 ne")
    check(V.half == r.half, "u128 half")
    check(V.back == r.back, "u128 back")
    check(V.wide == r.wide, "u128 wide")
    check(V.low == r.low, "u128 low")
    check(V.fl == r.fl, "u128 fl")
    check(V.acc == r.acc, "u128 acc")
    check(V.cnt == r.cnt, "u128 cnt")
}

fn <eval V: Nf32> same_f32(const r: Nf32Rt) {
    check(V.add == r.add, "f32 add")
    check(V.sub == r.sub, "f32 sub")
    check(V.mul == r.mul, "f32 mul")
    check(V.div == r.div, "f32 div")
    check(V.neg == r.neg, "f32 neg")
    check(V.lit == r.lit, "f32 lit")
    check(V.third == r.third, "f32 third")
    check(V.lt == r.lt, "f32 lt")
    check(V.near == r.near, "f32 near")
    check(V.wide == r.wide, "f32 wide")
    check(V.acc == r.acc, "f32 acc")
}

fn <eval V: Nf64> same_f64(const r: Nf64Rt) {
    check(V.add == r.add, "f64 add")
    check(V.sub == r.sub, "f64 sub")
    check(V.mul == r.mul, "f64 mul")
    check(V.div == r.div, "f64 div")
    check(V.neg == r.neg, "f64 neg")
    check(V.lit == r.lit, "f64 lit")
    check(V.third == r.third, "f64 third")
    check(V.lt == r.lt, "f64 lt")
    check(V.near == r.near, "f64 near")
    check(V.wide == r.wide, "f64 wide")
    check(V.acc == r.acc, "f64 acc")
}

fn <eval V: Types> same_types(const r: TypesRt) {
    check(V.pick == r.pick, "types pick")
    check(V.arms == r.arms, "types arms")
    check(V.held == r.held, "types held")
    check(V.big == r.big, "types big")
    check(V.one == r.one, "types one")
    check(V.shl == r.shl, "types shl")
    check(V.arg == r.arg, "types arg")
    check(V.inv == r.inv, "types inv")
    check(V.cfg == r.cfg, "types cfg")
    check(V.list == r.list, "types list")
    check(V.fl == r.fl, "types fl")
    check(V.f3 == r.f3, "types f3")
    check(V.lit == r.lit, "types lit")
}

fn <eval V: Order> same_order(const r: OrderRt) {
    check(V.recv == r.recv, "order recv")
    check(V.index == r.index, "order index")
    check(V.left == r.left, "order left")
    check(V.post == r.post, "order post")
    check(V.sum == r.sum, "order sum")
    check(V.brace == r.brace, "order brace")
    check(V.reps == r.reps, "order reps")
    check(
        V.at[0] == r.at[0] && V.at[1] == r.at[1] && V.at[2] == r.at[2],
        "order at",
    )

    check(
        V.comp[0] == r.comp[0] && V.comp[1] == r.comp[1] && V.comp[2] == r.comp[2],
        "order comp",
    )
}

fn <eval V: Loops> same_loops(const r: LoopsRt) {
    check(V.each == r.each, "loops each")
    check(V.typed == r.typed, "loops typed")
    check(V.last == r.last, "loops last")
    check(V.nest == r.nest, "loops nest")
    check(V.step == r.step, "loops step")
    check(V.arm == r.arm, "loops arm")
    check(V.a[0] == r.a[0] && V.a[2] == r.a[2], "loops a")
}

fn <eval V: Kid> same_kid(const r: KidRt) {
    check(V.b == r.b, "kid b")
    check(V.d == r.d, "kid d")
    check(V.e == r.e, "kid e")
}

fn <eval V: Forms> same_forms(const r: FormsRt) {
    check(V.named == r.named, "forms named")
    check(V.alias == r.alias, "forms alias")
    check(V.over == r.over, "forms over")
    check(V.width == r.width, "forms width")
    check(V.conv == r.conv, "forms conv")
    check(V.local == r.local, "forms local")
    check(V.self_ == r.self_, "forms self_")
    check(V.flat == r.flat, "forms flat")
    check(V.tup == r.tup, "forms tup")
    check(V.cut == r.cut, "forms cut")
    check(V.on[0] == r.on[0] && V.on[1] == r.on[1], "forms on")
}

fn main() -> i32 {
    same_u8<Nu8(200, 7)>(Nu8Rt(at_u8(200), at_u8(7)))
    same_u8<Nu8(6, 4)>(Nu8Rt(at_u8(6), at_u8(4)))
    same_i8<Ni8(-128, 3)>(Ni8Rt(at_i8(-128), at_i8(3)))
    same_i8<Ni8(6, 4)>(Ni8Rt(at_i8(6), at_i8(4)))
    same_u16<Nu16(65535, 3)>(Nu16Rt(at_u16(65535), at_u16(3)))
    same_u16<Nu16(6, 4)>(Nu16Rt(at_u16(6), at_u16(4)))
    same_i32<Ni32(2147483647, 9)>(Ni32Rt(at_i32(2147483647), at_i32(9)))
    same_i32<Ni32(6, 4)>(Ni32Rt(at_i32(6), at_i32(4)))
    same_u32<Nu32(4294967295, 33)>(Nu32Rt(at_u32(4294967295), at_u32(33)))
    same_u32<Nu32(6, 4)>(Nu32Rt(at_u32(6), at_u32(4)))
    same_i64<Ni64(-9223372036854775807, 5)>(
        Ni64Rt(at_i64(-9223372036854775807), at_i64(5)),
    )

    same_i64<Ni64(6, 4)>(Ni64Rt(at_i64(6), at_i64(4)))
    same_u64<Nu64(18446744073709551615, 2)>(
        Nu64Rt(at_u64(18446744073709551615), at_u64(2)),
    )

    same_u64<Nu64(6, 4)>(Nu64Rt(at_u64(6), at_u64(4)))
    same_u128<Nu128(9, 4)>(Nu128Rt(at_u128(9), at_u128(4)))
    same_u128<Nu128(6, 4)>(Nu128Rt(at_u128(6), at_u128(4)))
    same_f32<Nf32(3.0, 0.7)>(Nf32Rt(at_f32(3.0), at_f32(0.7)))
    same_f32<Nf32(0.1, -2.5)>(Nf32Rt(at_f32(0.1), at_f32(-2.5)))
    same_f64<Nf64(3.0, 0.7)>(Nf64Rt(at_f64(3.0), at_f64(0.7)))
    same_f64<Nf64(0.1, -2.5)>(Nf64Rt(at_f64(0.1), at_f64(-2.5)))
    same_types<Types(5, 200)>(TypesRt(at(5), at_u8(200)))
    same_types<Types(0, 3)>(TypesRt(at(0), at_u8(3)))
    same_order<Order(1)>(OrderRt(at(1)))
    same_order<Order(4)>(OrderRt(at(4)))
    same_loops<Loops(1)>(LoopsRt(at(1)))
    same_loops<Loops(2)>(LoopsRt(at(2)))
    same_loops<Loops(4)>(LoopsRt(at(4)))
    same_kid<Kid(3)>(KidRt(at(3)))
    same_forms<Forms(1)>(FormsRt(at(1)))
    same_forms<Forms(3)>(FormsRt(at(3)))
    return if (failed == 0) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
