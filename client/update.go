package main
import("archive/zip";"bytes";"crypto/sha256";"encoding/hex";"encoding/json";"fmt";"io";"regexp";"strings")
type updateManifest struct {
 Protocol int `json:"protocol"`
 Version string `json:"version"`
 SHA256 string `json:"sha256"`
}
var versionPattern=regexp.MustCompile(`^[0-9]{1,3}\.[0-9]{1,3}(\.[0-9]{1,3})?$`)
func parseUpdate(data []byte)([]byte,string,error){
 if len(data)>2<<20{return nil,"",fmt.Errorf("Correctif trop volumineux")}
 z,e:=zip.NewReader(bytes.NewReader(data),int64(len(data)));if e!=nil{return nil,"",e}
 if len(z.File)!=2{return nil,"",fmt.Errorf("Archive inattendue")}
 files:=map[string][]byte{}
 for _,f:=range z.File{
  if (f.Name!="manifest.json"&&f.Name!="main.lua")||files[f.Name]!=nil||f.UncompressedSize64>1<<20||!f.Mode().IsRegular(){return nil,"",fmt.Errorf("Fichier de correctif invalide")}
  r,e:=f.Open();if e!=nil{return nil,"",e}
  b,e:=io.ReadAll(io.LimitReader(r,(1<<20)+1));r.Close()
  if e!=nil||len(b)>1<<20{return nil,"",fmt.Errorf("Lecture du correctif impossible")}
  files[f.Name]=b
 }
 var m updateManifest;if e=json.Unmarshal(files["manifest.json"],&m);e!=nil{return nil,"",e}
 b:=files["main.lua"];sum:=sha256.Sum256(b)
 if m.Protocol!=1||!versionPattern.MatchString(m.Version)||!strings.EqualFold(m.SHA256,hex.EncodeToString(sum[:]))||!bytes.HasPrefix(b,[]byte("-- FFTLIVE-MODULE protocol=1 version="+m.Version+"\n")){return nil,"",fmt.Errorf("Version, protocole ou somme de controle invalide")}
 return b,m.Version,nil
}
