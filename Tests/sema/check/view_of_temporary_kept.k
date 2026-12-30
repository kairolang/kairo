// A range of a vector and a range, `trim` or another view of a string read
// storage of what they are taken from. Of a temporary that owns it, they die
// with the statement: kept in a variable, a field or a container, or
// returned, each is an error with a note at what makes the temporary. A
// string a function returns owns its bytes when every `return` gives text
// built there or a literal, and at least one is not a literal.

class Buf {
    pub var v: [i32]

    fn Buf(self, n: i32) {
        self.v = [n, n + 1, n + 2]
    }

    fn all(const self) -> [const i32;] {
        return self.v[0..2]
    }
}

class Held {
    pub var s: string

    fn Held(self, a: string) {
        self.s = a
    }
}

struct Tag {
    var name: string
}

fn mk(n: i32) -> string {
    return f" item {n} "
}

fn grown(const x: string) -> string {
    var out = string()
    out.push_string(x)
    return out
}

fn either(c: bool, const x: string) -> string {
    if c {
        return ""
    }

    return x.copy() + "!"
}

fn maybe(c: bool) -> string? {
    return if c => null else => mk(1)
}

fn passed(const x: string) -> string = grown(x)

fn nums() -> [i32] {
    return [1, 2, 3]
}

fn kept(const x: string, c: bool) {
    var a = mk(1).trim()
    var b = mk(1)[0..3]
    var d = mk(1)[1..][1..]
    var e = (x.copy() + "!").view()
    var f = f"<{x}>".trim_end()
    var g = x.copy()[1..]
    var h = grown(x)[1..]
    var i = either(c, x)[1..]
    var j = passed(x).trim_start()
    var k = unwrap!(maybe(c)).trim()
    var l = (maybe(c) ?? "none")[1..]
    var m = if c => mk(1).trim() else => "none"
    var n = mk(1).strip_prefix(" ") ?? "none"
}

fn stored(const x: string, @inout to: [string]) {
    var a: string = ""
    a = mk(1).trim()
    var t = Tag { name: mk(1)[1..] }
    t.name = mk(2)[1..]
    var h = Held(mk(1).trim())
    to.push(mk(1).trim())
}

fn returned() -> string {
    return mk(1)[1..]
}

fn slices(@inout to: [[const i32;]]) {
    var a = Buf(7).all()
    const b = nums()[0..2]
    const c = Buf(7).v[1..]
    to.push(nums()[..1])
}

fn returned_slice() -> [const i32;] {
    return nums()[1..]
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: view_of_temporary_kept.k:61:13: error [SC484E]: a string view that borrows a temporary initializes 'a', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{61:25-61:25}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:61:13: note [I900N]: the string view borrows the temporary 'mk' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{61:5-61:5}:"var tmp = mk(1)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{61:13-61:18}:"tmp"
// CHECK: view_of_temporary_kept.k:62:13: error [SC484E]: a string view that borrows a temporary initializes 'b', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{62:24-62:24}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:62:13: note [I900N]: the string view borrows the temporary 'mk' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{62:5-62:5}:"var tmp = mk(1)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{62:13-62:18}:"tmp"
// CHECK: view_of_temporary_kept.k:63:13: error [SC484E]: a string view that borrows a temporary initializes 'd', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{63:28-63:28}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:63:13: note [I900N]: the string view borrows the temporary 'mk' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{63:5-63:5}:"var tmp = mk(1)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{63:13-63:18}:"tmp"
// CHECK: view_of_temporary_kept.k:64:14: error [SC484E]: a string view that borrows a temporary initializes 'e', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{64:36-64:36}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:64:14: note [I900N]: the string view borrows this temporary
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{64:5-64:5}:"var tmp = x.copy() + \"!\"\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{64:14-64:28}:"tmp"
// CHECK: view_of_temporary_kept.k:65:14: error [SC484E]: a string view that borrows a temporary initializes 'f', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{65:32-65:32}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:65:14: note [I900N]: the string view borrows this temporary
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{65:5-65:5}:"var tmp = f\"<{x}>\"\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{65:13-65:21}:"tmp"
// CHECK: view_of_temporary_kept.k:66:13: error [SC484E]: a string view that borrows a temporary initializes 'g', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{66:26-66:26}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:66:13: note [I900N]: the string view borrows the temporary 'copy' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{66:5-66:5}:"var tmp = x.copy()\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{66:13-66:21}:"tmp"
// CHECK: view_of_temporary_kept.k:67:13: error [SC484E]: a string view that borrows a temporary initializes 'h', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{67:26-67:26}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:67:13: note [I900N]: the string view borrows the temporary 'grown' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{67:5-67:5}:"var tmp = grown(x)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{67:13-67:21}:"tmp"
// CHECK: view_of_temporary_kept.k:68:13: error [SC484E]: a string view that borrows a temporary initializes 'i', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{68:30-68:30}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:68:13: note [I900N]: the string view borrows the temporary 'either' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{68:5-68:5}:"var tmp = either(c, x)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{68:13-68:25}:"tmp"
// CHECK: view_of_temporary_kept.k:69:13: error [SC484E]: a string view that borrows a temporary initializes 'j', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{69:35-69:35}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:69:13: note [I900N]: the string view borrows the temporary 'passed' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{69:5-69:5}:"var tmp = passed(x)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{69:13-69:22}:"tmp"
// CHECK: view_of_temporary_kept.k:70:13: error [SC484E]: a string view that borrows a temporary initializes 'k', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{70:37-70:37}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:70:21: note [I900N]: the string view borrows the temporary 'maybe' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{70:5-70:5}:"var tmp = maybe(c)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{70:21-70:29}:"tmp"
// CHECK: view_of_temporary_kept.k:71:14: error [SC484E]: a string view that borrows a temporary initializes 'l', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{71:38-71:38}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:71:14: note [I900N]: the string view borrows this temporary
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{71:5-71:5}:"var tmp = maybe(c) ?? \"none\"\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{71:14-71:32}:"tmp"
// CHECK: view_of_temporary_kept.k:72:13: error [SC484E]: a string view that borrows a temporary initializes 'm', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{72:33-72:33}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:72:21: note [I900N]: the string view borrows the temporary 'mk' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{72:5-72:5}:"var tmp = mk(1)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{72:21-72:26}:"tmp"
// CHECK: view_of_temporary_kept.k:73:13: error [SC484E]: a string view that borrows a temporary initializes 'n', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:73:13: note [I900N]: the string view borrows the temporary 'mk' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{73:5-73:5}:"var tmp = mk(1)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{73:13-73:18}:"tmp"
// CHECK: view_of_temporary_kept.k:78:9: error [SC484E]: a string view that borrows a temporary is assigned, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{78:21-78:21}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:78:9: note [I900N]: the string view borrows the temporary 'mk' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{78:5-78:5}:"var tmp = mk(1)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{78:9-78:14}:"tmp"
// CHECK: view_of_temporary_kept.k:79:13: error [SC484E]: a 'Tag' that borrows a temporary initializes 't', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{79:35-79:35}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:79:25: note [I900N]: the 'Tag' borrows the temporary 'mk' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{79:5-79:5}:"var tmp = mk(1)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{79:25-79:30}:"tmp"
// CHECK: view_of_temporary_kept.k:80:14: error [SC484E]: a string view that borrows a temporary is assigned, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{80:24-80:24}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:80:14: note [I900N]: the string view borrows the temporary 'mk' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{80:5-80:5}:"var tmp = mk(2)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{80:14-80:19}:"tmp"
// CHECK: view_of_temporary_kept.k:81:13: error [SC484E]: a 'Held' that borrows a temporary initializes 'h', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{81:30-81:30}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:81:18: note [I900N]: the 'Held' borrows the temporary 'mk' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{81:5-81:5}:"var tmp = mk(1)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{81:18-81:23}:"tmp"
// CHECK: view_of_temporary_kept.k:82:13: error [SC484E]: a string view that borrows a temporary is stored by 'push' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{82:25-82:25}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:82:13: note [I900N]: the string view borrows the temporary 'mk' returns here
// CHECK: view_of_temporary_kept.k:86:12: error [SC484E]: a string view that borrows a temporary is returned from the function, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{86:22-86:22}:".copy()"
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:86:12: note [I900N]: the string view borrows the temporary 'mk' returns here
// CHECK: view_of_temporary_kept.k:90:13: error [SC484E]: a slice that borrows a temporary initializes 'a', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:90:13: note [I900N]: the slice borrows this temporary
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{90:5-90:5}:"var tmp = Buf(7)\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{90:13-90:19}:"tmp"
// CHECK: view_of_temporary_kept.k:91:15: error [SC484E]: a slice that borrows a temporary initializes 'b', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:91:15: note [I900N]: the slice borrows the temporary 'nums' returns here
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{91:5-91:5}:"var tmp = nums()\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{91:15-91:21}:"tmp"
// CHECK: view_of_temporary_kept.k:92:15: error [SC484E]: a slice that borrows a temporary initializes 'c', but the temporary is destroyed at the end of the statement
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:92:15: note [I900N]: the slice borrows this temporary
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{92:5-92:5}:"var tmp = Buf(7).v\n    "
// CHECK-NEXT: fix-it:"{{.*}}view_of_temporary_kept.k":{92:15-92:23}:"tmp"
// CHECK: view_of_temporary_kept.k:93:13: error [SC484E]: a slice that borrows a temporary is stored by 'push' past the call, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:93:13: note [I900N]: the slice borrows the temporary 'nums' returns here
// CHECK: view_of_temporary_kept.k:97:12: error [SC484E]: a slice that borrows a temporary is returned from the function, but the temporary is destroyed at the end of the statement
// CHECK-NEXT: {{.*}}view_of_temporary_kept.k:97:12: note [I900N]: the slice borrows the temporary 'nums' returns here
