import QtQuick
import "Tuning.js" as Tuning
import "Personalization.js" as Profiles

QtObject {
    id: prefs
    required property var original
    required property bool disabled
    required property var host
    readonly property bool supported: original === undefined || Profiles.valid(original, Tuning.validTuning)
    property var document: supported && original !== undefined ? original : Profiles.defaults(Tuning.initial)
    readonly property var stored: supported ? document : original
    readonly property var keys: Profiles.shortcuts(document.keys).value
    readonly property var tuning: document.tuning

    function commit(next) {
        if (disabled)
            return "disabled";
        if (!supported)
            return "version";
        if (!Profiles.valid(next, Tuning.validTuning))
            return "input";
        if (!host.save(null,next))
            return "write";
        document = next;
        return "";
    }
    function assignKeys(map) {
        const result = Profiles.shortcuts(map);
        if (result.error)
            return result.error;
        return commit(Object.assign({}, document, {
            keys: result.value
        }));
    }
    function configure(t) {
        return commit(Object.assign({}, document, {
            tuning: t
        }));
    }
    function edit(group, name, row, replace) {
        const update = Profiles.edit(document, group, name, row, replace);
        return update.error || commit(update.value);
    }
}
