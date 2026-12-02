package main

import (
 "bytes"
 "debug/pe"
 "fmt"
 "os"
 "os/exec"
 "path/filepath"
 "strings"
 "syscall"
 "time"
 "unsafe"
)

type processEntry struct { Size,Usage,PID uint32; Heap uintptr; Module,Threads,Parent uint32; Priority int32; Flags uint32; Exe [260]uint16 }
func gameRunning() (bool,error){
 h,_,e:=k.NewProc("CreateToolhelp32Snapshot").Call(2,0);if h==^uintptr(0){return false,e};defer call(k,"CloseHandle",h)
 p:=processEntry{Size:uint32(unsafe.Sizeof(processEntry{}))};r,_,e:=k.NewProc("Process32FirstW").Call(h,uintptr(unsafe.Pointer(&p)));if r==0{return false,e};for {name:=syscall.UTF16ToString(p.Exe[:]);if strings.EqualFold(name,"ProjectBakery-Win64-Shipping.exe")||strings.EqualFold(name,"Fast Food Simulator.exe"){return true,nil};r,_,e=k.NewProc("Process32NextW").Call(h,uintptr(unsafe.Pointer(&p)));if r==0 {if e==syscall.Errno(18){return false,nil};return false,e}}
}
func scriptPath(p string)string{base:=filepath.Join(p,"ue4ss","Mods");if !exists(filepath.Join(p,"ue4ss","UE4SS.dll")){base=filepath.Join(p,"Mods")};return filepath.Join(base,"FastFoodTrainerLive","Scripts","main.lua")}
func localModule(p string) ([]byte,string){b:=luaCode;v:=baselineVersion;if old,e:=os.ReadFile(scriptPath(p));e==nil {if ov:=moduleVersion(old);ov!=""&&compareVersion(ov,v)>=0 {b=old;v=ov}};return b,v}
func onlineCheck(p string,force bool)string{
 running,e:=gameRunning();if e!=nil{return "MAJ reportee : impossible de verifier si le jeu est ferme."};if running{return "MAJ reportee automatiquement jusqu'a la fermeture du jeu."}
 code,ver:=localModule(p); message:="Module "+ver+" conserve (hors ligne)."
 m,base,e:=readOnlineManifest(fetch)
 if e==nil {
  if compareVersion(m.Module.Version,ver)>0 {
   newCode,er:=fetch(freshURL(base+"module-"+m.Module.Version+".lua"),1<<20)
   if er==nil {er=checkedModule(newCode,m.Module.Version,m.Module.SHA256)}
   if er==nil{code,ver=newCode,m.Module.Version;message="Module "+ver+" telecharge automatiquement."}else{message="MAJ non valide ; module "+ver+" conserve."}
  } else if compareVersion(m.Module.Version,ver)==0 {
   if digestOK(code,m.Module.SHA256){message="Module "+ver+" a jour."}else if compareVersion(ver,baselineVersion)==0 && digestOK(luaCode,m.Module.SHA256){code=luaCode;message="Module "+ver+" restaure depuis la version integree."}else{message="Module local different du manifeste ; conserve sans remplacement."}
  }else{message="Module "+ver+" conserve (aucun retour arriere)."}
  if compareVersion(m.App.Version,appVersion)>0 && m.App.SHA256!="" {
   if er:=stageApp(base,m.App.Version,m.App.SHA256);er!=nil{message+=" | MAJ application reportee."}else{return message+" | Application redemarrage automatique."}
  }
 }else{message="GitHub indisponible ou manifeste invalide. Module "+ver+" conserve."}
 old,_:=os.ReadFile(scriptPath(p));if !force && !exists(filepath.Join(p,"dwmapi.dll")){return message+" Installez le module une seule fois."}
 if !force&&bytes.Equal(old,code){return message}
 if run,err:=gameRunning();err!=nil||run{return "MAJ reportee automatiquement jusqu'a la fermeture du jeu."}
 if e:=install(p,code);e!=nil{return "Installation non effectuee : "+e.Error()};return message+" Module installe ; lancez le jeu."
}
// Application update: fixed repository, SHA-256 verified, Windows PE validation,
// use a separate helper copy, leave the original in place until replacement succeeds.
func stageApp(base,ver,sha string)error{
 b,e:=fetch(freshURL(base+"app-"+ver+".exe"),30<<20);if e!=nil{return e};if !digestOK(b,sha){return fmt.Errorf("SHA application invalide")}; f,e:=pe.NewFile(bytes.NewReader(b));if e!=nil{return e};defer f.Close();if f.Machine!=pe.IMAGE_FILE_MACHINE_AMD64{return fmt.Errorf("architecture invalide")};if _,ok:=f.OptionalHeader.(*pe.OptionalHeader64);!ok{return fmt.Errorf("PE64 requis")}
 self,e:=os.Executable();if e!=nil{return e};dir,e:=os.MkdirTemp(bridge,"app-update-");if e!=nil{return e};newPath:=filepath.Join(dir,"new.exe");helper:=filepath.Join(dir,"helper.exe");if e=os.WriteFile(newPath,b,0700);e!=nil{return e};old,e:=os.ReadFile(self);if e!=nil{return e};if e=os.WriteFile(helper,old,0700);e!=nil{return e};cmd:=exec.Command(helper,"--apply-update",self,newPath,sha);if e=cmd.Start();e!=nil{return e};cmd.Process.Release();return nil
}
func applyApp(args []string)bool{
 if len(args)!=5||args[1]!="--apply-update"{return false};self,_:=os.Executable();dir:=filepath.Dir(self);target,newPath,sha:=args[2],args[3],args[4];if !strings.HasPrefix(strings.ToLower(dir),strings.ToLower(bridge+string(os.PathSeparator)+"app-update-"))||filepath.Join(dir,"new.exe")!=newPath||!filepath.IsAbs(target)||!strings.HasSuffix(strings.ToLower(target),".exe"){return true};b,e:=os.ReadFile(newPath);if e!=nil||!digestOK(b,sha){return true};temp:=target+".update.tmp";if e=os.WriteFile(temp,b,0700);e!=nil{return true};for i:=0;i<120;i++ {if e=os.Rename(temp,target);e==nil {cmd:=exec.Command(target);if er:=cmd.Start();er==nil{cmd.Process.Release()};return true};time.Sleep(500*time.Millisecond)};os.Remove(temp);return true
}
