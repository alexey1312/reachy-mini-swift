#if os(macOS)
    import Crypto
    import Foundation
    import NIOCore
    import NIOPosix
    @preconcurrency import NIOSSH
    @testable import ReachySSH
    import Synchronization
    import Testing

    /// `SSHFileSystem.write` against OpenSSH's own `sftp-server`, the one macOS ships.
    ///
    /// The SSH half is a small server in this process that takes any password, because
    /// `sshd` checks no password without root. The SFTP half is the real program.
    @Suite("SFTP write", .timeLimit(.minutes(1)))
    struct SSHFileSystemWriteTests {
        private func withFolder(
            _ body: (SSHFileSystem, URL) async throws -> Void
        ) async throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: "sftp-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let secret = Curve25519.Signing.PrivateKey().rawRepresentation
            let server = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
                .childChannelInitializer { channel in
                    channel.eventLoop.makeCompletedFuture {
                        let key = try NIOSSHPrivateKey(ed25519Key: .init(rawRepresentation: secret))
                        try channel.pipeline.syncOperations.addHandler(NIOSSHHandler(
                            role: .server(.init(hostKeys: [key], userAuthDelegate: AcceptAnyone())),
                            allocator: channel.allocator,
                            inboundChildChannelInitializer: { child, _ in
                                child.eventLoop.makeCompletedFuture {
                                    try child.pipeline.syncOperations.addHandler(SFTPProgram())
                                }
                            }
                        ))
                    }
                }
                .bind(host: "127.0.0.1", port: 0).get()
            let files = SSHFileSystem(robot: "write", hostKeys: PinnedKeys())
            do {
                let port = try #require(server.localAddress?.port)
                let credentials = SSHCredentials(host: "127.0.0.1", port: port, username: "test", password: "any")
                do {
                    try await files.connect(credentials)
                } catch let ReachySSHError.hostKeyUnknown(offered) {
                    try await files.trustOfferedHostKey(offered)
                    try await files.connect(credentials)
                }
                try await body(files, folder)
            } catch {
                await files.disconnect()
                try? await server.close().get()
                throw error
            }
            await files.disconnect()
            try await server.close().get()
        }

        private func names(in folder: URL) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        }

        private func mode(of url: URL) throws -> Int? {
            try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        }

        @Test("a new file arrives whole and leaves nothing beside it")
        func createsAFile() async throws {
            try await withFolder { files, folder in
                let data = Data((0 ..< 100_000).map { UInt8(truncatingIfNeeded: $0) })
                try await files.write(data, to: folder.appending(path: "new.bin").path)
                #expect(try Data(contentsOf: folder.appending(path: "new.bin")) == data)
                #expect(try names(in: folder) == ["new.bin"])
            }
        }

        @Test("a replaced file keeps its mode and leaves nothing beside it", arguments: [0o755, 0o600, 0o666])
        func replacesAFile(permissions: Int) async throws {
            try await withFolder { files, folder in
                let url = folder.appending(path: "main.py")
                try Data("a long old text".utf8).write(to: url)
                try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)

                try await files.write(Data("new".utf8), to: url.path)

                #expect(try String(contentsOf: url, encoding: .utf8) == "new")
                #expect(try mode(of: url) == permissions)
                #expect(try names(in: folder) == ["main.py"])
            }
        }

        @Test("a link keeps its target")
        func followsALink() async throws {
            try await withFolder { files, folder in
                let target = folder.appending(path: "target.txt"), link = folder.appending(path: "link.txt")
                try Data("old".utf8).write(to: target)
                try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

                try await files.write(Data("new".utf8), to: link.path)

                #expect(try String(contentsOf: target, encoding: .utf8) == "new")
                #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == target.path)
            }
        }

        @Test("a folder with that name is refused and stays")
        func refusesAFolder() async throws {
            try await withFolder { files, folder in
                let url = folder.appending(path: "taken")
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                await #expect(throws: ReachySSHError.self) { try await files.write(Data("new".utf8), to: url.path) }
                #expect(try names(in: folder) == ["taken"])
            }
        }

        @Test("a writable file in a folder that takes no new file is still written")
        func writesInAClosedFolder() async throws {
            try await withFolder { files, folder in
                let url = folder.appending(path: "main.py")
                try Data("old".utf8).write(to: url)
                try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
                defer {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
                }
                try await files.write(Data("new".utf8), to: url.path)
                #expect(try String(contentsOf: url, encoding: .utf8) == "new")

                await #expect(throws: ReachySSHError.notPermitted("Permission denied")) {
                    try await files.write(Data("new".utf8), to: folder.appending(path: "other.py").path)
                }
            }
        }

        @Test("a pipe is refused at once and stays")
        func refusesAPipe() async throws {
            try await withFolder { files, folder in
                let url = folder.appending(path: "pipe")
                let result = mkfifo(url.path, 0o644)
                #expect(result == 0)
                await #expect(throws: ReachySSHError.self) { try await files.write(Data("new".utf8), to: url.path) }
                let left = try names(in: folder)
                #expect(left == ["pipe"])
            }
        }

        @Test("a file that the user may not write is refused and stays")
        func refusesAReadOnlyFile() async throws {
            try await withFolder { files, folder in
                let url = folder.appending(path: "config.txt")
                try Data("old".utf8).write(to: url)
                try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
                await #expect(throws: ReachySSHError.notPermitted("Permission denied")) {
                    try await files.write(Data("new".utf8), to: url.path)
                }
                #expect(try String(contentsOf: url, encoding: .utf8) == "old")
                #expect(try names(in: folder) == ["config.txt"])
            }
        }

        /// macOS counts letters and Linux counts bytes, so the server here cannot refuse it.
        @Test("a temporary name fits a Linux folder", arguments: ["a", "写", "👩‍👩‍👧"])
        func fitsTheNameLimit(letter: String) {
            let name = String(repeating: letter, count: 255 / letter.utf8.count)
            let names = SSHFileSystem.TemporaryNames(for: "/home/pollen/\(name)")
            for path in [names.upload, names.old] {
                #expect((path as NSString).lastPathComponent.utf8.count <= 255)
            }
        }

        @Test("an upload that breaks off leaves the old file whole")
        func keepsTheOldFile() async throws {
            try await withFolder { files, folder in
                let url = folder.appending(path: "main.py")
                try Data("old".utf8).write(to: url)
                let upload = Task { try await files.write(Data(count: 60_000_000), to: url.path) }
                // The copy is in the folder, so the bytes are on their way.
                while try names(in: folder).count < 2, !upload.isCancelled {
                    try await Task.sleep(for: .milliseconds(1))
                }
                await files.disconnect()
                await #expect(throws: (any Error).self) { try await upload.value }
                #expect(try String(contentsOf: url, encoding: .utf8) == "old")
            }
        }
    }

    private struct AcceptAnyone: NIOSSHServerUserAuthenticationDelegate {
        let supportedAuthenticationMethods: NIOSSHAvailableUserAuthenticationMethods = .password

        func requestReceived(
            request _: NIOSSHUserAuthenticationRequest,
            responsePromise: EventLoopPromise<NIOSSHUserAuthenticationOutcome>
        ) {
            responsePromise.succeed(.success)
        }
    }

    private final class PinnedKeys: HostKeyStore {
        private let keys = Mutex<[String: String]>([:])
        func pinnedKey(forRobot robot: String) throws -> String? { keys.withLock { $0[robot] } }
        func pin(_ key: String, forRobot robot: String) throws { keys.withLock { $0[robot] = key } }
        func forget(robot: String) throws { keys.withLock { $0[robot] = nil } }
    }

    /// Joins the `sftp` subsystem of one channel to `/usr/libexec/sftp-server`.
    private final class SFTPProgram: ChannelInboundHandler, @unchecked Sendable {
        typealias InboundIn = SSHChannelData
        private let process = Process()
        private let input = Pipe(), output = Pipe()

        func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
            guard let request = event as? SSHChannelRequestEvent.SubsystemRequest else {
                return context.fireUserInboundEventTriggered(event)
            }
            let channel = context.channel
            process.executableURL = URL(filePath: "/usr/libexec/sftp-server")
            process.standardInput = input
            process.standardOutput = output
            output.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    return
                }
                channel.writeAndFlush(
                    SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: data))), promise: nil
                )
            }
            do {
                try process.run()
                if request.wantReply {
                    channel.triggerUserOutboundEvent(ChannelSuccessEvent(), promise: nil)
                }
            } catch {
                channel.close(promise: nil)
            }
        }

        func channelRead(context _: ChannelHandlerContext, data: NIOAny) {
            guard case let .byteBuffer(buffer) = unwrapInboundIn(data).data else { return }
            try? input.fileHandleForWriting.write(contentsOf: Data(buffer.readableBytesView))
        }

        func channelInactive(context: ChannelHandlerContext) {
            try? input.fileHandleForWriting.close()
            context.fireChannelInactive()
        }
    }
#endif
