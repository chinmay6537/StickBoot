// GPL-3.0-or-later. Starts the finished stick in an offline virtual PC and reads what appears on its screen.
import Foundation
import Vision
import ImageIO

enum BootOutcome {case passed,failed,unsure}
struct BootResult {
    let outcome:BootOutcome,summary:String,screen:Data?
}

/// Text recognition confuses these characters in console fonts and adds stray spaces, so compare without them.
func simplified(_ text:String)->String {
    String(text.lowercased().compactMap{c->Character? in
        switch c {
        case "o":return "0"
        case "i","l","|","!":return "1"
        default:return c.isLetter || c.isNumber ? c:nil
        }
    })
}
/// Decides what a screen means. Kept separate from the virtual PC so it can be tested with plain text.
func readScreen(_ text:String,shell:Bool=false)->(BootOutcome,String)? {
    // GRUB greets before it has found anything to start, so its greeting alone proves nothing.
    let s=simplified(text).replacingOccurrences(of:simplified("welcome to grub"),with:"")
    func any(_ words:[String])->Bool {words.contains{s.contains(simplified($0))}}
    if any(["no bootable","not a bootable disk","no boot device","operating system not found","missing operating system","operating system wasn't found","bootmgr is missing","dxe failed to load","failed to boot","remove disks or other media"]) {return (.failed,"The virtual PC found nothing it could start.")}
    // A bare GRUB prompt has the same title as its menu, but means it couldn't find the menu.
    if any(["minimal bash-like","line editing is supported"]) || text.lowercased().contains("grub>") {return (.failed,"GRUB started, but couldn’t find its menu.")}
    if any(["needs to be repaired","0xc00000","kernel panic","grub rescue","security violation","unable to mount root","failed to load ldlinux","need to load the kernel first","error: no such","error: unknown filesystem","error: file","command interpreter"]) {return (.failed,"It started, then stopped with an error.")}
    if any(["interactive shell"]) || text.lowercased().contains("shell>") {return shell ? (.passed,"Reached the UEFI Shell."):(.failed,"The virtual PC found nothing it could start.")}
    if any(["windows setup","install windows","install now","language to install","select language settings","keyboard or input method"]) {return (.passed,"Reached Windows Setup.")}
    if any(["gnu grub","try or install","isolinux","syslinux","boot menu","live system","automatic boot in","press enter to boot","highlighted entry will be"]) {return (.passed,"Reached the start menu.")}
    if any(["freedos kernel","welcome to","localhost login"]) || text.lowercased().contains("login:") {return (.passed,"The system started.")}
    return nil
}

/// The accurate recogniser can take a minute or two to load the first time, so load it early and use the quick one until then.
final class TextReader {
    static let shared=TextReader()
    private let lock=NSLock()
    private var ready=false,started=false
    func warmUp() {
        lock.lock();let go = !started;started=true;lock.unlock()
        guard go else {return}
        DispatchQueue.global(qos:.utility).async {
            guard let c=Self.canvas(200,60) else {return}
            c.setFillColor(CGColor(gray:1,alpha:1));c.fill(CGRect(x:20,y:20,width:60,height:6))
            guard let image=c.makeImage() else {return}
            _=Self.read(image,.accurate)
            self.lock.lock();self.ready=true;self.lock.unlock()
        }
    }
    func text(_ png:Data)->String {
        guard let source=CGImageSourceCreateWithData(png as CFData,nil),let image=CGImageSourceCreateImageAtIndex(source,0,nil),
              let c=Self.canvas(image.width+80,image.height+80) else {return ""}
        // Consoles draw right up to the edge, where recognition drops characters. Add a margin.
        c.draw(image,in:CGRect(x:40,y:40,width:image.width,height:image.height))
        guard let padded=c.makeImage() else {return ""}
        lock.lock();let accurate=ready;lock.unlock()
        return Self.read(padded,accurate ? .accurate:.fast)
    }
    private static func canvas(_ w:Int,_ h:Int)->CGContext? {
        guard let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else {return nil}
        c.setFillColor(CGColor(gray:0,alpha:1));c.fill(CGRect(x:0,y:0,width:w,height:h));return c
    }
    private static func read(_ image:CGImage,_ level:VNRequestTextRecognitionLevel)->String {
        let request=VNRecognizeTextRequest()
        request.recognitionLevel=level;request.usesLanguageCorrection=false;request.recognitionLanguages=["en-US"]
        try? VNImageRequestHandler(cgImage:image).perform([request])
        return (request.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n")
    }
}

/// Opens a stick for reading with the system's own permission dialog. Nothing in this path can write to it.
func openForReading(_ d:Drive)throws->Int32 {
    try d.check()
    return try authorisedRead("/dev/r"+d.id)
}
func receiveDescriptor(_ socket:Int32)->Int32 {
    var byte=[UInt8](repeating:0,count:64),control=[UInt8](repeating:0,count:64),fd:Int32 = -1
    _=byte.withUnsafeMutableBytes{b in control.withUnsafeMutableBytes{c in
        var io=iovec(iov_base:b.baseAddress,iov_len:b.count)
        return withUnsafeMutablePointer(to:&io){v in
            var m=msghdr(msg_name:nil,msg_namelen:0,msg_iov:v,msg_iovlen:1,msg_control:c.baseAddress,msg_controllen:socklen_t(c.count),msg_flags:0)
            let n=recvmsg(socket,&m,0)
            // cmsghdr is 12 bytes on macOS, followed directly by the descriptor.
            if n>=0,m.msg_controllen>=16,c.load(as:cmsghdr.self).cmsg_type==SCM_RIGHTS {fd=c.load(fromByteOffset:12,as:Int32.self)}
            return n
        }
    }}
    return fd
}
func authorisedRead(_ path:String)throws->Int32 {
    let own=open(path,O_RDONLY)
    if own>=0 {return own}
    var pair:[Int32]=[0,0]
    guard socketpair(AF_UNIX,SOCK_STREAM,0,&pair)==0 else {throw Failure("Cannot open the stick for checking.")}
    defer {close(pair[0])}
    let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/libexec/authopen")
    p.arguments=["-stdoutpipe","-o",String(O_RDONLY),path]
    p.standardOutput=FileHandle(fileDescriptor:pair[1],closeOnDealloc:false);p.standardInput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
    try p.run();close(pair[1])
    let fd=receiveDescriptor(pair[0])
    p.waitUntilExit()
    guard fd>=0 else {throw Failure("Permission to read the stick was not given.")}
    return fd
}

struct BootCheck {
    var uefi=true,memory=2048,shell=false,limit:TimeInterval=240

    /// Exactly one of `image` or `descriptor` is used. Guest writes go to a temporary overlay, never to the source.
    func run(image:URL?=nil,descriptor:Int32?=nil,_ report:Report)throws->BootResult {
        // Socket paths are limited to 104 bytes, so keep this folder's name short.
        let dir=URL(fileURLWithPath:"/tmp/sb-"+UUID().uuidString.prefix(8))
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:dir)}
        let socket=dir.appendingPathComponent("m").path,shot=dir.appendingPathComponent("s.png"),errors=dir.appendingPathComponent("e")
        fm.createFile(atPath:errors.path,contents:nil)
        var args=["-L",resources.path,"-machine",uefi ? "q35,accel=tcg":"pc,accel=tcg","-cpu","max","-smp","2","-m",String(memory),"-display","none","-vga","std","-nodefaults","-no-user-config","-nic","none","-serial","none","-parallel","none","-monitor","unix:"+socket+",server=on,wait=off"]
        if uefi {args+=["-drive","if=pflash,unit=0,format=raw,readonly=on,file="+comma(asset("edk2-x86_64-code.fd").path)]}
        args+=["-device","qemu-xhci"]
        if let image {args+=["-drive","if=none,id=stick,format=raw,snapshot=on,file.driver=file,file.locking=off,file.filename="+comma(image.path)]}
        else {args+=["-drive","if=none,id=stick,format=raw,snapshot=on,file.driver=host_device,file.locking=off,file.filename=/dev/fd/9"]}
        args+=["-device","usb-storage,drive=stick,removable=on,bootindex=0"]
        let p=Process()
        // The shell only moves the stick from standard input to descriptor 9, which QEMU then reads.
        p.executableURL=URL(fileURLWithPath:"/bin/bash")
        p.arguments=["-c","exec 9<&0 </dev/null; exec \"$0\" \"$@\"",tool("qemu-system-x86_64")]+args
        p.standardInput=descriptor.map{FileHandle(fileDescriptor:$0,closeOnDealloc:false)} ?? FileHandle.nullDevice
        let log=try FileHandle(forWritingTo:errors);defer{try? log.close()}
        p.standardOutput=log;p.standardError=log
        p.environment=["TMPDIR":dir.path,"PATH":"/usr/bin:/bin"]
        report("Starting a virtual PC…",nil)
        try p.run()
        defer {if p.isRunning {p.terminate();Thread.sleep(forTimeInterval:0.3);if p.isRunning {kill(p.processIdentifier,SIGKILL)}};p.waitUntilExit()}
        let began=Date();var last:Data?
        while Date().timeIntervalSince(began)<limit {
            for _ in 0..<4 {Thread.sleep(forTimeInterval:0.5);if stopFlag.isCancelled {return BootResult(outcome:.unsure,summary:"Boot check skipped.",screen:last)}}
            guard p.isRunning else {
                let why=String(decoding:((try? Data(contentsOf:errors)) ?? Data()).suffix(300),as:UTF8.self)
                return BootResult(outcome:.unsure,summary:"The virtual PC stopped. "+why,screen:last)
            }
            report("Starting it in a virtual PC…",min(0.99,Date().timeIntervalSince(began)/limit))
            try? fm.removeItem(at:shot)
            command(socket,"screendump "+shot.path+" -f png")
            guard let png=try? Data(contentsOf:shot),png.count>100 else {continue}
            if png==last {continue}
            last=png
            if let (outcome,summary)=readScreen(TextReader.shared.text(png),shell:shell) {
                // An error can follow a banner a moment later. Look once more before calling it a pass.
                if outcome == .passed {
                    for _ in 0..<6 {Thread.sleep(forTimeInterval:0.5);if stopFlag.isCancelled {break}}
                    try? fm.removeItem(at:shot);command(socket,"screendump "+shot.path+" -f png")
                    if let again=try? Data(contentsOf:shot),again.count>100,let (o,why)=readScreen(TextReader.shared.text(again),shell:shell),o == .failed {return BootResult(outcome:o,summary:why,screen:again)}
                }
                return BootResult(outcome:outcome,summary:summary,screen:png)
            }
        }
        return BootResult(outcome:.unsure,summary:"It started, but didn’t reach a screen StickBoot recognises. Look at the picture.",screen:last)
    }
    private func asset(_ name:String)->URL {resources.appendingPathComponent(name)}
    private func comma(_ s:String)->String {s.replacingOccurrences(of:",",with:",,")}
    private func command(_ path:String,_ text:String) {
        let fd=socket(AF_UNIX,SOCK_STREAM,0);guard fd>=0 else {return}
        defer {close(fd)}
        var a=sockaddr_un();a.sun_family=sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of:&a.sun_path){$0.copyBytes(from:Array(path.utf8.prefix(103)))}
        let ok=withUnsafePointer(to:&a){$0.withMemoryRebound(to:sockaddr.self,capacity:1){connect(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size))}}
        guard ok==0 else {return}
        var wait=timeval(tv_sec:3,tv_usec:0);setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&wait,socklen_t(MemoryLayout<timeval>.size))
        var quiet:Int32=1;setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&quiet,4)
        var buffer=[UInt8](repeating:0,count:4096),seen=""
        // The prompt appears once on connect and again when the command has finished.
        func prompt(_ count:Int) {
            while seen.components(separatedBy:"(qemu) ").count<=count {
                let n=recv(fd,&buffer,buffer.count,0);if n<=0 {return}
                seen+=String(decoding:buffer.prefix(n),as:UTF8.self)
            }
        }
        prompt(1);_=(text+"\n").withCString{send(fd,$0,strlen($0),0)};prompt(2)
    }
}
