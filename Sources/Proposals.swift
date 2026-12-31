import Foundation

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
        (try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil))?
            .filter { $0.pathExtension == "csv" && UUID(uuidString:$0.deletingPathExtension().lastPathComponent) != nil }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }.first
    }
    static func submit(_ csv:String, in dir:URL = folder) throws {
        let fm = FileManager.default
        try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        guard pending(in:dir) == nil else { throw Failure.busy }
        let file = dir.appendingPathComponent(UUID().uuidString+".csv")
        try Data(csv.utf8).write(to:file,options:.atomic)
    }
    enum Failure: Error { case busy }
}
