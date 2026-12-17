import QtQuick
import QtTest
import SDR.Native 1.0
import "../../app" as App

TestCase {
    name: "DisplayLibrary"
    when: windowShown
    Component {
        id: fixture
        SpectrumView {
            width: 800
            height: 424
            display: ({
                    active: true,
                    automatic: true,
                    low: -116,
                    high: -66,
                    speed: 25
                })
        }
    }
    function test_auto_and_lock() {
        const view = createTemporaryObject(fixture, this);
        verify(view !== null);
        const data = Array(2048).fill(-110);
        data.fill(-54, 1900);
        view.present(data, 1000000, 14192000, 192000);
        compare(view.effectiveLow, -116);
        compare(view.effectiveHigh, -66);
        view.display = Object.assign({}, view.display, {
            autoBoth: true
        });
        compare(view.effectiveHigh, -54);
        view.display = Object.assign({}, view.display, {
            lockedFloor: view.noiseFloor,
            lockedTop: view.noiseTop,
            shift: 18
        });
        view.present(Array(2048).fill(-82), 3000000, 14192000, 192000);
        compare(view.effectiveLow, -116);
        compare(view.effectiveHigh, -54);
        verify(view.noiseFloor > -110);
        view.display = Object.assign({}, view.display, {
            automatic: false,
            high: -72
        });
        compare(view.effectiveHigh, -72);
        compare(data[0], -110);
    }
    function test_water_window_and_pause() {
        const view = createTemporaryObject(fixture, this);
        view.span = .5;
        view.present(Array(2048).fill(-100), 1000000, 7134000, 192000);
        view.paused = true;
        view.display = Object.assign({}, view.display, {
            independent: true,
            waterSpan: .125,
            waterPosition: .7
        });
        view.present(Array(2048).fill(-70), 2000000, 7134000, 192000);
        compare(view.noiseFloor, -100);
        compare(view.span, .5);
        compare(view.position, .5);
        compare(view.display.waterSpan, .125);
    }
    QtObject {
        id: fake
        property var status: ({
                running: false
            })
        property string content: ""
        property bool fail: false
        signal changed
        function readFrequencies(url) {
            return content ? {
                json: content
            } : {
                missing: true
            };
        }
        function writeFrequencies(url, json) {
            if (fail)
                return "write failed";
            content = json;
            return "";
        }
    }
    Component {
        id: library
        App.FrequencyStore {
            backend: fake
            disabled: false
        }
    }
    function test_atomic_failure() {
        fake.content = "";
        fake.fail = false;
        const store = createTemporaryObject(library, this);
        verify(store.writable);
        verify(store.change("bands", "", {
            id: "b",
            name: "B",
            low: 100,
            high: 200
        }));
        const previous = fake.content;
        fake.fail = true;
        verify(!store.change("bands", "b", null));
        compare(store.data.bands.length, 1);
        compare(fake.content, previous);
        fake.content = "{";
        store.load();
        verify(!store.writable);
        compare(store.data.bands.length, 1);
        fake.fail = false;
        verify(!store.change("bands", "b", null));
        compare(fake.content, "{");
    }
}
