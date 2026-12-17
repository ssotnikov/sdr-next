import QtQuick
import "Tuning.js" as Tuning

QtObject {
    required property var settings
    required property var status
    required property var source
    required property var view
    required property bool disabled
    property var neighbors: []
    property string error: ""
    readonly property double center: Number(status.centerHz || 0)
    readonly property double rate: Number(status.rate || 0)
    readonly property double half: Math.max(0, Number(status.halfWidthHz || 0))
    readonly property double minimum: Math.max(0, Number(source.minHz || 0))
    readonly property double maximum: Number(source.maxHz || 6000000000)
    readonly property var limits: ({
            others: neighbors,
            center: center,
            rate: rate,
            half: half,
            min: minimum,
            max: maximum,
            position: view.position,
            span: view.span
        })
    function propose(hz, step) {
        if (disabled || status.recording || !status.running) {
            error = "disabled";
            return null;
        }
        const target = step > 0 ? center + Math.round((hz - center) / step) * step : hz;
        const plan = Tuning.plan(settings, limits, target);
        error = plan.error || "";
        return error ? null : plan;
    }
    function validateStart(values) {
        if (disabled || status.recording)
            return "disabled";
        const requested = values.centerMHz * 1e6;
        const offset = values.offsetKHz * 1000;
        if (status.running && settings.mode === "LOCK" && Math.abs(requested - center) > .5)
            return "lock";
        if (settings.mode === "OFFSET" && Math.abs(offset - settings.delta) > .5)
            return "offset";
        return Tuning.check(requested, offset, values.rate, Tuning.guard(values.mode, values.rate), minimum, maximum);
    }
    function align(offset) {
        if (disabled || !status.running || !(rate > 0) || view.paused)
            return;
        const desired = Tuning.position(settings.mode, offset, limits);
        if (Number.isFinite(desired) && Math.abs(view.position - desired) > 1e-10)
            view.position = desired;
    }
}
