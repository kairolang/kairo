// The baseline module main.k imports. It has no `@set_file_target` line,
// so its `inline` and generic bodies are built at the compile line's level
// in every object that compiles them, the importer's included, except where
// they adapt to a caller with more features.

pub inline fn twice(a: __builtin_f32x8) -> __builtin_f32x8 { return a + a }

pub fn <T> gen(a: T) -> T { return a }

pub inline fn through(p: *__builtin_f32x8) { *p = *p + *p }

pub inline fn narrow(a: __builtin_f32x4) -> __builtin_f32x4 { return a + a }
