#pragma once

constexpr unsigned K_LIMIT = 5u;
constexpr int K_NEG = -3;
constexpr bool K_ON = true;
constexpr bool K_OFF = false;
struct Limits {
    static constexpr int MAX = 8;
};

// Not constexpr: run-time values to Kairo.
const int K_CONST = 6;
inline unsigned K_MUT = 3;
