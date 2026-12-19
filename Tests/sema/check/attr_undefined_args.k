// An argument list an attribute does not define is SC144E, whatever the
// attribute: one that takes no arguments rejects every argument, one that
// takes a bare word rejects any other, and each error carries a fix-it that
// removes the list. The attributes with arguments of their own keep their
// own messages. The forms every attribute takes are in the table
// (LangAttrs::takes_arguments and arg_words), so a form the table lists
// is accepted (attr_documented_forms.k).

@unwind(never)
fn a(x: i32) -> i32 {
    return x
}

@unwind(banana)
fn b(x: i32) -> i32 {
    return x
}

@no_unwind(1)
fn c(x: i32) -> i32 {
    return x
}

@hot_path(1)
fn d(x: i32) -> i32 {
    return x
}

@cold_path(x, y)
fn e(x: i32) -> i32 {
    return x
}

@pure(x)
fn f(x: i32) -> i32 {
    return x
}

@no_inline(1)
fn g(x: i32) -> i32 {
    return x
}

@always_inline(1)
fn h(x: i32) -> i32 {
    return x
}

@open(1)
enum E {
    A,
    B
}

class S {
    var n: i32

    @implicit(1)
    fn op as (const self) -> i32 {
        return self.n
    }

    @copy(1)
    fn S(self, other: Self) {
        self.n = other.n
    }
}

// an attribute with arguments of its own keeps its own message
@deprecated(1)
fn k(x: i32) -> i32 {
    return x
}

@layout(banana)
struct L {
    var a: i32
}

@init_priority("x")
var g1: i32 = 0

fn main() -> i32 {
    var x = 1
    @likely(1)
    if x == 1 {
        x = 2
    }

    @unlikely(x)
    if x == 1 {
        x = 3
    }

    @unpredictable(1)
    if x == 1 {
        x = 4
    }

    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: attr_undefined_args.k:9:1: error [SC144E]: '@unwind' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{9:8-9:15}:""
// CHECK-DAG: attr_undefined_args.k:14:1: error [SC144E]: '@unwind' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{14:8-14:16}:""
// CHECK-DAG: attr_undefined_args.k:19:1: error [SC144E]: '@no_unwind' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{19:11-19:14}:""
// CHECK-DAG: attr_undefined_args.k:24:1: error [SC144E]: '@hot_path' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{24:10-24:13}:""
// CHECK-DAG: attr_undefined_args.k:29:1: error [SC144E]: '@cold_path' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{29:11-29:17}:""
// CHECK-DAG: attr_undefined_args.k:34:1: error [SC144E]: '@pure' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{34:6-34:9}:""
// CHECK-DAG: attr_undefined_args.k:39:1: error [SC144E]: '@no_inline' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{39:11-39:14}:""
// CHECK-DAG: attr_undefined_args.k:44:1: error [SC144E]: '@always_inline' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{44:15-44:18}:""
// CHECK-DAG: attr_undefined_args.k:49:1: error [SC144E]: '@open' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{49:6-49:9}:""
// CHECK-DAG: attr_undefined_args.k:58:5: error [SC144E]: '@implicit' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{58:14-58:17}:""
// CHECK-DAG: attr_undefined_args.k:63:5: error [SC144E]: '@copy' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{63:10-63:13}:""
// CHECK-DAG: attr_undefined_args.k:85:5: error [SC144E]: '@likely' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{85:12-85:15}:""
// CHECK-DAG: attr_undefined_args.k:90:5: error [SC144E]: '@unlikely' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{90:14-90:17}:""
// CHECK-DAG: attr_undefined_args.k:95:5: error [SC144E]: '@unpredictable' takes no arguments
// CHECK-DAG: fix-it:"{{.*}}attr_undefined_args.k":{95:19-95:22}:""
// CHECK-DAG: attr_undefined_args.k:70:{{[0-9]+}}: error [SC144E]: '@deprecated' takes no argument or one string literal
// CHECK-DAG: attr_undefined_args.k:75:{{[0-9]+}}: error [SC144E]: '@layout' names the layout to keep
// CHECK-DAG: attr_undefined_args.k:80:{{[0-9]+}}: error [SC144E]: '@init_priority' takes one integer literal
