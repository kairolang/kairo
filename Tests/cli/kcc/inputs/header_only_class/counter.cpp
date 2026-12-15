// counter.cpp
#include "counter.hh"
class Counter { public: int n = 0; };
Counter* make_counter() { return new Counter(); }
int bump(Counter* c) { return ++c->n; }
void free_counter(Counter* c) { delete c; }
