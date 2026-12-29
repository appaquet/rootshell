//
//  HerdrCoreRepositoryProbe.swift
//  rootshell
//
//  Copyright (c) 2026 Kit Knox / Rootshell LLC
//

import Foundation

/// Batches visible space folders per machine. Unlike ProjectProbeCommand,
/// this needs Git's shared directory, not a branch, and runs via machine.exec.
nonisolated struct HerdrCoreRepositoryProbe {
    struct Request {
        let id = UUID()
        let route: HerdrCore.MachineRoute?
        let paths: [String]
    }

    struct Repository {
        let common: String
        let linked: Bool
    }

    private enum Lookup {
        case pending(UUID)
        case repository(Repository)
        case outside
    }

    private var routes: [String: HerdrCore.MachineRoute] = [:]
    private var batches: [String?: [String: Lookup]] = [:]

    /// An alias may already refer to a different computer. Keep local
    /// lookups, but retire remote results and queued commands immediately.
    mutating func invalidateMachines() {
        routes.removeAll()
        batches = batches.filter { $0.key == nil }
    }

    mutating func confirmMachines(_ machines: [String: HerdrCore.Machine], stale: Bool = false) {
        invalidateMachines()
        guard !stale else { return }
        routes = machines.compactMapValues { machine in
            guard machine.isConnected, machine.temporary != true, let id = machine.id, !id.isEmpty else { return nil }
            return .init(name: machine.name, id: id)
        }
    }

    mutating func clearLookups() {
        batches.removeAll()
    }

    /// A task may start after discovery or a setting change retired its batch.
    func canDispatch(_ request: Request) -> Bool {
        if let route = request.route, routes[route.name] != route { return false }
        guard let batch = batches[request.route?.name] else { return false }
        return request.paths.allSatisfy { path in
            if case .pending(request.id) = batch[path] { return true }
            return false
        }
    }

    func repository(for space: HerdrCoreOutline.Space) -> Repository? {
        guard case .repository(let repo) = batches[space.machine]?[space.checkout] else { return nil }
        return repo
    }

    /// Only a fresh change retries a failed lookup. A hidden machine may
    /// still have open tabs, so the presence of a space isn't permission.
    mutating func requests(for outline: HerdrCoreOutline, includeMachines: Bool) -> [Request] {
        var folders: [String?: Set<String>] = [:]
        for space in outline.spaces where space.checkout.hasPrefix("/") && !space.checkout.utf8.contains(0) {
            if let name = space.machine {
                guard includeMachines, routes[name] != nil else { continue }
            }
            folders[space.machine, default: []].insert(space.checkout)
        }

        batches = batches.filter { folders[$0.key] != nil }
        var requests: [Request] = []
        for (machine, paths) in folders {
            var batch = (batches[machine] ?? [:]).filter { paths.contains($0.key) }
            let missing = paths.subtracting(batch.keys)
            if !missing.isEmpty {
                let request = Request(route: machine.flatMap { routes[$0] }, paths: missing.sorted())
                for path in missing { batch[path] = .pending(request.id) }
                requests.append(request)
            }
            batches[machine] = batch
        }
        return requests
    }

    /// Reject stale replies after a reconnect, visibility change or machine
    /// replacement. Missing answers stay eligible for the next refresh.
    mutating func receive(_ output: Data?, for request: Request) {
        guard var batch = batches[request.route?.name] else { return }
        let fields = output?.split(separator: 0, omittingEmptySubsequences: false)
        for (index, path) in request.paths.enumerated() {
            guard case .pending(request.id) = batch[path] else { continue }
            batch[path] = nil
            guard let fields, fields.count == request.paths.count * 3 + 1, fields.last?.isEmpty == true else { continue }
            let i = index * 3
            switch String(decoding: fields[i], as: UTF8.self) {
            case "repo":
                guard let top = String(data: fields[i + 1], encoding: .utf8), top.hasPrefix("/"),
                      let common = String(data: fields[i + 2], encoding: .utf8), common.hasPrefix("/") else { continue }
                // Match Herdr: a separate Git directory also looks linked, so
                // such a main checkout cannot act as a worktree parent.
                batch[path] = .repository(Repository(common: common, linked: common != "\(top)/.git"))
            case "none":
                batch[path] = .outside
            default: break
            }
        }
        batches[request.route?.name] = batch
    }

    /// Paths are positional arguments, never shell code. Resolve relative
    /// common directories with pwd -P for Git before 2.31.
    static func argv(paths: [String]) -> [String] {
        ["sh", "-c", script, "sh"] + paths
    }

    private static let script = """
        export LC_ALL=C CDPATH=''
        for d do
          (
            cd -P "$d" 2>/dev/null || exit 1
            if top=$(git rev-parse --show-toplevel 2>&1); then
              common=$(git rev-parse --git-common-dir 2>/dev/null) || exit 1
              [ -n "$common" ] && cd -P "$common" 2>/dev/null || exit 1
              printf 'repo\\0%s\\0%s\\0' "$top" "$(pwd -P)"
            else
              case $top in
                *'not a git repository'*) printf 'none\\0\\0\\0' ;;
                *) exit 1 ;;
              esac
            fi
          ) || printf 'failed\\0\\0\\0'
        done
        """
}
