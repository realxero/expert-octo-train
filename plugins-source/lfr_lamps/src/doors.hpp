// The game's own list of doors, gates included: which ones are loaded, whether they are locked and how far open. Only read
// here, the script opens them with the game's functions.
//
// Where the list is and what is in it comes from VISE's notes (docs/re-deep/world-doors-1.0.2.1.md, MIT), checked there in
// the running game: a hash map in groups of 16, about 1,250 doors, of which about 25 around you have an object.
#pragma once

#include "lamps.hpp"

#include <string>

namespace lfr {

constexpr uint64_t DOOR_MAP = 0x7C22880, OBJECT_POOL = 0xABBE2E8;
constexpr uint32_t MAX_DOOR_GROUPS = 1024, DOOR_GROUP = 0x110, NO_OBJECT = 0x1FFFF, MAX_DOORS = 60;

inline float half_float(uint16_t h)
{
    const int exponent = (h >> 10) & 31, fraction = h & 1023;
    if (exponent == 31)
        return 0;
    float v = static_cast<float>(exponent != 0 ? 1024 + fraction : fraction);
    for (int e = exponent != 0 ? exponent : 1; e < 25; ++e)
        v /= 2;
    for (int e = exponent; e > 25; --e)
        v *= 2;
    return (h & 0x8000) != 0 ? -v : v;
}

// The object a door's number leads to, 0 when it is not (or no longer) there. The same test as the game's own.
template <class Env> uint64_t object_of(Env &env, uint64_t base, uint32_t number)
{
    uint64_t pool = 0;
    uint8_t p[56];
    if (!env.load(base + OBJECT_POOL, &pool, 8) || pool == 0 || !env.load(pool, p, sizeof(p)))
        return 0;
    const uint64_t items = get<uint64_t>(p, 0), flags = get<uint64_t>(p, 40);
    const uint32_t size = get<uint32_t>(p, 8), capacity = get<uint32_t>(p, 12), mask = get<uint32_t>(p, 48), i = number & 0x1FFFF;
    uint32_t flag = 0;
    if (items == 0 || size < 0xA0 || size > 0x1000 || i >= capacity || !env.load(flags + 4ULL * i, &flag, 4))
        return 0;
    return (flag & 0x7FE0000) == (number & 0xFFFE0000) && (~flag & mask) == 0 ? items + static_cast<uint64_t>(i) * size : 0;
}

// "<id> <flags> <how far open in thousandths> <handle>;" for each loaded door, all in hex but the third.
template <class Env> std::string doors(Env &env, uint64_t base)
{
    std::string out;
    uint32_t groups = 0, found = 0;
    uint64_t list = 0;
    if (!env.load(base + DOOR_MAP, &groups, 4) || !env.load(base + DOOR_MAP + 8, &list, 8) || groups == 0 ||
        groups > MAX_DOOR_GROUPS || (groups & (groups - 1)) != 0)
        return out;
    for (uint32_t g = 0; g < groups && found < MAX_DOORS; ++g) {
        uint8_t group[DOOR_GROUP];
        if (!env.load(list + static_cast<uint64_t>(g) * DOOR_GROUP, group, sizeof(group)))
            return out;
        for (uint32_t i = 0; i < 16 && found < MAX_DOORS; ++i) {
            const uint64_t id = get<uint64_t>(group, 16 + 16 * i);
            uint8_t door[0xF2];
            if ((group[i] & 0x80) != 0 || group[i] != (id & 0x7F) || !env.load(get<uint64_t>(group, 24 + 16 * i), door, sizeof(door)) ||
                get<uint64_t>(door, 0x10) != id || (get<uint32_t>(door, 0x2C) & 0x1FFFF) == NO_OBJECT)
                continue;
            const uint64_t object = object_of(env, base, get<uint32_t>(door, 0x2C));
            const Car handle = object != 0 ? env.handle_of(object) : Car{};
            if (handle.lo == 0)
                continue;
            char line[96];
            int n = std::snprintf(line, sizeof(line), "%016llX %08X %d ", static_cast<unsigned long long>(id), get<uint32_t>(door, 0x34),
                                  static_cast<int>(half_float(get<uint16_t>(door, 0xEA)) * 1000));
            uint8_t raw[16];
            std::memcpy(raw, &handle.lo, 8);
            std::memcpy(raw + 8, &handle.hi, 8);
            for (const uint8_t b : raw)
                n += std::snprintf(line + n, sizeof(line) - n, "%02x", b);
            out += line;
            out += ';';
            ++found;
        }
    }
    return out;
}

} // namespace lfr
