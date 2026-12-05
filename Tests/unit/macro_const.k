// C macro bodies as integer constants (Sema/Foreign/MacroConst), through
// their own Test()s: literal typing per suffix and radix, promotion and the
// usual arithmetic conversions, the evaluator's value table on an LP64 and
// an LLP64 target with every refusal reason, cast type names, and
// flattening with cycles, empty bodies and function-like macros.

// --- lit wiring -----------------------------------------------------------
// RUN: %kunit MacroCTypes MacroCLiteral MacroCTypeName MacroCEval MacroFlatten | %FileCheck %s
// CHECK-NOT: {{^}}FAIL
// CHECK: ok MacroCTypes
// CHECK: ok MacroCLiteral
// CHECK: ok MacroCTypeName
// CHECK: ok MacroCEval
// CHECK: ok MacroFlatten
