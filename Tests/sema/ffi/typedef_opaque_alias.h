#pragma once
struct S { int a; int b; };
typedef int S::*MP;
typedef MP MP2;
inline MP mk() { return &S::b; }
inline MP2 mk2() { return &S::a; }
inline int take_rr(MP &&m) { S s{3, 4}; return s.*m; }
inline int take_v(MP m) { S s{3, 4}; return s.*m; }
inline int take_lr(MP &m) { S s{3, 4}; return s.*m; }
inline int take_cr(const MP &m) { S s{3, 4}; return s.*m; }
inline const MP cmk() { return &S::b; }
inline int S::*const cmk2() { return &S::a; }
inline const MP &cref() { static MP m = &S::b; return m; }
