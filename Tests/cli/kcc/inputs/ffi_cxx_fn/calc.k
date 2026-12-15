// calc.k
// A pub ffi "c++" fn with no body is the C++ function of the module's
// namespace (`calc`); impl.cpp defines it.
pub ffi "c++" fn cxx_twice(x: i32) -> i32
