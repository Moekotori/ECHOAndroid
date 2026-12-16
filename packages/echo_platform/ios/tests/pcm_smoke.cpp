#include "EchoPCM.h"

#include <array>
#include <cassert>
#include <cmath>

int main() {
    auto *settings = echo_pcm_settings_create();
    assert(settings);
    auto *engine = echo_pcm_processor_create(settings);
    assert(engine && echo_pcm_prepare(engine, 48000, 2));
    assert(echo_pcm_begin(engine) == 0);
    assert(echo_pcm_observed_rate(settings) == 48000);
    assert(echo_pcm_render_serial(settings) == 1);

    EchoPCMConfig config{};
    config.gainDb = -6;
    const auto revision = echo_pcm_publish(settings, &config);
    assert(echo_pcm_applied_revision(settings) != revision);
    assert(echo_pcm_begin(engine) == 1);
    assert(echo_pcm_applied_revision(settings) == revision);
    std::array<float, 24000> left{}, right{};
    float *planes[] = {left.data(), right.data()};
    left.fill(.5f);
    right.fill(-.25f);
    echo_pcm_process(engine, planes, left.size(), 1);
    assert(std::abs(left.back() - .2506f) < .001f);
    assert(std::abs(right.back() + .1253f) < .001f);

    config = {};
    config.balance = 1;
    config.rightDelayMs = 1;
    echo_pcm_publish(settings, &config);
    assert(echo_pcm_begin(engine) == 1);
    echo_pcm_reset(engine);
    left.fill(0);
    right.fill(0);
    right[0] = .5f;
    echo_pcm_process(engine, planes, 128, 1);
    assert(right[0] == 0 && right[47] == 0 && right[48] > .49f);

    config = {};
    echo_pcm_config_add(&config, 0, -1, 1000, 6, 1);
    echo_pcm_publish(settings, &config);
    assert(echo_pcm_begin(engine) == 1);
    echo_pcm_reset(engine);
    for (size_t i = 0; i < left.size(); ++i) {
        left[i] = right[i] = float(.2 * std::sin(double(i) * 3.141592653589793 / 24));
    }
    echo_pcm_process(engine, planes, left.size(), 1);
    assert(std::abs(left[left.size() - 36]) > .39f);

    config = {};
    config.gainDb = 12;
    config.ceilingDb = -3;
    echo_pcm_publish(settings, &config);
    assert(echo_pcm_begin(engine) == 1);
    left.fill(.9f);
    right.fill(.6f);
    echo_pcm_process(engine, planes, left.size(), 1);
    for (auto sample : left) assert(sample <= .708f);
    assert(std::abs(right.back() / left.back() - 2.f / 3.f) < .001f);

    config = {};
    echo_pcm_publish(settings, &config);
    assert(echo_pcm_begin(engine) == 0);
    assert(echo_pcm_observed_processing(settings) == 0);
    echo_pcm_settings_release(settings);
    echo_pcm_processor_destroy(engine);
}
