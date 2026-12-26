// GPL-3.0-or-later. Answer file contents follow CreateUnattendXml() in Rufus src/wue.c.
import Foundation

func escaped(_ s:String)->String {
    s.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
}

/// Returns why Windows would refuse this local account name, or nil when it is fine.
func accountProblem(_ name:String)->String? {
    let reserved=["administrator","guest","defaultaccount","wdagutilityaccount","helpassistant","krbtgt","local","none","system"]
    if name.isEmpty {return nil}
    if name != name.trimmingCharacters(in:.whitespaces) {return "Remove the space at the start or end."}
    if name.count>20 {return "Use 20 characters or fewer."}
    if reserved.contains(name.lowercased()) {return "Windows reserves this name."}
    if name.hasSuffix(".") {return "The name can’t end with a full stop."}
    let illegal=CharacterSet(charactersIn:"/\\[]:;|=,+*?<>%@\"&'").union(.controlCharacters)
    if name.rangeOfCharacter(from:illegal) != nil {return "Use letters, numbers, spaces or hyphens."}
    return nil
}

extension Options {
    func xml(_ arch:String)->String {
        let locale=Locale.current.identifier.split(separator:"@").first!.replacingOccurrences(of:"_",with:"-")
        func component(_ name:String,_ body:String)->String {
            "<component name=\"Microsoft-Windows-\(name)\" processorArchitecture=\"\(arch)\" language=\"neutral\" xmlns:wcm=\"http://schemas.microsoft.com/WMIConfig/2002/State\" publicKeyToken=\"31bf3856ad364e35\" versionScope=\"nonSxS\">\(body)</component>"
        }
        func pass(_ name:String,_ parts:[String])->String {
            parts.isEmpty ? "":"<settings pass=\"\(name)\">"+parts.joined()+"</settings>"
        }
        func list(_ outer:String,_ item:String,_ field:String,_ commands:[String])->String {
            guard !commands.isEmpty else {return ""}
            return "<\(outer)>"+commands.enumerated().map{"<\(item) wcm:action=\"add\"><Order>\($0+1)</Order><\(field)>\(escaped($1))</\(field)></\(item)>"}.joined()+"</\(outer)>"
        }
        func registry(_ key:String,_ value:String,_ data:Int)->String {"reg add \"\(key)\" /v \(value) /t REG_DWORD /d \(data) /f"}

        var pe=[String](),specialize=[String](),logon=[String](),oobe=[String](),shell=""
        if lab {
            let commands=["BypassTPMCheck","BypassSecureBootCheck","BypassRAMCheck"].map{"reg add HKLM\\SYSTEM\\Setup\\LabConfig /v \($0) /t REG_DWORD /d 1 /f"}
            // Windows PE rejects an answer file without a product key element, even an empty one.
            pe.append(component("Setup","<UserData><AcceptEula>true</AcceptEula><ProductKey><Key /></ProductKey></UserData>"+list("RunSynchronous","RunSynchronousCommand","Path",commands)))
        }
        if offline {specialize.append(registry("HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\OOBE","BypassNRO",1))}
        if privacy {shell+="<OOBE><HideEULAPage>true</HideEULAPage><ProtectYourPC>3</ProtectYourPC></OOBE>"}
        if !username.isEmpty,accountProblem(username)==nil {
            let name=escaped(username)
            // An empty password. Setup signs in once and Windows then asks for a new one.
            shell+="<UserAccounts><LocalAccounts><LocalAccount wcm:action=\"add\"><Name>\(name)</Name><DisplayName>\(name)</DisplayName><Group>Administrators;Power Users</Group><Password><Value>UABhAHMAcwB3AG8AcgBkAA==</Value><PlainText>false</PlainText></Password></LocalAccount></LocalAccounts></UserAccounts>"
            logon+=["net user \"\(username)\" /logonpasswordchg:yes","net accounts /maxpwage:unlimited"]
        }
        if fewerExtras {
            let hidden="PowerShell -NonInteractive -WindowStyle Hidden -Command "
            specialize.append(registry("HKLM\\Software\\Policies\\Microsoft\\Windows\\OneDrive","DisableFileSyncNGSC",1))
            specialize.append(hidden+"\"Remove-Item -Path $env:SystemRoot\\System32\\OneDriveSetup.exe -Force -Confirm:$false; Remove-Item -Path $env:SystemRoot\\SysWOW64\\OneDriveSetup.exe -Force -Confirm:$false;\"")
            for app in ["Outlook","Teams"] {
                specialize.append(hidden+"\"Get-AppxProvisionedPackage -Online | Where-Object {$_.PackageName -like '*\(app)*'} | Remove-AppxProvisionedPackage -Online\"")
                specialize.append(hidden+"\"Get-AppxPackage -AllUsers *\(app)* | Remove-AppxPackage -AllUsers\"")
            }
            let machine="HKLM\\Software\\Policies\\Microsoft\\",user="HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\"
            logon+=[
                registry("HKLM\\System\\CurrentControlSet\\Control\\Session Manager\\Power","HiberbootEnabled",0),
                registry(user+"Explorer\\Advanced","ShowCopilotButton",0),
                registry(machine+"Windows\\WindowsCopilot","TurnOffWindowsCopilot",1),
                registry(user+"Search","SearchboxTaskbarMode",1),
                registry(user+"Search","BingSearchEnabled",0),
                registry(machine+"Windows\\CloudContent","DisableWindowsConsumerFeatures",1),
                registry(machine+"Windows\\CloudContent","DisableCloudOptimizedContent",1),
                registry(user+"ContentDeliveryManager","SystemPaneSuggestionsEnabled",0),
                registry(machine+"Windows\\Device Metadata","PreventDeviceMetadataFromNetwork",1),
                registry(machine+"Dsh","AllowNewsAndInterests",0),
                registry(machine+"Windows\\Windows Feeds","EnableFeeds",0),
                registry("HKLM\\Software\\Microsoft\\Windows\\CurrentVersion\\Communications","ConfigureChatAutoInstall",0),
                registry(machine+"Edge","HideFirstRunExperience",1)
            ]
        }
        shell+=list("FirstLogonCommands","SynchronousCommand","CommandLine",logon)
        if !shell.isEmpty {oobe.append(component("Shell-Setup",shell))}
        if regional {oobe.append(component("International-Core","<SystemLocale>\(locale)</SystemLocale><UserLocale>\(locale)</UserLocale>"))}
        if noBitLocker {
            oobe.append(component("SecureStartup-FilterDriver","<PreventDeviceEncryption>true</PreventDeviceEncryption>"))
            oobe.append(component("EnhancedStorage-Adm","<TCGSecurityActivationDisabled>1</TCGSecurityActivationDisabled>"))
        }
        let deployment=specialize.isEmpty ? []:[component("Deployment",list("RunSynchronous","RunSynchronousCommand","Path",specialize))]
        return "<?xml version=\"1.0\" encoding=\"utf-8\"?><unattend xmlns=\"urn:schemas-microsoft-com:unattend\">"+pass("windowsPE",pe)+pass("specialize",deployment)+pass("oobeSystem",oobe)+"</unattend>"
    }
}

/// Windows ISOs from late 2024 on carry a second set of boot files signed with the 2023 certificate.
/// Same replacements as Rufus: fonts, efi/boot/boot<arch>.efi and bootmgr.efi.
func newBootFiles(_ installer:Installer,_ tmp:URL)throws->[String:URL] {
    guard let image=installer.files.first(where:{$0.0.lowercased()=="sources/boot.wim"}) else {throw Failure("Missing Windows PE boot image.")}
    let source=installer.root.appendingPathComponent(image.0),out=tmp.appendingPathComponent("boot2023")
    try fm.createDirectory(at:out,withIntermediateDirectories:false)
    do {
        try run(wim,["extract",source.path,String(bootIndex(source)),"/Windows/Boot/EFI_EX","/Windows/Boot/Fonts_EX","--dest-dir="+out.path,"--no-acls","--nullglob"])
    } catch {throw Failure("Could not read the newer boot files from this ISO: "+error.localizedDescription)}
    func entries(_ dir:String)->[URL] {(try? fm.contentsOfDirectory(at:out.appendingPathComponent(dir),includingPropertiesForKeys:nil)) ?? []}
    func plain(_ u:URL)->String {u.lastPathComponent.replacingOccurrences(of:"_EX",with:"",options:.caseInsensitive).lowercased()}
    let efi=Dictionary(entries("EFI_EX").map{(plain($0),$0)},uniquingKeysWith:{a,_ in a})
    guard let loader=efi["bootmgfw.efi"] else {throw Failure("This ISO has no boot files signed with the 2023 certificate. Download a newer Windows ISO, or turn that option off.")}
    let names=Set(installer.files.map{$0.0.lowercased()})
    var result=[String:URL]()
    for arch in ["x64","aa64","ia32"] where names.contains("efi/boot/boot"+arch+".efi") {result["efi/boot/boot"+arch+".efi"]=loader;break}
    if let manager=efi["bootmgr.efi"],names.contains("bootmgr.efi") {result["bootmgr.efi"]=manager}
    for font in entries("Fonts_EX") where font.pathExtension.lowercased()=="ttf" {result["efi/microsoft/boot/fonts/"+plain(font)]=font}
    return result
}
