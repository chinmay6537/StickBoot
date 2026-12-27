// GPL-3.0-or-later. App state: what to make, which sticks to write, and how each one went.
import AppKit
import DiskArbitration
import UniformTypeIdentifiers

struct Stick:Identifiable,Equatable {
    let drive:Drive,contents:String
    var id:String {drive.id}
}
enum Make:Int {case image,empty,freedos,msdos}
enum WriteMode:String,CaseIterable,Identifiable {
    case installer="Windows installer",portable="Windows To Go (experimental)",exact="Exact copy (DD)",files="Copy files",persistent="Copy files and keep changes"
    var id:String {rawValue}
}
enum Target:String,CaseIterable,Identifiable {
    case modern="Most PCs from the last 10 years",both="Older and newer PCs"
    var id:String {rawValue}
}
struct Job:Identifiable {
    enum State {case waiting,working,done,failed,cancelled}
    let stick:Stick
    var state=State.waiting,text="Waiting",progress:Double?,boot:BootResult?,checking=false
    var id:String {stick.id}
}
struct Notice:Identifiable {let id=UUID();let title:String,text:String}
enum Panel:String,Identifiable {
    case confirm,windowsDownload,shellDownload,link,checksums
    var id:String {rawValue}
}
enum Phase {case setup,working,done}

final class Studio:ObservableObject {
    @Published var make=Make.image
    @Published var image:URL?
    @Published var inspection:Inspection?
    @Published var inspecting=false
    @Published var sticks=[Stick]()
    @Published var selected=Set<String>()
    @Published var options=Options()
    @Published var editions=[(Int,String)]()
    @Published var showHardDrives=false {didSet {refresh()}}
    @Published var bootCheck=true
    @Published var phase=Phase.setup
    @Published var jobs=[Job]()
    @Published var panel:Panel?
    @Published var notice:Notice?
    @Published var typed=""
    @Published var task:(name:String,text:String,progress:Double?)?
    @Published var sums:String?
    @Published var expected=""
    @Published var log=""
    @Published var stopping=false
    /// Replaced in tests, which have no USB sticks to write to.
    var write:(Drive,URL?,Options,@escaping Report,@escaping (URL?)throws->Void)throws->Void={try execute($0,$1,$2,$3,check:$4)}
    private let stopped=Flag()
    private var session:DASession?
    private var pending:DispatchWorkItem?
    private let scanner=DispatchQueue(label:"sticks")

    var chosen:[Stick] {sticks.filter{selected.contains($0.id)}}
    var busy:Bool {phase == .working || task != nil}

    // MARK: Sticks

    func watch() {
        guard session==nil,let s=DASessionCreate(nil) else {return}
        session=s
        let me=Unmanaged.passUnretained(self).toOpaque()
        let changed:DADiskAppearedCallback={_,context in Unmanaged<Studio>.fromOpaque(context!).takeUnretainedValue().refresh()}
        DARegisterDiskAppearedCallback(s,nil,changed,me)
        DARegisterDiskDisappearedCallback(s,nil,changed,me)
        DARegisterDiskDescriptionChangedCallback(s,nil,nil,{_,_,context in Unmanaged<Studio>.fromOpaque(context!).takeUnretainedValue().refresh()},me)
        DASessionSetDispatchQueue(s,.main)
        TextReader.shared.warmUp()
        refresh()
    }
    /// Several events arrive for every stick, so wait for them to settle.
    func refresh() {
        pending?.cancel()
        let fixed=showHardDrives
        let work=DispatchWorkItem {[weak self] in
            self?.scanner.async {
                let found=((try? Drive.list(fixed)) ?? []).map{Stick(drive:$0,contents:contents($0))}
                DispatchQueue.main.async {
                    guard let self,self.phase == .setup else {return}
                    // A different stick under a reused disk name must never stay ticked.
                    let same=Set(self.sticks.filter{old in found.contains{$0.drive==old.drive}}.map(\.id))
                    self.selected.formIntersection(same)
                    self.sticks=found
                }
            }
        }
        pending=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6,execute:work)
    }
    func toggle(_ stick:Stick) {
        if selected.contains(stick.id) {selected.remove(stick.id)}
        else if single {selected=[stick.id]}
        else {selected.insert(stick.id)}
    }
    /// These build a whole Windows disk for one drive at a time.
    var single:Bool {options.deployment != nil}

    // MARK: Image

    static let types=["iso","img","raw","bin","gz","bz2","zip","7z","xz","zst","zstd","lzma","vhd","vhdx","ffu"]
    func browse() {
        let p=NSOpenPanel();p.allowedContentTypes=Self.types.compactMap{UTType(filenameExtension:$0)}
        if p.runModal() == .OK,let u=p.url {open(u)}
    }
    func open(_ url:URL) {
        guard !busy else {return}
        let u=url.resolvingSymlinksInPath()
        guard Self.types.contains(u.pathExtension.lowercased()) else {notice=Notice(title:"StickBoot can’t use this file",text:"Choose an ISO or a disk image such as .img, .vhd or .xz.");return}
        make = .image;image=u;inspection=nil;inspecting=true;editions=[];sums=nil;expected=""
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result {
                if u.pathExtension.lowercased()=="ffu" {try requireFFU(u)}
                return try inspect(u)
            }
            DispatchQueue.main.async {
                guard self.image==u else {return}
                self.inspecting=false
                switch result {
                case .success(let r):self.inspection=r;self.suggest(r,u)
                case .failure(let e):self.image=nil;self.notice=Notice(title:"This image can’t be read",text:e.localizedDescription)
                }
            }
        }
    }
    func suggest(_ r:Inspection,_ u:URL) {
        var o=Options()
        o.custom=options.custom;o.username=options.username;o.lab=options.lab;o.offline=options.offline
        o.privacy=options.privacy;o.regional=options.regional;o.noBitLocker=options.noBitLocker;o.fewerExtras=options.fewerExtras
        options=o
        if u.pathExtension.lowercased()=="ffu" {options.ffu=true;options.gpt=true;return}
        switch r.kind {
        case .windows:
            setMode(.installer)
        case .linux:setMode(r.hybrid ? .exact:.files)
        case .disk,.other:setMode(.exact)
        }
    }
    func clear() {image=nil;inspection=nil;options=Options();editions=[]}
    func setMake(_ m:Make) {
        clear();make=m
        switch m {
        case .image:break
        case .empty:options.mode = .none;options.fs="ExFAT";options.gpt=false;options.icon=false;options.label="USB"
        case .freedos:options.mode = .dos;options.label="FREEDOS"
        case .msdos:options.mode = .msdos;options.label="MSDOS"
        }
    }

    // MARK: Choices

    /// An ISO without a disk boot sector can't start from USB when it is copied exactly.
    var exactWorks:Bool {image?.pathExtension.lowercased() != "iso" || inspection?.hybrid==true}
    var modes:[WriteMode] {allModes.filter{$0 != .exact || exactWorks || allModes==[.exact]}}
    private var allModes:[WriteMode] {
        switch inspection?.kind {
        case .windows:return inspection?.arm==true && inspection?.intel==false ? [.installer,.exact]:[.installer,.portable,.exact]
        case .linux:return inspection?.liveFiles==true ? [.exact,.files,.persistent]:[.exact,.files]
        default:return [.exact]
        }
    }
    var mode:WriteMode {
        if options.portable {return .portable}
        if options.windows {return .installer}
        if options.linux {return options.persist ? .persistent:.files}
        return .exact
    }
    func setMode(_ m:WriteMode) {
        options.mode = .iso
        options.windows=m == .installer || m == .portable
        options.portable=m == .portable
        options.linux=m == .files || m == .persistent
        options.persist=m == .persistent
        options.bios=false;options.legacy=false;options.cluster=0;options.fs="FAT32"
        options.gpt=options.windows
        options.label=options.windows ? "WINSETUP":(image?.lastPathComponent.lowercased().hasPrefix("uefi-shell")==true ? "UEFI_SHELL":"LIVE")
        if m == .installer,inspection?.tooBigForFAT==true {options.fs="NTFS"}
        if m == .portable {options.fs="NTFS";selected=[];loadEditions()}
        if m != .installer {options.newBootFiles=false}
    }
    var target:Target {options.bios ? .both:.modern}
    func setTarget(_ t:Target) {
        options.bios=t == .both
        options.gpt=t == .modern && options.windows
        if t == .modern {options.legacy=false}
    }
    private func loadEditions() {
        guard editions.isEmpty,let u=image else {return}
        DispatchQueue.global(qos:.userInitiated).async {
            let list=(try? windowsEditions(u)) ?? []
            DispatchQueue.main.async {self.editions=list;if let first=list.first {self.options.edition=first.0}}
        }
    }
    func chooseAnswerFile() {
        let p=NSOpenPanel();p.allowedContentTypes=[.xml];p.message="Only use an answer file you trust. It can run commands and erase disks during Windows Setup."
        guard p.runModal() == .OK,let u=p.url else {return}
        var o=options;o.custom=u
        do {_=try o.answer("amd64");options=o} catch {notice=Notice(title:"This answer file can’t be used",text:error.localizedDescription)}
    }
    func chooseDOSFolder() {
        let p=NSOpenPanel();p.canChooseFiles=false;p.canChooseDirectories=true;p.message="Choose a folder with IO.SYS, MSDOS.SYS and COMMAND.COM from MS-DOS 7.1."
        if p.runModal() == .OK {options.dosSource=p.url}
    }

    /// Plain-language Secure Boot expectations for the current choices.
    var secureBoot:(good:Bool,text:String)? {
        guard make == .image,let r=inspection,r.kind == .windows || r.kind == .linux else {return nil}
        // NTFS sticks and start-up file checks begin with a loader signed for other makers' software.
        if r.signer != .unsigned,mode != .exact,options.fs=="NTFS" || options.validation {return (true,"Signed for Secure Boot. Some laptops need “Allow third-party UEFI CA” turned on.")}
        if options.newBootFiles {return (true,"Uses the 2023 certificate. PCs that haven’t received it from Windows Update will refuse this stick.")}
        switch r.signer {
        case .windows2023:return (true,"Signed with the 2023 certificate. PCs that haven’t received it from Windows Update will refuse this stick.")
        case .windows2011:return (true,"Works on most PCs. PCs that already block the 2011 certificate will refuse this stick.")
        case .thirdParty:return (true,"Signed for Secure Boot. Some laptops need “Allow third-party UEFI CA” turned on.")
        case .unsigned:return (false,"The boot file isn’t signed. Turn Secure Boot off on the PC.")
        case .unknown:return nil
        }
    }

    /// Why Start can't be pressed yet, or nil.
    var blocker:String? {
        if make == .image {
            if inspecting {return "Checking the image…"}
            if image==nil {return "Choose an image to start."}
            if mode == .exact,!exactWorks,!options.ffu {return "This ISO isn’t made to start a PC from USB."}
        }
        if make == .msdos,options.dosSource==nil {return "Choose your MS-DOS files."}
        if chosen.isEmpty {return sticks.isEmpty ? "Plug in a USB stick.":"Choose at least one USB stick."}
        if let p=accountProblem(options.username),options.windows {return "Account name: "+p}
        do {try options.validate()} catch {return error.localizedDescription}
        return nil
    }

    // MARK: Writing

    func confirm() {
        if let why=blocker {notice=Notice(title:"Not ready yet",text:why);return}
        guard let stick=chosen.first else {return}
        if let job=options.deployment {
            do {guard try prepare(job,stick.drive) else {return}} catch {notice=Notice(title:"Can’t start",text:error.localizedDescription);return}
        }
        typed="";panel = .confirm
    }
    var needsTyping:Bool {chosen.contains{!$0.drive.removable}}
    func start() {
        guard !needsTyping || typed.lowercased()=="erase" else {return}
        panel=nil
        let o=options,source=make == .image ? image:nil,found=inspection
        jobs=chosen.map{Job(stick:$0)};phase = .working;stopping=false;stopped.on=false
        let wantsCheck=bootCheck && make != .empty && o.deployment==nil
        let list=jobs.map(\.stick)
        DispatchQueue.global(qos:.userInitiated).async {
            for stick in list {
                if self.stopped.on {self.edit(stick.id){$0.state = .cancelled;$0.text="Not started. Nothing was erased."};continue}
                stopFlag=Progress(totalUnitCount:1);if self.stopped.on {stopFlag.cancel()}
                self.edit(stick.id){$0.state = .working;$0.text="Starting…"}
                let report:Report={text,part in self.edit(stick.id){$0.text=text;$0.progress=part}}
                do {
                    try self.write(stick.drive,source,o,report) {written in
                        guard wantsCheck,!self.stopped.on else {return}
                        self.edit(stick.id){$0.checking=true}
                        let result=Self.check(stick.drive,written,o,found,source,report)
                        self.edit(stick.id){$0.boot=result;$0.checking=false}
                        // Skipping the check must not cancel the other sticks.
                        stopFlag=Progress(totalUnitCount:1)
                    }
                    self.edit(stick.id){$0.state = .done;$0.text="Ready";$0.progress=1}
                } catch {
                    let cancelled=stopFlag.isCancelled
                    self.edit(stick.id){$0.state=cancelled ? .cancelled:.failed;$0.text=cancelled ? "Stopped. This stick is incomplete, so write it again before using it.":error.localizedDescription;$0.checking=false}
                }
            }
            DispatchQueue.main.async {
                self.phase = .done;self.stopping=false
                NSApp.requestUserAttention(.informationalRequest);NSSound(named:"Glass")?.play()
            }
        }
    }
    /// Boots the written image when it is byte-identical to the stick, otherwise the stick itself.
    static func check(_ d:Drive,_ written:URL?,_ o:Options,_ found:Inspection?,_ source:URL?,_ report:Report)->BootResult {
        if let f=found,f.arm,!f.intel {return BootResult(outcome:.unsure,summary:"This is for Arm PCs, which the boot check can’t imitate.",screen:nil)}
        var c=BootCheck()
        c.shell=source?.lastPathComponent.lowercased().hasPrefix("uefi-shell")==true
        if o.windows {c.memory=3072;c.limit=420}
        let dos=o.mode == .dos || o.mode == .msdos
        let firmware=dos ? [false]:o.windows && !o.bios ? [true]:[true,false]
        let needsAll=o.windows && o.bios
        var last:BootResult?
        do {
            let fd:Int32?
            if written==nil {report("Asking to read the stick…",nil);fd=try openForReading(d)} else {fd=nil}
            defer {if let fd {close(fd)}}
            for uefi in firmware {
                c.uefi=uefi
                let r=try c.run(image:written,descriptor:fd,report)
                if stopFlag.isCancelled {return r}
                if needsAll ? r.outcome != .passed:r.outcome == .passed {return r}
                if last==nil || r.outcome == .unsure || needsAll {last=r}
            }
        } catch {return BootResult(outcome:.unsure,summary:"The boot check couldn’t run. "+error.localizedDescription,screen:nil)}
        return last!
    }
    private func edit(_ id:String,_ change:@escaping(inout Job)->Void) {
        DispatchQueue.main.async {
            guard let i=self.jobs.firstIndex(where:{$0.id==id}) else {return}
            let before=self.jobs[i].text
            change(&self.jobs[i])
            let now=self.jobs[i].text
            if now != before {self.log+="\(self.jobs[i].stick.drive.name) (\(id)): \(now)\n"}
        }
    }
    func stop() {stopping=true;stopped.on=true;stopFlag.cancel()}
    func skipCheck() {stopFlag.cancel()}
    func again() {phase = .setup;jobs=[];selected=[];refresh()}

    // MARK: Windows virtual PC jobs

    private func prepare(_ t:Deployment,_ d:Drive)throws->Bool {
        guard d.block==512 else {throw Failure("Choose a drive with 512-byte sectors.")}
        if t == .portable {
            guard d.bytes>=32_000_000_000 else {throw Failure("Windows To Go needs a drive of at least 32 GB.")}
            guard let image else {return false}
            options.peISO=image;options.lab=false
        } else {
            if t == .refs && d.removable {throw Failure("ReFS needs an external SSD or hard disk, not a USB stick.")}
            let p=NSOpenPanel();p.allowedContentTypes=[UTType(filenameExtension:"iso")!]
            p.message=t.rawValue+" runs Windows in an offline virtual PC. Choose a trusted 64-bit Windows ISO."
            guard p.runModal() == .OK,let iso=p.url?.resolvingSymlinksInPath() else {return false}
            try isolatedLocation(iso,d);options.peISO=iso
        }
        guard let folder=try workspace(neededFor(t,d.bytes,image),d) else {return false}
        options.workVolume=folder
        return true
    }
    private func workspace(_ bytes:Int64,_ d:Drive)throws->URL? {
        if (try? requireSpace(fm.temporaryDirectory,bytes)) != nil {return fm.temporaryDirectory}
        let p=NSOpenPanel();p.canChooseFiles=false;p.canChooseDirectories=true;p.canCreateDirectories=true
        p.message="This needs "+sizeText(bytes+256*MiB)+" of temporary space. Choose a folder on another drive."
        guard p.runModal() == .OK,let u=p.url?.resolvingSymlinksInPath() else {return nil}
        try isolatedLocation(u,d);try requireSpace(u,bytes)
        let volume=try u.resourceValues(forKeys:[.volumeURLKey]).volume?.path ?? u.path
        guard (try disk(volume)["FilesystemType"] as? String)?.lowercased()=="apfs" else {throw Failure("The folder must be on an APFS drive.")}
        return u
    }

    // MARK: Other jobs

    func background(_ name:String,_ work:@escaping(@escaping Report)throws->Void,then:(()->Void)?=nil) {
        task=(name,"Starting…",nil);stopFlag=Progress(totalUnitCount:1)
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result {try work {text,part in DispatchQueue.main.async {if self.task != nil {self.task=(name,text,part)}}}}
            DispatchQueue.main.async {
                self.task=nil
                switch result {
                case .success:self.log+=name+": done\n";then?()
                case .failure(let e):
                    self.log+=name+": "+e.localizedDescription+"\n"
                    if !stopFlag.isCancelled {self.notice=Notice(title:name+" didn’t finish",text:e.localizedDescription)}
                }
            }
        }
    }
    func checksums() {
        guard let u=image else {return}
        var text=""
        background("Computing checksums",{text=try digest(u,$0)}) {self.sums=text;self.panel = .checksums}
    }
    func backup(_ stick:Stick) {
        let p=NSSavePanel();p.nameFieldStringValue=stick.drive.name+".img"
        p.message="End the name with .img, .vhd, .vhdx or .ffu to choose the format."
        guard p.runModal() == .OK,let u=p.url else {return}
        let d=stick.drive
        guard u.pathExtension.lowercased()=="ffu" else {
            background("Backing up "+d.name,{r in r("Reading the stick…",nil);try saveBackup(d,u,r)}) {self.notice=Notice(title:"Backup saved",text:u.lastPathComponent)}
            return
        }
        do {
            guard !fm.fileExists(atPath:u.path) else {throw Failure("Choose a new file name.")}
            guard try prepare(.capture,d) else {return}
            let o=options
            background("Backing up "+d.name,{r in
                let temp=o.workVolume!.appendingPathComponent(UUID().uuidString)
                try fm.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                defer {try? fm.removeItem(at:temp)}
                _=try deploy(d,.capture,o,nil,temp,r,u)
            }) {self.notice=Notice(title:"Backup saved",text:u.lastPathComponent)}
        } catch {notice=Notice(title:"Can’t back up",text:error.localizedDescription)}
    }
    func save(_ link:URL,size:Int64?=nil,checks:Set<String>=[],iso:Bool) {
        let p=NSSavePanel();p.nameFieldStringValue=link.lastPathComponent.isEmpty ? "image.iso":link.lastPathComponent
        p.message=checks.isEmpty ? "The publisher gave no checksum, so StickBoot can’t confirm this download.":"StickBoot will check this download against the publisher’s checksum."
        guard p.runModal() == .OK,let out=p.url else {return}
        guard !fm.fileExists(atPath:out.path) else {notice=Notice(title:"That file already exists",text:"Choose a new name.");return}
        let dir=out.deletingLastPathComponent().resolvingSymlinksInPath()
        background("Downloading "+out.lastPathComponent,{r in
            let temp=dir.appendingPathComponent(".stickboot-"+UUID().uuidString)
            try fm.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            defer {try? fm.removeItem(at:temp)}
            let file=temp.appendingPathComponent("image")
            let free=Int64(try dir.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0)-300*MiB
            try downloadImage(link,file,free,size,checks,iso,r)
            try fm.moveItem(at:file,to:out)
        }) {self.open(out)}
    }
}
