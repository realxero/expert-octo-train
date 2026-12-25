// The turn signal of a police car's light bar: yellow light that fills the bar towards the left, towards the right, or from
// the middle outwards, holds, and goes dark, like the sequential turn signals of a car. Two ways of showing it:
//   alone: every lamp of the bar, front and back, is part of it. For driving with the emergency lights off.
//   else:  the back is yellow, the front flashes red on the left and blue on the right. For directing traffic.
//
// Every flash pattern of a car is a table in memory with an entry for each lamp: a colour number and a moment in time.
// The game has no pattern like that, so this writes one step of it after the other, and puts the old numbers back at the
// end. The game reads a table when its lamps come on, never while they are on (seen in game, 2026-12-24: off and on again at
// once is too short, the old step stays). So two tables take turns: the next step goes into the one that is dark, and
// then the two change places. A car with only one goes dark for a moment between two steps. Lamps that were switched on
// this way stay on whatever the pattern, so they are switched off at the end.
//
// The table, its checks and the lamps' names are from VIbrant 0.15.5 by Proper (GPL-3.0). Unlike there no list of car
// models is needed: a lamp is found by its name (roof_siren1 to 12, and four in the middle).
//
// Nothing in here touches Windows or the game directly. Env does, so the tests can stand in for both.
//   bool load(uint64_t address, void *to, uint32_t bytes)   false when it cannot be read, never a crash
//   bool store(uint64_t address, uint32_t value)            the same for writing
//   bool writable(uint64_t address, uint32_t bytes)         memory of the game's own data that may be written
//   bool exists(Car)
//   uint64_t lights(Car)                                    the car's light component, 0 = none
//   bool group_on(Car, uint32_t), void set_group(Car, uint32_t, bool)
//   void release_group(Car, uint32_t)                       the game decides about these lamps again
//   void say(const char *), void answer(const char *)       the log, and the script
#pragma once

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <initializer_list>

namespace lfr {

struct Car {
    uint64_t lo = 0, hi = 0;
    bool operator==(const Car &o) const { return lo == o.lo && hi == o.hi; }
};

enum class Side : uint32_t { none = 0, left = 1, right = 2, both = 3 };

constexpr uint32_t ROOF_GROUP = 0xC84B7B84;             // the lamps of flash pattern 1
constexpr uint64_t TABLE_FAMILY = 0x0268C00593B5FC21ULL; // a table of lamps
// The tables of the other flash patterns: one of them is the second to take turns with.
constexpr uint32_t OTHER_GROUPS[] = {0xAF0295EA, 0x3DDD5275, 0x1B56E8B8};
// The bar in eight columns, from the car's left to its right. The numbers run round the bar the way the front is read by
// somebody who stands before the car: 1 is at the car's right, 4 at its left, 5 and 6 are the left end, 7 to 10 the back from
// left to right, 11 and 12 the right end. (seen on the Montagne from behind and from the front, 2026-12-25)
// The two in the middle, front and back, have other names, and not every bar has them.
// On other cars left and right are the other way round, with the very same bar: the Buffalo (seen, 2026-12-25). The script knows
// which (duty/bar_side) and says so with `turned`.
constexpr uint32_t COLUMNS = 8;
struct Lamp {
    uint32_t name;
    int8_t column;
    bool back;
};
constexpr uint32_t MIDDLE_LEFT = 0xC4F8D32C, MIDDLE_RIGHT = 0x9FC888CC; // at the back
constexpr Lamp LAMPS[] = {{0x06EB1E68, 0, true}, {0x5A64C55A, 1, true}, {0x744AF926, 2, true}, {MIDDLE_LEFT, 3, true},
    {MIDDLE_RIGHT, 4, true}, {0x3DF80C81, 5, true}, {0x81063F98, 6, true}, {0x5B71746F, 7, true}, {0xF58E7BB3, 0, false},
    {0x2366D75F, 1, false}, {0x123334F8, 2, false}, {0x0D756428, 3, false}, {0x3DCFBEAD, 4, false}, {0xBAB005F7, 5, false},
    {0xA8366104, 6, false}, {0x261509B7, 7, false}};
constexpr uint32_t STEADY_RED = 0x20000, STEADY_BLUE = 0x30000, STEADY_YELLOW = 0x40000;
constexpr uint32_t HIGHEST_COLOR = 0x20; // the ones seen go to 0x15

constexpr uint32_t MAX_GROUPS = 128, MAX_ROWS = 64, MAX_WORDS = 96, MAX_PER_ROW = 8;
constexpr uint32_t STEP_MS = 75, DARK_MS = 30, DARK_TICKS = 2, WAIT_MS = 1500, SILENCE_MS = 2500;
constexpr uint32_t REFUSE_MS = 10000; // revalidate a changed vehicle after a bounded cooldown
constexpr uint32_t HOLD = 3, GAP = 4;  // steps with everything lit, and with everything dark
constexpr uint32_t SWAP_STEPS = 3;     // steps until red and blue change places

template <class T> T get(const uint8_t *bytes, uint32_t offset)
{
    T value;
    std::memcpy(&value, bytes + offset, sizeof(value));
    return value;
}

// The table of one pattern, as it was found.
struct Table {
    uint32_t type = 0, words = 0;
    uint64_t def = 0;
    uint64_t at[MAX_WORDS]{};
    uint32_t value[MAX_WORDS]{};
    uint32_t group = 0;
    int8_t column[MAX_WORDS]{}; // 0 = none of ours, else its column + 1, below 0 for the front
    uint32_t back = 0;          // one bit for each column that has a lamp at the back
    uint32_t front = 0;         // and at the front
};

template <class Env> class Lamps {
public:
    explicit Lamps(Env &env) : env_(env) {}

    // Wanted: yellow on this side. alone = the red and blue lamps stay dark. Said again every second while it is wanted.
    void show(Car car, Side side, bool alone, bool turned, uint64_t now)
    {
        if (side == Side::none) {
            clear();
            return;
        }
        if (state_ != State::idle && (!(car == car_) || alone != alone_ || turned != turned_))
            clear();
        heard_ = now;
        if (side != side_)
            step_ = 0;
        side_ = side;
        alone_ = alone;
        turned_ = turned;
        if (state_ == State::idle) {
            if (car == refused_ && now < refused_until_)
                return env_.answer("no");
            car_ = car;
            state_ = State::waiting;
            since_ = now;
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
        ++ticks_;
        if (now < next_ || ticks_ < DARK_TICKS)
            return;
        if (pattern() != pattern_)
            return lose("the pattern changed");
        if (count_ == 1 && lit_ == 0) { // only one table: dark first
            env_.set_group(car_, tables_[0].group, false);
            lit_ = -1;
            ticks_ = 0;
            next_ = now + DARK_MS;
            return;
        }
        const int next = count_ == 1 || lit_ != 0 ? 0 : 1;
        if (!put(static_cast<uint32_t>(next)))
            return lose("the table changed");
        env_.set_group(car_, tables_[next].group, true);
        if (lit_ >= 0)
            env_.set_group(car_, tables_[lit_].group, false);
        lit_ = next;
        ticks_ = 0;
        next_ = now + STEP_MS;
        step_ = step_ + 1 >= filled() + HOLD + GAP ? 0 : step_ + 1;
        ++steps_;
    }

    bool active() const { return state_ == State::on; }
    bool engaged() const { return state_ != State::idle; }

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
        uint8_t b = 0;
        return c != 0 && env_.load(c + 0x60, &b, 1) ? (b >> 3) & 7u : 0xFFFFFFFFu;
    }

    // The car's list of patterns: 40 bytes each, copied. Returns how many.
    uint32_t list()
    {
        const uint64_t c = env_.lights(car_);
        uint8_t head[0x78];
        if (c == 0 || !env_.load(c, head, sizeof(head)))
            return 0;
        const uint32_t n = get<uint32_t>(head, 0x6C);
        return n != 0 && n <= MAX_GROUPS && env_.load(get<uint64_t>(head, 0x70), list_, 40 * n) ? n : 0;
    }

    bool head_of(uint32_t i, uint64_t &def, uint8_t (&head)[160])
    {
        def = get<uint64_t>(list_, 40 * i + 8);
        return def != 0 && env_.load(def, head, sizeof(head)) && get<uint64_t>(head, 0x18) == TABLE_FAMILY;
    }

    // Fills t and returns nullptr, or says what is wrong. fresh = also ask Windows whether it may be written. known = the
    // table as it was found before, only that one is looked at.
    const char *find(uint32_t group, Table &t, bool fresh, uint64_t known)
    {
        const uint32_t n = list();
        if (n == 0)
            return "no list of patterns";
        uint8_t head[160], mine[160];
        uint64_t def = 0;
        for (uint32_t i = 0; i < n; ++i) {
            uint64_t d = 0;
            if (known != 0 && get<uint64_t>(list_, 40 * i + 8) != known)
                continue;
            if (!head_of(i, d, head) || get<uint32_t>(head, 0x10) != group)
                continue;
            if (def != 0)
                return "two tables for one pattern";
            def = d;
            std::memcpy(mine, head, sizeof(mine));
        }
        if (def == 0)
            return "no table for this pattern";
        t = Table{};
        t.group = group;
        return rows(def, mine, t, fresh);
    }

    const char *rows(uint64_t def, const uint8_t (&head)[160], Table &t, bool fresh)
    {
        t.def = def;
        t.type = get<uint32_t>(head, 8);
        const uint32_t count = get<uint32_t>(head, 0x90);
        uint8_t row[24 * MAX_ROWS];
        if (count == 0 || count > MAX_ROWS || get<uint32_t>(head, 0x94) < count || !env_.load(get<uint64_t>(head, 0x98), row, 24 * count))
            return "no rows";
        for (uint32_t i = 0; i < count; ++i) {
            const uint8_t *r = row + 24 * i;
            const uint32_t name = get<uint32_t>(r, 0), n = get<uint32_t>(r, 8);
            const uint64_t words = get<uint64_t>(r, 16);
            if (get<uint32_t>(r, 4) != 0 || n == 0 || n > MAX_PER_ROW || get<uint32_t>(r, 12) < n)
                return "a row looks different";
            uint32_t v[MAX_PER_ROW];
            if (t.words + n > MAX_WORDS || (words & 3) != 0 || (fresh && !env_.writable(words, 4 * n)) || !env_.load(words, v, 4 * n))
                return "a row is not writable";
            for (uint32_t k = 0; k < n; ++k) {
                if ((v[k] >> 16) > HIGHEST_COLOR)
                    return "a colour looks different";
                for (const Lamp &l : LAMPS)
                    if (l.name == name) {
                        const int column = turned_ ? static_cast<int>(COLUMNS) - 1 - l.column : l.column;
                        t.column[t.words] = static_cast<int8_t>(l.back ? column + 1 : -column - 1);
                        (l.back ? t.back : t.front) |= 1u << column;
                    }
                t.at[t.words] = words + 4ULL * k;
                t.value[t.words++] = v[k];
            }
        }
        return (t.back & (t.back - 1)) == 0 ? "no lamps at the back that are known" : nullptr;
    }

    static uint32_t count(uint32_t bits)
    {
        uint32_t n = 0;
        for (; bits != 0; bits &= bits - 1)
            ++n;
        return n;
    }

    // Outwards both halves count as one: a bit for each distance from the middle.
    static uint32_t rings(uint32_t columns)
    {
        uint32_t out = 0;
        for (uint32_t c = 0; c < COLUMNS; ++c)
            if ((columns >> c & 1u) != 0)
                out |= 1u << (c < COLUMNS / 2 ? COLUMNS / 2 - 1 - c : c - COLUMNS / 2);
        return out;
    }

    // Steps until the bar is full. Only columns with a lamp count, or the light would seem to stop at the others.
    // Outwards there are half as many, so each takes two steps.
    uint32_t filled() const { return side_ == Side::both ? 2 * count(rings(columns_)) : count(columns_); }

    // Is this column lit in this step?
    bool lit(uint32_t column) const
    {
        if ((columns_ >> column & 1u) == 0 || step_ >= filled() + HOLD)
            return false;
        const uint32_t before = (1u << column) - 1; // the columns to the left of it
        if (side_ == Side::both) {
            const uint32_t ring = column < COLUMNS / 2 ? COLUMNS / 2 - 1 - column : column - COLUMNS / 2;
            return 2 * count(rings(columns_) & ((1u << ring) - 1)) <= step_;
        }
        return count(columns_ & (side_ == Side::right ? before : ~before & ~(1u << column))) <= step_;
    }

    uint32_t columns_of(const Table &t) const { return alone_ ? t.back | t.front : t.back; }

    // Does the second table have all that the first one has at the back? The two in the middle may be missing.
    static bool covers(const Table &first, const Table &second, bool middle)
    {
        constexpr uint32_t MIDDLE = 3u << (COLUMNS / 2 - 1);
        return (first.back & ~second.back & (middle ? ~0u : ~MIDDLE)) == 0 && count(first.back & second.back) > 1;
    }

    void wait(uint64_t now)
    {
        // Alone the lamps need no pattern: the script has switched the bar off.
        pattern_ = pattern();
        if (!alone_ && (pattern_ != 1 || !env_.group_on(car_, ROOF_GROUP))) {
            if (now - since_ > WAIT_MS)
                refuse("the pattern does not come on", false, now);
            return;
        }
        count_ = 0;
        if (const char *why = find(ROOF_GROUP, tables_[0], true, 0)) {
            describe();
            return refuse(why, true, now);
        }
        count_ = 1;
        for (const bool middle : {true, false})
            for (const uint32_t group : OTHER_GROUPS)
                if (count_ == 1 && !env_.group_on(car_, group) && find(group, tables_[1], true, 0) == nullptr &&
                    covers(tables_[0], tables_[1], middle) && apart())
                    count_ = 2;
        // A lamp that only one of the two has would blink with every step, so it stays dark.
        columns_ = columns_of(tables_[0]) & (count_ == 2 ? columns_of(tables_[1]) : ~0u);
        for (uint32_t i = 0; i < count_; ++i) {
            notes_of_[i] = book(tables_[i]);
            if (notes_of_[i] == nullptr) {
                if (i != 0)
                    notes_of_[0]->used = false;
                count_ = 0;
                return refuse("too many cars with our numbers", false, now);
            }
        }
        state_ = State::on;
        lit_ = alone_ ? -1 : 0;
        step_ = 0;
        ticks_ = DARK_TICKS;
        next_ = now;
        char line[96];
        std::snprintf(line, sizeof(line), "turn signal: columns %02X, %u table(s), %s%s", columns_, count_,
            alone_ ? "whole bar" : "back only", turned_ ? ", the other way round" : "");
        env_.say(line);
        env_.answer("yes");
    }

    // Two tables that share a number in memory cannot take turns.
    bool apart() const
    {
        for (uint32_t i = 0; i < tables_[0].words; ++i)
            for (uint32_t k = 0; k < tables_[1].words; ++k)
                if (tables_[0].at[i] == tables_[1].at[k])
                    return false;
        return true;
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
    bool same(uint32_t which)
    {
        const Table &was = tables_[which];
        return find(was.group, look_, false, was.def) == nullptr && look_.def == was.def && look_.words == was.words &&
               std::memcmp(look_.at, was.at, 8 * was.words) == 0 &&
               std::memcmp(look_.value, notes_of_[which]->ours, 4 * was.words) == 0;
    }

    bool write(uint32_t which, const uint32_t *wanted)
    {
        const Table &t = tables_[which];
        Note &note = *notes_of_[which];
        for (uint32_t i = 0; i < t.words; ++i)
            if (wanted[i] != note.ours[i]) {
                if (!env_.store(t.at[i], wanted[i]))
                    return false;
                note.ours[i] = wanted[i];
            }
        return true;
    }

    bool put(uint32_t which)
    {
        if (!same(which))
            return false;
        const Table &t = tables_[which];
        const bool left_turn = (steps_ / SWAP_STEPS) % 2 == 0;
        uint32_t wanted[MAX_WORDS]{};
        for (uint32_t i = 0; i < t.words; ++i) {
            const int c = t.column[i];
            if (c == 0)
                continue;
            const uint32_t column = static_cast<uint32_t>((c > 0 ? c : -c) - 1);
            const bool left = column < COLUMNS / 2;
            if (c > 0 || alone_)
                wanted[i] = lit(column) ? STEADY_YELLOW : 0;
            else if (left == left_turn)
                wanted[i] = left ? STEADY_RED : STEADY_BLUE;
        }
        return write(which, wanted);
    }

    void restore()
    {
        for (uint32_t i = 0; i < count_; ++i) {
            const bool there = env_.exists(car_);
            if (!there || !same(i) || !write(i, notes_of_[i]->before)) {
                env_.say("could not put the lamps back now, will when a car with this table is lit again");
            } else {
                notes_of_[i]->used = false;
                env_.say("lamps put back");
            }
            // Off, or they would stay lit whatever the game or the script does. And then released: a group that was switched by
            // hand no longer listens to the patterns, red and blue stayed dark after a turn signal (seen, 2026-12-25).
            if (there) {
                env_.set_group(car_, tables_[i].group, false);
                env_.release_group(car_, tables_[i].group);
            }
            notes_of_[i] = nullptr;
        }
        count_ = 0;
    }

    // Something else changed the lights: put back what is possible, and start over when it is still wanted.
    void lose(const char *why)
    {
        env_.say(why);
        clear();
        env_.answer("lost");
    }

    void refuse(const char *why, bool hard, uint64_t now)
    {
        env_.say(why);
        state_ = State::idle;
        refused_ = car_;
        refused_until_ = hard ? now + REFUSE_MS : now;
        env_.answer("no");
    }

    // For the log: the tables of a car whose lamps have other names, so that they can be added.
    void describe()
    {
        const uint32_t n = list();
        char line[512];
        for (uint32_t i = 0; i < n; ++i) {
            uint64_t d = 0;
            uint8_t head[160], row[24 * MAX_ROWS];
            if (!head_of(i, d, head))
                continue;
            const uint32_t id = get<uint32_t>(head, 0x10), count = get<uint32_t>(head, 0x90);
            if (count == 0 || count > MAX_ROWS || !env_.load(get<uint64_t>(head, 0x98), row, 24 * count))
                continue;
            int used = std::snprintf(line, sizeof(line), "table %08X type %08X:", id, get<uint32_t>(head, 8));
            for (uint32_t k = 0; k < count; ++k) {
                uint32_t v = 0;
                if (!env_.load(get<uint64_t>(row, 24 * k + 16), &v, 4))
                    continue;
                used += std::snprintf(line + used, sizeof(line) - used, " %08X=%X", get<uint32_t>(row, 24 * k), v);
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
    uint64_t refused_until_ = 0;
    Side side_ = Side::none;
    bool alone_ = false, turned_ = false;
    uint32_t step_ = 0, steps_ = 0, ticks_ = 0, pattern_ = 0;
    uint64_t heard_ = 0, since_ = 0, next_ = 0;
    uint8_t list_[40 * MAX_GROUPS]{};
    Table tables_[2]{}, look_{};
    uint32_t columns_ = 0; // one bit for each column that takes part
    uint32_t count_ = 0; // how many tables take turns
    int lit_ = -1;       // the one that is on, -1 = none
    Note notes_[12]{};
    Note *notes_of_[2]{};
};

} // namespace lfr
