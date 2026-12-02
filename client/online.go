package main

import (
 "bytes"
 "crypto/sha256"
 "encoding/json"
 "fmt"
 "strconv"
 "strings"
 "time"
)

const baselineVersion = "1.8"
const appVersion = "2.0.1"
const updateBase = "https://raw.githubusercontent.com/JbOfficiel/FastFoodSimulatorTrainer/main/updates/"
const rawRoot = "https://raw.githubusercontent.com/JbOfficiel/FastFoodSimulatorTrainer/"
const headURL = "https://api.github.com/repos/JbOfficiel/FastFoodSimulatorTrainer/git/ref/heads/main"

type onlineManifest struct {
 Protocol int `json:"protocol"`
 Module struct { Version string; SHA256 string } `json:"module"`
 App struct { Version string; SHA256 string } `json:"app"`
}
func compareVersion(a,b string) int {
 av,bv:=strings.Split(a,"."),strings.Split(b,".")
 for i:=0;i<3;i++ { var x,y int; if i<len(av){x,_=strconv.Atoi(av[i])};if i<len(bv){y,_=strconv.Atoi(bv[i])}; if x<y{return -1};if x>y{return 1} };return 0
}
func moduleVersion(code []byte) string {
 line,_,_:=bytes.Cut(code,[]byte("\n"));v,ok:=strings.CutPrefix(string(line),"-- FFTLIVE-MODULE protocol=1 version="); if !ok||!versionPattern.MatchString(v){return ""};return v
}
func decodeManifest(b []byte) (onlineManifest,error) {
 var m onlineManifest; e:=json.Unmarshal(b,&m); if e!=nil{return m,e};if m.Protocol!=1||!versionPattern.MatchString(m.Module.Version)||!validDigest(m.Module.SHA256)||!versionPattern.MatchString(m.App.Version)||(m.App.SHA256!=""&&!validDigest(m.App.SHA256)){return m,fmt.Errorf("Manifeste non valide")};return m,nil
}
func validHex(s string,n int)bool{if len(s)!=n{return false};for _,c:=range s{if !strings.ContainsRune("0123456789abcdefABCDEF",c){return false}};return true}
func validDigest(s string)bool{return validHex(s,64)}
func digestOK(b []byte,s string)bool{return validDigest(s)&&strings.EqualFold(fmt.Sprintf("%x",sha256.Sum256(b)),s)}
func checkedModule(b []byte,ver,sha string)error{if len(b)==0||len(b)>1<<20||moduleVersion(b)!=ver||!digestOK(b,sha){return fmt.Errorf("Module non valide (version ou SHA-256)")};return nil}
func freshURL(url string)string{
 sep:="?";if strings.Contains(url,"?"){sep="&"}
 return url+sep+"_fft="+strconv.FormatInt(time.Now().UnixNano(),10)
}
func snapshotBase(fetcher func(string,int64)([]byte,error))string{
 b,e:=fetcher(freshURL(headURL),64<<10)
 if e==nil{
  var h struct{Object struct{SHA string}}
  if json.Unmarshal(b,&h)==nil&&validHex(h.Object.SHA,40){return rawRoot+h.Object.SHA+"/updates/"}
 }
 return updateBase
}
func readOnlineManifest(fetcher func(string,int64)([]byte,error))(onlineManifest,string,error){
 base:=snapshotBase(fetcher)
 b,e:=fetcher(freshURL(base+"latest.json"),64<<10)
 if e==nil{if m,er:=decodeManifest(b);er==nil{return m,base,nil}else{e=er}}
 if base!=updateBase {
  base=updateBase
  b,e=fetcher(freshURL(base+"latest.json"),64<<10)
  if e==nil{m,er:=decodeManifest(b);return m,base,er}
 }
 return onlineManifest{},base,e
}
