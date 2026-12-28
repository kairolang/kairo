// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: n=$(printf '%%0250d' 0) && printf 'fn a()   {\n}\n' > %t.d/$n.k && %kfmt --write %t.d/$n.k && %FileCheck --strict-whitespace %s --input-file=%t.d/$n.k
// REQUIRES: shell
// UNSUPPORTED: system-windows
//
// A name with no room for a temporary's suffix after it.

// CHECK: fn a() {
