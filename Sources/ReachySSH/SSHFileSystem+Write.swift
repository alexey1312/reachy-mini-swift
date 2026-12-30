#if os(macOS) || os(iOS)
    import Citadel
    import Foundation
    import NIOCore

    extension SSHFileSystem {
        /// Writes beside the file, then moves the finished copy into its place.
        ///
        /// **A link that drops in the middle of an upload must not cost the robot its file.**
        /// This used to truncate the file and then send the bytes, so a phone that lost
        /// Wi-Fi left half a `main.py` behind. Now the old file stays until the new one is
        /// complete.
        ///
        /// OpenSSH refuses a plain SFTP rename over a file that exists, and Citadel cannot
        /// send `posix-rename@openssh.com`. So the old file moves aside first, and comes
        /// back when the new one does not take its place. A link that drops between those
        /// two requests leaves both files in the folder, under their temporary names.
        public func write(_ data: Data, to path: String) async throws {
            let sftp = try session()
            // A link keeps its target: a rename onto the link would replace the link.
            let target = await (try? sftp.getRealPath(atPath: path)) ?? path
            let existing = try? await sftp.getAttributes(at: target)
            let mode = existing?.permissions
            if let mode, RemoteFile.kind(mode: mode, longname: "") == .directory {
                throw ReachySSHError.transport("\(target) is a folder")
            }
            let names = TemporaryNames(for: target)
            do {
                try await send(data, to: names.upload, mode: mode, over: sftp)
            } catch ReachySSHError.notPermitted where existing != nil {
                // A file can be writable in a folder that is not. There is no place for a
                // copy then, and the file itself is the only way in.
                try await perform {
                    try await sftp.withFile(filePath: target, flags: [.write, .truncate]) { file in
                        try await file.write(ByteBuffer(bytes: data), at: 0)
                    }
                }
                return
            }
            try await moveIntoPlace(names, target: target, replaces: existing != nil, over: sftp)
        }

        private struct TemporaryNames {
            let upload: String
            let old: String

            init(for target: String) {
                let folder = RemoteFile.parent(of: target) ?? "/"
                let name = (target as NSString).lastPathComponent.prefix(100)
                let tag = UUID().uuidString.prefix(8).lowercased()
                upload = RemoteFile.joining(folder, ".\(name).\(tag).upload")
                old = RemoteFile.joining(folder, ".\(name).\(tag).old")
            }
        }

        /// The mode goes with the request that creates the file, so a copy of a private
        /// file is never readable by others, and again after it, because the robot's
        /// umask takes bits away.
        private func send(_ data: Data, to path: String, mode: UInt32?, over sftp: SFTPClient) async throws {
            var attributes = SFTPFileAttributes()
            attributes.permissions = mode.map { $0 & 0o7777 }
            let initial = attributes
            do {
                try await perform {
                    try await sftp.withFile(
                        filePath: path, flags: [.write, .create, .forceCreate], attributes: initial
                    ) { file in
                        try await file.write(ByteBuffer(bytes: data), at: 0)
                    }
                    if initial.permissions != nil {
                        try await sftp.setAttributes(at: path, to: initial)
                    }
                }
            } catch {
                try? await sftp.remove(at: path)
                throw error
            }
        }

        private func moveIntoPlace(
            _ names: TemporaryNames, target: String, replaces: Bool, over sftp: SFTPClient
        ) async throws {
            do {
                if replaces {
                    try await perform { try await sftp.rename(at: target, to: names.old) }
                }
                do {
                    try await perform { try await sftp.rename(at: names.upload, to: target) }
                } catch {
                    if replaces {
                        try? await sftp.rename(at: names.old, to: target)
                    }
                    throw error
                }
            } catch {
                try? await sftp.remove(at: names.upload)
                throw error
            }
            if replaces {
                try? await sftp.remove(at: names.old)
            }
        }
    }
#endif
