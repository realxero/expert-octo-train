// The two yellow lamps at the back of a police car's light bar, left and right each on its own.
//
// Every flash pattern of a car is a table in memory with an entry for each lamp: a colour number and a moment in time.
// The game only has a pattern with both yellow lamps at once, so this puts a steady yellow into the entry of one of them
// in the table of pattern 1, and puts the old numbers back afterwards. The table, its checks and the lamps' names are from
// VIbrant 0.15.5 by Proper (GPL-3.0). Unlike there no list of car models is needed: a lamp is found by its name.
//
// Nothing in here touches Windows or the game directly. Env does, so the tests can stand in for both.
//   bool readable(uint64_t address, uint32_t bytes)   memory that can be read
//   bool writable(uint64_t address, uint32_t bytes)   memory of the game's own data that can be written
//   bool exists(Car)
//   uint64_t lights(Car)                              the car's light component, 0 = none
//   bool group_on(Car, uint32_t), void set_group(Car, uint32_t, bool)
//   void say(const char *), void answer(const char *)   the log, and the script
#pragma once

#include <cstdint>
#include <cstdio>
#include <cstring>

namespace lfr {

struct Car {
    uint64_t lo = 0, hi = 0;
    bool operator==(const Car &o) const { return lo == o.lo && hi == o.hi; }
};

enum class Side : uint32_t { none = 0, left = 1, right = 2, both = 3 };

constexpr uint32_t ROOF_GROUP = 0xC84B7B84;             // the lamps of flash pattern 1
constexpr uint64_t TABLE_FAMILY = 0x0268C00593B5FC21ULL; // a table of lamps
constexpr uint32_t LEFT_LAMP = 0x9FC888CC, RIGHT_LAMP = 0xC4F8D32C;
constexpr uint32_t STEADY_YELLOW = 0x40000;
constexpr uint32_t HIGHEST_COLOR = 0x20; // the ones seen go to 0x15

constexpr uint32_t MAX_GROUPS = 128, MAX_ROWS = 64, MAX_WORDS = 96, MAX_PER_ROW = 8;
constexpr uint32_t ON_MS = 380, OFF_MS = 260, DARK_MS = 50, WAIT_MS = 1500, SILENCE_MS = 2500, CHECK_MS = 500;

template <class T> T read(uint64_t address)
{
    T value;
    std::memcpy(&value, reinterpret_cast<const void *>(static_cast<uintptr_t>(address)), sizeof(value));
    return value;
}

// The table of one pattern, as it was found.
struct Table {
    uint32_t type = 0, words = 0;
    uint64_t def = 0;
    uint64_t at[MAX_WORDS]{};
    uint32_t value[MAX_WORDS]{};
    int left = -1, right = -1;
};

template <class Env> class Lamps {
public:
    explicit Lamps(Env &env) : env_(env) {}

    // Wanted: yellow on this side. alone = the red and blue lamps stay dark. Said again every second while it is wanted.
    void show(Car car, Side side, bool alone, uint64_t now)
    {
        if (side == Side::none) {
            clear();
            return;
        }
        if (state_ != State::idle && !(car == car_))
            clear();
        heard_ = now;
        const bool other = side != side_ || alone != alone_;
        side_ = side;
        alone_ = alone;
        if (state_ == State::idle) {
            if (car == refused_ && refused_for_good_)
                return env_.answer("no");
            car_ = car;
            state_ = State::waiting;
            since_ = now;
        } else if (state_ == State::on && other) {
            lit_ = false; // the next flash starts at once, on the new side
            next_ = now;
        }
    }

    // Puts the table back.
    void clear()
    {
        if (state_ == State::idle)
            return;
        const bool wrote = state_ == State::on;
        state_ = State::idle;
        side_ = Side::none;
        if (wrote)
            restore();
    }

    void tick(uint64_t now)
    {
        if (state_ == State::idle)
            return;
        if (now - heard_ > SILENCE_MS) {
            env_.say("the script went quiet, putting the lamps back");
            clear();
            return;
        }
        if (!env_.exists(car_)) {
            env_.say("the car is gone");
            state_ = State::idle; // the book remembers what is still in the table
            return;
        }
        if (state_ == State::waiting)
            return wait(now);
        if (dark_) {
            if (now < next_)
                return;
            dark_ = false;
            if (!put(lit_))
                return lose("the table changed");
            env_.set_group(car_, ROOF_GROUP, true);
            next_ = now + (lit_ ? ON_MS : OFF_MS);
        } else if (now >= next_) {
            if (!same())
                return lose("the table changed");
            if (pattern() != 1)
                return lose("the pattern changed");
            lit_ = !lit_;
            dark_ = true;
            env_.set_group(car_, ROOF_GROUP, false);
            next_ = now + DARK_MS;
        } else if (now >= check_) {
            check_ = now + CHECK_MS;
            if (pattern() != 1)
                lose("the pattern changed");
        }
    }

    bool active() const { return state_ == State::on; }

private:
    enum class State { idle, waiting, on };

    // What we put into a table, until it is taken out again. A car can vanish meanwhile, and the next one of its kind has
    // the same table with our numbers still in it.
    struct Note {
        bool used = false;
        uint32_t type = 0, words = 0;
        uint32_t before[MAX_WORDS]{}, ours[MAX_WORDS]{};
    };

    uint32_t pattern()
    {
        const uint64_t c = env_.lights(car_);
        return c != 0 && env_.readable(c, 0x78) ? (read<uint8_t>(c + 0x60) >> 3) & 7u : 0xFFFFFFFFu;
    }

    // Fills t and returns nullptr, or says what is wrong.
    const char *find(Table &t)
    {
        const uint64_t c = env_.lights(car_);
        if (c == 0 || !env_.readable(c, 0x78))
            return "no light component";
        const uint32_t groups = read<uint32_t>(c + 0x6C);
        const uint64_t list = read<uint64_t>(c + 0x70);
        if (groups == 0 || groups > MAX_GROUPS || !env_.readable(list, 40 * groups))
            return "no list of patterns";
        uint64_t def = 0;
        for (uint32_t i = 0; i < groups; ++i) {
            const uint64_t d = read<uint64_t>(list + 40ULL * i + 8);
            if (!env_.readable(d, 160) || read<uint32_t>(d + 0x10) != ROOF_GROUP || read<uint64_t>(d + 0x18) != TABLE_FAMILY)
                continue;
            if (def != 0)
                return "two tables for pattern 1";
            def = d;
        }
        if (def == 0)
            return "no table for pattern 1";
        return rows(def, t);
    }

    const char *rows(uint64_t def, Table &t)
    {
        t = Table{};
        t.def = def;
        t.type = read<uint32_t>(def + 8);
        const uint32_t count = read<uint32_t>(def + 0x90);
        const uint64_t row = read<uint64_t>(def + 0x98);
        if (count == 0 || count > MAX_ROWS || read<uint32_t>(def + 0x94) < count || !env_.readable(row, 24 * count))
            return "no rows";
        for (uint32_t i = 0; i < count; ++i) {
            const uint64_t r = row + 24ULL * i;
            const uint32_t name = read<uint32_t>(r), n = read<uint32_t>(r + 8);
            const uint64_t words = read<uint64_t>(r + 16);
            if (read<uint32_t>(r + 4) != 0 || n == 0 || n > MAX_PER_ROW || read<uint32_t>(r + 12) < n)
                return "a row looks different";
            if (t.words + n > MAX_WORDS || (words & 3) != 0 || !env_.writable(words, 4 * n))
                return "a row is not writable";
            for (uint32_t k = 0; k < n; ++k) {
                const uint32_t v = read<uint32_t>(words + 4ULL * k);
                if ((v >> 16) > HIGHEST_COLOR)
                    return "a colour looks different";
                if (n == 1 && name == LEFT_LAMP)
                    t.left = static_cast<int>(t.words);
                if (n == 1 && name == RIGHT_LAMP)
                    t.right = static_cast<int>(t.words);
                t.at[t.words] = words + 4ULL * k;
                t.value[t.words++] = v;
            }
        }
        return t.left < 0 || t.right < 0 ? "no yellow lamps of its own" : nullptr;
    }

    void wait(uint64_t now)
    {
        if (pattern() != 1 || !env_.group_on(car_, ROOF_GROUP)) {
            if (now - since_ > WAIT_MS)
                refuse("pattern 1 does not come on", false);
            return;
        }
        if (const char *why = find(table_)) {
            describe();
            return refuse(why, true);
        }
        note_ = book(table_);
        if (note_ == nullptr)
            return refuse("too many cars with our numbers", false);
        state_ = State::on;
        lit_ = false;
        dark_ = false;
        next_ = now;
        check_ = now + CHECK_MS;
        env_.say("yellow lamps found, left and right each on its own");
        env_.answer("yes");
    }

    // The entry for this table: an old one when our numbers are still in it, so that the car's own ones are not lost.
    Note *book(const Table &t)
    {
        Note *empty = nullptr;
        for (Note &n : notes_) {
            if (!n.used)
                empty = empty != nullptr ? empty : &n;
            else if (n.type == t.type && n.words == t.words && std::memcmp(n.ours, t.value, 4 * t.words) == 0) {
                env_.say("our numbers were still in this table");
                return &n;
            }
        }
        if (empty != nullptr) {
            empty->used = true;
            empty->type = t.type;
            empty->words = t.words;
            std::memcpy(empty->before, t.value, sizeof(empty->before));
            std::memcpy(empty->ours, t.value, sizeof(empty->ours));
        }
        return empty;
    }

    // The table is where it was, and holds what we put there.
    bool same()
    {
        Table t;
        return find(t) == nullptr && t.def == table_.def && t.words == table_.words &&
               std::memcmp(t.at, table_.at, 8 * t.words) == 0 && std::memcmp(t.value, note_->ours, 4 * t.words) == 0;
    }

    void write(const uint32_t *wanted)
    {
        for (uint32_t i = 0; i < table_.words; ++i)
            if (wanted[i] != note_->ours[i]) {
                *reinterpret_cast<volatile uint32_t *>(static_cast<uintptr_t>(table_.at[i])) = wanted[i];
                note_->ours[i] = wanted[i];
            }
    }

    bool put(bool lit)
    {
        if (!same())
            return false;
        uint32_t wanted[MAX_WORDS]{};
        if (!alone_)
            std::memcpy(wanted, note_->before, sizeof(wanted));
        const uint32_t side = static_cast<uint32_t>(side_);
        wanted[table_.left] = lit && (side & 1) != 0 ? STEADY_YELLOW : 0;
        wanted[table_.right] = lit && (side & 2) != 0 ? STEADY_YELLOW : 0;
        write(wanted);
        return true;
    }

    void restore()
    {
        if (note_ == nullptr || !env_.exists(car_) || !same()) {
            env_.say("could not put the lamps back now, will when a car with this table is lit again");
        } else {
            write(note_->before);
            note_->used = false;
            env_.say("lamps put back");
            if (pattern() == 1) { // the game reads the table when the group comes on
                env_.set_group(car_, ROOF_GROUP, false);
                env_.set_group(car_, ROOF_GROUP, true);
            }
        }
        note_ = nullptr;
    }

    // Something else changed the lights: put back what is possible, and start over when it is still wanted.
    void lose(const char *why)
    {
        env_.say(why);
        clear();
        env_.answer("lost");
    }

    void refuse(const char *why, bool for_good)
    {
        env_.say(why);
        state_ = State::idle;
        refused_ = car_;
        refused_for_good_ = for_good;
        env_.answer("no");
    }

    // For the log: the tables of a car whose lamps have other names, so that they can be added.
    void describe()
    {
        const uint64_t c = env_.lights(car_);
        if (c == 0 || !env_.readable(c, 0x78))
            return;
        const uint32_t groups = read<uint32_t>(c + 0x6C);
        const uint64_t list = read<uint64_t>(c + 0x70);
        if (groups == 0 || groups > MAX_GROUPS || !env_.readable(list, 40 * groups))
            return;
        char line[512];
        for (uint32_t i = 0; i < groups; ++i) {
            const uint64_t d = read<uint64_t>(list + 40ULL * i + 8);
            if (!env_.readable(d, 160) || read<uint64_t>(d + 0x18) != TABLE_FAMILY)
                continue;
            const uint32_t id = read<uint32_t>(d + 0x10), count = read<uint32_t>(d + 0x90);
            const uint64_t row = read<uint64_t>(d + 0x98);
            if (!env_.group_on(car_, id) || count == 0 || count > MAX_ROWS || !env_.readable(row, 24 * count))
                continue;
            int used = std::snprintf(line, sizeof(line), "table %08X type %08X:", id, read<uint32_t>(d + 8));
            for (uint32_t k = 0; k < count; ++k) {
                const uint64_t r = row + 24ULL * k, words = read<uint64_t>(r + 16);
                const uint32_t n = read<uint32_t>(r + 8);
                if (n == 0 || n > MAX_PER_ROW || !env_.readable(words, 4 * n))
                    continue;
                used += std::snprintf(line + used, sizeof(line) - used, " %08X=%X", read<uint32_t>(r), read<uint32_t>(words));
                if (used > static_cast<int>(sizeof(line)) - 32) {
                    env_.say(line);
                    used = std::snprintf(line, sizeof(line), "table %08X more:", id);
                }
            }
            env_.say(line);
        }
    }

    Env &env_;
    State state_ = State::idle;
    Car car_{}, refused_{};
    bool refused_for_good_ = false;
    Side side_ = Side::none;
    bool alone_ = false, lit_ = false, dark_ = false;
    uint64_t heard_ = 0, since_ = 0, next_ = 0, check_ = 0;
    Table table_{};
    Note notes_[8]{};
    Note *note_ = nullptr;
};

} // namespace lfr
