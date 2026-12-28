// oracle for generic-redefinition.k
template <class T> int g(T x) requires(sizeof(T) == 4) { return 1; }
template <class U> int g(U x) requires(sizeof(U) == 4) { return 2; }   // expected-error: redefinition of g
