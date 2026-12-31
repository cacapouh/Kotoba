import Foundation
import Darwin

/// A single local inbox. A proposal is never applied without a user action.
enum Proposals {
    static var folder: URL {
        #if MCP_TEST
        return URL(fileURLWithPath:ProcessInfo.processInfo.environment["MCP_TEST_DIR"]!)
        #else
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Kotoba/Proposals",isDirectory:true)
        #endif
    }
    static func pending(in dir:URL = folder) -> URL? {
        try? firstProposal(in:dir)
    }
    private static func firstProposal(in dir:URL) throws -> URL? {
        try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)
            .filter { $0.pathExtension == "csv" && UUID(uuidString:$0.deletingPathExtension().lastPathComponent) != nil }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }.first
    }
    static func submit(_ csv:String, in dir:URL = folder) throws {
        let fm = FileManager.default
        try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        // Independent MCP clients run in separate processes. Serialize the
        // empty-check and atomic rename. Closing the descriptor releases the lock.
        let lock = open(dir.appendingPathComponent(".inbox.lock").path,
                        O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw Failure.unavailable }
        defer { close(lock) }
        guard flock(lock,LOCK_EX) == 0 else { throw Failure.unavailable }
        guard try firstProposal(in:dir) == nil else { throw Failure.busy }
        let file = dir.appendingPathComponent(UUID().uuidString+".csv")
        try Data(csv.utf8).write(to:file,options:.atomic)
    }
    enum Failure: Error { case busy, unavailable }
}
