#pragma once

struct NarrowSink {
    int last = 0;
    void num(const unsigned short &) { last = 1; }
    void num(unsigned short &&) { last = 2; }
};
