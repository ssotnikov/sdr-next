import QtQuick
import QtTest
import "../../app" as App
import "../../app/ScanLogic.js" as Scan

TestCase {
    id: suite
    name: "ChannelMonitor"
    property bool writable: true
    property var written: null
    function save(choice, prefs, data) {
        if (writable)
            written = data;
        return writable;
    }
    Component {
        id: fixture
        App.ChannelMonitor {
            host: suite
            original: undefined
            disabled: false
            library: ({
                    data: {
                        entries: [
                            {
                                kind: "bookmark",
                                hz: 14192000
                            }
                        ]
                    }
                })
            status: ({
                    running: true,
                    centerHz: 14192000,
                    rate: 192000
                })
        }
    }
    function init() {
        written = null;
        writable = true;
    }
    function test_persistence() {
        const m = createTemporaryObject(fixture, this);
        compare(m.edit(0, {
            hz: 14192000,
            mode: "AM",
            width: 12000
        }), "");
        compare(m.edit(0, {
            hz: 14282000,
            mode: "AM",
            width: 12000
        }), "band");
        compare(m.bank.channels.length, 1);
        writable = false;
        compare(m.edit(1, {
            mute: true
        }), "write");
        compare(m.bank.channels[0].mute, false);
        const restored = createTemporaryObject(fixture, this, {
            original: written
        });
        compare(restored.selected.hz, 14192000);
        compare(restored.run, null);
    }
    function test_scan() {
        const m = createTemporaryObject(fixture, this);
        const settings = Object.assign(Scan.defaults(), {
            kind: "bookmarks",
            source: "fft"
        });
        compare(m.begin(settings), "");
        const frame = Array(2048).fill(-100);
        frame[1024] = -45;
        m.observe(frame, 1000000, 14192000, 192000);
        compare(m.run.phase, "signal");
        m.status = {
            running: true,
            centerHz: 14193000,
            rate: 192000
        };
        tryCompare(m, "run", null);
        compare(m.error, "grid");
    }
    function test_unknownVersion() {
        const original = {
            version: 2,
            extra: "keep"
        };
        const m = createTemporaryObject(fixture, this, {
            original: original
        });
        verify(!m.supported);
        compare(m.stored.extra, "keep");
        compare(m.begin(Object.assign(Scan.defaults(), {
            kind: "range"
        })), "disabled");
        compare(written, null);
    }
    function test_blocked() {
        const m = createTemporaryObject(fixture, this, {
            disabled: true
        });
        compare(m.begin(Scan.defaults()), "disabled");
        compare(m.edit(0, {
            hz: 14192000,
            mode: "AM",
            width: 12000
        }), "disabled");
        compare(written, null);
    }
}
