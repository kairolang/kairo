// `= default` asks for the default of the declared type where it is written:
// a type with none is an error at the word, a local that is assigned later
// and a field that every constructor sets included. No fix-it, only the
// program knows the value. Without a type there is nothing to take a default
// from, and an `eval` constant still needs a value

enum Closed { One = 1, Two }
enum Payload { Num { v: i32 }, Nothing }

class Arg {
    var n: i32
    fn Arg(self, n: i32) {
        self.n = n
    }
}

class Gone {
    fn Gone(self) = delete
}

class Opt {
    var n: i32
    fn Opt(self, n: i32 = 4) {
        self.n = n
    }
}

interface Named {
    fn name(const self) -> i32
}

var    g_flag: bool = default
static g_arg:  Arg  = default
thread g_ptr:  *i32 = default
const  G_FLAG: bool = default

fn locals() {
    var    a: bool            = default
    var    b: *i32            = default
    var    c: Closed          = default
    var    d: Payload         = default
    var    e: Arg             = default
    var    f: Gone            = default
    var    g: (bool, i32)     = default
    var    h: [bool; 2]       = default
    var    i: Opt             = default
    static j: bool            = default
    const  k: bool            = default
    var    m: __builtin_m32x4 = default
}

fn assigned_later() -> bool {
    var late: bool = default
    late = true
    return late
}

fn <T> open(y: T) -> T {
    var t: T = default
    t = y
    return t
}

fn <T impl Named> bounded(y: T) -> T {
    var t: T = default
    return y
}

fn header() {
    for var i: bool = default; i; i = false { }
}

struct Plain {
    var ok:  bool    = default
    var pay: Payload = default
    var n:   i32     = default
}

class Built {
    var    ok: bool = default
    static s:  bool = default
    fn Built(self) {
        self.ok = true
    }
}

class <T> Box {
    var v: T = default
    fn Box(self, v: T) {
        self.v = v
    }
}

union Bits {
    var a: bool = default
    var b: i32
}

class Tag {
    const id: i32 = default
    fn Tag(self) { }
}

fn no_type() {
    var a = default
    var b? = default
    var *c = default
}

eval LIMIT: i32  = default
eval FLAG:  bool = default

module inner {
    pub var in_module: bool = default
    module deeper {
        pub var in_deeper: bool = default
    }

    pub fn body() {
        var in_body: bool = default
    }
}

pub {
    var in_group: bool = default
}

ffi "c++" {
    var in_ffi: bool = default
}

eval {
    var in_eval: bool = default
}

// a tuple has a default only when each element has one: a record that leaves a
// field unset has none, as an array element
struct Part {
    var ok: bool
    var n:  i32  = 2
}

struct Pair {
    var t: (Part, i32) = default
}

struct Row {
    var a: [(Part, i32); 2] = default
}

fn tuples() {
    var t: (Part, i32)        = default
    var u: (i32, (i32, Part)) = default
}

// the reason names a field by what it has written
struct Holder {
    var p: Part = default
}

struct Bare {
    var p: Part
}

var g_holder: Holder = default
var g_bare:   Bare   = default

fn main() -> i32 = 0

// a script's top level holds globals
var s_top: bool = default

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="fix-it"
// CHECK: default_init_word_errors.k:32:23: error [SC519E]: 'g_flag' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:33:23: error [SC519E]: 'g_arg' cannot start from a default: 'Arg' has no default constructor (declare 'fn Arg(self)')
// CHECK: default_init_word_errors.k:34:23: error [SC519E]: 'g_ptr' cannot start from a default: '*i32' is a safe pointer, which is never null, so it has no default
// CHECK: default_init_word_errors.k:35:23: error [SC519E]: 'G_FLAG' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:38:33: error [SC519E]: 'a' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:39:33: error [SC519E]: 'b' cannot start from a default: '*i32' is a safe pointer, which is never null, so it has no default
// CHECK: default_init_word_errors.k:40:33: error [SC519E]: 'c' cannot start from a default: 'Closed' is an enum with no variant of value 0, so no variant is its default
// CHECK: default_init_word_errors.k:41:33: error [SC519E]: 'd' cannot start from a default: 'Payload' is an enum with payloads, so no variant is its default
// CHECK: default_init_word_errors.k:42:33: error [SC519E]: 'e' cannot start from a default: 'Arg' has no default constructor (declare 'fn Arg(self)')
// CHECK: default_init_word_errors.k:43:33: error [SC519E]: 'f' cannot start from a default: the default constructor of 'Gone' is deleted
// CHECK: default_init_word_errors.k:44:33: error [SC519E]: 'g' cannot start from a default: element 0 of '(bool, i32)' has no default ('bool' has no zero state: a default would have to guess true or false)
// CHECK: default_init_word_errors.k:45:33: error [SC519E]: 'h' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:46:5: error [SC116E]: 'i' would be built by a constructor whose arguments all default; declaring it with '= default' is not yet supported
// CHECK-NEXT: fix-it:{{.*}}:{46:33-46:40}:"Opt()"
// CHECK: default_init_word_errors.k:47:33: error [SC519E]: 'j' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:48:33: error [SC519E]: 'k' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:49:33: error [SC519E]: 'm' cannot start from a default: '__builtin_m32x4' has no zero state: each lane is true or false, as a 'bool' is
// CHECK: default_init_word_errors.k:53:22: error [SC519E]: 'late' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:59:16: error [SC519E]: 't' cannot start from a default: no bound of 'T' declares a constructor taking no arguments, so it has no default
// CHECK: default_init_word_errors.k:65:16: error [SC519E]: 't' cannot start from a default: no bound of 'T' declares a constructor taking no arguments, so it has no default
// CHECK: default_init_word_errors.k:70:23: error [SC519E]: 'i' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:74:24: error [SC519E]: 'ok' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:75:24: error [SC519E]: 'pay' cannot start from a default: 'Payload' is an enum with payloads, so no variant is its default
// CHECK: default_init_word_errors.k:80:23: error [SC519E]: 'ok' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:81:23: error [SC519E]: 's' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:88:16: error [SC519E]: 'v' cannot start from a default: no bound of 'T' declares a constructor taking no arguments, so it has no default
// CHECK: default_init_word_errors.k:95:19: error [SC519E]: 'a' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:101:8: error [SC173E]: constructor of 'Tag' does not initialize const field 'id'
// CHECK: default_init_word_errors.k:100:5: note [I900N]: 'id' is declared here with '= default', which gives it no value; assign it in every constructor, or give it one
// CHECK: default_init_word_errors.k:105:5: error [SC046E]: '= default' takes its value from the type, and 'a' declares none; write 'a: T = default'
// CHECK: default_init_word_errors.k:106:5: error [SC046E]: '= default' takes its value from the type, and 'b' declares none; write 'b: T = default'
// CHECK: default_init_word_errors.k:107:5: error [SC046E]: '= default' takes its value from the type, and 'c' declares none; write 'c: T = default'
// CHECK: default_init_word_errors.k:110:6: error [SC185E]: 'LIMIT' is an 'eval' constant and needs an initializer: its value is computed at compile time
// CHECK: default_init_word_errors.k:111:6: error [SC185E]: 'FLAG' is an 'eval' constant and needs an initializer: its value is computed at compile time
// CHECK: default_init_word_errors.k:114:31: error [SC519E]: 'in_module' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:116:35: error [SC519E]: 'in_deeper' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:120:29: error [SC519E]: 'in_body' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:125:26: error [SC519E]: 'in_group' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:129:24: error [SC519E]: 'in_ffi' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:133:25: error [SC519E]: 'in_eval' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
// CHECK: default_init_word_errors.k:144:26: error [SC519E]: 't' cannot start from a default: element 0 of '(Part, i32)' has no default ('Part' has no default constructor: the implicit one cannot build field 'ok', which has no initializer ('bool' has no zero state: a default would have to guess true or false))
// CHECK: default_init_word_errors.k:148:31: error [SC519E]: 'a' cannot start from a default: element 0 of '(Part, i32)' has no default ('Part' has no default constructor: the implicit one cannot build field 'ok', which has no initializer ('bool' has no zero state: a default would have to guess true or false))
// CHECK: default_init_word_errors.k:152:33: error [SC519E]: 't' cannot start from a default: element 0 of '(Part, i32)' has no default ('Part' has no default constructor: the implicit one cannot build field 'ok', which has no initializer ('bool' has no zero state: a default would have to guess true or false))
// CHECK: default_init_word_errors.k:153:33: error [SC519E]: 'u' cannot start from a default: element 1 of '(i32, (i32, Part))' has no default (element 1 of '(i32, Part)' has no default ('Part' has no default constructor: the implicit one cannot build field 'ok', which has no initializer ('bool' has no zero state: a default would have to guess true or false)))
// CHECK: default_init_word_errors.k:165:24: error [SC519E]: 'g_holder' cannot start from a default: 'Holder' has no default constructor: the implicit one cannot build field 'p', which starts from '= default' ('Part' has no default constructor: the implicit one cannot build field 'ok', which has no initializer ('bool' has no zero state: a default would have to guess true or false))
// CHECK: default_init_word_errors.k:166:24: error [SC519E]: 'g_bare' cannot start from a default: 'Bare' has no default constructor: the implicit one cannot build field 'p', which has no initializer ('Part' has no default constructor: the implicit one cannot build field 'ok', which has no initializer ('bool' has no zero state: a default would have to guess true or false))
// CHECK: default_init_word_errors.k:171:19: error [SC519E]: 's_top' cannot start from a default: 'bool' has no zero state: a default would have to guess true or false
