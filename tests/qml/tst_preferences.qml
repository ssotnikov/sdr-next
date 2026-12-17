import QtQuick
import QtTest
import "../../app" as App

TestCase {
    id: suite
    name: "PreferenceStore"
    property bool writable: true
    property int writes: 0
    function save(choice, data) {
        ++writes;
        return writable;
    }
    Component {
        id: fixture
        App.PreferenceStore {
            host: suite
            original: undefined
            disabled: false
        }
    }
    function init() {
        writes = 0;
        writable = true;
    }
    QtObject {
        id: viewport
        property real position: .5
        property real span: .25
        property bool paused: false
    }
    Component {
        id: session
        App.TuningSession {
            disabled: false
            status: ({
                    running: true,
                    centerHz: 14192000,
                    rate: 192000,
                    halfWidthHz: 9000
                })
            source: ({
                    minHz: 100000,
                    maxHz: 30000000
                })
            view: viewport
            settings: ({
                    mode: "LOCK",
                    delta: 0,
                    shape: "OFF",
                    near: 300,
                    far: 2900,
                    tint: "",
                    alpha: 18
                })
        }
    }
    function test_session() {
        const s = createTemporaryObject(session, this);
        compare(s.propose(14280000, 100), null);
        compare(s.error, "lock");
        compare(s.propose(14192521, 100).offset, 500);
        compare(s.validateStart({
            centerMHz: 14.2,
            offsetKHz: 0,
            rate: 192000,
            mode: "AM"
        }), "lock");
        s.settings = Object.assign({}, s.settings, {
            mode: "FOLLOW"
        });
        const next = s.propose(14280000, 100);
        compare(next.center, 14280000);
        compare(next.offset, 0);
        s.align(20000);
        verify(viewport.position > .5);
        s.disabled = true;
        compare(s.propose(14192000, 100), null);
    }
    function test_panel_and_workspace() {
        const c = Qt.createComponent("../../app/Main.qml");
        compare(c.status, Component.Ready, c.errorString());
        const win = c.createObject(null);
        verify(win !== null);
        try {
            const panel = findChild(win, "tuningPanel");
            const spectrum = findChild(win, "spectrum");
            const toggle = findChild(win, "rxSpaceShortcut");
            const layout = win.captureProfile("workspace");
            verify(panel !== null);
            panel.open();
            tryCompare(panel, "visible", true);
            compare(toggle.enabled, false);
            panel.close();
            tryCompare(panel, "visible", false);
            win.panelRight = !layout.right;
            spectrum.span = .125;
            compare(win.restoreProfile("workspace", layout), "");
            compare(win.panelRight, layout.right);
            compare(spectrum.span, layout.span);
            compare(win.restoreProfile("device", {
                sourceId: "missing-profile-test"
            }), "device");
        } finally {
            win.destroy();
        }
    }
    function test_unknown_version() {
        const original = {
            version: 99,
            future: true
        };
        const store = createTemporaryObject(fixture, this, {
            original: original
        });
        verify(!store.supported);
        compare(store.stored.version, 99);
        compare(store.configure(store.tuning), "version");
        compare(writes, 0);
    }
    function test_atomic_and_disabled() {
        const store = createTemporaryObject(fixture, this);
        const candidate = Object.assign({}, store.tuning, {
            mode: "FOLLOW"
        });
        writable = false;
        compare(store.configure(candidate), "write");
        compare(store.tuning.mode, "FREE");
        writable = true;
        compare(store.configure(candidate), "");
        compare(store.tuning.mode, "FOLLOW");
        store.disabled = true;
        compare(store.configure(candidate), "disabled");
        compare(writes, 2);
    }
    function test_conflicting_keys() {
        const store = createTemporaryObject(fixture, this);
        compare(store.assignKeys(Object.assign({}, store.keys, {
            panel: "Ctrl+O"
        })), "conflict");
        compare(writes, 0);
        compare(store.assignKeys(Object.assign({}, store.keys, {
            panel: "F8"
        })), "");
        compare(store.keys.panel, "F8");
    }
}
