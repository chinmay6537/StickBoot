// GPL-3.0-or-later. Works out what an image is before anything is erased.
import Foundation

enum Signer {case windows2011,windows2023,thirdParty,unsigned,unknown}
enum ImageKind {case windows,linux,disk,other}

struct Inspection {
    var kind=ImageKind.other,title="",detail="",signer=Signer.unknown
    var hybrid=false,bios=false,liveFiles=false,arm=false,intel=false,newBootFiles=false,tooBigForFAT=false
}

/// Names of the certificates found in a UEFI program's signature. This reads the names; it does not validate the signature.
func signer(_ file:URL)->Signer {
    guard let d=try? Data(contentsOf:file,options:.mappedIfSafe),d.count>512,d[0]==0x4d,d[1]==0x5a else {return .unknown}
    let pe=Int(le(d,60))
    guard pe>0,pe+264<d.count,le(d,pe)==0x4550 else {return .unknown}
    let wide=le(d,pe+24,2)==0x20b,entry=pe+24+(wide ? 112:96)+32
    let start=Int(le(d,entry)),count=Int(le(d,entry+4))
    guard start>0,count>8,start+count<=d.count else {return .unsigned}
    let blob=d.subdata(in:start..<start+count)
    func has(_ s:String)->Bool {blob.range(of:Data(s.utf8)) != nil}
    if has("Windows UEFI CA 2023") {return .windows2023}
    if has("Microsoft Windows Production PCA 2011") {return .windows2011}
    if has("Microsoft Corporation UEFI CA 2011") || has("Microsoft UEFI CA 2023") {return .thirdParty}
    return .unknown
}

func inspect(_ image:URL)throws->Inspection {
    var r=Inspection()
    let size=try inputSize(image),ext=image.pathExtension.lowercased()
    let name=image.deletingPathExtension().lastPathComponent
    let first=try readAt(image,0,512)
    r.hybrid=first.suffix(2)==Data([0x55,0xaa])
    r.title=name;r.detail=sizeText(size)
    guard ext=="iso" else {
        r.kind = .disk;r.detail="Disk image, "+sizeText(size)
        return r
    }
    r.title=isoLabel(image) ?? name
    do {
        try mounted(image){root in try inspect(root,&r)}
    } catch {
        // Some Linux images only mount as a disk. The file list is still readable.
        let list=String(decoding:(try? run("/usr/bin/bsdtar",["-tf",image.path])) ?? Data(),as:UTF8.self).lowercased().components(separatedBy:"\n")
        classify(Set(list.map{$0.hasPrefix("./") ? String($0.dropFirst(2)):$0}),&r)
        let names=list.map{$0.hasPrefix("./") ? String($0.dropFirst(2)):$0}
        if let boot=["bootx64","bootaa64","bootia32"].first(where:{names.contains("efi/boot/"+$0+".efi")}),
           let data=try? run("/usr/bin/bsdtar",["-xOf",image.path,"--include=*[Ee][Ff][Ii]/[Bb][Oo][Oo][Tt]/"+boot.map{"["+$0.uppercased()+String($0)+"]"}.joined()+".[Ee][Ff][Ii]"]) {
            let file=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer {try? fm.removeItem(at:file)}
            if (try? data.write(to:file)) != nil {r.signer=signer(file)}
        }
    }
    if r.kind == .linux || r.kind == .other {r.title=name}
    r.detail=[r.detail,r.kind == .windows ? (r.arm && !r.intel ? "Arm":"Intel and AMD"):nil,r.kind == .linux ? "Linux or other live system":nil].compactMap{$0}.joined(separator:", ")
    return r
}
func classify(_ names:Set<String>,_ r:inout Inspection) {
    r.intel=names.contains("efi/boot/bootx64.efi") || names.contains("efi/boot/bootia32.efi")
    r.arm=names.contains("efi/boot/bootaa64.efi")
    if names.contains("sources/boot.wim") {r.kind = .windows;r.bios=names.contains("bootmgr");return}
    if ["casper","live","isolinux","boot/grub","liveos","arch","syslinux","boot/isolinux"].contains(where:{names.contains($0) || names.contains($0+"/")}) || r.intel || r.arm {
        r.kind = .linux
        r.liveFiles=["casper","live"].contains{names.contains($0) || names.contains($0+"/")}
    }
}
private func inspect(_ root:URL,_ r:inout Inspection)throws {
    // Two levels are enough to recognise every layout above, and stay fast on big images.
    var names=Set<String>(),real=[String:URL]()
    func scan(_ dir:URL,_ prefix:String,_ depth:Int) {
        for u in (try? fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.isDirectoryKey])) ?? [] {
            let key=(prefix+u.lastPathComponent).lowercased();names.insert(key);real[key]=u
            if depth<3,["efi","efi/boot","sources","boot"].contains(key) {scan(u,prefix+u.lastPathComponent+"/",depth+1)}
        }
    }
    scan(root,"",0);classify(names,&r)
    if let boot=["efi/boot/bootx64.efi","efi/boot/bootaa64.efi","efi/boot/bootia32.efi"].compactMap({real[$0]}).first {r.signer=signer(boot)}
    guard r.kind == .windows else {return}
    for key in real.keys where key.hasPrefix("sources/") {
        if ((try? real[key]!.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)>=4294967296,key != "sources/install.wim" {r.tooBigForFAT=true}
    }
    if let install=real["sources/install.wim"] ?? real["sources/install.esd"],let raw=try? run(wim,["info",install.path]) {
        let lines=String(decoding:raw,as:UTF8.self).components(separatedBy:"\n")
        func value(_ key:String)->String? {lines.first{$0.hasPrefix(key)}.map{$0.dropFirst(key.count).trimmingCharacters(in:.whitespaces)}}
        let build=Int(value("Build:") ?? "") ?? 0
        let edition=value("Name:") ?? ""
        r.title=edition.contains("Server") ? "Windows Server":build>=22000 ? "Windows 11":build>=10240 ? "Windows 10":(edition.isEmpty ? r.title:edition)
        if build>0 {r.detail+=", build \(build)"}
    }
    if let boot=real["sources/boot.wim"],let index=try? bootIndex(boot),let list=try? run(wim,["dir",boot.path,String(index),"--path=/Windows/Boot/EFI_EX"]) {
        r.newBootFiles=String(decoding:list,as:UTF8.self).lowercased().contains("bootmgfw_ex.efi")
    }
}

/// What is on a stick now, so people can recognise it before erasing it.
func contents(_ d:Drive)->String {
    guard let list=try? info(["list","-plist",d.id]),let all=(list["AllDisksAndPartitions"] as? [Info])?.first else {return "Contents unknown"}
    return describe(all){try? info(["apfs","list","-plist",$0])}
}
/// `apfs` returns the container that lives on a partition. Its volumes aren't part of the partition list.
func describe(_ all:Info,_ apfs:(String)->Info?)->String {
    var parts=(all["Partitions"] as? [Info]) ?? []
    if parts.isEmpty {
        if (all["VolumeName"] as? String ?? "").isEmpty,["","None"].contains(all["Content"] as? String ?? "") {return "No files found"}
        parts=[all]
    }
    var names=[String](),used:Int64=0,unreadable=0
    let helpers=["EFI","Microsoft Reserved","Apple_Boot","Apple_partition_map","0xEF"]
    for p in parts {
        let content=p["Content"] as? String ?? "",name=p["VolumeName"] as? String ?? ""
        if helpers.contains(content) || name=="EFI" {continue}
        if content.hasPrefix("Apple_APFS"),let id=p["DeviceIdentifier"] as? String {
            let volumes=(apfs(id)?["Containers"] as? [Info])?.first?["Volumes"] as? [Info] ?? []
            if volumes.isEmpty {unreadable+=1}
            for v in volumes where !(v["Roles"] as? [String] ?? []).contains(where:{["Preboot","Recovery","VM","Update"].contains($0)}) {
                names.append("“"+(v["Name"] as? String ?? "Untitled")+"”");used+=v["CapacityInUse"] as? Int64 ?? 0
            }
            continue
        }
        if name.isEmpty {unreadable+=1;continue}
        names.append("“"+name+"”")
        if let mount=p["MountPoint"] as? String,let v=try? URL(fileURLWithPath:mount).resourceValues(forKeys:[.volumeTotalCapacityKey,.volumeAvailableCapacityKey]) {
            used+=Int64((v.volumeTotalCapacity ?? 0)-(v.volumeAvailableCapacity ?? 0))
        }
    }
    if names.isEmpty {return unreadable>0 ? "May have files this Mac can’t read":"No files found"}
    return names.joined(separator:", ")+(used>0 ? ", \(sizeText(used)) used":"")+(unreadable>0 ? ", plus files this Mac can’t read":"")
}
