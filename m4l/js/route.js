// route.js — READ-ONLY view of this track's MIDI From / MIDI To (port and channel), for the status strip and the
// duplicate-output guard. Never writes routing: the user's MIDI setup stays exactly as they made it.
autowatch = 0;
inlets = 1;
outlets = 1;

var trackApi = null;
var observers = [];   // kept referenced, or the garbage collector silently ends the observation
var PROPS = ["output_routing_type", "output_routing_channel", "input_routing_type"];

/** Display name out of whatever LiveAPI returns for a routing property ("" when none). */
function routeName(raw) {
    var match = /"display_name"\s*:\s*"([^"]*)"/.exec([].concat(raw).join(" "));
    return match ? match[1] : "";
}

function report() {
    if (!trackApi) return;
    outlet(0, "midito", routeName(trackApi.get("output_routing_type")) || "No Output",
        routeName(trackApi.get("output_routing_channel")) || "");
    outlet(0, "midifrom", routeName(trackApi.get("input_routing_type")) || "No Input");
}

/** live.thisdevice: the Live API is ready. One observer per property, all reporting the same snapshot. */
function bang() {
    trackApi = new LiveAPI(null, "this_device canonical_parent");
    for (var i = 0; i < PROPS.length; i++) {
        var obs = new LiveAPI(report, "this_device canonical_parent");
        obs.property = PROPS[i];
        observers.push(obs);
    }
    report();
}

if (typeof module !== "undefined") module.exports = { routeName: routeName };
