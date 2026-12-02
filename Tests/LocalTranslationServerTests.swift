import Darwin
import Foundation
import XCTest
@testable import GlossPop

@MainActor
final class LocalTranslationServerTests: XCTestCase {
    func testCommandUsesLoopbackPrivateKeyOneSlotAndOptionalWebUIFlag() {
        let settings = configuration(in: FileManager.default.temporaryDirectory)
        let key = settings.model.deletingLastPathComponent().appendingPathComponent("key file")
        let base = [
            "-m", settings.model.path, "--host", "127.0.0.1", "--port", "49152", "--api-key-file", key.path,
            "--alias", "translation", "--sleep-idle-seconds", "600", "-ngl", "99", "-c", "8192",
            "-np", "1", "--log-disable",
        ]
        for (help, flag) in [
            ("--ui, --no-ui, --no-webui  disable", "--no-webui"),
            ("--webui, --no-ui  disable", "--no-ui"),
            ("--no-webui-config NAME", nil),
        ] as [(String, String?)] {
            let actual = LocalServerCommand.webUIFlag(in: help)
            XCTAssertEqual(actual, flag)
            let command = LocalServerCommand(
                configuration: settings, port: 49152, keyFile: key, modelID: "translation", webUIFlag: actual
            )
            XCTAssertEqual(command.arguments, base + [flag].compactMap { $0 })
        }
    }

    func testPrivateKeyAndPIDRoundTripAndAreRemoved() throws {
        let directory = temporaryDirectory()
        let files = PrivateLocalServerFiles(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertNil(try files.readRecord())
        try files.prepare()
        try files.writeKey("test-key")
        XCTAssertEqual(try String(contentsOf: files.keyURL, encoding: .utf8), "test-key\n")
        let mode = try FileManager.default.attributesOfItem(atPath: files.keyURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertThrowsError(try files.writeKey("replacement"))
        XCTAssertEqual(try String(contentsOf: files.keyURL, encoding: .utf8), "test-key\n")

        let record = LocalServerRecord(
            identity: identity(settings: configuration(in: directory)), keyPath: files.keyURL.path
        )
        try files.writeRecord(record)
        XCTAssertEqual(try files.readRecord(), record)
        try files.removeArtifacts()
        XCTAssertNil(try files.readRecord())
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.keyURL.path))
    }

    func testStaleCleanupOnlySignalsTheRecordedExecutableAndKeyArgument() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = PrivateLocalServerFiles(directory: directory)
        let settings = configuration(in: directory)
        let recorded = identity(settings: settings)
        let reusedPID = identity(settings: settings, startedSeconds: 2)
        let differentExecutable = LocalServerProcessIdentity(
            pid: recorded.pid, startedSeconds: recorded.startedSeconds, startedMicroseconds: recorded.startedMicroseconds,
            executablePath: settings.model.path
        )
        let arguments = ["llama-server", "--api-key-file", files.keyURL.path]
        for (running, argv, expected) in [
            (recorded, ["llama-server", "--api-key-file", files.keyURL.path + "-other"], []),
            (recorded, ["llama-server", "--model", files.keyURL.path], []),
            (differentExecutable, arguments, []),
            (reusedPID, arguments, []),
            (recorded, arguments, [recorded.pid]),
        ] as [(LocalServerProcessIdentity, [String], [Int32])] {
            try files.prepare()
            try files.writeKey("test-key")
            try files.writeRecord(LocalServerRecord(identity: recorded, keyPath: files.keyURL.path))
            let processes = StubLocalProcesses()
            processes.staleIdentity = running
            processes.staleArguments = argv
            try LocalTranslationServer.cleanUpStaleServer(processes: processes, files: files)
            XCTAssertEqual(processes.stopped, expected)
            XCTAssertNil(try files.readRecord())
            XCTAssertFalse(FileManager.default.fileExists(atPath: files.keyURL.path))
        }
    }

    func testUnreadableArgumentsLeaveTheRunningProcessAndItsRecordAlone() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = PrivateLocalServerFiles(directory: directory)
        let record = LocalServerRecord(
            identity: identity(settings: configuration(in: directory)), keyPath: files.keyURL.path
        )
        try files.prepare()
        try files.writeKey("test-key")
        try files.writeRecord(record)
        let processes = StubLocalProcesses()
        processes.staleIdentity = record.identity
        XCTAssertThrowsError(try LocalTranslationServer.cleanUpStaleServer(processes: processes, files: files))
        XCTAssertTrue(processes.stopped.isEmpty)
        XCTAssertEqual(try files.readRecord(), record)
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.keyURL.path))
    }

    func testStaleCleanupKeepsTheRecordWhenTheProcessStillExistsAfterTheSignal() throws {
        let directory = FileManager.default.temporaryDirectory
        let files = StubLocalServerFiles(keyURL: directory.appendingPathComponent("api-key"))
        let recorded = identity(settings: configuration(in: directory))
        let record = LocalServerRecord(identity: recorded, keyPath: files.keyURL.path)
        try files.writeKey("test-key")
        try files.writeRecord(record)
        let processes = StubLocalProcesses()
        processes.staleIdentity = recorded
        processes.staleArguments = ["llama-server", "--api-key-file", files.keyURL.path]
        processes.failToStopStale = true
        XCTAssertThrowsError(try LocalTranslationServer.cleanUpStaleServer(processes: processes, files: files))
        XCTAssertEqual(processes.stopped, [recorded.pid])
        XCTAssertEqual(files.record, record)
        XCTAssertEqual(files.key, "test-key")
    }

    func testDarwinArgumentDecodingStopsAtArgcAndKeepsSpacesAndEmptyArguments() {
        let argc: Int32 = 4
        let payload = "llama-server\0\0llama-server\0\0--api-key-file\0private folder/api-key\0ENVIRONMENT=ignored\0"
        let bytes = withUnsafeBytes(of: argc) { Array($0) } + Array(payload.utf8)
        XCTAssertEqual(
            DarwinLocalServerProcesses.decodeArguments(bytes[...]),
            ["llama-server", "", "--api-key-file", "private folder/api-key"]
        )
        XCTAssertNil(DarwinLocalServerProcesses.decodeArguments(bytes.prefix(10)))
    }

    func testReadinessPollsUntilHealthyAndReusesTheExistingChild() async throws {
        try await withTestDeadline { [self] in
            let directory = temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let clock = ManualLocalClock()
            let processes = StubLocalProcesses()
            let checks = SequencedReadiness()
            let server = makeServer(
                directory: directory, clock: clock, processes: processes,
                http: StubLocalTranslationHTTP(readiness: { _ in await checks.next() })
            )
            defer { server.stop() }
            let settings = configuration(in: directory)
            XCTAssertTrue(processes.launches.isEmpty)
            let start = clock.now
            let deadline = start.advanced(by: .seconds(10))
            let startup = Task { try await server.connection(for: settings, deadline: deadline) }
            for milliseconds in [100, 200] {
                let poll = start.advanced(by: .milliseconds(milliseconds))
                try await clock.waitForSleep(until: poll)
                clock.advance(to: poll)
            }
            let first = try await startup.value
            let second = try await server.connection(for: settings, deadline: deadline)
            XCTAssertEqual(first, second)
            XCTAssertEqual(first.port, 49152)
            XCTAssertEqual(first.key, "test-key")
            XCTAssertEqual(processes.launches.count, 2)
            XCTAssertEqual(processes.launches.first, ["--help"])
            XCTAssertEqual(processes.launches.last?.last, "--no-webui")
            let attempts = await checks.attempts
            XCTAssertEqual(attempts, 3)
            XCTAssertEqual(server.activeConfiguration, settings)

            let files = PrivateLocalServerFiles(directory: directory)
            XCTAssertNotNil(try files.readRecord())
            XCTAssertTrue(FileManager.default.fileExists(atPath: files.keyURL.path))
            server.stop()
            XCTAssertEqual(processes.children.last?.terminated, true)
            XCTAssertNil(server.activeConfiguration)
            XCTAssertNil(try files.readRecord())
            XCTAssertFalse(FileManager.default.fileExists(atPath: files.keyURL.path))
        }
    }

    func testConcurrentFirstRequestsShareOneStartupAndOneConnection() async throws {
        try await withTestDeadline { [self] in
            let directory = temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let clock = ManualLocalClock()
            let processes = StubLocalProcesses()
            let (requests, requested) = AsyncStream.makeStream(of: Void.self)
            let gate = LocalReadinessGate(entered: requested)
            let server = makeServer(
                directory: directory, clock: clock, processes: processes,
                http: StubLocalTranslationHTTP(readiness: { _ in await gate.wait() })
            )
            defer { server.stop() }
            let settings = configuration(in: directory)
            let deadline = clock.now.advanced(by: .seconds(10))
            let first = Task { try await server.connection(for: settings, deadline: deadline) }
            var iterator = requests.makeAsyncIterator()
            let entered = await iterator.next()
            XCTAssertNotNil(entered)
            XCTAssertEqual(processes.launches.count, 2)
            let (calls, called) = AsyncStream.makeStream(of: Void.self)
            let second = Task {
                called.yield(())
                return try await server.connection(for: settings, deadline: deadline)
            }
            var caller = calls.makeAsyncIterator()
            let joined = await caller.next()
            XCTAssertNotNil(joined)
            XCTAssertEqual(processes.launches.count, 2)
            gate.release()
            let (a, b) = try await (first.value, second.value)
            XCTAssertEqual(a, b)
            XCTAssertEqual(processes.launches.count, 2)
        }
    }

    func testReadinessDeadlineStopsAnUnhealthyChildAndRemovesItsFiles() async throws {
        try await withTestDeadline { [self] in
            let directory = temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let clock = ManualLocalClock()
            let processes = StubLocalProcesses()
            let server = makeServer(
                directory: directory, clock: clock, processes: processes,
                http: StubLocalTranslationHTTP(readiness: { _ in false })
            )
            defer { server.stop() }
            let settings = configuration(in: directory)
            let start = clock.now
            let deadline = start.advanced(by: .milliseconds(250))
            let startup = Task { try await server.connection(for: settings, deadline: deadline) }
            for milliseconds in [100, 200, 250] {
                let poll = start.advanced(by: .milliseconds(milliseconds))
                try await clock.waitForSleep(until: poll)
                clock.advance(to: poll)
            }
            do {
                _ = try await startup.value
                XCTFail("Expected the startup deadline to expire")
            } catch let reason as InstantSentenceTranslationUnavailable {
                XCTAssertEqual(reason, .localServerNotReady)
            }
            XCTAssertEqual(clock.now, deadline)
            XCTAssertEqual(processes.children.last?.terminated, true)
            XCTAssertFalse(FileManager.default.fileExists(atPath: PrivateLocalServerFiles(directory: directory).keyURL.path))
        }
    }

    func testStalledReadinessAttemptsRespectTheirOwnDeadlineAndThePhaseDeadline() async throws {
        try await withTestDeadline { [self] in
            let directory = temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let clock = ManualLocalClock()
            let processes = StubLocalProcesses()
            let (requests, requested) = AsyncStream.makeStream(of: Void.self)
            let gate = LocalReadinessGate(entered: requested)
            let server = makeServer(
                directory: directory, clock: clock, processes: processes,
                http: StubLocalTranslationHTTP(readiness: { _ in await gate.wait() })
            )
            defer { server.stop() }
            let settings = configuration(in: directory)
            let start = clock.now
            let deadline = start.advanced(by: .milliseconds(1_350))
            let startup = Task { try await server.connection(for: settings, deadline: deadline) }
            var attempts = requests.makeAsyncIterator()
            let firstAttempt = await attempts.next()
            XCTAssertNotNil(firstAttempt)
            XCTAssertEqual(server.activeConfiguration, settings)

            let firstAttemptLimit = start.advanced(by: .milliseconds(800))
            try await clock.waitForSleep(until: firstAttemptLimit)
            clock.advance(to: firstAttemptLimit)
            let retry = start.advanced(by: .milliseconds(900))
            try await clock.waitForSleep(until: retry)
            clock.advance(to: retry)
            let secondAttempt = await attempts.next()
            XCTAssertNotNil(secondAttempt)
            try await clock.waitForSleep(until: deadline)
            clock.advance(to: deadline)

            do {
                _ = try await startup.value
                XCTFail("Expected the readiness phase to expire")
            } catch let reason as InstantSentenceTranslationUnavailable {
                XCTAssertEqual(reason, .localServerNotReady)
            }
            XCTAssertNil(server.activeConfiguration)
            XCTAssertEqual(processes.children.last?.terminated, true)
            XCTAssertNil(try PrivateLocalServerFiles(directory: directory).readRecord())
        }
    }

    func testADeadChildIsReplacedOnTheNextRequest() async throws {
        try await withTestDeadline { [self] in
            let directory = temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let clock = ManualLocalClock()
            let processes = StubLocalProcesses()
            let server = makeServer(directory: directory, clock: clock, processes: processes)
            defer { server.stop() }
            let settings = configuration(in: directory)
            let deadline = clock.now.advanced(by: .seconds(10))
            let first = try await server.connection(for: settings, deadline: deadline)
            processes.children.last?.isRunning = false
            let second = try await server.connection(for: settings, deadline: deadline)
            XCTAssertNotEqual(first.modelID, second.modelID)
            XCTAssertEqual(processes.launches.count, 4)
        }
    }

    func testStoppingDuringStartupTerminatesTheChildBeforeRemovingPrivateFiles() async throws {
        try await withTestDeadline { [self] in
            let directory = FileManager.default.temporaryDirectory
            let settings = configuration(in: directory)
            let clock = ManualLocalClock()
            let processes = StubLocalProcesses()
            let files = StubLocalServerFiles(keyURL: directory.appendingPathComponent("api-key"))
            let (requests, requested) = AsyncStream.makeStream(of: Void.self)
            let gate = LocalReadinessGate(entered: requested)
            let server = LocalTranslationServer(
                processes: processes, files: files, provisioning: StubLocalProvisioning(),
                http: StubLocalTranslationHTTP(readiness: { _ in await gate.wait() }), clock: clock
            )
            defer { server.stop() }
            let deadline = clock.now.advanced(by: .seconds(10))
            let startup = Task { try await server.connection(for: settings, deadline: deadline) }
            var iterator = requests.makeAsyncIterator()
            let entered = await iterator.next()
            XCTAssertNotNil(entered)
            let child = try XCTUnwrap(processes.children.last)
            XCTAssertTrue(child.isRunning)
            XCTAssertEqual(files.key, "test-key")
            XCTAssertEqual(files.record?.identity.pid, child.pid)
            var removals = 0
            files.onRemove = {
                XCTAssertFalse(child.isRunning)
                removals += 1
            }

            server.stop()
            server.stop()
            XCTAssertTrue(child.terminated)
            XCTAssertNil(files.key)
            XCTAssertNil(files.record)
            XCTAssertEqual(removals, 1)

            do {
                _ = try await startup.value
                XCTFail("Expected startup to be cancelled")
            } catch is CancellationError {
                XCTAssertFalse(child.isRunning)
                XCTAssertNil(files.record)
                XCTAssertEqual(removals, 1)
            }
        }
    }

    func testChildThatNeverExitsReceivesTermThenKillWithABoundedWaitAfterEach() {
        let child = StubLocalProcesses.Child(pid: 42, isRunning: true)
        child.exitsOnSignal = false
        let start = ContinuousClock().now
        var now = start
        var waits: [Int] = []
        XCTAssertFalse(child.stop(now: { now }, pause: {
            waits.append(child.signals.count)
            now = now.advanced(by: .milliseconds(50))
        }))
        XCTAssertEqual(child.signals, [SIGTERM, SIGKILL])
        XCTAssertEqual(waits, [1, 1, 1, 2, 2, 2])
        XCTAssertEqual(start.duration(to: now), .milliseconds(300))
        XCTAssertTrue(child.isRunning)
    }

    func testStopRetainsTheRecordUntilTheChildIsConfirmedDead() async throws {
        try await withTestDeadline { [self] in
            let directory = FileManager.default.temporaryDirectory
            let clock = ManualLocalClock()
            let processes = StubLocalProcesses()
            let files = StubLocalServerFiles(keyURL: directory.appendingPathComponent("api-key"))
            let server = LocalTranslationServer(
                processes: processes, files: files, provisioning: StubLocalProvisioning(),
                http: StubLocalTranslationHTTP(), clock: clock
            )
            let settings = configuration(in: directory)
            _ = try await server.connection(for: settings, deadline: clock.now.advanced(by: .seconds(10)))
            let child = try XCTUnwrap(processes.children.last)
            let record = try XCTUnwrap(files.record)
            child.exitsOnSignal = false
            XCTAssertFalse(server.stop())
            XCTAssertEqual(child.signals, [SIGTERM, SIGKILL])
            XCTAssertEqual(files.record, record)
            XCTAssertEqual(files.key, "test-key")

            child.isRunning = false
            XCTAssertTrue(server.stop())
            XCTAssertNil(files.record)
            XCTAssertNil(files.key)
        }
    }

    func testProcessLaunchFailureClearsTheKeyAndReportsStartFailure() async throws {
        try await withTestDeadline { [self] in
            let directory = temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let clock = ManualLocalClock()
            let processes = StubLocalProcesses()
            processes.failServerLaunch = true
            let server = makeServer(directory: directory, clock: clock, processes: processes)
            defer { server.stop() }
            do {
                _ = try await server.connection(
                    for: configuration(in: directory), deadline: clock.now.advanced(by: .seconds(10))
                )
                XCTFail("Expected the launch to fail")
            } catch let reason as InstantSentenceTranslationUnavailable {
                XCTAssertEqual(reason, .localServerStartFailed)
            }
            let files = PrivateLocalServerFiles(directory: directory)
            XCTAssertFalse(FileManager.default.fileExists(atPath: files.keyURL.path))
            XCTAssertNil(try files.readRecord())
        }
    }

    func testStoppingResumesTheConnectionWhileTheStartupSleepIsStillPending() async throws {
        let directory = FileManager.default.temporaryDirectory
        let settings = configuration(in: directory)
        let clock = ManualLocalClock()
        clock.holdCancelledSleeps = true
        let processes = StubLocalProcesses()
        processes.keepHelpRunning = true
        let files = StubLocalServerFiles(keyURL: directory.appendingPathComponent("api-key"))
        let server = LocalTranslationServer(
            processes: processes, files: files, provisioning: StubLocalProvisioning(),
            http: StubLocalTranslationHTTP(), clock: clock
        )
        let start = clock.now
        let deadline = start.advanced(by: .seconds(10))
        let startup = Task { try await server.connection(for: settings, deadline: deadline) }
        defer {
            server.stop()
            clock.advance(to: deadline)
            startup.cancel()
        }
        try await withTestDeadline { [self] in
            try await clock.waitForSleep(until: start.advanced(by: .milliseconds(100)))
            let child = try XCTUnwrap(processes.children.last)
            XCTAssertTrue(child.isRunning)

            XCTAssertTrue(server.stop())
            try await assertCancelled(startup)

            XCTAssertTrue(clock.hasPendingSleeps)
            XCTAssertEqual(child.signals, [SIGTERM])
            XCTAssertNil(server.activeConfiguration)
            XCTAssertNil(files.key)
            XCTAssertNil(files.record)
        }
    }

    func testSeededStopsAtEveryStartupPhaseCancelWaitersAndCleanUp() async throws {
        try await withTestDeadline(timeout: 8) { [self] in
            var random = StopSchedule(state: 0x706F_7073)
            for _ in 0..<40 {
                for phase in StopPhase.allCases.shuffled(using: &random) {
                    try Task.checkCancellation()
                    try await exerciseStop(in: phase, yields: Int(random.next() % 4))
                }
            }
        }
    }

    private enum StopPhase: CaseIterable {
        case beforeFirstChild, waitingForHelp, waitingToRetry, probing, finishing, ready, failed, concurrentStops, restart
    }

    private struct StopSchedule: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            return state &* 2_685_821_657_736_338_717
        }
    }

    private func exerciseStop(in phase: StopPhase, yields: Int) async throws {
        let directory = FileManager.default.temporaryDirectory
        let settings = configuration(in: directory)
        let clock = ManualLocalClock()
        let processes = StubLocalProcesses()
        processes.keepHelpRunning = phase == .waitingForHelp
        processes.failServerLaunch = phase == .failed
        let files = StubLocalServerFiles(keyURL: directory.appendingPathComponent("api-key"))
        let (requests, requested) = AsyncStream.makeStream(of: Void.self)
        let gate = LocalReadinessGate(entered: requested)
        let server = LocalTranslationServer(
            processes: processes, files: files, provisioning: StubLocalProvisioning(),
            http: StubLocalTranslationHTTP(readiness: { _ in await gate.wait() }), clock: clock
        )
        defer { server.stop() }
        let start = clock.now
        let deadline = start.advanced(by: .seconds(10))
        if phase == .beforeFirstChild {
            clock.onNextRead = {
                XCTAssertEqual(server.activeConfiguration, settings)
                XCTAssertTrue(processes.children.isEmpty)
                XCTAssertTrue(server.stop())
            }
        }

        let startup = Task { try await server.connection(for: settings, deadline: deadline) }
        defer { startup.cancel() }
        var probes = requests.makeAsyncIterator()
        switch phase {
        case .beforeFirstChild:
            try await assertCancelled(startup)
            XCTAssertTrue(processes.children.isEmpty)
        case .waitingForHelp:
            try await clock.waitForSleep(until: start.advanced(by: .milliseconds(100)))
            XCTAssertEqual(processes.launches, [["--help"]])
            XCTAssertEqual(processes.children.last?.isRunning, true)
        case .failed:
            do {
                _ = try await startup.value
                XCTFail("Expected startup to fail")
            } catch let reason as InstantSentenceTranslationUnavailable {
                XCTAssertEqual(reason, .localServerStartFailed)
            }
            XCTAssertNil(server.activeConfiguration)
            XCTAssertNil(files.key)
        case .waitingToRetry, .probing, .finishing, .ready, .concurrentStops, .restart:
            let entered = await probes.next()
            XCTAssertNotNil(entered)
            XCTAssertEqual(server.activeConfiguration, settings)
            XCTAssertEqual(processes.children.last?.isRunning, true)
            XCTAssertEqual(files.record?.identity.pid, processes.children.last?.pid)
            if phase == .ready || phase == .finishing {
                gate.release()
                if phase == .ready {
                    _ = try await startup.value
                    XCTAssertEqual(server.activeConfiguration, settings)
                }
            } else if phase == .waitingToRetry {
                gate.release(false)
                try await clock.waitForSleep(until: start.advanced(by: .milliseconds(100)))
            }
        }

        for _ in 0..<yields { await Task.yield() }
        switch phase {
        case .concurrentStops:
            let (joining, joined) = AsyncStream.makeStream(of: Void.self)
            let secondRequest = Task {
                joined.yield(())
                return try await server.connection(for: settings, deadline: deadline)
            }
            defer { secondRequest.cancel() }
            var caller = joining.makeAsyncIterator()
            let entered = await caller.next()
            XCTAssertNotNil(entered)
            XCTAssertEqual(processes.launches.count, 2)
            let firstStop = Task { server.stop() }
            let secondStop = Task { server.stop() }
            let stoppedFirst = await firstStop.value
            let stoppedSecond = await secondStop.value
            XCTAssertTrue(stoppedFirst)
            XCTAssertTrue(stoppedSecond)
            try await assertCancelled(secondRequest)
            XCTAssertEqual(processes.children.last?.signals, [SIGTERM])
        case .restart:
            let firstChild = try XCTUnwrap(processes.children.last)
            XCTAssertTrue(server.stop())
            XCTAssertTrue(firstChild.terminated)
            XCTAssertNil(files.record)
            let nextStartup = Task { try await server.connection(for: settings, deadline: deadline) }
            defer { nextStartup.cancel() }
            let entered = await probes.next()
            XCTAssertNotNil(entered)
            let secondChild = try XCTUnwrap(processes.children.last)
            XCTAssertNotEqual(firstChild.pid, secondChild.pid)
            try await assertCancelled(startup)
            XCTAssertEqual(server.activeConfiguration, settings)
            XCTAssertTrue(secondChild.isRunning)
            XCTAssertEqual(files.record?.identity.pid, secondChild.pid)
            XCTAssertTrue(server.stop())
            try await assertCancelled(nextStartup)
            XCTAssertEqual(secondChild.signals, [SIGTERM])
        default:
            XCTAssertTrue(server.stop())
        }
        switch phase {
        case .waitingForHelp, .waitingToRetry, .probing, .concurrentStops:
            try await assertCancelled(startup)
            XCTAssertEqual(processes.children.last?.signals, [SIGTERM])
        case .finishing:
            do {
                _ = try await startup.value
            } catch is CancellationError {
            }
            XCTAssertEqual(processes.children.last?.signals, [SIGTERM])
        case .beforeFirstChild, .ready, .failed, .restart:
            break
        }
        XCTAssertNil(server.activeConfiguration)
        XCTAssertFalse(processes.children.contains(where: { $0.isRunning }))
        XCTAssertNil(files.key)
        XCTAssertNil(files.record)
    }

    private func assertCancelled(
        _ startup: Task<LocalServerConnection, Error>, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        do {
            _ = try await startup.value
            XCTFail("Expected startup to be cancelled", file: file, line: line)
        } catch is CancellationError {
        }
    }

    private enum TestDeadline: Error {
        case expired
    }

    private func withTestDeadline(
        timeout: TimeInterval = 2, name: String = #function, file: StaticString = #filePath, line: UInt = #line,
        _ operation: @escaping @MainActor () async throws -> Void
    ) async throws {
        let finished = XCTestExpectation(description: name)
        var result: Result<Void, Error>?
        // A suspended operation may ignore cancellation, so the waiter does not join its task.
        let work = Task {
            do {
                try await operation()
                result = .success(())
            } catch {
                result = .failure(error)
            }
            finished.fulfill()
        }
        defer { work.cancel() }
        let status = await XCTWaiter.fulfillment(of: [finished], timeout: timeout)
        guard status == .completed, let result else {
            XCTFail("Timed out waiting for \(name)", file: file, line: line)
            throw TestDeadline.expired
        }
        try result.get()
    }

    private func configuration(in directory: URL) -> LocalTranslationSettings.Configuration {
        .init(
            model: directory.appendingPathComponent("translation file.gguf"),
            executable: directory.appendingPathComponent("llama-server").resolvingSymlinksInPath()
        )
    }

    private func identity(
        settings: LocalTranslationSettings.Configuration, startedSeconds: UInt64 = 1
    ) -> LocalServerProcessIdentity {
        LocalServerProcessIdentity(
            pid: 123, startedSeconds: startedSeconds, startedMicroseconds: 0, executablePath: settings.executable.path
        )
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func makeServer(
        directory: URL, clock: ManualLocalClock, processes: StubLocalProcesses,
        http: StubLocalTranslationHTTP = StubLocalTranslationHTTP()
    ) -> LocalTranslationServer {
        processes.writeHelpOutput = true
        return LocalTranslationServer(
            processes: processes, files: PrivateLocalServerFiles(directory: directory),
            provisioning: StubLocalProvisioning(), http: http, clock: clock
        )
    }
}

private actor SequencedReadiness {
    private(set) var attempts = 0

    func next() -> Bool {
        attempts += 1
        return attempts == 3
    }
}

@MainActor
private final class LocalReadinessGate {
    private let entered: AsyncStream<Void>.Continuation
    private var pending: [UUID: AsyncStream<Bool>.Continuation] = [:]
    private var released: Bool?

    init(entered: AsyncStream<Void>.Continuation) { self.entered = entered }

    func wait() async -> Bool {
        let id = UUID()
        let (results, complete) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
        entered.yield(())
        if let released { return released }
        pending[id] = complete
        defer { pending[id] = nil }
        return await withTaskCancellationHandler {
            var iterator = results.makeAsyncIterator()
            return await iterator.next() ?? false
        } onCancel: {
            complete.finish()
        }
    }

    func release(_ healthy: Bool = true) {
        released = healthy
        for continuation in pending.values {
            _ = continuation.yield(healthy)
            continuation.finish()
        }
    }
}

@MainActor
private final class ManualLocalClock: LocalServerClock {
    private var instant = ContinuousClock().now
    var onNextRead: (() -> Void)?
    var holdCancelledSleeps = false
    var now: ContinuousClock.Instant {
        let callback = onNextRead
        onNextRead = nil
        callback?()
        return instant
    }
    private let sleeps: AsyncStream<ContinuousClock.Instant>
    private let scheduled: AsyncStream<ContinuousClock.Instant>.Continuation
    private var sleepers: [UUID: (deadline: ContinuousClock.Instant, wake: AsyncStream<Void>.Continuation)] = [:]
    var hasPendingSleeps: Bool { !sleepers.isEmpty }

    init() {
        let (sleeps, scheduled) = AsyncStream.makeStream(of: ContinuousClock.Instant.self)
        self.sleeps = sleeps
        self.scheduled = scheduled
    }

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        try Task.checkCancellation()
        guard now < deadline else { return }
        let id = UUID()
        let (ticks, wake) = AsyncStream.makeStream(of: Void.self)
        sleepers[id] = (deadline, wake)
        defer { sleepers[id] = nil }
        scheduled.yield(deadline)
        if holdCancelledSleeps {
            // Keep the sleep suspended until time advances, even when its caller is cancelled.
            let wait = Task { for await _ in ticks { } }
            await wait.value
        } else {
            await withTaskCancellationHandler {
                for await _ in ticks { }
            } onCancel: {
                wake.finish()
            }
        }
        try Task.checkCancellation()
    }

    func waitForSleep(until deadline: ContinuousClock.Instant) async throws {
        if sleepers.values.contains(where: { $0.deadline == deadline }) { return }
        for await scheduled in sleeps where scheduled == deadline {
            if sleepers.values.contains(where: { $0.deadline == deadline }) { return }
        }
        throw CancellationError()
    }

    func advance(to instant: ContinuousClock.Instant) {
        self.instant = instant
        for sleeper in sleepers.values where instant >= sleeper.deadline { sleeper.wake.finish() }
    }
}

private struct StubLocalProvisioning: LocalServerProvisioning {
    func freePort() throws -> UInt16 { 49152 }
    func makeKey() throws -> String { "test-key" }
}

@MainActor
private final class StubLocalServerFiles: LocalServerFiles {
    let keyURL: URL
    private(set) var key: String?
    private(set) var record: LocalServerRecord?
    var onRemove: (() -> Void)?

    init(keyURL: URL) { self.keyURL = keyURL }

    func prepare() throws {}
    func openHelpOutput() throws -> FileHandle { FileHandle.nullDevice }
    func readHelp() throws -> String { "--no-webui" }
    func writeKey(_ key: String) throws { self.key = key }
    func readRecord() throws -> LocalServerRecord? { record }
    func writeRecord(_ record: LocalServerRecord) throws { self.record = record }

    func removeArtifacts() throws {
        onRemove?()
        key = nil
        record = nil
    }
}

@MainActor
private final class StubLocalProcesses: LocalServerProcesses {
    final class Child: LocalServerChild {
        let pid: Int32
        var isRunning: Bool
        private(set) var signals: [Int32] = []
        var exitsOnSignal = true
        var terminated: Bool { !signals.isEmpty }
        var exitedSuccessfully: Bool { !isRunning }

        init(pid: Int32, isRunning: Bool) {
            self.pid = pid
            self.isRunning = isRunning
        }

        func send(signal: Int32) {
            signals.append(signal)
            if exitsOnSignal { isRunning = false }
        }
    }

    private(set) var launches: [[String]] = []
    private(set) var children: [Child] = []
    private(set) var stopped: [Int32] = []
    private var executable: URL?
    var staleIdentity: LocalServerProcessIdentity?
    var staleArguments: [String]?
    var keepHelpRunning = false
    var writeHelpOutput = false
    var failServerLaunch = false
    var failToStopStale = false

    func launch(executable: URL, arguments: [String], standardOutput: FileHandle) throws -> any LocalServerChild {
        let isProbe = arguments == ["--help"]
        if isProbe {
            if writeHelpOutput {
                try standardOutput.write(contentsOf: Data("--ui, --no-webui enable or disable the Web UI".utf8))
            }
        } else if failServerLaunch {
            throw InstantSentenceTranslationUnavailable.localServerStartFailed
        }
        self.executable = executable
        launches.append(arguments)
        let child = Child(pid: Int32(10 + launches.count), isRunning: !isProbe || keepHelpRunning)
        children.append(child)
        return child
    }

    func identity(pid: Int32) -> LocalServerProcessIdentity? {
        if let staleIdentity, staleIdentity.pid == pid { return staleIdentity }
        guard exists(pid: pid), let executable else { return nil }
        return LocalServerProcessIdentity(pid: pid, startedSeconds: 1, startedMicroseconds: 0, executablePath: executable.path)
    }

    func arguments(pid: Int32) -> [String]? { staleArguments }

    func exists(pid: Int32) -> Bool {
        staleIdentity?.pid == pid || children.contains { $0.pid == pid && $0.isRunning }
    }

    func stopStale(pid: Int32) throws {
        stopped.append(pid)
        if failToStopStale { throw InstantSentenceTranslationUnavailable.localServerStartFailed }
    }
}
