// Minimal assertion helper shared by the node test files: prints each failure, and one summary line per file.
var failures = 0, passes = 0;

function eq(actual, expected, label) {
    var a = JSON.stringify(actual), e = JSON.stringify(expected);
    if (a === e) { passes++; return true; }
    failures++;
    console.log("FAIL " + label + "\n  expected " + e + "\n  actual   " + a);
    return false;
}

function summary(name) {
    if (failures) { console.log(name + ": " + failures + " FAILED, " + passes + " passed"); process.exitCode = 1; }
    else console.log(name + ": ALL PASS (" + passes + ")");
}

module.exports = { eq: eq, summary: summary };
