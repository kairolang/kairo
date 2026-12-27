#pragma once

constexpr int pick(int a) { if consteval { return 1; } else { return a; } }
