// RUN: python3 -I %S/inputs/keep_xattr.py %kfmt %t.d | %FileCheck %s
// REQUIRES: host-linux
//
// A file's extended attributes, an access list among them, outlive a rewrite,
// also where a new file in the directory has attributes of the same names.

// CHECK: note: {{kept, rewritten|unsupported}}
// CHECK-NOT: tmp-
// CHECK: access list: {{kept, rewritten|unsupported}}
// CHECK-NOT: tmp-
