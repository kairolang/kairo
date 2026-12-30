#pragma once

struct Big {
    int n;
    int b[1024];
    explicit Big(int);
    ~Big();
};

Big make_big(int);
int read_big(const Big &);
int next_int(int);
