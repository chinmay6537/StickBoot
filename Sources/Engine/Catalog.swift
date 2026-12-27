import Foundation
import CryptoKit

struct Edition:Decodable {
    let id,title,page:String
    let languages:[String:String]
    static func all()throws->[Edition] {try JSONDecoder().decode([Edition].self,from:asset("Windows.json"))}
    var url:URL {URL(string:page)!}
    // Prefer the live product ID, and never silently substitute another China edition.
    func product(_ html:String)->String? {
        let regex=try! NSRegularExpression(pattern:#"(?i)<option\s+value=["'](\d+)["'][^>]*>([^<]+)</option>"#)
        let ns=html as NSString
        let entries=regex.matches(in:html,range:NSRange(location:0,length:ns.length)).map{(ns.substring(with:$0.range(at:1)),ns.substring(with:$0.range(at:2)))}
        return entries.first { _,label in
            if title.contains("Pro China"){return label.contains("专业")}
            if title.contains("Home China"){return label.contains("家庭")}
            return label.lowercased().contains("multi-edition")
        }?.0
    }
    func live(_ product:String,_ session:String)throws->[String:String] {
        let data=try metadata(api(product,"undefined",session))
        let rows=(try JSONSerialization.jsonObject(with:data) as? Info)?["Skus"] as? [Info] ?? []
        var result=[String:String]()
        for row in rows {
            guard let name=row["LocalizedLanguage"] as? String,let key=row["Id"] as? String,
                  let label=row["ProductDisplayName"] as? String,!label.contains("Insider"),Int(key) != nil else {continue}
            result[name]=key
        }
        guard !result.isEmpty else {throw Failure("No public languages returned.")}
        return result
    }
    func api(_ product:String,_ sku:String,_ session:String)->String {
        let action=sku=="undefined" ? "getskuinformationbyproductedition":"GetProductDownloadLinksBySku"
        return "https://www.microsoft.com/software-download-connector/api/"+action+"?profile=606624d44113&productEditionId="+product+"&SKU="+sku+"&friendlyFileName=undefined&Locale=en-US&sessionID="+session
    }
    func links(_ sku:String,_ session:String)throws->[(String,URL)] {
        let data=try metadata(api("undefined",sku,session),page)
        let rows=(try JSONSerialization.jsonObject(with:data) as? Info)?["ProductDownloadOptions"] as? [Info] ?? []
        return rows.compactMap { row in
            guard let s=row["Uri"] as? String,let u=URL(string:s),microsoftISO(u),
                  let arch=Int(String(describing:row["DownloadType"] ?? "")),(0...2).contains(arch) else{return nil}
            return (["x86","x64","Arm64"][arch],u)
        }
    }
}
func microsoftISO(_ u:URL)->Bool {
    guard let h=u.host?.lowercased(),h.hasSuffix(".microsoft.com"),u.scheme=="https",u.user==nil,u.password==nil,u.port==nil else{return false}
    return u.pathExtension.lowercased()=="iso"
}
func metadata(_ url:String,_ referer:String?=nil,limit:Int=4*1024*1024)throws->Data {
    var args=["-q","-fsSL","--proto","=https","--proto-redir","=https","--connect-timeout","8","--max-time",limit>4194304 ? "300":"18","--max-filesize",String(limit)]
    if let referer {args+=["--referer",referer]}
    return try run("/usr/bin/curl",args+["--",url])
}
struct ShellRelease:Decodable {
    struct Image:Decodable {
        let name,browser_download_url:String
        let digest:String?
        let size:Int64
    }
    let assets:[Image]
    static func images(_ data:Data)throws->[Image] {
        let images=try JSONDecoder().decode([ShellRelease].self,from:data).flatMap{$0.assets}.filter{
            $0.name.range(of:#"^UEFI-Shell-[0-9.]+-[A-Za-z0-9.]+-(RELEASE|DEBUG)\.iso$"#,options:.regularExpression) != nil &&
            $0.browser_download_url.hasPrefix("https://github.com/pbatard/UEFI-Shell/releases/download/") && URL(string:$0.browser_download_url)?.lastPathComponent==$0.name
        }
        guard !images.isEmpty else {throw Failure("No UEFI Shell releases.")}
        return images
    }
}
func hashes(_ html:String)->Set<String> {
    let re=try! NSRegularExpression(pattern:#"\b[0-9a-fA-F]{64}\b"#)
    let ns=html as NSString
    return Set(re.matches(in:html,range:NSRange(location:0,length:ns.length)).map{ns.substring(with:$0.range).lowercased()})
}
func shaHex<D:Digest>(_ d:D)->String {d.map{String(format:"%02x",$0)}.joined()}
func downloadImage(_ link:URL,_ file:URL,_ limit:Int64,_ expected:Int64?,_ checks:Set<String>,_ iso:Bool,_ report:Report)throws {
    guard limit>0,(expected ?? 0)<=limit else {throw Failure("Insufficient storage for this image.")}
    // Dropped connections are common on multi-gigabyte files. Continue from the bytes already saved.
    let transient:Set<Int32>=[5,6,7,16,18,28,35,52,55,56,92]
    var status:Int32=0
    for attempt in 0..<12 {
    let p=Process()
    p.executableURL=URL(fileURLWithPath:"/usr/bin/curl")
    p.arguments=["-q","-fsSL","--proto","=https","--proto-redir","=https","--max-redirs","6","--connect-timeout","30","--speed-time","90","--speed-limit","256","--max-filesize",String(limit),"-C","-","--output",file.path,"--",link.absoluteString]
    p.standardError=FileHandle.nullDevice;p.standardOutput=FileHandle.nullDevice
    try p.run()
    while p.isRunning {
        let bytes=(try? fileLength(file)) ?? 0
        if stopFlag.isCancelled || bytes>limit {p.terminate();break}
        report("Downloading · "+sizeText(bytes),expected.map{min(1,Double(bytes)/Double(max(1,$0)))})
        Thread.sleep(forTimeInterval:0.4)
    }
    p.waitUntilExit();try stopCheck()
    status=p.terminationStatus
    guard transient.contains(status) || status==33,attempt<11 else {break}
    // 33: this server can't continue a partial file, so start it again.
    if status==33 {try? fm.removeItem(at:file)}
    report("Connection lost. Trying again…",nil)
    for _ in 0..<min(30,2<<attempt)*2 {try stopCheck();Thread.sleep(forTimeInterval:0.5)}
    }
    guard status==0 else {throw Failure("Download failed. Check available space and request a fresh link. curl code "+String(status))}
    let count=try fileLength(file)
    let h=try FileHandle(forReadingFrom:file);defer{try? h.close()}
    let first=try h.read(upToCount:65536) ?? Data()
    let header=String(decoding:first.prefix(1024),as:UTF8.self).lowercased()
    guard !header.contains("<html"),!header.contains("<!doctype html") else {throw Failure("The site returned a web page instead of the file. The link may have expired or need a sign-in.")}
    guard count<=limit,expected==nil || count==expected else {throw Failure("The download is the wrong size. Try again.")}
    if iso {
        guard first.count==65536,(16...31).contains(where:{i in ["CD001","BEA01","NSR02","NSR03"].contains(String(decoding:first[(2048*i+1)..<(2048*i+6)],as:UTF8.self))}) else {throw Failure("Missing ISO or UDF signature.")}
    }
    if !checks.isEmpty {
        try h.seek(toOffset:0)
        var sha=SHA256(),done=0
        while let b=try h.read(upToCount:4*1024*1024),!b.isEmpty {
            try stopCheck();sha.update(data:b);done+=b.count;report("Computing publisher SHA-256",Double(done)/Double(count))
        }
        guard checks.contains(shaHex(sha.finalize())) else {throw Failure("Publisher SHA-256 mismatch. Download discarded.")}
        report("Publisher SHA-256 verified",1)
    }
    try stopCheck()
}
