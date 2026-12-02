package main
import("crypto/sha256";"fmt";"strings";"testing")
func TestOnline(t *testing.T){
 for _,x:=range []struct{a,b string;r int}{{"1.10","1.9",1},{"1.8","1.8.0",0},{"1.7","1.8",-1},{"2.0.1","2.0.0",1}}{if compareVersion(x.a,x.b)!=x.r{t.Fatal(x)}}
 b:=[]byte("-- FFTLIVE-MODULE protocol=1 version=1.32\nreturn true\n")
 h:=fmt.Sprintf("%x",sha256.Sum256(b))
 manifest:=[]byte(fmt.Sprintf("{\"protocol\":1,\"module\":{\"version\":\"1.32\",\"sha256\":\"%s\"},\"app\":{\"version\":\"2.0.0\"}}",h))
 m,e:=decodeManifest(manifest);if e!=nil||checkedModule(b,m.Module.Version,m.Module.SHA256)!=nil{t.Fatal(e)}
 if checkedModule(append(b,'x'),m.Module.Version,h)==nil||checkedModule(b,"1.8",h)==nil{t.Fatal("accepted bad payload")}
 if _,e:=decodeManifest([]byte("{\"protocol\":1,\"module\":{\"version\":\"../x\"}}"));e==nil{t.Fatal("bad manifest")}
 sha:=strings.Repeat("a",40)
 var calls []string
 fetch:=func(url string,limit int64)([]byte,error){calls=append(calls,url);if strings.HasPrefix(url,headURL+"?"){return []byte("{\"object\":{\"sha\":\""+sha+"\"}}"),nil};if strings.HasPrefix(url,rawRoot+sha+"/updates/latest.json?"){return manifest,nil};return nil,fmt.Errorf("unexpected URL")}
 m,base,e:=readOnlineManifest(fetch)
 if e!=nil||m.Module.Version!="1.32"||base!=rawRoot+sha+"/updates/"||len(calls)!=2{t.Fatal(m,base,e,calls)}
 calls=nil
 fallback:=func(url string,limit int64)([]byte,error){calls=append(calls,url);if strings.HasPrefix(url,headURL+"?"){return nil,fmt.Errorf("API rate limit")};if strings.HasPrefix(url,updateBase+"latest.json?"){return manifest,nil};return nil,fmt.Errorf("unexpected URL")}
 m,base,e=readOnlineManifest(fallback)
 if e!=nil||m.Module.Version!="1.32"||base!=updateBase||len(calls)!=2{t.Fatal(m,base,e,calls)}
 if !strings.Contains(freshURL("https://example.com/a?ref=main"),"&_fft="){t.Fatal("query separator")}
}
