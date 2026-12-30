// What happens to a voice after the model made it: the quiet around it goes, all lines get equally loud, and dispatch is
// heard over a police radio. No Windows, no game.
#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <string>
#include <vector>

namespace lfr {

using Sound = std::vector<float>;
constexpr double LOUDNESS = 0.09, PEAK = 0.89, PAD_S = 0.06; // RMS while somebody speaks; quiet left around the words

inline void even(Sound &a)
{
    float top = 0;
    for (const float x : a)
        top = std::max(top, std::fabs(x));
    if (top < 1e-4f)
        return;
    double sum = 0;
    size_t n = 0;
    for (const float x : a)
        if (std::fabs(x) > 0.05f * top) {
            sum += static_cast<double>(x) * x;
            ++n;
        }
    const double gain = std::min(LOUDNESS / std::sqrt(sum / static_cast<double>(n)), PEAK / top);
    for (float &x : a)
        x = static_cast<float>(x * gain);
}

// false when there is nothing to hear
inline bool trim(Sound &a, int rate)
{
    const size_t block = static_cast<size_t>(rate / 100);
    std::vector<double> level;
    for (size_t i = 0; i < a.size(); i += block) {
        double sum = 0;
        const size_t to = std::min(i + block, a.size());
        for (size_t k = i; k < to; ++k)
            sum += static_cast<double>(a[k]) * a[k];
        level.push_back(std::sqrt(sum / static_cast<double>(block)));
    }
    const double top = level.empty() ? 0 : *std::max_element(level.begin(), level.end());
    if (!(top > 1e-4))
        return false;
    size_t first = 0, last = level.size() - 1;
    while (level[first] < 0.02 * top)
        ++first;
    while (level[last] < 0.02 * top)
        --last;
    const size_t pad = static_cast<size_t>(PAD_S * rate);
    const size_t from = first * block > pad ? first * block - pad : 0, to = std::min((last + 1) * block + pad, a.size());
    a = Sound(a.begin() + static_cast<std::ptrdiff_t>(from), a.begin() + static_cast<std::ptrdiff_t>(to));
    const size_t fade = std::min(pad / 3, a.size() / 2);
    for (size_t i = 0; i < fade; ++i) {
        const float g = static_cast<float>(i) / static_cast<float>(fade);
        a[i] *= g;
        a[a.size() - 1 - i] *= g;
    }
    even(a);
    return true;
}

// Butterworth, order 2 or 1 per step
class Filter {
public:
    Filter(bool high, double hz, double q, int rate) // q 0: order 1
    {
        const double w = 2 * 3.14159265358979 * hz / rate, k = std::tan(w / 2);
        if (q <= 0) {
            const double n = 1 / (1 + k);
            b0 = high ? n : k * n;
            b1 = high ? -n : k * n;
            a1 = (k - 1) * n;
            return;
        }
        const double n = 1 / (1 + k / q + k * k);
        b0 = b2 = high ? n : k * k * n;
        b1 = high ? -2 * n : 2 * k * k * n;
        a1 = 2 * (k * k - 1) * n;
        a2 = (1 - k / q + k * k) * n;
    }
    void run(Sound &a)
    {
        double z1 = 0, z2 = 0;
        for (float &x : a) {
            const double in = x, out = b0 * in + z1;
            z1 = b1 * in - a1 * out + z2;
            z2 = b2 * in - a2 * out;
            x = static_cast<float>(out);
        }
    }

private:
    double b0 = 0, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
};

inline void band(Sound &a, double low, double high, int rate)
{
    for (int twice = 0; twice < 2; ++twice) {
        Filter(true, low, 1.0, rate).run(a); // order 3
        Filter(true, low, 0, rate).run(a);
        Filter(false, high, 0.5412, rate).run(a); // order 4
        Filter(false, high, 1.3066, rate).run(a);
    }
}

// A narrow band, driven a little too hard, with the hiss when the button is let go at the end.
inline void radio(Sound &a, int rate, bool starts, bool ends)
{
    uint32_t seed = static_cast<uint32_t>(a.size()) | 1u;
    const auto noise = [&seed](size_t n) {
        Sound out(n);
        for (float &x : out) {
            double sum = 0; // twelve evenly spread ones make a normal one
            for (int i = 0; i < 12; ++i) {
                seed ^= seed << 13;
                seed ^= seed >> 17;
                seed ^= seed << 5;
                sum += seed / 4294967296.0;
            }
            x = static_cast<float>(sum - 6);
        }
        return out;
    };
    const size_t key = starts ? static_cast<size_t>(0.05 * rate) : 0, tail = ends ? static_cast<size_t>(0.13 * rate) : 0;
    a.insert(a.begin(), key, 0.f);
    a.resize(a.size() + tail, 0.f);
    band(a, 380, 3000, rate);
    Sound hiss = noise(a.size());
    band(hiss, 600, 3400, rate);
    for (size_t i = 0; i < a.size(); ++i)
        a[i] = std::tanh(a[i] * 7) / 3 + hiss[i] * 0.006f;
    band(a, 300, 3400, rate);
    if (tail > 0) {
        Sound burst = noise(tail);
        band(burst, 700, 3600, rate);
        for (size_t i = 0; i < tail; ++i)
            a[a.size() - tail + i] += burst[i] * 0.05f * (1 - 0.8f * static_cast<float>(i) / static_cast<float>(tail));
    }
    even(a);
}

constexpr size_t WAV_HEAD = 44;
inline std::string wav(const Sound &a, int rate) // mono, 16 bits
{
    const auto data = static_cast<uint32_t>(a.size() * 2);
    std::string out;
    const auto put = [&out](uint32_t v, int n) {
        for (int i = 0; i < n; ++i)
            out += static_cast<char>((v >> (8 * i)) & 255);
    };
    out += "RIFF";
    put(36 + data, 4);
    out += "WAVEfmt ";
    put(16, 4);
    put(1, 2);
    put(1, 2);
    put(static_cast<uint32_t>(rate), 4);
    put(static_cast<uint32_t>(rate) * 2, 4);
    put(2, 2);
    put(16, 2);
    out += "data";
    put(data, 4);
    for (const float x : a)
        put(static_cast<uint16_t>(static_cast<int16_t>(std::lround(std::clamp(x, -1.f, 1.f) * 32767))), 2);
    return out;
}
inline uint32_t wav_ms(const std::string &head, uint64_t size) // of a file we made, 0 when it is not one
{
    if (head.size() < WAV_HEAD || size <= WAV_HEAD || head.compare(0, 4, "RIFF") != 0 || head.compare(36, 4, "data") != 0)
        return 0;
    const auto u32 = [&head](size_t at) {
        uint32_t v = 0;
        for (size_t i = 0; i < 4; ++i)
            v |= static_cast<uint32_t>(static_cast<unsigned char>(head[at + i])) << (8 * i);
        return v;
    };
    const uint32_t rate = u32(24);
    if (rate < 8000 || u32(40) != size - WAV_HEAD)
        return 0;
    return static_cast<uint32_t>((size - WAV_HEAD) / 2 * 1000 / rate);
}

} // namespace lfr
