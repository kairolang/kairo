#pragma once
struct CharBase {
    unsigned char tag = 0;
    char name[3] = {};
};
struct WideBase {
    unsigned char tag = 0;
    unsigned value = 0;
};
