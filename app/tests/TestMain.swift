import Foundation

/// Test entry: `avobop-tests <repo root>`. Exit status 1 when any check fails.
@main
enum TestMain {
    static func main() {
        let args = CommandLine.arguments
        let repo = URL(fileURLWithPath: args.count > 1 ? args[1] : FileManager.default.currentDirectoryPath)
        let suites: [(String, (Check) throws -> Void)] = [
            ("fixtures", { check in try FixtureTests.run(check, repo: repo, catalog: try catalog(repo)) }),
            ("validation", { check in try ValidationTests.run(check, repo: repo, catalog: try catalog(repo)) }),
            ("boppad", { check in try PadTests.run(check, repo: repo) }),
            ("pad match", { check in PadTests.runMatch(check, catalog: try catalog(repo)) }),
            ("native profile", { check in NativeProfileTests.run(check) }),
            ("conditioning", { check in ConditioningTests.run(check) }),
            ("gestures", { check in GestureTests.run(check) }),
            ("rows", { check in try RowTests.run(check, catalog: try catalog(repo)) }),
            ("devices", { check in try DeviceTests.run(check, catalog: try catalog(repo)) }),
            ("library", { check in try LibraryTests.run(check, repo: repo, catalog: try catalog(repo)) }),
            ("link", { check in LinkTests.run(check) }),
            ("roll", { check in RollTests.run(check, catalog: try catalog(repo)) }),
            ("trigger", { check in try TriggerTests.run(check, catalog: try catalog(repo)) }),
            ("sound check", { check in SoundCheckTests.run(check) }),
        ]
        var failed = false
        for (name, run) in suites {
            let check = Check()
            do { try run(check) } catch { print("FAIL \(name): \(error)"); failed = true }
            check.summary(name)
            failed = failed || check.failed > 0
        }
        exit(failed ? 1 : 0)
    }

    private static func catalog(_ repo: URL) throws -> ParamCatalog {
        try ParamCatalog.load(from: repo.appendingPathComponent("shared/params"))
    }
}
