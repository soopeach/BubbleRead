import AppKit

let fm = FileManager.default
let bid = "local.hyunsoo.BubbleRead"
let name = "BubbleRead.app"
let source = Bundle.main.resourceURL!.appendingPathComponent(name)
struct Failure: LocalizedError {
    let message:String
    init(_ message:String) {self.message = message}
    var errorDescription:String? {message}
}
func version(_ path:URL) throws -> Int {
    let props = try path.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey])
    guard props.isDirectory == true, props.isSymbolicLink != true,
          let info = NSDictionary(contentsOf:path.appendingPathComponent("Contents/Info.plist")),
          info["CFBundleIdentifier"] as? String == bid,
          let n = Int(info["CFBundleVersion"] as? String ?? "") else {
        throw Failure("다른 항목이 같은 이름을 사용하고 있어 설치를 중단했어요.\n"+path.path)
    }
    return n
}
func verify(_ url:URL) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath:"/usr/bin/codesign")
    p.arguments = ["--verify","--strict",url.path]
    try p.run()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else {throw Failure("앱 서명을 확인하지 못했어요. 설치 파일을 다시 받아 주세요.")}
}
func prompt(_ title:String,_ detail:String,_ action:String? = nil) -> Bool {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.addButton(withTitle:action ?? "확인")
    if action != nil {alert.addButton(withTitle:"취소")}
    return alert.runModal() == .alertFirstButtonReturn
}
func exchange(_ a:URL,_ b:URL,_ swap:Bool) throws {
    guard renamex_np(a.path,b.path,UInt32(swap ? RENAME_SWAP : RENAME_EXCL)) == 0 else {
        throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno))
    }
}
func install(_ dir:URL, test:Bool) throws {
    let dest = dir.appendingPathComponent(name)
    let build = try version(source)
    let exists = fm.fileExists(atPath:dest.path)
    if exists, try version(dest) > build {throw Failure("이미 더 최신 버전이 설치돼 있어요.")}
    try fm.createDirectory(at:dir,withIntermediateDirectories:true)
    let temp = dir.appendingPathComponent(".BubbleRead-"+UUID().uuidString)
    try fm.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer {try? fm.removeItem(at:temp)}
    let staged = temp.appendingPathComponent(name)
    try fm.copyItem(at:source,to:staged)
    try verify(staged)
    if !test {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier:bid)
        if !running.isEmpty {
            guard prompt("BubbleRead를 종료하고 업데이트할까요?", "저장하지 않은 대사는 사라질 수 있어요. 저장이 필요하면 취소하세요.\n"+dest.path,"종료 후 설치") else {return}
            for app in running { _ = app.terminate() }
            let until = Date().addingTimeInterval(6)
            while running.contains(where:{!$0.isTerminated}) && Date() < until {
                RunLoop.current.run(until:Date().addingTimeInterval(0.1))
            }
            guard running.allSatisfy({$0.isTerminated}) else {throw Failure("메뉴 막대의 말풍선에서 종료한 후 다시 실행하세요.")}
        }
    }
    try exchange(staged,dest,exists)
    if test {try verify(dest); return}
    NSWorkspace.shared.openApplication(at:dest,configuration:.init()) { _, error in
        if let error {
            _ = prompt("설치했지만 자동으로 열지 못했어요.",error.localizedDescription+"\n"+dest.path)
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        }
        NSApp.terminate(nil)
    }
    NSApp.run()
}
if CommandLine.arguments.contains("--test") {
    let sandbox = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at:sandbox) }
    try install(sandbox,test:true)
    try install(sandbox,test:true)
    let check = sandbox.appendingPathComponent("conflict")
    try fm.createDirectory(at:check,withIntermediateDirectories:true)
    try Data("keep".utf8).write(to:check.appendingPathComponent(name))
    do {try install(check,test:true);fatalError()} catch is Failure {}
    let original = try String(contentsOf:check.appendingPathComponent(name),encoding:.utf8)
    precondition(original == "keep")
    print("Install, atomic update, signature and conflict tests OK")
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.activate(ignoringOtherApps:true)
    let global = URL(fileURLWithPath:"/Applications")
    let local = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
    let folder = fm.fileExists(atPath:global.appendingPathComponent(name).path) && !fm.fileExists(atPath:local.appendingPathComponent(name).path) ? global : local
    do {try install(folder,test:false)}
    catch {_ = prompt("BubbleRead 설치 중단",error.localizedDescription)}
}
