// GPL-3.0-or-later. The window.
import SwiftUI

struct Root:View {
    @ObservedObject var studio:Studio
    var body:some View {
        VStack(spacing:0) {
            switch studio.phase {
            case .setup:Setup(studio:studio)
            case .working,.done:Results(studio:studio)
            }
            if let t=studio.task {Divider();TaskBar(studio:studio,name:t.name,text:t.text,progress:t.progress)}
        }
        .frame(minWidth:560,idealWidth:600,minHeight:560,idealHeight:720)
        .sheet(item:$studio.panel) {panel in
            switch panel {
            case .confirm:Confirm(studio:studio)
            case .checksums:Checksums(studio:studio)
            case .windowsDownload:WindowsDownload(studio:studio)
            case .shellDownload:ShellDownload(studio:studio)
            case .link:LinkDownload(studio:studio)
            }
        }
        .alert(item:$studio.notice) {Alert(title:Text($0.title),message:Text($0.text))}
        .onAppear {studio.watch()}
    }
}

// MARK: Setup

struct Setup:View {
    @ObservedObject var studio:Studio
    var body:some View {
        VStack(spacing:0) {
            Form {
                Section {What(studio:studio)}
                Section {Sticks(studio:studio)} header: {
                    HStack {
                        Text("Write to")
                        Spacer()
                        if studio.sticks.count>1,!studio.single {
                            Button(studio.selected.count==studio.sticks.count ? "Select none":"Select all") {
                                studio.selected=studio.selected.count==studio.sticks.count ? []:Set(studio.sticks.filter{$0.drive.removable}.map(\.id))
                            }.buttonStyle(.link).font(.callout)
                        }
                    }
                }
                if studio.make == .image,let found=studio.inspection {HowItBoots(studio:studio,found:found)}
                if studio.options.windows,studio.mode != .exact {WindowsChoices(studio:studio)}
                if studio.make != .image {Format(studio:studio)}
                Advanced(studio:studio)
            }
            .formStyle(.grouped)
            .disabled(studio.task != nil)
            Divider()
            HStack {
                Text(studio.blocker ?? summary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button(action:studio.confirm) {
                    Text(studio.chosen.count>1 ? "Erase and Write \(studio.chosen.count) Sticks…":"Erase and Write…").frame(minWidth:120)
                }
                .controlSize(.large).buttonStyle(.borderedProminent)
                .disabled(studio.blocker != nil || studio.busy)
            }.padding(16)
        }
        .onDrop(of:[.fileURL],isTargeted:nil) {items in
            _=items.first?.loadObject(ofClass:URL.self) {u,_ in if let u {DispatchQueue.main.async {studio.open(u)}}}
            return true
        }
    }
    var summary:String {studio.bootCheck && studio.make != .empty && !studio.single ? "Written, read back, then test-started.":"Written, then read back to check it."}
}

struct What:View {
    @ObservedObject var studio:Studio
    var body:some View {
        HStack(spacing:14) {
            Image(systemName:icon).font(.system(size:30,weight:.light)).foregroundStyle(.tint).frame(width:44,height:44)
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.title3.weight(.semibold)).lineLimit(2)
                Text(detail).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength:8)
            if studio.inspecting {ProgressView().controlSize(.small)}
            Menu(studio.image==nil && studio.make == .image ? "Choose Image":"Change") {
                Button("Open Image…",action:studio.browse)
                Divider()
                Button("Download Windows…") {studio.panel = .windowsDownload}
                Button("Download UEFI Shell…") {studio.panel = .shellDownload}
                Button("Download from Link…") {studio.panel = .link}
                Divider()
                Button("Empty Stick (Format Only)") {studio.setMake(.empty)}
                Button("FreeDOS") {studio.setMake(.freedos)}
                Button("MS-DOS…") {studio.setMake(.msdos);studio.chooseDOSFolder()}
            } primaryAction: {studio.browse()}
            .fixedSize()
        }.padding(.vertical,6)
        if studio.image != nil {
            LabeledContent("File") {
                HStack(spacing:10) {
                    Text(studio.image!.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Button("Checksums…",action:studio.checksums).buttonStyle(.link)
                }
            }
        }
    }
    var icon:String {
        switch studio.make {
        case .image:return studio.inspection?.kind == .windows ? "macwindow":studio.image==nil ? "square.and.arrow.down":"opticaldisc"
        case .empty:return "externaldrive"
        default:return "terminal"
        }
    }
    var title:String {
        switch studio.make {
        case .image:return studio.inspection?.title ?? studio.image?.deletingPathExtension().lastPathComponent ?? "Drop an ISO here"
        case .empty:return "Empty stick"
        case .freedos:return "FreeDOS"
        case .msdos:return "MS-DOS"
        }
    }
    var detail:String {
        switch studio.make {
        case .image:return studio.inspecting ? "Checking what this is…":studio.inspection?.detail ?? "Windows, Linux or any disk image"
        case .empty:return "Turn a boot stick back into normal storage"
        case .freedos:return "For BIOS updates and old tools"
        case .msdos:return studio.options.dosSource.map{"Files from “\($0.lastPathComponent)”"} ?? "Needs your own MS-DOS 7.1 files"
        }
    }
}

struct Sticks:View {
    @ObservedObject var studio:Studio
    var body:some View {
        if studio.sticks.isEmpty {
            HStack(spacing:10) {
                Image(systemName:"cable.connector").foregroundStyle(.secondary)
                Text("Plug in a USB stick. It will appear here.").foregroundStyle(.secondary)
            }.padding(.vertical,4)
        }
        ForEach(studio.sticks) {stick in
            let on=studio.selected.contains(stick.id)
            HStack(spacing:12) {
                Toggle(isOn:Binding(get:{on},set:{_ in studio.toggle(stick)})) {
                    VStack(alignment:.leading,spacing:2) {
                        Text(stick.drive.name)
                        Text("\(sizeText(stick.drive.bytes)), \(stick.contents)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.toggleStyle(.checkbox)
                Spacer()
                if on {Label("Will be erased",systemImage:"exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)}
                Menu {Button("Back Up First…") {studio.backup(stick)}} label:{Image(systemName:"ellipsis.circle")}
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More for \(stick.drive.name)")
            }.padding(.vertical,2)
        }
    }
}

struct HowItBoots:View {
    @ObservedObject var studio:Studio
    let found:Inspection
    var body:some View {
        Section("Starting up") {
            if studio.modes.count>1 {
                Picker("Write as",selection:Binding(get:{studio.mode},set:studio.setMode)) {ForEach(studio.modes) {Text($0.rawValue).tag($0)}}
            }
            if studio.mode == .installer || studio.options.linux,found.bios || studio.options.linux {
                Picker("Works on",selection:Binding(get:{studio.target},set:studio.setTarget)) {ForEach(Target.allCases) {Text($0.rawValue).tag($0)}}
            }
            if studio.mode == .portable,!studio.editions.isEmpty {
                Picker("Edition",selection:$studio.options.edition) {ForEach(studio.editions,id:\.0) {Text($0.1).tag($0.0)}}
            }
            if let s=studio.secureBoot {
                Label {
                    VStack(alignment:.leading,spacing:2) {
                        Text("Secure Boot")
                        Text(s.text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                } icon: {Image(systemName:s.good ? "lock":"lock.open").foregroundStyle(s.good ? Color.green:.orange)}
            }
            if found.newBootFiles,found.signer != .windows2023,studio.mode == .installer {
                Toggle(isOn:$studio.options.newBootFiles) {
                    Text("Use the newer 2023 boot files")
                    Text("For PCs that refuse older Windows sticks.")
                }
            }
            if !studio.single {
                Toggle(isOn:$studio.bootCheck) {
                    Text("Test that it starts")
                    Text("Starts the finished stick in a virtual PC on this Mac.")
                }
            }
        }
    }
}

struct WindowsChoices:View {
    @ObservedObject var studio:Studio
    var body:some View {
        Section("Windows setup") {
            if let custom=studio.options.custom {
                LabeledContent("Answer file") {
                    HStack {Text(custom.lastPathComponent).foregroundStyle(.secondary);Button("Remove") {studio.options.custom=nil}}
                }
            } else {
                if studio.mode == .installer {
                    Toggle(isOn:$studio.options.lab) {
                        Text("Skip the hardware check")
                        Text("Installs without TPM 2.0, Secure Boot or 4 GB of memory. Microsoft may not support the PC.")
                    }
                }
                Toggle("Allow setup without a Microsoft account",isOn:$studio.options.offline)
                LabeledContent {
                    TextField("",text:$studio.options.username,prompt:Text("Optional")).labelsHidden().frame(width:200)
                } label: {
                    Text("Create a local account")
                    Text(accountProblem(studio.options.username) ?? "Windows asks for a password at first sign-in.").foregroundStyle(accountProblem(studio.options.username)==nil ? Color.secondary:.red)
                }
                Toggle("Skip the privacy questions",isOn:$studio.options.privacy)
                Toggle("Don’t encrypt the drive automatically",isOn:$studio.options.noBitLocker)
                Toggle(isOn:$studio.options.fewerExtras) {
                    Text("Leave out extras")
                    Text("Removes OneDrive, Outlook and Teams, and turns off Copilot, news and ads.")
                }
                Toggle("Use this Mac’s region",isOn:$studio.options.regional)
                Button("Use My Own Answer File…",action:studio.chooseAnswerFile)
            }
        }
    }
}

struct Format:View {
    @ObservedObject var studio:Studio
    let systems=[("ExFAT","exFAT (Mac and Windows)"),("FAT32","FAT32 (works everywhere)"),("NTFS","NTFS (Windows)"),("UDF","UDF"),("ext4","ext4 (Linux)"),("ext3","ext3"),("ext2","ext2"),("ReFS","ReFS (experimental)")]
    var body:some View {
        Section("Format") {
            TextField("Name",text:Binding(get:{studio.options.label},set:{studio.options.label=$0.uppercased()}))
            if studio.make == .empty {
                Picker("Type",selection:$studio.options.fs) {ForEach(systems,id:\.0) {Text($0.1).tag($0.0)}}
            }
            if studio.make != .empty {
                Toggle(isOn:$studio.bootCheck) {
                    Text("Test that it starts")
                    Text("Starts the finished stick in a virtual PC on this Mac.")
                }
            }
        }
    }
}

struct Advanced:View {
    @ObservedObject var studio:Studio
    @StateObject private var open=Flag()
    var o:Options {studio.options}
    var formats:Bool {!o.rawMode && !o.ffu}
    var body:some View {
        Section {
            DisclosureGroup("More options",isExpanded:$open.on) {
                if formats,studio.make == .image {
                    TextField("Stick name",text:Binding(get:{o.label},set:{studio.options.label=$0.uppercased()}))
                    if !o.portable {Picker("File system",selection:$studio.options.fs) {Text("FAT32").tag("FAT32");Text("NTFS").tag("NTFS")}}
                }
                if formats,o.mode == .iso || o.mode == .none {
                    Picker("Partition table",selection:$studio.options.gpt) {Text("GPT").tag(true);if !(o.bios && o.windows) {Text("MBR").tag(false)} else {Text("MBR (needed for older PCs)").tag(false)}}
                        .disabled(o.bios && o.windows)
                }
                if formats,o.fs=="FAT32" || o.fs=="NTFS" {
                    Picker("Cluster size",selection:$studio.options.cluster) {
                        Text("Default").tag(0)
                        ForEach([4096,8192,16384,32768,65536],id:\.self) {Text("\($0/1024) KB").tag($0)}
                    }
                }
                if formats {
                    Toggle("Quick format",isOn:$studio.options.quick)
                    Toggle("Add a name and icon for Windows",isOn:$studio.options.icon)
                }
                if o.bios || o.mode == .dos || o.mode == .msdos {Toggle("Extra fixes for very old BIOSes",isOn:$studio.options.legacy)}
                if o.windows,!o.portable {
                    Toggle(isOn:$studio.options.validation) {Text("Check files every time it starts");Text("Slower to start. Warns if the stick has gone bad.")}
                }
                Picker("Test the stick first",selection:Binding(get:{o.scan ? o.passes:0},set:{studio.options.scan=$0>0;studio.options.passes=max(1,$0)})) {
                    Text("No").tag(0);Text("Read once").tag(1);Text("Read twice").tag(2);Text("Fill it completely (finds fake sizes)").tag(5)
                }
                Toggle(isOn:$studio.showHardDrives) {Text("Show external hard drives");Text("Be careful: backup drives will appear in the list too.")}
            }
        }
    }
}
final class Flag:ObservableObject {@Published var on=false}

// MARK: Confirm

struct Confirm:View {
    @ObservedObject var studio:Studio
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(studio.chosen.count==1 ? "Erase this stick?":"Erase these \(studio.chosen.count) sticks?").font(.title2.weight(.semibold))
            VStack(alignment:.leading,spacing:10) {
                ForEach(studio.chosen) {s in
                    HStack(alignment:.top,spacing:10) {
                        Image(systemName:s.drive.removable ? "externaldrive":"externaldrive.badge.exclamationmark").foregroundStyle(.orange)
                        VStack(alignment:.leading,spacing:2) {
                            Text("\(s.drive.name), \(sizeText(s.drive.bytes))").fontWeight(.medium)
                            Text(s.contents).font(.callout).foregroundStyle(.secondary)
                            if !s.drive.removable {Text("This is a hard drive, not a USB stick.").font(.callout).foregroundStyle(.red)}
                        }
                    }
                }
            }
            Text("Everything on \(studio.chosen.count==1 ? "it":"them") will be deleted. This can’t be undone.")
            if studio.needsTyping {TextField("Type ERASE to continue",text:$studio.typed).textFieldStyle(.roundedBorder)}
            HStack {
                Spacer()
                Button("Cancel",role:.cancel) {studio.panel=nil}.keyboardShortcut(.cancelAction)
                Button("Erase and Write",role:.destructive,action:studio.start).disabled(studio.needsTyping && studio.typed.lowercased() != "erase")
            }
        }.padding(22).frame(width:430)
    }
}

// MARK: Progress and results

struct Results:View {
    @ObservedObject var studio:Studio
    var failures:Int {studio.jobs.filter{$0.state != .done || $0.boot?.outcome == .failed}.count}
    var heading:String {
        if studio.phase == .working {return studio.jobs.count==1 ? "Making your stick":"Making \(studio.jobs.count) sticks"}
        if failures==0 {return studio.jobs.count==1 ? "Your stick is ready":"Your sticks are ready"}
        return failures==studio.jobs.count ? (failures==1 ? "This stick isn’t ready":"No sticks are ready"):"\(studio.jobs.count-failures) of \(studio.jobs.count) sticks are ready"
    }
    var body:some View {
        VStack(spacing:0) {
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    Text(heading).font(.largeTitle.weight(.semibold)).padding(.bottom,2)
                    ForEach(studio.jobs) {JobCard(studio:studio,job:$0)}
                    if studio.phase == .done,failures<studio.jobs.count,studio.make != .empty {HowToStart()}
                }.padding(24).frame(maxWidth:.infinity,alignment:.leading)
            }
            Divider()
            HStack {
                if studio.phase == .working {
                    Text(studio.stopping ? "Stopping after this step…":"Keep the sticks plugged in.").foregroundStyle(.secondary)
                    Spacer()
                    if studio.jobs.contains(where:\.checking) {Button("Skip Test",action:studio.skipCheck)}
                    else {Button("Stop",action:studio.stop).disabled(studio.stopping)}
                } else {
                    Text("Ready sticks are ejected. You can unplug them.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Make Another",action:studio.again).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }.controlSize(.large).padding(16)
        }
    }
}
struct JobCard:View {
    @ObservedObject var studio:Studio
    let job:Job
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:10) {
                symbol.font(.title2)
                VStack(alignment:.leading,spacing:2) {
                    Text(job.stick.drive.name).font(.headline)
                    if job.state != .done {Text(job.text).foregroundStyle(job.state == .failed ? Color.red:.secondary).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)}
                }
                Spacer()
                if job.state == .working,let p=job.progress,!job.checking {Text("\(Int(p*100))%").monospacedDigit().foregroundStyle(.secondary)}
            }
            if job.state == .working {
                if let p=job.progress,!job.checking {ProgressView(value:p)} else {ProgressView().progressViewStyle(.linear)}
            }
            if job.state == .done {
                Row(icon:"checkmark.circle.fill",color:.green,title:"Written",text:studio.options.mode == .none ? "Formatted and ready to use.":"Everything was read back and matches.")
                if let b=job.boot {
                    Row(icon:b.outcome == .passed ? "checkmark.circle.fill":b.outcome == .failed ? "xmark.octagon.fill":"questionmark.circle.fill",color:b.outcome == .passed ? .green:b.outcome == .failed ? .red:.orange,title:b.outcome == .passed ? "Starts in a virtual PC":b.outcome == .failed ? "Didn’t start in a virtual PC":"Start not confirmed",text:b.summary)
                    if let d=b.screen,let i=NSImage(data:d) {
                        Image(nsImage:i).resizable().aspectRatio(contentMode:.fit).frame(maxWidth:.infinity,maxHeight:230).background(.black).clipShape(RoundedRectangle(cornerRadius:8)).accessibilityLabel("Screen of the virtual PC")
                    }
                }
                if let s=studio.secureBoot {Row(icon:s.good ? "lock.fill":"lock.open.fill",color:s.good ? .secondary:.orange,title:"Secure Boot",text:s.text)}
            }
        }
        .padding(16).background(.background.secondary,in:RoundedRectangle(cornerRadius:12))
        .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(.separator))
    }
    @ViewBuilder var symbol:some View {
        switch job.state {
        case .waiting:Image(systemName:"clock").foregroundStyle(.secondary)
        case .working:Image(systemName:"externaldrive").foregroundStyle(.tint)
        case .done:job.boot?.outcome == .failed ? Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange):Image(systemName:"checkmark.circle.fill").foregroundStyle(.green)
        case .failed:Image(systemName:"xmark.octagon.fill").foregroundStyle(.red)
        case .cancelled:Image(systemName:"minus.circle.fill").foregroundStyle(.orange)
        }
    }
}
struct Row:View {
    let icon:String,color:Color,title:String,text:String
    var body:some View {
        HStack(alignment:.firstTextBaseline,spacing:10) {
            Image(systemName:icon).foregroundStyle(color).frame(width:18)
            VStack(alignment:.leading,spacing:1) {
                Text(title)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}
struct HowToStart:View {
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Text("On the PC").font(.headline)
            Text("Plug in the stick, turn the PC on and tap its boot menu key until a list appears. Then choose the USB stick.")
            Text("Dell and Lenovo: F12. HP: F9. Asus: F8 or Esc. Acer: F12. MSI: F11.").foregroundStyle(.secondary)
        }.padding(.top,8)
    }
}
struct TaskBar:View {
    @ObservedObject var studio:Studio
    let name:String,text:String,progress:Double?
    var body:some View {
        HStack(spacing:14) {
            VStack(alignment:.leading,spacing:4) {
                Text(name).fontWeight(.medium).lineLimit(1)
                if let progress {ProgressView(value:progress)} else {ProgressView().progressViewStyle(.linear)}
                Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Button("Stop") {stopFlag.cancel()}
        }.padding(16)
    }
}
