// RUN: { %kairo %s --syntax-only 2>&1 || true; } | %FileCheck %s --allow-empty
// A file that is only comments: the cursor lands on the end-of-input token
// right away, and nothing may be reported for it.
// CHECK-NOT: error
// CHECK-NOT: warning
/// a doc comment with nothing after it
