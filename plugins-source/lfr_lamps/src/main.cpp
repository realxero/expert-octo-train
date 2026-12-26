// lfr_lamps.asi: what a script cannot do for Leonida First Responder. GPL-3.0, see NOTICE.md.
//   the turn signals on the light bar (lamps.hpp)
//   the list of doors and gates around you (doors.hpp)
//   the text on a car's number plate (plates.hpp)
//   a guard for one crash of the game, see guard() below
//
// The script asks with the VISE event "lfr:lamps":  "hello"  or  "<side 0-3> <0-3: 1 the whole bar, 2 the other way round> <the car's handle, 32 hex digits>"
// Legacy answers are bare words. Version 2 adds a session, generation and car; see lamp_wire.hpp.
// "lfr:doors" (any payload) is answered by "lfr:doors.answer" with the text of doors().
// "lfr:plate" with a car's handle is answered by "lfr:plate.answer":  "<handle> <plate>",  or only the handle without a plate.
//
// Finding a car's light component follows VIbrant 0.15.5 by Proper (GPL-3.0): two functions of the game, checked byte by
// byte first. On another version of the game nothing matches and the plugin says "off".
#include "doors.hpp"
#include "lamp_wire.hpp"
#include "plates.hpp"

#include <vise.h>

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#define NOMINMAX
#include <windows.h>

#include <atomic>
#include <initializer_list>

namespace {

using lfr::Car;

constexpr uint32_t GAME_STAMP = 0x6AF783D4; // 1.0.2.1
constexpr uint64_t DOES_ENTITY_EXIST = 0xD1F0E9882BD42914ULL;
constexpr uint64_t GET_LIGHTS_STATE = 0x67AB7A0838693A63ULL;
constexpr uint64_t SET_LIGHTS_STATE = 0x322DBCF7D628E999ULL;
constexpr uint64_t GET_LIGHTS_FLAG = 0x4D649D5A69C1BD17ULL;  // switched by hand, not by the pattern
constexpr uint64_t RELEASE_LIGHTS = 0xE4DD7ADCA161102BULL;   // _SET_LIGHTS_TO_CONTROL_INPUT_STATE, takes the same as SET_LIGHTS_STATE

constexpr uint32_t ENTITY_OF_HANDLE = 0x00C51680, LIGHTS_OF_ENTITY = 0x04E9DBE0;
constexpr uint8_t ENTITY_CODE[] = {0x56, 0x48, 0x83, 0xec, 0x20, 0xe8, 0x46, 0x5c, 0x7e, 0xff, 0x48, 0x85, 0xc0, 0x74, 0x1e, 0x48, 0x89,
    0xc6, 0x48, 0x8b, 0x00, 0xba, 0xdb, 0xcd, 0x23, 0x94, 0x48, 0x89, 0xf1, 0xff, 0x50, 0x08, 0x84, 0xc0, 0x74, 0x09, 0x48, 0x89, 0xf0,
    0x48, 0x83, 0xc4, 0x20, 0x5e, 0xc3, 0x31, 0xf6, 0xeb, 0xf3};
constexpr uint8_t LIGHTS_CODE[] = {0x89, 0xc8, 0x25, 0x00, 0x00, 0x3e, 0x00, 0x3d, 0x00, 0x00, 0x04, 0x00, 0x75, 0x3a, 0x81, 0xe1, 0xff,
    0xff, 0x01, 0x00, 0x0f, 0xaf, 0x0d, 0xe9, 0x03, 0xd2, 0x05, 0x48, 0x8b, 0x05, 0xee, 0x03, 0xd2, 0x05, 0x83, 0xc1, 0x1c, 0x0f, 0xb7,
    0x04, 0x48, 0x48, 0x3d, 0xff, 0xff, 0x00, 0x00, 0x74, 0x17, 0x48, 0x8b, 0x0d, 0xe8, 0x03, 0xd2, 0x05, 0x48, 0x0f, 0xaf, 0x81, 0xc8,
    0x01, 0x00, 0x00, 0x48, 0x03, 0x81, 0xc0, 0x01, 0x00, 0x00, 0xc3, 0x31, 0xc0, 0xc3};
// the game's own code that walks the list of patterns and looks one up: proof that the fields are where we expect them
constexpr uint32_t LIST_LOOP = 0x0006CCB3, LIST_LOOKUP = 0x0006BD30;
constexpr uint8_t LOOP_CODE[] = {0x8b, 0x47, 0x6c, 0x48, 0x85, 0xc0, 0x0f, 0x84, 0x3b, 0x01, 0x00, 0x00, 0x4c, 0x8b, 0x67, 0x70};
constexpr uint8_t LOOKUP_CODE[] = {0x85, 0xc9, 0x74, 0x21, 0x89, 0xc9, 0x48, 0x89, 0xd0, 0x48, 0xc1, 0xe1, 0x03, 0x48, 0x8d, 0x0c, 0x89,
    0x48, 0x8b, 0x50, 0x08, 0x44, 0x39, 0x42, 0x10};

// people's settings, 0 when somebody has none, and the game's own way from an object to its handle
constexpr uint32_t FLAGS_OF_PERSON = 0x04EF6280, HANDLE_OF_OBJECT = 0x01FBBAC0, MAY_JOIN = 0x00625430;
constexpr uint8_t FLAGS_CODE[] = {0x89, 0xc8, 0x25, 0x00, 0x00, 0x3e, 0x00, 0x3d, 0x00, 0x00, 0x06, 0x00};
constexpr uint8_t HANDLE_CODE[] = {0x56, 0x57, 0x53, 0x48, 0x83, 0xec, 0x20, 0xc5, 0xf8, 0x57, 0xc0};
constexpr uint8_t JOIN_CODE[] = {0x41, 0x56, 0x56, 0x57, 0x55, 0x53, 0x48, 0x83, 0xec, 0x20, 0x48, 0x85, 0xd2};

// A car's plate and its text. Their code is not known here, so it is not compared: the version of the game has to do, and VISE's
// trainer calls the same two. What they start with goes to the log once, to compare it from then on.
constexpr uint32_t PLATE_OF_OWNER = 0x0037D880, TEXT_OF_PLATE = 0x012941F0;

const vise_host_api_v1 *g_host = nullptr;
uint64_t g_base = 0;  // 0 = not checked yet, or not our version of the game
bool g_off = false;   // checked, and it is not
uint64_t g_look = 0;  // when to check again
uint32_t g_looks = 0;

vise_str_view_t view(const char *s) { return {s, std::strlen(s)}; }

void log_line(vise_log_level_t level, const char *text)
{
    char line[600];
    std::snprintf(line, sizeof(line), "[lfr lamps] %s", text);
    g_host->log(g_host->ctx, level, view(line));
}

lfr::LampWire g_wire;
void answer(const char *word)
{
    const std::string json = std::string("\"") + word + "\"";
    g_host->emit_event(g_host->ctx, view("lfr:lamps.answer"), {json.data(), json.size()}, VISE_EVENT_EMIT_DEFERRED | VISE_EVENT_EMIT_EXCLUDE_SELF);
}
void lamp_answer(const char *word)
{
    const auto reply = g_wire.reply(word);
    if (!reply.empty())
        answer(reply.c_str());
}

bool region(uint64_t address, uint32_t bytes, MEMORY_BASIC_INFORMATION &m)
{
    if (address < 0x10000 || address + bytes < address ||
        VirtualQuery(reinterpret_cast<const void *>(address), &m, sizeof(m)) == 0 || m.State != MEM_COMMIT)
        return false;
    return address + bytes <= reinterpret_cast<uint64_t>(m.BaseAddress) + m.RegionSize;
}

// Reading through Windows instead of directly: a bad address gives false and never a crash, and it costs a fraction of
// asking about the page each time (that made the game stutter for 17 ms, seen in game 2026-12-24).
bool load(uint64_t address, void *to, uint32_t bytes)
{
    SIZE_T done = 0;
    return address >= 0x10000 && ReadProcessMemory(GetCurrentProcess(), reinterpret_cast<const void *>(address), to, bytes, &done) != 0 &&
           done == bytes;
}

bool code_is(uint32_t offset, const uint8_t *bytes, uint32_t n)
{
    MEMORY_BASIC_INFORMATION m{};
    return region(g_base + offset, n, m) && (m.Protect & PAGE_GUARD) == 0 &&
           (m.Protect & (PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY)) != 0 &&
           std::memcmp(reinterpret_cast<const void *>(g_base + offset), bytes, n) == 0;
}

uint64_t native(uint64_t hash, Car car, uint32_t group, uint64_t on, uint32_t count)
{
    vise_native_ctx_v1 call{};
    call.size = sizeof(call);
    call.arg_count = count;
    call.args[0] = car.lo;
    call.args[1] = car.hi;
    call.args[2] = group;
    call.args[3] = on;
    return g_host->invoke_native(g_host->ctx, hash, &call) == VISE_OK ? call.returns[0] : 0;
}

struct Game {
    MEMORY_BASIC_INFORMATION page{}; // the last one asked about: a table's numbers lie together

    bool load(uint64_t address, void *to, uint32_t bytes) { return ::load(address, to, bytes); }
    bool store(uint64_t address, uint32_t value)
    {
        SIZE_T done = 0;
        return WriteProcessMemory(GetCurrentProcess(), reinterpret_cast<void *>(address), &value, 4, &done) != 0 && done == 4;
    }
    bool writable(uint64_t address, uint32_t bytes)
    {
        const uint64_t start = reinterpret_cast<uint64_t>(page.BaseAddress);
        if ((address < start || address + bytes > start + page.RegionSize) && !region(address, bytes, page))
            return false;
        return page.State == MEM_COMMIT && page.Protect == PAGE_READWRITE && page.Type == MEM_PRIVATE;
    }
    Car handle_of(uint64_t object)
    {
        alignas(16) Car out;
        reinterpret_cast<void (*)(uint64_t, Car *, uint32_t)>(g_base + HANDLE_OF_OBJECT)(object, &out, 2);
        return out;
    }
    bool exists(Car car) { return static_cast<uint32_t>(native(DOES_ENTITY_EXIST, car, 0, 0, 2)) != 0; }
    uint32_t vehicle(Car car) // its number, 0 when it is not a vehicle
    {
        if (!exists(car))
            return 0;
        alignas(16) const Car handle = car;
        const uint64_t entity = reinterpret_cast<uint64_t (*)(const Car *)>(g_base + ENTITY_OF_HANDLE)(&handle);
        uint32_t id = 0;
        if (entity == 0 || !load(entity + 0x9C, &id, 4))
            return 0;
        if ((id & 0x003E0000u) != 0x00040000u) // not a vehicle
            return 0;
        return id;
    }
    uint64_t lights(Car car)
    {
        const uint32_t id = vehicle(car);
        return id != 0 ? reinterpret_cast<uint64_t (*)(uint32_t)>(g_base + LIGHTS_OF_ENTITY)(id) : 0;
    }
    uint64_t plate_data(uint64_t owner) { return reinterpret_cast<uint64_t (*)(uint64_t)>(g_base + PLATE_OF_OWNER)(owner); }
    uint64_t plate_text(uint64_t data) { return reinterpret_cast<uint64_t (*)(uint64_t)>(g_base + TEXT_OF_PLATE)(data); }
    bool group_on(Car car, uint32_t group) { return static_cast<uint32_t>(native(GET_LIGHTS_STATE, car, group, 0, 3)) != 0; }
    void set_group(Car car, uint32_t group, bool on) { native(SET_LIGHTS_STATE, car, group, on ? 1 : 0, 6); }
    void release_group(Car car, uint32_t group)
    {
        // What its on/off means is not known. Off was enough if the mark is gone after it.
        for (const uint64_t on : {uint64_t{0}, uint64_t{1}}) {
            native(RELEASE_LIGHTS, car, group, on, 6);
            if (static_cast<uint32_t>(native(GET_LIGHTS_FLAG, car, group, 0, 3)) == 0)
                return;
        }
        say("a lamp group could not be released");
    }
    void say(const char *text) { log_line(VISE_LOG_INFO, text); }
    void answer(const char *word) { lamp_answer(word); }
};

Game g_game;
lfr::Lamps<Game> g_lamps(g_game);
vise_handle_t g_tick{}, g_event{}, g_door_event{}, g_plate_event{}, g_hook{};

// The game crashed once while people around a shot looked at each other (2026-12-24, reading 0x15 at 0x62569D). The
// function asks whether one person would join in with another. It takes the settings of the first one and reads them
// without looking whether there are any, and one of them had none. That one joins in with nobody now.
using MayJoin = bool (*)(const uint8_t *, const uint8_t *);
MayJoin g_may_join = nullptr;
std::atomic<uint32_t> g_saves{0};
uint32_t g_told = 0;

bool guard(const uint8_t *mind, const uint8_t *other)
{
    if (mind != nullptr && other != nullptr) {
        const uint64_t person = lfr::get<uint64_t>(mind, 8) & ~15ULL;
        if (person != 0) {
            const uint32_t id = lfr::get<uint32_t>(reinterpret_cast<const uint8_t *>(person), 0x9C);
            if (reinterpret_cast<const void *(*)(uint32_t)>(g_base + FLAGS_OF_PERSON)(id) == nullptr) {
                ++g_saves;
                return false;
            }
        }
    }
    return g_may_join(mind, other);
}

void VISE_CALL on_doors(void *, vise_str_view_t, vise_str_view_t)
{
    if (g_base == 0)
        return;
    const std::string json = "\"" + lfr::doors(g_game, g_base) + "\"";
    g_host->emit_event(g_host->ctx, view("lfr:doors.answer"), {json.data(), json.size()}, VISE_EVENT_EMIT_DEFERRED | VISE_EVENT_EMIT_EXCLUDE_SELF);
}

bool executable(uint32_t offset)
{
    MEMORY_BASIC_INFORMATION m{};
    return region(g_base + offset, 16, m) && (m.Protect & PAGE_GUARD) == 0 &&
           (m.Protect & (PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY)) != 0;
}

bool plates_ready()
{
    static int state = 0; // 1 yes, -1 no
    if (state != 0)
        return state > 0;
    state = executable(PLATE_OF_OWNER) && executable(TEXT_OF_PLATE) ? 1 : -1;
    std::string line = state > 0 ? "plates: can be read," : "plates: off, the game's code is not there";
    for (const uint32_t offset : {PLATE_OF_OWNER, TEXT_OF_PLATE}) {
        uint8_t code[16];
        if (state < 0 || !load(g_base + offset, code, sizeof(code)))
            continue;
        char two[4];
        line += ' ';
        for (const uint8_t b : code) {
            std::snprintf(two, sizeof(two), "%02x", b);
            line += two;
        }
    }
    log_line(VISE_LOG_INFO, line.c_str());
    return state > 0;
}

void VISE_CALL on_plate(void *, vise_str_view_t, vise_str_view_t json)
{
    Car car;
    if (g_base == 0 || json.data == nullptr)
        return;
    const std::string handle = lfr::plate_question({json.data, json.len}, car);
    if (handle.empty() || !plates_ready())
        return;
    const std::string text = lfr::plate(g_game, g_base, car);
    const std::string out = "\"" + handle + (text.empty() ? "" : " " + text) + "\"";
    g_host->emit_event(g_host->ctx, view("lfr:plate.answer"), {out.data(), out.size()}, VISE_EVENT_EMIT_DEFERRED | VISE_EVENT_EMIT_EXCLUDE_SELF);
}

bool has(const vise_host_api_v1 *host, const char *capability)
{
    int32_t present = 0;
    return host->query_capability(host->ctx, view(capability), &present) == VISE_OK && present != 0;
}

void put_guard()
{
    if (!has(g_host, "hooks") || g_host->register_hook == nullptr)
        return;
    vise_hook_desc_v1 d{};
    d.size = sizeof(d);
    d.target_rva = MAY_JOIN;
    d.detour = reinterpret_cast<void *>(&guard);
    d.original = reinterpret_cast<void **>(&g_may_join);
    d.expected = JOIN_CODE;
    d.expected_len = sizeof(JOIN_CODE);
    const vise_status_t st = g_host->register_hook(g_host->ctx, &d, &g_hook);
    log_line(st == VISE_OK ? VISE_LOG_INFO : VISE_LOG_WARN, st == VISE_OK ? "crash guard in place" : "no crash guard: VISE refused it");
}

// The plugin loads before the game is ready, so this is tried again for a while.
void look_at_game(uint64_t now)
{
    if (g_off || now < g_look)
        return;
    g_look = now + 1000;
    const char *why = nullptr;
    vise_target_image_info_v1 image{};
    image.size = sizeof(image);
    if (!has(g_host, "natives") || g_host->target_image(g_host->ctx, &image) != VISE_OK)
        why = "off: no game here";
    else if (image.coff_timestamp != GAME_STAMP) {
        why = "off: made for game version 1.0.2.1, this is another one";
        g_looks = 60;
    } else {
        g_base = image.base_address;
        if (code_is(ENTITY_OF_HANDLE, ENTITY_CODE, sizeof(ENTITY_CODE)) && code_is(LIGHTS_OF_ENTITY, LIGHTS_CODE, sizeof(LIGHTS_CODE)) &&
            code_is(LIST_LOOP, LOOP_CODE, sizeof(LOOP_CODE)) && code_is(LIST_LOOKUP, LOOKUP_CODE, sizeof(LOOKUP_CODE)) &&
            code_is(HANDLE_OF_OBJECT, HANDLE_CODE, sizeof(HANDLE_CODE)) && code_is(FLAGS_OF_PERSON, FLAGS_CODE, sizeof(FLAGS_CODE))) {
            put_guard();
            log_line(VISE_LOG_INFO, "ready");
            return answer("ready");
        }
        g_base = 0;
        why = "off: the game's code is not the expected one";
    }
    if (++g_looks >= 60) {
        g_off = true;
        log_line(VISE_LOG_WARN, why);
        answer("off");
    }
}

void VISE_CALL on_event(void *, vise_str_view_t, vise_str_view_t json)
{
    if (json.data == nullptr)
        return;
    const auto r = lfr::parse_lamp({json.data, json.len});
    if (r.kind == lfr::WireKind::hello)
        return g_base != 0 ? answer("ready") : g_off ? answer("off") : void();
    if (r.kind == lfr::WireKind::hello2) {
        if (g_base == 0 && !g_off)
            return;
        const auto hello = g_wire.hello(r.session);
        if (hello == lfr::LampWire::Hello::ignored)
            return;
        if (hello == lfr::LampWire::Hello::fresh)
            g_lamps.clear();
        const auto response = std::string(g_base != 0 ? "ready2 " : "off2 ") + r.session;
        return answer(response.c_str());
    }
    if (g_base == 0)
        return;
    if (r.kind == lfr::WireKind::legacy) {
        // A legacy script may use a new plugin when the tagged client is gone; never let a bare clear stop its lease.
        if (g_wire.tagged_open() && g_lamps.engaged())
            return;
        g_wire.legacy();
        g_lamps.show(r.car, r.side, r.alone, r.turned, GetTickCount64());
    } else if (g_wire.accept(r)) {
        g_lamps.show(r.car, r.side, r.alone, r.turned, GetTickCount64());
        // wait() acknowledges initial validation; active heartbeats confirm that the lease is still running.
        if (r.side != lfr::Side::none && g_lamps.active())
            lamp_answer("yes");
    }
}

void VISE_CALL on_tick(void *, double)
{
    const uint64_t now = GetTickCount64();
    const uint32_t saves = g_saves;
    if (saves != g_told) {
        char line[96];
        std::snprintf(line, sizeof(line), "crash guard: somebody without settings, %u times now", saves);
        if (g_told == 0 || saves / 100 != g_told / 100)
            log_line(VISE_LOG_INFO, line);
        g_told = saves;
    }
    if (g_base != 0)
        g_lamps.tick(now);
    else
        look_at_game(now);
}

} // namespace

VISE_PLUGIN_ENTRY(const vise_host_api_v1 *host, vise_plugin_info_v1 *info)
{
    if (!vise_host_compatible(host))
        return VISE_ERR_ABI_MISMATCH;
    if (info == nullptr || !host->log || !host->register_tick || !host->query_capability || !host->invoke_native ||
        !host->target_image || !host->subscribe_event || !host->emit_event)
        return VISE_ERR_INVALID_ARG;
    if (g_host != nullptr)
        return VISE_ERR_ALREADY_REGISTERED;
    g_host = host;

    vise_status_t st = host->subscribe_event(host->ctx, view("lfr:lamps"), on_event, nullptr, &g_event);
    if (st == VISE_OK)
        st = host->subscribe_event(host->ctx, view("lfr:doors"), on_doors, nullptr, &g_door_event);
    if (st == VISE_OK)
        st = host->subscribe_event(host->ctx, view("lfr:plate"), on_plate, nullptr, &g_plate_event);
    if (st == VISE_OK) {
        st = host->register_tick(host->ctx, on_tick, nullptr, &g_tick);
        if (st != VISE_OK)
            host->unsubscribe_event(host->ctx, g_event);
    }
    if (st != VISE_OK) {
        g_host = nullptr;
        return st;
    }
    info->size = sizeof(*info);
    info->abi_major = VISE_ABI_MAJOR;
    info->abi_minor = VISE_ABI_MINOR;
    info->name = view("lfr-lamps");
    info->version = view(LFR_LAMPS_VERSION);
    info->author = view("realxero");
    log_line(VISE_LOG_INFO, "loaded, waiting for the game");
    return VISE_OK;
}

VISE_PLUGIN_SHUTDOWN(const vise_host_api_v1 *host)
{
    if (g_host == nullptr || host != g_host)
        return;
    if (g_base != 0)
        g_lamps.clear();
    host->unregister_tick(host->ctx, g_tick);
    host->unsubscribe_event(host->ctx, g_event);
    host->unsubscribe_event(host->ctx, g_door_event);
    host->unsubscribe_event(host->ctx, g_plate_event);
    if (vise_handle_valid(g_hook))
        host->unregister_hook(host->ctx, g_hook);
    g_hook = {};
    g_wire = {};
    g_host = nullptr;
    g_base = 0;
    g_off = false;
    g_looks = 0;
    g_look = 0;
}
