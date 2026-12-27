import Foundation
import CryptoKit
// Each part works on private temporary files. No USB drives are opened.
@main struct EngineTest {
    static let base=URL(fileURLWithPath:fm.currentDirectoryPath)
    static func ok(_ value:Bool,_ what:String) {if !value {print("FAIL",what);exit(1)}}
    static func fails(_ part:String,_ body:()throws->Void)->Bool {do {try body();return false}catch{return error.localizedDescription.contains(part)}}
    static func main()throws {
        setvbuf(stdout,nil,_IONBF,0)
        let dir=fm.temporaryDirectory.appendingPathComponent("engine-"+UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false);defer{try? fm.removeItem(at:dir)}
        switch CommandLine.arguments[1] {
        case "setup":try setup(dir)
        case "inspect":try inspecting(dir)
        case "disks":try disks(dir,CommandLine.arguments[2])
        case "files":try files(dir)
        case "words":words()
        case "download":try downloads(dir)
        default:fatalError()
        }
        print("PASS",CommandLine.arguments.dropFirst().joined(separator:" "))
    }
    static func write(_ s:String,_ u:URL)throws {try fm.createDirectory(at:u.deletingLastPathComponent(),withIntermediateDirectories:true);try Data(s.utf8).write(to:u)}
    /// A tiny folder shaped like a Windows installer, with real WIM files.
    static func installer(_ dir:URL,_ name:String="win",new:Bool=true)throws->URL {
        let root=dir.appendingPathComponent(name),pe=dir.appendingPathComponent(name+"-pe"),os=dir.appendingPathComponent(name+"-os")
        try write("old loader",root.appendingPathComponent("efi/boot/bootx64.efi"));try write("old manager",root.appendingPathComponent("bootmgr.efi"))
        try write("bios",root.appendingPathComponent("bootmgr"));try write("old font",root.appendingPathComponent("efi/microsoft/boot/fonts/segoe.ttf"))
        try write("pe",pe.appendingPathComponent("Windows/System32/x.txt"))
        if new {
            try write("new loader",pe.appendingPathComponent("Windows/Boot/EFI_EX/bootmgfw_EX.efi"));try write("new manager",pe.appendingPathComponent("Windows/Boot/EFI_EX/bootmgr_EX.efi"))
            try write("new font",pe.appendingPathComponent("Windows/Boot/Fonts_EX/segoe_EX.ttf"))
        }
        try write("os",os.appendingPathComponent("Windows/a.txt"));try fm.createDirectory(at:root.appendingPathComponent("sources"),withIntermediateDirectories:true)
        try run(wim,["capture",pe.path,root.appendingPathComponent("sources/boot.wim").path,"Setup","--boot"])
        try run(wim,["capture",os.path,root.appendingPathComponent("sources/install.wim").path,"Windows 11 Home","--image-property","WINDOWS/VERSION/BUILD=26200"])
        return root
    }
    static func setup(_ dir:URL)throws {
        let names=["windowsPE","specialize","oobeSystem"]
        for i in 0..<128 {
            var o=Options();o.lab=i&1>0;o.privacy=i&2>0;o.offline=i&4>0;o.regional=i&8>0;o.noBitLocker=i&16>0;o.fewerExtras=i&32>0;if i&64>0 {o.username="Sam Lee"}
            ok(o.hasAnswer==(i>0),"hasAnswer \(i)")
            let data=try o.answer("amd64"),s=String(decoding:data,as:UTF8.self),p=XMLParser(data:data)
            ok(p.parse(),"XML \(i)")
            let want=[o.lab,o.offline||o.fewerExtras,o.privacy||o.regional||o.noBitLocker||o.fewerExtras||i&64>0]
            for (n,w) in zip(names,want) {ok(s.components(separatedBy:"pass=\"\(n)\"").count==(w ? 2:1),"pass \(n) \(i)")}
            ok(s.contains("BypassTPMCheck")==o.lab && s.contains("BypassNRO")==o.offline && s.contains("PreventDeviceEncryption")==o.noBitLocker && s.contains("Sam Lee")==(i&64>0),"content \(i)")
        }
        ok(accountProblem("Sam Lee")==nil && accountProblem("")==nil,"good names")
        for bad in ["Administrator","a/b","a\"b","a&b","a%b"," x","this name is far too long","SYSTEM","x."] {ok(accountProblem(bad) != nil,"bad name "+bad)}
        var o=Options();o.windows=true;o.lab=true;o.newBootFiles=true
        let root=try installer(dir),i=try Installer(root),tmp=dir.appendingPathComponent("t");try fm.createDirectory(at:tmp,withIntermediateDirectories:false)
        let changes=try windowsChanges(o,i,tmp)
        func text(_ k:String)->String? {changes[k].flatMap{try? String(contentsOf:$0,encoding:.utf8)}}
        ok(text("efi/boot/bootx64.efi")=="new loader" && text("bootmgr.efi")=="new manager" && text("efi/microsoft/boot/fonts/segoe.ttf")=="new font","2023 files")
        ok(Set(changes.keys)==["efi/boot/bootx64.efi","bootmgr.efi","efi/microsoft/boot/fonts/segoe.ttf","sources/boot.wim"],"changed files \(changes.keys)")
        let old=try Installer(installer(dir,"old",new:false)),t2=dir.appendingPathComponent("t2");try fm.createDirectory(at:t2,withIntermediateDirectories:false)
        ok(fails("no boot files signed with the 2023",{_=try windowsChanges(o,old,t2)}),"old ISO must be refused")
    }
    static func words() {
        func is_(_ t:String,_ o:BootOutcome?,shell:Bool=false) {ok(readScreen(t,shell:shell)?.0==o,"screen: "+t)}
        is_("GRUB loading.\nWelcome to GRUB!",nil);is_("Welcome to GRUB!\nerror: no such device: 1234\ngrub rescue>",.failed)
        is_("GNU GRUB version 2.12\nTry or Install Ubuntu",.passed);is_("Windows Setup\nLanguage to install",.passed);is_("Your PC needs to be repaired\n0xc0000225",.failed)
        is_("Kernel panic - not syncing",.failed);is_("UEFI Interactive Shell v2.2\nShell>",.failed);is_("UEFI Interactive Shell v2.2\nShell>",.passed,shell:true)
        is_("GNU GRUB version 2.16\nMinimal BASH-like line editing is supported.\ngrub>",.failed);is_("Booting from Hard Disk...",nil);is_("",nil);is_("FreeDOS kernel 2043\nBad or missing Command Interpreter",.failed);is_("Welcome to Alpine Linux\nlocalhost login:",.passed)
        func part(_ c:String,_ n:String?=nil)->Info {var p:Info=["Content":c,"DeviceIdentifier":"disk9s1"];if let n {p["VolumeName"]=n};return p}
        func text(_ p:[Info],_ a:Info?=nil)->String {describe(["Content":"GUID_partition_scheme","Partitions":p]){_ in a}}
        let volumes:Info=["Containers":[["Volumes":[["Name":"Family","Roles":[String](),"CapacityInUse":Int64(5_000_000_000)],["Name":"Preboot","Roles":["Preboot"],"CapacityInUse":Int64(1)]]]]]
        ok(text([part("EFI","EFI"),part("Apple_APFS")],volumes)=="“Family”, 5 GB used","APFS contents "+text([part("Apple_APFS")],volumes))
        ok(text([part("Apple_APFS")]).contains("can’t read") && text([part("Linux Filesystem")]).contains("can’t read"),"unreadable")
        ok(text([part("Windows_FAT_32","PHOTOS"),part("Linux")])=="“PHOTOS”, plus files this Mac can’t read","mixed");ok(describe(["Content":""]){_ in nil}=="No files found","empty")
        ok((try? wholeDisks())?.contains("disk0")==true,"disk names")
    }
    /// A local HTTPS server that keeps dropping the connection, with and without support for continuing.
    static func downloads(_ dir:URL)throws {
        let key=dir.appendingPathComponent("k.pem").path,cert=dir.appendingPathComponent("c.pem").path
        let conf=dir.appendingPathComponent("o.cnf");try write("[req]\ndistinguished_name=d\nx509_extensions=e\nprompt=no\n[d]\nCN=localhost\n[e]\nsubjectAltName=DNS:localhost\nbasicConstraints=CA:TRUE\n",conf)
        try run("/usr/bin/openssl",["req","-x509","-newkey","rsa:2048","-nodes","-days","2","-keyout",key,"-out",cert,"-config",conf.path])
        var body=Data((0..<3_000_000).map{UInt8(truncatingIfNeeded:$0&*31>>3)});body.replaceSubrange(32769..<32774,with:Data("CD001".utf8));let file=dir.appendingPathComponent("body");try body.write(to:file)
        let py="""
import http.server,ssl,sys,re
body=open(sys.argv[3],'rb').read();drops={}
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a):pass
    def do_GET(self):
        if self.path=='/page.iso':
            self.send_response(200);self.end_headers();self.wfile.write(b'<!doctype html><html>sign in</html>');return
        r=re.match(r'bytes=(\\d+)-',self.headers.get('Range','') or '');at=int(r[1]) if r and self.path=='/resume.iso' else 0
        n=drops.get(self.path,0);drops[self.path]=n+1
        self.send_response(206 if at else 200);self.send_header('Content-Length',str(len(body)-at))
        if at:self.send_header('Content-Range','bytes %d-%d/%d'%(at,len(body)-1,len(body)))
        self.end_headers();self.wfile.write(body[at:at+1000000] if n<2 else body[at:]);self.wfile.flush();self.close_connection=True
s=http.server.ThreadingHTTPServer(('127.0.0.1',0),H);c=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER);c.load_cert_chain(sys.argv[1],sys.argv[2]);s.socket=c.wrap_socket(s.socket,server_side=True)
print(s.server_port,flush=True);s.serve_forever()
"""
        let p=Process(),pipe=Pipe();p.executableURL=URL(fileURLWithPath:"/usr/bin/python3");p.arguments=["-c",py,cert,key,file.path];p.standardOutput=pipe;try p.run();defer{p.terminate()}
        let port=String(decoding:pipe.fileHandleForReading.availableData,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines);setenv("CURL_CA_BUNDLE",cert,1)
        let sum=shaHex(SHA256.hash(data:body))
        var seen=Set<String>()
        func get(_ path:String,_ checks:Set<String>,_ out:String)throws {try downloadImage(URL(string:"https://localhost:"+port+path)!,dir.appendingPathComponent(out),50*MiB,Int64(body.count),checks,true){t,_ in seen.insert(t)}}
        try get("/resume.iso",[sum],"a");ok(try Data(contentsOf:dir.appendingPathComponent("a"))==body,"continued download");ok(seen.filter{$0.hasPrefix("Downloading")}.count>1,"progress must move \(seen)")
        try get("/restart.iso",[sum],"b");ok(try Data(contentsOf:dir.appendingPathComponent("b"))==body,"restarted download")
        ok(fails("mismatch"){try get("/resume.iso",[String(repeating:"0",count:64)],"c")},"wrong checksum");ok(fails("web page"){try get("/page.iso",[],"d")},"web page")
    }
    static func iso(_ root:URL,_ out:URL,_ udf:Bool=false)throws {try run("/usr/bin/hdiutil",["makehybrid",udf ? "-udf":"-iso","-joliet","-default-volume-name","TESTISO","-o",out.path,root.path])}
    static func inspecting(_ dir:URL)throws {
        let w=dir.appendingPathComponent("w.iso");try iso(installer(dir),w)
        let r=try inspect(w)
        ok(r.kind == .windows && r.title=="Windows 11" && r.bios && r.intel && !r.arm && r.newBootFiles && r.detail.contains("26200"),"windows \(r)")
        let live=dir.appendingPathComponent("live");try write("x",live.appendingPathComponent("casper/vmlinuz"));try write("x",live.appendingPathComponent("efi/boot/bootaa64.efi"))
        let l=dir.appendingPathComponent("l.iso");try iso(live,l);let q=try inspect(l)
        ok(q.kind == .linux && q.liveFiles && q.arm && !q.intel,"linux \(q)")
        let raw=dir.appendingPathComponent("d.img");try sparse(raw,MiB);let d=try inspect(raw);ok(d.kind == .disk && !d.hybrid,"disk")
        // Real signatures: Rufus's UEFI:NTFS image carries loaders signed by Microsoft's third-party authority.
        try run(tool("mtools"),["-c","mcopy","-i",resources.appendingPathComponent("uefi-ntfs.img").path,"::/EFI/Boot/bootx64.efi",dir.appendingPathComponent("signed.efi").path])
        ok(signer(dir.appendingPathComponent("signed.efi")) == .thirdParty,"third-party signature")
        print("bundled bootx64:",signer(resources.appendingPathComponent("bootx64.efi")))
        ok(signer(raw) == .unknown,"not a program")
        for n in 0..<40 {try Data((0..<700).map{_ in UInt8.random(in:0...255)}).write(to:raw);var b=try Data(contentsOf:raw);b[0]=0x4d;b[1]=0x5a;b.putLE(60,Int64(n*20),4);b.putLE(min(n*20,690),0x4550,4);try b.write(to:raw);_=signer(raw)}
    }
    static func disks(_ dir:URL,_ mode:String)throws {
        var o=Options();o.label="TEST";o.mode = .none;o.fs=mode
        var root:URL?
        if mode.hasPrefix("win") {
            o.mode = .iso;o.windows=true;o.lab=true;o.offline=true;o.username="Sam";o.validation=true;o.newBootFiles=true
            o.bios=mode=="winfat";o.gpt = !o.bios;o.fs=o.bios ? "FAT32":"NTFS";root=try installer(dir)
        }
        if mode=="linux" {
            let live=dir.appendingPathComponent("live");root=live
            try write("x",live.appendingPathComponent("live/vmlinuz"));try write("x",live.appendingPathComponent("efi/boot/bootx64.efi"));try write("linux /live/vmlinuz boot=live ---",live.appendingPathComponent("grub.cfg"))
            o.mode = .iso;o.fs="FAT32";o.linux=true;o.persist=true
        }
        let work=dir.appendingPathComponent("work");try fm.createDirectory(at:work,withIntermediateDirectories:false)
        let out=try makeDisk(384*MiB,root,o,work){_,_ in}
        ok(try fileLength(out)==384*MiB,"size")
        func read(_ p:String)throws->String {String(decoding:try run(tool("mtools"),["-c","mtype","-i",out.path+"@@1048576","::/"+p]),as:UTF8.self)}
        if mode=="linux" {ok(try read("grub.cfg").contains(" persistence "),"persistence")}
        if mode=="winfat" {ok(try read("efi/boot/bootx64_original.efi")=="new loader" && read("bootmgr.efi")=="new manager","2023 loader on disk")}
    }
    static func files(_ dir:URL)throws {
        let test=dir.appendingPathComponent("capacity.img")
        let command=testPattern(MiB).replacingOccurrences(of:"\"/dev/r$d\"",with:quoted(test.path));ok(!command.contains("/dev/r$d"),"pattern")
        try run("/bin/bash",["-c","set -eu\ncheck(){ true; }\n"+command])
        for ext in ["xz","zst","bz2","gz","lzma"] {
            let src=dir.appendingPathComponent("f."+ext),out=dir.appendingPathComponent("o."+ext)
            let cmd=["xz":tool("xz"),"lzma":tool("xz"),"zst":tool("zstd"),"bz2":"/usr/bin/bzip2","gz":"/usr/bin/gzip"][ext]!
            try run(cmd,(ext=="lzma" ? ["--format=lzma"]:[])+["-c",test.path]).write(to:src);try expand(src,out,MiB)
            ok(fm.contentsEqual(atPath:test.path,andPath:out.path),ext)
        }
        for f in ["vpc","vhdx"] {
            let v=dir.appendingPathComponent(f);try convert(test,v,"raw",f,512*MiB);try convert(v,dir.appendingPathComponent(f+".raw"),f,"raw",512*MiB)
        }
        let abc=dir.appendingPathComponent("abc");try Data("abc".utf8).write(to:abc)
        ok(try digest(abc){_,_ in}.contains("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),"SHA-256")
        // The system hands over an opened stick as a descriptor on a socket. Imitate that with a plain file.
        var pair:[Int32]=[0,0];ok(socketpair(AF_UNIX,SOCK_STREAM,0,&pair)==0,"socket")
        let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        p.arguments=["-c","import socket,sys,array;f=open(sys.argv[1],'rb');s=socket.socket(fileno=1);s.sendmsg([b'x'],[(socket.SOL_SOCKET,socket.SCM_RIGHTS,array.array('i',[f.fileno()]))])",abc.path]
        p.standardOutput=FileHandle(fileDescriptor:pair[1],closeOnDealloc:false);try p.run();close(pair[1])
        let got=receiveDescriptor(pair[0]);p.waitUntilExit();ok(got>=0,"descriptor")
        ok(try FileHandle(fileDescriptor:got,closeOnDealloc:true).readToEnd()==Data("abc".utf8),"descriptor contents");close(pair[0])
        // Copying an installer with a split WIM, then reading it back.
        let i=try Installer(installer(dir)),dest=dir.appendingPathComponent("dest");try fm.createDirectory(at:dest,withIntermediateDirectories:false)
        try i.copy(to:dest,splitAt:1,partSize:1){_,_ in};ok(fm.fileExists(atPath:dest.appendingPathComponent("sources/install.swm").path),"split")
        let info:Info=["MediaName":"A","DeviceTreePath":"T","DeviceIdentifier":"disk9","Internal":false,"Removable":true,"WholeDisk":true,"Writable":true,"BusProtocol":"USB","VirtualOrPhysical":"Physical","TotalSize":Int64(8_000_000_000),"DeviceBlockSize":Int64(512)]
        let a=try Drive("disk9",info,1),swapped=try Drive("disk9",info,2);ok(a != swapped,"A swapped stick with the same name must count as different")
        for (k,v) in ["Internal":true,"Removable":false,"WholeDisk":false,"Writable":false] {var bad=info;bad[k]=v;ok((try? Drive("disk9",bad,1))==nil,k)}
        var bad=info;bad["BusProtocol"]="PCI-Express";ok((try? Drive("disk9",bad,1))==nil,"bus")
    }
}
