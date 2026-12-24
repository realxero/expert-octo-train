// The arrow of a police car's light bar: yellow light that runs to the left, to the right, or from the middle outwards.
//
// Every flash pattern of a car is a table in memory with an entry for each lamp: a colour number and a moment in time.
// The game has no pattern with an arrow, so this writes one step of it after the other into the table of pattern 1, and
// puts the old numbers back at the end. The game reads the table when the pattern's lamps come on, so they go dark for a
// moment between two steps. Seen in game (2026-12-24): off and on again at once is too short, the old step stays. Lamps
// that were switched on this way also stay on when the pattern changes, so they are switched off at the end.
//
// The table, its checks and the lamps' names are from VIbrant 0.15.5 by Proper (GPL-3.0). Unlike there no list of car
// models is needed: a lamp is found by its name (roof_siren1 to 12).
//
// Nothing in here touches Windows or the game directly. Env does, so the tests can stand in for both.
//   bool load(uint64_t address, void *to, uint32_t bytes)   false when it cannot be read, never a crash
//   bool store(uint64_t address, uint32_t value)            the same for writing
//   bool writable(uint64_t address, uint32_t bytes)         memory of the game's own data that may be written
//   bool exists(Car)
//   uint64_t lights(Car)                                    the car's light component, 0 = none
//   bool group_on(Car, uint32_t), void set_group(Car, uint32_t, bool)
//   void say(const char *), void answer(const char *)       the log, and the script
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
constexpr uint32_t LEFT_LAMP = 0x9FC888CC, RIGHT_LAMP = 0xC4F8D32C; // yellow ones, left and right of the middle
// The back of the bar from left to right: roof_siren12, 10, the two yellow ones, 7, 6.
constexpr uint32_t BACK = 6;
constexpr uint32_t BACK_LAMPS[BACK] = {0x5B71746F, 0x81063F98, LEFT_LAMP, RIGHT_LAMP, 0x5A64C55A, 0x06EB1E68};
// The other half of the bar while the arrow runs: front and sides, roof_siren1, 2, 11 and 3, 4, 5.
constexpr uint32_t FRONT_LEFT[] = {0xA8366104, 0xBAB005F7, 0x261509B7}, FRONT_RIGHT[] = {0x123334F8, 0x2366D75F, 0xF58E7BB3};
constexpr uint32_t STEADY_RED = 0x20000, STEADY_BLUE = 0x30000, STEADY_YELLOW = 0x40000;
constexpr uint32_t HIGHEST_COLOR = 0x20; // the ones seen go to 0x15

constexpr uint32_t MAX_GROUPS = 128, MAX_ROWS = 64, MAX_WORDS = 96, MAX_PER_ROW = 8;
constexpr uint32_t STEP_MS = 65, PAUSE_MS = 300, DARK_MS = 30, DARK_TICKS = 2, WAIT_MS = 1500, SILENCE_MS = 2500;
constexpr uint32_t WIDTH = 2, SWAP_STEPS = 3; // lamps lit at once; steps until red and blue change places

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
    uint8_t half[MAX_WORDS]{}; // 1 front left, 2 front right
    int back[BACK]{-1, -1, -1, -1, -1, -1};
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
        if (side != side_)
            step_ = 0;
        side_ = side;
        alone_ = alone;
        if (state_ == State::idle) {
            if (car == refused_ && refused_for_good_)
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
        if (dark_) {
            ++dark_ticks_;
            if (now < next_ || dark_ticks_ < DARK_TICKS)
                return;
            dark_ = false;
            if (!put())
                return lose("the table changed");
            env_.set_group(car_, ROOF_GROUP, true);
            const uint32_t last = back_count() + WIDTH - 1;
            next_ = now + (step_ >= last ? PAUSE_MS : STEP_MS);
            step_ = step_ >= last ? 0 : step_ + 1;
            ++steps_;
        } else if (now >= next_) {
            if (pattern() != 1)
                return lose("the pattern changed");
            dark_ = true;
            dark_ticks_ = 0;
            env_.set_group(car_, ROOF_GROUP, false);
            next_ = now + DARK_MS;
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

    // Fills t and returns nullptr, or says what is wrong. fresh = also ask Windows whether it may be written.
    const char *find(Table &t, bool fresh)
    {
        const uint32_t n = list();
        if (n == 0)
            return "no list of patterns";
        uint8_t head[160], mine[160];
        uint64_t def = 0;
        for (uint32_t i = 0; i < n; ++i) {
            uint64_t d = 0;
            if (!fresh && get<uint64_t>(list_, 40 * i + 8) != table_.def)
                continue;
            if (!head_of(i, d, head) || get<uint32_t>(head, 0x10) != ROOF_GROUP)
                continue;
            if (def != 0)
                return "two tables for pattern 1";
            def = d;
            std::memcpy(mine, head, sizeof(mine));
        }
        if (def == 0)
            return "no table for pattern 1";
        return rows(def, mine, t, fresh);
    }

    const char *rows(uint64_t def, const uint8_t (&head)[160], Table &t, bool fresh)
    {
        t = Table{};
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
                for (uint32_t b = 0; b < BACK; ++b)
                    if (n == 1 && name == BACK_LAMPS[b])
                        t.back[b] = static_cast<int>(t.words);
                for (const uint32_t lamp : FRONT_LEFT)
                    t.half[t.words] = name == lamp ? 1 : t.half[t.words];
                for (const uint32_t lamp : FRONT_RIGHT)
                    t.half[t.words] = name == lamp ? 2 : t.half[t.words];
                t.at[t.words] = words + 4ULL * k;
                t.value[t.words++] = v[k];
            }
        }
        return t.back[2] < 0 || t.back[3] < 0 ? "no yellow lamps of its own" : nullptr;
    }

    // The lamps this car has at the back, from left to right.
    uint32_t back_count() const
    {
        uint32_t n = 0;
        for (const int b : table_.back)
            n += b >= 0;
        return n;
    }

    // Is lamp number i of n (from the left) lit in this step?
    bool lit(uint32_t i, uint32_t n) const
    {
        if (side_ == Side::both) { // from the middle outwards, as long as one side takes
            const uint32_t from_middle = i * 2 >= n ? i - n / 2 : (n - 1) / 2 - i;
            return step_ / 2 >= from_middle && step_ < n + WIDTH - 1;
        }
        const uint32_t place = side_ == Side::right ? i : n - 1 - i;
        return place <= step_ && place + WIDTH > step_;
    }

    void wait(uint64_t now)
    {
        if (pattern() != 1 || !env_.group_on(car_, ROOF_GROUP)) {
            if (now - since_ > WAIT_MS)
                refuse("pattern 1 does not come on", false);
            return;
        }
        if (const char *why = find(table_, true)) {
            describe();
            return refuse(why, true);
        }
        note_ = book(table_);
        if (note_ == nullptr)
            return refuse("too many cars with our numbers", false);
        state_ = State::on;
        dark_ = false;
        step_ = 0;
        next_ = now;
        char line[80];
        std::snprintf(line, sizeof(line), "arrow: %u lamps at the back", back_count());
        env_.say(line);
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
        return find(t, false) == nullptr && t.def == table_.def && t.words == table_.words &&
               std::memcmp(t.at, table_.at, 8 * t.words) == 0 && std::memcmp(t.value, note_->ours, 4 * t.words) == 0;
    }

    bool write(const uint32_t *wanted)
    {
        for (uint32_t i = 0; i < table_.words; ++i)
            if (wanted[i] != note_->ours[i]) {
                if (!env_.store(table_.at[i], wanted[i]))
                    return false;
                note_->ours[i] = wanted[i];
            }
        return true;
    }

    bool put()
    {
        if (!same())
            return false;
        uint32_t wanted[MAX_WORDS]{};
        const uint8_t now_lit = (steps_ / SWAP_STEPS) % 2 == 0 ? 1 : 2;
        for (uint32_t i = 0; i < table_.words && !alone_; ++i)
            if (table_.half[i] == now_lit)
                wanted[i] = now_lit == 1 ? STEADY_RED : STEADY_BLUE;
        const uint32_t n = back_count();
        uint32_t i = 0;
        for (const int b : table_.back)
            if (b >= 0)
                wanted[b] = lit(i++, n) ? STEADY_YELLOW : 0;
        return write(wanted);
    }

    void restore()
    {
        if (note_ == nullptr || !env_.exists(car_) || !same() || !write(note_->before)) {
            env_.say("could not put the lamps back now, will when a car with this table is lit again");
        } else {
            note_->used = false;
            env_.say("lamps put back");
        }
        // Off, or they would stay lit whatever the game or the script does. The next pattern brings its own.
        if (env_.exists(car_))
            env_.set_group(car_, ROOF_GROUP, false);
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
        const uint32_t n = list();
        char line[512];
        for (uint32_t i = 0; i < n; ++i) {
            uint64_t d = 0;
            uint8_t head[160], row[24 * MAX_ROWS];
            if (!head_of(i, d, head))
                continue;
            const uint32_t id = get<uint32_t>(head, 0x10), count = get<uint32_t>(head, 0x90);
            if (!env_.group_on(car_, id) || count == 0 || count > MAX_ROWS || !env_.load(get<uint64_t>(head, 0x98), row, 24 * count))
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
    bool refused_for_good_ = false;
    Side side_ = Side::none;
    bool alone_ = false, dark_ = false;
    uint32_t step_ = 0, steps_ = 0, dark_ticks_ = 0;
    uint64_t heard_ = 0, since_ = 0, next_ = 0;
    uint8_t list_[40 * MAX_GROUPS]{};
    Table table_{};
    Note notes_[8]{};
    Note *note_ = nullptr;
};

} // namespace lfr
