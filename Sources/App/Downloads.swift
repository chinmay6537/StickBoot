// GPL-3.0-or-later. Download sheets. Lists come from the publishers' own pages.
import SwiftUI
import WebKit

struct Sheet<Content:View,Buttons:View>:View {
    let title:String,text:String
    @ViewBuilder let content:Content
    @ViewBuilder let buttons:Buttons
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(title).font(.title2.weight(.semibold))
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            content
            HStack {Spacer();buttons}
        }.padding(22).frame(width:470)
    }
}

final class WindowsList:ObservableObject {
    let editions=(try? Edition.all()) ?? []
    @Published var edition=0 {didSet {load()}}
    @Published var languages=[String:String]()
    @Published var language=""
    @Published var links=[(String,URL)]()
    @Published var busy=false
    @Published var page:MicrosoftPage?
    private var product="",checks=Set<String>(),session="",turn=0

    func load() {
        guard editions.indices.contains(edition) else {return}
        let e=editions[edition];turn+=1;let mine=turn
        session=UUID().uuidString;let session=session
        languages=e.languages;links=[];busy=true;page=nil
        pick()
        DispatchQueue.global().async {
            var id=e.id,sums=Set<String>()
            if let html=(try? metadata(e.page)).map({String(decoding:$0,as:UTF8.self)}),let current=e.product(html) {
                id=current;if !e.title.contains("China") {sums=hashes(html)}
            }
            let live=try? e.live(id,session)
            DispatchQueue.main.async {
                guard mine==self.turn else {return}
                self.product=id;self.checks=sums;self.busy=false
                if let live {self.languages=live;self.pick()}
            }
        }
    }
    private func pick() {if languages[language]==nil {language=languages["English (United States)"] == nil ? languages.keys.sorted().first ?? "":"English (United States)"}}
    /// Asks Microsoft for links. Microsoft often refuses apps, so its own page is the fallback.
    func request(_ studio:Studio) {
        guard let sku=languages[language],editions.indices.contains(edition) else {return}
        let e=editions[edition],session=session;busy=true
        DispatchQueue.global().async {
            let found=(try? e.links(sku,session)) ?? []
            DispatchQueue.main.async {
                self.busy=false;self.links=found
                if found.count==1 {self.save(found[0].1,studio)}
                if found.isEmpty {self.page=MicrosoftPage(e.url,self.product.isEmpty ? e.id:self.product,sku) {u in self.save(u,studio)}}
            }
        }
    }
    func save(_ u:URL,_ studio:Studio) {
        studio.panel=nil
        let checks=checks
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {studio.save(u,checks:checks,iso:true)}
    }
}
struct WindowsDownload:View {
    @ObservedObject var studio:Studio
    @StateObject private var list=WindowsList()
    var body:some View {
        Sheet(title:"Download Windows",text:list.page==nil ? "Straight from Microsoft, then checked against Microsoft’s checksum when one is published.":"Microsoft wants you to confirm on its own page. Choose the language, then click the download button.") {
            if let page=list.page {
                WebPage(page:page).frame(height:380).clipShape(RoundedRectangle(cornerRadius:8))
            } else {
                Form {
                    Picker("Version",selection:$list.edition) {ForEach(list.editions.indices,id:\.self) {Text(list.editions[$0].title).tag($0)}}
                    Picker("Language",selection:$list.language) {ForEach(list.languages.keys.sorted(),id:\.self) {Text($0).tag($0)}}
                }
                ForEach(list.links,id:\.1) {link in Button("Download for \(link.0)") {list.save(link.1,studio)}}
            }
        } buttons: {
            if list.busy {ProgressView().controlSize(.small)}
            Button("Cancel",role:.cancel) {studio.panel=nil}
            if list.page==nil,list.links.count<2 {Button("Continue") {list.request(studio)}.buttonStyle(.borderedProminent).disabled(list.busy || list.language.isEmpty)}
        }.onAppear {list.load()}
    }
}
final class MicrosoftPage:NSObject,WKNavigationDelegate {
    let view:WKWebView
    private let product:String,sku:String,found:(URL)->Void
    init(_ url:URL,_ product:String,_ sku:String,_ found:@escaping(URL)->Void) {
        let c=WKWebViewConfiguration();c.websiteDataStore = .nonPersistent()
        view=WKWebView(frame:.zero,configuration:c)
        self.product=product;self.sku=sku;self.found=found
        super.init()
        view.navigationDelegate=self;view.load(URLRequest(url:url))
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        webView.loadHTMLString("<p style='font:15px -apple-system'>Microsoft’s page didn’t load. Check your connection and try again.</p>",baseURL:nil)
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        guard let u=action.request.url else {decisionHandler(.cancel);return}
        let main=action.targetFrame?.isMainFrame ?? true
        if microsoftISO(u),main {decisionHandler(.cancel);found(u);return}
        if main,u.scheme != "about",u.scheme != "https" || u.host != "www.microsoft.com" {decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        guard webView.url?.host=="www.microsoft.com",Int(product) != nil,Int(sku) != nil else {return}
        webView.evaluateJavaScript("""
        (() => {
          const edition=document.querySelector('#product-edition'), lang=document.querySelector('#product-languages');
          if(!edition)return;
          if([...edition.options].some(o=>o.value==='\(product)')){
            edition.value='\(product)';edition.dispatchEvent(new Event('change',{bubbles:true}));
          }
          edition.scrollIntoView({block:'center'});
          if(lang){
            const watcher=new MutationObserver(()=>{
              const match=[...lang.options].find(o=>o.value.split(/[^0-9]+/).includes('\(sku)'));
              if(match){watcher.disconnect();lang.value=match.value;lang.dispatchEvent(new Event('change',{bubbles:true}));lang.scrollIntoView({block:'center'});}
            });
            watcher.observe(lang,{childList:true,subtree:true});
          }
        })()
        """,completionHandler:nil)
    }
}
struct WebPage:NSViewRepresentable {
    let page:MicrosoftPage
    func makeNSView(context:Context)->WKWebView {page.view}
    func updateNSView(_ view:WKWebView,context:Context) {}
}

final class ShellList:ObservableObject {
    @Published var files=[ShellRelease.Image]()
    @Published var pick=0
    func load() {
        DispatchQueue.global().async {
            let live=try? ShellRelease.images(metadata("https://api.github.com/repos/pbatard/UEFI-Shell/releases?per_page=100"))
            var all=live ?? ((try? ShellRelease.images(asset("Shell.json"))) ?? [])
            all=all.filter{!$0.name.uppercased().contains("DEBUG")}.sorted{$0.name.compare($1.name,options:.numeric) == .orderedDescending}
            DispatchQueue.main.async {self.files=all}
        }
    }
}
struct ShellDownload:View {
    @ObservedObject var studio:Studio
    @StateObject private var list=ShellList()
    var body:some View {
        Sheet(title:"Download UEFI Shell",text:"A small command line for testing PC firmware.") {
            Picker("Version",selection:$list.pick) {ForEach(list.files.indices,id:\.self) {Text(list.files[$0].name).tag($0)}}
        } buttons: {
            if list.files.isEmpty {ProgressView().controlSize(.small)}
            Button("Cancel",role:.cancel) {studio.panel=nil}
            Button("Download…") {
                let f=list.files[list.pick];studio.panel=nil
                guard let u=URL(string:f.browser_download_url) else {return}
                DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {studio.save(u,size:f.size,checks:hashes(f.digest ?? ""),iso:true)}
            }.buttonStyle(.borderedProminent).disabled(list.files.isEmpty)
        }.onAppear {list.load()}
    }
}
final class Words:ObservableObject {@Published var text=""}
struct LinkDownload:View {
    @ObservedObject var studio:Studio
    @StateObject private var link=Words()
    @StateObject private var sum=Words()
    var url:URL? {
        guard let u=URL(string:link.text.trimmingCharacters(in:.whitespacesAndNewlines)),u.scheme?.lowercased()=="https",u.host != nil,u.user==nil,u.password==nil else {return nil}
        return u
    }
    var checks:Set<String>? {
        let s=sum.text.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return s.isEmpty ? []:s.range(of:"^[0-9a-f]{64}$",options:.regularExpression)==nil ? nil:[s]
    }
    var body:some View {
        Sheet(title:"Download from a link",text:"If the connection drops, the download carries on where it stopped.") {
            TextField("https://",text:$link.text).textFieldStyle(.roundedBorder)
            TextField("SHA-256 from the publisher (optional)",text:$sum.text).textFieldStyle(.roundedBorder)
            if checks==nil {Text("A SHA-256 checksum has 64 characters, 0 to 9 and a to f.").font(.callout).foregroundStyle(.red)}
        } buttons: {
            Button("Cancel",role:.cancel) {studio.panel=nil}
            Button("Download…") {
                guard let url,let checks else {return}
                studio.panel=nil
                DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {studio.save(url,checks:checks,iso:url.pathExtension.lowercased()=="iso")}
            }.buttonStyle(.borderedProminent).disabled(url==nil || checks==nil)
        }
    }
}
struct Checksums:View {
    @ObservedObject var studio:Studio
    var match:Bool? {
        let e=studio.expected.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        return e.isEmpty ? nil:(studio.sums ?? "").components(separatedBy:"\n").contains(e)
    }
    var body:some View {
        Sheet(title:"Checksums",text:"Paste the publisher’s checksum to compare it with your file.") {
            TextField("Publisher’s checksum",text:$studio.expected).textFieldStyle(.roundedBorder)
            if let match {Label(match ? "They match. The file is intact.":"They don’t match. Download the file again.",systemImage:match ? "checkmark.circle.fill":"xmark.octagon.fill").foregroundStyle(match ? Color.green:.red)}
            Text(studio.sums ?? "").font(.system(.caption,design:.monospaced)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
        } buttons: {Button("Done") {studio.panel=nil}.keyboardShortcut(.defaultAction)}
    }
}
