// A value parameter is a generic argument only as the argument itself. One
// nested in a type argument (`*M`, `M?`, `[M]`) is a type operand and is
// R023E, as anywhere a type is expected. As the whole argument, or the whole
// argument of a nested argument list (`W<M>`), it stands in.
class <eval N: usize, T> E { }

class <eval K: usize> W { }

fn <eval M: usize> ptr() { var e = E<3, *M>() }

fn <eval M: usize> nullable() { var e = E<3, M?>() }

fn <eval M: usize> vec() { var e = E<3, [M]>() }

fn <eval M: usize> fine() { var e = E<M, W<M>>() }

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: value_param_nested_type_arg_errors.k:9:42: error [R023E]: 'M' is a value parameter and cannot be used as a type
// CHECK-NEXT: value_param_nested_type_arg_errors.k:9:5: note [R023N]: declared as a generic value parameter here
// CHECK: value_param_nested_type_arg_errors.k:11:46: error [R023E]: 'M' is a value parameter and cannot be used as a type
// CHECK-NEXT: value_param_nested_type_arg_errors.k:11:5: note [R023N]: declared as a generic value parameter here
// CHECK: value_param_nested_type_arg_errors.k:13:42: error [R023E]: 'M' is a value parameter and cannot be used as a type
// CHECK-NEXT: value_param_nested_type_arg_errors.k:13:5: note [R023N]: declared as a generic value parameter here
