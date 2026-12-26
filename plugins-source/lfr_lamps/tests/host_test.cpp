// Loads the finished lfr_lamps.asi like VISE does and gives it a very small game: the code it looks for, one car and the
// lamp table of its light bar. Usage: host_test <path to lfr_lamps.asi>
#include "../src/doors.hpp"
#include "../src/plates.hpp"

#include <vise.h>
#include <windows.h>

#include <string>

static int failures = 0;
#define CHECK(x) ((x) ? void() : (++failures, void(std::printf("FAIL line %d: %s\n", __LINE__, #x))))

static uint8_t *game;
static vise_tick_fn tick;
static vise_event_fn event;
static std::string answers, logs, doors, plates;
static bool ready = false, group = true, held = false;
static int left = 0, right = 0;
static vise_event_fn door_event, plate_event;
static bool (*hooked)(const uint8_t *, const uint8_t *);
static int asked = 0;
static bool the_original(const uint8_t *, const uint8_t *) { return ++asked, true; }

static uint32_t words[4] = {0x000C0000, 0x000C34CC, 0x000C0000, 0x00050000}; // white, left, right, red

template <class T> static void put(uint64_t offset, T v) { std::memcpy(game + offset, &v, sizeof(v)); }
static uint64_t address(const void *p) { return reinterpret_cast<uint64_t>(p); }
static std::string text(vise_str_view_t v) { return {v.data, v.len}; }

static void VISE_CALL host_log(void *, vise_log_level_t, vise_str_view_t m) { logs += text(m) + "\n"; }
static vise_status_t VISE_CALL host_tick(void *, vise_tick_fn fn, void *, vise_handle_t *h) { tick = fn; h->id = 1; return VISE_OK; }
static vise_status_t VISE_CALL host_untick(void *, vise_handle_t) { tick = nullptr; return VISE_OK; }
static vise_status_t VISE_CALL host_has(void *, vise_str_view_t name, int32_t *out)
{
    *out = text(name) != "natives" || ready;
    return VISE_OK;
}
static vise_status_t VISE_CALL host_on(void *, vise_str_view_t name, vise_event_fn fn, void *, vise_handle_t *h)
{
    (text(name) == "lfr:doors" ? door_event : text(name) == "lfr:plate" ? plate_event : event) = fn;
    h->id = 2;
    return VISE_OK;
}
static vise_status_t VISE_CALL host_hook(void *, const vise_hook_desc_v1 *d, vise_handle_t *h)
{
    CHECK(d->size == sizeof(*d) && d->target_rva == 0x625430 && std::memcmp(game + d->target_rva, d->expected, d->expected_len) == 0);
    hooked = reinterpret_cast<bool (*)(const uint8_t *, const uint8_t *)>(d->detour);
    *d->original = reinterpret_cast<void *>(&the_original);
    h->id = 3;
    return VISE_OK;
}
static vise_status_t VISE_CALL host_unhook(void *, vise_handle_t) { hooked = nullptr; return VISE_OK; }
static vise_status_t VISE_CALL host_off(void *, vise_handle_t) { event = nullptr; return VISE_OK; }
static vise_status_t VISE_CALL host_emit(void *, vise_str_view_t name, vise_str_view_t json, uint32_t)
{
    CHECK(text(name) == "lfr:lamps.answer" || text(name) == "lfr:doors.answer" || text(name) == "lfr:plate.answer");
    (text(name) == "lfr:doors.answer" ? doors : text(name) == "lfr:plate.answer" ? plates : answers) += text(json);
    return VISE_OK;
}
static vise_status_t VISE_CALL host_image(void *, vise_target_image_info_v1 *i)
{
    if (!ready)
        return VISE_ERR_UNAVAILABLE;
    i->coff_timestamp = 0x6AF783D4;
    i->base_address = address(game);
    i->image_size = 0x0B06D000;
    return VISE_OK;
}
static vise_status_t VISE_CALL host_native(void *, uint64_t hash, vise_native_ctx_v1 *c)
{
    CHECK(c->size == sizeof(*c) && c->args[0] == 0x1122334455667788ULL && c->args[1] == 0x99);
    c->return_count = 1;
    if (hash == 0xD1F0E9882BD42914ULL)
        c->returns[0] = 1;
    else if (hash == 0x67AB7A0838693A63ULL)
        c->returns[0] = c->args[2] == lfr::ROOF_GROUP && group;
    else if (hash == 0x322DBCF7D628E999ULL) {
        CHECK(c->arg_count == 6 && c->args[2] == lfr::ROOF_GROUP);
        if (c->args[3] != 0 && !group) {
            left += words[1] == lfr::STEADY_YELLOW;
            right += words[2] == lfr::STEADY_YELLOW;
        }
        group = c->args[3] != 0;
        held = true;
    } else if (hash == 0xE4DD7ADCA161102BULL) {
        CHECK(c->arg_count == 6 && c->args[2] == lfr::ROOF_GROUP);
        held = held && c->args[3] == 0; // the harder case: only "on" releases it
    } else if (hash == 0x4D649D5A69C1BD17ULL)
        c->returns[0] = c->args[2] == lfr::ROOF_GROUP && held;
    else
        CHECK(false);
    return VISE_OK;
}

static void copy(uint32_t offset, const char *hex)
{
    for (; *hex != 0; hex += 2)
        game[offset++] = static_cast<uint8_t>(std::strtoul(std::string(hex, 2).c_str(), nullptr, 16));
}

static void build_game()
{
    game = static_cast<uint8_t *>(VirtualAlloc(nullptr, 0x0B06D000, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE));
    auto *data = static_cast<uint8_t *>(VirtualAlloc(nullptr, 0x10000, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
    copy(0x00C51680, "564883ec20e8465c7eff4885c0741e4889c6488b00badbcd23944889f1ff500884c074094889f04883c4205ec331f6ebf3");
    copy(0x04E9DBE0, "89c82500003e003d00000400753a81e1ffff01000faf0de903d205488b05ee03d20583c11c0fb70448483dffff00007417488b0de803d205"
                     "480faf81c8010000480381c0010000c331c0c3");
    copy(0x00625430, "4156565755534883ec204885d2");
    copy(0x04EF6280, "89c82500003e003d000006000f94c00fb6c0c3"); // a person has settings, nobody else does
    copy(0x01FBBAC0, "5657534883ec20c5f857c0488b4150488902488b4158488942084883c4205b5f5ec3"); // the handle is in the object
    copy(0x0006CCB3, "8b476c4885c00f843b0100004c8b6770");
    copy(0x0006BD30, "85c9742189c94889d048c1e103488d0c89488b500844394210");
    // what the first one calls: the handle's entity. mov rax, <entity>; ret
    const uint64_t entity = address(data), vtable = address(data) + 0x200, component = address(data) + 0x400;
    const uint32_t called = 0x00C5168A + 0xFF7E5C46u;
    copy(called, "48b8");
    put<uint64_t>(called + 2, entity);
    game[called + 10] = 0xC3;
    // entity: its kind check says yes, and it is vehicle number 5
    std::memcpy(data, &vtable, 8);
    const uint64_t yes = address(game) + 0x100;
    copy(0x100, "b001c3");
    std::memcpy(data + 0x208, &yes, 8);
    const uint32_t id = 0x00040005;
    std::memcpy(data + 0x9C, &id, 4);
    // the list from vehicle number to light component
    constexpr uint64_t S = 0x04E9DBE0;
    put<uint32_t>(S + 27 + 0x5D203E9, 0x20);
    put<uint64_t>(S + 34 + 0x5D203EE, address(data) + 0x1000);
    put<uint64_t>(S + 56 + 0x5D203E8, address(data) + 0x3000);
    const uint16_t slot = 3;
    std::memcpy(data + 0x1000 + 2 * (5 * 0x20 + 0x1C), &slot, 2);
    const uint64_t each = 0x80, first = component - 3 * each;
    std::memcpy(data + 0x3000 + 0x1C8, &each, 8);
    std::memcpy(data + 0x3000 + 0x1C0, &first, 8);
    // component, one group, its table
    uint8_t *c = data + 0x400, *list = data + 0x600, *def = data + 0x700, *rows = data + 0x800, *w = data + 0x900;
    const auto set = [](uint8_t *p, auto v) { std::memcpy(p, &v, sizeof(v)); };
    c[0x60] = 1 << 3;
    set(c + 0x6C, uint32_t{1});
    set(c + 0x70, address(list));
    set(list + 8, address(def));
    set(def + 0x10, lfr::ROOF_GROUP);
    set(def + 0x18, lfr::TABLE_FAMILY);
    set(def + 0x90, uint32_t{4});
    set(def + 0x94, uint32_t{4});
    set(def + 0x98, address(rows));
    const uint32_t names[4] = {0xD7EB1F35, lfr::MIDDLE_LEFT, lfr::MIDDLE_RIGHT, 0x5B71746F};
    for (int i = 0; i < 4; ++i) {
        set(rows + 24 * i, names[i]);
        set(rows + 24 * i + 8, uint32_t{1});
        set(rows + 24 * i + 12, uint32_t{1});
        set(rows + 24 * i + 16, address(w + 4 * i));
        set(w + 4 * i, words[i]);
    }
    // the same vehicle's component for its looks, slot 1, and the plate it leads to
    uint8_t *visual = data + 0x6000, *owner = data + 0x6100, *plate = data + 0x6200, *font = data + 0x6300;
    set(data + 0x1000 + 2 * (5 * 0x20 + lfr::VISUAL_KIND), uint16_t{1});
    set(data + 0x3000 + 0x160, address(visual) - 0x40);
    set(data + 0x3000 + 0x168, uint64_t{0x40});
    set(visual + 8, address(owner) | 1);
    set(owner, address(plate));
    set(plate + 0x88, address(font));
    set(font + 0x10, address(font));
    std::memcpy(data + 0x6400, "FWA 75V ", 9);
    // *(owner without its low bits); and the text's address when it gets that plate, else 0
    copy(0x0037D880, "4883e1f0488b01c3");
    copy(0x012941F0, "48b8");
    put<uint64_t>(0x012941F2, address(plate));
    copy(0x012941FA, "4839c17403" "31c0c3" "48b8");
    put<uint64_t>(0x01294204, address(data + 0x6400));
    copy(0x0129420C, "c3");
    // two doors, one without an object; the object's handle is 7, 8
    uint8_t *map = data + 0x4000, *door = data + 0x5000, *far_door = data + 0x5200, *pool = data + 0x5400, *items = data + 0x5600;
    put<uint32_t>(0x7C22880, 1);
    put<uint64_t>(0x7C22888, address(map));
    std::memset(map, 0x80, 16);
    map[2] = 0x2B, map[5] = 0x11;
    set(map + 16 + 2 * 16, uint64_t{0x2E8CBCD62682752B});
    set(map + 24 + 2 * 16, address(door));
    set(map + 16 + 5 * 16, uint64_t{0x1111111111111111});
    set(map + 24 + 5 * 16, address(far_door));
    set(door + 0x10, uint64_t{0x2E8CBCD62682752B});
    set(door + 0x2C, uint32_t{0x20001});
    set(door + 0x34, uint32_t{0x010010C3});
    set(door + 0xEA, uint16_t{0x3800}); // a half
    set(far_door + 0x10, uint64_t{0x1111111111111111});
    set(far_door + 0x2C, uint32_t{0x1FFFF});
    put<uint64_t>(0xABBE2E8, address(pool));
    set(pool, address(items));
    set(pool + 8, uint32_t{0x110});
    set(pool + 12, uint32_t{4});
    set(pool + 40, address(pool + 0x80));
    set(pool + 48, uint32_t{0x40000000});
    set(pool + 0x80 + 4, uint32_t{0x40020000});
    set(items + 0x110 + 0x50, uint64_t{7});
    set(items + 0x110 + 0x58, uint64_t{8});
}

int main(int argc, char **argv)
{
    if (argc != 2)
        return 2;
    build_game();
    uint32_t *lamps = nullptr;
    { // the words live in the game's data
        const uint64_t component = reinterpret_cast<uint64_t (*)(uint32_t)>(game + 0x04E9DBE0)(0x00040005);
        CHECK(lfr::get<uint32_t>(reinterpret_cast<const uint8_t *>(component), 0x6C) == 1);
        lamps = reinterpret_cast<uint32_t *>(component - 0x400 + 0x900);
    }
    const HMODULE dll = LoadLibraryA(argv[1]);
    if (dll == nullptr)
        return std::printf("does not load: %lu\n", GetLastError()), 1;
    const auto init = reinterpret_cast<vise_plugin_entry_fn>(reinterpret_cast<void *>(GetProcAddress(dll, "vise_plugin_init")));
    const auto end = reinterpret_cast<vise_plugin_shutdown_fn>(reinterpret_cast<void *>(GetProcAddress(dll, "vise_plugin_shutdown")));
    vise_host_api_v1 host{};
    host.size = sizeof(host);
    host.abi_major = VISE_ABI_MAJOR;
    host.abi_minor = VISE_ABI_MINOR;
    host.log = host_log;
    host.register_tick = host_tick;
    host.unregister_tick = host_untick;
    host.query_capability = host_has;
    host.invoke_native = host_native;
    host.target_image = host_image;
    host.subscribe_event = host_on;
    host.unsubscribe_event = host_off;
    host.emit_event = host_emit;
    host.register_hook = host_hook;
    host.unregister_hook = host_unhook;
    vise_plugin_info_v1 info{};
    CHECK(init(&host, &info) == VISE_OK && tick != nullptr && event != nullptr);
    const auto send = [](const char *s) { event(nullptr, {"lfr:lamps", 9}, {s, std::strlen(s)}); };
    const auto run = [&](int ms, const char *again) {
        for (int t = 0; t < ms; t += 10) {
            if (again != nullptr && t % 500 == 0)
                send(again);
            for (int i = 0; i < 4; ++i)
                words[i] = lamps[i];
            tick(nullptr, 0.01);
            Sleep(10);
        }
        for (int i = 0; i < 4; ++i)
            words[i] = lamps[i];
    };
    send("\"hello\"");
    run(300, nullptr);
    CHECK(answers.empty()); // the game is not there yet
    ready = true;
    run(1200, nullptr);
    CHECK(answers == "\"ready\"");
    send("\"1 0 zz\"");
    send("nonsense");
    run(2500, "\"1 0 88776655443322119900000000000000\"");
    CHECK(answers == "\"ready\"\"yes\"" && left >= 2 && right >= 2); // it runs, so both take turns
    run(1500, "\"2 0 88776655443322119900000000000000\"");
    send("\"0 0 88776655443322119900000000000000\"");
    run(20, nullptr);
    CHECK(words[0] == 0x000C0000 && words[1] == 0x000C34CC && words[2] == 0x000C0000 && words[3] == 0x00050000 && !group && !held);

    // The new plugin still accepts the legacy transaction above. Now negotiate a tagged transaction.
    answers.clear();
    send("\"hello2 0123456789abcdef\"");
    CHECK(answers == "\"ready2 0123456789abcdef\"");
    run(1500, "\"v2 0123456789abcdef 00000001 1 1 88776655443322119900000000000000\"");
    CHECK(answers.find("\"yes2 0123456789abcdef 00000001 88776655443322119900000000000000\"") != std::string::npos);
    // A newer generation replaces the first. Its heartbeat remains acknowledged after a stale clear.
    run(1000, "\"v2 0123456789abcdef 00000002 2 1 88776655443322119900000000000000\"");
    send("\"v2 0123456789abcdef 00000001 0 0 88776655443322119900000000000000\"");
    answers.clear();
    run(600, "\"v2 0123456789abcdef 00000002 2 1 88776655443322119900000000000000\"");
    CHECK(answers.find("\"yes2 0123456789abcdef 00000002 88776655443322119900000000000000\"") != std::string::npos);
    send("\"v2 0123456789abcdef 00000002 0 0 88776655443322119900000000000000\"");
    run(20, nullptr);
    CHECK(words[0] == 0x000C0000 && words[1] == 0x000C34CC && words[2] == 0x000C0000 && words[3] == 0x00050000 && !group);

    door_event(nullptr, {"lfr:doors", 9}, {"", 0});
    CHECK(doors == "\"2E8CBCD62682752B 010010C3 500 07000000000000000800000000000000;\"");

    const auto ask = [](const char *s) { plate_event(nullptr, {"lfr:plate", 9}, {s, std::strlen(s)}); };
    ask("\"nonsense\"");
    CHECK(plates.empty());
    ask("\"88776655443322119900000000000000\"");
    CHECK(plates == "\"88776655443322119900000000000000 FWA 75V\"");

    // the guard: people with settings go on to the game, one without joins in with nobody
    CHECK(hooked != nullptr);
    if (hooked != nullptr) {
        alignas(16) uint8_t person[0x100]{}, mind[0x20]{};
        const uint64_t p = address(person);
        std::memcpy(mind + 8, &p, 8);
        uint32_t id = 0x00060001;
        std::memcpy(person + 0x9C, &id, 4);
        CHECK(hooked(mind, person) && asked == 1);
        id = 0x00040001;
        std::memcpy(person + 0x9C, &id, 4);
        CHECK(!hooked(mind, person) && asked == 1);
        CHECK(hooked(mind, nullptr) && asked == 2);
        run(20, nullptr);
    }
    end(&host);
    CHECK(tick == nullptr && hooked == nullptr);
    std::printf("%s%d failed\n", logs.c_str(), failures);
    return failures == 0 ? 0 : 1;
}
