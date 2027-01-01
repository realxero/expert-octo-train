// Optional, user-provided local voices for fictional civilians. GPL-3.0, see NOTICE.md.
// No recording, network, archives or dynamic filenames from dialogue.
#pragma once

#include "sound.hpp"
#include "words.hpp"

#include <array>
#include <filesystem>
#include <fstream>

namespace lfr {

struct Reference {
    Sound samples;
    std::string key;
};

constexpr int REFERENCE_RATE = 24000;
constexpr size_t MAX_REFERENCE_BYTES = 10 * REFERENCE_RATE * 2 + 65536;
constexpr std::string_view PERMISSION = "I have explicit permission to synthesize this voice in LFR.";

inline bool civilian_slot(int slot)
{
    return slot >= 0 && slot < 10 && slot != 2 && slot != 8;
}

// The script gives only civilian dialogue a face-<hex session>-<decimal count> id.
inline bool civilian_id(std::string_view id)
{
    if (!id.starts_with("face-"))
        return false;
    id.remove_prefix(5);
    const auto dash = id.find('-');
    if (dash == 0 || dash > 6 || dash + 1 == id.size())
        return false;
    for (const char c : id.substr(0, dash))
        if (!digit(c) && !(c >= 'a' && c <= 'f'))
            return false;
    for (const char c : id.substr(dash + 1))
        if (!digit(c))
            return false;
    return true;
}

inline uint32_t wave_word(std::string_view bytes, size_t at, size_t length)
{
    uint32_t out = 0;
    for (size_t i = 0; i < length; ++i)
        out |= static_cast<uint32_t>(static_cast<unsigned char>(bytes[at + i])) << (8 * i);
    return out;
}

// Bounded RIFF scan. Accept an editor's extra chunks, but never a second data or fmt chunk.
inline Reference reference(std::string_view bytes)
{
    if (bytes.size() < WAV_HEAD || bytes.size() > MAX_REFERENCE_BYTES || bytes.substr(0, 4) != "RIFF" ||
        bytes.substr(8, 4) != "WAVE" || wave_word(bytes, 4, 4) != bytes.size() - 8)
        return {};
    bool format = false;
    std::string_view data;
    for (size_t pos = 12; pos < bytes.size();) {
        if (bytes.size() - pos < 8)
            return {};
        const auto id = bytes.substr(pos, 4);
        const size_t length = wave_word(bytes, pos + 4, 4);
        pos += 8;
        if (length > bytes.size() - pos || (length & 1) > bytes.size() - pos - length)
            return {};
        const auto chunk = bytes.substr(pos, length);
        if (id == "fmt ") {
            if (format || length < 16 || wave_word(chunk, 0, 2) != 1 || wave_word(chunk, 2, 2) != 1 ||
                wave_word(chunk, 4, 4) != REFERENCE_RATE || wave_word(chunk, 8, 4) != 2 * REFERENCE_RATE ||
                wave_word(chunk, 12, 2) != 2 || wave_word(chunk, 14, 2) != 16)
                return {};
            format = true;
        } else if (id == "data") {
            if (!data.empty() || length % 2 != 0 || length < 6 * REFERENCE_RATE || length > 20 * REFERENCE_RATE)
                return {};
            data = chunk;
        }
        pos += length + (length & 1);
    }
    if (!format || data.empty())
        return {};
    Reference r;
    r.samples.reserve(data.size() / 2);
    double squares = 0, sum = 0;
    for (size_t i = 0; i < data.size(); i += 2) {
        const int raw = static_cast<int>(wave_word(data, i, 2));
        const float sample = static_cast<float>(raw >= 32768 ? raw - 65536 : raw) / 32768.f;
        r.samples.push_back(sample);
        squares += static_cast<double>(sample) * sample;
        sum += sample;
    }
    const auto n = static_cast<double>(r.samples.size());
    if (squares / n - (sum / n) * (sum / n) < 1e-6)
        return {}; // silence or a constant offset
    r.key = "pocket1/" + file_name(data) + "/";
    return r;
}

inline std::string read_small(const std::filesystem::path &path, size_t limit)
{
    std::error_code ec;
    if (!std::filesystem::is_regular_file(path, ec))
        return {};
    const auto size = std::filesystem::file_size(path, ec);
    if (ec || size == 0 || size > limit)
        return {};
    std::ifstream in(path, std::ios::binary);
    std::string bytes(static_cast<size_t>(size), '\0');
    if (!in.read(bytes.data(), static_cast<std::streamsize>(size)) || in.peek() != std::char_traits<char>::eof())
        return {};
    return bytes;
}

inline Reference local_reference(const std::filesystem::path &dir, int slot, char bank = 's')
{
    if (!civilian_slot(slot) || (bank != 's' && bank != 'p'))
        return {};
    const auto name = bank + std::to_string(slot);
    auto allowed = read_small(dir / (name + ".consent.txt"), 100);
    while (!allowed.empty() && (allowed.back() == '\r' || allowed.back() == '\n'))
        allowed.pop_back();
    if (allowed != PERMISSION)
        return {};
    return reference(read_small(dir / (name + ".wav"), MAX_REFERENCE_BYTES));
}

inline constexpr std::array<const char *, 7> POCKET = {
    "pocket/lm_flow.int8.onnx", "pocket/lm_main.int8.onnx", "pocket/encoder.onnx", "pocket/decoder.int8.onnx",
    "pocket/text_conditioner.onnx", "pocket/vocab.json", "pocket/token_scores.json"
};

inline bool has_pocket(const std::filesystem::path &dir)
{
    for (const char *model : POCKET) {
        std::error_code ec;
        const auto path = dir / model;
        if (!std::filesystem::is_regular_file(path, ec) || std::filesystem::file_size(path, ec) == 0 || ec)
            return false;
    }
    return true;
}

// Find speech runs from the final PCM file, including cache hits. The synth does
// not expose phoneme timings. A short silence within one word stays in that run.
inline std::string speech_marks(std::string_view bytes)
{
    if (bytes.size() <= WAV_HEAD || (bytes.size() - WAV_HEAD) % 2 != 0 || bytes.size() > 4 * 1024 * 1024 ||
        bytes.substr(8, 8) != "WAVEfmt " || wave_word(bytes, 20, 4) != 65537 ||
        wave_word(bytes, 32, 4) != 1048578 || wav_ms(std::string(bytes.substr(0, WAV_HEAD)), bytes.size()) == 0)
        return {};
    const size_t rate = wave_word(bytes, 24, 4);
    if (rate > 96000)
        return {};
    const size_t n = (bytes.size() - WAV_HEAD) / 2;
    std::vector<std::pair<size_t, size_t>> runs;
    for (size_t i = 0; i < n; ++i) {
        const auto raw = wave_word(bytes, WAV_HEAD + 2 * i, 2);
        if (raw < 480 || raw > 65536 - 480)
            continue;
        const size_t ms = i * 1000 / rate;
        if (runs.empty() || (runs.size() < 7 && ms >= runs.back().second + 300))
            runs.emplace_back(ms, ms);
        runs.back().second = ms;
    }
    std::string result;
    for (const auto &run : runs) {
        if (run.second - run.first < 60)
            continue;
        if (!result.empty())
            result += ',';
        result += std::to_string(run.first > 30 ? run.first - 30 : 0) + "-" +
                  std::to_string(std::min(run.second + 60, n * 1000 / rate));
    }
    return result;
}

} // namespace lfr
