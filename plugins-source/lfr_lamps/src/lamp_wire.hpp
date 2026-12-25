// Versioned lamp-event wire format. Only bounded ASCII fields are accepted; no game/Windows dependency.
#pragma once

#include "lamps.hpp"
#include <string>
#include <string_view>

namespace lfr {
enum class WireKind { invalid, hello, hello2, legacy, tagged };
struct LampRequest {
    WireKind kind = WireKind::invalid;
    std::string session, hex;
    uint32_t seq = 0;
    Car car{};
    Side side = Side::none;
    bool alone = false, turned = false;
};

inline int hex_digit(char c)
{
    return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
}

inline bool is_hex(std::string_view text)
{
    for (char c : text)
        if (hex_digit(c) < 0)
            return false;
    return true;
}

inline LampRequest parse_lamp(std::string_view json)
{
    if (json.size() < 2 || json.front() != '"' || json.back() != '"')
        return {};
    const auto text = json.substr(1, json.size() - 2);
    LampRequest r;
    if (text == "hello") {
        r.kind = WireKind::hello;
        return r;
    }
    if (text.size() == 23 && text.substr(0, 7) == "hello2 " && is_hex(text.substr(7))) {
        r.kind = WireKind::hello2;
        r.session = text.substr(7);
        return r;
    }
    size_t pos = 0;
    if (text.size() == 65 && text.substr(0, 3) == "v2 " && text[19] == ' ' && text[28] == ' ' &&
        is_hex(text.substr(3, 16)) && is_hex(text.substr(20, 8))) {
        r.kind = WireKind::tagged;
        r.session = text.substr(3, 16);
        for (char c : text.substr(20, 8))
            r.seq = (r.seq << 4) | static_cast<uint32_t>(hex_digit(c));
        if (r.seq == 0)
            return {};
        pos = 29;
    } else if (text.size() == 36) {
        r.kind = WireKind::legacy;
    } else {
        return {};
    }
    if (text[pos] < '0' || text[pos] > '3' || text[pos + 1] != ' ' ||
        text[pos + 2] < '0' || text[pos + 2] > '3' || text[pos + 3] != ' ' ||
        !is_hex(text.substr(pos + 4, 32)))
        return {};
    r.side = static_cast<Side>(text[pos] - '0');
    r.alone = ((text[pos + 2] - '0') & 1) != 0;  // 1 = the whole bar
    r.turned = ((text[pos + 2] - '0') & 2) != 0; // 2 = left and right change places on this car
    r.hex = text.substr(pos + 4, 32);
    uint8_t bytes[16];
    for (size_t i = 0; i < 16; ++i)
        bytes[i] = static_cast<uint8_t>((hex_digit(r.hex[2 * i]) << 4) | hex_digit(r.hex[2 * i + 1]));
    std::memcpy(&r.car.lo, bytes, 8);
    std::memcpy(&r.car.hi, bytes + 8, 8);
    return r;
}

// One current session/lease, with a small retired-session ring to ignore ordinary delayed hellos across reload.
// A new generation supersedes old ones; clearing a generation is terminal, even if its show arrives late.
class LampWire {
public:
    enum class Hello { ignored, same, fresh };

    Hello hello(const std::string &session)
    {
        if (session == session_)
            return Hello::same;
        for (const auto &old : retired_)
            if (session == old)
                return Hello::ignored;
        if (!session_.empty())
            retired_[retired_pos_++ % 8] = session_;
        session_ = session;
        seq_ = 0;
        closed_ = true;
        tagged_ = false;
        return Hello::fresh;
    }

    bool accept(const LampRequest &r)
    {
        if (r.kind != WireKind::tagged || r.session != session_ || r.seq < seq_)
            return false;
        if (r.seq == seq_) {
            if (closed_ || r.hex != hex_ ||
                (r.side != Side::none && (r.side != side_ || r.alone != alone_ || r.turned != turned_)))
                return false;
        }
        seq_ = r.seq;
        hex_ = r.hex;
        side_ = r.side;
        alone_ = r.alone;
        turned_ = r.turned;
        closed_ = r.side == Side::none;
        tagged_ = true;
        return true;
    }

    bool tagged_open() const { return tagged_ && !closed_; }
    void legacy() { tagged_ = false; closed_ = true; }

    std::string reply(const char *word) const
    {
        if (!tagged_)
            return word;
        if (closed_)
            return {};
        char seq[9];
        std::snprintf(seq, sizeof(seq), "%08x", seq_);
        return std::string(word) + "2 " + session_ + " " + seq + " " + hex_;
    }

private:
    std::string session_, hex_, retired_[8];
    size_t retired_pos_ = 0;
    uint32_t seq_ = 0;
    Side side_ = Side::none;
    bool alone_ = false, turned_ = false, closed_ = true, tagged_ = false;
};
} // namespace lfr
