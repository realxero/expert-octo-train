// The text on a car's number plate. Scripts cannot read it, the game took that function away.
//
// The way to it comes from VISE (MIT): docs/re-deep/vehicle-paints-cosmetics-1.0.2.1.md section 3, and its trainer, which
// reads plates like this. Only read here, the plate stays as the game made it.
#pragma once

#include "lamp_wire.hpp"
#include "lamps.hpp"

#include <string>

namespace lfr {

// Where the game keeps the components of its vehicles. The code of LIGHTS_OF_ENTITY, which main.cpp checks byte by byte, uses
// the same three.
constexpr uint64_t KINDS_PER_VEHICLE = 0xABBDFE4, SLOT_LIST = 0xABBDFF0, COMPONENT_POOLS = 0xABBE000;
constexpr uint32_t VISUAL_KIND = 0x16, NO_SLOT = 0xFFFF; // the component for paint, dirt and the plate
constexpr uint32_t MAX_KINDS = 1024, MAX_COMPONENT = 0x100000;
constexpr uint32_t PLATE_SIZE = 0x90, MAX_PLATE = 8;

template <class Env> uint64_t visual_of(Env &env, uint64_t base, uint32_t vehicle)
{
    uint32_t kinds = 0;
    uint64_t slots = 0, pools = 0, pool[2]{}; // the first one, the size of one
    uint16_t slot = NO_SLOT;
    if ((vehicle & 0x003E0000u) != 0x00040000u || !env.load(base + KINDS_PER_VEHICLE, &kinds, 4) || kinds <= VISUAL_KIND ||
        kinds > MAX_KINDS || !env.load(base + SLOT_LIST, &slots, 8) || !env.load(base + COMPONENT_POOLS, &pools, 8) ||
        !env.load(slots + 2 * (static_cast<uint64_t>(vehicle & 0x1FFFF) * kinds + VISUAL_KIND), &slot, 2) || slot == NO_SLOT ||
        !env.load(pools + 16 * VISUAL_KIND, pool, sizeof(pool)) || pool[0] == 0 || pool[1] < 16 || pool[1] > MAX_COMPONENT)
        return 0;
    return pool[0] + slot * pool[1];
}

// Letters, digits and the spaces between them. The game fills a short plate up with spaces on both sides.
inline std::string clean_plate(const char *raw, uint32_t n)
{
    std::string out;
    for (uint32_t i = 0; i < n && raw[i] != 0; ++i) {
        const char c = raw[i] >= 'a' && raw[i] <= 'z' ? static_cast<char>(raw[i] - 'a' + 'A') : raw[i];
        if ((c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || (c == ' ' && !out.empty()))
            out += c;
    }
    while (!out.empty() && out.back() == ' ')
        out.pop_back();
    return out;
}

// Empty when the car has none or anything is not as expected.
template <class Env> std::string plate(Env &env, uint64_t base, Car car)
{
    const uint64_t visual = visual_of(env, base, env.vehicle(car));
    uint64_t owner = 0, first = 0, glyphs = 0;
    uint8_t whole[PLATE_SIZE];
    if (visual == 0 || !env.load(visual + 8, &owner, 8) || !env.load(owner & ~15ULL, &first, 8) || first == 0)
        return {};
    const uint64_t data = env.plate_data(owner);
    if (data == 0 || !env.load(data, whole, sizeof(whole)))
        return {};
    // what the game's function for the text goes through without looking
    const uint64_t font = get<uint64_t>(whole, 0x88);
    char raw[MAX_PLATE]{};
    if (!env.load(font + 0x10, &glyphs, 8) || !env.load(glyphs + 0x54, raw, 5) || !env.load(env.plate_text(data), raw, sizeof(raw)))
        return {};
    return clean_plate(raw, sizeof(raw));
}

// The car's handle as the script writes it, 32 hex digits with or without quotes around them. Empty when it is not one.
inline std::string plate_question(const std::string &json, Car &car)
{
    const size_t at = !json.empty() && json[0] == '"' ? 1 : 0;
    if (json.size() != 32 + 2 * at || (at == 1 && json.back() != '"'))
        return {};
    const std::string hex = json.substr(at, 32);
    if (!is_hex(hex))
        return {};
    uint8_t raw[16];
    for (size_t i = 0; i < 16; ++i)
        raw[i] = static_cast<uint8_t>((hex_digit(hex[2 * i]) << 4) | hex_digit(hex[2 * i + 1]));
    std::memcpy(&car.lo, raw, 8);
    std::memcpy(&car.hi, raw + 8, 8);
    return hex;
}

} // namespace lfr
