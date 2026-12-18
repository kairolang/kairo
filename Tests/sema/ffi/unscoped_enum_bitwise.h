#pragma once
struct Counter {
    enum Flags { kNone = 0, kIsRate = 1, kAvg = 2 };
    Flags flags = kIsRate;
};
enum U32E : unsigned { uA = 1, uHigh = 0x80000000u };
enum B8 : unsigned char { bA = 1, bB = 2 };
enum class Scoped { a = 1, b = 2 };
inline Scoped mk() { return Scoped::a; }
