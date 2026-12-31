// The rules of the helper and the plugin, without Windows, the game or a voice model. Usage: voice_test <words.txt>
#include "../src/sound.hpp"
#include "../src/reference.hpp"
#include "../src/wire.hpp"
#include "../src/words.hpp"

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

int main(int argc, char **argv)
{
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
    namespace fs = std::filesystem;
    const fs::path dir = "test-voice-permission";
    if (fs::create_directory(dir)) {
        std::ofstream(dir / "s5.wav", std::ios::binary) << ref;
        CHECK(local_reference(dir, 5).samples.empty());
        std::ofstream(dir / "s5.consent.txt") << "no";
        CHECK(local_reference(dir, 5).samples.empty());
        std::ofstream(dir / "s5.consent.txt") << PERMISSION << '\n';
        CHECK(local_reference(dir, 5).key == clip.key);
        fs::remove(dir / "s5.wav");
        fs::remove(dir / "s5.consent.txt");
        fs::remove(dir);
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
