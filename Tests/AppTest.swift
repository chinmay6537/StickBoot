import SwiftUI
// The app's own decisions, with a stand-in for writing. No USB drives are opened.
@main struct AppTest {
    static func ok(_ v:Bool,_ what:String) {if !v {print("FAIL",what);exit(1)}}
    static func wait(_ what:String,_ seconds:Double=20,_ done:()->Bool) {
        let end=Date().addingTimeInterval(seconds);while !done() {if Date()>end {print("FAIL timeout",what);exit(1)};RunLoop.main.run(until:Date().addingTimeInterval(0.05))}
    }
    static func stick(_ n:Int,_ removable:Bool=true)->Stick {
        let id="disk\(n)"
        return Stick(drive:try! Drive(id,["MediaName":"Test \(n)","DeviceTreePath":"T","DeviceIdentifier":id,"Internal":false,"Removable":removable,"WholeDisk":true,"Writable":true,"BusProtocol":"USB","VirtualOrPhysical":"Physical","TotalSize":Int64(8_000_000_000),"DeviceBlockSize":Int64(512)],1,!removable),contents:"x")
    }
    static func studio(_ n:Int)->Studio {let s=Studio();s.sticks=(900..<900+n).map{stick($0)};s.selected=Set(s.sticks.map(\.id));s.setMake(.freedos);s.bootCheck=false;return s}
    static func main() {
        setvbuf(stdout,nil,_IONBF,0);_=NSApplication.shared
        // Real writing refuses a drive that isn't there, and the next stick still gets its turn.
        var s=studio(2);s.start();wait("missing drives"){s.phase == .done}
        ok(s.jobs.allSatisfy{$0.state == .failed && !$0.text.isEmpty},"missing drives must fail")
        // One failure doesn't stop the others.
        s=studio(3);s.write={d,_,_,r,_ in r("Writing",0.5);if d.id=="disk901" {throw Failure("bad stick")}}
        s.start();wait("queue"){s.phase == .done};ok(s.jobs.map(\.state)==[.done,.failed,.done],"queue \(s.jobs.map(\.state))")
        // Stop ends the current stick and leaves the rest alone.
        s=studio(3);var touched=[String]()
        s.write={d,_,_,_,_ in touched.append(d.id);while !stopFlag.isCancelled {usleep(20000)};try stopCheck()}
        s.start();wait("start"){touched.count==1};s.stop();wait("stop"){s.phase == .done}
        ok(touched==["disk900"] && s.jobs.allSatisfy{$0.state == .cancelled},"stop \(touched)")
        // Stop pressed as a stick finishes must still spare the next ones.
        s=studio(2);touched=[];s.bootCheck=true
        s.write={d,_,_,_,check in touched.append(d.id);while !stopFlag.isCancelled {usleep(20000)};try check(nil)}
        s.start();wait("start 2"){touched.count==1};s.stop();wait("late stop"){s.phase == .done}
        ok(touched==["disk900"] && s.jobs[1].state == .cancelled,"late stop \(touched)")
        // Skipping a boot test only skips that test.
        let blank=fm.temporaryDirectory.appendingPathComponent("skip-\(UUID().uuidString).img");try! sparse(blank,64*MiB);defer{try? fm.removeItem(at:blank)}
        s=studio(2);s.bootCheck=true;s.write={_,_,_,_,check in try check(blank)}
        s.start();wait("checking"){s.jobs[0].checking && s.jobs[0].text.contains("virtual")};s.skipCheck();wait("second"){s.jobs[1].checking};ok(s.jobs[0].state == .done && s.jobs[0].boot?.outcome == .unsure,"skip")
        s.skipCheck();wait("skip both",40){s.phase == .done};ok(s.jobs.allSatisfy{$0.state == .done},"skip all \(s.jobs.map(\.text))")
        // Erasing a hard drive needs the typed word.
        s=studio(0);s.sticks=[stick(905,false)];s.selected=["disk905"];s.write={_,_,_,_,_ in};s.start();ok(s.phase == .setup,"typed word");s.typed="Erase";s.start();wait("typed"){s.phase == .done}
        // Choices follow the image.
        s=studio(1);s.make = .image;s.image=URL(fileURLWithPath:"/x/w.iso");var i=Inspection();i.kind = .windows;i.intel=true;i.signer = .windows2011;s.inspection=i;s.suggest(i,s.image!)
        ok(s.options.windows && s.options.gpt && s.options.fs=="FAT32" && !s.modes.contains(.exact) && s.blocker==nil,"windows")
        ok(s.secureBoot!.text.contains("2011"),"secure boot");s.options.validation=true;ok(s.secureBoot!.text.contains("third-party"),"secure boot with loader")
        i.tooBigForFAT=true;s.inspection=i;s.suggest(i,s.image!);ok(s.options.fs=="NTFS","big file");s.setMode(.portable);s.setMode(.installer);ok(s.options.fs=="NTFS","big file after switching")
        i=Inspection();i.kind = .linux;i.hybrid=true;i.liveFiles=true;s.inspection=i;s.suggest(i,s.image!);ok(s.mode == .exact && s.modes.count==3,"linux")
        s.setMode(.persistent);ok(s.options.linux && s.options.persist && s.mode == .persistent,"persistent")
        i=Inspection();s.inspection=i;s.suggest(i,s.image!);ok(s.blocker?.contains("isn’t made") == true,"plain ISO must be refused")
        s.setMake(.msdos);ok(s.blocker != nil,"MS-DOS files")
        s=studio(0);ok(s.blocker != nil,"no stick")
        print("PASS app")
    }
}
