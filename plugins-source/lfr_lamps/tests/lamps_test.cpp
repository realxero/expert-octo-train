// The rules of lamps.hpp, with a stand-in for the car: real memory laid out like the game's.
#include "../src/lamps.hpp"

#include <cstdlib>
#include <string>
#include <vector>

using namespace lfr;

static int failures = 0, checks = 0;
#define CHECK(x) (++checks, (x) ? void() : (++failures, void(std::printf("FAIL line %d: %s\n", __LINE__, #x))))

template <class T> static uint64_t at(const T *p) { return reinterpret_cast<uint64_t>(p); }
template <class T> static void put(std::vector<uint8_t> &m, size_t offset, T v) { std::memcpy(m.data() + offset, &v, sizeof(v)); }

// The table that every car of one kind shares.
struct Kind {
    // names and stock numbers of the Stanier (VIbrant's capture), one word a lamp here
    std::vector<uint32_t> names{0x5B71746F, 0x81063F98, 0xD7EB1F35, RIGHT_LAMP, LEFT_LAMP, 0xF06D1B06};
    std::vector<uint32_t> words{0x000034CC, 0x000C0000, 0x000C3547, 0x000C0000, 0x000C34CC, 0};
    std::vector<uint8_t> rows, def = std::vector<uint8_t>(160);
    Kind()
    {
        put<uint32_t>(def, 8, 0x99F3E778);
        put<uint32_t>(def, 0x10, ROOF_GROUP);
        put<uint64_t>(def, 0x18, TABLE_FAMILY);
        fill();
    }
    void fill()
    {
        rows.assign(24 * names.size(), 0);
        for (size_t i = 0; i < names.size(); ++i) {
            put<uint32_t>(rows, 24 * i, names[i]);
            put<uint32_t>(rows, 24 * i + 8, 1);
            put<uint32_t>(rows, 24 * i + 12, 1);
            put<uint64_t>(rows, 24 * i + 16, at(&words[i]));
        }
        put<uint32_t>(def, 0x90, static_cast<uint32_t>(names.size()));
        put<uint32_t>(def, 0x94, static_cast<uint32_t>(names.size()));
        put<uint64_t>(def, 0x98, at(rows.data()));
    }
};

struct Fake {
    Kind *kind;
    std::vector<uint8_t> component = std::vector<uint8_t>(0x78), list = std::vector<uint8_t>(80);
    bool there = true, group = true, locked = false;
    int refreshes = 0;
    std::vector<uint32_t> shown; // what the game read when the group last came on
    std::string last, log;
    explicit Fake(Kind &k) : kind(&k)
    {
        put<uint32_t>(component, 0x6C, 2);
        put<uint64_t>(component, 0x70, at(list.data()));
        put<uint64_t>(list, 48, at(k.def.data()));
        mode(1);
    }
    void mode(uint32_t n) { component[0x60] = static_cast<uint8_t>(n << 3); }
    bool readable(uint64_t p, uint32_t) { return p >= 0x10000; }
    bool writable(uint64_t p, uint32_t) { return p >= 0x10000 && !locked; }
    bool exists(Car) { return there; }
    uint64_t lights(Car) { return there ? at(component.data()) : 0; }
    bool group_on(Car, uint32_t g) { return g == ROOF_GROUP && group; }
    void set_group(Car, uint32_t g, bool on)
    {
        CHECK(g == ROOF_GROUP);
        if (on && !group) {
            ++refreshes;
            shown = kind->words;
        }
        group = on;
    }
    void say(const char *s) { log += std::string(s) + "\n"; }
    void answer(const char *s) { last = s; }
};

constexpr Car CAR{1, 2}, OTHER{3, 4};
constexpr size_t R = 3, L = 4;

struct Watch {
    int left = 0, right = 0, dark = 0;
};
// Runs with a tick each 10 ms and the script asking again, and counts what is seen.
static Watch run(Lamps<Fake> &lamps, Fake &game, uint64_t &now, int ms, Car car, Side side, bool alone)
{
    Watch w;
    for (int t = 0; t < ms; t += 10) {
        now += 10;
        if (t % 1000 == 0)
            lamps.show(car, side, alone, now);
        const int before = game.refreshes;
        lamps.tick(now);
        if (game.refreshes != before) {
            w.left += game.shown[L] == STEADY_YELLOW;
            w.right += game.shown[R] == STEADY_YELLOW;
            w.dark += game.shown[L] == 0 && game.shown[R] == 0;
        }
    }
    return w;
}

int main()
{
    uint64_t now = 1000000;
    { // one side blinks, the other stays dark, red and blue go on; everything is put back
        Kind kind;
        const auto stock = kind.words;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        Watch w = run(lamps, game, now, 3000, CAR, Side::left, false);
        CHECK(game.last == "yes");
        CHECK(w.left >= 3 && w.dark >= 3 && w.right == 0);
        CHECK(kind.words[0] == stock[0] && kind.words[2] == stock[2]);
        w = run(lamps, game, now, 3000, CAR, Side::right, false); // the other way without an off in between
        CHECK(w.right >= 3 && w.left == 0);
        w = run(lamps, game, now, 3000, CAR, Side::both, false);
        CHECK(w.right >= 3 && w.left == w.right);
        lamps.clear();
        CHECK(kind.words == stock && game.shown == stock && game.group);
    }
    { // alone: only yellow
        Kind kind;
        const auto stock = kind.words;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 1000, CAR, Side::left, true);
        for (size_t i = 0; i < kind.words.size(); ++i)
            CHECK(i == L ? true : kind.words[i] == 0);
        lamps.show(CAR, Side::none, false, now);
        CHECK(kind.words == stock);
    }
    { // the script goes quiet
        Kind kind;
        const auto stock = kind.words;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 1000, CAR, Side::left, false);
        for (int i = 0; i < 300; ++i)
            lamps.tick(now += 10);
        CHECK(!lamps.active() && kind.words == stock);
    }
    { // the game changes the pattern: put back, and said
        Kind kind;
        const auto stock = kind.words;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 900, CAR, Side::left, false);
        game.mode(3);
        for (int i = 0; i < 100; ++i)
            lamps.tick(now += 10);
        CHECK(game.last == "lost" && kind.words == stock);
    }
    { // the car vanishes with our numbers in its table; the next one of its kind gets its own ones back
        Kind kind;
        const auto stock = kind.words;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 1000, CAR, Side::left, false);
        game.there = false;
        lamps.tick(now += 10);
        CHECK(!lamps.active() && kind.words != stock);
        game.there = true;
        run(lamps, game, now, 1000, OTHER, Side::right, false);
        CHECK(game.log.find("still in this table") != std::string::npos);
        lamps.clear();
        CHECK(kind.words == stock);
    }
    { // another car: the first one's table is put back first
        Kind kind, second;
        const auto stock = kind.words;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 1000, CAR, Side::left, false);
        lamps.show(OTHER, Side::left, false, now);
        CHECK(kind.words == stock);
    }
    { // somebody else wrote into it: hands off
        Kind kind;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 1000, CAR, Side::left, false);
        kind.words[0] = 0x70000;
        const auto theirs = kind.words;
        for (int i = 0; i < 100; ++i)
            lamps.tick(now += 10);
        CHECK(game.last == "lost" && kind.words == theirs);
    }
    const auto refused = [&](auto &&spoil) { // nothing is ever written into something that looks different
        Kind kind;
        Fake game(kind);
        spoil(kind, game);
        const auto was = kind.words;
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 4000, CAR, Side::left, false);
        CHECK(game.last == "no" && kind.words == was && game.refreshes == 0);
    };
    refused([](Kind &k, Fake &) { k.names[L] = 0x12345678; k.fill(); });
    refused([](Kind &, Fake &g) { g.mode(2); });
    refused([](Kind &, Fake &g) { g.locked = true; });
    refused([](Kind &k, Fake &) { k.words[1] = 0x3F800000; });
    refused([](Kind &k, Fake &) { put<uint32_t>(k.def, 0x90, 4000); });
    refused([](Kind &k, Fake &) { put<uint64_t>(k.def, 0x18, 7); });
    refused([](Kind &, Fake &g) { put<uint32_t>(g.component, 0x6C, 9999); });
    refused([](Kind &k, Fake &) { put<uint64_t>(k.rows, 16, 0); });
    refused([](Kind &k, Fake &g) { put<uint64_t>(g.list, 8, at(k.def.data())); }); // twice
    { // the log has the lamps of a car that is not known
        Kind kind;
        kind.names[L] = 0x12345678;
        kind.fill();
        Fake game(kind);
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 500, CAR, Side::left, false);
        CHECK(game.log.find("12345678=C34CC") != std::string::npos);
    }
    std::printf("%d checks, %d failed\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
