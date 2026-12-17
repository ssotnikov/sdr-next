import QtQuick
import "ChannelBank.js" as Bank
import "ScanLogic.js" as Scan
import "Tuning.js" as Tuning

QtObject {
    id: monitor
    required property var host
    required property var original
    required property var status
    required property var library
    required property bool disabled
    property string error: ""
    property var run: null
    property var bank: Bank.empty()
    property var config: Scan.defaults()
    property bool supported: true
    readonly property var stored: supported ? snapshot(bank, config) : original
    readonly property var selected: bank.channels.find(c => c.id === bank.active) || null
    readonly property double frequency: run ? run.plan.list[run.index] : 0
    readonly property bool live: !!run && run.plan.config.source === "fft"
    readonly property bool receiving: !!status.running
    readonly property double center: Number(status.centerHz || 0)
    readonly property double rate: Number(status.rate || 0)
    readonly property string placement: receiving ? check(bank, center, rate) : ""
    function snapshot(channels, scan) {
        return {
            version: 1,
            bank: channels,
            config: scan
        };
    }
    function check(channels, hz, sampleRate) {
        if (!channels.channels.length)
            return "";
        try {
            Bank.route(channels, hz, sampleRate, Tuning.guard);
            return "";
        } catch (e) {
            return e.message;
        }
    }
    function limits() {
        try {
            return Bank.commands(bank, rate, Tuning.guard);
        } catch (e) {
            return [];
        }
    }
    function commit(channels, scan) {
        if (disabled || !supported)
            return "disabled";
        if (!Bank.valid(channels))
            return "input";
        if (!host.save(null, null, snapshot(channels, scan)))
            return "write";
        bank = channels;
        config = scan;
        return "";
    }
    function edit(id, values) {
        try {
            const next = Bank.edit(bank, id, values);
            const reason = receiving && values ? check(next, center, rate) : "";
            if (reason)
                return reason;
            return commit(next, config);
        } catch (e) {
            return e.message;
        }
    }
    function select(id) {
        if (!disabled && bank.channels.some(c => c.id === id))
            bank = Object.assign({}, bank, {
                active: id
            });
    }
    function begin(options) {
        if (disabled || run)
            return "disabled";
        if (options.source === "fft" && !receiving)
            return "offline";
        try {
            const plan = Scan.queue(options, bank.channels, library.data.entries, center, rate);
            const reason = commit(bank, options);
            if (reason)
                return reason;
            error = "";
            run = Scan.start(plan);
            return "";
        } catch (e) {
            return e.message;
        }
    }
    signal sampled(double hz, var level, double ms)
    signal interrupted(string reason)
    function sampleLevel(db, ms) {
        const previous = run;
        const hz = frequency;
        const next = Scan.sample(previous, db, ms);
        if (next !== previous)
            sampled(hz, db, ms);
        run = next;
    }
    function pauseScan() {
        if (!run)
            return;
        if (!run.paused)
            interrupted("pause");
        run = Scan.pause(run);
    }
    function skip() {
        if (!run)
            return;
        interrupted("skip");
        run = Scan.advance(run);
    }
    function stop(reason) {
        if (run)
            interrupted(reason || "stop");
        run = null;
        error = reason || "";
    }
    function checkGrid() {
        if (live && (!receiving || center !== run.plan.center || rate !== run.plan.rate))
            stop("grid");
    }
    onReceivingChanged: checkGrid()
    onCenterChanged: checkGrid()
    onRateChanged: checkGrid()
    onDisabledChanged: if (disabled)
        stop("")
    function observe(frame, timeUs, hz, sampleRate) {
        if (!live || run.paused || disabled)
            return;
        if (hz !== run.plan.center || sampleRate !== run.plan.rate) {
            stop("grid");
            return;
        }
        sampleLevel(Scan.level(frame, frequency, hz, sampleRate), timeUs / 1000);
    }
    readonly property Timer demo: Timer {
        interval: 50
        repeat: true
        running: !monitor.disabled && !!monitor.run && !monitor.live && !monitor.run.paused
        onTriggered: {
            const s = monitor.run;
            if (s && !monitor.live)
                monitor.sampleLevel(Scan.simulate(s), Date.now());
        }
    }
    Component.onCompleted: {
        if (original === undefined || disabled)
            return;
        try {
            // QVariantList from the settings backend must become a native JS array.
            const saved = JSON.parse(JSON.stringify(original));
            if (!saved || saved.version !== 1 || !Bank.valid(saved.bank))
                throw new Error("input");
            Scan.validate(saved.config);
            bank = saved.bank;
            config = saved.config;
        } catch (e) {
            supported = false;
            error = "version";
        }
    }
}
