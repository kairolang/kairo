// A script's top-level bindings stay globals, so a top-level `const` is a
// constant; a binding inside a top-level `if` is a local. The arm of a
// file-scope `eval if` is the file's.
// RUN: { %kairo %s --type-check-only -W SC388 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC388W

const total = 2
// CHECK: naming_conventions_script.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: constant 'total' is not UPPER_SNAKE_CASE; the convention is 'TOTAL'
var Count = 1
// CHECK: naming_conventions_script.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'Count' is not snake_case; the convention is 'count'
eval if true {
    const top_flag = 1
    // CHECK: naming_conventions_script.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: constant 'top_flag' is not UPPER_SNAKE_CASE; the convention is 'TOP_FLAG'
}
if Count > 0 {
    const inner_limit = 2
    const InnerX = 3
    // CHECK: naming_conventions_script.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: variable 'InnerX' is not snake_case; the convention is 'inner_x'
    Count = inner_limit + InnerX + total + top_flag
}
