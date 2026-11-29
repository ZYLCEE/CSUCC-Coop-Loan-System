# User explicitly authorized only the existing Supabase CLI credential for this GET.
import ctypes, ctypes.wintypes as w, json, re, urllib.request, pathlib, hashlib
from email.parser import BytesParser
from email.policy import default
class Credential(ctypes.Structure):
 _fields_=[('Flags',w.DWORD),('Type',w.DWORD),('TargetName',w.LPWSTR),('Comment',w.LPWSTR),('LastWritten',w.FILETIME),('CredentialBlobSize',w.DWORD),('CredentialBlob',ctypes.POINTER(ctypes.c_ubyte)),('Persist',w.DWORD),('AttributeCount',w.DWORD),('Attributes',w.LPVOID),('TargetAlias',w.LPWSTR),('UserName',w.LPWSTR)]
api=ctypes.WinDLL('Advapi32.dll',use_last_error=True)
api.CredReadW.argtypes=[w.LPCWSTR,w.DWORD,w.DWORD,ctypes.POINTER(ctypes.POINTER(Credential))];api.CredReadW.restype=w.BOOL
api.CredFree.argtypes=[w.LPVOID]
token=None
for account in ['supabase','access-token']:
 ptr=ctypes.POINTER(Credential)()
 if api.CredReadW('Supabase CLI:'+account,1,0,ctypes.byref(ptr)):
  try:
   raw=ctypes.string_at(ptr.contents.CredentialBlob,ptr.contents.CredentialBlobSize)
   candidate=raw.decode('utf-16-le') if b'\x00' in raw else raw.decode('utf-8')
   if re.fullmatch(r'sbp_(?:oauth_|v0_)?[a-f0-9]{40}',candidate):token=candidate
  finally:api.CredFree(ptr)
 if token:break
if not token:raise SystemExit('The authorized Supabase CLI credential was unavailable; no credential output.')
class NoRedirect(urllib.request.HTTPRedirectHandler):
 def redirect_request(self,*args,**kwargs):raise RuntimeError('Management API redirect refused')
req=urllib.request.Request('https://api.supabase.com/v1/projects/jhgsqvxlvwhrwpcekvpq/functions/secure-admin-action/body',headers={'Authorization':'Bearer '+token,'Accept':'multipart/form-data'})
with urllib.request.build_opener(NoRedirect).open(req,timeout=40) as response:
 data=response.read();kind=response.headers.get('Content-Type','')
message=BytesParser(policy=default).parsebytes(('Content-Type: '+kind+'\r\nMIME-Version: 1.0\r\n\r\n').encode()+data)
allowed=['supabase/functions/secure-admin-action/index.ts','supabase/edge-functions/secure-admin-action/index.ts']
root=pathlib.Path('docs/loan-rejection-deploy/deployed-source-v9').resolve();saved=[]
for part in message.iter_parts():
 name=part.get('Supabase-Path') or part.get_filename() or ''
 match=next((p for p in allowed if name.replace('\\','/').endswith(p)),None)
 if not match:continue
 content=part.get_payload(decode=True)
 if re.search(rb'(?:sb_secret_[A-Za-z0-9_-]+|sbp_(?:oauth_|v0_)?[a-f0-9]{40}|eyJ[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{10,})',content):raise RuntimeError('Credential-shaped literal found in source; refusing persistence')
 path=(root/(match+'.txt')).resolve()
 if root not in path.parents:raise RuntimeError('Path outside isolated source directory refused')
 path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(content)
 saved.append({'path':match,'bytes':len(content),'sha256':hashlib.sha256(content).hexdigest()})
token=None
if len(saved)!=2:raise RuntimeError('Incomplete source export; no deployed changes were made')
pathlib.Path('docs/loan-rejection-deploy/deployed-source-v9-manifest.json').write_text(json.dumps(saved,indent=2))
print(json.dumps({'downloadedSourceFiles':saved,'tokenLoggedOrSaved':False,'hostedChanges':False}))
