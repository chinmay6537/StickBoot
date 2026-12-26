import SwiftUI
// Renders each screen to a PNG with made-up sticks. The windows sit behind the desktop picture, so nothing appears on screen.
@main struct Shots {
    static func stick(_ n:Int,_ name:String,_ gb:Int64,_ contents:String,_ removable:Bool=true)->Stick {
        let id="disk\(n)"
        return Stick(drive:try! Drive(id,["MediaName":name,"DeviceTreePath":"Demo","DeviceIdentifier":id,"Internal":false,"Removable":removable,"WholeDisk":true,"Writable":true,"BusProtocol":"USB","VirtualOrPhysical":"Physical","TotalSize":gb*1_000_000_000,"DeviceBlockSize":Int64(512)],1,!removable),contents:contents)
    }
    static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.prohibited)
        let out=URL(fileURLWithPath:CommandLine.arguments[1]),dark=CommandLine.arguments.contains("dark")
        let sticks=[stick(91,"SanDisk Ultra",32,"“PHOTOS”, 11.4 GB used"),stick(92,"Kingston DataTraveler",64,"“Untitled”, 2 MB used")]
        func shot(_ name:String,_ height:CGFloat=760,_ view:(Studio)->AnyView,_ set:(Studio)->Void) {
            let s=Studio();s.sticks=sticks;set(s)
            let w=NSWindow(contentRect:NSRect(x:100,y:100,width:600,height:height),styleMask:[.titled],backing:.buffered,defer:false)
            w.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
            w.level=NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow))-1);w.ignoresMouseEvents=true
            let host=NSHostingView(rootView:view(s).frame(width:600).background(Color(nsColor:.windowBackgroundColor)));w.contentView=host
            w.orderBack(nil);host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until:Date().addingTimeInterval(0.7))
            let r=host.bitmapImageRepForCachingDisplay(in:host.bounds)!;host.cacheDisplay(in:host.bounds,to:r)
            try! r.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent(name+(dark ? "-dark":"")+".png"));w.orderOut(nil)
        }
        func windows(_ s:Studio) {
            var i=Inspection();i.kind = .windows;i.title="Windows 11";i.detail="7.9 GB, Intel and AMD, build 26200";i.signer = .windows2011;i.newBootFiles=true;i.bios=true;i.intel=true
            s.image=URL(fileURLWithPath:"/Demo/Win11_25H2_English_x64.iso");s.inspection=i;s.suggest(i,s.image!)
        }
        let boot=(try? Data(contentsOf:out.appendingPathComponent("dos.png")))
        shot("start",560,{AnyView(Setup(studio:$0))}) {_ in}
        shot("windows",1180,{AnyView(Setup(studio:$0))}) {s in windows(s);s.selected=["disk91","disk92"]}
        shot("confirm",330,{AnyView(Confirm(studio:$0))}) {s in s.selected=["disk91","disk92"]}
        shot("working",560,{AnyView(Results(studio:$0))}) {s in
            windows(s);s.phase = .working
            var a=Job(stick:sticks[0]);a.state = .working;a.text="Copying Windows files";a.progress=0.46
            s.jobs=[a,Job(stick:sticks[1])]
        }
        shot("done",900,{AnyView(Results(studio:$0))}) {s in
            s.setMake(.freedos);s.phase = .done
            var a=Job(stick:sticks[0]);a.state = .done;a.text="Ready";a.boot=BootResult(outcome:.passed,summary:"The system started.",screen:boot)
            var b=Job(stick:sticks[1]);b.state = .failed;b.text="Read-back verification failed.\nThis stick may be damaged."
            s.jobs=[a,b]
        }
    }
}
