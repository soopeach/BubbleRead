import Sparkle
import SwiftUI
import Vision
import Translation
import Carbon


func cleanImage(_ url:URL, mode:Int) throws -> URL {
    if mode == 2 {return url}
    guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),let img = CGImageSourceCreateImageAtIndex(src,0,nil) else {throw CocoaError(.fileReadCorruptFile)}
    let scale = img.width*img.height < 3500000 ? 2 : 1
    let low = 130, high = 195
    let pad = 24
    let w = img.width*scale+2*pad, h = img.height*scale+2*pad
    guard w*h <= 36000000, let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),let data = ctx.data else {throw CocoaError(.fileReadTooLarge)}
    ctx.setFillColor(gray:1,alpha:1)
    ctx.fill(CGRect(x:0,y:0,width:w,height:h))
    ctx.interpolationQuality = .high
    ctx.draw(img,in:CGRect(x:pad,y:pad,width:w-pad*2,height:h-pad*2))
    let p = data.assumingMemoryBound(to:UInt8.self)
    var dark = 0, count = 0
    for y in stride(from:pad,to:h-pad,by:4) {
        for x in stride(from:pad,to:w-pad,by:4) {
            count += 1
            if p[y*w+x] < 130 {dark += 1}
        }
    }
    let white = mode == 1 || (mode == 0 && dark*2 > count)
    // Preserve antialiasing on dark lettering, increase contrast on pale backgrounds.
    if !white {
        for y in pad..<(h-pad) {
            for x in pad..<(w-pad) {
                let i = y*w+x
                p[i] = UInt8(clamping:(Int(p[i])-32)*255/192)
            }
        }
    }
    if white {
        let lut = (0...255).map { UInt8(clamping:255-($0-low)*255/(high-low)) }
        for y in pad..<(h-pad) {
            for x in pad..<(w-pad) {let i = y*w+x; p[i] = lut[Int(p[i])]}
        }
    }
    let out = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString+".png")
    guard let dest = CGImageDestinationCreateWithURL(out as CFURL,"public.png" as CFString,1,nil),let image = ctx.makeImage() else {throw CocoaError(.fileWriteUnknown)}
    CGImageDestinationAddImage(dest,image,nil)
    guard CGImageDestinationFinalize(dest) else {throw CocoaError(.fileWriteUnknown)}
    return out
}

func recognize(_ original: URL, mode:Int = 0) throws -> String {
    let url = (try? cleanImage(original,mode:mode)) ?? original
    defer {if url != original {try? FileManager.default.removeItem(at:url)}}
    let value = try readText(url)
    if url != original && !value.contains(where:{$0.isLetter}) {
        let raw = try readText(original)
        if !raw.isEmpty {return raw}
    }
    return value
}
func readText(_ url:URL) throws -> String {
    for path in ["/opt/homebrew/bin/tesseract","/usr/local/bin/tesseract"] where FileManager.default.isExecutableFile(atPath:path) {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath:path)
        task.arguments = [url.path,"stdout","-l","eng","--psm","6"]
        task.standardOutput = pipe
        do {
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let result = String(decoding:data,as:UTF8.self).split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
            if task.terminationStatus == 0 && !result.isEmpty {return result}
        } catch {continue}
    }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["en-US"]
    request.usesLanguageCorrection = true
    try VNImageRequestHandler(url:url).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        .joined(separator: " ")
}
func markdown(_ en: String, _ ko: String) -> String {
    "## " + en.replacingOccurrences(of: "\n", with: " ") + "\n\n> " +
    ko.replacingOccurrences(of: "\n", with: "\n> ") + "\n\n#english/comics\n\n"
}
func cards(_ source:String) -> [(String,String)] {
    source.components(separatedBy:"\n## ").dropFirst().compactMap { block in
        let lines = block.components(separatedBy:"\n")
        let meaning = lines.filter{$0.hasPrefix("> ")}.map{String($0.dropFirst(2))}.joined(separator:"\n")
        guard let word = lines.first,!word.isEmpty,!meaning.isEmpty else {return nil}
        return (word,meaning)
    }
}
final class Reader: ObservableObject {
    @Published var english = ""
    @Published var korean = ""
    @Published var note = "영어 대사를 입력하거나 말풍선을 선택하세요."
    @Published var config: TranslationSession.Configuration?
    @Published var mode = 0
    @Published var hot = false
    @Published var answer = ""
    @Published var compact = UserDefaults.standard.bool(forKey:"compact")
    @Published var selection: TextSelection?
    @Published var context: String?
    @Published var png:Data?
    @Published var working = false
    @Published var basic = ""
    var selected:String {
        guard let selection, case .selection(let range) = selection.indices,
              !range.isEmpty, range.lowerBound >= english.startIndex, range.upperBound <= english.endIndex else {return ""}
        return single(String(english[range]))
    }
    func setSource(_ text:String, parent:String? = nil) {
        selection = nil
        context = parent
        basic = ""
        english = text
        translate()
    }
    func focusPhrase() {
        let phrase = selected
        guard !phrase.isEmpty else {note = "영어 원문에서 단어나 구절을 드래그하세요."; return}
        setSource(phrase,parent:context ?? english)
    }
    func toggleSize() {
        let top = panel.frame.maxY
        compact.toggle()
        UserDefaults.standard.set(compact,forKey:"compact")
        panel.setContentSize(compact ? NSSize(width:380,height:350) : NSSize(width:480,height:610))
        var frame = panel.frame
        frame.origin.y = top - frame.height
        if let screen = panel.screen {
            let area = screen.visibleFrame
            frame.origin.y = max(area.minY,frame.origin.y)
            frame.origin.x = min(frame.origin.x,area.maxX-frame.width)
        }
        panel.setFrame(frame,display:true)
    }
    func refine() {
        guard !working, !korean.isEmpty else {return}
        if !basic.isEmpty {korean = basic; basic = ""; note = "기본 번역으로 되돌렸어요."; return}
        revision += 1
        let id = revision, source = english, parent = context
        working = true
        note = "기기에서 대사를 번역하는 중…"
        Task { @MainActor in
            defer {working = false}
            do {
                let result = try await naturalTranslation(source,context:parent)
                guard id == revision else {return}
                basic = korean
                korean = result
                note = "AI 번역 · 저장 전에 뜻을 확인하세요."
            } catch {if id == revision {note = error.localizedDescription}}
        }
    }
    func reread() {
        guard let data = png, !working else {return}
        let option = mode
        working = true
        note = "같은 영역을 다시 읽는 중…"
        DispatchQueue.global(qos:.userInitiated).async {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let url = dir.appendingPathComponent("retry.png")
            defer {try? FileManager.default.removeItem(at:dir)}
            do {
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                try data.write(to:url)
                let result = try recognize(url,mode:option)
                DispatchQueue.main.async {
                    self.working = false
                    if result.isEmpty {self.note = "읽지 못했어요. 다른 글자 모드를 선택하세요."}
                    else {self.setSource(result)}
                }
            } catch {DispatchQueue.main.async {self.working = false; self.note = error.localizedDescription}}
        }
    }
    func review() {
        var all = cards((try? String(contentsOf:legacy,encoding:.utf8)) ?? "")
        if !path.isEmpty {all += cards((try? book.existing(book.file)) ?? "")}
        guard !all.isEmpty else {note = "먼저 표현을 저장하세요.";return}
        png = nil
        if let pair = all.filter({$0.0 != english}).randomElement() ?? all.first {
            revision += 1
            selection = nil; context = nil; basic = ""
            english = pair.0
            korean = ""
            answer = pair.1
            note = "저장한 표현 " + String(all.count) + "개 · 뜻을 떠올린 뒤 정답을 확인하세요."
        }
    }
    var revision = 0
    var busy = false
    var panel: NSPanel!
    @Published var path = UserDefaults.standard.string(forKey:"vaultPath") ?? "" {didSet{UserDefaults.standard.set(path,forKey:"vaultPath")}}
    @Published var title = UserDefaults.standard.string(forKey:"series") ?? "Marvels (1994)" {didSet{UserDefaults.standard.set(title,forKey:"series")}}
    @Published var issue = UserDefaults.standard.string(forKey:"issue") ?? "01" {didSet{UserDefaults.standard.set(issue,forKey:"issue")}}
    @Published var images = UserDefaults.standard.bool(forKey:"images") {didSet{UserDefaults.standard.set(images,forKey:"images")}}
    @Published var ai = UserDefaults.standard.bool(forKey:"ai") {didSet{UserDefaults.standard.set(ai,forKey:"ai")}}
    @Published var saving = false
    var book:Notebook {Notebook(root:URL(fileURLWithPath:path,isDirectory:true),title:safe(title),number:safe(issue))}
    var legacy: URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("BubbleRead/Comic-English.md")
    }
    var suggested:URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/iCloud~md~obsidian/Documents/english_vault")
    }
    func choose() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.prompt = "저장 폴더 선택"
        picker.message = "Obsidian 보관함 또는 그 안의 영어 공부 폴더를 선택하세요."
        picker.directoryURL = path.isEmpty ? suggested : book.root
        panel.level = .normal
        defer {applyWindowMode()}
        if picker.runModal() == .OK, let url = picker.url {
            path = url.path
            note = "저장 위치 설정 완료 · "+url.lastPathComponent
        }
    }
    func reveal(_ daily:Bool) {
        guard !path.isEmpty else {choose();return}
        let target = daily ? book.daily(day(Date())) : book.file
        if FileManager.default.fileExists(atPath:target.path) {
            if let url = obsidianURL(target), NSWorkspace.shared.open(url) {return}
            NSWorkspace.shared.activateFileViewerSelecting([target])
            note = "Obsidian을 열 수 없어 Finder에서 표시했어요."
        }
        else {note = "해당 노트가 아직 없어요. 먼저 표현을 저장하세요."}
    }
    func save() {
        guard !saving else {return}
        if path.isEmpty {choose()}
        guard !path.isEmpty else {return}
        let target = book, en = english, ko = korean, snap = images ? png : nil, stamp = day(Date()), useAI = ai
        saving = true
        note = useAI ? "기기에서 AI 해설 생성 중…" : "저장 중…"
        Task { @MainActor in
            defer {saving = false}
            var lesson = "", warning = ""
            if useAI {
                do {lesson = try await explainLocally(en)}
                catch {warning = " · AI 해설 생략 (모델 상태 확인)"}
            }
            do {
                let added = try target.save(en,ko,image:snap,lesson:lesson,date:stamp)
                note = added ? "이슈와 복습 노트에 저장했어요."+warning : "이 이슈에 이미 저장된 문장이에요."
            } catch {note = error.localizedDescription}
        }
    }
    var pinned = UserDefaults.standard.bool(forKey:"pinTranslationWindow")
    func applyWindowMode() {
        panel.isFloatingPanel = pinned
        panel.level = pinned ? .floating : .normal
        panel.collectionBehavior = pinned ? [.canJoinAllSpaces,.fullScreenAuxiliary] : [.moveToActiveSpace,.fullScreenAuxiliary]
    }
    @objc func togglePin(_ sender:NSMenuItem) {
        pinned.toggle()
        UserDefaults.standard.set(pinned,forKey:"pinTranslationWindow")
        sender.state = pinned ? .on : .off
        applyWindowMode()
    }
    func show() {
        // Capture temporarily orders the existing panel out. Keep its frame intact.
        NSApp.activate(ignoringOtherApps:true)
        panel.makeKeyAndOrderFront(nil)
    }
    func translate() {
        basic = ""
        answer = ""
        revision += 1
        korean = ""
        guard !english.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            note = "글자가 잘 보이도록 확대하고 다시 선택하세요."
            return
        }
        note = "번역 중… 처음에는 언어 다운로드를 허용하세요."
        if config == nil {
            config = .init(source: .init(identifier:"en"), target:.init(identifier:"ko"))
        } else { config?.invalidate() }
    }
    func notify(_ message:String) {
        show()
        let alert = NSAlert()
        alert.messageText = "BubbleRead · 이미지 확인"
        alert.informativeText = message
        alert.addButton(withTitle:"확인")
        alert.beginSheetModal(for:panel)
    }
    @objc func pasteImage() {
        guard !busy && !saving && !working else {return}
        let board = NSPasteboard.general
        guard let data = board.data(forType:.png) ?? board.data(forType:.tiff),
              let image = pngFromClipboard(data) else {
            notify("복사된 이미지가 없거나 너무 커요. ⌃⇧⌘4로 말풍선을 드래그한 뒤 이미지 붙여넣기를 누르세요.")
            return
        }
        show()
        png = image
        selection = nil
        context = nil
        english = ""
        korean = ""
        basic = ""
        answer = ""
        revision += 1
        reread()
    }
    @objc func capture() {
        guard !busy && !saving && !working else {return}
        // Delegate interactive selection and access checks to macOS.
        let selectedMode = mode
        busy = true
        let wasVisible = panel.isVisible
        panel.orderOut(nil)
        DispatchQueue.global(qos:.userInitiated).asyncAfter(deadline:.now()+0.2) {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let url = dir.appendingPathComponent("region.png")
            defer {
                try? FileManager.default.removeItem(at:dir)
                DispatchQueue.main.async { self.busy = false }
            }
            do {
                try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                let p = Process()
                p.executableURL = URL(fileURLWithPath:"/usr/sbin/screencapture")
                p.arguments = ["-i","-s","-x","-t","png",url.path]
                try p.run()
                p.waitUntilExit()
                guard p.terminationStatus == 0, FileManager.default.fileExists(atPath:url.path) else {
                    let code = p.terminationStatus
                    DispatchQueue.main.async {
                        if !CGPreflightScreenCaptureAccess() {
                            self.notify("캡처가 취소됐거나 macOS가 화면 접근을 허용하지 않았어요 (코드 "+String(code)+"). 설정에서 현재 앱을 다시 추가한 뒤 완전히 종료하고 다시 여세요. 또는 ⌃⇧⌘4로 직접 캡처한 뒤 이미지 붙여넣기를 누르세요.")
                        } else {
                            self.note = "캡처 취소 또는 실패 · ⌃⇧⌘4로 캡처 후 이미지 붙여넣기도 가능해요."
                            if wasVisible {self.panel.orderFront(nil)}
                        }
                    }
                    return
                }
                let result = try recognize(url,mode:selectedMode)
                let image = try? Data(contentsOf:url)
                DispatchQueue.main.async {
                    self.png = image
                    self.show()
                    self.setSource(result)
                }
            } catch {
                DispatchQueue.main.async {
                    self.notify("캡처 또는 인식 실패 · " + error.localizedDescription)
                }
            }
        }
    }
}
func pngFromClipboard(_ data: Data) -> Data? {
    guard let src = CGImageSourceCreateWithData(data as CFData,nil),
          let img = CGImageSourceCreateImageAtIndex(src,0,nil),
          img.width <= 36000000 / max(img.height,1) else {return nil}
    return NSBitmapImageRep(cgImage:img).representation(using:.png,properties:[:])
}
struct Card: View {
    @ObservedObject var r: Reader
    let mint = Color(red:0.42,green:0.94,blue:0.77)
    var header: some View {
        HStack(spacing:8) {
            Image(systemName:"text.bubble.fill").foregroundStyle(mint)
            Text("BubbleRead").font(.headline)
            if !r.compact {Text(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "").foregroundStyle(.secondary)}
            Spacer()
            Button {r.pasteImage()} label: {
                Label("이미지 붙여넣기",systemImage:"doc.on.clipboard").labelStyle(.iconOnly)
            }.keyboardShortcut("v",modifiers:[.command,.shift]).help("이미지 붙여넣기 · ⇧⌘V")
            Button(r.compact ? "확장" : "간편"){r.toggleSize()}
                .keyboardShortcut("m",modifiers:[.command,.shift])
            Button("영역 선택" + (r.hot ? "  ⇧⌘7" : "")) {r.capture()}
                .buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black)
        }
    }
    var settings: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Button("폴더 선택") {r.choose()}
                Text(r.path.isEmpty ? "Obsidian 저장 위치를 선택하세요" : r.path)
                    .font(.caption).lineLimit(1).truncationMode(.head).help(r.path)
            }
            HStack {
                Text("작품")
                TextField("작품명", text:$r.title)
                Text("이슈")
                TextField("01",text:$r.issue).frame(width:54)
            }
            HStack {
                Toggle("원본 이미지 저장",isOn:$r.images)
                Toggle("기기 내 AI 해설",isOn:$r.ai)
                Spacer()
                Button("오늘의 복습"){r.reveal(true)}
            }.font(.caption)
            HStack {
                Picker("글자",selection:$r.mode) {
                    Text("자동").tag(0)
                    Text("흰 글자").tag(1)
                    Text("원본").tag(2)
                }.pickerStyle(.segmented)
                Button("다시 인식"){r.reread()}.disabled(r.png == nil)
            }
        }.padding(12).background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:12))
    }
    var source: some View {
        VStack(spacing:6) {
            HStack {
                Text(r.context == nil ? "EN" : "구절").foregroundStyle(mint)
                Spacer()
                if !r.compact {
                    Button("복습") {r.review()}
                    Button("예문") {r.png = nil; r.setSource("You've got some nerve showing up here.")}
                }
                if let parent = r.context {
                    Button("전체 대사"){r.setSource(parent)}
                } else {
                    Button("선택 번역"){r.focusPhrase()}.disabled(r.selected.isEmpty)
                        .help("영어 단어나 구절을 드래그한 뒤 누르세요.")
                }
                Button("다시 번역"){r.translate()}.keyboardShortcut(.return,modifiers:.command)
            }.font(.caption.bold()).controlSize(.small)
            TextEditor(text:Binding(get:{r.english},set:{
                if $0.isEmpty {r.png = nil; r.context = nil}
                r.answer = ""; r.basic = ""; r.english = $0; r.korean = ""; r.revision += 1
                r.note = "⌘ Return으로 번역하세요."
            }),selection:$r.selection).font(.system(size:r.compact ? 15 : 17))
                .scrollContentBackground(.hidden).padding(7)
                .background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
        }
    }
    var result: some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text("한국어").font(.caption.bold()).foregroundStyle(mint)
                Spacer()
                if !r.answer.isEmpty {
                    Button("정답 보기"){r.korean = r.answer; r.answer = ""; r.note = "다른 문장을 보려면 복습을 누르세요."}
                } else {
                    Button(r.basic.isEmpty ? "AI 번역" : "기본 번역"){r.refine()}.disabled(r.korean.isEmpty)
                }
            }.controlSize(.small)
            ScrollView {
                Text(r.korean.isEmpty ? r.note : r.korean).font(.system(size:r.compact ? 15 : 17))
                    .lineSpacing(4).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            }.frame(height:r.compact ? 60 : 96)
            Text(r.korean.isEmpty ? " " : r.note).font(.caption).foregroundStyle(.secondary)
                .lineLimit(2).frame(height:30,alignment:.leading).help(r.note)
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:r.compact ? 8 : 12) {
            header
            if !r.compact {settings}
            source
            result
            HStack {
                Button("이슈 노트"){r.reveal(false)}
                if r.compact {Text(r.title+" #"+r.issue).lineLimit(1).font(.caption).foregroundStyle(.secondary)}
                Spacer()
                Button("복사") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(markdown(r.english,r.korean),forType:.string)
                    r.note = "원문과 번역을 복사했어요."
                }.disabled(r.korean.isEmpty)
                Button(r.context == nil ? "표현 저장" : "구절 저장"){r.save()}
                    .disabled(r.korean.isEmpty).keyboardShortcut("s")
                    .buttonStyle(.borderedProminent).tint(mint).foregroundStyle(.black)
            }
        }.disabled(r.saving || r.working).padding(r.compact ? 12 : 18)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Color(red:0.075,green:0.095,blue:0.14)).preferredColorScheme(.dark)
        .translationTask(r.config) { session in
            let id = r.revision
            let source = r.english
            guard !single(source).isEmpty, r.answer.isEmpty else {return}
            do {
                let response = try await session.translate(source)
                guard id == r.revision else {return}
                r.korean = response.targetText
                r.note = "영어 구절을 드래그해 선택 번역할 수 있어요."
            } catch {
                if id == r.revision {r.note = "언어 다운로드를 확인하고 다시 번역하세요. " + error.localizedDescription}
            }
        }
    }
}
let reader = Reader()
class App: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!
    var key: EventHotKeyRef?
    private var updates: SPUStandardUpdaterController!
    @objc func changeChecks(_ sender:NSMenuItem) {
        updates.updater.automaticallyChecksForUpdates.toggle()
        sender.state = updates.updater.automaticallyChecksForUpdates ? .on : .off
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        let mainMenu = NSMenu()
        let edit = NSMenu(title:"편집")
        let parent = mainMenu.addItem(withTitle:"편집",action:nil,keyEquivalent:"")
        parent.submenu = edit
        for (label,action,key) in [("복사","copy:","c"),("잘라내기","cut:","x"),("붙여넣기","paste:","v"),("전체 선택","selectAll:","a"),("실행 취소","undo:","z")] {
            edit.addItem(withTitle:label,action:NSSelectorFromString(action),keyEquivalent:key)
        }
        NSApp.mainMenu = mainMenu
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName:"text.bubble.fill",accessibilityDescription:"BubbleRead")
        item.button?.toolTip = "BubbleRead"
        let menu = NSMenu()
        menu.addItem(withTitle:"말풍선 선택",action:#selector(start),keyEquivalent:"").target = self
        menu.addItem(withTitle:"이미지 붙여넣기",action:#selector(Reader.pasteImage),keyEquivalent:"").target = reader
        menu.addItem(withTitle:"번역창 열기",action:#selector(openCard),keyEquivalent:"").target = self
        let pin = menu.addItem(withTitle:"항상 위에 표시",action:#selector(Reader.togglePin(_:)),keyEquivalent:"")
        pin.target = reader
        pin.state = reader.pinned ? .on : .off
        menu.addItem(.separator())
        updates = SPUStandardUpdaterController(startingUpdater:true,updaterDelegate:nil,userDriverDelegate:nil)
        menu.addItem(withTitle:"업데이트 확인…",action:#selector(SPUStandardUpdaterController.checkForUpdates(_:)),keyEquivalent:"").target = updates
        let autoCheck = menu.addItem(withTitle:"자동으로 업데이트 확인",action:#selector(changeChecks(_:)),keyEquivalent:"")
        autoCheck.target = self
        autoCheck.state = updates.updater.automaticallyChecksForUpdates ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle:"종료",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        item.menu = menu
        var spec = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(),{_,_,_ in
            DispatchQueue.main.async {reader.capture()}
            return noErr
        },1,&spec,nil,nil)
        reader.hot = RegisterEventHotKey(UInt32(kVK_ANSI_7),UInt32(cmdKey | shiftKey),EventHotKeyID(signature:0x4255424C,id:1),GetApplicationEventTarget(),0,&key) == noErr
        let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:reader.compact ? 380 : 480,height:reader.compact ? 350 : 610),styleMask:[.titled,.closable,.utilityWindow],backing:.buffered,defer:false)
        panel.title = "BubbleRead"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isRestorable = false
        let size = panel.contentRect(forFrameRect:panel.frame).size
        let host = NSHostingView(rootView:Card(r:reader))
        host.sizingOptions = []
        panel.contentView = host
        panel.setContentSize(size)
        reader.panel = panel
        reader.applyWindowMode()
        panel.center()
        _ = panel.setFrameAutosaveName("BubbleReadTranslationPanel")
        reader.show()
    }
    @objc func start(){ reader.capture() }
    @objc func openCard(){ reader.show() }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {reader.show(); return true}
}
if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--ocr" {
    print(try recognize(URL(fileURLWithPath:CommandLine.arguments[2])))
} else if CommandLine.arguments.count == 2 && CommandLine.arguments[1] == "--test" {
    precondition(markdown("Hello","안녕").contains("> 안녕"))
    let sample = cards("# Comic English\n\n" + markdown("One","하나") + markdown("Two","둘"))
    precondition(sample.count == 2 && sample[1].1 == "둘")
    let file = URL(fileURLWithPath:"/tmp/한글 + A&B/Issue 01.md")
    let uri = obsidianURL(file)!
    precondition(URLComponents(url:uri,resolvingAgainstBaseURL:false)?.queryItems?.first?.value == file.path)
    let demo = Reader()
    demo.english = "You've got some nerve."
    demo.selection = TextSelection(range:demo.english.range(of:"some nerve")!)
    demo.focusPhrase()
    precondition(demo.english == "some nerve" && demo.context == "You've got some nerve.")
    demo.setSource(demo.context!)
    precondition(demo.context == nil && demo.english == "You've got some nerve.")
    print("Obsidian URI, phrase selection, restore, Markdown & cards OK")
    fflush(stdout)
    let context = CGContext(data:nil,width:800,height:140,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(gray:1,alpha:1)
    context.fill(CGRect(x:0,y:0,width:800,height:140))
    context.setFillColor(gray:0,alpha:1)
    context.textPosition = CGPoint(x:50,y:40)
    let text = NSAttributedString(string:"WHAT A DAY!",attributes:[.font:CTFontCreateWithName("Helvetica-Bold" as CFString,56,nil)])
    CTLineDraw(CTLineCreateWithAttributedString(text),context)
    let test = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
    defer {try? FileManager.default.removeItem(at:test)}
    let dest = CGImageDestinationCreateWithURL(test as CFURL,"public.png" as CFString,1,nil)!
    CGImageDestinationAddImage(dest,context.makeImage()!,nil)
    precondition(CGImageDestinationFinalize(dest))
    let copied = try Data(contentsOf:test)
    let converted = pngFromClipboard(copied)!
    precondition(pngFromClipboard(Data()) == nil)
    try converted.write(to:test)
    print("Clipboard image conversion OK")
    try testNotebook(Data(contentsOf:test))
    fflush(stdout)
    do {
        let output = try recognize(test)
        print("OCR",output)
        precondition(output.contains("WHAT A DAY"))
        let raw = try recognize(test,mode:2)
        precondition(raw.contains("WHAT A DAY"))
        context.setFillColor(gray:0,alpha:1)
        context.fill(CGRect(x:0,y:0,width:800,height:140))
        context.textPosition = CGPoint(x:50,y:40)
        let white = NSAttributedString(string:"WHAT A DAY!",attributes:[.font:CTFontCreateWithName("Helvetica-Bold" as CFString,56,nil),.foregroundColor:NSColor.white])
        CTLineDraw(CTLineCreateWithAttributedString(white),context)
        let inverse = CGImageDestinationCreateWithURL(test as CFURL,"public.png" as CFString,1,nil)!
        CGImageDestinationAddImage(inverse,context.makeImage()!,nil)
        precondition(CGImageDestinationFinalize(inverse))
        for mode in [0,1] {
            let result = try recognize(test,mode:mode)
            print("Inverse",mode,result)
            precondition(result.contains("WHAT A DAY"))
        }
    } catch {print(error);exit(1)}
} else {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
