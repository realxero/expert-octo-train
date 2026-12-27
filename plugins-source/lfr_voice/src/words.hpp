// From a line of text to what the voice models are given. No Windows, no game: tests/voice_test.cpp tries all of it.
#pragma once

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <istream>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>

namespace lfr {

constexpr size_t SHORT_PIECE = 25; // a sentence shorter than this is said together with the next one

inline bool letter(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }
inline bool digit(char c) { return c >= '0' && c <= '9'; }

inline void replace_all(std::string &s, std::string_view from, std::string_view to)
{
    for (size_t at = 0; (at = s.find(from, at)) != std::string::npos; at += to.size())
        s.replace(at, from.size(), to);
}

// Typed quotes, dashes and dots, and one space between words. Anything else that is not plain ASCII is left out.
inline std::string plain(std::string text)
{
    constexpr std::pair<std::string_view, std::string_view> SAME[] = {{"\u2019", "'"}, {"\u2018", "'"}, {"\u201c", "\""},
        {"\u201d", "\""}, {"\u2013", "-"}, {"\u2014", ", "}, {"\u2026", "..."}, {"\u00a0", " "}, {"\u00e9", "e"}, {"\u00f1", "n"}};
    for (const auto &[from, to] : SAME)
        replace_all(text, from, to);
    std::string out;
    for (const char c : text) {
        if (c > ' ' && c < 127)
            out += c;
        else if ((c == ' ' || c == '\t') && !out.empty() && out.back() != ' ')
            out += ' ';
    }
    while (!out.empty() && out.back() == ' ')
        out.pop_back();
    return out;
}

// One piece per sentence, so that the first one is heard while the others are still being made.
inline std::vector<std::string> pieces(const std::string &text)
{
    std::vector<std::string> out;
    std::string now;
    for (size_t i = 0; i < text.size(); ++i) {
        now += text[i];
        const bool ends = (text[i] == '.' || text[i] == '!' || text[i] == '?') && (i + 1 == text.size() || text[i + 1] == ' ');
        if (!ends || now.size() < SHORT_PIECE)
            continue;
        out.push_back(now);
        now.clear();
        if (i + 1 < text.size())
            ++i; // the space
    }
    if (now.empty())
        return out;
    if (!out.empty() && now.size() < SHORT_PIECE)
        out.back() += " " + now;
    else
        out.push_back(now);
    return out;
}

inline std::string number(uint32_t n) // 0 to 9999
{
    static const char *const SMALL[] = {"zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
        "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"};
    static const char *const TENS[] = {"", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"};
    if (n < 20)
        return SMALL[n];
    if (n < 100)
        return std::string(TENS[n / 10]) + (n % 10 != 0 ? std::string(" ") + SMALL[n % 10] : "");
    const uint32_t unit = n < 1000 ? 100 : 1000;
    return number(n / unit) + (unit == 100 ? " hundred" : " thousand") + (n % unit != 0 ? " " + number(n % unit) : "");
}

// How each word sounds, in the symbols of the Kokoro model. words.txt is made by tools/voice-words.mjs.
class Words {
public:
    void read(std::istream &in)
    {
        for (std::string line; std::getline(in, line);) {
            if (!line.empty() && line.back() == '\r')
                line.pop_back();
            const size_t tab = line.find('\t');
            if (line.empty() || line[0] == '#' || tab == std::string::npos)
                continue;
            sounds_[line.substr(0, tab)] = line.substr(tab + 1);
        }
    }
    size_t size() const { return sounds_.size(); }

    std::string sentence(const std::string &text)
    {
        unknown.clear();
        if (const auto whole = sounds_.find(text); whole != sounds_.end()) // said differently than its words one by one
            return whole->second;
        std::string out;
        for (size_t i = 0; i < text.size();) {
            const char c = text[i];
            if (letter(c) || digit(c)) {
                size_t to = i;
                while (to < text.size() && (letter(text[to]) || digit(text[to]) ||
                                            ((text[to] == '\'' || text[to] == '&') && to + 1 < text.size() && letter(text[to + 1]))))
                    ++to;
                out += word(text.substr(i, to - i));
                i = to;
                continue;
            }
            if (std::string_view(" .,!?;:\"()").find(c) != std::string_view::npos)
                out += c;
            else if ((c == '-' || c == '/') && !out.empty() && out.back() != ' ')
                out += ' ';
            ++i;
        }
        return out;
    }

    std::string unknown; // the first word of the last sentence that had to be spelled

private:
    std::string known(const std::string &w) const
    {
        const auto it = sounds_.find(w);
        return it != sounds_.end() ? it->second : std::string{};
    }
    std::string word(const std::string &w)
    {
        if (auto s = known(w == "A" ? "a" : w); !s.empty()) // "A" is the letter there
            return s;
        std::string low = w;
        for (char &c : low)
            c = c >= 'A' && c <= 'Z' ? static_cast<char>(c - 'A' + 'a') : c;
        bool digits = true, any_digit = false, capitals = true;
        for (const char c : w) {
            digits = digits && digit(c);
            any_digit = any_digit || digit(c);
            capitals = capitals && !(c >= 'a' && c <= 'z');
        }
        if (digits && w.size() <= 4 && w[0] != '0')
            return listed(number(static_cast<uint32_t>(std::stoul(w))));
        if (!any_digit && (!capitals || w.size() == 1))
            if (auto s = known(low); !s.empty())
                return s;
        if (!any_digit && !capitals && unknown.empty())
            unknown = w;
        // a plate, a unit or a word nobody listed: letter by letter
        std::string out;
        for (const char c : w) {
            const std::string s = digit(c) ? known(number(static_cast<uint32_t>(c - '0')))
                : letter(c) ? known(std::string(1, static_cast<char>(c >= 'a' ? c - 'a' + 'A' : c))) : std::string{};
            if (!s.empty())
                out += (out.empty() ? "" : " ") + s;
        }
        return out;
    }
    std::string listed(const std::string &names) const
    {
        std::string out;
        for (size_t i = 0; i < names.size();) {
            const size_t to = std::min(names.find(' ', i), names.size());
            out += (out.empty() ? "" : " ") + known(names.substr(i, to - i));
            i = to + 1;
        }
        return out;
    }
    std::unordered_map<std::string, std::string> sounds_;
};

inline std::vector<int32_t> codepoints(std::string_view s)
{
    std::vector<int32_t> out;
    for (size_t i = 0; i < s.size();) {
        const auto b = static_cast<unsigned char>(s[i]);
        const size_t n = b < 0x80 ? 1 : b < 0xE0 ? 2 : b < 0xF0 ? 3 : 4;
        int32_t c = n == 1 ? b : b & (0xFF >> (n + 1));
        for (size_t k = 1; k < n && i + k < s.size(); ++k)
            c = (c << 6) | (static_cast<unsigned char>(s[i + k]) & 0x3F);
        out.push_back(c);
        i += n;
    }
    return out;
}

// "say <id> <voice> <pace in percent> <text>"
struct Ask {
    std::string id, voice, text;
    int pace = 100;
};
inline bool parse_ask(std::string_view line, Ask &out)
{
    const auto next = [&line] {
        const size_t to = std::min(line.find(' '), line.size());
        const std::string word(line.substr(0, to));
        line.remove_prefix(std::min(to + 1, line.size()));
        return word;
    };
    if (next() != "say")
        return false;
    out.id = next();
    out.voice = next();
    const std::string pace = next();
    if (out.id.empty() || out.id.size() > 32 || out.voice.empty() || pace.empty() || pace.size() > 3)
        return false;
    for (const char c : pace)
        if (!digit(c))
            return false;
    out.pace = std::stoi(pace);
    out.text = plain(std::string(line));
    return out.pace >= 50 && out.pace <= 200 && !out.text.empty() && out.text.size() <= 1000;
}

inline std::string file_name(std::string_view what) // FNV-1a, 64 bits
{
    uint64_t h = 0xcbf29ce484222325ULL;
    for (const char c : what)
        h = (h ^ static_cast<unsigned char>(c)) * 0x100000001b3ULL;
    char out[24];
    std::snprintf(out, sizeof(out), "%016llx.wav", static_cast<unsigned long long>(h));
    return out;
}
inline bool our_file(std::string_view name)
{
    if (name.size() != 20 || name.substr(16) != ".wav")
        return false;
    for (const char c : name.substr(0, 16))
        if (!digit(c) && !(c >= 'a' && c <= 'f'))
            return false;
    return true;
}

} // namespace lfr
