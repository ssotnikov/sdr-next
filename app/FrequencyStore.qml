import QtQuick
import "FrequencyLibrary.js" as Library

QtObject {
    id: store
    required property var backend
    required property bool disabled
    property var data: Library.empty()
    property string error: ""
    property bool writable: false
    property double confirmed: 0
    property var pending: null
    function load() {
        writable = false;
        if (disabled)
            return;
        try {
            const result = backend.readFrequencies("");
            if (result.error)
                throw new Error(result.error);
            data = result.missing ? Library.empty() : Library.validate(JSON.parse(result.json));
            confirmed = 0;
            writable = true;
            error = "";
        } catch (e) {
            error = String(e);
        }
    }
    function commit(next) {
        if (disabled || !writable)
            return false;
        const failure = backend.writeFrequencies("", JSON.stringify(Library.validate(next)));
        if (failure) {
            error = failure;
            return false;
        }
        data = next;
        error = "";
        return true;
    }
    function change(key, id, item) {
        try {
            return commit(Library.edit(data, key, id, item));
        } catch (e) {
            error = String(e);
            return false;
        }
    }
    function inspect(url) {
        pending = null;
        if (disabled || !writable)
            return;
        try {
            const result = backend.readFrequencies(url);
            if (result.error)
                throw new Error(result.error);
            pending = Library.imported(data, result.json);
            error = "";
        } catch (e) {
            error = String(e);
        }
    }
    function acceptImport() {
        if (pending && commit(Object.assign({}, pending, {
            history: data.history
        })))
            pending = null;
    }
    function exportTo(url) {
        if (!disabled && writable && String(url))
            error = backend.writeFrequencies(url, Library.exchange(data));
    }
    function record(status) {
        if (disabled || !writable || !status.running)
            return;
        const hz = Math.round(Number(status.centerHz) + Number(status.offsetHz));
        if (!Library.validHz(hz) || hz === confirmed)
            return;
        const next = Library.confirmHz(data, hz, Date.now());
        // Suppress repeated writes from the status timer, including persistent I/O errors.
        confirmed = hz;
        if (next !== data)
            commit(next);
    }
    Component.onCompleted: load()
    readonly property Connections listener: Connections {
        target: store.backend
        enabled: store.writable && !store.disabled
        function onChanged() {
            store.record(store.backend.status);
        }
    }
}
