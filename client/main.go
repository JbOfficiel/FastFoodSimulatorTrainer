package main

import (
 "archive/zip"
 "bytes"
 _ "embed"
 "encoding/json"
 "fmt"
 "io"
 "net/http"
 "os"
 "path/filepath"
 "runtime"
 "strconv"
 "strings"
 "syscall"
 "time"
 "unsafe"
)

//go:embed main.lua
var luaCode []byte
var u=syscall.NewLazyDLL("user32.dll")
var k=syscall.NewLazyDLL("kernel32.dll")
var g=syscall.NewLazyDLL("gdi32.dll")
func call(d *syscall.LazyDLL,n string,a ...uintptr)uintptr{r,_,_:=d.NewProc(n).Call(a...);return r}
func str(s string)uintptr{p,_:=syscall.UTF16PtrFromString(s);return uintptr(unsafe.Pointer(p))}
func text(h uintptr,s string){call(u,"SetWindowTextW",h,str(s))}
func get(h uintptr)string{
 n:=call(u,"GetWindowTextLengthW",h); b:=make([]uint16,n+1)
 call(u,"GetWindowTextW",h,uintptr(unsafe.Pointer(&b[0])),n+1)
 return syscall.UTF16ToString(b)
}
func exists(p string)bool{_,e:=os.Stat(p);return e==nil}
func atomic(p string,b []byte)error{
 tmp:=p+".tmp"
 if e:=os.WriteFile(tmp,b,0600);e!=nil{return e}
 return os.Rename(tmp,p)
}
var bridge=filepath.Join(os.Getenv("LOCALAPPDATA"),"FastFoodTrainerLive")
var mainwin,pathEdit,amountEdit,status,installStatus,toggle,solo,installBtn,patchBtn uintptr
var active,busy,xpActive,popActive,timeActive,stockActive,fastActive,noBurnActive bool
var xpEdit,xpToggle,popToggle,timeToggle,stockToggle,fastToggle,noBurnToggle uintptr
var kitchenRequest int64
var results=make(chan string,1)
var lastCheck time.Time
var autoRetry=true
var settingsFile=filepath.Join(bridge,"settings.json")
type settings struct{Path,Amount,XP string}
func saveSettings(){b,_:=json.Marshal(settings{get(pathEdit),get(amountEdit),get(xpEdit)});_=atomic(settingsFile,b)}
func startOnline(force bool){
 if busy{return}
 p,e:=normalize(get(pathEdit))
 if e!=nil{if force{text(installStatus,e.Error())};lastCheck=time.Now();return}
 busy=true;lastCheck=time.Now()
 text(installStatus,"Verification automatique des mises a jour...")
 call(u,"EnableWindow",installBtn,0);call(u,"EnableWindow",patchBtn,0)
 go func(){results<-onlineCheck(p,force)}()
}
func ctl(class,label string,style uintptr,x,y,w,h,id int)uintptr{
 r:=call(u,"CreateWindowExW",0,str(class),str(label),style|0x50000000,uintptr(x),uintptr(y),uintptr(w),uintptr(h),mainwin,uintptr(id),0,0)
 call(u,"SendMessageW",r,0x30,call(g,"GetStockObject",17),1)
 return r
}
func findGame()string{
 roots:=[]string{filepath.Join(os.Getenv("ProgramFiles(x86)"),"Steam"),filepath.Join(os.Getenv("ProgramFiles"),"Steam")}
 for _,d:=range []string{"C:","D:","E:","F:","G:"}{
  roots=append(roots,d+"\\SteamLibrary",d+"\\Steam",d+"\\Games\\SteamLibrary")
 }
 for i:=0;i<len(roots)&&i<100;i++{
  b,_:=os.ReadFile(filepath.Join(roots[i],"steamapps","libraryfolders.vdf"))
  for _,l:=range strings.Split(string(b),"\n"){
   p:=strings.Split(l,"\"")
   if len(p)>3&&p[1]=="path"{
    v:=strings.ReplaceAll(p[3],"\\\\","\\");found:=false
    for _,r:=range roots{if strings.EqualFold(r,v){found=true}}
    if !found{roots=append(roots,v)}
   }
  }
 }
 for _,r:=range roots{
  p:=filepath.Join(r,"steamapps","common","Fast Food Simulator","ProjectBakery","Binaries","Win64")
  if exists(filepath.Join(p,"ProjectBakery-Win64-Shipping.exe")){return p}
 }
 return ""
}
func normalize(p string)(string,error){
 p=strings.Trim(strings.TrimSpace(p),"\"")
 if strings.HasSuffix(strings.ToLower(p),".exe"){p=filepath.Dir(p)}
 for _,x:=range []string{p,filepath.Join(p,"ProjectBakery","Binaries","Win64")}{
  if exists(filepath.Join(x,"ProjectBakery-Win64-Shipping.exe")){return x,nil}
 }
 return "",fmt.Errorf("Dossier du jeu introuvable. Collez le chemin du dossier Steam du jeu.")
}
var client=&http.Client{Timeout:90*time.Second}
func fetch(url string,limit int64)([]byte,error){
 req,e:=http.NewRequest("GET",url,nil);if e!=nil{return nil,e}
 req.Header.Set("User-Agent","FastFoodTrainerLive/"+appVersion)
 req.Header.Set("Cache-Control","no-cache, no-store, max-age=0")
 req.Header.Set("Pragma","no-cache")
 r,e:=client.Do(req);if e!=nil{return nil,e};defer r.Body.Close()
 if r.StatusCode!=200{return nil,fmt.Errorf("GitHub HTTP %d",r.StatusCode)}
 b,e:=io.ReadAll(io.LimitReader(r.Body,limit+1))
 if int64(len(b))>limit{return nil,fmt.Errorf("Archive trop volumineuse")}
 return b,e
}
func installLoader(p string)error{
 if exists(filepath.Join(p,"dwmapi.dll")){
  if exists(filepath.Join(p,"ue4ss","UE4SS.dll"))||exists(filepath.Join(p,"UE4SS.dll")){return nil}
  return fmt.Errorf("dwmapi.dll existe sans UE4SS identifiable; aucun remplacement effectue")
 }
 b,e:=fetch("https://api.github.com/repos/UE4SS-RE/RE-UE4SS/releases/latest",4<<20);if e!=nil{return e}
 var r struct{Assets []struct{Name string;URL string `json:"browser_download_url"`}}
 if e=json.Unmarshal(b,&r);e!=nil{return e}
 url:=""
 for _,a:=range r.Assets{
  if strings.HasPrefix(a.Name,"UE4SS_v")&&strings.HasSuffix(a.Name,".zip")&&strings.HasPrefix(a.URL,"https://github.com/UE4SS-RE/RE-UE4SS/releases/download/"){url=a.URL;break}
 }
 if url==""{return fmt.Errorf("Archive UE4SS officielle non trouvee")}
 b,e=fetch(url,160<<20);if e!=nil{return e}
 z,e:=zip.NewReader(bytes.NewReader(b),int64(len(b)));if e!=nil{return e}
 hasProxy,hasCore:=false,false;var size uint64
 for _,f:=range z.File{
  n:=filepath.FromSlash(f.Name)
  if filepath.IsAbs(n)||filepath.VolumeName(n)!=""||strings.HasPrefix(filepath.Clean(n),"..")||strings.Contains(n,":")||f.Mode()&os.ModeSymlink!=0{return fmt.Errorf("Chemin archive non valide")}
  size+=f.UncompressedSize64;if size>300<<20{return fmt.Errorf("Archive trop volumineuse")}
  if strings.EqualFold(n,"dwmapi.dll"){hasProxy=true}
  if strings.EqualFold(n,filepath.Join("ue4ss","UE4SS.dll"))||strings.EqualFold(n,"UE4SS.dll"){hasCore=true}
 }
 if !hasProxy||!hasCore{return fmt.Errorf("Structure UE4SS non reconnue; aucun fichier installe")}
 for _,f:=range z.File{
  dest:=filepath.Join(p,filepath.FromSlash(f.Name))
  if f.FileInfo().IsDir(){if e=os.MkdirAll(dest,0755);e!=nil{return e};continue}
  if exists(dest){continue}
  if e=os.MkdirAll(filepath.Dir(dest),0755);e!=nil{return e}
  src,e:=f.Open();if e!=nil{return e}
  out,e:=os.OpenFile(dest,os.O_CREATE|os.O_EXCL|os.O_WRONLY,0644)
  if e!=nil{src.Close();return e}
  _,e=io.Copy(out,src);src.Close();out.Close()
  if e!=nil{os.Remove(dest);return e}
 }
 return nil
}
func install(p string,code []byte)error{
 if e:=installLoader(p);e!=nil{return e}
 base:=filepath.Join(p,"ue4ss","Mods")
 if !exists(filepath.Join(p,"ue4ss","UE4SS.dll")){base=filepath.Join(p,"Mods")}
 mod:=filepath.Join(base,"FastFoodTrainerLive")
 if e:=os.MkdirAll(filepath.Join(mod,"Scripts"),0755);e!=nil{return e}
 script:=filepath.Join(mod,"Scripts","main.lua")
 if old,err:=os.ReadFile(script);err==nil&&!exists(script+".v1-backup"){
  if e:=os.WriteFile(script+".v1-backup",old,0644);e!=nil{return e}
 }
 if e:=atomic(script,code);e!=nil{return e}
 if e:=os.WriteFile(filepath.Join(mod,"enabled.txt"),nil,0644);e!=nil{return e}
 mods:=filepath.Join(base,"mods.txt");b,e:=os.ReadFile(mods)
 if e!=nil&&!os.IsNotExist(e){return e}
 lines:=strings.Split(string(b),"\n");found:=false
 for i,l:=range lines{
  if strings.EqualFold(strings.TrimSpace(strings.SplitN(l,":",2)[0]),"FastFoodTrainerLive"){lines[i]="FastFoodTrainerLive : 1";found=true}
 }
 if !found{lines=append(lines,"FastFoodTrainerLive : 1","")}
 return atomic(mods,[]byte(strings.Join(lines,"\n")))
}
func stopAll(){active=false;xpActive=false;popActive=false;timeActive=false;stockActive=false;fastActive=false;noBurnActive=false}
func command(){
 v,e:=strconv.ParseFloat(strings.ReplaceAll(strings.TrimSpace(get(amountEdit)),",","."),64)
 if e!=nil||!(v>=1&&v<=100000000){active=false;v=1000000}
 xp,e:=strconv.Atoi(strings.TrimSpace(get(xpEdit)))
 if e!=nil||xp<1||xp>100{xpActive=false;xp=10}
 if call(u,"SendMessageW",solo,0xf0,0,0)!=1||busy{stopAll()}
 bit:=func(b bool)int{if b{return 1};return 0}
 if e=atomic(filepath.Join(bridge,"command.txt"),[]byte(fmt.Sprintf("%d %d %.2f %d %d %d %d %d %d %d %d\n",time.Now().Unix(),bit(active),v,bit(xpActive),xp,bit(popActive),bit(timeActive),bit(stockActive),kitchenRequest,bit(fastActive),bit(noBurnActive))));e!=nil{
  // Preserve selections on transient Windows file-sharing errors (Auto-Correctif).
  text(status,"Erreur commande : "+e.Error())
 }
 for _,b:=range []struct{h uintptr;on bool;name string}{
  {toggle,active,"argent illimite"},{xpToggle,xpActive,"boost XP"},{popToggle,popActive,"popularite maximale"},{timeToggle,timeActive,"temps fige"},{stockToggle,stockActive,"stocks illimites (visuels)"},{fastToggle,fastActive,"cuisson rapide"},{noBurnToggle,noBurnActive,"anti-brulure"},
 }{prefix:="ACTIVER ";if b.on{prefix="DESACTIVER "};text(b.h,prefix+b.name)}
}
func update(){
 select{
 case r:=<-results:
  busy=false;call(u,"EnableWindow",installBtn,1);call(u,"EnableWindow",patchBtn,1)
  text(installStatus,r)
  if strings.Contains(r,"Application redemarrage automatique"){saveSettings();stopAll();command();call(u,"PostQuitMessage",0);return}
  autoRetry=strings.Contains(r,"fermeture du jeu")
 default:
 }
 // Always resume polling after a successful check, not only after a deferred check.
 interval:=90*time.Second;if autoRetry{interval=10*time.Second}
 if !busy&&time.Since(lastCheck)>interval{
  if running,err:=gameRunning();err==nil&&!running{startOnline(false)}
 }
 command()
 b,e:=os.ReadFile(filepath.Join(bridge,"status.txt"))
 if e!=nil{text(status,"En attente du module dans le jeu. Installez puis relancez le jeu.");return}
 parts:=strings.SplitN(string(b),"\n",2);if len(parts)!=2{return}
 t,_:=strconv.ParseInt(parts[0],10,64)
 if time.Now().Unix()-t>5{text(status,"Module deconnecte. Lancez le jeu ou verifiez UE4SS.");return}
 if !compatibleStatus(parts[1]){stopAll();text(status,"Ancien module detecte. Fermez le jeu et cliquez sur Mettre a jour le module.");return}
 text(status,strings.ReplaceAll(parts[1],"\n","\r\n"))
}
func proc(h,m,w,l uintptr)uintptr{
 switch m{
 case 0x111:
  switch w&0xffff{
  case 101:
   if busy{return 0}
   if call(u,"MessageBoxW",h,str("Installer UE4SS et le module une seule fois ? Le jeu doit etre ferme."),str("Installation unique"),0x24)!=6{return 0}
   startOnline(true)
  case 112:startOnline(false)
  case 102,104,105,107,108,110,111:
   if call(u,"SendMessageW",solo,0xf0,0,0)!=1||busy{call(u,"MessageBoxW",h,str("Confirmez que vous jouez hors multijoueur, module installe."),str("Partie solo"),0);return 0}
   switch w&0xffff{case 102:active=!active;case 104:xpActive=!xpActive;case 105:popActive=!popActive;case 107:timeActive=!timeActive;case 108:stockActive=!stockActive;case 110:fastActive=!fastActive;case 111:noBurnActive=!noBurnActive}
   command()
  case 103:stopAll();command()
  case 109:
   kitchenRequest=time.Now().UnixNano()/1000000;command()
   call(u,"MessageBoxW",h,str("Chargez votre partie et placez les aliments sur le gril / dans la friteuse avant de cliquer. Rapport : "+filepath.Join(bridge,"kitchen.txt")),str("Diagnostic cuisine (lecture seule)"),0)
  case 106:call(u,"MessageBoxW",h,str(filepath.Join(bridge,"properties.txt")),str("Diagnostic des proprietes"),0)
  }
  return 0
 case 0x113:update();return 0
 case 2:saveSettings();stopAll();command();call(u,"PostQuitMessage",0);return 0
 }
 return call(u,"DefWindowProcW",h,m,w,l)
}
func compatibleStatus(s string)bool{
 if !strings.HasPrefix(s,"LIVE "){return false}
 v,_,ok:=strings.Cut(strings.TrimPrefix(s,"LIVE ")," | ")
 return ok&&versionPattern.MatchString(v)&&compareVersion(v,baselineVersion)>=0
}
type wc struct{size,style uint32;proc uintptr;cls,win int32;instance,icon,cursor,bg,menu,name,small uintptr}
type msg struct{hwnd uintptr;message uint32;w,l uintptr;t uint32;x,y int32;private uint32}
func main(){
 if applyApp(os.Args){return}
 runtime.LockOSThread()
 if e:=os.MkdirAll(bridge,0755);e!=nil{call(u,"MessageBoxW",0,str(e.Error()),str("Fast Food Trainer"),0);return}
 os.Remove(filepath.Join(bridge,"command.txt"))
 inst:=call(k,"GetModuleHandleW",0);class:=str("FFTrainerLiveWindow")
 c:=wc{size:uint32(unsafe.Sizeof(wc{})),proc:syscall.NewCallback(proc),instance:inst,cursor:call(u,"LoadCursorW",0,32512),bg:6,name:class}
 call(u,"RegisterClassExW",uintptr(unsafe.Pointer(&c)))
 mainwin=call(u,"CreateWindowExW",0,class,str("Fast Food Trainer | LIVE - Edition automatique "+appVersion),0x00CA0000,150,150,690,850,0,0,inst,0)
 ctl("STATIC","FAST FOOD TRAINER  |  LIVE - Partie solo",0,20,16,620,26,0)
 ctl("STATIC","Dossier du jeu (detection Steam ou chemin manuel)",0,20,53,620,22,0)
 pathEdit=ctl("EDIT",findGame(),0x800000|0x80,20,77,630,26,0)
 installBtn=ctl("BUTTON","Installer le module (une seule fois)",0,20,112,330,32,101)
 patchBtn=ctl("BUTTON","Verifier les mises a jour",0,360,112,290,32,112)
 installStatus=ctl("STATIC","Fermez le jeu avant installation. Aucun fichier .sav modifie.",0,20,150,630,44,0)
 solo=ctl("BUTTON","Je joue exclusivement en solo / hors multijoueur",3,20,197,630,25,103)
 ctl("STATIC","Solde minimum ($)",0,20,237,200,25,0)
 amountEdit=ctl("EDIT","1000000",0x800000|0x80,220,232,140,28,0)
 toggle=ctl("BUTTON","ACTIVER argent illimite",0,20,275,330,36,102)
 ctl("STATIC","Multiplicateur XP (x1-100)",0,20,326,205,25,0)
 xpEdit=ctl("EDIT","10",0x800000|0x80,220,322,140,28,0)
 xpToggle=ctl("BUTTON","ACTIVER boost XP",0,20,357,330,33,104)
 popToggle=ctl("BUTTON","ACTIVER popularite maximale",0,20,400,330,33,105)
 ctl("BUTTON","Diagnostic",0,480,400,160,33,106)
 timeToggle=ctl("BUTTON","ACTIVER temps fige",0,20,443,330,33,107)
 stockToggle=ctl("BUTTON","ACTIVER stocks illimites (visuels)",0,20,486,330,33,108)
 ctl("BUTTON","Diagnostic cuisine",0,400,486,240,33,109)
 fastToggle=ctl("BUTTON","ACTIVER cuisson rapide",0,20,530,305,33,110)
 noBurnToggle=ctl("BUTTON","ACTIVER anti-brulure",0,345,530,305,33,111)
 status=ctl("STATIC","En attente du module...",0,20,580,630,215,0)
 var pref settings
 if b,e:=os.ReadFile(settingsFile);e==nil&&json.Unmarshal(b,&pref)==nil{
  if pref.Path!=""{text(pathEdit,pref.Path)}
  if pref.Amount!=""{text(amountEdit,pref.Amount)}
  if pref.XP!=""{text(xpEdit,pref.XP)}
 }
 call(u,"SetTimer",mainwin,1,700,0)
 call(u,"ShowWindow",mainwin,5);call(u,"UpdateWindow",mainwin)
 startOnline(false)
 var m msg
 for{r:=call(u,"GetMessageW",uintptr(unsafe.Pointer(&m)),0,0,0);if int32(r)<=0{break};call(u,"TranslateMessage",uintptr(unsafe.Pointer(&m)));call(u,"DispatchMessageW",uintptr(unsafe.Pointer(&m)))}
}
