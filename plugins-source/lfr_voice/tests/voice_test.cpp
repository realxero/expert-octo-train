// The rules of the helper and the plugin, without Windows, the game or a voice model. Usage: voice_test <words.txt>
#include "../src/sound.hpp"
#include "../src/reference.hpp"
#include "../src/wire.hpp"
#include "../src/words.hpp"
#define LFR_VOICE_TEST
#include "../src/helper.cpp"
#undef LFR_VOICE_TEST

#include <fstream>
#include <sstream>

static int failures = 0;
#define CHECK(x) ((x) ? void() : (++failures, void(std::printf("FAIL line %d: %s\n", __LINE__, #x))))

using namespace lfr;
using Strings = std::vector<std::string>;

static Sound tone(double hz, double seconds, int rate, double loud)
{
    Sound a(static_cast<size_t>(seconds * rate));
    for (size_t i = 0; i < a.size(); ++i)
        a[i] = static_cast<float>(loud * std::sin(2 * 3.14159265 * hz * static_cast<double>(i) / rate));
    return a;
}
static double rms(const Sound &a)
{
    double sum = 0;
    for (const float x : a)
        sum += static_cast<double>(x) * x;
    return std::sqrt(sum / static_cast<double>(a.size()));
}

// Exercise the helper, including its cache and response protocol. No DLLs or voice data.
struct SherpaOnnxOfflineTts {};
struct Tones {
    SherpaOnnxOfflineTts people, dispatch, pocket;
    inline static bool available = true;
    inline static bool send_partial = false;
    inline static int stopped = 0;
    inline static int destroyed = 0;
    inline static fs::path revoke;
    inline static std::string made;
    inline static std::vector<Sound> samples;

    bool open(const fs::path &) { return true; }
    const SherpaOnnxOfflineTts *create(const SherpaOnnxOfflineTtsConfig *config)
    {
        if (config->model.pocket.lm_flow)
            return available ? &pocket : nullptr;
        return config->model.kokoro.model ? &dispatch : &people;
    }
    void destroy(const SherpaOnnxOfflineTts *) {}
    void destroy_audio(const SherpaOnnxGeneratedAudio *) { ++destroyed; }
    const SherpaOnnxGeneratedAudio *generate(const SherpaOnnxOfflineTts *model, const char *text,
                                            const SherpaOnnxGenerationConfig *how,
                                            int32_t (*progress)(const float *, int32_t, float, void *), void *state)
    {
        made += model == &pocket ? 'p' : (model == &dispatch ? 'k' : 's');
        if (model == &pocket) {
            if (!how->reference_audio || how->reference_audio_len <= 0 || how->reference_sample_rate != REFERENCE_RATE) {
                CHECK(false);
                return nullptr;
            }
            samples.emplace_back(how->reference_audio, how->reference_audio + how->reference_audio_len);
            if (!revoke.empty()) {
                std::ofstream(revoke) << "withdrawn";
                revoke.clear();
            }
            if (std::string_view(text).starts_with("Fail"))
                return nullptr;
        } else {
            CHECK(!how->reference_audio && how->reference_audio_len == 0);
        }
        CHECK(progress && state && progress(nullptr, 0, 0, state) == 1);
        if (send_partial) {
            // Emulate the input thread cancelling this exact active line.
            static_cast<std::atomic_bool *>(state)->store(true);
            CHECK(progress(nullptr, 0, 0.5f, state) == 0);
            ++stopped;
            send_partial = false; // nevertheless return some audio, as a model may do
        }
        static const Sound sound = tone(260, 0.25, 24000, 0.25);
        static const SherpaOnnxGeneratedAudio result{sound.data(), static_cast<int32_t>(sound.size()), 24000};
        return &result;
    }
};

static Strings probe(const fs::path &home, const std::string &requests)
{
    Tones::made.clear();
    Tones::samples.clear();
    std::istringstream input(requests);
    std::ostringstream output;
    auto *tie = std::cin.tie(nullptr); // only the helper's worker writes while requests are read
    auto *before = std::cin.rdbuf(input.rdbuf());
    auto *after = std::cout.rdbuf(output.rdbuf());
    const auto cwd = fs::current_path();
    CHECK(run<Tones>(home, home / "cache") == 0);
    fs::current_path(cwd);
    std::cout.rdbuf(after);
    std::cin.rdbuf(before);
    std::cin.tie(tie);
    Strings lines;
    std::istringstream replies(output.str());
    for (std::string line; std::getline(replies, line);)
        lines.push_back(line);
    return lines;
}

static void assigned_voices(const fs::path &home, const std::string &wave)
{
    CHECK(civilian_id("face-1-0") && civilian_id("face-abcdef-123"));
    for (const char *bad : {"1-2", "face-3", "face--2", "face-1234567-9", "face-ABC-3", "face-f-",
                            "face-qq-7", "face-7--1", "face-1-2a", "face-1-2-3"})
        CHECK(!civilian_id(bad));
    const auto model = home / "model", refs = model / "reference";
    for (const char *folder : {"supertonic", "kokoro", "reference", "pocket"})
        fs::create_directories(model / folder);
    std::ofstream(home / "words.txt") << "copy\tK\n";
    for (const char *f : {"supertonic/voice.bin", "supertonic/vector_estimator.onnx", "kokoro/model.onnx", "kokoro/voices.bin"})
        std::ofstream(model / f) << "test";
    const auto grant = [&](const std::string &slot, const std::string &data) {
        std::ofstream(refs / (slot + ".wav"), std::ios::binary) << data;
        std::ofstream(refs / (slot + ".consent.txt")) << PERMISSION << '\n';
    };
    const auto other = wav(tone(330, 3.5, 24000, 0.25), 24000);
    grant("p5", wave);
    grant("p1", other);
    grant("p2", wave);
    grant("p8", wave);
    grant("p4", "invalid wave");
    std::ofstream(refs / "p7.wav", std::ios::binary) << wave;
    std::ofstream(refs / "s7.consent.txt") << PERMISSION;
    CHECK(local_reference(refs, 5).samples.empty() && local_reference(refs, 5, 'k').samples.empty());
    const std::string request = "say face-a-1 p5 100 Hello.\n";
    CHECK((probe(home, request) == Strings{"ready", "face-a-1 failed"})); // no Pocket files
    for (const char *f : POCKET)
        std::ofstream(model / f) << "test";

    auto lines = probe(home, request + "say face-a-2 p1 100 Hello.\nsay face-a-3 p5 100 Hello.\n"
                                       "say face-a-4 s5 100 Hello.\nsay a-5 k1 100 Copy.\n");
    const auto clip = reference(wave);
    const auto key = file_name(clip.key + MAKE + "|p5|100||Hello.");
    CHECK(lines.size() == 7 && lines[0] == "ready" && lines[1] == "assigned 15" &&
          lines[2] == "face-a-1 1 1 " + key + " 250 0-250" && lines[3].starts_with("face-a-2 1 1 ") &&
          lines[4] == "face-a-3 1 1 " + key + " 250 0-250" && lines[5].starts_with("face-a-4 1 1 ") && lines[6].starts_with("a-5 1 1 "));
    CHECK(Tones::made == "ppsk" && Tones::samples.size() == 2 && Tones::samples[0] == clip.samples &&
          Tones::samples[1] == reference(other).samples);

    // Neither an officer/radio id nor a missing, reserved, malformed or unapproved slot may reach the model.
    for (const char *bad : {"p", "p01", "p2", "p4", "p6", "p7", "p8", "p:", "p-1", "p5/"}) {
        CHECK((probe(home, std::string("say face-a-1 ") + bad + " 100 Hello.\n") == Strings{"ready", "assigned 15", "face-a-1 failed"}));
        CHECK(Tones::made.empty());
    }
    CHECK((probe(home, "say a-1 p5 100 Hello.\n") == Strings{"ready", "assigned 15", "a-1 failed"}));
    CHECK(Tones::made.empty());
    Tones::available = false;
    CHECK((probe(home, request) == Strings{"ready", "face-a-1 failed"})); // even with an existing cache hit
    CHECK(Tones::made.empty());
    Tones::available = true;

    // The same sample under s5 has its own cache and may still fall back. No p5 line can use that fallback.
    grant("s5", wave);
    lines = probe(home, "say face-a-1 s5 100 Hello.\nsay face-a-2 s5 100 Fail.\nsay face-a-3 p5 100 Fail.\n");
    CHECK(lines.size() == 5 && lines[2].starts_with("face-a-1 1 1 ") && lines[2].find(key) == std::string::npos &&
          lines[3].starts_with("face-a-2 1 1 ") && lines[4] == "face-a-3 failed" && Tones::made == "ppsp");
    // A sample in the older civilian bank must never voice an officer.
    lines = probe(home, "say a-1 s5 100 Officer line.\n");
    CHECK(lines.size() == 3 && lines[2].starts_with("a-1 1 1 ") && Tones::made == "s");
    Tones::revoke = refs / "s5.consent.txt";
    lines = probe(home, "say face-a-1 s5 100 Midway change.\n");
    CHECK(lines.size() == 3 && lines[2].starts_with("face-a-1 1 1 ") && Tones::made == "ps" && Tones::revoke.empty());
    grant("s5", wave);
    const std::string first = "say face-a-4 p5 100 This first piece is long enough. ";
    CHECK((probe(home, first + "Fail the second piece of this reply.\n") == Strings{"ready", "assigned 15", "face-a-4 failed"}));
    CHECK(Tones::made == "pp");
    lines = probe(home, first + "This second piece now succeeds.\n");
    CHECK(lines.size() == 4 && lines[2].starts_with("face-a-4 1 2 ") && lines[3].starts_with("face-a-4 2 2 ") && Tones::made == "p");

    Tones::revoke = refs / "p1.consent.txt";
    CHECK((probe(home, "say face-a-6 p1 100 Still here.\n") == Strings{"ready", "assigned 15", "face-a-6 failed"}));
    CHECK(Tones::made == "p" && Tones::revoke.empty());
    CHECK(!fs::exists(home / "cache" / file_name(reference(other).key + MAKE + "|p1|100||Still here.")));
    CHECK(!fs::exists(home / "cache" / file_name(clip.key + MAKE + "|s5|100||Midway change.")));

    // An interrupted model can return a playable prefix. No such result
    // may go to disk, cause a fallback, or affect the next radio message.
    for (const std::string id : {"p5", "s5", "s8", "k1"}) {
        const auto prior = Tones::destroyed;
        Tones::send_partial = true;
        Tones::stopped = 0;
        const std::string who = id == "s8" || id == "k1" ? "bb-1" : "face-bb-1";
        const auto line = "say " + who + " " + id + " 102 Copy.\n";
        lines = probe(home, line + "say c-3 k0 100 Copy.\n");
        CHECK(lines.size() == 3 && lines[2].starts_with("c-3 1 1 "));
        CHECK(Tones::stopped == 1 && !Tones::send_partial && Tones::destroyed > prior);
        CHECK(Tones::made == (id == "p5" ? "pk" : id == "s5" ? "p" : id == "s8" ? "s" : "k"));
        lines = probe(home, line);
        CHECK(lines.size() == 3 && lines[2].starts_with(who + " 1 1 ") && Tones::made.size() == 1);
    }

    // Permission and sample changes disable a cached reply even while the helper remains open.
    const auto cwd = fs::current_path();
    std::atomic_bool cancelled{false};
    Studio<Tones> studio(home / "cache");
    CHECK(studio.open(home) == nullptr);
    std::ostringstream captured;
    auto *previous = std::cout.rdbuf(captured.rdbuf());
    fs::remove(refs / "p5.consent.txt");
    studio.say({"face-a-1", "p5", "Hello.", 100}, cancelled);
    CHECK((probe(home, request) == Strings{"ready", "face-a-1 failed"})); // generic s5 only
    grant("p5", other);
    studio.say({"face-a-1", "p5", "Hello.", 100}, cancelled);
    std::cout.rdbuf(previous);
    fs::current_path(cwd);
    CHECK(captured.str() == "face-a-1 failed\nface-a-1 failed\n");
    for (int i = 0; i < 10; ++i)
        grant("p" + std::to_string(i), wave);
    CHECK((probe(home, "") == Strings{"ready", "assigned 01345679"}));
}

static void cancellation()
{
    for (const char *bad : {"cancel", "cancel ", "cancel *", "cancel a-2 ", "cancel ab-2 later",
                            "cancel face-abc--2", "cancel face-G-5", "cancel x-11", "cancel 1234567-1",
                            "cancel a-1234567890123456789012345678901", "drop face-1-2"})
        CHECK(cancel_id(bad).empty());
    CHECK(cancel_id("cancel a-12") == "a-12" && cancel_id("cancel face-b-12") == "face-b-12");
    SpeechQueue q;
    Ask ask;
    q.submit("say a-1 k1 100 Active.");
    q.submit("say face-a-2 p5 100 Pending.");
    q.submit("say face-a-20 s1 100 Keep this one.");
    CHECK(q.next(ask) && ask.id == "a-1" && !q.cancelled);
    q.submit("cancel face-a-2");
    q.submit("cancel a-1 other");
    CHECK(!q.cancelled);
    q.submit("cancel a-1");
    CHECK(q.cancelled);
    CHECK(q.next(ask) && ask.id == "face-a-20" && !q.cancelled);
    q.submit("cancel a-1");
    CHECK(!q.cancelled);
    q.submit("say a-2 k1 100 Queued.");
    q.submit("drop");
    CHECK(q.cancelled);
    q.submit("say a-3 k1 100 New call.");
    q.close();
    CHECK(q.next(ask) && ask.id == "a-3" && !q.cancelled);
    CHECK(!q.next(ask)); // closing the offline command stream drains remaining requests
}

int main(int argc, char **argv)
{
    cancellation();
    // text
    CHECK(plain("It\u2019s  gone \u2026 now \u2014 yes\xF0\x9F\x98\x80 ") == "It's gone ... now , yes");
    CHECK((pieces("There was a gator between me and my fries. Yes, I yelled. Nobody told me to leave.") ==
           Strings{"There was a gator between me and my fries.", "Yes, I yelled. Nobody told me to leave."}));
    CHECK((pieces("Fine. It's in my pocket.") == Strings{"Fine. It's in my pocket."}));
    CHECK((pieces("I waited here for a whole hour. Okay?") == Strings{"I waited here for a whole hour. Okay?"}));
    CHECK((pieces("That will be 3.50 dollars for you") == Strings{"That will be 3.50 dollars for you"}));
    CHECK(pieces("").empty());
    CHECK(number(0) == "zero" && number(12) == "twelve" && number(62) == "sixty two" && number(9999) == "nine thousand nine hundred ninety nine");
    CHECK(number(100) == "one hundred" && number(2005) == "two thousand five");

    std::istringstream small("# a comment\ncopy\tK\nthat call is\tT\r\ntwelve\tTW\nseven\tSE\nA\tAY\na\tUH\nB\tBI\nVCPD\tVC\nit's\tIS\nCopy that.\tWHOLE.\nA&L\tAL\n");
    Words w;
    w.read(small);
    CHECK(w.size() == 11);
    CHECK(w.sentence("Copy, VCPD 12.") == "K, VC TW." && w.unknown.empty());
    CHECK(w.sentence("Copy that.") == "WHOLE.");
    CHECK(w.sentence("A copy, it's A&L!") == "UH K, IS AL!");
    CHECK(w.sentence("AB7") == "AY BI SE" && w.unknown.empty()); // a plate
    CHECK(w.sentence("Copy bab") == "K BI AY BI" && w.unknown == "bab");
    CHECK((codepoints("a\u02c8\u0259") == std::vector<int32_t>{'a', 0x2c8, 0x259}));

    if (argc > 1) { // the real list
        std::ifstream f(argv[1], std::ios::binary);
        Words real;
        real.read(f);
        CHECK(real.size() > 300);
        for (const char *s : {"Copy, VCPD 12. That call is yours.", "It's at the Peewees in Rockridge.", "VCPD 12, plate 7KBD249 comes back clear."}) {
            CHECK(!real.sentence(s).empty());
            CHECK(real.unknown.empty());
        }
    }

    // requests
    Ask ask;
    CHECK(parse_ask("say 7-1 s5 98 Hello there.", ask) && ask.id == "7-1" && ask.voice == "s5" && ask.pace == 98 && ask.text == "Hello there.");
    for (const char *bad : {"", "say", "say 1 s5 98", "say 1 s5 98  ", "say 1 s5 fast Hello", "say 1 s5 10 Hello", "say 1 s5 9999 Hello", "drop"})
        CHECK(!parse_ask(bad, ask));
    CHECK(!parse_ask("say 1 s5 98 " + std::string(1001, 'a'), ask));
    CHECK(our_file(file_name("x")) && file_name("x") != file_name("y"));
    CHECK(!our_file("README.md") && !our_file("0123456789abcdeg.wav") && !our_file("0123456789abcdef.opus"));

    // sound
    for (const int rate : {24000, 44100}) {
        Sound a(static_cast<size_t>(rate / 2), 0.f);
        const Sound t = tone(1000, 1, rate, 0.02);
        a.insert(a.end(), t.begin(), t.end());
        a.resize(a.size() + static_cast<size_t>(rate / 2), 0.f);
        CHECK(trim(a, rate));
        CHECK(std::fabs(static_cast<double>(a.size()) / rate - 1.12) < 0.03);
        CHECK(std::fabs(rms(a) - 0.085) < 0.01);
        Sound low = tone(100, 1, rate, 0.1), mid = tone(1000, 1, rate, 0.1), high = tone(8000, 1, rate, 0.1);
        for (Sound *s : {&low, &mid, &high})
            band(*s, 380, 3000, rate);
        CHECK(rms(low) < 0.002 && rms(high) < 0.002 && std::fabs(rms(mid) - 0.0707) < 0.004);
        const size_t before = a.size();
        Sound middle = a;
        radio(a, rate, true, true);
        CHECK(a.size() == before + static_cast<size_t>(0.05 * rate) + static_cast<size_t>(0.13 * rate));
        radio(middle, rate, false, false); // a piece from the middle of a message
        CHECK(middle.size() == before);
        for (const float x : a)
            if (!(std::fabs(x) <= 0.9f)) {
                CHECK(!"too loud");
                break;
            }
        const std::string file = wav(a, rate);
        CHECK(wav_ms(file.substr(0, WAV_HEAD), file.size()) == a.size() * 1000 / static_cast<size_t>(rate));
        CHECK(wav_ms(file.substr(0, WAV_HEAD), file.size() - 2) == 0); // cut off
        CHECK(wav_ms("", 0) == 0);
    }
    Sound nothing(24000, 0.f), empty;
    CHECK(!trim(nothing, 24000) && !trim(empty, 24000));

    // Fictional civilian slots only. No real voices, models or game data in these tests.
    CHECK(!civilian_slot(-1) && !civilian_slot(10) && !civilian_slot(2) && !civilian_slot(8));
    CHECK(civilian_slot(0) && civilian_slot(9));
    const auto ref = wav(tone(180, 3.5, 24000, 0.25), 24000);
    const auto clip = reference(ref);
    CHECK(clip.samples.size() == 84000 && rms(clip.samples) > 0.15);
    CHECK(!clip.key.empty() && clip.key != reference(wav(tone(240, 3.5, 24000, 0.25), 24000)).key);
    CHECK(reference(wav(tone(200, 2.99, 24000, 0.2), 24000)).samples.empty());
    CHECK(reference(wav(tone(200, 10.1, 24000, 0.2), 24000)).samples.empty());
    CHECK(reference(wav(tone(200, 4, 16000, 0.2), 16000)).samples.empty());
    CHECK(reference(wav(Sound(96000, 0.f), 24000)).samples.empty());
    CHECK(reference(ref.substr(0, ref.size() - 1)).samples.empty());
    for (size_t at : {0, 4, 8, 12, 16, 20, 22, 24, 28, 32, 34, 36, 40}) {
        auto bad = ref;
        bad[at] ^= 0x10;
        CHECK(reference(bad).samples.empty());
    }
    CHECK(reference(std::string(MAX_REFERENCE_BYTES + 1, 'x')).samples.empty());
    CHECK(!has_pocket("missing-voice-test"));
    CHECK(local_reference("missing-voice-test", 5).samples.empty());
    const auto dir = fs::canonical(fs::current_path()) / "test-voice-permission";
    if (fs::create_directory(dir)) {
        std::ofstream(dir / "s5.wav", std::ios::binary) << ref;
        CHECK(local_reference(dir, 5).samples.empty());
        std::ofstream(dir / "s5.consent.txt") << "no";
        CHECK(local_reference(dir, 5).samples.empty());
        std::ofstream(dir / "s5.consent.txt") << PERMISSION << '\n';
        CHECK(local_reference(dir, 5).key == clip.key);
        assigned_voices(dir, ref);
        if (fs::canonical(dir) == dir)
            fs::remove_all(dir); // only the test directory created above
        else
            CHECK(false);
    } else {
        CHECK(false);
    }
    auto speech = tone(210, 1.0, 24000, 0.2);
    speech.resize(48000, 0.f);
    const auto second = tone(170, 1.0, 24000, 0.2);
    speech.insert(speech.end(), second.begin(), second.end());
    CHECK(speech_marks(wav(speech, 24000)) == "0-1059,1970-3000");
    CHECK(speech_marks(wav(Sound(96000, 0.f), 24000)).empty());
    CHECK(speech_marks("bad").empty());

    CHECK(assigned_slots("0") && assigned_slots("15") && assigned_slots("01345679"));
    for (const char *invalid : {"", "2", "8", "13 ", "00", "91", "013456799", "failed", "p1", "15 failed"})
        CHECK(!assigned_slots(invalid));

    // the plugin's words
    CHECK(text_of("\"say 1 s5 98 \\\"Hi\\\" it\\u2019s\\nme\"") == "say 1 s5 98 \"Hi\" it\u2019s me");
    CHECK(text_of("\"a\\ud83d\\ude00b\"") == "ab");
    for (const char *bad : {"", "\"", "5", "\"a", "\"a\"b\"", "\"\\u12\"", "\"\\\"", "{}"})
        CHECK(text_of(bad).empty());
    CHECK(text_of("\"" + std::string(MAX_ASK + 1, 'a') + "\"").empty());
    CHECK(plain_line("7-1 1 2 0123456789abcdef.wav 1234") && !plain_line("a\"b") && !plain_line("a\\b") && !plain_line("") && !plain_line("\x01"));

    std::printf(failures == 0 ? "voice: all good\n" : "voice: %d failed\n", failures);
    return failures == 0 ? 0 : 1;
}
