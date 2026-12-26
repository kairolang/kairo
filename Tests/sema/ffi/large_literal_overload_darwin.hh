#pragma once
inline int beside_template(long) { return 1; }
template <class T> inline int beside_template(T) { return 2; }
inline int beside_long_long(long) { return 1; }
inline int beside_long_long(long long) { return 2; }
