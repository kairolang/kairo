#pragma once
struct S { int a; float f; };
struct T { int a; };
typedef int S::*MP;
typedef float S::*FP;
typedef int T::*MQ;
inline MP mk() { return &S::a; }
inline FP mkf() { return &S::f; }
inline MQ mkq() { return &T::a; }
inline int take_v(MP m) { S s{3, 1.0f}; return s.*m; }
inline int take_rr(MP &&m) { S s{3, 1.0f}; return s.*m; }
