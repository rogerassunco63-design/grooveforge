// gf_split.cpp - See gf_split.h.
#include "gf_split.h"

#include <MNN/expr/Executor.hpp>
#include <MNN/expr/Module.hpp>
#include <MNN/expr/NeuralNetWorkOp.hpp>
#include <memory>
#include <vector>

#include "gf_stems.h"

using MNN::Express::Executor;
using MNN::Express::Module;
using MNN::Express::VARP;

namespace {

/// The network, ready to run.
class Network {
public:
    Network(const void* model, size_t size, int threads) {
        MNN::BackendConfig backend;
        // Half precision where the processor has it, and the fast cores.
        backend.precision = MNN::BackendConfig::Precision_Low;
        backend.power = MNN::BackendConfig::Power_High;
        MNN::ScheduleConfig config;
        config.type = MNN_FORWARD_CPU;
        config.numThread = threads;
        config.backendConfig = &backend;
        _runtime.reset(Executor::RuntimeManager::createRuntimeManager(config),
                       Executor::RuntimeManager::destroy);
        if (!_runtime) return;
        _module.reset(Module::load({"mix", "spec"}, {"freq", "time"},
                                   static_cast<const uint8_t*>(model), size,
                                   _runtime),
                      Module::destroy);
    }

    /// Samples in a window, or 0 when the network could not be read.
    int window() const {
        if (!_module) return 0;
        const Module::Info* info = _module->getInfo();
        if (info->inputs.empty() || info->inputs[0].dim.size() != 3) return 0;
        return info->inputs[0].dim[2];
    }

    /// What comes out for [inputs]: spectrograms and waves; empty on failure.
    std::vector<VARP> run(const std::vector<VARP>& inputs) {
        return _module->onForward(inputs);
    }

private:
    std::shared_ptr<Executor::RuntimeManager> _runtime;
    std::shared_ptr<Module> _module;
};

/// Room for numbers that go into the network.
VARP makeInput(const std::vector<int>& shape) {
    return MNN::Express::_Input(shape, MNN::Express::NCHW,
                                halide_type_of<float>());
}

/// Runs the network over every window of [stems].
gf_split_end splitWindows(Network& network, gf_stems* stems, int window,
                          gf_split_progress progress, void* context) {
    const int columns = gf_stems_columns(window);
    const int total = gf_stems_windows(stems);
    for (int done = 0;; ++done) {
        if (!progress(context, done, total)) return GF_SPLIT_CANCELLED;
        // New for each window: the network may hold on to the last ones.
        VARP mix = makeInput({1, 2, window});
        VARP spectrogram = makeInput({1, 2, GF_STEMS_BANDS, columns, 2});
        if (!gf_stems_next(stems, mix->writeMap<float>(),
                           spectrogram->writeMap<float>())) {
            return GF_SPLIT_DONE;
        }
        const std::vector<VARP> parts = network.run({mix, spectrogram});
        if (parts.size() != 2) return GF_SPLIT_FAILED;
        const float* frequencies = parts[0]->readMap<float>();
        const float* waves = parts[1]->readMap<float>();
        if (frequencies == nullptr || waves == nullptr) return GF_SPLIT_FAILED;
        if (!gf_stems_add(stems, frequencies, waves)) return GF_SPLIT_FAILED;
    }
}

}  // namespace

gf_split_end gf_split_song(const void* model, size_t size, const char* song,
                           const char* const* outputs, int threads,
                           gf_split_progress progress, void* context) {
    Network network(model, size, threads);
    const int window = network.window();
    if (window <= 0) return GF_SPLIT_FAILED;
    gf_stems* stems = gf_stems_open(song, outputs, window);
    if (stems == nullptr) return GF_SPLIT_FAILED;
    const gf_split_end end =
        splitWindows(network, stems, window, progress, context);
    gf_stems_close(stems);
    return end;
}
