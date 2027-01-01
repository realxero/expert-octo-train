// The words between the script, the plugin and the helper. No Windows, no game.
#pragma once

#include <cstdint>
#include <string>
#include <string_view>

namespace lfr {

constexpr size_t MAX_ASK = 1200;

// The text inside a JSON string, as one line. Empty when it is no string or too long.
inline std::string text_of(std::string_view json)
{
    if (json.size() < 2 || json.size() > 6 * MAX_ASK || json.front() != '"' || json.back() != '"')
        return {};
    std::string out;
    const auto add = [&out](uint32_t c) {
        if (c < 32)
            out += ' ';
        else if (c < 0x80)
            out += static_cast<char>(c);
        else if (c < 0x800) {
            out += static_cast<char>(0xC0 | (c >> 6));
            out += static_cast<char>(0x80 | (c & 63));
        } else {
            out += static_cast<char>(0xE0 | (c >> 12));
            out += static_cast<char>(0x80 | ((c >> 6) & 63));
            out += static_cast<char>(0x80 | (c & 63));
        }
    };
    for (size_t i = 1; i + 1 < json.size(); ++i) {
        const auto c = static_cast<unsigned char>(json[i]);
        if (c == '"')
            return {};
        if (c != '\\') {
            if (c < 32)
                out += ' ';
            else
                out += json[i];
            continue;
        }
        if (++i + 1 >= json.size())
            return {};
        const char e = json[i];
        if (e != 'u') {
            add(e == 'n' || e == 't' || e == 'r' || e == 'b' || e == 'f' ? ' ' : static_cast<unsigned char>(e));
            continue;
        }
        if (i + 5 >= json.size())
            return {};
        uint32_t v = 0;
        for (size_t k = 1; k <= 4; ++k) {
            const char h = json[i + k];
            const int d = h >= '0' && h <= '9' ? h - '0' : h >= 'a' && h <= 'f' ? h - 'a' + 10 : h >= 'A' && h <= 'F' ? h - 'A' + 10 : -1;
            if (d < 0)
                return {};
            v = v * 16 + static_cast<uint32_t>(d);
        }
        i += 4;
        if (v < 0xD800 || v > 0xDFFF) // half of a pair: an emoji, nobody can say it
            add(v);
    }
    return out.size() <= MAX_ASK ? out : std::string{};
}

// The script uses <lowercase hex session>-<decimal counter> for the
// radio and officer, with a face- prefix only on civilian dialogue.
inline bool session_id(std::string_view id)
{
    const auto dash = id.find('-');
    return !id.empty() && id.size() <= 32 && dash > 0 && dash <= 6 && dash + 1 < id.size() &&
           id.substr(0, dash).find_first_not_of("0123456789abcdef") == std::string_view::npos &&
           id.substr(dash + 1).find_first_not_of("0123456789") == std::string_view::npos;
}

inline bool civilian_id(std::string_view id)
{
    return id.size() <= 32 && id.starts_with("face-") && session_id(id.substr(5));
}

inline std::string_view cancel_id(std::string_view line)
{
    if (!line.starts_with("cancel "))
        return {};
    const auto id = line.substr(7);
    return session_id(id) || civilian_id(id) ? id : std::string_view{};
}

// A capability advertisement lists only civilian voice slots, once each in order.
inline bool assigned_slots(std::string_view digits)
{
    if (digits.empty() || digits.size() > 8 || digits.find_first_not_of("01345679") != std::string_view::npos)
        return false;
    for (size_t i = 1; i < digits.size(); ++i)
        if (digits[i] <= digits[i - 1])
            return false;
    return true;
}

// What the helper says goes to the script as it is, when it is made of nothing that JSON would have to escape.
inline bool plain_line(std::string_view s)
{
    if (s.empty() || s.size() > 200)
        return false;
    for (const char c : s)
        if (c < ' ' || c > '~' || c == '"' || c == '\\')
            return false;
    return true;
}

} // namespace lfr
