import Foundation
// Starts small real images in the virtual PC. No USB drives are opened.
@main struct BootTest {
    static func main()throws {
        setvbuf(stdout,nil,_IONBF,0)
        precondition(readScreen("BdsDxe: failed to load Boot0001")!.0 == .failed)
        precondition(readScreen("GNU GRUB  version 2.12")!.0 == .passed)
        precondition(readScreen("Windows Setup\nInstall now")!.0 == .passed)
        precondition(readScreen("Shell>")!.0 == .failed && readScreen("Shell>",shell:true)!.0 == .passed && readScreen("Loading")==nil)
        let which=CommandLine.arguments[1]
        let dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false);defer{try? fm.removeItem(at:dir)}
        let img=dir.appendingPathComponent("stick.img")
        var check=BootCheck();check.limit=30;check.memory=512
        var want=BootOutcome.passed
        switch which {
        case "blank","blank-bios":
            try sparse(img,64*MiB);check.uefi=which=="blank";want = .failed
        case "dos","device":
            var o=Options();o.mode = .dos;o.label="FREEDOS";check.uefi=false
            try dosPrefix(256*MiB,o).write(to:img)
            let f=try FileHandle(forWritingTo:img);try f.truncate(atOffset:UInt64(256*MiB));try f.close()
        case "syslinux":
            let root=dir.appendingPathComponent("iso/isolinux")
            try fm.createDirectory(at:root,withIntermediateDirectories:true)
            try Data("SAY Welcome to the test system\r\nPROMPT 1\r\n".utf8).write(to:root.appendingPathComponent("isolinux.cfg"))
            var o=Options();o.linux=true;o.bios=true;o.fs="FAT32";o.label="TEST";check.uefi=false
            try fm.moveItem(at:makeDisk(256*MiB,root.deletingLastPathComponent(),o,dir){_,_ in},to:img)
        default:fatalError(which)
        }
        let before=try digest(img,{_,_ in},false),began=Date()
        let r:BootResult
        if which=="device" {
            let out=String(decoding:try run("/usr/bin/hdiutil",["attach","-nomount","-readonly","-imagekey","diskimage-class=CRawDiskImage",img.path]),as:UTF8.self)
            let id=String(out.split(whereSeparator:{$0.isWhitespace}).first{$0.hasPrefix("/dev/disk")}!.dropFirst(5))
            defer{_=try? run("/usr/bin/hdiutil",["detach","/dev/"+id])}
            let meta=try disk(id);precondition(meta["VirtualOrPhysical"] as? String=="Virtual")
            let fd=try authorisedRead("/dev/r"+id);defer{close(fd)}
            r=try check.run(descriptor:fd){_,_ in}
        } else {r=try check.run(image:img){_,_ in}}
        print(which,r.outcome,r.summary,Int(Date().timeIntervalSince(began)),"s")
        if let s=r.screen {print(TextReader.shared.text(s).prefix(300));if CommandLine.arguments.count>2 {try s.write(to:URL(fileURLWithPath:CommandLine.arguments[2]))}}
        precondition(r.outcome==want);let after=try digest(img,{_,_ in},false);precondition(before==after,"image changed")
        print("PASS",which)
    }
}
