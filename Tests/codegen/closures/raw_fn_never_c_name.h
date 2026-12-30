#pragma once
int twice_c(int x);
int twice_c(int x) { return 2 * x; }
typedef int (*cbk)(int);
struct held {
    cbk act;
};
static inline struct held held_make(void) {
    struct held h = {twice_c};
    return h;
}
