// Max's classic [js] engine is ES5: fails on arrows, let/const, template strings or classes in m4l/js/*.js.
// Comments, strings and regex literals are blanked first so prose cannot trip it.
var fs = require("fs");
var path = require("path");

var DIR = path.join(__dirname, "..", "m4l", "js");
var ES6 = [[/=>/, "arrow function"], [/\b(let|const)\s/, "let/const"], [/`/, "template string"], [/\bclass\s+\w/, "class"]];
var failed = 0;

function blank(src) {
    return src.replace(/\/\*[\s\S]*?\*\//g, " ")
        .replace(/"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'/g, "\"\"")
        .replace(/\/\/.*$/gm, "")
        .replace(/([=(,:!&|?]\s*)\/(?:\\.|[^\/\\\n])+\/[gimy]*/g, "$1/x/");
}

fs.readdirSync(DIR).filter(function (f) { return /\.js$/.test(f); }).forEach(function (f) {
    blank(fs.readFileSync(path.join(DIR, f), "utf8")).split("\n").forEach(function (line, i) {
        ES6.forEach(function (rule) {
            if (rule[0].test(line)) { failed++; console.log("FAIL " + f + ":" + (i + 1) + " " + rule[1] + ": " + line.trim()); }
        });
    });
});
console.log(failed ? "es5: " + failed + " FAILED" : "es5: ALL PASS");
process.exitCode = failed ? 1 : 0;
