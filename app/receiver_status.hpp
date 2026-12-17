#pragma once
#include "audio_output.hpp"
#include "engine.hpp"
#include <QVariantMap>

QVariantMap receiver_status(const ReceiverSnapshot &next, const AudioBuffer::Metrics &audio_metrics,
                            const AudioOutput::Snapshot &output, std::uint64_t underruns,
                            std::uint64_t drops, const QString &ui_error);
