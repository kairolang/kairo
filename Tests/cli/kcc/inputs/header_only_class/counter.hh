// counter.hh
#pragma once
class Counter;
Counter* make_counter();
int bump(Counter* c);
void free_counter(Counter* c);
