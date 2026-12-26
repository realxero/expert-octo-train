// The rules of lamps.hpp, with a stand-in for the car: real memory laid out like the game's.
#include "../src/lamps.hpp"
#include "../src/lamp_wire.hpp"
#include "../src/plates.hpp"

#include <cstdlib>
#include <string>
#include <vector>

using namespace lfr;

static int failures = 0, checks = 0;
#define CHECK(x) (++checks, (x) ? void() : (++failures, void(std::printf("FAIL line %d: %s\n", __LINE__, #x))))

template <class T> static uint64_t at(const T *p) { return reinterpret_cast<uint64_t>(p); }
template <class T> static void put(std::vector<uint8_t> &m, size_t offset, T v) { std::memcpy(m.data() + offset, &v, sizeof(v)); }

constexpr uint32_t END_RIGHT = 0x5B71746F, END_LEFT = 0x06EB1E68, SECOND = 0x3DDD5275;

// One table, which every car of one kind shares. The names are those of real lamps, one word a lamp here.
struct Kind {
    // roof_siren12, 10, 9, a headlight, the two in the middle, 8, 7, 6, then the front 3 (left) and 1 (right)
    std::vector<uint32_t> names{END_RIGHT, 0x81063F98, 0x3DF80C81, 0xD7EB1F35, MIDDLE_LEFT, MIDDLE_RIGHT, 0x744AF926, 0x5A64C55A, END_LEFT, 0x123334F8, 0xA8366104};
    std::vector<uint32_t> words{0x000034CC, 0x000C0000, 0x000C3547, 0x000C3547, 0x000C0000, 0x000C34CC, 0, 0, 0x50000, 0x50000, 0x60000};
    std::vector<uint8_t> rows, def = std::vector<uint8_t>(160);
    explicit Kind(uint32_t group = ROOF_GROUP)
    {
        put<uint32_t>(def, 8, 0x99F3E778 ^ group);
        put<uint32_t>(def, 0x10, group);
        put<uint64_t>(def, 0x18, TABLE_FAMILY);
        fill();
    }
    uint32_t group() const { return get<uint32_t>(def.data(), 0x10); }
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
    struct Group {
        Kind *kind;
        bool on = false, held = false; // held: switched by hand, so the patterns no longer reach it
        int ticks_off = 9;
        std::vector<uint32_t> shown{}; // what the game read when it last came on
    };
    std::vector<Group> groups;
    std::vector<uint8_t> component = std::vector<uint8_t>(0x78), list = std::vector<uint8_t>(120);
    bool there = true, locked = false;
    int refreshes = 0;
    std::string last, log;
    explicit Fake(Kind &a, Kind *b = nullptr)
    {
        groups.push_back({&a, true});
        put<uint64_t>(list, 48, at(a.def.data()));
        if (b != nullptr) {
            groups.push_back({b});
            put<uint64_t>(list, 88, at(b->def.data()));
        }
        put<uint32_t>(component, 0x6C, b != nullptr ? 3 : 2);
        put<uint64_t>(component, 0x70, at(list.data()));
        mode(1);
    }
    void mode(uint32_t n) { component[0x60] = static_cast<uint8_t>(n << 3); }
    void off() { mode(0), groups[0].on = false; }
    bool load(uint64_t p, void *to, uint32_t n) { return p >= 0x10000 && (std::memcpy(to, reinterpret_cast<const void *>(p), n), true); }
    bool store(uint64_t p, uint32_t v) { return std::memcpy(reinterpret_cast<void *>(p), &v, 4), true; }
    bool writable(uint64_t p, uint32_t) { return p >= 0x10000 && !locked; }
    bool exists(Car) { return there; }
    uint64_t lights(Car) { return there ? at(component.data()) : 0; }
    Group *of(uint32_t g)
    {
        for (Group &x : groups)
            if (x.kind->group() == g)
                return &x;
        return nullptr;
    }
    bool group_on(Car, uint32_t g) { return of(g) != nullptr && of(g)->on; }
    void set_group(Car, uint32_t g, bool on)
    {
        Group *x = of(g);
        CHECK(x != nullptr);
        // as in the game: off and on within one tick is not noticed, the old step stays
        if (on && !x->on && x->ticks_off > 1) {
            ++refreshes;
            x->shown = x->kind->words;
        }
        if (!on)
            x->ticks_off = 0;
        x->on = on;
        x->held = true;
    }
    void release_group(Car, uint32_t g)
    {
        CHECK(of(g) != nullptr && !of(g)->on);
        of(g)->held = false;
    }
    // What is lit now, from the left: the back, or the two at the front. The places are written down here once more, as they
    // were seen in the game, so that the plugin's own list cannot be wrong without a test failing.
    std::string bar() const
    {
        constexpr uint32_t SEEN[] = {0x06EB1E68, 0x5A64C55A, 0x744AF926, 0xC4F8D32C, 0x9FC888CC, 0x3DF80C81, 0x81063F98, 0x5B71746F};
        std::string out = "........";
        for (const Group &x : groups)
            for (size_t i = 0; x.on && i < x.shown.size(); ++i)
                for (size_t c = 0; c < out.size(); ++c)
                    if (SEEN[c] == x.kind->names[i] && x.shown[i] == STEADY_YELLOW)
                        out[c] = 'Y';
        return out;
    }
    std::string front() const
    {
        std::string out;
        for (const Group &x : groups)
            for (size_t i = 9; x.on && i < x.shown.size(); ++i)
                out += x.shown[i] == STEADY_YELLOW ? 'Y' : x.shown[i] == STEADY_RED ? 'R' : x.shown[i] == STEADY_BLUE ? 'B' : '.';
        return out;
    }
    void say(const char *s) { log += std::string(s) + "\n"; }
    void answer(const char *s) { last = s; }
};

constexpr Car CAR{1, 2}, OTHER{3, 4};

// Runs with a tick each 33 ms (30 pictures a second) and the script asking again, and notes each step as seen from behind.
// dark = pictures without any lamp of ours on although the step before had one.
static int dark = 0;
static std::vector<std::string> run(Lamps<Fake> &lamps, Fake &game, uint64_t &now, int ms, Car car, Side side, bool alone, bool turned = false)
{
    std::vector<std::string> steps;
    dark = 0;
    for (int t = 0; t < ms; t += 33) {
        now += 33;
        if (t % 990 == 0)
            lamps.show(car, side, alone, turned, now);
        const int before = game.refreshes;
        lamps.tick(now);
        bool any = false;
        for (Fake::Group &g : game.groups) {
            g.ticks_off += !g.on;
            any |= g.on;
        }
        dark += !any;
        if (game.refreshes != before)
            steps.push_back(game.bar());
    }
    return steps;
}

static std::string join(const std::vector<std::string> &v, size_t n)
{
    std::string out;
    for (size_t i = 0; i < n && i < v.size(); ++i)
        out += v[i] + ' ';
    return out;
}

// The game around a number plate. Only what was put there can be read.
struct PlateGame {
    std::vector<uint8_t> image = std::vector<uint8_t>(0x40), slots = std::vector<uint8_t>(2 * 8 * 0x20, 0xFF), pools = std::vector<uint8_t>(0x200),
                         visual = std::vector<uint8_t>(3 * 0x40), owner = std::vector<uint8_t>(0x20), data = std::vector<uint8_t>(PLATE_SIZE),
                         font = std::vector<uint8_t>(0x18), glyphs = std::vector<uint8_t>(0x60), text = std::vector<uint8_t>(8);
    uint32_t id = 0x00040005;
    int calls = 0;
    uint64_t base() const { return at(image.data()) - KINDS_PER_VEHICLE; }
    explicit PlateGame(const char *plate)
    {
        put<uint32_t>(image, 0, 0x20);
        put<uint64_t>(image, SLOT_LIST - KINDS_PER_VEHICLE, at(slots.data()));
        put<uint64_t>(image, COMPONENT_POOLS - KINDS_PER_VEHICLE, at(pools.data()));
        put<uint16_t>(slots, 2 * (5 * 0x20 + VISUAL_KIND), 2);
        put<uint64_t>(pools, 0x160, at(visual.data()));
        put<uint64_t>(pools, 0x168, 0x40);
        put<uint64_t>(visual, 2 * 0x40 + 8, at(owner.data()) | 3); // the game keeps marks in the low bits
        put<uint64_t>(owner, 0, 1);
        put<uint64_t>(data, 0x88, at(font.data()));
        put<uint64_t>(font, 0x10, at(glyphs.data()));
        std::memcpy(text.data(), plate, std::strlen(plate));
    }
    bool load(uint64_t address, void *to, uint32_t bytes)
    {
        for (const auto *m : {&image, &slots, &pools, &visual, &owner, &data, &font, &glyphs, &text})
            if (address >= at(m->data()) && address + bytes <= at(m->data()) + m->size())
                return std::memcpy(to, reinterpret_cast<const void *>(address), bytes), true;
        return false;
    }
    uint32_t vehicle(Car) { return id; }
    uint64_t plate_data(uint64_t o) { return ++calls, o == (at(owner.data()) | 3) ? at(data.data()) : 0; }
    uint64_t plate_text(uint64_t d) { return ++calls, d == at(data.data()) ? at(text.data()) : 0; }
    std::string read() { return plate(*this, base(), Car{1, 2}); }
};

int main()
{
    uint64_t now = 1000000;
    const std::string RIGHT = "Y....... YY...... YYY..... YYYY.... YYYYY... YYYYYY.. YYYYYYY. YYYYYYYY YYYYYYYY YYYYYYYY YYYYYYYY "
                              "........ ........ ........ ........ Y....... ";
    { // directing traffic: the back fills up, the front flashes red and blue, everything is put back
        Kind kind;
        const auto stock = kind.words;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        auto steps = run(lamps, game, now, 4000, CAR, Side::right, false);
        CHECK(game.last == "yes");
        CHECK(join(steps, 16) == RIGHT);
        steps = run(lamps, game, now, 1500, CAR, Side::left, false); // the other way without an off in between
        CHECK(join(steps, 4) == ".......Y ......YY .....YYY ....YYYY ");
        steps = run(lamps, game, now, 1500, CAR, Side::both, false);
        CHECK(join(steps, 9) == "...YY... ...YY... ..YYYY.. ..YYYY.. .YYYYYY. .YYYYYY. YYYYYYYY YYYYYYYY YYYYYYYY ");
        bool red = false, blue = false;
        for (int i = 0; i < 80; ++i) {
            run(lamps, game, now, 33, CAR, Side::both, false);
            red |= game.front() == "R.";
            blue |= game.front() == ".B";
            CHECK(game.front().find('Y') == std::string::npos);
        }
        CHECK(red && blue);
        lamps.clear();
        CHECK(kind.words == stock);
        CHECK(!game.groups[0].on); // or it would stay lit whatever comes next
        CHECK(!game.groups[0].held); // or red and blue would stay dark
    }
    for (const bool alone : {false, true}) { // two tables take turns: never a dark moment between two steps
        Kind kind, second(SECOND);
        const auto stock = kind.words;
        Fake game(kind, &second);
        if (alone)
            game.off();
        Lamps<Fake> lamps(game);
        auto steps = run(lamps, game, now, 4000, CAR, Side::right, alone);
        CHECK(join(steps, 16) == RIGHT);
        CHECK(dark <= 1);
        CHECK(game.log.find("2 table(s)") != std::string::npos);
        run(lamps, game, now, 4000, CAR, Side::left, alone);
        CHECK(dark == 0);
        lamps.clear();
        CHECK(kind.words == stock && second.words == stock && !game.groups[0].on && !game.groups[1].on);
        CHECK(!game.groups[0].held && !game.groups[1].held);
    }
    { // a second table without all of the lamps, or one that is in use, is left alone
        for (const bool in_use : {false, true}) {
            Kind kind, second(SECOND);
            if (!in_use) {
                second.names[0] = 0x111;
                second.fill();
            }
            const auto stock = second.words;
            Fake game(kind, &second);
            game.groups[1].on = in_use;
            Lamps<Fake> lamps(game);
            run(lamps, game, now, 1000, CAR, Side::right, false);
            CHECK(game.last == "yes" && second.words == stock && game.groups[1].on == in_use);
        }
    }
    { // two tables with the same numbers in memory cannot take turns
        Kind kind, second(SECOND);
        second.rows = kind.rows;
        put<uint64_t>(second.def, 0x98, at(second.rows.data()));
        Fake game(kind, &second);
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 1000, CAR, Side::right, false);
        CHECK(game.log.find("1 table(s)") != std::string::npos);
    }
    { // alone: the whole bar is yellow, front and back, with the pattern off
        Kind kind;
        const auto stock = kind.words;
        Fake game(kind);
        game.off();
        Lamps<Fake> lamps(game);
        std::string fronts;
        for (int i = 0; i < 60; ++i) {
            run(lamps, game, now, 33, CAR, Side::left, true);
            if (game.front() != "" && fronts.find(game.front()) == std::string::npos)
                fronts += game.front() + " ";
        }
        CHECK(fronts.find(".Y") != std::string::npos && fronts.find("YY") != std::string::npos && fronts.find('R') == std::string::npos);
        CHECK(kind.words[3] == 0); // the headlight in the table is not ours
        lamps.show(CAR, Side::none, true, false, now);
        CHECK(kind.words == stock && !game.groups[0].on);
        // the emergency lights come on: from the whole bar to the back only
        run(lamps, game, now, 300, CAR, Side::left, true);
        lamps.clear(); // as the script does it: away first, then the pattern
        game.mode(1);
        game.groups[0].on = true;
        run(lamps, game, now, 1500, CAR, Side::left, false);
        CHECK(game.last == "yes" && lamps.active());
        lamps.clear();
        CHECK(kind.words == stock);
    }
    { // a bar without the two at the ends, and one without the extra yellow ones (the Gauntlet's)
        Kind kind;
        kind.names[0] = 0x111;
        kind.names[8] = 0x222;
        kind.fill();
        Fake game(kind);
        Lamps<Fake> lamps(game);
        CHECK(join(run(lamps, game, now, 3000, CAR, Side::right, false), 6) == ".Y...... .YY..... .YYY.... .YYYY... .YYYYY.. .YYYYYY. ");
        Kind gauntlet;
        gauntlet.names[4] = 0x333;
        gauntlet.names[5] = 0x444;
        gauntlet.fill();
        Fake game2(gauntlet);
        Lamps<Fake> lamps2(game2);
        CHECK(join(run(lamps2, game2, now, 4000, CAR, Side::right, false), 6) == "Y....... YY...... YYY..... YYY..Y.. YYY..YY. YYY..YYY ");
        CHECK(join(run(lamps2, game2, now, 1500, CAR, Side::both, false), 6) == "..Y..Y.. ..Y..Y.. .YY..YY. .YY..YY. YYY..YYY YYY..YYY ");
    }
    { // a second table without the two in the middle still takes turns, they stay dark then; one that has them goes first
        for (const bool full : {false, true}) {
            Kind kind, poor(0xAF0295EA), rich(SECOND);
            poor.names[4] = 0x333;
            poor.names[5] = 0x444;
            poor.fill();
            const auto stock = kind.words;
            Fake game(kind, &poor);
            if (full) {
                game.groups.push_back({&rich});
                game.list.resize(160);
                put<uint64_t>(game.list, 128, at(rich.def.data()));
                put<uint32_t>(game.component, 0x6C, 4);
                put<uint64_t>(game.component, 0x70, at(game.list.data()));
            }
            Lamps<Fake> lamps(game);
            const auto steps = run(lamps, game, now, 4000, CAR, Side::left, false);
            CHECK(game.log.find("2 table(s)") != std::string::npos && dark <= 1);
            CHECK(join(steps, 4) == (full ? ".......Y ......YY .....YYY ....YYYY " : ".......Y ......YY .....YYY ..Y..YYY "));
            lamps.clear();
            CHECK(kind.words == stock && poor.words == stock && rich.words == stock);
        }
    }
    { // a car like the Buffalo: the same names, left and right the other way round, front and back
        Kind kind;
        const auto stock = kind.words;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        // bar() reads from the Montagne's left, which is this car's right
        CHECK(join(run(lamps, game, now, 1500, CAR, Side::right, false, true), 4) == ".......Y ......YY .....YYY ....YYYY ");
        CHECK(game.log.find("the other way round") != std::string::npos);
        CHECK(join(run(lamps, game, now, 1500, CAR, Side::left, false, true), 4) == "Y....... YY...... YYY..... YYYY.... ");
        CHECK(join(run(lamps, game, now, 1500, CAR, Side::both, false, true), 3) == "...YY... ...YY... ..YYYY.. ");
        bool red = false, blue = false; // red stays on the car's left: siren3 is right here, siren1 left
        for (int i = 0; i < 80; ++i) {
            run(lamps, game, now, 33, CAR, Side::both, false, true);
            red |= game.front() == ".R";
            blue |= game.front() == "B.";
        }
        CHECK(red && blue);
        // changed while it runs: put back and started again
        run(lamps, game, now, 300, CAR, Side::right, true, false);
        CHECK(lamps.engaged());
        lamps.clear();
        CHECK(kind.words == stock && !game.groups[0].held);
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
        CHECK(game.last == "lost" && kind.words == stock && !game.groups[0].on);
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
        game.there = game.groups[0].on = true;
        run(lamps, game, now, 1000, OTHER, Side::right, false);
        CHECK(game.log.find("still in this table") != std::string::npos);
        lamps.clear();
        CHECK(kind.words == stock);
    }
    { // another car: the first one's table is put back first
        Kind kind;
        const auto stock = kind.words;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 1000, CAR, Side::left, false);
        lamps.show(OTHER, Side::left, false, false, now);
        CHECK(kind.words == stock);
    }
    { // somebody else wrote into it: hands off
        Kind kind;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 1000, CAR, Side::left, false);
        kind.words[3] = 0x70000;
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
    refused([](Kind &k, Fake &) { k.names.assign(k.names.size(), 0x12345678); k.names[1] = 0x81063F98; k.fill(); });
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
        kind.names.assign(kind.names.size(), 0x12345678);
        kind.fill();
        Fake game(kind);
        Lamps<Fake> lamps(game);
        run(lamps, game, now, 500, CAR, Side::left, false);
        CHECK(game.log.find("12345678=C3547") != std::string::npos);
    }
    { // A hard refusal is cached briefly, but a repaired table is revalidated.
        Kind kind;
        Fake game(kind);
        Lamps<Fake> lamps(game);
        game.locked = true;
        lamps.show(CAR, Side::left, false, false, now);
        lamps.tick(now);
        CHECK(game.last == "no" && !lamps.engaged());
        game.locked = false;
        lamps.show(CAR, Side::left, false, false, now + 1);
        CHECK(game.last == "no" && !lamps.engaged());
        now += REFUSE_MS + 1;
        lamps.show(CAR, Side::left, false, false, now);
        lamps.tick(now);
        CHECK(game.last == "yes" && lamps.active());
        lamps.clear();
    }
    { // Wire parsing, scoped clears, generations, delayed commands, and backward compatibility.
        LampWire wire;
        const std::string a = "0123456789abcdef", b = "fedcba9876543210";
        const std::string ah = "01000000000000000200000000000000", bh = "03000000000000000400000000000000";
        const auto tagged = [&](const std::string &session, const char *seq, const char *side, const std::string &car) {
            return parse_lamp("\"v2 " + session + " " + seq + " " + side + " 1 " + car + "\"");
        };
        const auto legacy = parse_lamp("\"1 0 01000000000000000200000000000000\"");
        CHECK(legacy.kind == WireKind::legacy && legacy.car == CAR && legacy.side == Side::left && !legacy.alone);
        CHECK(parse_lamp("\"hello\"").kind == WireKind::hello);
        const auto hello = parse_lamp("\"hello2 " + a + "\"");
        CHECK(hello.kind == WireKind::hello2 && hello.session == a);
        CHECK(parse_lamp("\"hello2 xyz\"").kind == WireKind::invalid);
        CHECK(parse_lamp("\"1 0 01000000000000000200000000000000").kind == WireKind::invalid);
        CHECK(tagged(a, "00000000", "1", ah).kind == WireKind::invalid);
        CHECK(tagged(a, "00000001", "9", ah).kind == WireKind::invalid);
        CHECK(tagged(a, "00000001", "1", std::string(32, 'z')).kind == WireKind::invalid);
        const auto ar = tagged(a, "00000001", "1", ah);
        CHECK(ar.kind == WireKind::tagged && ar.car == CAR && ar.alone && ar.seq == 1);
        const auto digit = [&](char d) { return parse_lamp("\"v2 " + a + " 00000001 1 " + d + " " + ah + "\""); };
        CHECK(!digit('0').alone && !digit('0').turned && ar.alone && !ar.turned);
        CHECK(!digit('2').alone && digit('2').turned && digit('3').alone && digit('3').turned);
        CHECK(digit('4').kind == WireKind::invalid);
        CHECK(!wire.accept(ar)); // no negotiated session
        CHECK(wire.hello(a) == LampWire::Hello::fresh);
        CHECK(wire.accept(ar));
        CHECK(wire.reply("yes") == "yes2 " + a + " 00000001 " + ah);
        CHECK(wire.accept(ar)); // heartbeat
        CHECK(!wire.accept(digit('3'))); // the way round cannot change under the same generation
        CHECK(wire.hello(a) == LampWire::Hello::same);
        const auto br = tagged(a, "00000002", "2", bh);
        CHECK(wire.accept(br));
        CHECK(wire.reply("lost") == "lost2 " + a + " 00000002 " + bh);
        CHECK(!wire.accept(ar));
        CHECK(!wire.accept(tagged(a, "00000001", "0", ah))); // stale A clear
        CHECK(!wire.accept(tagged(a, "00000002", "0", ah))); // wrong car
        CHECK(!wire.accept(tagged(a, "00000002", "3", bh))); // mutation under same generation
        CHECK(wire.accept(tagged(a, "00000002", "0", bh)));
        CHECK(!wire.tagged_open() && wire.reply("yes").empty());
        CHECK(!wire.accept(br)); // delayed heartbeat cannot resurrect a cleared lease
        CHECK(wire.accept(tagged(a, "00000003", "0", bh))); // clear before show is a tombstone
        CHECK(!wire.accept(tagged(a, "00000003", "2", bh)));
        CHECK(wire.hello(b) == LampWire::Hello::fresh);
        CHECK(wire.hello(a) == LampWire::Hello::ignored);
        CHECK(!wire.accept(tagged(a, "00000004", "1", ah)));
        CHECK(wire.accept(tagged(b, "00000001", "1", ah)));
        CHECK(wire.reply("no") == "no2 " + b + " 00000001 " + ah);
        wire.legacy();
        CHECK(wire.reply("yes") == "yes");
        CHECK(!wire.accept(tagged(b, "00000001", "1", ah)));
    }
    { // number plates
        CHECK(PlateGame("FWA 75V").read() == "FWA 75V");
        CHECK(PlateGame(" ab12c  ").read() == "AB12C");
        CHECK(PlateGame("ABCD1234").read() == "ABCD1234"); // full, with no end behind it
        CHECK(PlateGame("        ").read().empty());
        CHECK(PlateGame("A\"\\\x01" "B").read() == "AB"); // nothing that would break the answer
        const auto broken = [](auto change, int calls) { // the game's functions only get what they can work with
            PlateGame g("FWA 75V");
            change(g);
            CHECK(g.read().empty() && g.calls == calls);
        };
        broken([](PlateGame &g) { g.id = 0; }, 0);
        broken([](PlateGame &g) { g.id = 0x00060005; }, 0); // a person
        broken([](PlateGame &g) { put<uint32_t>(g.image, 0, 0x10); }, 0);
        broken([](PlateGame &g) { put<uint16_t>(g.slots, 2 * (5 * 0x20 + VISUAL_KIND), NO_SLOT); }, 0);
        broken([](PlateGame &g) { put<uint64_t>(g.pools, 0x160, 0); }, 0);
        broken([](PlateGame &g) { put<uint64_t>(g.visual, 2 * 0x40 + 8, 0); }, 0);
        broken([](PlateGame &g) { put<uint64_t>(g.owner, 0, 0); }, 0);
        broken([](PlateGame &g) { put<uint64_t>(g.data, 0x88, 0); }, 1);
        broken([](PlateGame &g) { put<uint64_t>(g.font, 0x10, 0x10); }, 1);
        Car car;
        const std::string hex = "01000000000000000200000000000000";
        CHECK(plate_question("\"" + hex + "\"", car) == hex && car == CAR && plate_question(hex, car) == hex);
        CHECK(plate_question("", car).empty() && plate_question("\"" + hex, car).empty() && plate_question("\"" + hex + "0\"", car).empty());
        CHECK(plate_question("\"" + std::string(32, 'z') + "\"", car).empty());
    }
    std::printf("%d checks, %d failed\n", checks, failures);
    return failures == 0 ? 0 : 1;
}
