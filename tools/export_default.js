// Writes shared/presets/Default.avobop.json from core.defaultPreset(), the preset both apps start from.
// Usage: node tools/export_default.js   (tests/test_core.js fails when the file is out of date)
var fs = require("fs");
var path = require("path");
var core = require("../m4l/js/core.js");

fs.writeFileSync(path.join(__dirname, "..", "shared", "presets", "Default.avobop.json"),
    JSON.stringify(core.defaultPreset(), null, 1) + "\n");
