import QtQuick
import "Activity.js" as Activity
import "Rules.js" as Rules
import "ScanLogic.js" as Scan

QtObject {
    id: journal
    required property var backend
    required property var scanner
    required property var library
    required property string device
    required property bool disabled
    property var statistics: null
    property bool ready: false
    property bool parallel: false
    property bool notices: true
    property var grid: null
    property var detector: Activity.create()
    property var engine: Rules.engine()
    property var rows: []
    property var rules: []
    property var log: []
    property var pending: null
    property string error: ""
    property double lastFrame: 0
    property bool dirty: false
    signal notice(string title, double hz, string origin)
    function load() {
        if (disabled)
            return;
        try {
            const file = backend.readActivity("");
            if (file.error)
                throw new Error(file.error);
            if (!file.missing) {
                const d = JSON.parse(file.json);
                if (d.version !== 1 || !Array.isArray(d.rows) || d.rows.length > 1000 || !d.rows.every(Activity.valid) || !Array.isArray(d.log) || d.log.length > 256 || typeof d.notices !== "boolean" || !d.log.every(v => v && typeof v.name === "string" && v.name.length <= 48 && Rules.actions.includes(v.action) && Number.isSafeInteger(v.time) && v.time >= 0 && v.time < 8640000000000000 && Number.isSafeInteger(v.hz) && typeof v.simulated === "boolean" && ["utc", "demo", "fft"].includes(v.source)))
                    throw new Error("read");
                rules = Rules.check(d.rules);
                rows = d.rows;
                log = d.log;
                notices = d.notices;
            }
            ready = true;
        } catch (e) {
            error = "read";
        }
    }
    Component.onCompleted: load()
    function save(list) {
        if (disabled || !ready)
            return false;
        error = backend.writeActivity("", JSON.stringify({
            version: 1,
            rows: rows,
            rules: list,
            log: log,
            notices: notices
        }), false);
        if (!error)
            dirty = false;
        return !error;
    }
    function flush() {
        if (dirty)
            save(rules);
    }
    function change(index, rule) {
        const list = rules.slice();
        if (index < 0 && rule)
            list.push(rule);
        else if (rule)
            list[index] = rule;
        else if (index >= 0)
            list.splice(index, 1);
        return replace(list);
    }
    function replace(list) {
        try {
            Rules.check(list);
            if (!save(list))
                return false;
            engine = Rules.retain(engine, rules, list);
            rules = list;
            return true;
        } catch (e) {
            error = e.message;
            return false;
        }
    }
    function inspect(url) {
        pending = null;
        if (!ready || disabled || !String(url))
            return;
        try {
            const file = backend.readActivity(url);
            if (file.error)
                throw new Error("read");
            pending = Rules.imported(file.json);
            error = "";
        } catch (e) {
            error = "read";
        }
    }
    function exportFile(url, kind, filtered) {
        if (!ready || disabled || !String(url))
            return;
        const text = kind === "csv" ? Activity.csv(filtered) : JSON.stringify(kind === "rules" ? {
            version: 1,
            rules: rules
        } : {
            version: 1,
            rows: filtered
        });
        error = backend.writeActivity(url, text, kind === "csv");
    }
    function bookmark(hz) {
        if (!ready || disabled)
            return false;
        if (favorite(hz))
            return true;
        return library.change("entries", "", {
            id: "activity-" + Date.now(),
            kind: "bookmark",
            hz: hz,
            name: hz + " Hz",
            group: "",
            comment: ""
        });
    }
    function favorite(hz) {
        return library.data.entries.some(e => e.kind === "bookmark" && e.hz === hz);
    }
    function executed(actions) {
        if (disabled || !ready || !actions.length)
            return;
        log = actions.slice().reverse().concat(log).slice(0, 256);
        dirty = true;
        for (const a of actions)
            if (a.action === "notify" && !a.simulated)
                notice(a.name, a.hz, a.source);
    }
    function preview(rule) {
        try {
            executed([Rules.preview(rule, Date.now())]);
            error = "";
            return true;
        } catch (e) {
            error = "input";
            return false;
        }
    }
    function observe(points, ms, now, config) {
        lastFrame = now;
        const events = Activity.frame(detector, points, ms, now, config.threshold, config.hold);
        if (statistics)
            statistics.observe(points, ms, now, config.threshold, events);
        consume(events, now);
    }
    function consume(events, now) {
        if (disabled || !ready)
            return;
        for (const e of events) {
            if (e.reason === "start" && notices)
                notice("", e.hz, e.source);
            if (e.reason !== "start" && e.reason !== "active") {
                rows = [Activity.snapshot(e)].concat(rows.slice(0, 999));
                dirty = true;
            }
            if (rules.length)
                executed(Rules.evaluate(engine, rules, e, now, rules.some(r => r.bookmarks) && favorite(e.hz)));
        }
    }
    function end(reason) {
        lastFrame = 0;
        if (statistics)
            statistics.reset();
        consume(Activity.finish(detector, reason), Date.now());
    }
    function shutdown() {
        end("stop");
        flush();
    }
    function point(hz, db, c, origin) {
        const band = library.data.bands.find(b => hz >= b.low && hz <= b.high);
        return {
            source: origin,
            device: origin === "demo" ? "demo" : device.slice(0, 128),
            channel: c ? c.id : 0,
            mode: c ? c.mode : "",
            band: band ? band.name : "",
            hz: hz,
            db: db
        };
    }
    function watch() {
        if (parallel) {
            end("stop");
            parallel = false;
            grid = null;
            return;
        }
        if (disabled || !ready || !scanner.receiving || !scanner.bank.channels.length) {
            error = "offline";
            return;
        }
        if (scanner.placement) {
            error = "band";
            return;
        }
        end("stop");
        grid = {
            center: scanner.center,
            rate: scanner.rate,
            device: device,
            channels: scanner.bank.channels
        };
        parallel = true;
        error = "";
    }
    function checkGrid() {
        if (parallel && (!scanner.receiving || scanner.center !== grid.center || scanner.rate !== grid.rate || device !== grid.device || scanner.bank.channels !== grid.channels)) {
            end("grid");
            parallel = false;
            grid = null;
            error = "grid";
        }
    }
    onDeviceChanged: checkGrid()
    function fft(data, us, center, rate) {
        if (disabled || !parallel)
            return;
        if (center !== grid.center || rate !== grid.rate) {
            end("grid");
            parallel = false;
            grid = null;
            error = "grid";
            return;
        }
        const now = Date.now();
        const points = grid.channels.map(c => point(c.hz, Scan.level(data, c.hz, center, rate), c, "fft"));
        observe(points, us / 1000, now, scanner.config);
    }
    readonly property Connections listener: Connections {
        target: journal.scanner
        enabled: journal.ready && !journal.disabled
        function onSampled(hz, level, ms) {
            if (journal.parallel)
                return;
            const m = journal.scanner;
            const c = m.run.plan.config;
            const channel = c.kind === "channels" ? m.bank.channels.find(v => v.hz === hz) : null;
            const now = Date.now();
            journal.observe([journal.point(hz, level, channel, c.source)], ms, now, c);
        }
        function onInterrupted(reason) {
            if (!journal.parallel)
                journal.end(reason);
        }
        function onReceivingChanged() {
            journal.checkGrid();
        }
        function onCenterChanged() {
            journal.checkGrid();
        }
        function onRateChanged() {
            journal.checkGrid();
        }
        function onBankChanged() {
            journal.checkGrid();
        }
    }
    readonly property Timer timer: Timer {
        running: journal.ready && !journal.disabled
        interval: 500
        repeat: true
        onTriggered: {
            if (journal.lastFrame && Date.now() - journal.lastFrame > 2000)
                journal.end("gap");
            if (journal.rules.length)
                journal.executed(Rules.tick(journal.engine, journal.rules, Date.now()));
            if (journal.dirty && !writer.running)
                writer.start();
        }
    }
    readonly property Timer writer: Timer {
        id: writer
        interval: 3000
        onTriggered: journal.flush()
    }
}
