// Run with scripts/tests/test_herdr_core_worktrees.sh on macOS.
#if os(macOS)
import Foundation

@main
struct HerdrCoreRepositoryProbeTests {
    static func main() throws {
        let temporary = FileManager.default.temporaryDirectory
        guard let physical = realpath(temporary.path, nil) else { throw CocoaError(.fileReadUnknown) }
        defer { free(physical) }
        let root = URL(fileURLWithPath: String(cString: physical))
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let main = root.appendingPathComponent("main tree")
        let linked = root.appendingPathComponent("linked 'tree'")
        let common = main.appendingPathComponent(".git")
        for folder in [common, linked] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        // Old git echoes unsupported flags and succeeds.
        let git = root.appendingPathComponent("git")
        try """
            #!/bin/sh
            case "$*" in
              *--path-format*) echo --path-format=absolute ;;
              *--show-toplevel*) pwd -P ;;
              *--git-common-dir*) echo '../main tree/.git' ;;
              *) exit 1 ;;
            esac
            """.write(to: git, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: git.path)

        var topology = HerdrCoreTopology()
        topology.documents[nil] = .init()
        var store = HerdrCoreTerminalStore()
        let terms = try [linked, main].enumerated().map { index, url in
            let json = #"{"address":"t\#(index)","labels":{"herdr.space":"s\#(index)"},"argv":[],"cwd":"","state":"live","created_ms":0,"screen":"exact","cols":80,"rows":24}"#
            var terminal = try HerdrCore.decoder.decode(HerdrCore.Terminal.self, from: Data(json.utf8))
            terminal.cwd = url.path
            return terminal
        }
        store.reset(seq: 1, terminals: terms)
        var outline = topology.outline(rows: store.rows(includeFinished: false))
        var probe = HerdrCoreRepositoryProbe()
        let requests = probe.requests(for: outline, includeMachines: false)
        precondition(requests.count == 1 && requests[0].paths == [linked.path, main.path])

        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = Array(HerdrCoreRepositoryProbe.argv(paths: requests[0].paths).dropFirst())
        process.environment = ["PATH": root.path]
        process.standardOutput = output
        try process.run()
        let result = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
        precondition(String(decoding: result, as: UTF8.self) ==
                     "repo\0\(linked.path)\0\(common.path)\0repo\0\(main.path)\0\(common.path)\0")

        probe.receive(result, for: requests[0])
        outline.nestWorktrees(using: probe)
        precondition(outline.liveAddresses == ["t1", "t0"])
        precondition(outline.spaces.map(\.parent) == [nil, "s1"])
        print("Git before 2.31: linked checkout nested under its main checkout")
    }
}
#endif
