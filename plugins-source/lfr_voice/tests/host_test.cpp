// Loads the finished lfr_voice.asi like VISE does and asks it to speak. Usage:
//     host_test <plugins\lfr_voice.asi> off      without the voices: it says so, and nothing else happens
//     host_test <plugins\lfr_voice.asi> speak    with them: real speech has to come out
#include "../src/sound.hpp"

#include <vise.h>
#include <windows.h>

#include <cstdio>
#include <filesystem>
#include <fstream>
#include <sstream>

static int failures = 0;
#define CHECK(x) ((x) ? void() : (++failures, void(std::printf("FAIL line %d: %s\n", __LINE__, #x))))

static vise_tick_fn tick;
static vise_event_fn event;
static std::vector<std::string> answers;
static std::string text(vise_str_view_t v) { return {v.data, v.len}; }
static vise_str_view_t view(const char *s) { return {s, std::strlen(s)}; }

static void VISE_CALL host_log(void *, vise_log_level_t, vise_str_view_t m) { std::printf("%s\n", text(m).c_str()); }
static vise_status_t VISE_CALL host_tick(void *, vise_tick_fn fn, void *, vise_handle_t *h) { tick = fn; h->id = 1; return VISE_OK; }
static vise_status_t VISE_CALL host_untick(void *, vise_handle_t) { tick = nullptr; return VISE_OK; }
static vise_status_t VISE_CALL host_on(void *, vise_str_view_t name, vise_event_fn fn, void *, vise_handle_t *h)
{
    CHECK(text(name) == "lfr:voice");
    event = fn;
    h->id = 2;
    return VISE_OK;
}
static vise_status_t VISE_CALL host_off(void *, vise_handle_t) { event = nullptr; return VISE_OK; }
static vise_status_t VISE_CALL host_emit(void *, vise_str_view_t name, vise_str_view_t json, uint32_t)
{
    CHECK(text(name) == "lfr:voice.answer");
    const std::string s = text(json);
    CHECK(s.size() > 2 && s.front() == '"' && s.back() == '"');
    std::printf("  %s\n", s.c_str());
    answers.push_back(s.substr(1, s.size() - 2));
    return VISE_OK;
}
static void ask(const std::string &line)
{
    const std::string json = "\"" + line + "\"";
    event(nullptr, view("lfr:voice"), {json.data(), json.size()});
}
static bool wait(size_t n, int seconds)
{
    for (int i = 0; i < seconds * 20 && answers.size() < n; ++i) {
        tick(nullptr, 0.05);
        Sleep(50);
    }
    return answers.size() >= n;
}

int main(int argc, char **argv)
{
    if (argc != 3)
        return 2;
    const std::filesystem::path file = std::filesystem::absolute(argv[1]);
    const auto made = file.parent_path().parent_path() / "scripts/lfr/voices/made";
    const HMODULE plugin = LoadLibraryW(file.c_str());
    if (plugin == nullptr)
        return std::printf("FAIL: it does not load, %lu\n", GetLastError()), 1;
    vise_host_api_v1 host{};
    host.size = sizeof(host);
    host.abi_major = VISE_ABI_MAJOR;
    host.abi_minor = VISE_ABI_MINOR;
    host.log = host_log;
    host.register_tick = host_tick;
    host.unregister_tick = host_untick;
    host.subscribe_event = host_on;
    host.unsubscribe_event = host_off;
    host.emit_event = host_emit;
    const auto start = reinterpret_cast<vise_plugin_entry_fn>(reinterpret_cast<void *>(GetProcAddress(plugin, "vise_plugin_init")));
    const auto end = reinterpret_cast<vise_plugin_shutdown_fn>(reinterpret_cast<void *>(GetProcAddress(plugin, "vise_plugin_shutdown")));
    vise_plugin_info_v1 info{};
    CHECK(start != nullptr && end != nullptr && start(&host, &info) == VISE_OK && text(info.name) == "lfr-voice");
    if (failures != 0 || event == nullptr || tick == nullptr)
        return 1;
    ask("say 1 s5 98 Too early.");
    // Starting a program takes Windows up to 0.1 s, and the game must not wait for it.
    LARGE_INTEGER per_s, before, after;
    QueryPerformanceFrequency(&per_s);
    QueryPerformanceCounter(&before);
    ask("start");
    QueryPerformanceCounter(&after);
    const double took = 1000.0 * static_cast<double>(after.QuadPart - before.QuadPart) / static_cast<double>(per_s.QuadPart);
    std::printf("asking for the start took %.2f ms\n", took);
    CHECK(took < 8);
    ask("start"); // asked again while it is on its way
    CHECK(wait(1, 90));
    if (std::string(argv[2]) == "off") {
        CHECK(!answers.empty() && answers[0].find("get-voices.cmd") != std::string::npos);
        answers.clear();
        ask("say 2 s5 98 Nobody hears this.");
        CHECK(!wait(1, 1));
        ask("start");
        ask("stop"); // before it has begun
        CHECK(!wait(1, 1));
    } else {
        CHECK(!answers.empty() && answers[0] == "ready");
        answers.clear();
        const ULONGLONG from = GetTickCount64();
        ask("say 1 s5 98 There was a gator between me and my fries. Nobody ever told me to leave.");
        ask("say 2 k0 105 Copy, VCPD 12. That call is yours.");
        ask("say face-3 s0 100 It\\u2019s in my pocket, officer.");
        ask("say 4 q9 100 There is no such voice.");
        CHECK(wait(5, 90));
        std::printf("three lines took %llu ms\n", static_cast<unsigned long long>(GetTickCount64() - from));
        for (size_t i = 0; i < 4 && i < answers.size(); ++i) {
            std::istringstream line(answers[i]);
            std::string id, name;
            size_t part = 0, parts = 0, ms = 0;
            CHECK(static_cast<bool>(line >> id >> part >> parts >> name >> ms));
            std::error_code ec;
            if (i == 3) {
                std::string timings;
                CHECK(id == "face-3" && (line >> timings) && timings.find('-') != std::string::npos);
            }
            CHECK(ms > 800 && ms < 9000 && std::filesystem::file_size(made / name, ec) > lfr::WAV_HEAD + ms * 40);
        }
        CHECK(answers.size() == 5 && answers.back() == "4 failed");
        answers.clear();
        ask("start"); // a script that was loaded again
        CHECK(wait(1, 5) && answers[0] == "ready");
        answers.clear();
        const ULONGLONG again = GetTickCount64();
        ask("say 9 k0 105 Copy, VCPD 12. That call is yours.");
        CHECK(wait(1, 5) && GetTickCount64() - again < 1000); // kept from before
    }
    end(&host);
    CHECK(tick == nullptr && event == nullptr);
    std::printf(failures == 0 ? "plugin: all good\n" : "plugin: %d failed\n", failures);
    return failures == 0 ? 0 : 1;
}
